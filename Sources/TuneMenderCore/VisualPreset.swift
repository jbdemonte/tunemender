import Foundation
import Darwin

/// The numeric values also identify a renderer on the private pipe.
public enum VisualEngine: Int, CaseIterable, Sendable {
    case native, milkdrop, goom, avs

    public var folder: String? {
        switch self {
        case .milkdrop: return "MilkDrop"
        case .avs: return "AVS"
        default: return nil
        }
    }

    var suffix: String? {
        switch self {
        case .milkdrop: return "milk"
        case .avs: return "avs"
        default: return nil
        }
    }
}

public struct VisualPreset: Identifiable, Hashable, Sendable {
    public let engine: VisualEngine
    public let supplied: Bool
    public let relativePath: String
    public let id: String
    public let name: String
    private let root: URL
    private var texturePaths = [String: String]()

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.root == rhs.root }
    public func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(root) }

    private static func pack(_ path: String) -> String {
        path.firstIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }

    /// The top-level directory owns all its textures. A nil or duplicate key
    /// stays unresolvable, even if a different pack has the requested image.
    public func textures(for data: Data) -> [VisualTexture] {
        guard engine == .milkdrop, !texturePaths.isEmpty else { return [] }
        var textures = [VisualTexture]()
        var budget = VisualFrame.textureLimit
        for key in VisualTexture.references(in: data) {
            guard let path = texturePaths[key], !path.isEmpty else { continue }
            let image = autoreleasepool { () -> VisualTexture? in
                guard let bytes = try? Self.readFile(root, path, limit: VisualTexture.fileLimit) else { return nil }
                return VisualTexture(name: key, data: bytes, budget: budget)
            }
            if let image {
                budget -= 12 + key.utf8.count + image.rgba.count
                textures.append(image)
            }
            if textures.count == 8 { break }
        }
        return textures
    }

    private init(engine: VisualEngine, supplied: Bool, root: URL, path: String) {
        self.engine = engine
        self.supplied = supplied
        self.root = root
        relativePath = path
        name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let normalized = path.precomposedStringWithCanonicalMapping
        // String equality folds canonical equivalents. Keep the original bytes as a
        // discriminator on volumes that allow both spellings in one directory.
        let raw = Data(path.utf8)
        let spelling = raw.elementsEqual(normalized.utf8) ? "" : raw.base64EncodedString()
        id = "\(engine.rawValue):\(supplied ? "bundle" : "user"):\(spelling):\(normalized)"
    }

    public struct Catalogue: Sendable {
        public var items = [VisualPreset]()
        public var truncated = false
    }

    public static func scan(_ engine: VisualEngine, supplied: URL, user: URL,
                            entryLimit: Int = 100_000, presetLimit: Int = 20_000, depth: Int = 32) -> Catalogue {
        var result = Catalogue()
        guard let suffix = engine.suffix else { return result }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isPackageKey,
                                         .isHiddenKey, .isSymbolicLinkKey, .isReadableKey]
        for (root, bundled) in [(supplied, true), (user, false)] {
            guard let values = try? root.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                            options: []) else { continue }
            let start = result.items.count
            var images = [String: [String: String]]()
            var entries = 0
            for case let file as URL in walk {
                if Task.isCancelled { return Catalogue() }
                entries += 1
                guard entries <= entryLimit else { result.truncated = true; break }
                guard let flags = try? file.resourceValues(forKeys: keys) else {
                    if file.hasDirectoryPath { walk.skipDescendants() }
                    continue
                }
                // NSDirectoryEnumerator can apply skipDescendants on a leaf to
                // the next directory. Only prune actual directory entries.
                guard flags.isReadable == true, flags.isSymbolicLink != true, flags.isHidden != true,
                      flags.isPackage != true else {
                    if flags.isDirectory == true && flags.isSymbolicLink != true { walk.skipDescendants() }
                    continue
                }
                if flags.isDirectory == true {
                    if walk.level >= depth { walk.skipDescendants(); result.truncated = true }
                    continue
                }
                guard flags.isRegularFile == true else { continue }
                let path = file.pathComponents.suffix(walk.level).joined(separator: "/")
                if file.pathExtension.lowercased() == suffix {
                    if result.items.count - start >= presetLimit { result.truncated = true; break }
                    result.items.append(VisualPreset(engine: engine, supplied: bundled, root: root, path: path))
                } else if engine == .milkdrop && !bundled,
                          let name = VisualTexture.key(file.lastPathComponent) {
                    let pack = pack(path)
                    let unique = images[pack]?[name] == nil
                    images[pack, default: [:]][name] = unique ? path : ""
                }
            }
            if !images.isEmpty {
                for index in start..<result.items.count {
                    let key = pack(result.items[index].relativePath)
                    result.items[index].texturePaths = images[key] ?? [:]
                }
            }
        }
        result.items.sort {
            if $0.supplied != $1.supplied { return $0.supplied }
            let order = $0.relativePath.localizedStandardCompare($1.relativePath)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        return result
    }

    public static func filtered(_ list: [Self], query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return list }
        return list.filter { !Task.isCancelled && $0.relativePath.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    public static func restore(_ key: String?, in list: [Self], excluding failed: Set<String>) -> Self? {
        if let key, !failed.contains(key), let item = list.first(where: { $0.id == key }) { return item }
        return list.first { $0.supplied && !failed.contains($0.id) }
    }

    /// Each rejected candidate enters failed, so even a shuffled cycle has a finite end.
    public static func step(in list: [Self], after current: String?, direction: Int,
                            random: Bool, excluding failed: Set<String>) -> Self? {
        guard list.count > 1 else { return nil }
        if random { return list.filter { $0.id != current && !failed.contains($0.id) }.randomElement() }
        var index = list.firstIndex { $0.id == current } ?? (direction < 0 ? 0 : -1)
        for _ in list.indices {
            index = (index + (direction < 0 ? -1 : 1) + list.count) % list.count
            let candidate = list[index]
            if candidate.id != current && !failed.contains(candidate.id) { return candidate }
        }
        return nil
    }

    public enum Failure: Error { case unavailable, rejected }
    public static let byteLimit = 2 * 1024 * 1024

    /// Pin every directory during traversal. A path component replaced since the
    /// scan must never redirect a read, even if the final file is still regular.
    public func bytes() throws -> Data {
        let data = try Self.readFile(root, relativePath, limit: Self.byteLimit)
        try Self.validate(data, engine: engine)
        return data
    }

    static func readFile(_ root: URL, _ relativePath: String, limit: Int) throws -> Data {
        var fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        let parts = relativePath.components(separatedBy: "/")
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part != ".", part != ".." else { throw Failure.unavailable }
            let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
            let next = openat(fd, part, index == parts.count - 1 ? flags : flags | O_DIRECTORY)
            guard next >= 0 else { throw Failure.unavailable }
            close(fd)
            fd = next
        }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else { throw Failure.unavailable }
        guard info.st_size > 0, info.st_size <= limit else { throw Failure.rejected }
        var data = Data(count: Int(info.st_size))
        try data.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = read(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.unavailable }
                offset += n
            }
        }
        var end: UInt8 = 0
        guard read(fd, &end, 1) == 0 else { throw Failure.rejected }
        return data
    }

    static func validate(_ data: Data, engine: VisualEngine) throws {
        guard !data.isEmpty, data.count <= Self.byteLimit else { throw Failure.rejected }
        switch engine {
        case .milkdrop:
            guard !data.contains(0), String(decoding: data, as: UTF8.self).range(of: "[preset00]", options: .caseInsensitive) != nil else { throw Failure.rejected }
        case .avs:
            guard ["0.1", "0.2"].contains(where: { data.starts(with: "Nullsoft AVS Preset \($0)\u{1a}".utf8) })
            else { throw Failure.rejected }
        default: throw Failure.rejected
        }
    }
}
