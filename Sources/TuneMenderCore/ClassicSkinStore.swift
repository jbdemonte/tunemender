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
}

/// The Classic skins the user imported: one file per skin, named after the first 16 hex digits of
/// the SHA-256 of its bytes, and its original name in a sidecar beside it. An archive is checked
/// fully before anything is written, the bytes are kept as they came, and nothing is written
/// outside the folder.
public struct ClassicSkinStore {
    /// A skin of the folder.
    public struct Item: Equatable, Sendable {
        /// The file name in the folder: "<first 16 hex of SHA-256>.wsz".
        public let id: String
        /// The original file name without its extension, or the folder's name, for display.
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
    public func importSkin(from url: URL) throws -> (item: Item, report: ClassicSkinReport) {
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
        let name: String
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
            name = ClassicSkinStore.displayName(ofFolder: url)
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
            name = ClassicSkinStore.displayName(of: url)
        }

        let id = String(ImageInspector.sha256(data).prefix(16)) + ".wsz"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(id)
        try data.write(to: file, options: .atomic)
        let sidecar = folder.appendingPathComponent(ClassicSkinStore.stem(of: id) + ".name")
        do {
            try Data(name.utf8).write(to: sidecar, options: .atomic)
        } catch {
            // The name is only what the list shows: the skin itself is not left half kept.
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        return (Item(id: id, name: name, size: data.count), skin.report)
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
        for url in [file, sidecar] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Names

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

    /// The original file name without its extension, at most 200 characters.
    private static func displayName(of url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        let shown = name.isEmpty ? url.lastPathComponent : name
        return String(shown.prefix(200))
    }

    /// The name of an unpacked folder: its own name, a folder has no extension to drop, at most
    /// 200 characters.
    private static func displayName(ofFolder url: URL) -> String {
        let name = url.lastPathComponent
        let shown = name.isEmpty ? url.path : name
        return String(shown.prefix(200))
    }
}
