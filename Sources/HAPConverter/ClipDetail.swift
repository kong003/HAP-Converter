import SwiftUI
import HAPConverterCore

/// Vorschau mit In- und Out-Punkt.
struct ClipDetail: View {
    let model: AppModel
    @Bindable var job: Job
    @State private var loader = PreviewLoader()

    private var info: MediaInfo { job.info! }
    private var last: Int { info.frameCount - 1 }
    private var locked: Bool { job.state.isActive }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Color.black
                if let image = loader.image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .background { if info.hasAlpha { Checkerboard() } }
                } else if loader.failed {
                    Text("Keine Vorschau möglich").foregroundStyle(.white.opacity(0.7))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(maxHeight: .infinity)

            Timeline(job: job, last: last, locked: locked)

            HStack(spacing: 10) {
                Button("Bild zurück", systemImage: "chevron.left") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Text(Format.timecode(job.playhead, info.frameRate)).monospacedDigit().frame(width: 76)
                    .help("Minuten:Sekunden:Bild")
                Button("Bild vor", systemImage: "chevron.right") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Spacer()
                Group {
                    Button("In") { job.inFrame = job.playhead; job.outFrame = max(job.outFrame, job.playhead) }
                        .keyboardShortcut("i", modifiers: []).help("Anfang hier setzen (I)")
                    Button("Out") { job.outFrame = job.playhead; job.inFrame = min(job.inFrame, job.playhead) }
                        .keyboardShortcut("o", modifiers: []).help("Ende hier setzen (O)")
                    Button("Ganzer Clip") { job.inFrame = 0; job.outFrame = last }.disabled(!job.isTrimmed)
                }
                .disabled(locked)
            }
            .labelStyle(.iconOnly)

            HStack {
                Text("In \(Format.timecode(job.inFrame, info.frameRate))  Out \(Format.timecode(job.outFrame, info.frameRate))  \(job.selectedFrames) Bilder")
                    .monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if job.isSequence {
                    Picker("Bildrate", selection: Binding(get: { info.frameRate }, set: { model.setRate($0.value, for: job) })) {
                        ForEach([23.98, 24, 25, 29.97, 30, 50, 59.94, 60], id: \.self) {
                            let rate = FrameRate(approximating: $0)
                            Text("\(Format.rate(rate)) fps").tag(rate)
                        }
                    }
                    .fixedSize().disabled(locked)
                }
            }
            .font(.callout)
        }
        .padding(16)
        .onChange(of: job.id, initial: true) { load() }
        .onChange(of: job.playhead) { load() }
    }

    private func load() { loader.show(job, frame: job.playhead, ffmpeg: model.ffmpeg) }
    private func step(_ delta: Int) { job.playhead = min(max(0, job.playhead + delta), last) }
}

private struct Timeline: View {
    @Bindable var job: Job
    let last: Int
    let locked: Bool
    private let handle: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * handle
            let x = { (frame: Int) in handle + width * CGFloat(frame) / CGFloat(max(1, last)) }
            let frame = { (x: CGFloat) in min(max(0, Int(((x - handle) / width * CGFloat(last)).rounded())), last) }

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(.quaternary)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { job.playhead = frame($0.location.x) })
                Rectangle().fill(Color.accentColor.opacity(0.35))
                    .frame(width: max(1, x(job.outFrame) - x(job.inFrame))).offset(x: x(job.inFrame)).allowsHitTesting(false)
                Rectangle().fill(.primary).frame(width: 2).offset(x: x(job.playhead) - 1).allowsHitTesting(false)
                grip.offset(x: x(job.inFrame) - handle)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        job.inFrame = min(frame($0.location.x), job.outFrame)
                        job.playhead = job.inFrame
                    })
                    .accessibilityLabel("Anfang")
                grip.offset(x: x(job.outFrame))
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        job.outFrame = max(frame($0.location.x), job.inFrame)
                        job.playhead = job.outFrame
                    })
                    .accessibilityLabel("Ende")
            }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: 34)
    }

    private var grip: some View {
        RoundedRectangle(cornerRadius: 3).fill(locked ? Color.secondary : Color.accentColor)
            .overlay { Capsule().fill(.white.opacity(0.8)).frame(width: 2, height: 12) }
            .frame(width: handle).allowsHitTesting(!locked)
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.gray))
            let cell: CGFloat = 10
            for row in 0...Int(size.height / cell) {
                for column in 0...Int(size.width / cell) where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(.white.opacity(0.35)))
                }
            }
        }
    }
}
