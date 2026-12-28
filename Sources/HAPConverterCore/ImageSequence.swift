import Foundation

/// Nummerierte Einzelbilder, z. B. `shot_0001.png` … `shot_0250.png`.
public struct ImageSequence: Hashable, Sendable {
    public let prefix: String
    public let files: [URL]
    public let firstNumber: Int
    public let lastNumber: Int

    public static let imageExtensions: Set<String> = ["png", "tif", "tiff", "jpg", "jpeg", "tga", "bmp"]

    public var missingFrames: Int { lastNumber - firstNumber + 1 - files.count }
    public var baseName: String {
        let trimmed = prefix.trimmingCharacters(in: CharacterSet(charactersIn: " _-."))
        return trimmed.isEmpty ? files[0].deletingLastPathComponent().lastPathComponent : trimmed
    }
    public var displayName: String { "\(baseName) [\(firstNumber)–\(lastNumber)].\(files[0].pathExtension)" }

    public static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// Zerlegt `shot_0012.png` in Präfix und Nummer.
    static func split(_ url: URL) -> (prefix: String, number: Int)? {
        let stem = url.deletingPathExtension().lastPathComponent
        let digits = String(stem.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        return (String(stem.dropLast(digits.count)), number)
    }

    /// Fasst Bilddateien nach Ordner, Präfix und Endung zu Sequenzen zusammen.
    public static func group(_ urls: [URL]) -> [ImageSequence] {
        struct Key: Hashable { let folder, prefix, ext: String }
        var groups: [Key: [Int: URL]] = [:]
        for url in urls where isImage(url) {
            guard let (prefix, number) = split(url) else { continue }
            let key = Key(folder: url.deletingLastPathComponent().path, prefix: prefix, ext: url.pathExtension.lowercased())
            groups[key, default: [:]][number] = url
        }
        return groups
            .map { key, frames in
                let numbers = frames.keys.sorted()
                return ImageSequence(prefix: key.prefix, files: numbers.map { frames[$0]! },
                                     firstNumber: numbers.first!, lastNumber: numbers.last!)
            }
            .sorted { $0.files[0].path.localizedStandardCompare($1.files[0].path) == .orderedAscending }
    }

    /// Findet zu einem einzelnen Bild die ganze Sequenz im selben Ordner.
    public static func containing(_ url: URL) -> ImageSequence? {
        guard let (prefix, _) = split(url) else { return nil }
        let ext = url.pathExtension.lowercased()
        let siblings = (try? FileManager.default.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return group(siblings.filter { $0.pathExtension.lowercased() == ext && split($0)?.prefix == prefix }).first
    }
}

/// Übersetzt abgelegte Dateien und Ordner in Quellen.
public enum SourceScanner {
    static let movieExtensions: Set<String> = [
        "mov", "mp4", "m4v", "mkv", "webm", "avi", "mxf", "mpg", "mpeg", "m2v", "ts", "mts", "m2ts",
        "wmv", "flv", "gif", "dv", "ogv", "3gp",
    ]

    /// Einzelne Dateien werden immer versucht, in Ordnern zählen nur bekannte Endungen.
    public static func scan(_ urls: [URL]) -> [MediaSource] {
        var result: [MediaSource] = []
        func add(_ source: MediaSource) {
            if !result.contains(source) { result.append(source) }
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                var movies: [URL] = [], images: [URL] = []
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = walker?.nextObject() as? URL {
                    if ImageSequence.isImage(file) { images.append(file) }
                    else if movieExtensions.contains(file.pathExtension.lowercased()) { movies.append(file) }
                }
                movies.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }.forEach { add(.movie($0)) }
                ImageSequence.group(images).forEach { add(.sequence($0)) }
            } else if ImageSequence.isImage(url) {
                // Viele Bilder derselben Sequenz: den Ordner nur einmal lesen.
                let known = result.contains { if case .sequence(let s) = $0 { s.files.contains(url) } else { false } }
                if known { continue }
                add(ImageSequence.containing(url).map(MediaSource.sequence) ?? .movie(url))
            } else {
                add(.movie(url))
            }
        }
        return result
    }
}
