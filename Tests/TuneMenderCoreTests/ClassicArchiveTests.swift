import XCTest
import Compression
import Foundation
@testable import TuneMenderCore

/// Builds ZIP archives in memory: local headers, data, central headers and the end record.
/// Only what the reader looks at is written; the names go in as UTF-8 with flag bit 11 set.
private struct ZipBuilder {
    private struct Item {
        let name: String
        let data: Data
        let method: UInt16
        let flags: UInt16
        let madeBy: UInt16
        let externalAttributes: UInt32
        let declaredSize: UInt32?
        let crc: UInt32?
    }

    private var items: [Item] = []

    mutating func add(name: String, data: Data, method: UInt16 = 0, flags: UInt16 = 0,
                      madeBy: UInt16 = 20, externalAttributes: UInt32 = 0,
                      declaredSize: UInt32? = nil, crc: UInt32? = nil) {
        items.append(Item(name: name, data: data, method: method, flags: flags, madeBy: madeBy,
                          externalAttributes: externalAttributes, declaredSize: declaredSize, crc: crc))
    }

    func build(entryCountOverride: UInt16? = nil) -> Data {
        var out = Data()
        var central = Data()
        var offsets: [UInt32] = []

        for item in items {
            let name = Data(item.name.utf8)
            let payload: Data
            let compressedSize: UInt32
            if item.method == 8 {
                let compressed = ZipBuilder.deflate(item.data)
                payload = compressed
                compressedSize = UInt32(compressed.count)
            } else {
                payload = item.data
                compressedSize = UInt32(item.data.count)
            }
            let uncompressedSize = item.declaredSize ?? UInt32(item.data.count)
            let checksum = item.crc ?? ZipBuilder.crc32(item.data)

            offsets.append(UInt32(out.count))
            out += ZipBuilder.le32(0x04034b50)          // local header signature
            out += ZipBuilder.le16(20)                  // version needed
            out += ZipBuilder.le16(item.flags)
            out += ZipBuilder.le16(item.method)
            out += ZipBuilder.le32(0)                   // time, date
            out += ZipBuilder.le32(checksum)
            out += ZipBuilder.le32(compressedSize)
            out += ZipBuilder.le32(uncompressedSize)
            out += ZipBuilder.le16(UInt16(name.count))
            out += ZipBuilder.le16(0)                   // extra length
            out += name
            out += payload

            central += ZipBuilder.le32(0x02014b50)      // central header signature
            central += ZipBuilder.le16(item.madeBy)
            central += ZipBuilder.le16(20)              // version needed
            central += ZipBuilder.le16(item.flags)
            central += ZipBuilder.le16(item.method)
            central += ZipBuilder.le32(0)               // time, date
            central += ZipBuilder.le32(checksum)
            central += ZipBuilder.le32(compressedSize)
            central += ZipBuilder.le32(uncompressedSize)
            central += ZipBuilder.le16(UInt16(name.count))
            central += ZipBuilder.le16(0)               // extra length
            central += ZipBuilder.le16(0)               // comment length
            central += ZipBuilder.le16(0)               // disk start
            central += ZipBuilder.le16(0)               // internal attributes
            central += ZipBuilder.le32(item.externalAttributes)
            central += ZipBuilder.le32(offsets.last!)   // local header offset
            central += name
        }

        let directoryOffset = UInt32(out.count)
        out += central
        out += ZipBuilder.le32(0x06054b50)              // end-of-central-directory signature
        out += ZipBuilder.le16(0)                       // disk number
        out += ZipBuilder.le16(0)                       // disk of the directory
        let count = entryCountOverride ?? UInt16(items.count)
        out += ZipBuilder.le16(count)                   // entries on this disk
        out += ZipBuilder.le16(count)                   // total entries
        out += ZipBuilder.le32(UInt32(central.count))   // directory size
        out += ZipBuilder.le32(directoryOffset)         // directory offset
        out += ZipBuilder.le16(0)                       // comment length
        return out
    }

    // MARK: The pieces

    private static func le16(_ value: UInt16) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    private static func le32(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    /// Raw deflate through the system Compression framework, as a `.wsz` writer would.
    private static func deflate(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        // Deflate never grows data by more than a few bytes per block: room enough for any input here.
        let capacity = data.count + data.count / 2 + 1024
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { destination -> Int in
            data.withUnsafeBytes { source in
                compression_encode_buffer(destination.baseAddress!, destination.count,
                                          source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        precondition(written > 0, "deflate failed")
        out.count = written
        return out
    }

    /// A private copy of the CRC-32 the reader computes, polynomial 0xEDB88320.
    private static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            table[index] = value
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

final class ClassicArchiveTests: XCTestCase {
    private func archive(_ build: (inout ZipBuilder) -> Void) throws -> Data {
        var builder = ZipBuilder()
        build(&builder)
        return builder.build()
    }

    private func read(_ data: Data, _ limits: ClassicArchiveLimits = .standard) throws -> ClassicArchive {
        try ClassicArchive(data: data, limits: limits)
    }

    private func expect(_ data: Data, limits: ClassicArchiveLimits = .standard,
                        _ error: ClassicArchiveError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try read(data, limits), file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, error, file: file, line: line)
        }
    }

    // MARK: Reading entries back

    func testStoredAndDeflatedEntriesAreReadExactly() throws {
        let stored = Data("hello skin".utf8)
        let deflated = Data((0..<300).map { UInt8($0 % 251) })
        let data = try archive { builder in
            builder.add(name: "read.txt", data: stored)
            builder.add(name: "bomb.bmp", data: deflated, method: 8)
        }
        let archive = try read(data)

        XCTAssertEqual(archive.entries.map(\.name), ["READ.TXT", "BOMB.BMP"])
        XCTAssertEqual(archive.entries.map(\.originalName), ["read.txt", "bomb.bmp"])
        XCTAssertEqual(archive.entries.map(\.size), [stored.count, deflated.count])
        XCTAssertEqual(archive.ignored, [])
        XCTAssertEqual(try archive.data(for: "read.txt"), stored)
        XCTAssertEqual(try archive.data(for: "BOMB.BMP"), deflated)
    }

    func testLookupIgnoresCaseAndUnknownNamesGiveNil() throws {
        let data = try archive { $0.add(name: "Main.bmp", data: Data("x".utf8)) }
        let archive = try read(data)
        XCTAssertEqual(try archive.data(for: "main.bmp"), Data("x".utf8))
        XCTAssertEqual(try archive.data(for: "MAIN.BMP"), Data("x".utf8))
        XCTAssertNil(try archive.data(for: "missing.bmp"))
    }

    func testAWrapperFolderAndBackslashesAreDropped() throws {
        let data = try archive { builder in
            builder.add(name: "MySkin/Main.bmp", data: Data("one".utf8))
            builder.add(name: "Other\\Skin.txt", data: Data("two".utf8))
        }
        let archive = try read(data)
        XCTAssertEqual(archive.entries.map(\.name), ["MAIN.BMP", "SKIN.TXT"])
        XCTAssertEqual(archive.entries.map(\.originalName), ["MySkin/Main.bmp", "Other\\Skin.txt"])
        XCTAssertEqual(try archive.data(for: "main.bmp"), Data("one".utf8))
        XCTAssertEqual(try archive.data(for: "skin.txt"), Data("two".utf8))
    }

    func testDirectoriesAndMacMetadataAreIgnored() throws {
        let data = try archive { builder in
            builder.add(name: "__MACOSX/._Main.bmp", data: Data())
            builder.add(name: "MySkin/", data: Data())
            builder.add(name: ".DS_Store", data: Data())
            builder.add(name: "Thumbs.db", data: Data())
            builder.add(name: "desktop.ini", data: Data())
            builder.add(name: "real.bmp", data: Data("keep".utf8))
        }
        let archive = try read(data)
        XCTAssertEqual(archive.entries.map(\.name), ["REAL.BMP"])
        XCTAssertEqual(archive.ignored, ["__MACOSX/._Main.bmp", "MySkin/", ".DS_Store", "Thumbs.db", "desktop.ini"])
        XCTAssertEqual(try archive.data(for: "real.bmp"), Data("keep".utf8))
    }

    // MARK: The refusals

    func testRandomBytesAndEmptyDataAreNotArchives() {
        expect(Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]), .notAnArchive)
        expect(Data(), .notAnArchive)
    }

    func testAFileOverTheLimitIsTooLarge() throws {
        let data = try archive { $0.add(name: "a.bmp", data: Data(repeating: 7, count: 64)) }
        var limits = ClassicArchiveLimits()
        limits.archiveBytes = 32
        expect(data, limits: limits, .tooLarge)
    }

    func testMoreEntriesThanTheLimitAreRefused() throws {
        let data = try archive { builder in
            builder.add(name: "a.bmp", data: Data("a".utf8))
            builder.add(name: "b.bmp", data: Data("b".utf8))
        }
        var limits = ClassicArchiveLimits()
        limits.entries = 1
        expect(data, limits: limits, .tooManyEntries)
    }

    func testAnEncryptedEntryIsRefused() throws {
        let data = try archive { $0.add(name: "secret.bmp", data: Data("x".utf8), flags: 0x0001) }
        expect(data, .encrypted("secret.bmp"))
    }

    func testAMethodNeitherStoredNorDeflatedIsRefused() throws {
        let data = try archive { $0.add(name: "wma.bmp", data: Data("x".utf8), method: 12) }
        expect(data, .unsupportedMethod("wma.bmp"))
    }

    func testUnsafePathsAreRefused() throws {
        expect(try archive { $0.add(name: "../x.bmp", data: Data("x".utf8)) }, .unsafePath("../x.bmp"))
        expect(try archive { $0.add(name: "/x.bmp", data: Data("x".utf8)) }, .unsafePath("/x.bmp"))
        expect(try archive { $0.add(name: "C:\\x.bmp", data: Data("x".utf8)) }, .unsafePath("C:\\x.bmp"))
        expect(try archive { $0.add(name: "a\0b.bmp", data: Data("x".utf8)) }, .unsafePath("a\0b.bmp"))
    }

    func testASymbolicLinkIsRefused() throws {
        let data = try archive {
            $0.add(name: "evil.bmp", data: Data("x".utf8), madeBy: 0x0314, externalAttributes: 0xA1FF0000)
        }
        expect(data, .link("evil.bmp"))
    }

    func testHDEntriesGetThePerEntryRefusalsToo() throws {
        // A manifest at "s", so "s/hd/..." holds HD files, out of the flat table: they still get
        // every refusal an entry gets, and the archive is refused as for any other entry.
        func skin(_ add: (inout ZipBuilder) -> Void) throws -> Data {
            try archive { builder in
                builder.add(name: "s/MAIN.BMP", data: Data("m".utf8))
                builder.add(name: "s/TUNEMENDER-HD.JSON", data: Data("{}".utf8))
                add(&builder)
            }
        }
        expect(try skin { $0.add(name: "s/hd/4x/a.png", data: Data("x".utf8), flags: 0x0001) },
               .encrypted("s/hd/4x/a.png"))
        expect(try skin { $0.add(name: "s/hd/4x/b.png", data: Data("x".utf8), method: 12) },
               .unsupportedMethod("s/hd/4x/b.png"))
        expect(try skin {
            $0.add(name: "s/hd/4x/c.png", data: Data("x".utf8), madeBy: 0x0314, externalAttributes: 0xA1FF0000)
        }, .link("s/hd/4x/c.png"))
        var limits = ClassicArchiveLimits()
        limits.entryBytes = 10
        expect(try skin { $0.add(name: "s/hd/4x/d.png", data: Data(repeating: 1, count: 20)) },
               limits: limits, .entryTooLarge("s/hd/4x/d.png"))
        // And the same entry, fine, is read by its path only.
        let fine = try read(try skin { $0.add(name: "s/hd/4x/e.png", data: Data("png".utf8)) })
        XCTAssertEqual(fine.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try fine.data(atPath: "S/HD/4X/E.PNG"), Data("png".utf8))
    }

    func testABrokenHeaderAfterARefusedEntryKeepsThatEntrysError() throws {
        // No manifest. The first entry is encrypted, the second entry's central header is broken:
        // the entries are judged in the directory's order, so the first error met is the
        // encryption, as it was when the directory was read and judged in one pass.
        var data = try archive { builder in
            builder.add(name: "secret.bmp", data: Data("x".utf8), flags: 0x0001)
            builder.add(name: "b.bmp", data: Data("y".utf8))
        }
        let signature: [UInt8] = [0x50, 0x4B, 0x01, 0x02]
        var headers = [Int]()
        var offset = 0
        while offset + 4 <= data.count {
            if Array(data[data.startIndex + offset ..< data.startIndex + offset + 4]) == signature {
                headers.append(offset)
            }
            offset += 1
        }
        XCTAssertEqual(headers.count, 2)
        data.replacingBytes(at: headers[1], with: [0x00, 0x00, 0x00, 0x00])
        expect(data, .encrypted("secret.bmp"))
        // The same broken header after a sound entry: the directory's own error.
        var plain = try archive { builder in
            builder.add(name: "a.bmp", data: Data("x".utf8))
            builder.add(name: "b.bmp", data: Data("y".utf8))
        }
        var second = 0
        var seen = 0
        offset = 0
        while offset + 4 <= plain.count {
            if Array(plain[plain.startIndex + offset ..< plain.startIndex + offset + 4]) == signature {
                seen += 1
                if seen == 2 { second = offset }
            }
            offset += 1
        }
        plain.replacingBytes(at: second, with: [0x00, 0x00, 0x00, 0x00])
        expect(plain, .notAnArchive)
    }

    func testOfTwoEntriesWithTheSameNormalisedNameTheLaterIsKept() throws {
        let data = try archive { builder in
            builder.add(name: "a/MAIN.BMP", data: Data("one".utf8))
            builder.add(name: "b/main.bmp", data: Data("two!".utf8))
            builder.add(name: "text.bmp", data: Data("t".utf8))
        }
        let archive = try read(data)
        XCTAssertEqual(archive.entries.map(\.name), ["MAIN.BMP", "TEXT.BMP"])
        XCTAssertEqual(archive.entries.first?.originalName, "b/main.bmp")
        XCTAssertEqual(try archive.data(for: "main.bmp"), Data("two!".utf8))
        XCTAssertTrue(archive.ignored.contains("a/MAIN.BMP"))
    }

    func testAReplacedCopyDoesNotCountTowardsTheTotal() throws {
        let data = try archive { builder in
            builder.add(name: "a/main.bmp", data: Data(repeating: 1, count: 8))
            builder.add(name: "b/main.bmp", data: Data(repeating: 2, count: 8))
        }
        var limits = ClassicArchiveLimits()
        limits.totalBytes = 10
        XCTAssertEqual(try read(data, limits).entries.count, 1)
    }

    func testAnEntryOverTheLimitIsRefused() throws {
        let data = try archive { $0.add(name: "big.bmp", data: Data(repeating: 1, count: 20)) }
        var limits = ClassicArchiveLimits()
        limits.entryBytes = 10
        expect(data, limits: limits, .entryTooLarge("big.bmp"))
    }

    func testTheSumOfTheSizesIsChecked() throws {
        let data = try archive { builder in
            builder.add(name: "a.bmp", data: Data(repeating: 1, count: 8))
            builder.add(name: "b.bmp", data: Data(repeating: 2, count: 8))
        }
        var limits = ClassicArchiveLimits()
        limits.totalBytes = 10
        expect(data, limits: limits, .totalTooLarge)
    }

    func testAnEntryThatIsItselfAnArchiveIsSkippedUnopened() throws {
        let data = try archive { builder in
            builder.add(name: "inner.zip", data: Data("x".utf8))
            builder.add(name: "old/skin.WSZ", data: Data("x".utf8))
            builder.add(name: "main.bmp", data: Data("m".utf8))
        }
        let archive = try read(data)
        XCTAssertEqual(archive.entries.map(\.name), ["MAIN.BMP"])
        XCTAssertEqual(archive.ignored, ["inner.zip", "old/skin.WSZ"])
        XCTAssertNil(try archive.data(for: "inner.zip"))
    }

    func testAZip64EntryCountIsRefused() throws {
        var data = try archive { $0.add(name: "a.bmp", data: Data("x".utf8)) }
        // Entries on this disk and total entries, both at the ZIP64 marker 0xFFFF. The end
        // record is the last 22 bytes; the two counts sit at offsets 8 and 10 of it.
        data.replacingBytes(at: data.count - 22 + 8, with: [0xFF, 0xFF, 0xFF, 0xFF])
        expect(data, .multiVolume)
    }

    // MARK: The bytes of an entry

    func testADeflatedEntryThatClaimsTooFewBytesIsATruncatedBomb() throws {
        let deflated = Data((0..<300).map { UInt8($0 % 251) })
        let data = try archive { $0.add(name: "bomb.bmp", data: deflated, method: 8, declaredSize: 10) }
        let archive = try read(data)
        XCTAssertThrowsError(try archive.data(for: "bomb.bmp")) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .truncated("BOMB.BMP"))
        }
    }

    func testADeflatedEntryThatClaimsTooManyBytesIsTruncated() throws {
        let deflated = Data((0..<50).map { UInt8($0 % 251) })
        let data = try archive { $0.add(name: "short.bmp", data: deflated, method: 8, declaredSize: 500) }
        let archive = try read(data)
        XCTAssertThrowsError(try archive.data(for: "short.bmp")) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .truncated("SHORT.BMP"))
        }
    }

    func testAStoredEntryWhoseSizesDisagreeIsTruncated() throws {
        let data = try archive { $0.add(name: "odd.txt", data: Data("abc".utf8), declaredSize: 99) }
        let archive = try read(data)
        XCTAssertThrowsError(try archive.data(for: "odd.txt")) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .truncated("ODD.TXT"))
        }
    }

    func testAWrongChecksumIsRefused() throws {
        let data = try archive { $0.add(name: "bad.bmp", data: Data("hello".utf8), crc: 0xDEADBEEF) }
        let archive = try read(data)
        XCTAssertThrowsError(try archive.data(for: "bad.bmp")) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .badChecksum("BAD.BMP"))
        }
    }

    func testALocalHeaderPastTheEndIsTruncated() throws {
        var data = try archive { $0.add(name: "a.bmp", data: Data("x".utf8)) }
        // The end record (the last 22 bytes) gives the directory offset at eocd + 16; the only
        // central header starts there, and its local header offset field sits at + 42.
        let directoryOffset = try XCTUnwrap(data.le32(data.count - 22 + 16))
        let offsetField = Int(directoryOffset) + 42
        data.replaceSubrange(offsetField..<(offsetField + 4), with: [0xFF, 0xFF, 0x00, 0x00])
        let archive = try read(data)
        XCTAssertThrowsError(try archive.data(for: "a.bmp")) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .truncated("A.BMP"))
        }
    }

    // MARK: The end record and the names

    func testACommentAfterTheEndRecordIsStillRead() throws {
        var data = try archive { $0.add(name: "a.bmp", data: Data("x".utf8)) }
        data += Data("a comment".utf8)
        // The comment length at end-of-central-directory + 20 must say how much follows.
        let eocd = data.count - 22 - "a comment".count
        data.replaceSubrange((eocd + 20)..<(eocd + 22), with: [UInt8("a comment".count), 0])
        let archive = try read(data)
        XCTAssertEqual(archive.entries.map(\.name), ["A.BMP"])
        XCTAssertEqual(try archive.data(for: "a.bmp"), Data("x".utf8))
    }

    func testNormalisedKeepsTheLastComponentAndUpperCasesIt() {
        XCTAssertEqual(ClassicArchive.normalised("Skin\\Main.bmp"), "MAIN.BMP")
        XCTAssertEqual(ClassicArchive.normalised("MySkin/Main.bmp"), "MAIN.BMP")
        XCTAssertEqual(ClassicArchive.normalised("main.bmp"), "MAIN.BMP")
        XCTAssertEqual(ClassicArchive.normalised("a//b/c.TXT"), "C.TXT")
        XCTAssertEqual(ClassicArchive.normalised("café.BMP"), "CAFé.BMP")
        XCTAssertEqual(ClassicArchive.normalised(""), "")
    }
}

private extension Data {
    /// The bytes at `offset` as a little-endian integer, or nil when outside the data.
    func le32(_ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return UInt32(self[startIndex + offset]) | UInt32(self[startIndex + offset + 1]) << 8
            | UInt32(self[startIndex + offset + 2]) << 16 | UInt32(self[startIndex + offset + 3]) << 24
    }

    /// Puts `bytes` at `offset`, past the end if need be.
    mutating func replacingBytes(at offset: Int, with bytes: [UInt8]) {
        guard offset >= 0 else { return }
        if offset + bytes.count > count {
            reserveCapacity(offset + bytes.count)
            count = offset + bytes.count
        }
        for (index, byte) in bytes.enumerated() { self[startIndex + offset + index] = byte }
    }
}