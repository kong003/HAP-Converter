import Foundation

/// Baut die FFmpeg-Argumente. Enthält keine Seiteneffekte und ist dadurch gut testbar.
struct Commands {
    let source: MediaSource
    let info: MediaInfo
    let settings: ConversionSettings
    /// Ordner mit fortlaufend nummerierten Verweisen auf die Bilder einer Sequenz.
    var sequenceFolder: URL?

    /// So viele Bilder vor dem Abschnitt werden mitdekodiert, damit der Bildtakt sicher einrastet.
    static let preroll = 10

    /// Einzelnes Bild lesen, ohne ein `%` im Namen als Muster zu deuten.
    static let stillInput = ["-f", "image2", "-pattern_type", "none"]

    /// `count == nil` liest bis zum Ende der Quelle.
    func video(start: Int, count: Int?) -> [String] {
        var arguments: [String] = []
        var filters: [String] = []
        switch source {
        case .movie(let url):
            let lead = min(start, Self.preroll)
            // Lohnt sich nur bei diesen Codecs; nicht unterstützte Profile dekodiert FFmpeg selbst in Software.
            if ["h264", "hevc"].contains(info.codec) { arguments += ["-hwaccel", "videotoolbox"] }
            arguments += Self.alphaDecoder(info)
            if start > lead { arguments += ["-ss", Self.time(info.frameRate.seconds(start - lead))] }
            arguments += ["-i", url.path, "-map", "0:\(info.videoStream)"]
            filters.append("fps=\(info.frameRate.ffmpeg):start_time=0")
            if lead > 0 { filters += ["trim=start_frame=\(lead)", "setpts=PTS-STARTPTS"] }
        case .sequence(let sequence):
            let folder = sequenceFolder ?? sequence.files[0].deletingLastPathComponent()
            arguments += ["-f", "image2", "-framerate", info.frameRate.ffmpeg, "-start_number", String(start),
                          "-i", folder.path.replacingOccurrences(of: "%", with: "%%") + "/%08d." + sequence.files[0].pathExtension,
                          "-map", "0:v:0"]
        }
        filters += Self.pictureFilters(info, keepAlpha: settings.variant.hasAlpha)
        arguments += ["-vf", filters.joined(separator: ",")]
        if let count { arguments += ["-frames:v", String(count)] }
        return arguments + [
            "-c:v", "hap", "-format", settings.variant.ffmpegFormat,
            "-chunks", String(settings.resolvedChunks(width: info.width, height: info.height)),
        ]
    }

    /// Fügt Abschnitte ohne Neukodierung zusammen und ergänzt den Ton.
    func merge(list: URL, start: Int, count: Int?, output: URL) -> [String] {
        let rate = info.frameRate
        var arguments = ["-f", "concat", "-safe", "0", "-i", list.path]
        let audio = audioInput(start: start, count: count)
        arguments += audio
        arguments += ["-map", "0:v:0"]
        if !audio.isEmpty { arguments += ["-map", "1:a:0", "-c:a", "pcm_s16le"] }
        // Zeitstempel neu zählen, damit an den Nahtstellen keine Rundungsfehler bleiben.
        arguments += ["-c:v", "copy", "-bsf:v", "setts=ts=N*\(rate.den)/(\(rate.num)*TB)",
                      "-video_track_timescale", String(timescale)]
        return arguments + ["-f", "mov", output.path]
    }

    /// Alles in einem Prozess: für kurze Clips und als Rückfallebene.
    func single(start: Int, count: Int?, output: URL) -> [String] {
        let audio = audioInput(start: start, count: count)
        var arguments = video(start: start, count: count)
        if !audio.isEmpty, let map = arguments.firstIndex(of: "-map") {
            arguments.insert(contentsOf: audio, at: map)
            arguments += ["-map", "1:a:0", "-c:a", "pcm_s16le"]
        }
        return arguments + ["-video_track_timescale", String(timescale), "-f", "mov", output.path]
    }

    var timescale: Int { info.frameRate.num < 1000 ? info.frameRate.num * 512 : info.frameRate.num }

    private func audioInput(start: Int, count: Int?) -> [String] {
        guard settings.includeAudio, info.hasAudio, case .movie(let url) = source else { return [] }
        var arguments: [String] = []
        if start > 0 { arguments += ["-ss", Self.time(info.frameRate.seconds(start))] }
        if let count { arguments += ["-t", Self.time(info.frameRate.seconds(count))] }
        return arguments + ["-i", url.path]
    }

    /// FFmpegs eigene VP8/VP9-Decoder verwerfen den Alphakanal, libvpx nicht.
    static func alphaDecoder(_ info: MediaInfo) -> [String] {
        guard info.hasAlpha else { return [] }
        switch info.codec {
        case "vp9": return ["-c:v", "libvpx-vp9"]
        case "vp8": return ["-c:v", "libvpx"]
        default: return []
        }
    }

    static func pictureFilters(_ info: MediaInfo, keepAlpha: Bool) -> [String] {
        var filters: [String] = []
        if info.isHDR {
            filters += ["zscale=t=linear:npl=203", "format=gbrpf32le", "zscale=p=bt709",
                        "tonemap=hable:desat=0", "zscale=t=bt709", "format=gbrp"]
        }
        // HAP arbeitet in 4×4-Blöcken; quadratische Pixel gleich mit herstellen.
        var scale = "scale=w='max(4,round(iw*sar/4)*4)':h='max(4,round(ih/4)*4)':flags=bicubic"
        // Ohne Angabe nimmt FFmpeg SD-Farben an, bei HD wäre das falsch.
        if info.isUntaggedYUV, !info.pixelFormat.hasPrefix("yuvj"), min(info.width, info.height) >= 720 {
            scale += ":in_color_matrix=bt709"
        }
        filters += [scale, "setsar=1"]
        if info.hasAlpha, !keepAlpha {
            // Sonst würden in durchsichtigen Bereichen versteckte Farben sichtbar.
            filters += ["format=gbrap", "premultiply=inplace=1"]
        }
        return filters + ["format=rgba"]
    }

    static func time(_ seconds: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), seconds)
    }
}
