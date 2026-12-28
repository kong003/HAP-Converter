import Foundation

/// Startet FFmpeg-Prozesse. Wird der umgebende Task abgebrochen, endet auch der Prozess.
public struct FFmpeg: Sendable {
    public let executable: URL

    public init(executable: URL) { self.executable = executable }

    /// Sucht zuerst das mitgelieferte FFmpeg, danach ein installiertes.
    public static func locate() -> FFmpeg? {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("ffmpeg").path,
            "/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg",
        ].compactMap { $0 }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { FFmpeg(executable: URL(fileURLWithPath: $0)) }
    }

    public struct Result: Sendable {
        public let status: Int32
        public let output: Data
        public let log: String
        /// Letzter gemeldeter Bildzähler, nur mit `onFrame`.
        public let frames: Int

        /// Letzte aussagekräftige Zeile für die Fehleranzeige.
        public var errorMessage: String {
            let lines = log.split(whereSeparator: \.isNewline).map(String.init)
            if lines.contains(where: { $0.contains("No space left on device") }) { return "Der Speicherplatz reicht nicht aus." }
            return lines.first ?? "FFmpeg wurde mit Status \(status) beendet."
        }
    }

    public func run(_ arguments: [String], logLevel: String = "error",
                    onFrame: (@Sendable (Int) -> Void)? = nil) async throws -> Result {
        let box = ProcessBox()
        let result: Result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = executable
                process.arguments = ["-hide_banner", "-nostdin", "-y", "-loglevel", logLevel]
                    + (onFrame == nil ? [] : ["-nostats", "-stats_period", "0.2", "-progress", "pipe:1"])
                    + arguments
                process.qualityOfService = .userInitiated
                process.standardInput = FileHandle.nullDevice
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                // Nicht waitUntilExit(): Das verpasst auf Hintergrund-Threads gelegentlich das Prozessende.
                let group = DispatchGroup()
                group.enter()
                process.terminationHandler = { _ in group.leave() }
                do { try box.start(process) } catch {
                    group.leave()
                    continuation.resume(throwing: error)
                    return
                }

                // Beide Pipes gleichzeitig leeren, sonst kann FFmpeg an einem vollen Puffer hängen bleiben.
                var output = Data(), log = Data(), frames = 0
                Self.readQueue.async(group: group) {
                    var pending = Data()
                    while case let data = out.fileHandleForReading.availableData, !data.isEmpty {
                        guard let onFrame else { output.append(data); continue }
                        pending.append(data)
                        while let newline = pending.firstIndex(of: 10) {
                            let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                            pending = Data(pending[(newline + 1)...])
                            if line.hasPrefix("frame="), let n = Int(line.dropFirst(6).trimmingCharacters(in: .whitespaces)) {
                                frames = n
                                onFrame(n)
                            }
                        }
                    }
                }
                Self.readQueue.async(group: group) {
                    while case let data = err.fileHandleForReading.availableData, !data.isEmpty {
                        if log.count < 200_000 { log.append(data) }
                    }
                }
                group.notify(queue: Self.readQueue) {
                    continuation.resume(returning: Result(
                        status: process.terminationStatus, output: output,
                        log: String(decoding: log, as: UTF8.self), frames: frames))
                }
            }
        } onCancel: { box.cancel() }
        try Task.checkCancellation()
        return result
    }

    private static let readQueue = DispatchQueue(label: "ffmpeg.read", qos: .userInitiated, attributes: .concurrent)

    /// Beendet alle laufenden Prozesse, wenn die App geschlossen wird.
    public static func terminateAll() { ProcessBox.terminateAll() }
}

/// Verhindert, dass ein Abbruch zwischen Erzeugen und Starten des Prozesses verloren geht.
private final class ProcessBox: @unchecked Sendable {
    private static let lock = NSLock()
    private static var running: [ObjectIdentifier: Process] = [:]
    private var process: Process?
    private var cancelled = false

    func start(_ process: Process) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if cancelled { throw CancellationError() }
        try process.run()
        self.process = process
        Self.running[ObjectIdentifier(self)] = process
    }

    func cancel() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        cancelled = true
        if let process { Self.kill(process) }
    }

    static func terminateAll() {
        lock.lock()
        defer { lock.unlock() }
        running.values.forEach(kill)
    }

    /// Sofort beenden: Bei SIGTERM schreibt FFmpeg erst noch zu Ende, Teildateien werden aber ohnehin gelöscht.
    private static func kill(_ process: Process) {
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }

    deinit {
        Self.lock.lock()
        Self.running[ObjectIdentifier(self)] = nil
        Self.lock.unlock()
    }
}
