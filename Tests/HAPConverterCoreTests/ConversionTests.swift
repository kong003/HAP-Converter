import Foundation
import Testing
@testable import HAPConverterCore

/// Kodiert echte kleine Clips mit dem installierten FFmpeg.
@Suite(.timeLimit(.minutes(1))) final class ConversionTests {
    let folder: URL
    let ffmpeg: FFmpeg
    let converter: Converter

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("HAPConverterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ffmpeg = try #require(FFmpeg.locate())
        converter = Converter(ffmpeg: ffmpeg)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func make(_ name: String, _ arguments: [String]) async throws -> MediaSource {
        let url = folder.appendingPathComponent(name)
        let result = try await ffmpeg.run(arguments + [url.path])
        try #require(result.status == 0, "\(result.log)")
        return .movie(url)
    }

    func movie(_ name: String, size: String = "320x240", rate: String = "25", seconds: Int = 6, extra: [String] = []) async throws -> MediaSource {
        try await make(name, ["-f", "lavfi", "-i", "testsrc2=s=\(size):r=\(rate):d=\(seconds)", "-f", "lavfi", "-i", "sine=d=\(seconds)",
                              "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac"] + extra)
    }

    func convert(_ source: MediaSource, _ settings: ConversionSettings = .init(), range: Range<Int>? = nil, name: String = "out.mov") async throws -> (URL, MediaInfo) {
        let info = try await Probe.run(source, ffmpeg: ffmpeg, sequenceRate: FrameRate(25))
        let output = folder.appendingPathComponent(name)
        try await converter.convert(source, info: info, settings: settings, range: range, output: output) { _ in }
        return (output, try await Probe.run(.movie(output), ffmpeg: ffmpeg, sequenceRate: FrameRate(25)))
    }

    /// Prüfsummen der HAP-Pakete samt Zeitstempeln.
    func packets(_ url: URL) async throws -> [String] {
        let r = try await ffmpeg.run(["-i", url.path, "-map", "0:v", "-c", "copy", "-f", "framemd5", "pipe:1"])
        return String(decoding: r.output, as: UTF8.self).split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)
    }

    func pixel(_ url: URL, at position: String = "x=0:y=0") async throws -> [Int] {
        let r = try await ffmpeg.run(["-i", url.path, "-frames:v", "1", "-vf", "format=rgba,crop=1:1:\(position)", "-f", "rawvideo", "pipe:1"])
        return r.output.map(Int.init)
    }

    @Test(arguments: HapVariant.allCases, ["25", "30000/1001"])
    func paralleleKodierungIstBitgenau(variant: HapVariant, rate: String) async throws {
        let source = try await movie("in.mp4", rate: rate)
        let settings = ConversionSettings(variant: variant, chunks: 4)
        let (output, info) = try await convert(source, settings)
        let input = try await Probe.run(source, ffmpeg: ffmpeg, sequenceRate: FrameRate(25))
        #expect(Converter.segments(start: 0, end: input.frameCount, info: input, slots: converter.slots).count > 1)
        let single = folder.appendingPathComponent("single.mov")
        let result = try await ffmpeg.run(Commands(source: source, info: input, settings: settings).single(start: 0, count: nil, output: single))
        #expect(result.status == 0)
        let a = try await packets(output), b = try await packets(single)
        #expect(a == b)
        #expect(a.count == input.frameCount)
        #expect(info.codec == "hap" && info.hasAudio && info.frameRate == input.frameRate && !info.isVariableRate)
        let tag = [HapVariant.hap: "Hap1", .hapAlpha: "Hap5", .hapQ: "HapY"][variant]!
        #expect(try await ffmpeg.run(["-i", output.path], logLevel: "info").log.contains(tag))
    }

    @Test func ausschnittTrifftExaktDieBilder() async throws {
        let source = try await movie("in.mp4")
        let (all, _) = try await convert(source, name: "all.mov")
        let (cut, info) = try await convert(source, range: 33..<120, name: "cut.mov")
        func sums(_ url: URL) async throws -> [String] { try await packets(url).map { String($0.split(separator: ",").last!) } }
        #expect(try await sums(cut) == Array(try await sums(all)[33..<120]))
        #expect(info.frameCount == 87)
    }

    @Test func bildsequenzMitLuecke() async throws {
        let sub = folder.appendingPathComponent("50% Bilder")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        _ = try await ffmpeg.run(["-f", "lavfi", "-i", "testsrc2=s=64x64:r=25:d=4,format=rgba", "-start_number", "95",
                                  sub.path.replacingOccurrences(of: "%", with: "%%") + "/s_%d.png"])
        try FileManager.default.removeItem(at: sub.appendingPathComponent("s_120.png"))
        let sources = SourceScanner.scan([sub.appendingPathComponent("s_99.png"), sub.appendingPathComponent("s_100.png")])
        #expect(sources.count == 1 && sources == SourceScanner.scan([sub]))
        guard case .sequence(let sequence) = sources[0] else { Issue.record("keine Sequenz"); return }
        #expect(sequence.missingFrames == 1)
        let (output, info) = try await convert(sources[0], .init(variant: .hapAlpha))
        #expect(try await packets(output).count == 99)
        #expect(!info.hasAudio)
        let probe = try await Probe.run(sources[0], ffmpeg: ffmpeg, sequenceRate: FrameRate(25))
        #expect(try await !Preview.frame(sources[0], info: probe, index: 50, ffmpeg: ffmpeg).isEmpty)
    }

    @Test(arguments: [("a.webm", ["-c:v", "libvpx-vp9"], "yuva420p"), ("a.mov", ["-c:v", "prores_ks", "-profile:v", "4"], "yuva444p10le")])
    func transparenz(name: String, codec: [String], format: String) async throws {
        let source = try await make(name, ["-f", "lavfi", "-i", "color=red@0.5:s=320x240:r=25:d=3,format=\(format)"] + codec)
        let (withAlpha, _) = try await convert(source, .init(variant: .hapAlpha), name: "alpha.mov")
        let p = try await pixel(withAlpha)
        #expect(p[0] > 235 && p[1] < 20 && abs(p[3] - 128) < 6, "\(p)")
        let (opaque, _) = try await convert(source, .init(variant: .hapQ), name: "opaque.mov")
        let q = try await pixel(opaque)
        #expect(abs(q[0] - 127) < 10 && q[1] < 20, "\(q)")
    }

    @Test func krummeGroesseUndSonderzeichen() async throws {
        let source = try await movie("ungerade 100% ü's.mp4", size: "318x238")
        let (output, info) = try await convert(source, .init(variant: .hap, includeAudio: false), name: "aus 50% ü's.mov")
        #expect(info.width == 320 && info.height == 240 && !info.hasAudio)
        #expect(FileManager.default.fileExists(atPath: output.path))
    }

    @Test func hdFarbenOhneKennzeichnung() async throws {
        let source = try await make("hd.mp4", ["-f", "lavfi", "-i", "color=0x00c800:s=1280x720:r=25:d=1,scale=out_color_matrix=bt709,format=yuv420p,setparams=colorspace=unknown:color_primaries=unknown:color_trc=unknown", "-c:v", "libx264"])
        let (output, _) = try await convert(source)
        let p = try await pixel(output)
        #expect(p[0] < 10 && abs(p[1] - 200) < 8 && p[2] < 10, "\(p)")
    }

    @Test func hdrWirdUmgerechnet() async throws {
        let source = try await make("hlg.mov", ["-f", "lavfi", "-i", "color=white:s=320x240:r=25:d=2,format=yuv420p10le", "-c:v", "libx265", "-tag:v", "hvc1",
            "-x265-params", "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc"])
        let (output, _) = try await convert(source)
        let p = try await pixel(output)
        #expect(p[0] > 180 && abs(p[0] - p[1]) < 6 && abs(p[1] - p[2]) < 6, "\(p)")
    }

    @Test func ueberschreibtNichtsUndRaeumtBeimAbbruchAuf() async throws {
        let source = try await movie("in.mp4", size: "3840x2160", seconds: 8, extra: ["-preset", "ultrafast"])
        let taken = folder.appendingPathComponent("in_HapQ.mov")
        try Data("wichtig".utf8).write(to: taken)
        #expect(Converter.outputURL(for: source, variant: .hapQ, folder: nil, reserved: []).lastPathComponent == "in_HapQ 2.mov")
        await #expect(throws: (any Error).self) { try await self.convert(source, range: 0..<5, name: "in_HapQ.mov") }
        #expect(try String(contentsOf: taken, encoding: .utf8) == "wichtig")

        let task = Task { try await self.convert(source, name: "cancel.mov") }
        try await Task.sleep(for: .milliseconds(1500))
        let clock = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(ContinuousClock.now - clock < .seconds(1))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["in.mp4", "in_HapQ.mov"])
    }

    @Test func kaputteDateiMeldetFehler() async throws {
        let url = folder.appendingPathComponent("kaputt.mp4")
        try Data("kein Video".utf8).write(to: url)
        await #expect(throws: ConversionError.self) { try await self.convert(.movie(url)) }
    }
}
