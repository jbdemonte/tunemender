import Foundation

/// A snapshot of the music shared by the listening queue and the booth. Navigation stays local to each.
public final class BrowserCatalog {
    public enum Source: String, CaseIterable { case all, albums, artists, genres, playlists, played }

    public struct Group: Identifiable {
        public let id: String
        public let name: String
        public var detail = ""
    }

    /// Playlist rows keep their entry identity even when several resolve to the same file.
    public struct Row: Identifiable {
        public let id: String
        public let track: LibraryTrack
        public init(_ track: LibraryTrack) { self.id = track.path; self.track = track }
        fileprivate init(_ entry: PlaylistEntry, _ track: LibraryTrack) { id = entry.id.uuidString; self.track = track }
    }

    public static let rowLimit = 1500
    public var tracks: [LibraryTrack] = [] {
        didSet {
            byPath = Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            folded.removeAll()
        }
    }
    public var albums: [LibraryAlbum] = [] {
        didSet {
            byAlbum = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
            sortedAlbums = nil
        }
    }
    public var artists: [LibraryArtist] = []
    public var playlists: [Playlist] = []
    public private(set) var byPath: [String: LibraryTrack] = [:]
    public private(set) var byAlbum: [String: LibraryAlbum] = [:]
    private var sortedAlbums: [LibraryAlbum]?
    private var grid: [LibraryAlbum] {
        if let sortedAlbums { return sortedAlbums }
        let sorted = albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        sortedAlbums = sorted
        return sorted
    }
    private var folded: [String: String] = [:]

    public init() {}

    public func groups(in source: Source) -> [Group] {
        switch source {
        case .all, .played: return []
        case .albums: return albums.map { Group(id: $0.id, name: $0.title, detail: $0.artist) }
        case .artists: return artists.map { Group(id: $0.id, name: $0.name) }
        case .genres:
            let present = Set(albums.map(\.genre))
            return (Genres.families + [Genres.none]).filter(present.contains).map { Group(id: $0, name: $0) }
        case .playlists: return playlists.map { Group(id: $0.id.uuidString, name: $0.name, detail: counted($0.entries.count, "track", "tracks")) }
        }
    }

    /// Albums of an artist include guest appearances. The player opens and adds whole albums.
    public func albums(in source: Source, group: String?, orderedByTitle: Bool) -> [LibraryAlbum] {
        let list = orderedByTitle ? grid : albums
        guard let group else { return list }
        switch source {
        case .albums: return byAlbum[group].map { [$0] } ?? []
        case .artists:
            guard let artist = artists.first(where: { $0.id == group }) else { return [] }
            let ids = Set(artist.albums + artist.appearsOn)
            return list.filter { ids.contains($0.id) }
        case .genres: return list.filter { $0.genre == group }
        default: return []
        }
    }

    public func playlistRows(_ group: String?) -> (rows: [Row], missing: Int) {
        guard let list = playlists.first(where: { $0.id.uuidString == group }) else { return ([], 0) }
        let rows = list.entries.compactMap { entry in
            PlaylistStore.resolve(entry, byPath: byPath, all: tracks).map { Row(entry, $0) }
        }
        return (rows, list.entries.count - rows.count)
    }

    /// Flat source used by the booth. On a guest album it lists just that artist's tracks.
    public func tracks(in source: Source, group: String?) -> [LibraryTrack] {
        switch source {
        case .all: return tracks
        case .played: return [] // Session history belongs to the booth.
        case .playlists: return playlistRows(group).rows.map(\.track)
        case .genres where group == nil, .artists where group == nil: return tracks
        case .artists:
            guard let artist = artists.first(where: { $0.id == group }) else { return tracks }
            let own = Set(artist.albums)
            return albums(in: source, group: group, orderedByTitle: false).flatMap { album in
                own.contains(album.id) ? album.tracks : album.tracks.filter { LibraryBrowse.artistKey(LibraryGrouper.primaryArtist($0.artist)) == artist.id }
            }
        case .albums, .genres: return albums(in: source, group: group, orderedByTitle: false).flatMap(\.tracks)
        }
    }

    public static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Each file appears once in a search or booth table. Limit after sorting when a column is active.
    public func matching(_ pool: [LibraryTrack], words: [Substring], limit: Int? = nil) -> [LibraryTrack] {
        if let limit, limit <= 0 { return [] }
        var seen = Set<String>(), found: [LibraryTrack] = []
        for track in pool where seen.insert(track.path).inserted {
            if !words.isEmpty {
                let text = folded[track.path] ?? {
                    let value = Self.plain([track.title, track.artist, track.album, track.fileName].joined(separator: " "))
                    if byPath[track.path] != nil { folded[track.path] = value }
                    return value
                }()
                guard words.allSatisfy({ text.contains($0) }) else { continue }
            }
            found.append(track)
            if found.count == limit { break }
        }
        return found
    }
}
