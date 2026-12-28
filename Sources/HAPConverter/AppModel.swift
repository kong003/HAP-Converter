import AppKit
import Observation
import HAPConverterCore

@MainActor @Observable
final class Job: Identifiable {
    enum State: Equatable {
        case probing, ready, waiting, encoding(Double), merging, done(URL), cancelled, failed(String)

        var isActive: Bool {
            switch self {
            case .waiting, .encoding, .merging: true
            default: false
            }
        }
    }

    let id = UUID()
    let source: MediaSource
    var variant: HapVariant
    var state: State = .probing
    var info: MediaInfo?
    var thumbnail: NSImage?
    var playhead = 0
    var inFrame = 0
    /// Letztes enthaltenes Bild.
    var outFrame = 0

    init(source: MediaSource, variant: HapVariant) {
        self.source = source
        self.variant = variant
    }

    var isTrimmed: Bool { info.map { inFrame > 0 || outFrame < $0.frameCount - 1 } ?? false }
    var selectedFrames: Int { outFrame - inFrame + 1 }
    var isSequence: Bool { if case .sequence = source { true } else { false } }
    var canStart: Bool {
        guard info != nil else { return false }
        switch state {
        case .ready, .cancelled, .failed: return true
        default: return false
        }
    }

    /// Obergrenze: Snappy verkleinert die Texturen je nach Bildinhalt noch.
    var maximumBytes: Int64 {
        guard let info else { return 0 }
        return Int64(Double(info.width * info.height) * variant.bytesPerPixel * Double(selectedFrames))
    }

    var hint: String? {
        guard let info else { return nil }
        if case .sequence(let s) = source, s.missingFrames > 0 {
            return s.missingFrames == 1 ? "In der Sequenz fehlt 1 Bild" : "In der Sequenz fehlen \(s.missingFrames) Bilder"
        }
        if info.hasAlpha, !variant.hasAlpha { return "Transparenz geht verloren, dafür Hap Alpha wählen" }
        return nil
    }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var jobs: [Job] = []
    var selection: Job.ID?
    var notice: String?
    private(set) var isRunning = false
    private(set) var isStopping = false

    var variant: HapVariant { didSet { save(variant.rawValue, "variant"); jobs.filter { !$0.state.isActive && !$0.isDone }.forEach { $0.variant = variant } } }
    var chunks: Int { didSet { save(chunks, "chunks") } }
    var includeAudio: Bool { didSet { save(includeAudio, "audio") } }
    var sequenceRate: Double { didSet { save(sequenceRate, "sequenceRate") } }
    var outputFolder: URL? { didSet { save(outputFolder?.path, "outputFolder") } }

    let ffmpeg: FFmpeg?
    private let converter: Converter?
    private var runTask: Task<Void, Never>?
    private var reserved: Set<URL> = []

    private init() {
        let defaults = UserDefaults.standard
        variant = defaults.string(forKey: "variant").flatMap(HapVariant.init) ?? .hapQ
        chunks = defaults.integer(forKey: "chunks")
        includeAudio = defaults.object(forKey: "audio") as? Bool ?? true
        sequenceRate = defaults.object(forKey: "sequenceRate") as? Double ?? 25
        outputFolder = defaults.string(forKey: "outputFolder")
            .flatMap { FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil }
        ffmpeg = FFmpeg.locate()
        converter = ffmpeg.map { Converter(ffmpeg: $0) }
        if ffmpeg == nil { notice = "FFmpeg fehlt in der App. Bitte scripts/build-app.sh erneut ausführen." }
    }

    private func save(_ value: Any?, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    var selectedJob: Job? { jobs.first { $0.id == selection } }
    var startable: [Job] { jobs.filter(\.canStart) }
    var hasFinished: Bool { jobs.contains(where: \.isDone) }

    // MARK: Liste

    func add(_ urls: [URL]) {
        Task {
            let sources = await Task.detached { SourceScanner.scan(urls) }.value
            if sources.isEmpty { notice = "Darin wurden keine Videos oder nummerierten Bilder gefunden." }
            for source in sources where !jobs.contains(where: { $0.source == source && !$0.isDone }) {
                let job = Job(source: source, variant: variant)
                jobs.append(job)
                if selection == nil { selection = job.id }
                await probe(job)
            }
        }
    }

    private func probe(_ job: Job) async {
        guard let ffmpeg else { job.state = .failed("FFmpeg fehlt."); return }
        do {
            let info = try await Probe.run(job.source, ffmpeg: ffmpeg, sequenceRate: FrameRate(approximating: sequenceRate))
            job.info = info
            job.outFrame = info.frameCount - 1
            job.state = .ready
            Task {
                if let data = try? await Preview.frame(job.source, info: info, index: min(info.frameCount / 3, 250), ffmpeg: ffmpeg) {
                    job.thumbnail = NSImage(data: data)
                }
            }
        } catch {
            job.state = .failed(error.localizedDescription)
        }
    }

    func setRate(_ rate: Double, for job: Job) {
        sequenceRate = rate
        job.info?.frameRate = FrameRate(approximating: rate)
    }

    func remove(_ ids: Set<Job.ID>) {
        jobs.removeAll { ids.contains($0.id) && !$0.state.isActive }
        if !jobs.contains(where: { $0.id == selection }) { selection = jobs.first?.id }
    }

    func removeFinished() { remove(Set(jobs.filter(\.isDone).map(\.id))) }

    // MARK: Umwandlung

    func start() {
        guard !isStopping else { return }
        startable.forEach { $0.state = .waiting }
        guard !isRunning, converter != nil, jobs.contains(where: { $0.state == .waiting }) else { return }
        isRunning = true
        // Kein Ruhezustand und kein App Nap, solange gearbeitet wird.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "HAP-Umwandlung")
        runTask = Task {
            // Drei Clips dürfen gleichzeitig offen sein. Die Rechenplätze verteilt der Converter,
            // so bleibt der Mac auch bei vielen kurzen Clips ausgelastet.
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<3 {
                    group.addTask { @MainActor in
                        while !Task.isCancelled, let job = self.jobs.first(where: { $0.state == .waiting }) {
                            await self.convert(job)
                        }
                    }
                }
            }
            for job in jobs where job.state.isActive { job.state = .cancelled }
            ProcessInfo.processInfo.endActivity(activity)
            isRunning = false
            isStopping = false
        }
    }

    func stop() {
        guard isRunning else { return }
        isStopping = true
        runTask?.cancel()
    }

    func stopAndWait() async {
        stop()
        await runTask?.value
    }

    private func convert(_ job: Job) async {
        guard let converter, let info = job.info else { job.state = .failed("Keine Videodaten."); return }
        job.state = .encoding(0)
        let output = Converter.outputURL(for: job.source, variant: job.variant, folder: outputFolder, reserved: reserved)
        reserved.insert(output)
        defer { reserved.remove(output) }
        do {
            try await converter.convert(
                job.source, info: info,
                settings: ConversionSettings(variant: job.variant, chunks: chunks, includeAudio: includeAudio),
                range: job.isTrimmed ? job.inFrame..<(job.outFrame + 1) : nil, output: output
            ) { phase in
                Task { @MainActor in
                    // Verspätete Meldungen dürfen einen Endzustand nicht überschreiben.
                    guard case .encoding = job.state else { return }
                    switch phase {
                    case .encoding(let value): job.state = .encoding(value)
                    case .merging: job.state = .merging
                    }
                }
            }
            job.state = .done(output)
        } catch is CancellationError {
            job.state = .cancelled
        } catch {
            job.state = Task.isCancelled ? .cancelled : .failed(error.localizedDescription)
        }
    }

    // MARK: Dialoge

    func openFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Videos, Bilder einer Sequenz oder ganze Ordner auswählen"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Auswählen"
        if panel.runModal() == .OK { outputFolder = panel.url }
    }
}

extension Job {
    var isDone: Bool { if case .done = state { true } else { false } }
}

/// Lädt immer das zuletzt gewünschte Bild. Zwischenstände werden beim Ziehen übersprungen,
/// aber nicht abgebrochen, damit die Vorschau laufend nachkommt.
@MainActor @Observable
final class PreviewLoader {
    private(set) var image: NSImage?
    private(set) var failed = false
    private var shownJob: Job.ID?
    private var wanted: (job: Job, frame: Int)?
    private var busy = false

    func show(_ job: Job, frame: Int, ffmpeg: FFmpeg?) {
        guard let ffmpeg else { return }
        if shownJob != job.id { image = job.thumbnail; shownJob = job.id }
        wanted = (job, frame)
        guard !busy else { return }
        busy = true
        Task {
            while let next = wanted {
                wanted = nil
                guard let info = next.job.info else { continue }
                let data = try? await Preview.frame(next.job.source, info: info, index: next.frame, ffmpeg: ffmpeg)
                guard shownJob == next.job.id else { continue }
                failed = data == nil
                if let data { image = NSImage(data: data) }
            }
            busy = false
        }
    }
}
