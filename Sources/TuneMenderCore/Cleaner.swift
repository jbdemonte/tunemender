import Foundation

/// Removes the hidden files macOS leaves on FAT volumes, which the car may list as unreadable tracks.
public enum Cleaner {
    static let untouchedDirectories: Set<String> = [".Spotlight-V100", ".Trashes", ".fseventsd"]

    /// How the copy of a file being replaced on the drive is named until it is checked: hidden, so that
    /// neither the scan nor a player takes a leftover for a track.
    static let stagingPrefix = ".tunemender-part-"

    /// A hidden copy made on a drive before it takes its name: it is published, and taken away again, only
    /// while it is that very file (a plain file, same device and number), never one put at its place since.
    struct HiddenCopy {
        let url: URL
        private var identity: (dev_t, ino_t)?
        init(_ url: URL) { self.url = url }
        /// Notes the file just made at `url`.
        mutating func made() {
            var info = stat()
            if lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG { identity = (info.st_dev, info.st_ino) }
        }
        var isStill: Bool {
            var info = stat()
            guard let identity, lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
            return info.st_dev == identity.0 && info.st_ino == identity.1
        }
        /// Taken away when `allowed` (the drive the job began on, its folder reached without a link) and
        /// still the file made; left where it is otherwise (one not known is never taken).
        func takeAway(_ allowed: Bool) { if allowed, isStill { try? FileManager.default.removeItem(at: url) } }
    }

    /// AppleDouble (`._*`) files, `.DS_Store` and leftovers of an interrupted conversion under `root`.
    /// `stopped` is asked at every folder: the files found so far are given back when it says yes.
    public static func junkFiles(under root: URL, stopped: (() -> Bool)? = nil) -> [URL] {
        var result: [URL] = []
        var folders = [root]
        while let folder = folders.popLast() {
            if stopped?() == true { break }
            for (count, name) in entryNames(of: folder).enumerated() {
                // A flat folder of thousands of files is not waited for either.
                if count % 64 == 63, stopped?() == true { break }
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if !untouchedDirectories.contains(name), !Scanner.isLink(url) { folders.append(url) }
                } else if name.hasPrefix("._") || name == ".DS_Store" || name.hasPrefix(stagingPrefix) {
                    result.append(url)
                }
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Music the card may hold, playable by the car or not: never treated as useless.
    static let audioExtensions: Set<String> = ["mp3", "flac", "m4a", "m4b", "mp4", "ogg", "oga", "opus", "wma", "wav", "aac", "aif", "aiff", "ape", "wv"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "tif", "tiff"]

    /// Playlists, lyrics and cue sheets: some players use them, they are never treated as useless.
    static let keptExtensions: Set<String> = ["m3u", "m3u8", "pls", "lrc", "cue"]

    /// Visible files that are not music (`.nfo`, logs, scans…), in the folders that hold music only:
    /// a folder with no audio file in it or below it is somebody's documents, and is left alone. At the root
    /// itself, files are looked at only when music sits right there. Images stay in `keepImagesIn`: folders of
    /// albums whose tracks still lack a cover, where a `cover.jpg` can serve to fix them.
    public static func uselessFiles(under root: URL, keepImagesIn: Set<URL> = []) -> [URL] {
        let keep = Set(keepImagesIn.map { $0.standardizedFileURL.path })
        var result: [URL] = []

        /// Returns true when `folder` holds audio, itself or below. `inMusic`: a parent already does.
        func visit(_ folder: URL, isRoot: Bool, inMusic: Bool) -> Bool {
            var files: [URL] = [], hasAudio = false, audioBelow = false
            var children: [URL] = []
            for name in entryNames(of: folder) where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if name != "System Volume Information", !Scanner.isLink(url) { children.append(url) }
                    continue
                }
                let kind = url.pathExtension.lowercased()
                if audioExtensions.contains(kind) { if kind != "mp4" { hasAudio = true }; continue }
                if RetroMusic.extensions.contains(kind) || kind == "vgz" { continue }
                if keptExtensions.contains(kind) { continue }
                if imageExtensions.contains(kind), keep.contains(folder.standardizedFileURL.path) { continue }
                files.append(url)
            }
            // A folder is cleaned when music sits right in it, or in a folder above it (the scans of an
            // album). Music further down says nothing of the files up here: they may be anyone's documents.
            for child in children where visit(child, isRoot: false, inMusic: !isRoot && (inMusic || hasAudio)) { audioBelow = true }
            let concerned = isRoot ? hasAudio : (inMusic || hasAudio)
            if concerned { result += files }
            return hasAudio || audioBelow
        }
        _ = visit(root, isRoot: true, inMusic: false)
        return result.sorted { $0.path < $1.path }
    }

    /// Removes the folders the deleted files leave empty, below `root`. Returns how many.
    @discardableResult
    /// With `pinned`, each folder is removed from that folder only (see `delete`).
    /// With `pinned`, folders are removed only through it, never by their path; `goOn` is asked before each.
    public static func pruneEmptyFolders(parentsOf files: [URL], root: URL, pinned: Pinned? = nil, goOn: () -> Bool = { true }) -> Int {
        let base = root.standardizedFileURL.path
        var removed = 0
        for parent in Set(files.map { $0.deletingLastPathComponent().standardizedFileURL }).sorted(by: { $0.path > $1.path }) {
            var current = parent
            while goOn(), current.path.hasPrefix(base + "/"), FileManager.default.fileExists(atPath: current.path),
                  entryNames(of: current).isEmpty,
                  pinned.map({ $0.removeEmptyFolder(current) }) ?? ((try? FileManager.default.removeItem(at: current)) != nil) {
                removed += 1
                current = current.deletingLastPathComponent()
            }
        }
        return removed
    }

    /// Raw directory listing. FileManager hides `._` files that sit next to their main file.
    static func entryNames(of folder: URL) -> [String] {
        guard let directory = opendir(folder.path) else { return [] }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names.sorted()
    }

    /// Deletes the given files; returns those that could not be removed.
    /// A folder held open: what is removed under it is reached from it, step by step, never by a path read again.
    public final class Pinned {
        private let folder: Int32
        private let path: String
        /// What told this folder from any other when it was looked at.
        public struct Identity: Equatable, Sendable { let device: Int32, node: UInt64 }
        public let identity: Identity

        public static func identity(of folder: URL) -> Identity? {
            var info = stat()
            guard lstat(folder.standardizedFileURL.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            return Identity(device: info.st_dev, node: UInt64(info.st_ino))
        }

        /// Nil when the folder is not one, or is a link. `volume`: the drive it must be on; every folder from the
        /// drive down to it is then opened from the one above without following a link.
        public init?(_ root: URL, on volume: URL? = nil) {
            path = root.standardizedFileURL.path
            if let volume {
                let base = volume.standardizedFileURL.path
                let whole = Array(path.utf8), top = Array((base.hasSuffix("/") ? base : base + "/").utf8)
                // By their bytes: two spellings that read the same are two folders.
                let isBase = whole == Array(base.utf8)
                guard isBase || whole.starts(with: top) else { return nil }
                let parts = isBase ? [] : whole.dropFirst(top.count).split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
                // Folders on the way are only gone through; the last one is the one that is read.
                let through = O_EXEC | O_DIRECTORY | O_NOFOLLOW, reading = O_RDONLY | O_DIRECTORY | O_NOFOLLOW
                var at = open(base, parts.isEmpty ? reading : through)
                guard at >= 0 else { return nil }
                for (index, part) in parts.enumerated() {
                    let next = openat(at, part, index == parts.count - 1 ? reading : through)
                    close(at)
                    at = next
                    guard at >= 0 else { return nil }
                }
                folder = at
            } else {
                folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            }
            guard folder >= 0 else { return nil }
            var info = stat()
            guard fstat(folder, &info) == 0 else { close(folder); return nil }
            identity = Identity(device: info.st_dev, node: UInt64(info.st_ino))
        }

        deinit { close(folder) }

        /// The hidden files macOS leaves (`._*`, `.DS_Store`) under this very folder, read from it and not from its
        /// path: what is counted is what `unlinkFile` will reach. Nil when `stopped` said yes.
        public func hiddenFiles(stopped: () -> Bool) -> [URL]? {
            var result: [String] = []
            // Folders still to read, each by its steps down from the one held: reached again from it one step at a
            // time, so that two folders are open at once however wide or deep the tree is.
            var pending: [[String]] = [[]]
            while let steps = pending.popLast() {
                if stopped() { return nil }
                var at = openat(folder, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                for (index, step) in steps.enumerated() where at >= 0 {
                    // A long way down on a slow drive: Stop is heard on the way too.
                    if index % 16 == 15, stopped() { close(at); return nil }
                    let next = openat(at, step, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                    close(at)
                    at = next
                }
                guard at >= 0, let directory = fdopendir(at) else { if at >= 0 { close(at) }; continue }
                defer { closedir(directory) }
                let place = steps.map { $0 + "/" }.joined()
                var count = 0
                while let entry = readdir(directory) {
                    count += 1
                    if count % 64 == 0, stopped() { return nil }
                    let name = withUnsafePointer(to: &entry.pointee.d_name) {
                        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                    }
                    guard name != ".", name != ".." else { continue }
                    var info = stat()
                    guard fstatat(dirfd(directory), name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                    if info.st_mode & S_IFMT == S_IFDIR {
                        if !Cleaner.untouchedDirectories.contains(name) { pending.append(steps + [name]) }
                    } else if info.st_mode & S_IFMT == S_IFREG, name.hasPrefix("._") || name == ".DS_Store" {
                        result.append(place + name)
                    }
                }
            }
            let top = path.hasSuffix("/") ? path : path + "/"
            // Known to be plain files: nothing is asked of the disk, least of all by a path.
            return result.sorted().map { URL(fileURLWithPath: top + $0, isDirectory: false) }
        }

        /// Removes one plain file and nothing else: never a folder and what it holds, never what a link points to,
        /// never through a folder that has become a link.
        public func unlinkFile(_ file: URL) -> Bool {
            // Matched and cut on the bytes of the path: two spellings that read the same are not the same folder,
            // and a name may start with a mark that clings to the slash before it.
            let whole = Array(file.standardizedFileURL.path.utf8), top = Array((path.hasSuffix("/") ? path : path + "/").utf8)
            guard whole.starts(with: top) else { return false }
            let parts = whole.dropFirst(top.count).split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
            guard let leaf = parts.last else { return false }
            var at = dup(folder)
            guard at >= 0 else { return false }
            for part in parts.dropLast() {
                let next = openat(at, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                close(at)
                at = next
                guard at >= 0 else { return false }
            }
            defer { close(at) }
            var info = stat()
            guard fstatat(at, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
            return unlinkat(at, leaf, 0) == 0
        }

        /// Removes one empty folder under this one, reached from it without following a link: never the
        /// folder held itself, never one that still holds anything.
        public func removeEmptyFolder(_ url: URL) -> Bool {
            let whole = Array(url.standardizedFileURL.path.utf8), top = Array((path.hasSuffix("/") ? path : path + "/").utf8)
            guard whole.starts(with: top) else { return false }
            let parts = whole.dropFirst(top.count).split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
            guard let leaf = parts.last else { return false }
            var at = dup(folder)
            guard at >= 0 else { return false }
            for part in parts.dropLast() {
                let next = openat(at, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                close(at)
                at = next
                guard at >= 0 else { return false }
            }
            defer { close(at) }
            var info = stat()
            guard fstatat(at, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
            return unlinkat(at, leaf, AT_REMOVEDIR) == 0
        }
    }

    /// Deletes the files; those that could not be are returned. With `pinned`, each is reached from that
    /// folder only (the drive it was opened on, never another one mounted in its place since), and
    /// `goOn` is asked before each: the files not reached are returned too.
    public static func delete(_ files: [URL], pinned: Pinned? = nil, goOn: () -> Bool = { true }) -> [URL] {
        var failed: [URL] = []
        for (index, file) in files.enumerated() {
            guard goOn() else { failed += files[index...]; break }
            let done = pinned.map { $0.unlinkFile(file) } ?? ((try? FileManager.default.removeItem(at: file)) != nil)
            if !done { failed.append(file) }
        }
        return failed
    }
}
