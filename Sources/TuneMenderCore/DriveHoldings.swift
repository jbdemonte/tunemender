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

        public init(keys: [String], folder: String?, tracks: Int) {
            self.keys = keys; self.folder = folder; self.tracks = tracks
        }
    }

    public var entries: [Entry] = []
    /// The most tracks an album of the drive has, by match key.
    public var counts: [String: Int] = [:]
    /// The match keys of the albums that bear each title.
    public var titles: [String: Set<String>] = [:]
    /// The tracks under each folder of the top of the drive, by its name in lower case.
    public var inFolders: [String: Int] = [:]
    /// Where each key is among the entries.
    private var index: [String: [Int]] = [:]

    public init() {}

    /// Notes an album of the drive (one just copied there, for one).
    public mutating func add(_ entry: Entry) {
        for key in entry.keys {
            counts[key] = max(counts[key] ?? 0, entry.tracks)
            index[key, default: []].append(entries.count)
        }
        if let folder = entry.folder { inFolders[folder, default: 0] += entry.tracks }
        entries.append(entry)
    }

    /// `root`: where albums are sent on that drive. `renamed`: album names written to tell an album from
    /// another of the same title, by the match key of the album under its new name.
    public init(_ albums: [Album], root: URL?, renamed: [String: String]) {
        let base = root.map { MusicSource.slashed($0.standardizedFileURL.path) }
        for album in albums {
            let keys = DriveHoldings.keys(album, renamed: renamed)
            titles[LibraryGrouper.normalize(album.displayName), default: []].insert(keys[0])
            let path = album.folder.standardizedFileURL.path
            var folder: String?
            if let base, path.hasPrefix(base), let top = path.dropFirst(base.count).split(separator: "/").first { folder = top.lowercased() }
            add(Entry(keys: keys, folder: folder, tracks: album.tracks.count))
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
        if let own { return inFolders[own.lowercased()] ?? 0 }
        return (index[matchKey] ?? []).map { entries[$0] }.filter { !($0.folder.map(others.contains) ?? false) }.map(\.tracks).max() ?? 0
    }
}

/// The top of a destination, looked at once: every name there, and its real folders (not links) with what
/// tells each apart (when it was made, to the finest the disk keeps, and its file number). A folder given to an
/// album is known again by these; one made since under its name (the first deleted), or a link, is not.
public struct DriveFolders: Sendable {
    /// Every name at the top, in lower case: files, links and entries that could not be read included.
    public var names: Set<String> = []
    /// The real folders, by name in lower case: their name as written, and what tells them apart (nil when
    /// the disk would not say: such a folder is never known again by its mark).
    public var folders: [String: (name: String, made: String?)] = [:]
    /// False when an entry could not be read: nothing is then taken as gone because of this look.
    public var complete = true

    public init() {}

    /// Throws when the top cannot be read: nothing is then taken as gone.
    public static func look(_ root: URL) throws -> DriveFolders {
        var found = DriveFolders()
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: []) {
            found.note(url)
        }
        return found
    }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey, .fileIdentifierKey]

    /// Notes one entry of the top: a folder just made by a copy, or one found by `look`.
    public mutating func note(_ url: URL) {
        let name = url.lastPathComponent
        names.insert(name.lowercased())
        folders[name.lowercased()] = nil
        guard let values = try? url.resourceValues(forKeys: Set(DriveFolders.keys)) else {
            // Neither known as a folder nor as gone.
            complete = false
            return
        }
        guard values.isDirectory == true, values.isSymbolicLink != true else { return }
        var made: String?
        if let date = values.creationDate {
            made = "\(date.timeIntervalSinceReferenceDate)#\(values.fileIdentifier.map { "\($0)" } ?? "")"
        }
        folders[name.lowercased()] = (name, made)
    }

    /// What to keep of a folder given to an album: its name and what tells it apart. Nil when it is not a
    /// folder, or when the disk does not tell it apart.
    public func mark(_ name: String) -> String? {
        guard let folder = folders[name.lowercased()], let made = folder.made else { return nil }
        return folder.name + "\u{1}" + made
    }

    /// The folder a mark designates, when it is still that very folder.
    public func folder(marked mark: String) -> String? {
        let parts = mark.components(separatedBy: "\u{1}")
        guard parts.count == 2, let folder = folders[parts[0].lowercased()], let made = folder.made, made == parts[1] else { return nil }
        return folder.name
    }

    /// True when a mark is known not to designate a folder there any more: gone, or another one in its place.
    /// Unknown after an entry that could not be read.
    public func lost(_ mark: String) -> Bool {
        guard folder(marked: mark) == nil else { return false }
        let name = mark.components(separatedBy: "\u{1}")[0].lowercased()
        return complete || folders[name] != nil
    }
}
