import Foundation

public enum ConversionError: Error, LocalizedError {
    case ffmpegFailed(String)
    case unreadableSource
    case unreadableOutput
    case durationMismatch
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case .ffmpegFailed(let message): return "ffmpeg a échoué : \(message)"
        case .unreadableSource: return "Fichier source illisible"
        case .unreadableOutput: return "MP3 produit illisible"
        case .durationMismatch: return "La durée du MP3 ne correspond pas à l'original"
        case .saveFailed: return "Impossible d'enregistrer les tags du MP3"
        }
    }
}

/// OGG, FLAC or MP3 to MP3, through an external ffmpeg.
public struct Converter: Sendable {
    public let ffmpeg: URL
    public static let installHint = "Installez ffmpeg : brew install ffmpeg"

    public init(ffmpeg: URL) { self.ffmpeg = ffmpeg }

    /// Finds an ffmpeg that can encode MP3, or nil.
    public static func locate() -> Converter? {
        var candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        for directory in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
            candidates.append("\(directory)/ffmpeg")
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if let (status, output) = try? run(url, ["-hide_banner", "-encoders"]), status == 0, output.contains("libmp3lame") {
                return Converter(ffmpeg: url)
            }
        }
        return nil
    }

    static func run(_ executable: URL, _ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Converts `source` to an MP3 at `destination` (which must be on the Mac, not on the card),
    /// carrying over the text tags and one normalized cover.
    /// `cover` is the canonical picture to embed; nil reuses the source's own picture.
    /// `quality` is LAME's variable-bitrate level: 2 is about 190 kbit/s, 4 about 165, 5 about 130.
    public func convertToMP3(source: URL, destination: URL, cover: Data?, quality: Int = Profile.current.audioQuality.lameLevel) throws {
        let (status, output) = try Converter.run(ffmpeg, [
            "-nostdin", "-v", "error", "-y", "-i", source.path, "-vn",
            "-map_metadata", "0", "-map_metadata", "0:s:a:0",
            "-c:a", "libmp3lame", "-q:a", String(quality), "-id3v2_version", "3", destination.path,
        ])
        guard status == 0 else {
            throw ConversionError.ffmpegFailed(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let original = TagFile(url: source, readOnly: true) else { throw ConversionError.unreadableSource }
        defer { original.close() }
        guard let converted = TagFile(url: destination, readOnly: false) else { throw ConversionError.unreadableOutput }
        defer { converted.close() }
        guard abs(original.lengthMilliseconds - converted.lengthMilliseconds) <= 500 else {
            throw ConversionError.durationMismatch
        }
        for key in TagFile.textKeys {
            let value = original.property(key)
            if converted.property(key) != value { converted.setProperty(key, value) }
        }
        var picture = cover
        if picture == nil, let own = original.pictures().first?.data {
            picture = try? CoverNormalizer.normalize(own)
        }
        if let picture {
            let info = ImageInspector.inspect(picture)
            guard converted.setSinglePicture(picture, width: info.width, height: info.height) else {
                throw ConversionError.saveFailed
            }
        }
        guard converted.save() else { throw ConversionError.saveFailed }
    }
}
