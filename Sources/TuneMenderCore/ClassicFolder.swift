import Foundation

/// A Classic skin that is already unpacked: a folder the user chose, held to the same limits as a
/// `.wsz` and read the same way. No link is ever followed, nothing outside the folder is opened,
/// and the store packs the files back into a `.wsz` (`files`) before it keeps them.
public struct ClassicFolder: ClassicSkinSource {
    /// One file of the skin before its bytes are read: the normalised name, the name as written on
    /// disk, where it is, and the size the directory gave.
    private struct Candidate {
        let name: String
        let originalName: String
        let url: URL
        let size: Int
    }

    /// One level of a folder, as the directory listed it.
    private struct Listing {
        let name: String
        let url: URL
        let isDirectory: Bool
        let isSymbolicLink: Bool
        let size: Int?
    }

    /// The files of the skin, in name order: what the store packs into a `.wsz`.
    private let kept: [(name: String, data: Data)]
    /// The same files by normalised name, for `data(for:)`.
    private let byName: [String: Data]

    /// Reads the folder's regular files, at its top level or inside one wrapping folder (a folder
    /// whose only visible content is one folder: its files are used, as `normalised` does for
    /// archives). Names are normalised exactly as `ClassicArchive.normalised` does.
    public init(folder: URL, limits: ClassicArchiveLimits = .standard) throws {
        let candidates = try ClassicFolder.candidates(in: folder)
        // Nothing left to read — an empty folder, one holding only a sub-folder, one whose only
        // files were hidden, `__MACOSX` or nested archives: not a skin at all.
        guard !candidates.isEmpty else { throw ClassicArchiveError.notAnArchive }

        // The limits, from the sizes the directory gave, before a single byte is read.
        guard candidates.count <= limits.entries else { throw ClassicArchiveError.tooManyEntries }
        for candidate in candidates where candidate.size > limits.entryBytes {
            throw ClassicArchiveError.entryTooLarge(candidate.name)
        }
        var total = 0
        for candidate in candidates {
            total += candidate.size
            guard total <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
        }

        // Read, and check the size again: a file may have grown since the directory was listed.
        var read = [(name: String, data: Data)]()
        read.reserveCapacity(candidates.count)
        var readTotal = 0
        for candidate in candidates {
            let data = try Data(contentsOf: candidate.url)
            guard data.count <= limits.entryBytes else {
                throw ClassicArchiveError.entryTooLarge(candidate.name)
            }
            // The total too: a size the directory could not give counted as nothing above.
            readTotal += data.count
            guard readTotal <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
            read.append((name: candidate.name, data: data))
        }

        // Two files whose normalised names collide: the later one in name order wins, the earlier
        // is left out, as the archive does. The list is sorted, so "later" does not depend on the
        // order the directory happened to list them in.
        var lastOf = [String: Int]()
        for (index, file) in read.enumerated() { lastOf[file.name] = index }
        var files = [(name: String, data: Data)]()
        for (index, file) in read.enumerated() where lastOf[file.name] == index {
            files.append(file)
        }
        var lookup = [String: Data]()
        for file in files { lookup[file.name] = file.data }
        kept = files
        byName = lookup
    }

    /// The files of the skin, in name order: the folder's regular files, or those of the one folder
    /// it holds when that is all it holds. Links, hidden files, `__MACOSX`, nested archives and
    /// every other sub-folder are left out; no byte is read here.
    private static func candidates(in folder: URL) throws -> [Candidate] {
        let top = try ClassicFolder.list(folder)
        // `__MACOSX` is macOS metadata, never part of a skin: it does not count as visible content.
        let visible = top.filter { $0.name != "__MACOSX" }
        var base = folder
        // One folder and nothing else: the wrapping folder a skin is often unpacked in. A link is
        // never that folder, whatever it points at.
        if visible.count == 1, visible[0].isDirectory, !visible[0].isSymbolicLink {
            base = visible[0].url
        }

        var candidates = [Candidate]()
        for entry in try ClassicFolder.list(base) {
            // A link (file or folder) is never followed; a nested archive is never opened; a skin
            // is flat, so the sub-folders of the base go as well.
            guard !entry.isSymbolicLink, !entry.isDirectory else { continue }
            let name = ClassicArchive.normalised(entry.name)
            guard !name.isEmpty else { continue }
            if name.hasSuffix(".ZIP") || name.hasSuffix(".WSZ") || name.hasSuffix(".WAL") { continue }
            candidates.append(Candidate(name: name, originalName: entry.name, url: entry.url,
                                        size: entry.size ?? 0))
        }
        // The later one in name order wins a collision, so the list is in name order; the name as
        // written breaks the tie, so the order never depends on the directory listing.
        return candidates.sorted { left, right in
            let byName = left.name.caseInsensitiveCompare(right.name)
            if byName == .orderedSame { return left.originalName < right.originalName }
            return byName == .orderedAscending
        }
    }

    /// One level of a folder: everything the directory lists, hidden files left out.
    private static func list(_ folder: URL) throws -> [Listing] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        var listings = [Listing]()
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            listings.append(Listing(name: url.lastPathComponent, url: url,
                                    isDirectory: values.isDirectory == true,
                                    isSymbolicLink: values.isSymbolicLink == true,
                                    size: values.fileSize))
        }
        return listings
    }

    // MARK: ClassicSkinSource

    /// The normalised names of the files, in name order.
    public var names: [String] { kept.map { $0.name } }

    /// The bytes of one file by its normalised name, or nil when the folder holds no such file.
    public func data(for name: String) throws -> Data? {
        byName[ClassicArchive.normalised(name)]
    }

    /// The files as (normalised name, bytes), in name order: what the store packs into a `.wsz`.
    public var files: [(name: String, data: Data)] { kept }
}

extension ClassicSkin {
    /// The version of the Classic reader this build is: the number a report carries, so a report
    /// can be told apart from one another version wrote.
    public static let readerVersion = 1
}

extension ClassicSkinReport.Line {
    /// "MAIN.BMP — provided", with the reason when there is one, in the reader's language.
    public var shownText: String {
        var parts = [resource, status.shownName]
        if !shownDetail.isEmpty { parts.append(shownDetail) }
        return parts.joined(separator: " — ")
    }
}

extension ClassicSkinReport {
    /// One line per resource, "RESOURCE — status — detail" in the reader's language, after a first
    /// line with the overall status, whose words are given: what the report sheet shows and copies.
    public func text(statusWords: String) -> String {
        ([statusWords] + lines.map(\.shownText)).joined(separator: "\n")
    }

    /// A JSON object, keys sorted, pretty-printed:
    /// {"format": "classic", "version": 1, "id": <id or null>, "status": "compatible" |
    ///  "compatibleWithFallback" | "partial", "resources": [{"name", "status", "detail"}...]}.
    /// No path, no user name, no music data: only what the report holds and the id given.
    public func json(id: String?) -> Data {
        let resources: [[String: String]] = lines.map { line -> [String: String] in
            ["name": line.resource, "status": line.status.rawValue, "detail": line.detail]
        }
        // NSNull, not a Swift nil: it is the one value JSONSerialization writes as a JSON null, and
        // the one a nil boxed in Any cannot stand for.
        let identifier: Any
        if let given = id {
            identifier = given
        } else {
            identifier = NSNull()
        }
        let report: [String: Any] = [
            "format": "classic",
            "version": ClassicSkin.readerVersion,
            "id": identifier,
            "status": status.rawValue,
            "resources": resources,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report,
                                                     options: [.sortedKeys, .prettyPrinted]) else {
            // Every value here is a String, an Int, an NSNull or an array of those: nothing
            // JSONSerialization can refuse.
            return Data()
        }
        return data
    }
}