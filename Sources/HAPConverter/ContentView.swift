import SwiftUI
import HAPConverterCore

struct ContentView: View {
    @Bindable var model: AppModel
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if model.jobs.isEmpty {
                EmptyState(isTargeted: isTargeted) { model.openFiles() }
            } else {
                HSplitView {
                    JobList(model: model).frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    Group {
                        if let job = model.selectedJob, job.info != nil {
                            ClipDetail(model: model, job: job)
                        } else {
                            ContentUnavailableView("Kein Clip ausgewählt", systemImage: "film")
                        }
                    }
                    .frame(minWidth: 380, idealWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay { if isTargeted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 3) } }
            }
            Divider()
            SettingsBar(model: model)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .toolbar {
            ToolbarItemGroup {
                Button("Hinzufügen", systemImage: "plus") { model.openFiles() }
                    .help("Videos, Bildsequenzen oder Ordner hinzufügen")
                Button("Fertige entfernen", systemImage: "checkmark.circle.badge.xmark") { model.removeFinished() }
                    .disabled(!model.hasFinished)
                    .help("Fertige Clips aus der Liste entfernen")
            }
        }
        .alert("Hinweis", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("OK") {}
        } message: { Text(model.notice ?? "") }
    }
}

private struct EmptyState: View {
    let isTargeted: Bool
    let add: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            Text("Videos hierher ziehen").font(.title2)
            Text("Auch Ordner und PNG- oder TIFF-Sequenzen").foregroundStyle(.secondary)
            Button("Auswählen …", action: add).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isTargeted ? Color.accentColor.opacity(0.12) : .clear)
    }
}

private struct JobList: View {
    @Bindable var model: AppModel

    var body: some View {
        List(selection: $model.selection) {
            ForEach(model.jobs) { job in
                JobRow(job: job).tag(job.id).contextMenu {
                    if case .done(let url) = job.state {
                        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    Button("Original im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([job.source.primaryURL]) }
                    Button("Aus Liste entfernen") { model.remove([job.id]) }.disabled(job.state.isActive)
                }
            }
        }
        .listStyle(.inset)
        .onDeleteCommand { if let id = model.selection { model.remove([id]) } }
    }
}

private struct JobRow: View {
    @Bindable var job: Job

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color.black
                if let image = job.thumbnail { Image(nsImage: image).resizable().scaledToFit() }
            }
            .frame(width: 80, height: 45).clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 3) {
                Text(job.source.displayName).lineLimit(1).truncationMode(.middle).help(job.source.primaryURL.path)
                if let info = job.info {
                    Text(verbatim: "\(info.width)×\(info.height) · \(Format.rate(info.frameRate)) fps · \(Format.time(info.frameRate.seconds(job.selectedFrames)))\(job.isTrimmed ? " (Ausschnitt)" : "")")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                status
            }
            Spacer(minLength: 8)
            if job.info != nil {
                Picker("Variante", selection: $job.variant) {
                    ForEach(HapVariant.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(job.state.isActive || job.isDone)
            }
            if case .done(let url) = job.state {
                Button("Im Finder zeigen", systemImage: "magnifyingglass.circle") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Im Finder zeigen")
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var status: some View {
        switch job.state {
        case .probing: Text("Wird gelesen …").font(.caption).foregroundStyle(.secondary)
        case .ready:
            if let hint = job.hint {
                Label(hint, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).lineLimit(2)
            } else {
                Text("Höchstens \(Format.bytes(job.maximumBytes))").font(.caption).foregroundStyle(.secondary)
            }
        case .waiting: Text("Wartet").font(.caption).foregroundStyle(.secondary)
        case .encoding(let value):
            HStack(spacing: 8) {
                ProgressView(value: value).controlSize(.small)
                Text(value, format: .percent.precision(.fractionLength(0))).font(.caption).monospacedDigit().frame(width: 36, alignment: .trailing)
            }
        case .merging: Text("Wird zusammengefügt …").font(.caption).foregroundStyle(.secondary)
        case .done(let url):
            Label("Fertig: \(url.lastPathComponent)", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                .lineLimit(1).truncationMode(.middle)
        case .cancelled: Text("Angehalten").font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").font(.caption).foregroundStyle(.red).lineLimit(2).help(message)
        }
    }
}

private struct SettingsBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Picker("Variante", selection: $model.variant) {
                    ForEach(HapVariant.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 270)
                Text(model.variant.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .frame(width: 270, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 7) {
                Picker("Chunks", selection: $model.chunks) {
                    Text("Automatisch").tag(0)
                    ForEach([1, 2, 4, 8, 16], id: \.self) { Text(String($0)).tag($0) }
                }
                .fixedSize()
                .help("Mehr Chunks verteilen das Abspielen auf mehr Prozessorkerne. Automatisch: 1 bis Full HD, 4 bis 4K, darüber 8.")
                Toggle("Ton übernehmen", isOn: $model.includeAudio)
            }
            VStack(alignment: .leading, spacing: 5) {
                Menu(model.outputFolder?.lastPathComponent ?? "Neben dem Original") {
                    Button("Neben dem Original") { model.outputFolder = nil }
                    Button("Ordner wählen …") { model.chooseOutputFolder() }
                }
                .frame(maxWidth: 200)
                Text("Speicherort").font(.caption).foregroundStyle(.secondary)
            }
            .help(model.outputFolder?.path ?? "Speichert im Ordner des Originals")
            Spacer(minLength: 0)
            if model.isRunning {
                if !model.isStopping, !model.startable.isEmpty {
                    Button("Einreihen") { model.start() }.controlSize(.large)
                        .help("Neue und angehaltene Clips ebenfalls umwandeln")
                }
                // Bleibt immer rechts, damit beim Anhalten kein anderer Knopf unter den Mauszeiger rutscht.
                Button(model.isStopping ? "Hält an …" : "Anhalten") { model.stop() }
                    .controlSize(.large).disabled(model.isStopping)
            } else {
                Button("Umwandeln") { model.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.startable.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

enum Format {
    static func rate(_ rate: FrameRate) -> String { rate.value.formatted(.number.precision(.fractionLength(0...2))) }
    static func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .file)) }
    static func time(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d,%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
    /// Minuten:Sekunden:Bild
    static func timecode(_ frame: Int, _ rate: FrameRate) -> String {
        let fps = max(1, Int(rate.value.rounded()))
        return String(format: "%02d:%02d:%02d", frame / fps / 60, frame / fps % 60, frame % fps)
    }
}
