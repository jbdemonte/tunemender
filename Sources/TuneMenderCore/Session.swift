import Foundation

/// What the player finds again at the next launch: its queue, the track it was on and where in it.
/// Nothing of it starts the sound: the player comes back paused.
public struct Session: Codable, Equatable, Sendable {
    /// One track of the queue, keeping everything needed to make it again without reading its file.
    /// Its pictures are not kept: the cover comes from the collection or the album folder.
    public struct Entry: Codable, Equatable, Sendable {
        public var retro: RetroTrack?
        /// The passage of a file a CUE sheet names, when the track is one of its tracks.
        public var cue: CueTrack?
        public var genre: String?
        public var path: String
        public var kind: AudioKind
        public var title: String
        public var artist: String
        public var album: String
        public var albumArtist: String
        public var trackNumber: String
        public var discNumber: String
        public var year: String
        public var sampleRate: Int
        public var lengthMilliseconds: Int
        public var bitrate: Int
        public var fileSize: Int64
        public var flacHasID3v2: Bool
        public var playOnly: Bool
        public var isVideo: Bool?
        public var serverItem: ServerItem?

        init(_ track: Track) {
            retro = track.retro
            cue = track.cue
            genre = track.genre
            serverItem = track.serverItem
            path = track.serverItem == nil ? track.url.path : ""
            kind = track.kind
            title = track.title
            artist = track.artist
            album = track.album
            albumArtist = track.albumArtist
            trackNumber = track.trackNumber
            discNumber = track.discNumber
            year = track.year
            sampleRate = track.sampleRate
            lengthMilliseconds = track.lengthMilliseconds
            bitrate = track.bitrate
            fileSize = track.fileSize
            flacHasID3v2 = track.flacHasID3v2
            playOnly = track.playOnly
            isVideo = track.isVideo ? true : nil
        }

        public var url: URL { serverItem?.identity ?? URL(fileURLWithPath: path, isDirectory: false) }

        /// The track as the queue had it. `pictures` is empty: the cover comes from elsewhere.
        public var track: Track {
            Track(retro: retro, cue: cue, genre: genre, url: url, kind: kind, title: title, artist: artist, album: album, albumArtist: albumArtist,
                  trackNumber: trackNumber, year: year, sampleRate: sampleRate,
                  lengthMilliseconds: lengthMilliseconds, bitrate: bitrate, fileSize: fileSize,
                  flacHasID3v2: flacHasID3v2, pictures: [], discNumber: discNumber, playOnly: playOnly, isVideo: isVideo ?? false,
                  serverItem: serverItem)
        }
    }

    public var entries: [Entry]
    /// The track the player was on.
    public var index: Int
    /// Seconds into that track.
    public var position: Double
    public var albumName: String
    /// The path of the album folder, when the queue is an album of the drive.
    public var albumFolder: String?
    public var libraryAlbumID: String?
    public var mixed: Bool
    /// The files that came from the Finder.
    public var finderPaths: [String]

    public init(tracks: [Track], index: Int, position: Double, albumName: String,
                albumFolder: URL?, libraryAlbumID: String?, mixed: Bool, finder: Set<URL>) {
        entries = tracks.map { Entry($0) }
        self.index = entries.indices.contains(index) ? index : 0
        self.position = Self.clamped(position, for: entries.indices.contains(self.index) ? entries[self.index] : nil)
        self.albumName = albumName
        self.albumFolder = albumFolder?.path
        self.libraryAlbumID = libraryAlbumID
        self.mixed = mixed
        // Sorted, so that the same set always makes the same file.
        finderPaths = finder.filter(\.isFileURL).map(\.path).sorted()
    }

    /// The tracks, as the queue had them. `pictures` is empty: the cover comes from elsewhere.
    public var tracks: [Track] { entries.map(\.track) }

    /// The session without the tracks that `exists` refuses; `index` follows the track the player was on.
    /// When that track is gone, the first one left after it, else the first of the queue, at 0.
    /// Nil when nothing is left.
    public func keeping(_ exists: (URL) -> Bool) -> Session? {
        let kept = entries.indices.filter { entries[$0].serverItem != nil || exists(entries[$0].url) }
        guard !kept.isEmpty else { return nil }
        var session = self
        session.entries = kept.map { entries[$0] }
        if let place = kept.firstIndex(of: index) {
            session.index = place
        } else {
            session.index = kept.first(where: { $0 > index }).flatMap { kept.firstIndex(of: $0) } ?? 0
            session.position = 0
        }
        return session
    }

    /// Nil when the file is absent or cannot be read.
    public static func load(from file: URL) -> Session? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    /// Writes the session atomically, making its folder when it is not there yet.
    public func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: file, options: .atomic)
    }

    /// `<dossier>/session.json`, in the folder where the application keeps its data.
    public static func file(in dataFolder: URL) -> URL {
        dataFolder.appendingPathComponent("session.json", isDirectory: false)
    }

    /// Between 0 and the length of the track; within five seconds of the end, the track starts over.
    private static func clamped(_ position: Double, for entry: Entry?) -> Double {
        guard let entry, position.isFinite else { return 0 }
        let duration = entry.cue.map { Double($0.milliseconds) / 1000 }
            ?? entry.retro?.timing.seconds ?? Double(entry.lengthMilliseconds) / 1000
        let clamped = min(max(position, 0), duration)
        return duration - clamped < 5 ? 0 : clamped
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case version, entries, index, position, albumName, albumFolder, libraryAlbumID, mixed, finderPaths
    }

    /// One entry whose kind may no longer be known: it is left out, the rest is kept.
    private struct KeptEntry: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) throws { entry = try? Entry(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container,
                                                   debugDescription: "Unknown session version \(version)")
        }
        entries = try container.decode([KeptEntry].self, forKey: .entries).compactMap(\.entry)
        let storedIndex = try container.decode(Int.self, forKey: .index)
        index = entries.indices.contains(storedIndex) ? storedIndex : 0
        let storedPosition = try container.decode(Double.self, forKey: .position)
        position = Self.clamped(storedPosition, for: entries.indices.contains(index) ? entries[index] : nil)
        albumName = try container.decode(String.self, forKey: .albumName)
        albumFolder = try container.decodeIfPresent(String.self, forKey: .albumFolder)
        libraryAlbumID = try container.decodeIfPresent(String.self, forKey: .libraryAlbumID)
        mixed = try container.decode(Bool.self, forKey: .mixed)
        finderPaths = try container.decode([String].self, forKey: .finderPaths)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .version)
        try container.encode(entries, forKey: .entries)
        try container.encode(index, forKey: .index)
        try container.encode(position, forKey: .position)
        try container.encode(albumName, forKey: .albumName)
        try container.encodeIfPresent(albumFolder, forKey: .albumFolder)
        try container.encodeIfPresent(libraryAlbumID, forKey: .libraryAlbumID)
        try container.encode(mixed, forKey: .mixed)
        try container.encode(finderPaths, forKey: .finderPaths)
    }
}
