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

    public init() {}

    /// `root`: where albums are sent on that drive. `renamed`: album names written to tell an album from
    /// another of the same title, by the match key of the album under its new name.
    public init(_ albums: [Album], root: URL?, renamed: [String: String]) {
        let base = root.map { MusicSource.slashed($0.standardizedFileURL.path) }
        for album in albums {
            let keys = DriveHoldings.keys(album, renamed: renamed)
            for key in keys { counts[key] = max(counts[key] ?? 0, album.tracks.count) }
            titles[LibraryGrouper.normalize(album.displayName), default: []].insert(keys[0])
            let path = album.folder.standardizedFileURL.path
            var folder: String?
            if let base, path.hasPrefix(base), let top = path.dropFirst(base.count).split(separator: "/").first {
                folder = top.lowercased()
                inFolders[top.lowercased(), default: 0] += album.tracks.count
            }
            entries.append(Entry(keys: keys, folder: folder, tracks: album.tracks.count))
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
        return entries.filter { $0.keys.contains(matchKey) && !($0.folder.map(others.contains) ?? false) }.map(\.tracks).max() ?? 0
    }
}

/// The top of a destination, looked at once: every name there, and its real folders (not links) with when
/// each was made. A folder given to an album is known again by both; one made since under its name (the
/// first deleted) is not taken for it.
public struct DriveFolders: Sendable {
    /// Every name at the top, in lower case: files and links included.
    public var names: Set<String> = []
    /// The real folders, by name in lower case: their name as written, and when each was made.
    public var folders: [String: (name: String, made: String)] = [:]

    public init() {}

    /// Throws when the top cannot be read: nothing is then taken as gone.
    public static func look(_ root: URL) throws -> DriveFolders {
        var found = DriveFolders()
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey]
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: []) {
            found.note(url)
        }
        return found
    }

    /// Notes one entry of the top: a folder just made by a copy, or one found by `look`.
    public mutating func note(_ url: URL) {
        let name = url.lastPathComponent
        names.insert(name.lowercased())
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey])
        guard values?.isDirectory == true, values?.isSymbolicLink != true else { folders[name.lowercased()] = nil; return }
        folders[name.lowercased()] = (name, values?.creationDate.map { String(Int($0.timeIntervalSinceReferenceDate)) } ?? "")
    }

    /// What to keep of a folder given to an album: its name and when it was made. Nil when it is not a folder.
    public func mark(_ name: String) -> String? {
        folders[name.lowercased()].map { $0.name + "\u{1}" + $0.made }
    }

    /// The folder a mark designates, when it is still that very folder (a real folder, made when it was).
    public func folder(marked mark: String) -> String? {
        let parts = mark.components(separatedBy: "\u{1}")
        guard parts.count == 2, let folder = folders[parts[0].lowercased()], folder.made == parts[1] else { return nil }
        return folder.name
    }
}
