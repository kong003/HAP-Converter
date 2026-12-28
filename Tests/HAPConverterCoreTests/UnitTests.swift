import Foundation
import Testing
@testable import HAPConverterCore

@Suite struct UnitTests {
    @Test func bildratenWerdenExakt() {
        #expect(FrameRate(approximating: 29.97) == FrameRate(30000, 1001))
        #expect(FrameRate(approximating: 23.98) == FrameRate(24000, 1001))
        #expect(FrameRate(approximating: 59.94) == FrameRate(60000, 1001))
        #expect(FrameRate(approximating: 25) == FrameRate(25))
        #expect(FrameRate(approximating: 12.5) == FrameRate(1250, 100))
    }

    @Test func iPhoneRateGiltAlsKonstantBildschirmaufnahmeNicht() {
        #expect(Probe.chooseRate(average: 29.98, base: 30) == (FrameRate(30), false))
        #expect(Probe.chooseRate(average: 42.3, base: 60) == (FrameRate(60), true) || Probe.chooseRate(average: 42.3, base: 60).1)
        #expect(Probe.chooseRate(average: 30, base: 90000).1)
    }

    @Test func liestStreamAngaben() throws {
        let log = """
          Duration: 00:01:02.50, start: 0.000000, bitrate: 1975 kb/s
          Stream #0:0[0x1]: Video: mjpeg (Baseline), yuvj420p(pc), 300x300, 90k tbr, 90k tbn (attached pic)
          Stream #0:1[0x1]: Video: hevc (Main 10) (hvc1 / 0x31637668), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67, progressive), 1920x1080 [SAR 1:1 DAR 16:9], 1946 kb/s, 29.98 fps, 30 tbr, 600 tbn (default)
              Display Matrix: rotation of -90.00 degrees
          Stream #0:2[0x2](und): Audio: aac (LC) (mp4a / 0x6134706D), 44100 Hz, mono, fltp, 69 kb/s (default)
        """
        let info = try #require(Probe.parse(log))
        #expect(info.videoStream == 1 && info.codec == "hevc" && info.pixelFormat == "yuv420p10le")
        #expect(info.width == 1080 && info.height == 1920)
        #expect(info.isHDR && info.hasAudio && !info.isUntaggedYUV && !info.hasAlpha && !info.isVariableRate)
        #expect(info.frameCount == 1875)
    }

    @Test func gruppiertSequenzen() throws {
        let urls = ["b_10.png", "b_9.png", "b_11.png", "a01.tif", "a02.tif", "logo.png"].map { URL(fileURLWithPath: "/x/" + $0) }
        let result = ImageSequence.group(urls)
        #expect(result.map(\.baseName) == ["a", "b"])
        #expect(result[1].files.map(\.lastPathComponent) == ["b_9.png", "b_10.png", "b_11.png"])
        #expect(result[1].missingFrames == 0)
    }

    @Test func abschnitteDeckenAllesAb() {
        var info = MediaInfo(videoStream: 0, codec: "h264", pixelFormat: "yuv420p", width: 1920, height: 1080,
                             frameRate: FrameRate(25), isVariableRate: false, frameCount: 1003, hasAlpha: false,
                             hasAudio: false, isUntaggedYUV: false, isHDR: false)
        let parts = Converter.segments(start: 7, end: 1003, info: info, slots: 6)
        #expect(parts.count == 6 && parts.first?.lowerBound == 7 && parts.last?.upperBound == 1003)
        #expect(zip(parts, parts.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(Converter.segments(start: 0, end: 20, info: info, slots: 6).count == 1)
        info.isVariableRate = true
        #expect(Converter.segments(start: 0, end: 1003, info: info, slots: 6).count == 1)
        info.width = 7680; info.height = 4320
        #expect(Converter.weight(info, slots: 6) == 3)
    }
}
