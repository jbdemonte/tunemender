import Foundation

public enum AudioKind: String, Sendable, Codable, CaseIterable {
    case mp3, flac, m4a
    /// Ogg Vorbis and Opus: tags are read, never written; few players read them.
    case ogg, retro
    /// WAV, AIFF, WMA, WavPack, DSD and the other formats of the collection: read, never written.
    case other

    /// The name people know the format by.
    public var label: String {
        switch self {
        case .mp3: return "MP3"
        case .flac: return "FLAC"
        case .m4a: return "M4A (AAC, Apple Lossless)"
        case .ogg: return "OGG, Opus"
        case .retro: return L("Console music and tracker modules")
        case .other: return L("Other audio formats")
        }
    }

    public static func from(extension ext: String) -> AudioKind? {
        let ext = ext.lowercased()
        switch ext {
        case "mp3": return .mp3
        case "flac": return .flac
        case "m4a": return .m4a
        case "ogg", "opus", "oga": return .ogg
        default:
            if RetroMusic.extensions.contains(ext) { return .retro }
            if OpenedFiles.playOnlyExtensions.contains(ext) || OpenedFiles.pipedExtensions.contains(ext) { return .other }
            return nil
        }
    }

    /// The formats a drive may hold. Console music and the other read-only formats are converted or
    /// left alone; they are never written where they are.
    public static let driveFormats = allCases.filter { $0 != .retro && $0 != .other }
    public var isWritable: Bool { self != .ogg && self != .retro && self != .other }
    public static let unsupportedExtensions: Set<String> = ["wma", "wav", "aac"]
}

/// A picture embedded in a track. The bytes live once per album in `Album.pictureData`.
public struct PictureRef: Equatable, Sendable {
    public let hash: String
    public let mime: String
    public let type: String
    public let info: ImageInfo
    public let byteCount: Int

    /// MP4 covers carry no type; they count as front covers.
    public var isFrontCover: Bool { type.isEmpty || type == "Front Cover" }
}

public struct Track: Identifiable, Sendable {
    public var id: URL { cue.map { CueTrack.identity(url, $0.index) } ?? RetroTrack.identity(url, retro?.index) }
    public var trackKey: String { serverItem?.identity.absoluteString ?? cue.map { CueTrack.key(url.path, $0.index) } ?? RetroTrack.key(url.path, retro?.index) }
    public var retro: RetroTrack? = nil
    /// A track inside one file, named by a CUE sheet. The file itself is never written.
    public var cue: CueTrack? = nil
    public var genre: String? = nil
    public var playbackMilliseconds: Int { cue?.milliseconds ?? retro?.playbackMilliseconds ?? lengthMilliseconds }
    public let url: URL
    public let kind: AudioKind
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var trackNumber: String
    public var year: String
    public let sampleRate: Int
    public let lengthMilliseconds: Int
    /// Average bitrate in kbit/s and size in bytes, 0 when unknown.
    public var bitrate = 0
    public var fileSize: Int64 = 0
    public let flacHasID3v2: Bool
    public let pictures: [PictureRef]
    public var discNumber = ""
    /// Opened from the Finder in a format the app only plays; `kind` then means nothing.
    public var playOnly = false
    public var isVideo = false
    public var serverItem: ServerItem? = nil
    public var isMIDI: Bool {
        url.isFileURL && OpenedFiles.midiExtensions.contains(url.pathExtension.lowercased())
    }

    /// Exactly one canonical front cover.
    public var hasConformingCover: Bool {
        pictures.count == 1 && pictures[0].isFrontCover && pictures[0].info.isCanonical && Cover.fits(pictures[0].byteCount)
    }
}

public enum Severity: Int, Comparable, Sendable {
    case ok = 0, info, warning, blocking
    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .ok: return L("OK")
        case .info: return L("info")
        case .warning: return L("warning")
        case .blocking: return L("blocking")
        }
    }
}

public enum DiagnosticCode: String, Sendable {
    case coverMissing, coverTooLarge, coverPartial, needsConversion, coverTooHeavy
    case coverDamaged, coverInconsistent, albumTagInconsistent, missingTags
    case coverNotCanonical, flacWithID3, unsupportedFiles
    /// Disc numbers on some files of an album numbered straight through.
    case numbering
    /// Another album of the drive bears the same album tag: set by `SameTitle`, which sees them all.
    case sameTitle
}

public struct Diagnostic: Identifiable, Equatable, Sendable {
    public var id: DiagnosticCode { code }
    public let code: DiagnosticCode
    public let severity: Severity
    public let message: String
}

public struct Album: Identifiable, Sendable {
    public var id: URL { folder }
    public let folder: URL
    public var tracks: [Track]
    /// Files TagLib could not open.
    public var unreadable: [URL]
    public var unsupportedFileCount: Int
    /// Distinct embedded pictures, keyed by SHA-256.
    public var pictureData: [String: Data]
    public var diagnostics: [Diagnostic] = []

    public var severity: Severity { diagnostics.map(\.severity).max() ?? .ok }
    public func has(_ code: DiagnosticCode) -> Bool { diagnostics.contains { $0.code == code } }

    /// Most common value of a tag among the tracks, ignoring empty values.
    func majority(_ keyPath: KeyPath<Track, String>) -> String {
        var counts: [String: Int] = [:]
        for track in tracks where !track[keyPath: keyPath].isEmpty { counts[track[keyPath: keyPath], default: 0] += 1 }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    public var displayName: String {
        let name = majority(\.album)
        return name.isEmpty ? folder.lastPathComponent : name
    }

    public var displayArtist: String {
        let albumArtist = majority(\.albumArtist)
        if !albumArtist.isEmpty { return albumArtist }
        let artists = Set(tracks.map(\.artist).filter { !$0.isEmpty })
        return artists.count == 1 ? artists.first! : (artists.isEmpty ? "" : LibraryGrouper.variousArtists)
    }

    public var year: String { majority(\.year) }

    /// The embedded picture carried by the most tracks; ties go to the largest in pixels.
    public var mainPicture: PictureRef? {
        var counts: [String: (ref: PictureRef, count: Int)] = [:]
        for track in tracks {
            guard let first = track.pictures.first else { continue }
            counts[first.hash, default: (first, 0)].count += 1
        }
        return counts.values.max { a, b in
            let areaA = a.ref.info.width * a.ref.info.height, areaB = b.ref.info.width * b.ref.info.height
            return (a.count, areaA, b.ref.hash) < (b.count, areaB, a.ref.hash)
        }?.ref
    }

    public var mainPictureData: Data? { mainPicture.flatMap { pictureData[$0.hash] } }
}
