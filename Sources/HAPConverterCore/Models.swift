import Foundation

/// Die HAP-Varianten, die FFmpeg kodieren kann.
public enum HapVariant: String, CaseIterable, Identifiable, Sendable {
    case hap
    case hapAlpha = "hap_alpha"
    case hapQ = "hap_q"

    public var id: String { rawValue }
    /// Wert für die FFmpeg-Option `-format`.
    public var ffmpegFormat: String { rawValue }
    public var hasAlpha: Bool { self == .hapAlpha }

    public var title: String {
        switch self {
        case .hap: "Hap"
        case .hapAlpha: "Hap Alpha"
        case .hapQ: "Hap Q"
        }
    }

    public var summary: String {
        switch self {
        case .hap: "Performance: kleinste Dateien, geringste Last beim Abspielen"
        case .hapAlpha: "Wie Hap, zusätzlich mit Transparenz"
        case .hapQ: "Beste Bildqualität, größere Dateien, ohne Transparenz"
        }
    }

    public var fileSuffix: String {
        switch self {
        case .hap: "_Hap"
        case .hapAlpha: "_HapAlpha"
        case .hapQ: "_HapQ"
        }
    }

    /// Texturgröße vor Snappy; zugleich praktisch die Obergrenze der Dateigröße.
    public var bytesPerPixel: Double { self == .hap ? 0.5 : 1.0 }
}

/// Bildrate als exakter Bruch, damit 29,97 fps nicht wegdriftet.
public struct FrameRate: Hashable, Sendable {
    public let num: Int
    public let den: Int

    public init(_ num: Int, _ den: Int = 1) {
        self.num = num
        self.den = den
    }

    /// Macht aus FFmpegs gerundeter Anzeige (z. B. 23.98) wieder den exakten Bruch.
    public init(approximating value: Double) {
        let whole = value.rounded()
        if abs(value - whole) < 0.004 {
            self.init(max(1, Int(whole)))
            return
        }
        let ntsc = value.rounded(.up)
        if ntsc >= 24, abs(value - ntsc * 1000 / 1001) < 0.006 {
            self.init(Int(ntsc) * 1000, 1001)
            return
        }
        self.init(max(1, Int((value * 100).rounded())), 100)
    }

    public var value: Double { Double(num) / Double(den) }
    public var ffmpeg: String { "\(num)/\(den)" }
    public func seconds(_ frames: Int) -> Double { Double(frames) * Double(den) / Double(num) }
}

public struct MediaInfo: Equatable, Sendable {
    public var videoStream: Int
    public var codec: String
    public var pixelFormat: String
    /// Anzeigegröße, Drehung ist schon berücksichtigt.
    public var width: Int
    public var height: Int
    public var frameRate: FrameRate
    /// Bei schwankender Bildrate wird nicht in Abschnitte geteilt.
    public var isVariableRate: Bool
    public var frameCount: Int
    public var hasAlpha: Bool
    public var hasAudio: Bool
    /// YUV ohne Angabe der Farbmatrix.
    public var isUntaggedYUV: Bool
    public var isHDR: Bool

    public var duration: Double { frameRate.seconds(frameCount) }
}

public enum MediaSource: Hashable, Sendable {
    case movie(URL)
    case sequence(ImageSequence)

    /// Datei, nach der Name und Zielordner bestimmt werden.
    public var primaryURL: URL {
        switch self {
        case .movie(let url): url
        case .sequence(let sequence): sequence.files[0]
        }
    }

    public var displayName: String {
        switch self {
        case .movie(let url): url.lastPathComponent
        case .sequence(let sequence): sequence.displayName
        }
    }

    public var outputBaseName: String {
        switch self {
        case .movie(let url): url.deletingPathExtension().lastPathComponent
        case .sequence(let sequence): sequence.baseName
        }
    }
}

public struct ConversionSettings: Equatable, Sendable {
    public var variant: HapVariant
    /// 0 = automatisch nach Auflösung.
    public var chunks: Int
    public var includeAudio: Bool

    public init(variant: HapVariant = .hapQ, chunks: Int = 0, includeAudio: Bool = true) {
        self.variant = variant
        self.chunks = chunks
        self.includeAudio = includeAudio
    }

    public func resolvedChunks(width: Int, height: Int) -> Int {
        if chunks > 0 { return min(chunks, 64) }
        let pixels = width * height
        if pixels <= 1920 * 1200 { return 1 }
        return pixels <= 4096 * 2304 ? 4 : 8
    }
}

public struct ConversionError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
