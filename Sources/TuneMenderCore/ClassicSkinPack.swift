import Foundation

/// A read-only preview. Retain the checked archives, never plugin resources,
/// executable code or temporary files named by the pack.
public struct ClassicSkinPack: Sendable {
    public struct Entry: Sendable {
        public let id, originalName, name: String
        let data: Data
        let report: ClassicSkinReport
    }
    public private(set) var entries = [Entry]()
    public private(set) var skipped = [String]()
    public private(set) var duplicates = [String]()

    public init(url: URL, installed: [ClassicSkinStore.Item], limits: ClassicArchiveLimits = .standard) throws {
        var ids = Set(installed.map(\.id))
        var names = installed.map(\.name)
        var files = 0, bytes = 0
        func count(_ count: Int, _ size: Int) throws {
            files += count
            bytes += size
            guard files <= limits.entries else { throw ClassicArchiveError.tooManyEntries }
            guard bytes <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
        }
        func add(_ path: String, data: () throws -> Data?) throws {
            guard path.lowercased().hasSuffix(".msz"), let contents = try? data(),
                  contents.count <= limits.archiveBytes,
                  let archive = try? ClassicArchive(data: contents, limits: limits, preservingPaths: true)
            else { skipped.append(path); return }
            try count(archive.entries.count + archive.ignored.count, archive.totalBytes)
            let id = String(ImageInspector.sha256(contents).prefix(16)) + ".wsz"
            if ids.contains(id) { duplicates.append(path); return }
            guard let skin = try? ClassicSkin.parse(ClassicArchive(data: contents, limits: limits)),
                  skin.hd?.candidates[.main]?.first?.standalone == true else { skipped.append(path); return }
            let stem = String(path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last ?? "").dropLast(4)
            let original = ClassicSkinStore.normalizedName(String(stem))
            let name = ClassicSkinStore.uniqueName(original.isEmpty ? String(id.prefix(16)) : original, among: names)
            entries.append(Entry(id: id, originalName: original, name: name, data: contents, report: skin.report))
            ids.insert(id)
            names.append(name)
        }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        let meta = try url.resourceValues(forKeys: keys)
        guard meta.isSymbolicLink != true else { throw ClassicArchiveError.link(url.lastPathComponent) }
        if meta.isDirectory == true {
            guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else {
                throw ClassicArchiveError.notAnArchive
            }
            for case let file as URL in files {
                try Task.checkCancellation()
                let path = file.pathComponents.suffix(files.level).joined(separator: "/")
                let values = try file.resourceValues(forKeys: keys)
                try count(1, 0)
                guard values.isSymbolicLink != true else { files.skipDescendants(); skipped.append(path); continue }
                if values.isDirectory == true { continue }
                guard values.isRegularFile == true, let size = values.fileSize, size <= limits.entryBytes else {
                    skipped.append(path)
                    continue
                }
                try count(0, size)
                try add(path) {
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: size + 1)
                    return data?.count == size ? data : nil
                }
            }
        } else {
            guard meta.isRegularFile == true, (meta.fileSize ?? .max) <= limits.archiveBytes else {
                throw ClassicArchiveError.tooLarge
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let content = try handle.read(upToCount: limits.archiveBytes + 1) ?? Data()
            let pack = try ClassicArchive(data: content, limits: limits, preservingPaths: true)
            try count(pack.entries.count + pack.ignored.count, pack.totalBytes)
            skipped.append(contentsOf: pack.ignored.filter { !$0.hasSuffix("/") })
            for entry in pack.entries {
                try Task.checkCancellation()
                try add(entry.originalName) { try pack.data(atPath: entry.originalName) }
            }
        }
    }
}
