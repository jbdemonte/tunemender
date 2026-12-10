import Foundation

/// One track of a playlist: where its file was, and what it said of itself, kept to find it again
/// once the file has been moved or renamed.
public struct PlaylistEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var retro: RetroTrack?
    /// The passage of a file a CUE sheet names, when the entry is one of its tracks.
    public var cue: CueTrack?
    public var trackKey: String { cue.map { CueTrack.key(path, $0.index) } ?? RetroTrack.key(path, retro?.index) }
    public var path: String
    public var title: String
    public var artist: String
    public var album: String
    /// In milliseconds.
    public var duration: Int
    public var playbackMilliseconds: Int { cue?.milliseconds ?? retro?.playbackMilliseconds ?? duration }

    public init(id: UUID = UUID(), path: String, title: String = "", artist: String = "", album: String = "", duration: Int = 0,
                retro: RetroTrack? = nil, cue: CueTrack? = nil) {
        self.retro = retro
        self.cue = cue
        self.id = id; self.path = path; self.title = title; self.artist = artist; self.album = album; self.duration = duration
    }

    public init(_ track: LibraryTrack) {
        self.init(path: track.path, title: track.title, artist: track.artist, album: track.album, duration: track.duration,
                  retro: track.retro, cue: track.cue)
    }

    /// What is shown when the track says no title.
    public var shownTitle: String { title.isEmpty ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : title }
}

/// A named list of tracks of the collection, in the order they are to be played.
public struct Playlist: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var entries: [PlaylistEntry]

    public init(id: UUID = UUID(), name: String, entries: [PlaylistEntry] = []) {
        self.id = id; self.name = name; self.entries = entries
    }

    public var duration: Int { entries.reduce(0) { $0 + $1.playbackMilliseconds } }
}

/// The playlists of the user, kept in one file of the app's own folder. Nothing is written in the
/// collection nor on a drive.
public struct PlaylistStore: Equatable, Sendable {
    public private(set) var playlists: [Playlist] = []

    public init(_ playlists: [Playlist] = []) { self.playlists = playlists }

    // MARK: The file

    private struct File: Codable { var version = 1; var playlists: [Playlist] }

    /// Reads the file. One that cannot be read is put aside under another name and never written over:
    /// the app starts with no playlist rather than lose them for good.
    public static func load(from url: URL) -> PlaylistStore {
        guard let data = try? Data(contentsOf: url) else { return PlaylistStore() }
        if let file = try? JSONDecoder().decode(File.self, from: data) { return PlaylistStore(file.playlists) }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return PlaylistStore()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(File(playlists: playlists)).write(to: url, options: .atomic)
    }

    // MARK: Changes

    /// A name no other playlist has: "Mix", then "Mix 2", "Mix 3".
    public func free(_ wanted: String, except id: UUID? = nil) -> String {
        let base = wanted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Playlist" : wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(playlists.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    @discardableResult
    public mutating func add(named name: String, entries: [PlaylistEntry] = []) -> Playlist {
        let list = Playlist(name: free(name), entries: entries)
        playlists.append(list)
        return list
    }

    public mutating func rename(_ id: UUID, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = free(name, except: id)
    }

    public mutating func remove(_ id: UUID) { playlists.removeAll { $0.id == id } }

    @discardableResult
    public mutating func duplicate(_ id: UUID) -> Playlist? {
        guard let source = playlists.first(where: { $0.id == id }) else { return nil }
        // Entries get ids of their own: the two lists are then changed apart.
        return add(named: source.name, entries: source.entries.map { var entry = $0; entry.id = UUID(); return entry })
    }

    public mutating func append(_ entries: [PlaylistEntry], to id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].entries += entries.map { var entry = $0; entry.id = UUID(); return entry }
    }

    public mutating func removeEntries(_ entries: Set<UUID>, from id: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].entries.removeAll { entries.contains($0.id) }
    }

    /// Moves the entry at `source` so that it sits at `destination` of the list as it is before the move.
    public mutating func move(in id: UUID, from source: Int, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].entries = PlayOrder.moved(playlists[index].entries, from: source, to: destination)
    }

    // MARK: Finding the files again

    /// The track of the collection an entry stands for: the file where it was, else the one track that
    /// says the same title, artist and album and lasts as long (a file moved or renamed).
    public static func resolve(_ entry: PlaylistEntry, byPath: [String: LibraryTrack], all: [LibraryTrack]) -> LibraryTrack? {
        if let there = byPath[entry.trackKey] { return there }
        guard !entry.title.isEmpty else { return nil }
        let same = all.filter {
            $0.cue?.index == entry.cue?.index && $0.retro?.index == entry.retro?.index
                && $0.title == entry.title && $0.artist == entry.artist && $0.album == entry.album
                && abs($0.duration - entry.duration) <= 1500
        }
        return same.count == 1 ? same[0] : nil
    }
}

/// In which order the tracks of a list are played: as they come or shuffled, once or again.
/// The shuffle is an order laid over the list, not a change of the list: turned off, the list is as it was.
public struct PlayOrder: Equatable, Sendable {
    public enum Again: String, CaseIterable, Codable, Sendable { case off, all, one }

    /// The indexes of the list, in the order they are played.
    public private(set) var order: [Int]
    public private(set) var shuffled: Bool

    public init(count: Int, shuffled: Bool = false, first: Int? = nil) {
        var generator = SystemRandomNumberGenerator()
        self.init(count: count, shuffled: shuffled, first: first, using: &generator)
    }

    public init<G: RandomNumberGenerator>(count: Int, shuffled: Bool, first: Int?, using generator: inout G) {
        self.shuffled = shuffled
        order = Array(0..<max(0, count))
        if shuffled { shuffle(first: first, using: &generator) }
    }

    /// Shuffles, the track being played kept first: turning the shuffle on does not skip it.
    public mutating func shuffle<G: RandomNumberGenerator>(first: Int?, using generator: inout G) {
        shuffled = true
        order = Array(0..<order.count).shuffled(using: &generator)
        if let first, let place = order.firstIndex(of: first) { order.swapAt(0, place) }
    }

    public mutating func straighten() {
        shuffled = false
        order = Array(0..<order.count)
    }

    /// The track after `index`, among those `playable`; nil at the end without repeating.
    public mutating func next(after index: Int, again: Again, playable: (Int) -> Bool) -> Int? {
        var generator = SystemRandomNumberGenerator()
        return next(after: index, again: again, using: &generator, playable: playable)
    }

    public mutating func next<G: RandomNumberGenerator>(after index: Int, again: Again, using generator: inout G, playable: (Int) -> Bool) -> Int? {
        let place = order.firstIndex(of: index) ?? -1
        if let found = order.dropFirst(place + 1).first(where: playable) { return found }
        guard again == .all, order.contains(where: playable) else { return nil }
        // A new round: shuffled anew, and not starting with what has just been played when there is a choice.
        if shuffled {
            order.shuffle(using: &generator)
            if order.first == index, let other = order.indices.dropFirst().first(where: { playable(order[$0]) }) { order.swapAt(0, other) }
        }
        return order.first(where: playable)
    }

    public func previous(before index: Int, playable: (Int) -> Bool) -> Int? {
        guard let place = order.firstIndex(of: index) else { return nil }
        return order.prefix(place).last(where: playable)
    }

    public func hasNext(after index: Int, again: Again, playable: (Int) -> Bool) -> Bool {
        let place = order.firstIndex(of: index) ?? -1
        if order.dropFirst(place + 1).contains(where: playable) { return true }
        return again == .all && order.contains(where: playable)
    }

    // MARK: The list changes under the order

    /// `count` tracks came into the list at `index`. `after` names the track they are to follow in the
    /// order (played next); without it they are played last.
    public mutating func inserted(at index: Int, count: Int, after current: Int? = nil) {
        guard count > 0 else { return }
        order = order.map { $0 >= index ? $0 + count : $0 }
        let fresh = Array(index..<index + count)
        let moved = current.map { $0 >= index ? $0 + count : $0 }
        if let moved, let place = order.firstIndex(of: moved) { order.insert(contentsOf: fresh, at: place + 1) }
        else if shuffled || current != nil { order.append(contentsOf: fresh) }
        else { order = Array(0..<order.count + count) }
        if !shuffled { order.sort() }
    }

    public mutating func removed(at index: Int) {
        order.removeAll { $0 == index }
        order = order.map { $0 > index ? $0 - 1 : $0 }
    }

    /// The track at `source` now sits at `destination` (counted in the list before the move).
    public mutating func moved(from source: Int, to destination: Int) {
        let map = PlayOrder.moved(Array(0..<order.count), from: source, to: destination)
        reindex(keeping: map)
    }

    /// Each new position names an old one. A shuffle keeps its draw across moves and removals.
    mutating func reindex(keeping positions: [Int]) {
        guard shuffled else { order = Array(positions.indices); return }
        let newPlaces = Dictionary(uniqueKeysWithValues: positions.enumerated().map { ($0.element, $0.offset) })
        order = order.compactMap { newPlaces[$0] }
    }

    /// `items` with the one at `source` moved before what was at `destination`.
    public static func moved<T>(_ items: [T], from source: Int, to destination: Int) -> [T] {
        guard items.indices.contains(source), destination >= 0, destination <= items.count, destination != source, destination != source + 1 else { return items }
        var result = items
        let item = result.remove(at: source)
        result.insert(item, at: destination > source ? destination - 1 : destination)
        return result
    }
}
