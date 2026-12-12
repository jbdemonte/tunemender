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
        /// The path `data(atPath:)` matches and the pack names the file by: for an HD file its
        /// path relative to the base as written on disk ("hd/4x/main.png"); for a Classic file of
        /// the base its normalised name, the name it is packed under, so the folder and its pack
        /// answer alike (a name holding "\" on disk included).
        let relativePath: String
        /// The components of its path under the base, as on disk: what the reader opens one level
        /// at a time.
        let components: [String]
    }

    /// One level of a folder, as the directory listed it.
    private struct Listing {
        let name: String
        let url: URL
        let isDirectory: Bool
        let isSymbolicLink: Bool
        let isRegularFile: Bool
        let size: Int?
    }

    /// The Classic files of the skin, in name order: what the store packs, before the HD files.
    private let kept: [(name: String, data: Data)]
    /// The same files by normalised name, for `data(for:)`.
    private let byName: [String: Data]
    /// The HD files, in path order, named by their relative path ("hd/4x/main.png"): what the pack
    /// adds after the Classic files. Empty when no manifest is at the base.
    private let hdFiles: [(name: String, data: Data)]
    /// Every file read, the copies a later duplicate replaces and the HD files included, each with
    /// its bytes: the path table `data(atPath:)` reads, as the archive's does.
    private let pathFiles: [(candidate: Candidate, data: Data)]
    /// How many files each lower-cased ASCII path of the table has: more than one is ambiguous.
    private let pathCounts: [String: Int]
    /// The manifest paths, as written relative to the base: the base's after its usual
    /// de-duplication (0 or 1), then every file so named under the base's `hd` folder.
    private let manifestPaths: [String]

    /// The most folders the `hd` enumeration opens, `hd` itself counted (A4: 64 allowed, the 65th
    /// stops it), and the most directory entries it lists in all (1 024, the 1 025th stops it).
    private static let hdFolderCap = 64
    private static let hdEntryCap = 1024

    /// Reads the folder's regular files, at its top level or inside one wrapping folder (a folder
    /// whose only visible content is one folder: its files are used, as `normalised` does for
    /// archives). Names are normalised exactly as `ClassicArchive.normalised` does.
    ///
    /// With a manifest at the base, the base's `hd` folder is read as well (A4): its regular files
    /// are HD files, kept with their relative path and left out of the flat table. Without one,
    /// nothing changes: the same files, the same bytes, the same limits.
    public init(folder: URL, limits: ClassicArchiveLimits = .standard) throws {
        let found = try ClassicFolder.candidates(in: folder)
        let candidates = found.candidates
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
        // Every file is read with the bounded read (A4), which opens it without following a link
        // and checks on the open file that it is a regular one.
        var read = [Candidate]()
        var readData = [Data]()
        read.reserveCapacity(candidates.count)
        readData.reserveCapacity(candidates.count)
        var readTotal = 0
        for candidate in candidates {
            let data = try ClassicFolder.readRegular(base: found.base, candidate.components,
                                                     name: candidate.name, limits: limits)
            // The total too: a size the directory could not give counted as nothing above.
            readTotal += data.count
            guard readTotal <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
            read.append(candidate)
            readData.append(data)
        }

        // Two files whose normalised names collide: the later one in name order wins, the earlier
        // is left out, as the archive does. The list is sorted, so "later" does not depend on the
        // order the directory happened to list them in.
        var lastOf = [String: Int]()
        for (index, file) in read.enumerated() { lastOf[file.name] = index }
        var files = [Candidate]()
        var fileData = [Data]()
        for (index, file) in read.enumerated() where lastOf[file.name] == index {
            files.append(file)
            fileData.append(readData[index])
        }

        // The base's manifest, counted after its usual de-duplication: the one file whose name is
        // TUNEMENDER-HD.JSON survived, or none — two files differing only in case count as one,
        // and the pack must give the archive the same count.
        var manifestPaths = [String]()
        if let manifest = files.first(where: { $0.name == ClassicSkinPath.manifestName }) {
            manifestPaths.append(manifest.relativePath)
        }

        // With a manifest at the base, the base's `hd` folder is read (A4): regular files only,
        // down to "hd/a/b/file", the enumeration stopped by its own caps. Its files count in the
        // same limits as the others, and are read with the bounded read.
        var hdFiles = [Candidate]()
        var hdData = [Data]()
        if !manifestPaths.isEmpty {
            // In path order before anything is read, so the errors, the manifests and the pack
            // never depend on the order the volume lists them in.
            let enumerated = try ClassicFolder.hdCandidates(base: found.base).sorted { left, right in
                let l = left.relativePath.lowercasedASCII()
                let r = right.relativePath.lowercasedASCII()
                return l == r ? left.relativePath < right.relativePath : l < r
            }
            // The HD files count in the same limits as the others: the entries check above counted
            // every Classic candidate, replaced copies included, so the HD ones join that count.
            guard candidates.count + enumerated.count <= limits.entries else {
                throw ClassicArchiveError.tooManyEntries
            }
            var hdTotal = readTotal
            for file in enumerated {
                // An HD file is named by its path in errors, as the archive names its entries.
                let data = try ClassicFolder.readRegular(base: found.base, file.components,
                                                         name: file.relativePath, limits: limits)
                hdTotal += data.count
                guard hdTotal <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
                hdFiles.append(file)
                hdData.append(data)
            }
            manifestPaths.append(contentsOf: enumerated.filter { $0.name == ClassicSkinPath.manifestName }
                                                        .map(\.relativePath))
        }

        // The path table: the Classic files the folder keeps (two at the base differing only in
        // case are one file here, as in the pack) and the HD files, with their bytes: what
        // `data(atPath:)` answers from, whatever the case and the "\" or "/" of the path asked.
        let table = zip(files, fileData).map { (candidate: $0.0, data: $0.1) }
            + zip(hdFiles, hdData).map { (candidate: $0.0, data: $0.1) }
        var counts = [String: Int]()
        for pair in table {
            let key = ClassicSkinPath.slashified(pair.candidate.relativePath).lowercasedASCII()
            counts[key, default: 0] += 1
        }
        var lookup = [String: Data]()
        for (index, file) in files.enumerated() { lookup[file.name] = fileData[index] }
        kept = zip(files, fileData).map { (name: $0.0.name, data: $0.1) }
        byName = lookup
        // The HD files in path order (sorted above), named by their relative path.
        self.hdFiles = zip(hdFiles, hdData).map { (name: $0.0.relativePath, data: $0.1) }
        pathFiles = table
        pathCounts = counts
        self.manifestPaths = manifestPaths
    }

    /// The bytes of one file of the skin, read safely: `components` are opened one level at a
    /// time under the base's descriptor, every one with `O_NOFOLLOW` (a folder or a file replaced
    /// by a link after the listing is refused, never followed), the file non-blocking (a FIFO
    /// swapped in cannot hold the read), and checked on the open descriptor to be a regular file.
    /// It is read to its end or until it passes `limits.entryBytes` (a short read never passes for
    /// the whole file); over the bound is `entryTooLarge`. A link or a file that is not regular is
    /// `ClassicArchiveError.link(name)`; any other failure is the system's error.
    private static func readRegular(base: URL, _ components: [String], name: String,
                                    limits: ClassicArchiveLimits) throws -> Data {
        func systemError() -> Error { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard let last = components.last else { throw ClassicArchiveError.notAnArchive }
        var directory = open(base.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard directory >= 0 else { throw systemError() }
        for component in components.dropLast() {
            let next = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let failure = errno
            close(directory)
            guard next >= 0 else {
                if failure == ELOOP || failure == ENOTDIR { throw ClassicArchiveError.link(name) }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure))
            }
            directory = next
        }
        let file = openat(directory, last, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        let failure = errno
        close(directory)
        guard file >= 0 else {
            if failure == ELOOP { throw ClassicArchiveError.link(name) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure))
        }
        defer { close(file) }
        var status = stat()
        guard fstat(file, &status) == 0 else { throw systemError() }
        guard status.st_mode & S_IFMT == S_IFREG else { throw ClassicArchiveError.link(name) }

        // At most one byte over the limit, without overflow for a limit of Int.max.
        let (over, overflow) = limits.entryBytes.addingReportingOverflow(1)
        let bound = overflow ? Int.max : over
        var data = Data()
        data.reserveCapacity(min(bound, max(0, Int(status.st_size))))
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while data.count < bound {
            let wanted = min(chunk.count, bound - data.count)
            let got = chunk.withUnsafeMutableBytes { read(file, $0.baseAddress, wanted) }
            if got < 0 {
                if errno == EINTR { continue }
                throw systemError()
            }
            if got == 0 { break }
            data.append(contentsOf: chunk[0 ..< got])
        }
        guard data.count <= limits.entryBytes else { throw ClassicArchiveError.entryTooLarge(name) }
        return data
    }

    /// The skin's base and the files of the skin, in name order: the folder's regular files, or
    /// those of the one folder it holds when that is all it holds (the base). Links, hidden files,
    /// `__MACOSX`, nested archives and every other sub-folder are left out; no byte is read here.
    private static func candidates(in folder: URL) throws -> (base: URL, candidates: [Candidate]) {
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
            // is flat, so the sub-folders of the base go as well. Every file read must be a
            // regular file (A4): anything else — a FIFO, a device — is left out.
            guard entry.isRegularFile, !entry.isSymbolicLink, !entry.isDirectory else { continue }
            let name = ClassicArchive.normalised(entry.name)
            guard !name.isEmpty else { continue }
            if ClassicArchive.isNestedArchive(name) { continue }
            candidates.append(Candidate(name: name, originalName: entry.name, url: entry.url,
                                        size: entry.size ?? 0, relativePath: name,
                                        components: [entry.name]))
        }
        // The later one in name order wins a collision, so the list is in name order; the name as
        // written breaks the tie, so the order never depends on the directory listing.
        let sorted = candidates.sorted { left, right in
            let byName = left.name.caseInsensitiveCompare(right.name)
            if byName == .orderedSame { return left.originalName < right.originalName }
            return byName == .orderedAscending
        }
        return (base, sorted)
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
                                    isRegularFile: values.isRegularFile == true,
                                    size: values.fileSize))
        }
        return listings
    }

    /// The HD files of the base's `hd` folders (A4), in enumeration order: every folder of the base
    /// named "hd" in any ASCII case (two of them can sit side by side on a case-sensitive volume,
    /// as two folders of an archive can), never a link, read down to "hd/a/b/file" with caps shared
    /// by all of them. Regular files only; links, hidden entries, `__MACOSX`, the names the archive
    /// skips (`ClassicArchive.isIgnored`), nested archives and names that are not printable ASCII
    /// or hold a backslash are left out. The enumeration is lazy (`FileManager`'s enumerator reads
    /// one directory entry at a time) and stops with `ClassicArchiveError.tooManyEntries` at the
    /// 65th folder it would open (each `hd` folder counted) or at the 1 025th directory entry it
    /// meets, hidden ones included. A manifest under `hd` is an HD file like any other, and is
    /// counted as a manifest as well.
    private static func hdCandidates(base: URL) throws -> [Candidate] {
        let folders = try ClassicFolder.list(base).sorted { $0.name < $1.name }.filter {
            $0.isDirectory && !$0.isSymbolicLink && $0.name.lowercasedASCII() == "hd"
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        var foldersOpened = 0
        var entriesMet = 0
        var found = [Candidate]()
        for hd in folders {
            foldersOpened += 1
            guard foldersOpened <= ClassicFolder.hdFolderCap else { throw ClassicArchiveError.tooManyEntries }
            // Hidden entries are listed, so the cap counts them, and left out below.
            guard let enumerator = FileManager.default.enumerator(
                at: hd.url, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { continue }
            while let url = enumerator.nextObject() as? URL {
                // 1 024 directory entries in all allowed, the 1 025th stops it (A4).
                entriesMet += 1
                guard entriesMet <= ClassicFolder.hdEntryCap else { throw ClassicArchiveError.tooManyEntries }
                let values = try url.resourceValues(forKeys: Set(keys))
                let name = url.lastPathComponent
                let isDirectory = values.isDirectory == true
                // The level under `hd`: 1 for "hd/file", 3 for "hd/a/b/file", the deepest file read.
                let level = enumerator.level
                let components = [hd.name] + url.pathComponents.suffix(level)
                let relative = components.joined(separator: "/")
                // A link is never followed (the enumerator does not descend into one either); a
                // hidden entry, `__MACOSX`, a name the archive skips, or a name that is not a path
                // this player accepts (A4) is left out, and such a folder is not opened.
                if values.isSymbolicLink == true || name.hasPrefix(".") || name == "__MACOSX"
                    || ClassicArchive.isIgnored(relative) || !ClassicFolder.acceptableName(name) {
                    if isDirectory { enumerator.skipDescendants() }
                    continue
                }
                if isDirectory {
                    // Down to "hd/a/b/file": folders at levels 1 and 2 are opened, deeper ones not.
                    guard level <= 2 else {
                        enumerator.skipDescendants()
                        continue
                    }
                    // 64 folders allowed, the `hd` folders counted; the 65th stops it (A4).
                    foldersOpened += 1
                    guard foldersOpened <= ClassicFolder.hdFolderCap else { throw ClassicArchiveError.tooManyEntries }
                    continue
                }
                let normalised = ClassicArchive.normalised(name)
                if ClassicArchive.isNestedArchive(normalised) { continue }
                // Every file read must be a regular file (A4): a FIFO or a device is left out
                // here, and checked again on the open file when it is read.
                guard values.isRegularFile == true else { continue }
                found.append(Candidate(name: normalised, originalName: name, url: url,
                                       size: values.fileSize ?? 0, relativePath: relative,
                                       components: components))
            }
        }
        return found
    }

    /// Whether a name is one this player accepts inside `hd`: printable ASCII (0x20 through 0x7E)
    /// and no backslash (A4, the manifest's own path rules).
    private static func acceptableName(_ name: String) -> Bool {
        guard !name.contains("\\") else { return false }
        return name.utf8.allSatisfy { $0 >= 0x20 && $0 <= 0x7E }
    }

    // MARK: ClassicSkinSource

    /// The normalised names of the Classic files, in name order: the HD files are not among them
    /// when a manifest is at the base (A4: out of the flat table, never reported).
    public var names: [String] { kept.map { $0.name } }

    /// The bytes of one Classic file by its normalised name, or nil when the folder holds no such
    /// file: an HD file is reachable only through `data(atPath:)`.
    public func data(for name: String) throws -> Data? {
        byName[ClassicArchive.normalised(name)]
    }

    /// The folder of the file kept under that name: "" for every Classic file, the base being the
    /// root (A4); nil when no file is kept under it.
    public func folder(of name: String) -> String? {
        byName[ClassicArchive.normalised(name)] == nil ? nil : ""
    }

    /// The bytes of the file at that path inside the skin, "\" read as "/" and compared without
    /// ASCII case; nil when no file of the skin has it. Two files with one path (in two cases, or
    /// with "\" and "/") throw `ClassicSkinSourceError.ambiguous`, as the archive does.
    public func data(atPath path: String) throws -> Data? {
        let key = ClassicSkinPath.slashified(path).lowercasedASCII()
        var match: Data?
        var seen = 0
        for pair in pathFiles where ClassicSkinPath.slashified(pair.candidate.relativePath)
            .lowercasedASCII() == key {
            seen += 1
            match = pair.data
        }
        guard seen > 0 else { return nil }
        guard seen == 1 else { throw ClassicSkinSourceError.ambiguous(path) }
        return match
    }

    /// The manifest paths, as written relative to the base: the base's after its usual
    /// de-duplication (0 or 1), then every file so named under the base's `hd` folder. Empty when
    /// no manifest is at the base: the `hd` folder is then left unread, as A4 says.
    public var hdManifestPaths: [String] { manifestPaths }

    /// The files as (name, bytes): the Classic files in name order, exactly as today, then the HD
    /// files in path order named by their relative path ("hd/4x/main.png") — what the store packs
    /// into a `.wsz` (A4). A folder without a manifest packs into the same bytes as before.
    public var files: [(name: String, data: Data)] { kept + hdFiles }
}

extension ClassicSkin {
    /// The version of the Classic reader this build is: the number a report carries, so a report
    /// can be told apart from one another version wrote. 2 since task 084 (the HD pictures).
    public static let readerVersion = 2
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