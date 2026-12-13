import Foundation

/// What a destination holds, for a sending: its albums by match key and by title, and the tracks under
/// each folder of its top.
public struct DriveHoldings: Sendable {
    public struct Entry: Sendable {
        /// The keys under which this album of the drive is the same as one of the collection.
        public var keys: [String]
        /// Its folder at the top of the drive, in lower case; nil right at the top.
        public var folder: String?
        public var tracks: Int
        /// Its title, normalized: the albums of a title are known by it.
        public var title: String?

        public init(keys: [String], folder: String?, tracks: Int, title: String? = nil) {
            self.keys = keys; self.folder = folder; self.tracks = tracks; self.title = title
        }
    }

    /// Changed only through `add` and `replace`, which keep the index in step.
    public private(set) var entries: [Entry] = []
    /// The most tracks an album of the drive has, by match key.
    public private(set) var counts: [String: Int] = [:]
    /// The match keys of the albums that bear each title.
    public private(set) var titles: [String: Set<String>] = [:]
    /// The tracks under each folder of the top of the drive, by its name in lower case.
    public private(set) var inFolders: [String: Int] = [:]
    /// Where each key is among the entries.
    private var index: [String: [Int]] = [:]

    public init() {}

    /// Notes an album of the drive.
    public mutating func add(_ entry: Entry) {
        for key in entry.keys {
            counts[key] = max(counts[key] ?? 0, entry.tracks)
            index[key, default: []].append(entries.count)
        }
        if let folder = entry.folder { inFolders[folder, default: 0] += entry.tracks }
        if let title = entry.title, let key = entry.keys.first { titles[title, default: []].insert(key) }
        entries.append(entry)
    }

    /// What a folder of the top holds now, in place of all that was known of it (its tracks, its title): an
    /// album just copied there, in full or in part (one cut short before and completed, never counted twice).
    public mutating func replace(_ entry: Entry) {
        guard let folder = entry.folder else { add(entry); return }
        let kept = entries.filter { $0.folder != folder }
        entries = []; counts = [:]; inFolders = [:]; index = [:]; titles = [:]
        for old in kept { add(old) }
        add(entry)
    }

    /// `root`: where albums are sent on that drive. `renamed`: album names written to tell an album from
    /// another of the same title, by the match key of the album under its new name.
    public init(_ albums: [Album], root: URL?, renamed: [String: String]) {
        let base = root.map { MusicSource.slashed($0.standardizedFileURL.path) }
        for album in albums {
            let keys = DriveHoldings.keys(album, renamed: renamed)
            let path = album.folder.standardizedFileURL.path
            var folder: String?
            if let base, path.hasPrefix(base), let top = path.dropFirst(base.count).split(separator: "/").first { folder = top.lowercased() }
            add(Entry(keys: keys, folder: folder, tracks: album.tracks.count, title: LibraryGrouper.normalize(album.displayName)))
        }
    }

    /// The keys under which an album of a drive is the same as one of the collection: its own, then the one
    /// of the title it had before it was told apart from another album of the same title.
    public static func keys(_ album: Album, renamed: [String: String]) -> [String] {
        let title = album.displayName, artist = album.displayArtist
        var keys = [LibraryGrouper.matchKey(title: title, artist: artist)]
        let plain = SameTitle.plain(title, artist: artist, year: album.year)
        if plain != title { keys.append(LibraryGrouper.matchKey(title: plain, artist: artist)) }
        if let old = renamed[keys[0]] { keys.append(LibraryGrouper.matchKey(title: old, artist: artist)) }
        return keys
    }

    /// How many tracks of an album (`matchKey`) the drive holds: those in the folder it was given there
    /// (`own`, when it was given one still there); otherwise as many as the album of the drive that bears its
    /// title has, leaving out the folders given to other albums (`others`, in lower case). Another edition of
    /// the same title, sent before or after, never makes it there.
    public func tracks(of matchKey: String, own: String?, others: Set<String>) -> Int {
        tracks(of: matchKey, own: own, isOthers: others.contains)
    }

    /// The same, `isOthers` telling whether a folder (in lower case) was given to another album: asked only
    /// of the folders that hold an album of that key.
    public func tracks(of matchKey: String, own: String?, isOthers: (String) -> Bool) -> Int {
        if let own { return inFolders[own.lowercased()] ?? 0 }
        return (index[matchKey] ?? []).map { entries[$0] }.filter { !($0.folder.map(isOthers) ?? false) }.map(\.tracks).max() ?? 0
    }
}

/// The top of a destination, looked at once: every name there, and its real folders (not links) with what
/// tells each apart (when it was made, to the finest the disk keeps, and its file number). A folder given to an
/// album is known again by these; one made since under its name (the first deleted), or a link, is not.
public struct DriveFolders: Sendable {
    /// What an entry of the top is.
    public enum Seen: Equatable, Sendable {
        /// A real folder, told apart by this.
        case folder(String)
        /// A file or a link.
        case other
        /// Nothing under that name.
        case gone
        /// Not told: its properties could not be read, or the disk does not tell this folder apart.
        case unsure
    }

    /// Every name at the top, in lower case: files, links and entries that could not be read included.
    public private(set) var names: Set<String> = []
    /// The real folders told apart, by name in lower case: their name as written, and what tells them apart.
    public private(set) var folders: [String: (name: String, made: String)] = [:]
    /// The names whose entry could not be told: never taken for a folder given before, nor as gone.
    public private(set) var unsure: Set<String> = []

    public init() {}

    /// Throws when the top cannot be read: nothing is then taken as gone.
    public static func look(_ root: URL) throws -> DriveFolders {
        var found = DriveFolders()
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [], options: []) {
            found.note(url)
        }
        return found
    }

    /// What an entry is now, read from the disk itself (never from what a URL kept of an earlier read):
    /// a real folder is told apart by when it was made, to the finest the disk keeps, and its file number.
    public static func seen(_ url: URL) -> Seen {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return errno == ENOENT ? .gone : .unsure }
        guard info.st_mode & S_IFMT == S_IFDIR else { return .other }
        let made = info.st_birthtimespec
        guard made.tv_sec > 0, info.st_ino != 0 else { return .unsure }
        return .folder("\(made.tv_sec).\(made.tv_nsec)#\(info.st_ino)")
    }

    /// What tells a real folder apart while a copy runs (its disk, its number, when it was made), even on a
    /// disk that keeps no date: never kept for later. Nil when the path is not a real folder now.
    public static func pin(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec).\(info.st_birthtimespec.tv_nsec)"
    }

    /// Notes one entry of the top: a folder just made by a copy, or one found by `look`.
    public mutating func note(_ url: URL) { note(url.lastPathComponent, as: DriveFolders.seen(url)) }

    /// Notes one entry of the top as it was seen.
    public mutating func note(_ name: String, as seen: Seen) {
        let lower = name.lowercased()
        folders[lower] = nil; unsure.remove(lower); names.remove(lower)
        switch seen {
        case .folder(let made): names.insert(lower); folders[lower] = (name, made)
        case .unsure: names.insert(lower); unsure.insert(lower)
        case .other: names.insert(lower)
        case .gone: break
        }
    }

    /// True when the name (lower case) is a real folder at the top, or could not be told: a link, a file or
    /// a name gone never holds an album of the drive.
    public func isFolder(_ name: String) -> Bool { folders[name] != nil || unsure.contains(name) }

    /// What to keep of a folder given to an album: its name and what tells it apart. Nil when it is not a
    /// folder, or when the disk does not tell it apart.
    public func mark(_ name: String) -> String? {
        guard let folder = folders[name.lowercased()] else { return nil }
        return folder.name + "\u{1}" + folder.made
    }

    /// The folder a mark designates, when it is still that very folder.
    public func folder(marked mark: String) -> String? {
        let parts = mark.components(separatedBy: "\u{1}")
        guard parts.count == 2, let folder = folders[parts[0].lowercased()], folder.made == parts[1] else { return nil }
        return folder.name
    }

    /// True when a mark is known not to designate a folder there any more: its name gone, or another
    /// folder, a file or a link in its place. Not when that entry could not be told.
    public func lost(_ mark: String) -> Bool {
        guard folder(marked: mark) == nil else { return false }
        return !unsure.contains(mark.components(separatedBy: "\u{1}")[0].lowercased())
    }

    /// The identity of a folder in a mark (when it was made, and its number).
    public static func made(_ mark: String) -> String? {
        let parts = mark.components(separatedBy: "\u{1}")
        return parts.count == 2 ? parts[1] : nil
    }
}
