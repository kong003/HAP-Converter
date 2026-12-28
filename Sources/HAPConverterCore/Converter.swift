import Foundation

/// Verteilt Rechenplätze in der Reihenfolge der Anfragen auf alle laufenden Konvertierungen.
actor SlotPool {
    private var free: Int
    private var waiting: [(id: UUID, slots: Int, continuation: CheckedContinuation<Void, Error>)] = []

    init(_ slots: Int) { free = slots }

    func acquire(_ slots: Int) async throws {
        try Task.checkCancellation()
        if waiting.isEmpty, free >= slots { free -= slots; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                else { waiting.append((id, slots, continuation)) }
            }
        } onCancel: { Task { await self.drop(id) } }
    }

    func release(_ slots: Int) { free += slots; wake() }

    private func drop(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(throwing: CancellationError())
        wake()
    }

    private func wake() {
        while let next = waiting.first, free >= next.slots {
            free -= next.slots
            waiting.removeFirst().continuation.resume()
        }
    }
}

/// Wandelt eine Quelle um. Weil HAP nur aus Einzelbildern besteht, kodieren mehrere
/// FFmpeg-Prozesse je einen Abschnitt, die danach verlustfrei verbunden werden.
public final class Converter: Sendable {
    public enum Phase: Sendable, Equatable { case encoding(Double), merging }

    let ffmpeg: FFmpeg
    let slots: Int
    private let pool: SlotPool

    /// Gemessen auf einem M4 (10 Kerne): Mehr als sechs Prozesse bringen nichts mehr.
    public init(ffmpeg: FFmpeg, slots: Int = min(6, max(1, ProcessInfo.processInfo.activeProcessorCount - 2))) {
        self.ffmpeg = ffmpeg
        self.slots = slots
        pool = SlotPool(slots)
    }

    /// Teilt `[start, end)` in möglichst gleich große Abschnitte.
    static func segments(start: Int, end: Int, info: MediaInfo, slots: Int) -> [Range<Int>] {
        let total = end - start
        let count = info.isVariableRate ? 1 : max(1, min(slots, total / 24))
        return (0..<count).map { (start + total * $0 / count)..<(start + total * ($0 + 1) / count) }
    }

    /// Große Bilder belegen mehrere Plätze: Ein Prozess braucht bei 4K rund 0,8 GB, bei 8K knapp 2 GB.
    /// So laufen bei 4K sechs und bei 8K zwei Prozesse, zusammen höchstens etwa 5 GB. Ein dritter 8K-Prozess brachte nur 4 %.
    static func weight(_ info: MediaInfo, slots: Int) -> Int {
        let perSlot = 4096 * 2700
        return min(slots, max(1, (info.width * info.height + perSlot - 1) / perSlot))
    }

    /// - Parameter range: Auszug in Bildern oder `nil` für die ganze Quelle.
    public func convert(_ source: MediaSource, info: MediaInfo, settings: ConversionSettings, range: Range<Int>?,
                        output: URL, onProgress: @escaping @Sendable (Phase) -> Void) async throws {
        let files = FileManager.default
        let start = range?.lowerBound ?? 0
        let end = range?.upperBound ?? info.frameCount
        guard end > start else { throw ConversionError("Der gewählte Ausschnitt ist leer.") }
        let limit = range.map(\.count)

        let estimate = Int64(Double(info.width * info.height) * settings.variant.bytesPerPixel * Double(end - start))
        let outputFolder = output.deletingLastPathComponent()
        // Erst unter verstecktem Namen schreiben, damit nie eine halbe Datei wie eine fertige aussieht.
        let partial = outputFolder.appendingPathComponent(".\(UUID().uuidString).partial.mov")
        let (work, canSplit) = try Self.makeWorkFolder(outputFolder: outputFolder, estimate: estimate)
        defer {
            try? files.removeItem(at: work)
            try? files.removeItem(at: partial)
        }

        var commands = Commands(source: source, info: info, settings: settings)
        if case .sequence(let sequence) = source {
            // Fortlaufende Verweise gleichen Lücken und unterschiedliche Stellenzahlen aus.
            let folder = work.appendingPathComponent("frames")
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for (index, file) in sequence.files.enumerated() {
                let link = folder.appendingPathComponent(String(format: "%08d.", index) + sequence.files[0].pathExtension)
                try files.createSymbolicLink(at: link, withDestinationURL: file)
            }
            commands.sequenceFolder = folder
        }

        let segments = canSplit ? Self.segments(start: start, end: end, info: info, slots: slots) : [start..<end]
        var merged = false
        if segments.count > 1 {
            merged = try await encodeSegments(segments, commands: commands, limit: limit, total: end - start,
                                              work: work, partial: partial, onProgress: onProgress)
        }
        if !merged {
            let total = Double(end - start)
            onProgress(.encoding(0))
            let result = try await withSlots(Self.weight(info, slots: slots)) { [commands] in
                try await self.ffmpeg.run(commands.single(start: start, count: limit, output: partial)) {
                    onProgress(.encoding(min(1, Double($0) / total)))
                }
            }
            guard result.status == 0, result.frames > 0 else { throw ConversionError(result.errorMessage) }
        }
        try Task.checkCancellation()
        // moveItem überschreibt nichts, eine vorhandene Datei bleibt also unangetastet.
        try files.moveItem(at: partial, to: output)
    }

    /// Liefert `false`, wenn ein Abschnitt nicht genau passt (z. B. bei ungenauem Springen).
    /// Dann kodiert der Aufrufer alles am Stück.
    private func encodeSegments(_ segments: [Range<Int>], commands: Commands, limit: Int?, total: Int, work: URL,
                                partial: URL, onProgress: @escaping @Sendable (Phase) -> Void) async throws -> Bool {
        let progress = ProgressSum(count: segments.count, total: total)
        let weight = Self.weight(commands.info, slots: slots)
        let urls = segments.indices.map { work.appendingPathComponent("segment\($0).mov") }
        let complete = try await withThrowingTaskGroup(of: Bool.self) { group in
            for (index, segment) in segments.enumerated() {
                let isLast = index == segments.count - 1
                group.addTask {
                    let count = isLast && limit == nil ? nil : segment.count
                    let arguments = commands.video(start: segment.lowerBound, count: count)
                        + ["-an", "-video_track_timescale", String(commands.timescale), "-f", "mov", urls[index].path]
                    let result = try await self.withSlots(weight) {
                        try await self.ffmpeg.run(arguments) { onProgress(.encoding(progress.update(index, $0))) }
                    }
                    // Nur das Ende der Quelle darf etwas früher kommen als berechnet.
                    return result.status == 0 && (isLast ? result.frames > 0 : result.frames == segment.count)
                }
            }
            for try await ok in group where !ok {
                group.cancelAll()
                return false
            }
            return true
        }
        guard complete else { return false }

        onProgress(.merging)
        let list = work.appendingPathComponent("list.txt")
        try urls.map { "file '\($0.lastPathComponent)'" }.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
        let result = try await ffmpeg.run(commands.merge(list: list, start: segments[0].lowerBound, count: limit, output: partial))
        guard result.status == 0 else { throw ConversionError(result.errorMessage) }
        return true
    }

    private func withSlots<T: Sendable>(_ count: Int, _ body: @Sendable () async throws -> T) async throws -> T {
        try await pool.acquire(count)
        do {
            let value = try await body()
            await pool.release(count)
            return value
        } catch {
            await pool.release(count)
            throw error
        }
    }

    /// Abschnitte liegen möglichst auf der internen SSD. Reicht der Platz nirgends, wird nicht geteilt.
    private static func makeWorkFolder(outputFolder: URL, estimate: Int64) throws -> (URL, canSplit: Bool) {
        let reserve: Int64 = 5_000_000_000
        let system = FileManager.default.temporaryDirectory
        func free(_ url: URL) -> Int64 {
            (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage ?? 0
        }
        func volume(_ url: URL) -> NSObject? {
            (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        let sameVolume = volume(system) == volume(outputFolder)
        let name = "HAPConverter-\(UUID().uuidString)"
        let folder: URL, canSplit: Bool
        if free(system) > estimate * (sameVolume ? 2 : 1) + reserve {
            (folder, canSplit) = (system.appendingPathComponent(name), true)
        } else if !sameVolume, free(outputFolder) > estimate * 2 + reserve {
            (folder, canSplit) = (outputFolder.appendingPathComponent("." + name), true)
        } else {
            (folder, canSplit) = (system.appendingPathComponent(name), false)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, canSplit)
    }

    /// Räumt Abschnitte weg, die nach einem Absturz liegen geblieben sind. Laufende Arbeit ist jünger als ein Tag.
    public static func removeStaleWorkFolders() {
        let files = FileManager.default
        let folders = (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("HAPConverter-") {
            let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if changed < Date.now.addingTimeInterval(-86_400) { try? files.removeItem(at: folder) }
        }
    }

    /// Freier Dateiname nach dem Muster `Clip_HapQ.mov`, `Clip_HapQ 2.mov` …
    public static func outputURL(for source: MediaSource, variant: HapVariant, folder: URL?, reserved: Set<URL>) -> URL {
        let folder = folder ?? source.primaryURL.deletingLastPathComponent()
        let base = source.outputBaseName + variant.fileSuffix
        var url = folder.appendingPathComponent(base + ".mov")
        var number = 2
        while reserved.contains(url) || FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(number).mov")
            number += 1
        }
        return url
    }
}

private final class ProgressSum: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [Int]
    private let total: Int
    init(count: Int, total: Int) { frames = Array(repeating: 0, count: count); self.total = total }

    func update(_ index: Int, _ value: Int) -> Double {
        lock.lock()
        defer { lock.unlock() }
        frames[index] = value
        return min(1, Double(frames.reduce(0, +)) / Double(max(1, total)))
    }
}

/// Einzelbilder für die Vorschau. Läuft über FFmpeg, damit jedes Eingabeformat funktioniert.
public enum Preview {
    public static func frame(_ source: MediaSource, info: MediaInfo, index: Int, ffmpeg: FFmpeg) async throws -> Data {
        var arguments: [String] = []
        switch source {
        case .movie(let url):
            arguments += Commands.alphaDecoder(info)
            // Ein halbes Bild früher ansetzen, damit Rundung nicht das nächste Bild trifft.
            if index > 0 { arguments += ["-ss", Commands.time(info.frameRate.seconds(index) - info.frameRate.seconds(1) / 2)] }
            arguments += ["-i", url.path, "-map", "0:\(info.videoStream)"]
        case .sequence(let sequence):
            arguments += Commands.stillInput + ["-i", sequence.files[min(max(0, index), sequence.files.count - 1)].path]
        }
        let filters = ["scale=w='min(iw,1280)':h=-2:flags=fast_bilinear"] + Commands.pictureFilters(info, keepAlpha: true)
        arguments += ["-frames:v", "1", "-vf", filters.joined(separator: ","), "-c:v", "png", "-compression_level", "1", "-f", "image2pipe", "pipe:1"]
        let result = try await ffmpeg.run(arguments)
        guard result.status == 0, !result.output.isEmpty else { throw ConversionError(result.errorMessage) }
        return result.output
    }
}
