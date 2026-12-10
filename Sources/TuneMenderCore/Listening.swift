import Foundation

/// What the app remembers of listening: the favorites and the history. Both are kept in one file of
/// the app's own folder; nothing is written in the collection nor on a drive.
public struct Listening: Codable, Equatable, Sendable {
    public static let favoritesID = UUID(uuidString: "00000000-0000-4000-8000-00000000FA50")!
    public static let historyID   = UUID(uuidString: "00000000-0000-4000-8000-0000000041E5")!
    public static let historyLimit = 500

    /// One listen of one track: the track as it was then, and when it was heard.
    public struct Play: Codable, Equatable, Sendable {
        public var entry: PlaylistEntry
        public var date: Date

        public init(entry: PlaylistEntry, date: Date) {
            self.entry = entry
            self.date = date
        }
    }

    /// The tracks marked with a heart, the most recent first.
    public private(set) var favorites: [PlaylistEntry]
    /// The tracks heard, the most recent first.
    public private(set) var history: [Play]
    /// The version of the file; only the first is read.
    private var version = 1

    public init() {
        favorites = []
        history = []
    }

    // MARK: What is known

    public func isFavorite(_ path: String) -> Bool {
        favorites.contains { $0.trackKey == path }
    }

    // MARK: Changes

    /// Adds the entry at the top, or takes it out. True when the track is a favorite after the call.
    @discardableResult
    public mutating func toggleFavorite(_ entry: PlaylistEntry) -> Bool {
        if let index = favorites.firstIndex(where: { $0.trackKey == entry.trackKey }) {
            favorites.remove(at: index)
            return false
        }
        favorites.insert(entry, at: 0)
        return true
    }

    public mutating func removeFavorite(path: String) {
        favorites.removeAll { $0.trackKey == path }
    }

    /// Puts a favorite back at `index` (bounded to the list); does nothing when the track is already one.
    public mutating func insertFavorite(_ entry: PlaylistEntry, at index: Int) {
        guard !isFavorite(entry.trackKey) else { return }
        favorites.insert(entry, at: min(max(index, 0), favorites.count))
    }

    /// Adds a listen at the top. The same track as the last one heard stays one line, its date updated.
    /// Beyond `historyLimit`, the oldest listens are forgotten.
    public mutating func played(_ entry: PlaylistEntry, at date: Date) {
        if let first = history.first, first.entry.trackKey == entry.trackKey {
            history[0].date = date
            return
        }
        history.insert(Play(entry: entry, date: date), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }

    public mutating func removePlay(id: UUID) {
        history.removeAll { $0.entry.id == id }
    }

    /// Puts a listen back at `index` (bounded); does nothing when a listen of the same `entry.id` is there.
    public mutating func insertPlay(_ play: Play, at index: Int) {
        guard !history.contains(where: { $0.entry.id == play.entry.id }) else { return }
        history.insert(play, at: min(max(index, 0), history.count))
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }

    public mutating func clearHistory() {
        history.removeAll()
    }

    // MARK: As playlists, to be shown with the same views

    /// The favorites as a playlist. `name` is given by the app, translated.
    public func favoritesList(named name: String) -> Playlist {
        Playlist(id: Self.favoritesID, name: name, entries: favorites)
    }

    /// The history as a playlist, the most recent listen first.
    public func historyList(named name: String) -> Playlist {
        Playlist(id: Self.historyID, name: name, entries: history.map(\.entry))
    }

    // MARK: The file

    private enum CodingKeys: String, CodingKey { case version, favorites, history }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard storedVersion == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container,
                                                   debugDescription: "Unknown version of the listening file")
        }
        favorites = try container.decode([PlaylistEntry].self, forKey: .favorites)
        history = try container.decode([Play].self, forKey: .history)
        version = 1
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(favorites, forKey: .favorites)
        try container.encode(history, forKey: .history)
    }

    /// Reads the file. One that is absent, unreadable or of another version gives an empty listening;
    /// the file is left where it is, so that nothing is erased before something is saved.
    public static func load(from file: URL) -> Listening {
        guard let data = try? Data(contentsOf: file),
              let listening = try? JSONDecoder().decode(Listening.self, from: data) else { return Listening() }
        return listening
    }

    /// Writes the file atomically.
    public func save(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    // MARK: Counting a listen

    /// Whether a listen of `seconds` is long enough to be kept: four minutes, or half the track.
    /// When the length is unknown, half a minute.
    public static func counts(heard seconds: Double, of duration: Double) -> Bool {
        if duration > 0 { return seconds >= 240 || seconds >= duration / 2 }
        return seconds >= 30
    }
}
