import Foundation
import Testing
@testable import HAPConverterCore

/// Nur auf Wunsch: BENCH=/pfad/clip.mov scripts/test.sh --filter Benchmark
@Suite struct Benchmark {
    static let clip = ProcessInfo.processInfo.environment["BENCH"]

    @Test(.enabled(if: clip != nil)) func geschwindigkeit() async throws {
        let source = MediaSource.movie(URL(fileURLWithPath: Self.clip!))
        let ffmpeg = try #require(FFmpeg.locate())
        let info = try await Probe.run(source, ffmpeg: ffmpeg, sequenceRate: FrameRate(25))
        for variant in HapVariant.allCases {
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: output) }
            let start = ContinuousClock.now
            try await Converter(ffmpeg: ffmpeg).convert(source, info: info, settings: .init(variant: variant), range: nil, output: output) { _ in }
            print("BENCH \(variant.title): \(ContinuousClock.now - start) für \(info.frameCount) Bilder")
        }
    }
}
