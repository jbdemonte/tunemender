import Foundation

/// Keeps what a write is about to replace: original pictures and old text tags, on the Mac.
public final class BackupSession {
    public struct Entry: Codable {
        public var file: String
        public var action: String
        public var oldTags: [String: String]
        public var oldPictureHashes: [String]
    }

    public let directory: URL
    private var entries: [Entry] = []
    private var savedPictures: Set<String> = []

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TuneMender/backups", isDirectory: true)
    }

    public init(root: URL = BackupSession.defaultRoot, date: Date = Date()) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        var candidate = root.appendingPathComponent(formatter.string(from: date), isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(formatter.string(from: date))_\(suffix)", isDirectory: true)
            suffix += 1
        }
        directory = candidate
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Saves a picture once per album folder, named after its hash.
    public func savePicture(_ data: Data, ref: PictureRef, albumFolder: URL) throws {
        let folder = directory.appendingPathComponent(FATName.sanitize(albumFolder.lastPathComponent), isDirectory: true)
        let ext = ref.info.format == .png ? "png" : (ref.info.format == .jpeg ? "jpg" : "bin")
        let url = folder.appendingPathComponent("\(ref.hash).\(ext)")
        guard savedPictures.insert(url.path).inserted else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Records a modified file and rewrites the journal, so it survives an interruption.
    public func record(file: URL, action: String, oldTags: [String: String], oldPictureHashes: [String]) throws {
        entries.append(Entry(file: file.path, action: action, oldTags: oldTags, oldPictureHashes: oldPictureHashes))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(entries).write(to: directory.appendingPathComponent("journal.json"), options: .atomic)
    }
}

public enum FATName {
    /// Makes a name safe for FAT32: no reserved characters, no trailing dot or space, 200 characters at most.
    public static func sanitize(_ name: String) -> String {
        let reserved = Set("\\/:*?\"<>|")
        var result = String(name.map { character -> Character in
            if reserved.contains(character) { return "_" }
            if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return "_" }
            return character
        })
        if result.count > 200 {
            // The cut keeps the extension: without it the file is no longer music for anyone.
            let ext = (result as NSString).pathExtension
            if !ext.isEmpty, ext.count <= 10, !ext.contains(" ") {
                var stem = String((result as NSString).deletingPathExtension.prefix(199 - ext.count))
                while let last = stem.last, last == "." || last == " " { stem.removeLast() }
                result = (stem.isEmpty ? "_" : stem) + "." + ext
            } else {
                result = String(result.prefix(200))
            }
        }
        while let last = result.last, last == "." || last == " " { result.removeLast() }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "_" : result
    }
}
