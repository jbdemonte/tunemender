import Foundation

/// Only tagged, bounded metadata can leave the player. A path is never a fallback title.
public struct LyricQuery: Equatable, Sendable {
    public let artist, title, album: String
    public let seconds: Int

    public init?(artist: String, title: String, album: String, seconds: Double) {
        func field(_ text: String) -> String {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.utf8.count <= 512, !value.hasPrefix("/"), !value.hasPrefix("~/"),
                  !value.contains("://"), !value.contains("\\"), !value.contains("/Users/"),
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { return "" }
            return value
        }
        self.artist = field(artist)
        self.title = field(title)
        self.album = field(album)
        guard !self.artist.isEmpty, !self.title.isEmpty, (1...3600).contains(seconds) else { return nil }
        self.seconds = Int(seconds.rounded())
    }

    public var url: URL {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        var values = ["artist_name": artist, "track_name": title, "duration": String(seconds)]
        if !album.isEmpty { values["album_name"] = album }
        parts.queryItems = values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    public func matches(_ item: LyricRecord) -> Bool {
        func key(_ value: String) -> String {
            value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return key(artist) == key(item.artistName) && key(title) == key(item.trackName)
            && abs(item.duration - Double(seconds)) <= 2 && (item.instrumental || item.text != nil)
    }

    public func results(_ data: Data) throws -> [LyricRecord] {
        let records = try JSONDecoder().decode([LyricRecord].self, from: data)
        var seen = Set<Int>()
        return records.prefix(20).filter { matches($0) && seen.insert($0.id).inserted }
    }
}

public struct LyricRecord: Codable, Sendable, Identifiable {
    public let id: Int
    public let artistName, trackName: String
    public let albumName, syncedLyrics, plainLyrics: String?
    public let duration: Double
    public let instrumental: Bool

    public var text: String? {
        guard !instrumental else { return nil }
        return [syncedLyrics, plainLyrics].compactMap { $0 }.first {
            $0.utf8.count <= 512 * 1024 && !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// A cache entry is written only after a unique match or an explicit choice.
public struct LyricCache: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func file(_ query: LyricQuery) -> URL {
        folder.appendingPathComponent(ImageInspector.sha256(Data(query.url.absoluteString.utf8)) + ".json")
    }

    public func read(_ query: LyricQuery) -> LyricRecord? {
        let url = file(query)
        guard let meta = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              meta.isRegularFile == true, meta.isSymbolicLink != true, (meta.fileSize ?? .max) <= 2_000_000,
              let data = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(LyricRecord.self, from: data),
              query.matches(item) else { return nil }
        return item
    }

    public func save(_ item: LyricRecord, for query: LyricQuery) throws {
        guard query.matches(item) else { return }
        let bytes = try JSONEncoder().encode(item)
        guard bytes.count <= 2_000_000 else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: file(query), options: .atomic)
    }

    public func clear() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        where item.pathExtension == "json" && item.deletingPathExtension().lastPathComponent.count == 64 &&
                item.deletingPathExtension().lastPathComponent.allSatisfy(\.isHexDigit) {
            if try item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                try FileManager.default.removeItem(at: item)
            }
        }
    }
}

/// Every new track and every cancellation invalidates previous network work.
/// A manual press is a single explicit request. Only an opted-in playing track
/// can start an automatic request, once, and only after checking local sources.
public struct LyricLookupGate: Sendable {
    private var generation = UUID()
    private var tried = false

    public init() {}

    public mutating func begin(manual: Bool, optedIn: Bool, played: Bool, missing: Bool) -> UUID? {
        guard missing, manual || (optedIn && played && !tried) else { return nil }
        tried = true
        generation = UUID()
        return generation
    }

    public mutating func cancel() { generation = UUID() }

    public func accepts(_ response: UUID) -> Bool { response == generation }
}
