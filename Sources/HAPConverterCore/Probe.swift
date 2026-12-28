import Foundation

/// Liest die Eckdaten aus der Ausgabe von `ffmpeg -i`. So muss kein ffprobe mitgeliefert werden.
public enum Probe {
    public static func run(_ source: MediaSource, ffmpeg: FFmpeg, sequenceRate: FrameRate) async throws -> MediaInfo {
        let file = source.primaryURL
        let result = try await ffmpeg.run((ImageSequence.isImage(file) ? Commands.stillInput : []) + ["-i", file.path], logLevel: "info")
        guard var info = parse(result.log) else {
            throw ConversionError("Kein lesbares Video gefunden.")
        }
        if case .sequence(let sequence) = source {
            info.frameRate = sequenceRate
            info.frameCount = sequence.files.count
            info.isVariableRate = false
            info.hasAudio = false
        }
        return info
    }

    static func parse(_ log: String) -> MediaInfo? {
        let lines = log.split(separator: "\n").map(String.init)
        guard let index = lines.firstIndex(where: {
            $0.contains("Stream #0:") && $0.contains(": Video: ") && !$0.contains("(attached pic)")
        }) else { return nil }
        let line = lines[index]
        guard let stream = match(line, #"Stream #0:(\d+)"#).flatMap({ Int($0[1]) }),
              let format = match(line, #": Video: (\w+)[^,]*, (\w+)(?:\(([^)]*)\))?"#),
              let size = match(line, #", (\d+)x(\d+)"#),
              var width = Int(size[1]), var height = Int(size[2]), width > 0, height > 0
        else { return nil }

        // Angaben, die zu diesem Stream gehören, stehen eingerückt bis zum nächsten Stream.
        let details = lines[(index + 1)...].prefix { !$0.contains("Stream #0:") }
        if let sar = match(line, #"SAR (\d+):(\d+)"#), let n = Double(sar[1]), let d = Double(sar[2]), n > 0, d > 0 {
            width = Int((Double(width) * n / d).rounded())
        }
        if let rotation = details.lazy.compactMap({ match($0, #"rotation of (-?[\d.]+)"#) }).first,
           let degrees = Double(rotation[1]), Int(abs(degrees).rounded()) % 180 == 90 {
            swap(&width, &height)
        }

        let average = number(line, "fps"), base = number(line, "tbr")
        let (rate, variable) = chooseRate(average: average, base: base)

        var seconds = 0.0
        if let d = lines.lazy.compactMap({ match($0, #"Duration: (\d+):(\d+):([\d.]+)"#) }).first {
            seconds = Double(d[1])! * 3600 + Double(d[2])! * 60 + Double(d[3])!
        }

        let pixelFormat = format[2]
        let color = format[3]
        let isYUV = ["yuv", "nv", "p0", "p2", "uyvy", "yuyv"].contains { pixelFormat.hasPrefix($0) }
        // Reihenfolge in der Klammer: Bereich, Matrix/Primaries/Transfer, Halbbildfolge.
        let tags = color.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let tagged = tags.contains { tag in
            let matrix = tag.split(separator: "/").first.map(String.init) ?? ""
            return ["bt", "smpte", "fcc", "ycgco", "gbr", "ictcp"].contains { matrix.hasPrefix($0) }
        }
        let alphaPrefixes = ["yuva", "rgba", "bgra", "argb", "abgr", "gbrap", "ya8", "ya16", "pal8", "ayuv"]

        return MediaInfo(
            videoStream: stream, codec: format[1], pixelFormat: pixelFormat, width: width, height: height,
            frameRate: rate, isVariableRate: variable,
            frameCount: max(1, Int((seconds * rate.value).rounded())),
            hasAlpha: alphaPrefixes.contains { pixelFormat.hasPrefix($0) }
                || details.contains { $0.range(of: #"alpha_mode\s*:\s*1"#, options: [.regularExpression, .caseInsensitive]) != nil },
            hasAudio: lines.contains { $0.contains("Stream #0:") && $0.contains(": Audio: ") },
            isUntaggedYUV: isYUV && !tagged,
            isHDR: color.contains("arib-std-b67") || color.contains("smpte2084"))
    }

    /// `fps` ist der Durchschnitt, `tbr` FFmpegs Schätzung der echten Rate.
    static func chooseRate(average: Double?, base: Double?) -> (FrameRate, Bool) {
        guard let average, average > 0 else {
            return (FrameRate(approximating: base.map { $0 <= 240 ? $0 : 25 } ?? 25), true)
        }
        guard let base, base <= max(120, average * 1.05), base < average * 1.5 else {
            return (FrameRate(approximating: average), true)
        }
        return (FrameRate(approximating: base), abs(average - base) / base > 0.02)
    }

    private static func number(_ line: String, _ unit: String) -> Double? {
        guard let m = match(line, #"([\d.]+)(k?) "# + unit), let value = Double(m[1]) else { return nil }
        return m[2] == "k" ? value * 1000 : value
    }

    private static func match(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}
