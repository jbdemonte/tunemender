import Foundation

/// The folders of a collection, built from the roots its albums already have. Nothing is read
/// from the disk: the paths in the index are enough.
public enum LibraryFolders {
    /// A place of the collection, as its albums know it now.
    public struct Source: Sendable, Equatable {
        public let id: String
        public let name: String
        /// Where the place is mounted now.
        public let path: String

        public init(id: String, name: String, path: String) {
            self.id = id
            self.name = name
            self.path = path
        }
    }

    /// A folder shown in the collection: its own albums, and the folders below it.
    public struct Folder: Identifiable, Sendable, Equatable {
        public let name: String
        public let path: String
        /// Albums lying directly in this folder.
        public var albums: [String]
        public var folders: [Folder]

        public var id: String { path }
        /// Albums in this folder and below it.
        public var count: Int { albums.count + folders.reduce(0) { $0 + $1.count } }
    }

    /// The folders at the top of one place of the collection.
    public struct Tree: Identifiable, Sendable, Equatable {
        public let sourceID: String
        public let sourceName: String
        public let path: String
        public var folders: [Folder]

        public var id: String { sourceID }
        /// Albums of the place.
        public var count: Int { folders.reduce(0) { $0 + $1.count } }
    }

    /// One folder while the tree is built.
    private final class Node {
        let name: String
        let path: String
        var albums: [String] = []
        var children: [String: Node] = [:]

        init(name: String, path: String) {
            self.name = name
            self.path = path
        }
    }

    static func clean(_ path: String) -> String {
        var text = path
        while text.count > 1 && text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private static func inside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    private static func ordered(_ first: Folder, _ second: Folder) -> Bool {
        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.path < second.path : order == .orderedAscending
    }

    /// The folders of each source that holds albums, the folders at its top.
    public static func tree(albums: [LibraryAlbum], sources: [Source]) -> [Tree] {
        let places = sources.map { Source(id: $0.id, name: $0.name, path: clean($0.path)) }
        var roots: [String: Node] = [:]
        for album in albums {
            let root = clean(album.root)
            guard let source = places.filter({ inside(root, $0.path) }).max(by: { $0.path.count < $1.path.count }) else { continue }
            let node: Node
            if let known = roots[source.id] { node = known }
            else {
                let created = Node(name: source.name, path: source.path)
                roots[source.id] = created
                node = created
            }
            let relative = root == source.path ? "" : String(root.dropFirst(source.path.count + 1))
            // The root of an album is its own folder: the album lies in the folder above it.
            let components = Array(relative.split(separator: "/").map(String.init)
                .filter { !$0.isEmpty && $0 != "." && $0 != ".." }.dropLast())
            var current = node
            var path = source.path
            for component in components {
                path = path == "/" ? "/" + component : path + "/" + component
                if let next = current.children[component] { current = next }
                else {
                    let next = Node(name: component, path: path)
                    current.children[component] = next
                    current = next
                }
            }
            current.albums.append(album.id)
        }
        return places.compactMap { source -> Tree? in
            guard let root = roots[source.id] else { return nil }
            let children = root.children.values.map { display($0) }.sorted { ordered($0, $1) }
            let folders: [Folder]
            if root.albums.isEmpty {
                folders = children
            } else {
                folders = [Folder(name: source.name, path: source.path, albums: root.albums, folders: children)]
            }
            return Tree(sourceID: source.id, sourceName: source.name, path: source.path, folders: folders.sorted { ordered($0, $1) })
        }
    }

    /// Folds a folder with no album and a single subfolder into it: "Rock / 70s".
    private static func display(_ node: Node) -> Folder {
        var name = node.name
        var path = node.path
        var albums = node.albums
        var children = node.children
        while albums.isEmpty, children.count == 1, let only = children.values.first {
            name += " / " + only.name
            path = only.path
            albums = only.albums
            children = only.children
        }
        let folders = children.values.map { display($0) }.sorted { ordered($0, $1) }
        return Folder(name: name, path: path, albums: albums, folders: folders)
    }

    /// Every album of the folder and of its subfolders, by artist, year, then title.
    public static func albums(under path: String, from albums: [LibraryAlbum]) -> [LibraryAlbum] {
        let base = clean(path)
        return albums.filter { inside(clean($0.root), base) }.sorted { first, second in
            let artist = first.artist.localizedStandardCompare(second.artist)
            if artist != .orderedSame { return artist == .orderedAscending }
            if first.year != second.year { return first.year < second.year }
            let title = first.title.localizedStandardCompare(second.title)
            return title == .orderedSame ? first.id < second.id : title == .orderedAscending
        }
    }

    public static func folder(at path: String, in trees: [Tree]) -> Folder? {
        let wanted = clean(path)
        for tree in trees {
            if let found = find(wanted, in: tree.folders) { return found }
        }
        return nil
    }

    private static func find(_ path: String, in folders: [Folder]) -> Folder? {
        for folder in folders {
            if folder.path == path { return folder }
            if let found = find(path, in: folder.folders) { return found }
        }
        return nil
    }

    /// The folder one level above `path`, or nil when it is at the top.
    public static func parent(of path: String, in trees: [Tree]) -> Folder? {
        let wanted = clean(path)
        for tree in trees {
            if let found = parent(of: wanted, in: tree.folders, above: nil) { return found }
        }
        return nil
    }

    private static func parent(of path: String, in folders: [Folder], above: Folder?) -> Folder? {
        for folder in folders {
            if folder.path == path { return above }
            if let found = parent(of: path, in: folder.folders, above: folder) { return found }
        }
        return nil
    }

    /// The place whose folder is `path` or holds it.
    public static func tree(containing path: String, in trees: [Tree]) -> Tree? {
        let wanted = clean(path)
        return trees.first { inside(wanted, clean($0.path)) }
    }
}
