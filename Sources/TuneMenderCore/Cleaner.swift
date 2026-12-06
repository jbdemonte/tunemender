import Foundation

/// Removes the hidden files macOS leaves on FAT volumes, which the car may list as unreadable tracks.
public enum Cleaner {
    static let untouchedDirectories: Set<String> = [".Spotlight-V100", ".Trashes", ".fseventsd"]

    /// AppleDouble (`._*`) files and `.DS_Store` under `root`.
    public static func junkFiles(under root: URL) -> [URL] {
        var result: [URL] = []
        var folders = [root]
        while let folder = folders.popLast() {
            for name in entryNames(of: folder) {
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if !untouchedDirectories.contains(name) { folders.append(url) }
                } else if name.hasPrefix("._") || name == ".DS_Store" {
                    result.append(url)
                }
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Music the card may hold, playable by the car or not: never treated as useless.
    static let audioExtensions: Set<String> = ["mp3", "flac", "m4a", "m4b", "mp4", "ogg", "oga", "opus", "wma", "wav", "aac", "aif", "aiff", "ape", "wv"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "tif", "tiff"]

    /// Visible files that are not music (`.nfo`, playlists, logs, scans…). The car only reads the audio
    /// files and the cover embedded in them. Images stay in `keepImagesIn`: folders of albums whose
    /// tracks still lack a cover, where a `cover.jpg` can serve to fix them.
    public static func uselessFiles(under root: URL, keepImagesIn: Set<URL> = []) -> [URL] {
        let keep = Set(keepImagesIn.map { $0.standardizedFileURL.path })
        var result: [URL] = []
        var folders = [root]
        while let folder = folders.popLast() {
            for name in entryNames(of: folder) where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
                if isDirectory.boolValue {
                    if name != "System Volume Information" { folders.append(url) }
                    continue
                }
                let kind = url.pathExtension.lowercased()
                if audioExtensions.contains(kind) { continue }
                if imageExtensions.contains(kind), keep.contains(folder.standardizedFileURL.path) { continue }
                result.append(url)
            }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Removes the folders the deleted files leave empty, below `root`. Returns how many.
    @discardableResult
    public static func pruneEmptyFolders(parentsOf files: [URL], root: URL) -> Int {
        let base = root.standardizedFileURL.path
        var removed = 0
        for parent in Set(files.map { $0.deletingLastPathComponent().standardizedFileURL }).sorted(by: { $0.path > $1.path }) {
            var current = parent
            while current.path.hasPrefix(base + "/"), FileManager.default.fileExists(atPath: current.path),
                  entryNames(of: current).isEmpty, (try? FileManager.default.removeItem(at: current)) != nil {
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
    public static func delete(_ files: [URL]) -> [URL] {
        files.filter { (try? FileManager.default.removeItem(at: $0)) == nil }
    }
}
