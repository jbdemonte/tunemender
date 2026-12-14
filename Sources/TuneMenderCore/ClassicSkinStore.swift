import Foundation

/// Why a skin of the folder was refused, or why it cannot be named.
public enum ClassicSkinStoreError: Error, Equatable {
    /// Kept because the app may still name it: an unpacked folder imports now, so nothing here
    /// throws it any more.
    case folderNotYet
    /// The file is over the size a Classic skin may take.
    case tooLarge
    /// Not the identifier of a skin of the folder.
    case badID
    case badName
    case nameTaken
    case nameLeft
}

/// The Classic skins the user imported: one file per skin, named after the first 16 hex digits of
/// the SHA-256 of its bytes, and its display name in a sidecar beside it. An archive is checked
/// fully before anything is written, the bytes are kept as they came, and nothing is written
/// outside the folder.
public struct ClassicSkinStore: Sendable {
    /// A skin of the folder.
    public struct Item: Equatable, Sendable {
        /// The file name in the folder: "<first 16 hex of SHA-256>.wsz".
        public let id: String
        /// The display name, initially the name of the file or folder.
        public let name: String
        /// The size of the file, in bytes.
        public let size: Int
    }

    /// The folder the skins are kept in; it is created when something is first written to it.
    private let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    // MARK: The list

    /// The skins of the folder, sorted by display name, case-insensitively. A file whose values
    /// cannot be read, or whose name is not one this store writes, is left out.
    public func items() -> [Item] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [])) ?? []
        var items: [Item] = []
        for url in urls {
            let id = url.lastPathComponent
            guard ClassicSkinStore.isID(id),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            items.append(Item(id: id, name: ClassicSkinStore.name(of: id, in: folder), size: size))
        }
        return items.sorted { left, right in
            let byName = left.name.caseInsensitiveCompare(right.name)
            if byName == .orderedSame { return left.id < right.id }
            return byName == .orderedAscending
        }
    }

    // MARK: Importing

    /// Reads `url` — a `.wsz`, or a folder unpacked like one — checks it fully as a Classic skin,
    /// and only then keeps its bytes unchanged under their SHA-256 name. The same bytes twice give
    /// the same identifier, and one item. A folder is kept as the `.wsz` its files pack into.
    public func importSkin(from url: URL) throws -> (item: Item, report: ClassicSkinReport, alreadyPresent: Bool) {
        // What was chosen, and its size, from the attributes: a huge file is never read into
        // memory. A link is never followed, whatever it points at.
        let values = try url.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard values.isSymbolicLink != true else { throw ClassicArchiveError.link(url.lastPathComponent) }
        guard values.isDirectory == true || values.isRegularFile == true else {
            throw ClassicArchiveError.notAnArchive
        }

        let skin: ClassicSkin
        let data: Data
        var name: String
        if values.isDirectory == true {
            // An unpacked skin: read under the archive's own limits, checked with the same rules
            // as an archive, and kept as the `.wsz` its files pack into, every byte unchanged.
            let unpacked = try ClassicFolder(folder: url)
            skin = try ClassicSkin.parse(unpacked)
            data = ClassicSkinWriter.zip(unpacked.files)
            // The pack is what is kept and what `load` reads back, so it must stay within the size
            // a skin may take: nothing is kept that the store could never load again.
            guard data.count <= ClassicArchiveLimits.standard.archiveBytes else {
                throw ClassicSkinStoreError.tooLarge
            }
            name = Self.normalizedName(url.lastPathComponent)
        } else {
            guard let size = values.fileSize, size <= ClassicArchiveLimits.standard.archiveBytes else {
                throw ClassicSkinStoreError.tooLarge
            }

            data = try Data(contentsOf: url)
            // Checked once more: the file may have grown since its attributes were read.
            guard data.count <= ClassicArchiveLimits.standard.archiveBytes else {
                throw ClassicSkinStoreError.tooLarge
            }

            // Nothing is kept before the whole archive and the skin itself have been read.
            let archive = try ClassicArchive(data: data)
            skin = try ClassicSkin.parse(archive)
            if url.pathExtension.lowercased() == "msz", skin.hd?.candidates[.main]?.first?.standalone != true {
                throw ClassicSkinError.notASkin
            }
            name = Self.normalizedName(url.deletingPathExtension().lastPathComponent)
        }

        return try save(data: data, name: name, report: skin.report)
    }

    private func save(data: Data, name proposed: String, report: ClassicSkinReport) throws ->
        (item: Item, report: ClassicSkinReport, alreadyPresent: Bool) {
        var name = proposed
        let id = String(ImageInspector.sha256(data).prefix(16)) + ".wsz"
        let file = folder.appendingPathComponent(id)
        if FileManager.default.fileExists(atPath: file.path) {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize else {
                throw ClassicSkinStoreError.badID
            }
            return (Item(id: id, name: Self.name(of: id, in: folder), size: size), report, true)
        }

        if name.isEmpty { name = Self.stem(of: id) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Publish only complete bytes. Even if another writer creates the id after the
        // existence check, the exclusive rename cannot overwrite its file.
        let staged = folder.appendingPathComponent("." + UUID().uuidString + ".tmp")
        try data.write(to: staged, options: .atomic)
        guard renamex_np(staged.path, file.path, UInt32(RENAME_EXCL)) == 0 else {
            let failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            try? Self.unlinkFile(staged)
            throw failure
        }
        do {
            try writeName(name, for: id)
        } catch {
            try? Self.unlinkFile(file)
            throw error
        }
        return (Item(id: id, name: name, size: data.count), report, false)
    }

    public func importPack(_ pack: ClassicSkinPack) throws {
        for entry in pack.entries {
            let name = uniqueName(entry.name, besides: entry.id)
            _ = try save(data: entry.data, name: name, report: entry.report)
        }
    }

    // MARK: Reading and removing

    /// Reads a skin of the folder again, through the same checks as an import.
    public func load(_ id: String) throws -> ClassicSkin {
        guard ClassicSkinStore.isID(id) else { throw ClassicSkinStoreError.badID }
        let url = folder.appendingPathComponent(id)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let bytes = attributes[.size] as? NSNumber,
              bytes.intValue <= ClassicArchiveLimits.standard.archiveBytes else {
            throw ClassicSkinStoreError.tooLarge
        }
        let archive = try ClassicArchive(data: try Data(contentsOf: url))
        return try ClassicSkin.parse(archive)
    }

    /// Deletes the file of a skin and its name sidecar, and nothing else.
    public func remove(_ id: String) throws {
        guard ClassicSkinStore.isID(id) else { throw ClassicSkinStoreError.badID }
        let file = folder.appendingPathComponent(id)
        let sidecar = folder.appendingPathComponent(ClassicSkinStore.stem(of: id) + ".name")
        try Self.unlinkFile(file)
        do { try Self.unlinkFile(sidecar) }
        catch { throw ClassicSkinStoreError.nameLeft }
    }

    // Never recursively delete a directory in place of a file.
    private static func unlinkFile(_ url: URL) throws {
        if unlink(url.path) != 0, errno != ENOENT {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // MARK: Names

    public static func normalizedName(_ name: String) -> String {
        base(name.trimmingCharacters(in: .whitespacesAndNewlines), reserving: "")
    }

    private static func base(_ name: String, reserving suffix: String) -> String {
        var bytes = suffix.utf8.count
        var result = ""
        for character in name.prefix(200 - suffix.count) {
            bytes += character.utf8.count
            guard bytes <= 4000 else { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func key(_ name: String) -> String {
        normalizedName(name).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    public func others(named name: String, besides id: String) -> [Item] {
        let key = Self.key(name)
        return items().filter { $0.id != id && Self.key($0.name) == key }
    }

    public func uniqueName(_ name: String, besides id: String) -> String {
        Self.uniqueName(name, among: items().filter { $0.id != id }.map(\.name))
    }

    static func uniqueName(_ name: String, among names: [String]) -> String {
        let taken = Set(names.map(Self.key))
        let name = Self.normalizedName(name)
        var candidate = name
        var number = 2
        while taken.contains(Self.key(candidate)) {
            let suffix = " \(number)"
            candidate = Self.normalizedName(Self.base(name, reserving: suffix) + suffix)
            number += 1
        }
        return candidate
    }

    public func rename(_ id: String, to name: String) throws {
        guard Self.isID(id) else { throw ClassicSkinStoreError.badID }
        let file = folder.appendingPathComponent(id)
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileNoSuchFile)
        }
        let name = Self.normalizedName(name)
        guard !name.isEmpty else { throw ClassicSkinStoreError.badName }
        guard others(named: name, besides: id).isEmpty else { throw ClassicSkinStoreError.nameTaken }
        try writeName(name, for: id)
    }

    private func writeName(_ name: String, for id: String) throws {
        let sidecar = folder.appendingPathComponent(Self.stem(of: id) + ".name")
        try Data(name.utf8).write(to: sidecar, options: .atomic)
    }

    /// Whether a name is one this store writes: 16 hex digits and ".wsz".
    private static func isID(_ id: String) -> Bool {
        guard id.count == 20, id.hasSuffix(".wsz") else { return false }
        let stem = id.dropLast(4)
        return stem.count == 16 && stem.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// "<hex16>.wsz" to "<hex16>".
    private static func stem(of id: String) -> String { String(id.dropLast(4)) }

    /// The name the sidecar holds, else the identifier without its extension. The sidecar is read
    /// only when it is small: it is text this store wrote, and never more than 200 characters.
    private static func name(of id: String, in folder: URL) -> String {
        let sidecar = folder.appendingPathComponent(stem(of: id) + ".name")
        if let values = try? sidecar.resourceValues(forKeys: [.fileSizeKey]),
           let size = values.fileSize, size <= 4096,
           let data = try? Data(contentsOf: sidecar),
           let text = String(data: data, encoding: .utf8), !text.isEmpty {
            return text
        }
        return stem(of: id)
    }
}
