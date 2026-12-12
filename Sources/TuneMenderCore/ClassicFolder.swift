import Foundation

/// A Classic skin that is already unpacked: a folder the user chose, held to the same limits as a
/// `.wsz` and read the same way. No link is ever followed, nothing outside the folder is opened,
/// and the store packs the files back into a `.wsz` (`files`) before it keeps them.
///
/// The folder is opened once, without following a link, and so is the wrapping folder a skin is
/// often unpacked in: every listing and every read is then made relative to that open folder, one
/// component at a time and never following a link, so a folder swapped for a link during the
/// import changes nothing.
public struct ClassicFolder: ClassicSkinSource {
    /// One file of the skin before its bytes are read: the normalised name, the name as written on
    /// disk, and the size the directory gave.
    private struct Candidate {
        let name: String
        let originalName: String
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

    /// One entry of a folder, as the directory listed it and `fstatat` saw it (a link is seen as a
    /// link, never as what it points at).
    private struct Listing {
        let name: String
        let isDirectory: Bool
        let isSymbolicLink: Bool
        let isRegularFile: Bool
        /// A name starting with "." or the system's hidden flag (`UF_HIDDEN`), as the Finder hides.
        let isHidden: Bool
        let size: Int
    }

    /// A folder opened without following a link: listings and reads are made relative to it. It
    /// is closed when the last reference goes.
    private final class OpenFolder {
        let descriptor: Int32
        init(descriptor: Int32) { self.descriptor = descriptor }
        deinit { close(descriptor) }
    }

    /// The Classic files of the skin, in name order: what the store packs, before the HD files.
    private let kept: [(name: String, data: Data)]
    /// The same files by normalised name, for `data(for:)`.
    private let byName: [String: Data]
    /// The HD files, in path order, named by their relative path ("hd/4x/main.png"): what the pack
    /// adds after the Classic files. Empty when no manifest is at the base.
    private let hdFiles: [(name: String, data: Data)]
    /// The path table `data(atPath:)` reads, as the archive's does: the Classic files the folder
    /// keeps and the HD files, by path key (ClassicSkinPath.key); more than one file under a key
    /// is ambiguous.
    private let byPath: [String: [Data]]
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
        // Every file is read with the bounded read (A4), which opens it under the open base without
        // following a link and checks on the open file that it is a regular one.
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
        var table = [String: [Data]]()
        for (file, data) in Array(zip(files, fileData)) + Array(zip(hdFiles, hdData)) {
            table[ClassicSkinPath.key(file.relativePath), default: []].append(data)
        }
        var lookup = [String: Data]()
        for (index, file) in files.enumerated() { lookup[file.name] = fileData[index] }
        kept = zip(files, fileData).map { (name: $0.0.name, data: $0.1) }
        byName = lookup
        // The HD files in path order (sorted above), named by their relative path.
        self.hdFiles = zip(hdFiles, hdData).map { (name: $0.0.relativePath, data: $0.1) }
        byPath = table
        self.manifestPaths = manifestPaths
    }

    // MARK: Opening and reading without following a link

    /// The system's error for an errno value.
    private static func systemError(_ code: Int32) -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    /// The folder the user chose, opened without following a link (the store has refused a link
    /// already; one swapped in since is refused here, never followed).
    private static func openFolder(_ url: URL) throws -> OpenFolder {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let failure = errno
            // A link is refused with ELOOP, or with ENOTDIR (with O_DIRECTORY, macOS answers that
            // the link itself is not a folder): told apart from a plain file by `lstat`.
            var status = stat()
            if failure == ELOOP
                || (failure == ENOTDIR && lstat(url.path, &status) == 0 && status.st_mode & S_IFMT == S_IFLNK) {
                throw ClassicArchiveError.link(url.lastPathComponent)
            }
            throw systemError(failure)
        }
        return OpenFolder(descriptor: descriptor)
    }

    /// A folder inside an open folder, opened without following a link: nil when it is a link or
    /// no longer a folder (it was swapped since it was listed).
    private static func openSubfolder(_ name: String, in parent: OpenFolder) throws -> OpenFolder? {
        let descriptor = openat(parent.descriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let failure = errno
            if failure == ELOOP || failure == ENOTDIR { return nil }
            throw systemError(failure)
        }
        return OpenFolder(descriptor: descriptor)
    }

    /// Every entry of an open folder, one directory entry at a time ("." and ".." left out), each
    /// seen by `fstatat` without following a link. `body` sees the entries in the directory's
    /// order and can stop the listing by throwing; an entry whose name is not UTF-8, or that is
    /// gone by the time it is looked at, still reaches `body` as nil, so a cap counts it.
    private static func forEachEntry(of folder: OpenFolder, _ body: (Listing?) throws -> Void) throws {
        // `fdopendir` takes over the descriptor it is given: a duplicate, so ours stays open; the
        // duplicate shares the position, so the listing starts from the beginning explicitly.
        let duplicate = dup(folder.descriptor)
        guard duplicate >= 0 else { throw systemError(errno) }
        guard let stream = fdopendir(duplicate) else {
            let failure = errno
            close(duplicate)
            throw systemError(failure)
        }
        defer { closedir(stream) }
        rewinddir(stream)
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                let failure = errno
                if failure != 0 { throw systemError(failure) }
                return
            }
            // The name read in place from the record, d_namlen bytes and no more: records are of
            // variable length, and the whole d_name array is never copied.
            let length = Int(entry.pointee.d_namlen)
            let offset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
            let raw = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + offset, count: length)
            let name = String(bytes: raw, encoding: .utf8)
            if name == "." || name == ".." { continue }
            guard let name else {
                try body(nil)
                continue
            }
            var status = stat()
            guard fstatat(folder.descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
                try body(nil)
                continue
            }
            let type = status.st_mode & S_IFMT
            try body(Listing(name: name,
                             isDirectory: type == S_IFDIR,
                             isSymbolicLink: type == S_IFLNK,
                             isRegularFile: type == S_IFREG,
                             isHidden: name.hasPrefix(".") || status.st_flags & UInt32(UF_HIDDEN) != 0,
                             size: Int(clamping: status.st_size)))
        }
    }

    /// Every visible entry of an open folder (hidden ones left out, as the Finder shows it).
    private static func visibleEntries(of folder: OpenFolder) throws -> [Listing] {
        var listings = [Listing]()
        try forEachEntry(of: folder) { listing in
            if let listing, !listing.isHidden { listings.append(listing) }
        }
        return listings
    }

    /// The bytes of one file of the skin, read safely: `components` are opened one level at a
    /// time under the open base, every one with `O_NOFOLLOW` (a folder or a file replaced by a link
    /// after the listing is refused, never followed), the file non-blocking (a FIFO swapped in
    /// cannot hold the read), and checked on the open descriptor to be a regular file. It is read to
    /// its end or until it passes `limits.entryBytes` (a short read never passes for the whole
    /// file); over the bound is `entryTooLarge`. A link or a file that is not regular is
    /// `ClassicArchiveError.link(name)`; any other failure is the system's error.
    private static func readRegular(base: OpenFolder, _ components: [String], name: String,
                                    limits: ClassicArchiveLimits) throws -> Data {
        guard let last = components.last else { throw ClassicArchiveError.notAnArchive }
        // The folders on the way, each opened under the one before; the base stays open (it is
        // not ours to close), every other one is closed once the next is open.
        var directory = base.descriptor
        for component in components.dropLast() {
            let next = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let failure = errno
            if directory != base.descriptor { close(directory) }
            guard next >= 0 else {
                if failure == ELOOP || failure == ENOTDIR { throw ClassicArchiveError.link(name) }
                throw systemError(failure)
            }
            directory = next
        }
        let file = openat(directory, last, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        let failure = errno
        if directory != base.descriptor { close(directory) }
        guard file >= 0 else {
            if failure == ELOOP { throw ClassicArchiveError.link(name) }
            throw systemError(failure)
        }
        defer { close(file) }
        var status = stat()
        guard fstat(file, &status) == 0 else { throw systemError(errno) }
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
                throw systemError(errno)
            }
            if got == 0 { break }
            data.append(contentsOf: chunk[0 ..< got])
        }
        guard data.count <= limits.entryBytes else { throw ClassicArchiveError.entryTooLarge(name) }
        return data
    }

    // MARK: The files of the skin

    /// The skin's base, open, and the files of the skin, in name order: the folder's regular files,
    /// or those of the one folder it holds when that is all it holds (the base). Links, hidden
    /// files, `__MACOSX`, nested archives and every other sub-folder are left out; no byte is read
    /// here.
    private static func candidates(in folder: URL) throws -> (base: OpenFolder, candidates: [Candidate]) {
        let top = try openFolder(folder)
        let visible = try visibleEntries(of: top)
        // `__MACOSX` is macOS metadata, never part of a skin: it does not count when looking for a
        // wrapping folder (the files themselves are listed as they always were).
        let content = visible.filter { $0.name != "__MACOSX" }
        var base = top
        var listing = visible
        // One folder and nothing else: the wrapping folder a skin is often unpacked in. A link is
        // never that folder, whatever it points at; one swapped in since the listing is refused.
        if content.count == 1, content[0].isDirectory, !content[0].isSymbolicLink {
            guard let inner = try openSubfolder(content[0].name, in: top) else {
                throw ClassicArchiveError.link(content[0].name)
            }
            base = inner
            listing = try visibleEntries(of: inner)
        }

        var candidates = [Candidate]()
        for entry in listing {
            // A link (file or folder) is never followed; a nested archive is never opened; a skin
            // is flat, so the sub-folders of the base go as well. Every file read must be a
            // regular file (A4): anything else — a FIFO, a device — is left out.
            guard entry.isRegularFile, !entry.isSymbolicLink, !entry.isDirectory else { continue }
            let name = ClassicArchive.normalised(entry.name)
            guard !name.isEmpty else { continue }
            if ClassicArchive.isNestedArchive(name) { continue }
            candidates.append(Candidate(name: name, originalName: entry.name, size: entry.size,
                                        relativePath: name, components: [entry.name]))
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

    /// The HD files of the base's `hd` folders (A4): every folder of the base named "hd" in any
    /// ASCII case (two of them can sit side by side on a case-sensitive volume, as two folders of
    /// an archive can), never a link nor hidden, read down to "hd/a/b/file" with caps shared by all
    /// of them. Regular files only; links, hidden entries (a name starting with "." or the hidden
    /// flag), `__MACOSX`, the names the archive skips (`ClassicArchive.isIgnored`), nested archives
    /// and names that are not printable ASCII or hold a backslash are left out, and such a folder
    /// is not opened. The enumeration reads one directory entry at a time, each folder opened under
    /// its parent without following a link, and stops with `ClassicArchiveError.tooManyEntries` at
    /// the 65th folder it would open (each `hd` folder counted) or at the 1 025th directory entry it
    /// meets, hidden and unreadable ones included. A manifest under `hd` is an HD file like any
    /// other, and is counted as a manifest as well.
    private static func hdCandidates(base: OpenFolder) throws -> [Candidate] {
        let folders = try visibleEntries(of: base).sorted { $0.name < $1.name }.filter {
            $0.isDirectory && !$0.isSymbolicLink && $0.name.lowercasedASCII() == "hd"
        }
        var foldersOpened = 0
        var entriesMet = 0
        var found = [Candidate]()

        /// The entries of one open folder whose path under the base is `path`; `level` is the level
        /// of its entries under `hd` (1 for "hd/file", 3 for "hd/a/b/file", the deepest file read).
        func walk(_ folder: OpenFolder, path: [String], level: Int) throws {
            try forEachEntry(of: folder) { listing in
                // 1 024 directory entries in all allowed, the 1 025th stops it (A4).
                entriesMet += 1
                guard entriesMet <= ClassicFolder.hdEntryCap else { throw ClassicArchiveError.tooManyEntries }
                guard let listing else { return }
                let components = path + [listing.name]
                let relative = components.joined(separator: "/")
                if listing.isSymbolicLink || listing.isHidden || listing.name == "__MACOSX"
                    || ClassicArchive.isIgnored(relative) || !ClassicFolder.acceptableName(listing.name) {
                    return
                }
                if listing.isDirectory {
                    // Down to "hd/a/b/file": folders at levels 1 and 2 are opened, deeper ones not.
                    guard level <= 2 else { return }
                    // 64 folders allowed, the `hd` folders counted; the 65th stops it (A4).
                    foldersOpened += 1
                    guard foldersOpened <= ClassicFolder.hdFolderCap else { throw ClassicArchiveError.tooManyEntries }
                    // A folder swapped for a link since it was listed is left out, never followed.
                    guard let inner = try ClassicFolder.openSubfolder(listing.name, in: folder) else { return }
                    try walk(inner, path: components, level: level + 1)
                    return
                }
                let normalised = ClassicArchive.normalised(listing.name)
                if ClassicArchive.isNestedArchive(normalised) { return }
                // Every file read must be a regular file (A4): a FIFO or a device is left out
                // here, and checked again on the open file when it is read.
                guard listing.isRegularFile else { return }
                found.append(Candidate(name: normalised, originalName: listing.name, size: listing.size,
                                       relativePath: relative, components: components))
            }
        }

        for hd in folders {
            foldersOpened += 1
            guard foldersOpened <= ClassicFolder.hdFolderCap else { throw ClassicArchiveError.tooManyEntries }
            guard let opened = try openSubfolder(hd.name, in: base) else { continue }
            try walk(opened, path: [hd.name], level: 1)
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
        guard let found = byPath[ClassicSkinPath.key(path)] else { return nil }
        guard found.count == 1 else { throw ClassicSkinSourceError.ambiguous(path) }
        return found[0]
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