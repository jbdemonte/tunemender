import Foundation

/// What tells one medium from another, whatever its mount point is called today.
public struct MediaIdentity: Codable, Hashable, Sendable {
    /// "volume" (volume UUID), "network" (protocol, host and share), "named" (name and size) or "mac" (startup disk).
    public var kind: String
    public var value: String

    public init(kind: String, value: String) { self.kind = kind; self.value = value }
}

/// A mounted volume, as far as recognising it goes.
public struct MountedVolume: Sendable, Equatable {
    public var url: URL
    public var uuid: String?
    /// Address the system would remount it from, for a network share.
    public var remount: URL?
    public var name: String
    public var capacity: Int64

    public init(url: URL, uuid: String? = nil, remount: URL? = nil, name: String = "", capacity: Int64 = 0) {
        self.url = url; self.uuid = uuid; self.remount = remount
        self.name = name.isEmpty ? url.lastPathComponent : name
        self.capacity = capacity
    }

    public var isStartupDisk: Bool { url.path == "/" }

    /// "smb://host/share": no user name, no password, host in lower case.
    public static func address(_ remount: URL) -> String? {
        guard var parts = URLComponents(url: remount, resolvingAgainstBaseURL: false), let host = parts.host, !host.isEmpty else { return nil }
        parts.user = nil
        parts.password = nil
        parts.host = host.lowercased()
        parts.scheme = parts.scheme?.lowercased()
        parts.query = nil
        parts.fragment = nil
        guard var text = parts.string else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    public var identity: MediaIdentity {
        if isStartupDisk { return MediaIdentity(kind: "mac", value: "") }
        if let uuid, !uuid.isEmpty { return MediaIdentity(kind: "volume", value: uuid) }
        if let remount, let address = MountedVolume.address(remount) { return MediaIdentity(kind: "network", value: address) }
        return MediaIdentity(kind: "named", value: "\(name)|\(capacity)")
    }

    public static func current() -> [MountedVolume] {
        let keys: [URLResourceKey] = [.volumeUUIDStringKey, .volumeURLForRemountingKey, .volumeNameKey, .volumeTotalCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return MountedVolume(url: url, uuid: values?.volumeUUIDString, remount: values?.volumeURLForRemounting,
                                 name: values?.volumeName ?? "", capacity: Int64(values?.volumeTotalCapacity ?? 0))
        }
    }
}

/// A place that holds music: a medium and a path inside it. Found again wherever the medium is mounted.
public struct MusicSource: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var media: MediaIdentity
    /// Path inside the medium, "" for the whole of it; no leading or trailing slash.
    public var subpath: String
    /// For display, and for a medium that is away.
    public var volumeName: String
    public var lastPath: String
    /// Address a network share can be mounted again from, without user name.
    public var remount: String?

    public init(id: UUID = UUID(), media: MediaIdentity, subpath: String, volumeName: String, lastPath: String, remount: String? = nil) {
        self.id = id; self.media = media; self.subpath = subpath; self.volumeName = volumeName; self.lastPath = lastPath; self.remount = remount
    }

    public static func slashed(_ path: String) -> String { path.hasSuffix("/") ? path : path + "/" }

    /// True when the two folders are the same, or one lies inside the other, links resolved.
    /// A drive is fixed, cleaned and converted in place: it must never share a file with the collection.
    public static func overlap(_ first: URL, _ second: URL) -> Bool {
        let a = slashed(first.resolvingSymlinksInPath().standardizedFileURL.path)
        let b = slashed(second.resolvingSymlinksInPath().standardizedFileURL.path)
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// The volume a folder lies on: the one with the longest mount point above it.
    public static func volume(of folder: URL, in volumes: [MountedVolume]) -> MountedVolume? {
        let path = slashed(folder.standardizedFileURL.path)
        return volumes.filter { path.hasPrefix(slashed($0.url.path)) }.max { $0.url.path.count < $1.url.path.count }
    }

    public static func make(folder: URL, volumes: [MountedVolume]) -> MusicSource? {
        guard let volume = volume(of: folder, in: volumes) else { return nil }
        let path = folder.standardizedFileURL.path
        let inside = String(path.dropFirst(min(path.count, slashed(volume.url.path).count)))
        return MusicSource(media: volume.identity, subpath: inside.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                           volumeName: volume.name, lastPath: path, remount: volume.remount.flatMap(MountedVolume.address))
    }

    /// Where the place is right now, or nil if its medium is away or its folder is gone.
    public func root(in volumes: [MountedVolume], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        guard let volume = volumes.first(where: { $0.identity == media }) else { return nil }
        let url = subpath.isEmpty ? volume.url : volume.url.appendingPathComponent(subpath, isDirectory: true)
        return exists(url.path) ? url : nil
    }

    /// "Music", or "Music › Rock/Live".
    public var label: String {
        let volume = volumeName.isEmpty ? (lastPath as NSString).lastPathComponent : volumeName
        return subpath.isEmpty ? volume : (media.kind == "mac" ? (subpath as NSString).lastPathComponent : "\(volume) › \(subpath)")
    }
}

/// The index of one place: its tracks, by path relative to its root, so that a new mount point changes nothing.
public enum SourceIndex {
    public static func file(for id: UUID, in directory: URL = LibraryIndex.supportDirectory) -> URL {
        directory.appendingPathComponent("source-\(id.uuidString).json")
    }

    /// Tracks with absolute paths under `root`.
    public static func load(_ id: UUID, root: URL, in directory: URL = LibraryIndex.supportDirectory) -> [LibraryTrack] {
        guard let data = try? Data(contentsOf: file(for: id, in: directory)),
              var tracks = try? JSONDecoder().decode([LibraryTrack].self, from: data) else { return [] }
        let prefix = MusicSource.slashed(root.path)
        for index in tracks.indices { tracks[index].path = prefix + tracks[index].path }
        return tracks
    }

    /// How many tracks the index of a place holds, without needing its medium.
    public static func count(_ id: UUID, in directory: URL = LibraryIndex.supportDirectory) -> Int {
        guard let data = try? Data(contentsOf: file(for: id, in: directory)) else { return 0 }
        return ((try? JSONDecoder().decode([LibraryTrack].self, from: data)) ?? []).count
    }

    /// Keeps the tracks lying under `root`, by relative path. The others are not this place's.
    public static func save(_ tracks: [LibraryTrack], id: UUID, root: URL, in directory: URL = LibraryIndex.supportDirectory) {
        var mine = under(root, tracks)
        let prefix = MusicSource.slashed(root.path)
        for index in mine.indices { mine[index].path = String(mine[index].path.dropFirst(prefix.count)) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(mine) { try? data.write(to: file(for: id, in: directory), options: .atomic) }
    }

    public static func under(_ root: URL, _ tracks: [LibraryTrack]) -> [LibraryTrack] {
        let prefix = MusicSource.slashed(root.path)
        return tracks.filter { $0.path.hasPrefix(prefix) }
    }

    public static func remove(_ id: UUID, in directory: URL = LibraryIndex.supportDirectory) {
        try? FileManager.default.removeItem(at: file(for: id, in: directory))
    }
}

/// Paths kept in settings (corrections by hand), written so that they survive a new mount point:
/// the root of a place becomes "§<its id>".
public enum PortablePaths {
    public static func pack(_ text: String, roots: [UUID: URL]) -> String {
        for (id, root) in roots.sorted(by: { $0.value.path.count > $1.value.path.count }) {
            let path = root.path
            if let range = text.range(of: path + "/") { return text.replacingCharacters(in: range, with: "§\(id.uuidString)/") }
            if text.hasSuffix(path) { return String(text.dropLast(path.count)) + "§\(id.uuidString)" }
            if let range = text.range(of: path + "|") { return text.replacingCharacters(in: range, with: "§\(id.uuidString)|") }
        }
        return text
    }

    public static func unpack(_ text: String, roots: [UUID: URL]) -> String {
        guard let mark = text.range(of: "§") else { return text }
        let id = String(text[mark.upperBound...].prefix(36))
        guard let uuid = UUID(uuidString: id), let root = roots[uuid] else { return text }
        return text.replacingOccurrences(of: "§" + id, with: root.path)
    }

    public static func pack(_ overrides: LibraryOverrides, roots: [UUID: URL]) -> LibraryOverrides {
        var packed = LibraryOverrides()
        packed.merged = Set(overrides.merged.map { pack($0, roots: roots) })
        packed.split = Set(overrides.split.map { pack($0, roots: roots) })
        packed.joined = overrides.joined.map { $0.map { pack($0, roots: roots) } }
        return packed
    }

    public static func unpack(_ overrides: LibraryOverrides, roots: [UUID: URL]) -> LibraryOverrides {
        var plain = LibraryOverrides()
        plain.merged = Set(overrides.merged.map { unpack($0, roots: roots) })
        plain.split = Set(overrides.split.map { unpack($0, roots: roots) })
        plain.joined = overrides.joined.map { $0.map { unpack($0, roots: roots) } }
        return plain
    }
}
