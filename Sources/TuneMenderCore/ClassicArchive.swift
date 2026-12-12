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
    /// Original names of what was skipped without error: directories, macOS metadata, archives
    /// nested inside the skin (never opened), and the earlier copy of a file given twice.
    public let ignored: [String]

    private let bytes: [UInt8]
    private let records: [Record]

    /// Reads the directory and checks every rule; no entry is inflated yet.
    public init(data: Data, limits: ClassicArchiveLimits = .standard) throws {
        let parsed = try ClassicArchive.parse(data: data, limits: limits)
        bytes = parsed.bytes
        records = parsed.records
        entries = parsed.entries
        ignored = parsed.ignored
    }

    /// What a successful parse produced: the copy of the file and what the directory gave.
    private struct Parsed {
        let bytes: [UInt8]
        let records: [Record]
        let entries: [Entry]
        let ignored: [String]
    }

    private static func parse(data: Data, limits: ClassicArchiveLimits) throws -> Parsed {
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

        var kept: [Record] = []
        var skipped: [String] = []
        var total = 0
        var cursor = Int(directoryOffset)
        let directoryEnd = Int(directoryOffset) + Int(directorySize)

        for _ in 0..<Int(totalEntries) {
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

            // The name rules, in order: unsafe, ignored, normalised, nested, duplicate.
            try ClassicArchive.checkUnsafe(original)
            // Directories and macOS metadata are skipped without error; they still count in the
            // directory's entry count, but they are not kept and not counted in the total.
            if ClassicArchive.isIgnored(original) {
                skipped.append(original)
                continue
            }
            let name = ClassicArchive.normalised(original)
            // An archive inside the skin (a readme, an older version) is never opened: skipped.
            if name.hasSuffix(".ZIP") || name.hasSuffix(".WSZ") || name.hasSuffix(".WAL") {
                skipped.append(original)
                continue
            }
            // The same file twice, in two cases or two folders: unpacked on Windows, the later one
            // overwrites the earlier, so the later one is kept, as the original player did.
            let earlier = kept.firstIndex { $0.name == name }
            let replaced = earlier.map { kept[$0].size } ?? 0

            // Refusals per entry, after the name rules, in this order.
            if flags & 0x0001 != 0 || flags & 0x0040 != 0 { throw ClassicArchiveError.encrypted(original) }
            if diskStart != 0 { throw ClassicArchiveError.multiVolume }
            if madeBy >> 8 == 3 {
                // Unix: the file type must be regular (0) or a regular file (0x8000), never a link.
                let fileType = (externalAttributes >> 16) & 0xF000
                if fileType != 0 && fileType != 0x8000 { throw ClassicArchiveError.link(original) }
            }
            if method != 0 && method != 8 { throw ClassicArchiveError.unsupportedMethod(original) }
            // UInt32 widened to Int: the sum cannot overflow, and the limits bound it anyway.
            guard Int(uncompressedSize) <= limits.entryBytes else { throw ClassicArchiveError.entryTooLarge(original) }
            guard total - replaced + Int(uncompressedSize) <= limits.totalBytes else {
                throw ClassicArchiveError.totalTooLarge
            }
            if let earlier {
                skipped.append(kept[earlier].originalName)
                kept.remove(at: earlier)
            }

            total += Int(uncompressedSize) - replaced
            kept.append(Record(name: name, originalName: original, size: Int(uncompressedSize),
                               offset: Int(localOffset), method: method,
                               compressedSize: Int(compressedSize), uncompressedSize: Int(uncompressedSize),
                               crc: crc))
        }

        return Parsed(bytes: bytes, records: kept,
                      entries: kept.map { Entry(name: $0.name, originalName: $0.originalName, size: $0.size) },
                      ignored: skipped)
    }

    /// The bytes of an entry by its normalised name, inflated and checked; nil when no such entry.
    /// Sizes and CRC come from the central header: the local ones may be zero when flag bit 3 is set.
    public func data(for name: String) throws -> Data? {
        let wanted = ClassicArchive.normalised(name)
        guard let record = records.first(where: { $0.name == wanted }) else { return nil }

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

    /// Directories, macOS metadata and the other files a skin never needs: skipped without error.
    /// The name as written is checked, before normalisation drops the folders.
    private static func isIgnored(_ original: String) -> Bool {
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

private extension String {
    /// Upper-cases ASCII letters only; non-ASCII characters are left as they are. Done on the
    /// UTF-8 bytes: only `a`...`z` (0x61...0x7A) change, and no multi-byte sequence contains
    /// such a byte, so the rest of the text passes through untouched.
    func uppercasedASCII() -> String {
        let upper = utf8.map { byte -> UInt8 in
            byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") ? byte - 32 : byte
        }
        return String(decoding: upper, as: UTF8.self)
    }
}