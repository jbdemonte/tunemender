import Foundation
import CryptoKit
import Darwin

/// Pinned MacAmp plugins-0.17 data archives. Neither collection includes
/// an explicit redistribution grant. Installation requires a local file.
public enum VisualCollection: Sendable, CaseIterable {
    case cream, winamp
    public var engine: VisualEngine { self == .cream ? .milkdrop : .avs }
    public var title: String { self == .cream ? "Cream of the Crop" : "Winamp 2.95" }
    public var count: Int { self == .cream ? 9795 : 112 }
    public var guide: URL {
        let slug = self == .cream ? "milkdrop" : "avs"
        return URL(string: "https://github.com/alexrel/macamp/blob/76a54046e90d14cee8db4651c9ac1cfa42317928/guide/plugins/\(slug)-presets.md")!
    }
    var digest: String {
        switch self {
        case .cream: return "ed0509ca35ef5aa9aac6a42ccd0491b7a788c2c432d6d513a73c88d0b1d123f4"
        case .winamp: return "8c45fa9e2b510c1a61f8c443889ed067a5a8252c8e74a8a8a3687235ecf32925"
        }
    }
}

public struct VisualPack: Sendable, Identifiable {
    public let name: String
    public let count: Int
    public var id: String { name }
    private let engine: VisualEngine
    private let root: URL
    private static let manifest = ".tunemender-pack.json"
    private static let manifestLimit = 16 * 1024 * 1024
    private static let expansionLimit = 256 * 1024 * 1024
    private static let archiveLimit = 64 * 1024 * 1024
    private static let fileLimit = 100_000

    public enum Failure: Error { case unsafe, tooLarge, mismatch, empty, unavailable }
    public typealias Progress = @Sendable (Int) -> Void

    private struct Receipt: Codable {
        let engine: Int
        let count: Int
        let hashes: [String: String]
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func safe(_ path: String) -> Bool {
        guard path.utf8.count <= 768, !path.contains(":"), !path.contains("\\"),
              !path.contains("\0") else { return false }
        let components = path.components(separatedBy: "/")
        return components.count < 32 && components.allSatisfy {
            !$0.isEmpty && !$0.hasPrefix(".") && $0.utf8.count <= 255
        }
    }

    private static func receipt(_ path: URL, engine: VisualEngine) -> Receipt? {
        guard let bytes = try? VisualPreset.readFile(path, manifest, limit: manifestLimit),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: bytes),
              receipt.engine == engine.rawValue, (1...20_000).contains(receipt.count),
              receipt.hashes.count <= fileLimit else { return nil }
        return receipt
    }

    public static func installed(in root: URL, engine: VisualEngine) -> [VisualPack] {
        let manager = FileManager.default
        guard (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let files = manager.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { return [] }
        var result = [VisualPack]()
        var visited = 0
        for case let dir as URL in files {
            visited += 1
            if Task.isCancelled || visited > fileLimit { break }
            guard dir.hasDirectoryPath, safe(dir.lastPathComponent),
                  let receipt = receipt(dir, engine: engine) else { continue }
            result.append(VisualPack(name: dir.lastPathComponent, count: receipt.count, engine: engine, root: root))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private struct Inventory {
        var entries = 0
        var presets = 0
        var bytes = 0
        mutating func add(entries n: Int, bytes b: Int = 0, preset: Bool = false) throws {
            entries += n
            bytes += b
            presets += preset ? 1 : 0
            guard entries <= fileLimit, bytes <= expansionLimit, presets <= 20_000 else { throw Failure.tooLarge }
        }
    }

    /// The caller serializes installs and removals. All work, including
    /// checking the existing catalogue, runs off the main thread.
    public static func install(_ files: [URL], in root: URL, engine: VisualEngine,
                               collection: VisualCollection? = nil,
                               progress: Progress = { _ in }) throws -> VisualPack {
        guard let suffix = engine.suffix, let first = files.first, files.count <= fileLimit,
              files.allSatisfy(\.isFileURL) else { throw Failure.empty }
        if let collection {
            guard files.count == 1, engine == collection.engine, first.pathExtension.lowercased() == "zip"
            else { throw Failure.mismatch }
        }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw Failure.unsafe }
        var used = Inventory()
        guard let existing = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            throw Failure.unavailable
        }
        for case let file as URL in existing {
            try Task.checkCancellation()
            try used.add(entries: 1, preset: file.pathExtension.lowercased() == suffix && !file.hasDirectoryPath)
            if existing.level >= 32 && file.hasDirectoryPath { existing.skipDescendants() }
        }
        let previous = used.presets
        try used.add(entries: 2) // enclosing directory and manifest
        let stage = root.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(stage.path, 0o700) == 0 else { throw Failure.unavailable }
        defer { try? fm.removeItem(at: stage) }
        var folders = Set<String>(), seen = Set<String>()
        var hashes = [String: String]()
        var visited = 0

        func store(_ path: String, load: () throws -> Data) throws {
            try Task.checkCancellation()
            guard safe(path) else { throw Failure.unsafe }
            let ext = (path as NSString).pathExtension.lowercased()
            let preset = ext == suffix
            guard preset || (engine == .milkdrop && VisualTexture.suffixes.contains(ext)) else { return }
            guard seen.insert(path.lowercased()).inserted else { throw Failure.unsafe }
            let data = try load()
            try used.add(entries: 1, bytes: data.count, preset: preset)
            if preset {
                try VisualPreset.validate(data, engine: engine)
            } else {
                guard let key = VisualTexture.key((path as NSString).lastPathComponent),
                      VisualTexture(name: key, data: data, budget: VisualFrame.textureLimit) != nil
                else { throw Failure.unsafe }
            }
            var directory = stage
            for component in path.components(separatedBy: "/").dropLast() {
                directory.appendPathComponent(component, isDirectory: true)
                if folders.insert(directory.path).inserted {
                    try used.add(entries: 1)
                    guard mkdir(directory.path, 0o700) == 0 else { throw Failure.unsafe }
                }
            }
            try data.write(to: stage.appendingPathComponent(path), options: .withoutOverwriting)
            hashes[path] = digest(data)
            if preset && (used.presets - previous) % 25 == 0 { progress(used.presets - previous) }
        }

        for file in files {
            try Task.checkCancellation()
            let flags = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey])
            guard flags.isSymbolicLink == false else { throw Failure.unsafe }
            if flags.isDirectory == true {
                guard collection == nil else { throw Failure.mismatch }
                let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .isHiddenKey]
                var failed = false
                guard let entries = fm.enumerator(at: file, includingPropertiesForKeys: Array(keys),
                                                  errorHandler: { _, _ in failed = true; return false }) else {
                    throw Failure.unavailable
                }
                for case let item as URL in entries {
                    try Task.checkCancellation()
                    visited += 1
                    guard entries.level < 32, visited <= fileLimit else { throw Failure.tooLarge }
                    let info = try item.resourceValues(forKeys: keys)
                    guard info.isSymbolicLink == false else { throw Failure.unsafe }
                    if info.isHidden == true {
                        if info.isDirectory == true { entries.skipDescendants() }
                        continue
                    }
                    if info.isDirectory == true { continue }
                    guard info.isRegularFile == true else { throw Failure.unsafe }
                    let path = item.pathComponents.suffix(entries.level).joined(separator: "/")
                    let resources = "Contents/Resources/"
                    let relative = file.pathExtension == "macampplugin" && path.hasPrefix(resources)
                        ? String(path.dropFirst(resources.count)) : path
                    try autoreleasepool {
                        try store(relative) { try VisualPreset.readFile(file, path, limit: VisualTexture.fileLimit) }
                    }
                }
                if failed { throw Failure.unavailable }
            } else if flags.isRegularFile == true && file.pathExtension.lowercased() == "zip" {
                guard files.count == 1 else { throw Failure.unsafe }
                let data = try VisualPreset.readFile(file.deletingLastPathComponent(), file.lastPathComponent, limit: archiveLimit)
                if let collection, digest(data) != collection.digest { throw Failure.mismatch }
                var limits = ClassicArchiveLimits.standard
                limits.archiveBytes = archiveLimit
                limits.entryBytes = VisualTexture.fileLimit
                limits.totalBytes = expansionLimit
                limits.entries = 65_534
                let archive = try ClassicArchive(data: data, limits: limits, preservingPaths: true)
                for entry in archive.entries {
                    let path = entry.originalName
                    let parts = path.components(separatedBy: "/")
                    let wrapped = parts.count > 3 && parts[0].hasSuffix(".macampplugin")
                        && parts[1] == "Contents" && parts[2] == "Resources"
                    let relative = wrapped ? parts.dropFirst(3).joined(separator: "/") : path
                    try autoreleasepool {
                        try store(relative) {
                            guard let bytes = try archive.data(atPath: path) else { throw Failure.unavailable }
                            return bytes
                        }
                    }
                }
            } else if flags.isRegularFile == true {
                try autoreleasepool {
                    try store(file.lastPathComponent) {
                        try VisualPreset.readFile(file.deletingLastPathComponent(), file.lastPathComponent,
                                                  limit: VisualTexture.fileLimit)
                    }
                }
            } else { throw Failure.unsafe }
        }
        let count = used.presets - previous
        guard count > 0 else { throw Failure.empty }
        if let collection, count != collection.count { throw Failure.mismatch }
        let receipt = try JSONEncoder().encode(Receipt(engine: engine.rawValue, count: count, hashes: hashes))
        guard receipt.count <= manifestLimit else { throw Failure.tooLarge }
        try receipt.write(to: stage.appendingPathComponent(manifest), options: .withoutOverwriting)
        progress(count)
        let base = collection?.title ?? first.deletingPathExtension().lastPathComponent
        let stem = safe(base) && base.utf8.count <= 200 && (collection != nil || !base.contains(".")) ? base : engine.folder!
        for n in 1...fileLimit {
            try Task.checkCancellation()
            let name = n == 1 ? stem : "\(stem) (\(n))"
            let destination = root.appendingPathComponent(name, isDirectory: true)
            if renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                return VisualPack(name: name, count: count, engine: engine, root: root)
            }
            guard errno == EEXIST || errno == ENOTEMPTY else { throw Failure.unavailable }
        }
        throw Failure.tooLarge
    }

    /// Only remove unchanged data listed by the receipt, never recursively
    /// delete a pack directory. Pin each parent and decline links at any depth.
    public func remove(progress: Progress = { _ in }) throws -> Int {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              let receipt = Self.receipt(directory, engine: engine) else { throw Failure.unavailable }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var folders = Set<String>()
        func unlink(_ path: String, folder: Bool = false) -> Bool {
            let components = path.components(separatedBy: "/")
            var parent = dup(fd)
            guard parent >= 0 else { return false }
            defer { close(parent) }
            var prefix = ""
            for part in components.dropLast() {
                prefix += prefix.isEmpty ? part : "/" + part
                if !folder { folders.insert(prefix) }
                let next = openat(parent, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { return false }
                close(parent)
                parent = next
            }
            return unlinkat(parent, components.last!, folder ? AT_REMOVEDIR : 0) == 0
        }
        var removed = 0
        for (path, hash) in receipt.hashes {
            try Task.checkCancellation()
            let suffix = (path as NSString).pathExtension.lowercased()
            guard Self.safe(path), suffix == engine.suffix || (engine == .milkdrop && VisualTexture.suffixes.contains(suffix))
            else { throw Failure.unsafe }
            let unchanged = autoreleasepool {
                guard let data = try? VisualPreset.readFile(directory, path, limit: VisualTexture.fileLimit) else { return false }
                return Self.digest(data) == hash
            }
            if unchanged, unlink(path), suffix == engine.suffix {
                removed += 1
                if removed % 25 == 0 { progress(removed) }
            }
        }
        guard unlink(Self.manifest) else { throw Failure.unavailable }
        for folder in folders.sorted(by: >) { _ = unlink(folder, folder: true) }
        _ = rmdir(directory.path)
        progress(removed)
        return removed
    }
}
