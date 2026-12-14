import Foundation
import Compression

/// The bounds a Classic skin archive must stay within. Skins come from the internet, so the
/// reader refuses anything oversized or odd instead of trusting the file.
public struct ClassicArchiveLimits: Sendable {
    /// The whole file.
    public var archiveBytes = 32 * 1024 * 1024
    /// Entries in the central directory.
    public var entries = 512
    /// Sum of the uncompressed sizes.
    public var totalBytes = 128 * 1024 * 1024
    /// One entry, uncompressed.
    public var entryBytes = 16 * 1024 * 1024

    public static let standard = ClassicArchiveLimits()

    public init() {}
}

/// Why an untrusted `.wsz` was refused. Every case carries the entry name when one is to blame.
public enum ClassicArchiveError: Error, Equatable {
    /// The file is over `limits.archiveBytes`.
    case tooLarge
    /// No end-of-central-directory record, or a broken directory.
    case notAnArchive
    /// Disk numbers other than 0, or ZIP64 markers.
    case multiVolume
    case tooManyEntries
    /// Encrypted entry: the name.
    case encrypted(String)
    /// Neither stored (0) nor deflate (8): the name.
    case unsupportedMethod(String)
    /// Absolute, "..", NUL, drive letter, backslash-rooted: the name as written.
    case unsafePath(String)
    /// A symbolic link or another special file: the name as written.
    case link(String)
    case entryTooLarge(String)
    case totalTooLarge
    /// Offsets or sizes outside the file: the name.
    case truncated(String)
    /// CRC-32 of the inflated bytes differs: the name.
    case badChecksum(String)
}

/// A bounded reader of "Classic" player skins: a `.wsz` file is a ZIP of small bitmaps and text
/// files. Nothing is written to disk, no path is opened, no process is started; inflate is the
/// system `Compression` framework (raw deflate) and CRC-32 is computed here.
public struct ClassicArchive: Sendable {
    /// One kept file of the skin.
    public struct Entry: Equatable, Sendable {
        /// The normalised name.
        public let name: String
        /// The name as written in the archive.
        public let originalName: String
        /// Uncompressed size, from the central directory.
        public let size: Int
    }

    /// What `data(for:)` needs beyond the public entry: where the local header is, how the bytes
    /// were compressed, and what they must add up to.
    private struct Record: Sendable {
        let name: String
        let originalName: String
        let size: Int
        let offset: Int
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let crc: UInt32
    }

    /// The files of the skin, in the archive's order, directories and ignored files left out.
    public let entries: [Entry]
    /// Uncompressed bytes charged to the limit. In preservingPaths mode
    /// this includes every entry, even ignored directories and metadata.
    public let totalBytes: Int
    /// Original names of what was skipped without error: directories, macOS metadata, archives
    /// nested inside the skin (never opened), and the earlier copy of a file given twice.
    public let ignored: [String]

    private let bytes: [UInt8]
    private let records: [Record]
    /// Every entry that passed the name rules, the copies a later duplicate replaces in the flat
    /// table included, and the HD files of a manifest's root: what `data(atPath:)` reads.
    private let paths: [Record]
    /// The indices in `paths` of each path key (ClassicSkinPath.key), built once: a lookup by path
    /// costs one key, whatever the number of entries and the length of their names.
    private let pathIndex: [String: [Int]]
    /// The manifest paths, as written, in the directory's order.
    private let manifestPaths: [String]

    /// Reads the directory and checks every rule; no entry is inflated yet.
    /// With preservingPaths, a pack is a tree of files, not a flat Windows
    /// skin. Keep embedded archives as data, and reject ambiguous paths.
    public init(data: Data, limits: ClassicArchiveLimits = .standard, preservingPaths: Bool = false) throws {
        let parsed = try ClassicArchive.parse(data: data, limits: limits, preservingPaths: preservingPaths)
        bytes = parsed.bytes
        records = parsed.records
        entries = parsed.entries
        totalBytes = parsed.totalBytes
        ignored = parsed.ignored
        paths = parsed.paths
        var index = [String: [Int]]()
        for (position, record) in parsed.paths.enumerated() {
            let key = ClassicSkinPath.key(record.originalName)
            if preservingPaths && index[key] != nil { throw ClassicSkinSourceError.ambiguous(record.originalName) }
            index[key, default: []].append(position)
        }
        pathIndex = index
        manifestPaths = parsed.manifests
    }

    /// What a successful parse produced: the copy of the file and what the directory gave.
    private struct Parsed {
        let bytes: [UInt8]
        let totalBytes: Int
        let records: [Record]
        let entries: [Entry]
        let ignored: [String]
        let paths: [Record]
        let manifests: [String]
    }

    /// One central-directory header, read but not yet judged: pass one keeps these, pass two
    /// applies the name rules and the per-entry refusals to them.
    private struct Header {
        let original: String
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let diskStart: UInt16
        let madeBy: UInt16
        let externalAttributes: UInt32
        let localOffset: Int
    }

    private static func parse(data: Data, limits: ClassicArchiveLimits, preservingPaths: Bool) throws -> Parsed {
        // The size first, before any copy is made.
        guard data.count <= limits.archiveBytes else { throw ClassicArchiveError.tooLarge }
        // One contiguous copy: every read below indexes from 0 and checks the range.
        let bytes = [UInt8](data)

        // The end-of-central-directory record, found backwards from the end of the file within
        // the last 65 557 bytes (22 bytes of record plus 65 535 of comment).
        let eocd = ClassicArchive.findEnd(of: bytes)
        guard let eocd else { throw ClassicArchiveError.notAnArchive }
        let diskNumber = try ClassicArchive.le16(bytes, eocd + 4)
        let directoryDisk = try ClassicArchive.le16(bytes, eocd + 6)
        let entriesOnDisk = try ClassicArchive.le16(bytes, eocd + 8)
        let totalEntries = try ClassicArchive.le16(bytes, eocd + 10)
        let directorySize = try ClassicArchive.le32(bytes, eocd + 12)
        let directoryOffset = try ClassicArchive.le32(bytes, eocd + 16)
        let commentLength = try ClassicArchive.le16(bytes, eocd + 20)

        guard diskNumber == 0, directoryDisk == 0 else { throw ClassicArchiveError.multiVolume }
        guard entriesOnDisk == totalEntries else { throw ClassicArchiveError.multiVolume }
        // ZIP64 markers: a 16-bit or 32-bit field at its maximum means the real value is elsewhere.
        guard totalEntries != 0xFFFF, directorySize != 0xFFFFFFFF, directoryOffset != 0xFFFFFFFF else {
            throw ClassicArchiveError.multiVolume
        }
        guard Int(totalEntries) <= limits.entries else { throw ClassicArchiveError.tooManyEntries }
        // The directory must lie inside the file, comment included.
        guard UInt64(directoryOffset) <= UInt64(bytes.count),
              UInt64(directorySize) <= UInt64(bytes.count) - UInt64(directoryOffset),
              UInt64(eocd) + 22 + UInt64(commentLength) <= UInt64(bytes.count) else {
            throw ClassicArchiveError.notAnArchive
        }

        // Pass one over the central directory: the names only, to find the HD manifests and their
        // folders. Nothing is refused here: a name the rules refuse is refused by pass two at its
        // own place in the directory, so the error an archive gets is the one it got before.
        // A structural error of the directory is kept with its place: pass two judges the entries
        // before it first, so an archive gets the error it got when the directory was read and
        // judged entry by entry.
        let scan = ClassicArchive.directoryHeaders(bytes, directoryOffset: Int(directoryOffset),
                                                   directorySize: Int(directorySize),
                                                   count: Int(totalEntries))
        let headers = scan.headers
        var manifests = [String]()
        for header in headers {
            guard (try? ClassicArchive.checkUnsafe(header.original)) != nil else { continue }
            if ClassicArchive.isIgnored(header.original) { continue }
            if ClassicSkinPath.isManifest(header.original) { manifests.append(header.original) }
        }

        // The HD root, the same rule as every source: with one manifest, its folder; with more,
        // every manifest's folder. Files under `<root>/hd/` are HD files: out of the flat table.
        let roots = ClassicSkinPath.HDRoots(manifests: manifests)

        var kept: [Record] = []
        var paths = [Record]()
        var skipped: [String] = []
        var total = 0
        // With one or more manifests, every entry of the path table counts, replaced copies and HD
        // files included; without one, exactly as today: a replaced entry no longer counts.
        var counted = 0

        for header in headers {
            let original = header.original
            // The name rules, in order: unsafe, ignored, normalised, nested.
            try ClassicArchive.checkUnsafe(original)
            if preservingPaths {
                try Task.checkCancellation()
                let kind = (header.externalAttributes >> 16) & 0xF000
                let directory = original.hasSuffix("/") || original.hasSuffix("\\")
                guard kind == 0 || kind == (directory ? 0x4000 : 0x8000) else {
                    throw ClassicArchiveError.link(original)
                }
                guard header.uncompressedSize <= limits.entryBytes else {
                    throw ClassicArchiveError.entryTooLarge(original)
                }
                counted += header.uncompressedSize
                guard counted <= limits.totalBytes else { throw ClassicArchiveError.totalTooLarge }
            }
            // Directories and macOS metadata are skipped without error; they still count in the
            // directory's entry count, but they are not kept and not counted in the total.
            if ClassicArchive.isIgnored(original) {
                skipped.append(original)
                continue
            }
            let name = ClassicArchive.normalised(original)
            // An archive inside the skin (a readme, an older version) is never opened: skipped.
            if !preservingPaths && ClassicArchive.isNestedArchive(name) {
                skipped.append(original)
                continue
            }

            // Refusals per entry, after the name rules, in this order: every entry of the path
            // table gets them, HD files included (without a manifest this is exactly today's
            // order, since every entry was kept or replaced a kept one).
            if header.flags & 0x0001 != 0 || header.flags & 0x0040 != 0 {
                throw ClassicArchiveError.encrypted(original)
            }
            if header.diskStart != 0 { throw ClassicArchiveError.multiVolume }
            if header.madeBy >> 8 == 3 {
                // Unix: the file type must be regular (0) or a regular file (0x8000), never a link.
                let fileType = (header.externalAttributes >> 16) & 0xF000
                if fileType != 0 && fileType != 0x8000 { throw ClassicArchiveError.link(original) }
            }
            if header.method != 0 && header.method != 8 {
                throw ClassicArchiveError.unsupportedMethod(original)
            }
            // UInt32 widened to Int: the sum cannot overflow, and the limits bound it anyway.
            guard header.uncompressedSize <= limits.entryBytes else {
                throw ClassicArchiveError.entryTooLarge(original)
            }
            // The path table: every entry that passes the name rules, the replaced copies of a
            // later duplicate included. It is built with or without manifests; `data(atPath:)`
            // reads from it. With one or more manifests, every entry of it counts towards the
            // total; without one, the total stays exactly as today (checked below).
            if !preservingPaths && !roots.isEmpty {
                guard counted + header.uncompressedSize <= limits.totalBytes else {
                    throw ClassicArchiveError.totalTooLarge
                }
                counted += header.uncompressedSize
            }
            paths.append(Record(name: name, originalName: original, size: header.uncompressedSize,
                                offset: header.localOffset, method: header.method,
                                compressedSize: header.compressedSize,
                                uncompressedSize: header.uncompressedSize, crc: header.crc))
            if preservingPaths { continue } // no O(n²) flat-name search for a pack

            // An HD file is never in the flat table: it replaces nothing and is replaced by
            // nothing. Only when the source carries a manifest, valid or not.
            if roots.contains(key: ClassicSkinPath.key(original)) { continue }

            // The same file twice, in two cases or two folders: unpacked on Windows, the later one
            // overwrites the earlier, so the later one is kept, as the original player did.
            let earlier = kept.firstIndex { $0.name == name }
            let replaced = earlier.map { kept[$0].size } ?? 0

            // Without a manifest, exactly as today: a replaced entry no longer counts, so the
            // running total loses it and gains the new one. With one or more, every entry of the
            // path table counts, and `counted` above has already been checked against the limit.
            if roots.isEmpty {
                guard total - replaced + header.uncompressedSize <= limits.totalBytes else {
                    throw ClassicArchiveError.totalTooLarge
                }
            }
            if let earlier {
                skipped.append(kept[earlier].originalName)
                kept.remove(at: earlier)
            }

            total += header.uncompressedSize - replaced
            kept.append(Record(name: name, originalName: original, size: header.uncompressedSize,
                               offset: header.localOffset, method: header.method,
                               compressedSize: header.compressedSize,
                               uncompressedSize: header.uncompressedSize, crc: header.crc))
        }
        // The entries before a broken header were judged; now the directory's own error.
        if let failure = scan.failure { throw failure }
        if preservingPaths { kept = paths }

        return Parsed(bytes: bytes, totalBytes: preservingPaths || !roots.isEmpty ? counted : total, records: kept,
                      entries: kept.map { Entry(name: $0.name, originalName: $0.originalName, size: $0.size) },
                      ignored: skipped, paths: paths, manifests: manifests)
    }

    /// Pass one of the directory: every central header read raw, in order, with the name decoded.
    /// Nothing else is judged here; the per-entry refusals wait for pass two. A header that cannot
    /// be read stops the scan: the headers before it are returned with the error, which pass two
    /// throws after judging them.
    private static func directoryHeaders(_ bytes: [UInt8], directoryOffset: Int, directorySize: Int,
                                         count: Int) -> (headers: [Header], failure: Error?) {
        var headers = [Header]()
        do {
            try ClassicArchive.readHeaders(bytes, directoryOffset: directoryOffset,
                                           directorySize: directorySize, count: count, into: &headers)
            return (headers, nil)
        } catch {
            return (headers, error)
        }
    }

    private static func readHeaders(_ bytes: [UInt8], directoryOffset: Int, directorySize: Int,
                                    count: Int, into headers: inout [Header]) throws {
        headers.reserveCapacity(count)
        var cursor = directoryOffset
        let directoryEnd = directoryOffset + directorySize

        for _ in 0..<count {
            // A central header: 46 bytes, then the name, the extra field and the comment.
            guard let signature = try? ClassicArchive.le32(bytes, cursor), signature == 0x02014b50,
                  cursor + 46 <= directoryEnd else {
                throw ClassicArchiveError.notAnArchive
            }
            let flags = try ClassicArchive.le16(bytes, cursor + 8)
            let method = try ClassicArchive.le16(bytes, cursor + 10)
            let crc = try ClassicArchive.le32(bytes, cursor + 16)
            let compressedSize = try ClassicArchive.le32(bytes, cursor + 20)
            let uncompressedSize = try ClassicArchive.le32(bytes, cursor + 24)
            let nameLength = try ClassicArchive.le16(bytes, cursor + 28)
            let extraLength = try ClassicArchive.le16(bytes, cursor + 30)
            let commentEntryLength = try ClassicArchive.le16(bytes, cursor + 32)
            let diskStart = try ClassicArchive.le16(bytes, cursor + 34)
            let madeBy = try ClassicArchive.le16(bytes, cursor + 4)
            let externalAttributes = try ClassicArchive.le32(bytes, cursor + 38)
            let localOffset = try ClassicArchive.le32(bytes, cursor + 42)

            guard cursor + 46 + Int(nameLength) + Int(extraLength) + Int(commentEntryLength) <= directoryEnd else {
                throw ClassicArchiveError.notAnArchive
            }
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + Int(nameLength))])
            let original = ClassicArchive.decodeName(nameBytes, utf8: flags & 0x0800 != 0)
            cursor += 46 + Int(nameLength) + Int(extraLength) + Int(commentEntryLength)

            headers.append(Header(original: original, flags: flags, method: method, crc: crc,
                                  compressedSize: Int(compressedSize), uncompressedSize: Int(uncompressedSize),
                                  diskStart: diskStart, madeBy: madeBy,
                                  externalAttributes: externalAttributes, localOffset: Int(localOffset)))
        }
    }

    /// The bytes of an entry by its normalised name, inflated and checked; nil when no such entry.
    /// Sizes and CRC come from the central header: the local ones may be zero when flag bit 3 is set.
    public func data(for name: String) throws -> Data? {
        let wanted = ClassicArchive.normalised(name)
        guard let record = records.first(where: { $0.name == wanted }) else { return nil }
        return try ClassicArchive.read(record, from: bytes)
    }

    /// The bytes of the file at a path inside the skin ("Blue Slate/hd/4x/main.png"), "\" read as
    /// "/" and compared without ASCII case; nil when no entry has that path. The path table holds
    /// every entry that passed the name rules, replaced copies and HD files included, so a path
    /// found twice (two folders, or two cases) throws `ClassicSkinSourceError.ambiguous`. The same
    /// inflate and CRC checks as `data(for:)` run here.
    public func data(atPath path: String) throws -> Data? {
        guard let matches = pathIndex[ClassicSkinPath.key(path)], let first = matches.first else {
            return nil
        }
        guard matches.count == 1 else { throw ClassicSkinSourceError.ambiguous(path) }
        return try ClassicArchive.read(paths[first], from: bytes)
    }

    /// The folder, inside the skin, of the file kept under that normalised name: "" at the top,
    /// else the folders as written, "/"-separated; nil when no file is kept under it.
    public func folder(of name: String) -> String? {
        let wanted = ClassicArchive.normalised(name)
        guard let record = records.first(where: { $0.name == wanted }) else { return nil }
        return ClassicSkinPath.folder(of: record.originalName)
    }

    /// The paths, as written, of every entry whose last component is TUNEMENDER-HD.JSON.
    public var hdManifestPaths: [String] { manifestPaths }

    /// The bytes of one record, inflated and checked: the local header's name and extra fields are
    /// skipped, the data read between them and the end of the compressed size, and the result
    /// checked against the central header's size and CRC-32.
    private static func read(_ record: Record, from bytes: [UInt8]) throws -> Data {
        // The local header: 30 bytes, then the name and the extra field; the data follows.
        guard let signature = try? ClassicArchive.le32(bytes, record.offset), signature == 0x04034b50 else {
            throw ClassicArchiveError.truncated(record.name)
        }
        let nameLength = try ClassicArchive.le16(bytes, record.offset + 26)
        let extraLength = try ClassicArchive.le16(bytes, record.offset + 28)
        let dataStart = record.offset + 30 + Int(nameLength) + Int(extraLength)
        let dataEnd = dataStart + record.compressedSize
        guard dataStart >= 0, dataEnd >= dataStart, dataEnd <= bytes.count else {
            throw ClassicArchiveError.truncated(record.name)
        }

        let result: [UInt8]
        switch record.method {
        case 0:
            // Stored: the bytes as they are; the sizes must agree.
            guard record.compressedSize == record.uncompressedSize else {
                throw ClassicArchiveError.truncated(record.name)
            }
            result = Array(bytes[dataStart..<dataEnd])
        case 8:
            // Deflate: inflate into a buffer of uncompressedSize + 1 bytes (at least 1) and never
            // grow it — that bound is what stops a decompression bomb.
            let capacity = record.uncompressedSize + 1
            var out = [UInt8](repeating: 0, count: max(1, capacity))
            let decoded: Int = bytes[dataStart..<dataEnd].withUnsafeBufferPointer { source in
                out.withUnsafeMutableBufferPointer { destination -> Int in
                    guard let src = source.baseAddress, let dst = destination.baseAddress else { return 0 }
                    return compression_decode_buffer(dst, destination.count, src, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard decoded == record.uncompressedSize else { throw ClassicArchiveError.truncated(record.name) }
            result = Array(out.prefix(decoded))
        default:
            throw ClassicArchiveError.truncated(record.name)
        }

        guard ClassicArchive.crc32(result) == record.crc else {
            throw ClassicArchiveError.badChecksum(record.name)
        }
        return Data(result)
    }

    /// The normalised name: used by callers to look a file up whatever its case.
    /// Backslashes become slashes, only the last path component is kept (skins are flat; a single
    /// wrapping folder is common), then ASCII letters are upper-cased (non-ASCII left as they are).
    public static func normalised(_ name: String) -> String {
        let last = name.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? ""
        return last.uppercasedASCII()
    }

    // MARK: The directory

    /// The offset of the end-of-central-directory record, searched backwards from the end of the
    /// file within the last 65 557 bytes, or nil when there is none.
    private static func findEnd(of bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 65_535)
        var offset = bytes.count - 22
        while offset >= lowest {
            if bytes[offset] == 0x50, bytes[offset + 1] == 0x4B, bytes[offset + 2] == 0x05, bytes[offset + 3] == 0x06 {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    /// Reads a little-endian integer at `offset`, checking the range: the only way the reader gets
    /// 2 or 4 bytes out of the file. No unaligned load, no force unwrap, no unchecked subscript.
    private static func le16(_ bytes: [UInt8], _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { throw ClassicArchiveError.notAnArchive }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func le32(_ bytes: [UInt8], _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { throw ClassicArchiveError.notAnArchive }
        return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    // MARK: Names

    /// Decodes a name: UTF-8 when flag bit 11 is set, otherwise CP437 — enough to decode bytes
    /// below 0x80 as ASCII and to replace each byte ≥ 0x80 by "_".
    private static func decodeName(_ nameBytes: [UInt8], utf8: Bool) -> String {
        if utf8, let text = String(data: Data(nameBytes), encoding: .utf8) { return text }
        // CP437 as far as it matters here: ASCII as it is, every other byte replaced by "_".
        let decoded = nameBytes.map { $0 < 0x80 ? $0 : UInt8(ascii: "_") }
        return String(decoding: decoded, as: UTF8.self)
    }

    /// The first name rule: a name that must not be kept at all — a NUL, a leading `/` or `\`,
    /// a drive letter (a `:` as the second character), or a `..` path component once backslashes
    /// have become slashes.
    private static func checkUnsafe(_ original: String) throws {
        if original.contains("\0")
            || original.hasPrefix("/") || original.hasPrefix("\\")
            || original.dropFirst().first == ":" {
            throw ClassicArchiveError.unsafePath(original)
        }
        let slashes = original.replacingOccurrences(of: "\\", with: "/")
        if slashes.components(separatedBy: "/").contains("..") {
            throw ClassicArchiveError.unsafePath(original)
        }
    }

    /// An archive inside the skin (a readme, an older version), by its normalised name: never
    /// opened, left out by every source.
    static func isNestedArchive(_ name: String) -> Bool {
        name.hasSuffix(".ZIP") || name.hasSuffix(".WSZ") || name.hasSuffix(".WAL")
    }

    /// Directories, macOS metadata and the other files a skin never needs: skipped without error.
    /// The name as written is checked, before normalisation drops the folders.
    /// Internal, not private: `ClassicFolder` leaves out the same names inside a skin's `hd` folder.
    static func isIgnored(_ original: String) -> Bool {
        let slashes = original.replacingOccurrences(of: "\\", with: "/")
        if slashes.hasSuffix("/") { return true }
        let components = slashes.components(separatedBy: "/")
        if components.contains("__MACOSX") { return true }
        let last = components.last ?? ""
        if last.hasPrefix("._") { return true }
        let lower = last.lowercased()
        return lower == ".ds_store" || lower == "thumbs.db" || lower == "desktop.ini"
    }

    // MARK: CRC-32

    /// CRC-32 of the bytes, polynomial 0xEDB88320, the table of 256 entries built once.
    private static let crcTable: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()

    /// Internal, not private: `ClassicPNG` checks its chunk CRCs with the same function.
    static func crc32(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    /// The same CRC-32 over a raw buffer, in place: `ClassicPNG` runs it over a chunk's type and
    /// data bytes where they lie in the file, without copying (the two agree byte for byte, the
    /// `[UInt8]` version above kept for the archive's own use).
    static func crc32(_ buffer: UnsafeRawBufferPointer) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        var index = 0
        while index < buffer.count {
            crc = crcTable[Int((crc ^ UInt32(buffer[index])) & 0xFF)] ^ (crc >> 8)
            index += 1
        }
        return crc ^ 0xFFFFFFFF
    }
}

