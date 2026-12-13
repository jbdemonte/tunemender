import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal ZIP writer

/// Builds stored ZIP archives in memory: local headers, data, central headers and the end record.
/// Only what the reader looks at is written; the names go in as UTF-8.
private struct SkinZip {
    private struct Entry {
        let name: String
        let data: Data
    }

    private var entries: [Entry] = []

    mutating func add(_ name: String, _ data: Data) {
        entries.append(Entry(name: name, data: data))
    }

    func build() -> Data {
        var out = Data()
        var central = Data()
        var offsets: [UInt32] = []

        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = SkinZip.crc32(entry.data)
            offsets.append(UInt32(out.count))
            out += SkinZip.le32(0x04034b50)              // local header signature
            out += SkinZip.le16(20)                      // version needed
            out += SkinZip.le16(0)                       // flags
            out += SkinZip.le16(0)                       // method: stored
            out += SkinZip.le32(0)                       // time, date
            out += SkinZip.le32(crc)
            out += SkinZip.le32(UInt32(entry.data.count))  // compressed size
            out += SkinZip.le32(UInt32(entry.data.count))  // uncompressed size
            out += SkinZip.le16(UInt16(name.count))
            out += SkinZip.le16(0)                       // extra length
            out += name
            out += entry.data

            central += SkinZip.le32(0x02014b50)          // central header signature
            central += SkinZip.le16(20)                  // made by
            central += SkinZip.le16(20)                  // version needed
            central += SkinZip.le16(0)                   // flags
            central += SkinZip.le16(0)                   // method
            central += SkinZip.le32(0)                   // time, date
            central += SkinZip.le32(crc)
            central += SkinZip.le32(UInt32(entry.data.count))
            central += SkinZip.le32(UInt32(entry.data.count))
            central += SkinZip.le16(UInt16(name.count))
            central += SkinZip.le16(0)                   // extra length
            central += SkinZip.le16(0)                   // comment length
            central += SkinZip.le16(0)                   // disk start
            central += SkinZip.le16(0)                   // internal attributes
            central += SkinZip.le32(0)                   // external attributes
            central += SkinZip.le32(offsets[offsets.count - 1])
            central += name
        }

        let directoryOffset = UInt32(out.count)
        out += central
        out += SkinZip.le32(0x06054b50)                  // end-of-central-directory signature
        out += SkinZip.le16(0)                           // disk number
        out += SkinZip.le16(0)                           // disk of the directory
        out += SkinZip.le16(UInt16(entries.count))       // entries on this disk
        out += SkinZip.le16(UInt16(entries.count))       // total entries
        out += SkinZip.le32(UInt32(central.count))       // directory size
        out += SkinZip.le32(directoryOffset)             // directory offset
        out += SkinZip.le16(0)                           // comment length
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

// MARK: - A minimal BMP writer

/// Builds 24-bit BMP files in memory: BITMAPINFOHEADER (40 bytes), rows stored bottom-up and
/// padded to 4 bytes, pixels blue, green, red in the file.
private struct SkinBMP {
    static func solid(width: Int, height: Int,
                      color: (red: UInt8, green: UInt8, blue: UInt8)) -> Data {
        var row = [UInt8](repeating: 0, count: ((24 * width + 31) / 32) * 4)
        for x in 0..<width {
            row[3 * x] = color.blue
            row[3 * x + 1] = color.green
            row[3 * x + 2] = color.red
        }
        var out = Data()
        out += Data([0x42, 0x4D])                 // "BM"
        out += u32(0)                             // file size, ignored
        out += u32(0)                             // reserved
        out += u32(54)                            // pixel data starts after the 54-byte header
        out += u32(40)                            // header size
        out += i32(Int32(width))
        out += i32(Int32(height))                 // positive: rows stored bottom-up
        out += u16(1)                             // planes
        out += u16(24)                            // bits per pixel
        out += u32(0)                             // BI_RGB
        out += u32(0)                             // image size, ignored
        out += i32(0)                             // x resolution
        out += i32(0)                             // y resolution
        out += u32(0)                             // colours used
        out += u32(0)                             // important colours
        for _ in 0..<height { out += Data(row) }
        return out
    }

    private static func u16(_ value: UInt16) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    private static func i32(_ value: Int32) -> Data { u32(UInt32(bitPattern: value)) }

    private static func u32(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }
}

// MARK: - The tests

final class ClassicSkinStoreTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicSkinStoreTests-" + UUID().uuidString, isDirectory: true)
    private var folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicSkinStoreTests-" + UUID().uuidString, isDirectory: true)
    private var sources = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicSkinStoreTests-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClassicSkinStoreTests-" + UUID().uuidString, isDirectory: true)
        root = base
        folder = base.appendingPathComponent("ClassicSkins", isDirectory: true)
        sources = base.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A skin archive holding one sheet, MAIN.BMP of the window's size.
    private func skinArchive() -> Data {
        var zip = SkinZip()
        zip.add("MAIN.BMP", SkinBMP.solid(width: 275, height: 116, color: (red: 10, green: 20, blue: 30)))
        return zip.build()
    }

    private func write(_ data: Data, name: String) throws -> URL {
        let url = sources.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func contents() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// The sheet the folder of an unpacked skin is built from: the same one `skinArchive()` holds.
    private func sheetData() -> Data {
        SkinBMP.solid(width: 275, height: 116, color: (red: 10, green: 20, blue: 30))
    }

    /// An unpacked skin: a folder holding that sheet, and nothing else.
    private func skinFolder(_ name: String) throws -> URL {
        let url = sources.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try sheetData().write(to: url.appendingPathComponent("MAIN.BMP"))
        return url
    }

    // MARK: Importing

    func testReimportPreservesRenameAcrossFileNames() throws {
        let store = ClassicSkinStore(folder: folder)
        let data = skinArchive()
        let url = try write(data, name: "One.wsz")
        let first = try store.importSkin(from: url)
        XCTAssertFalse(first.alreadyPresent)
        try store.rename(first.item.id, to: "  Blue sky \n")
        for source in [url, try write(data, name: "Two.zip")] {
            let again = try store.importSkin(from: source)
            XCTAssertTrue(again.alreadyPresent)
            XCTAssertEqual(again.item.id, first.item.id)
            XCTAssertEqual(again.item.name, "Blue sky")
            XCTAssertEqual(store.items(), [again.item])
        }
    }

    func testExclusivePublicationLeavesNoTemporaryFileOrOverwrittenLink() throws {
        let store = ClassicSkinStore(folder: folder)
        let data = skinArchive()
        let url = try write(data, name: "Sky.wsz")
        let id = String(ImageInspector.sha256(data).prefix(16)) + ".wsz"
        let file = folder.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A dangling link looks absent to fileExists, but occupies the final path.
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "missing")
        XCTAssertThrowsError(try store.importSkin(from: url))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), "missing")
        XCTAssertEqual(contents(), [id])
    }

    func testUnwritableNameAndRemovalWithLeftoverSidecar() throws {
        let store = ClassicSkinStore(folder: folder)
        let data = skinArchive()
        let url = try write(data, name: "Sky.wsz")
        let stem = String(ImageInspector.sha256(data).prefix(16))
        let sidecar = folder.appendingPathComponent(stem + ".name")
        try FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.importSkin(from: url))
        XCTAssertEqual(contents(), [sidecar.lastPathComponent])
        let file = folder.appendingPathComponent(stem + ".wsz")
        try data.write(to: file)
        XCTAssertTrue(try store.importSkin(from: url).alreadyPresent)
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertThrowsError(try store.remove(file.lastPathComponent)) {
            XCTAssertEqual($0 as? ClassicSkinStoreError, .nameLeft)
        }
        XCTAssertEqual(contents(), [sidecar.lastPathComponent])
        XCTAssertTrue(store.items().isEmpty)
    }

    func testRenameAndUniqueNames() throws {
        let store = ClassicSkinStore(folder: folder)
        let id = try store.importSkin(from: write(skinArchive(), name: "Été.wsz")).item.id
        XCTAssertTrue(store.others(named: " ete ", besides: id).isEmpty)
        XCTAssertThrowsError(try store.rename(id, to: " \n ")) {
            XCTAssertEqual($0 as? ClassicSkinStoreError, .badName)
        }
        XCTAssertThrowsError(try store.rename("../x", to: "Sky")) {
            XCTAssertEqual($0 as? ClassicSkinStoreError, .badID)
        }
        XCTAssertThrowsError(try store.rename("aaaaaaaaaaaaaaaa.wsz", to: "Sky"))
        XCTAssertEqual(contents().count, 2)
        XCTAssertEqual(store.uniqueName(" ete ", besides: id), "ete")
        for number in 1...11 {
            let other = String(format: "%016x.wsz", number)
            try Data().write(to: folder.appendingPathComponent(other))
            try store.rename(other, to: number == 1 ? "Summer" : "Summer \(number)")
            XCTAssertEqual(store.uniqueName("summer", besides: id), "summer \(number + 1)")
        }
        XCTAssertEqual(store.others(named: " SÜMMER ", besides: id).count, 1)
        XCTAssertThrowsError(try store.rename(id, to: "sümmér")) {
            XCTAssertEqual($0 as? ClassicSkinStoreError, .nameTaken)
        }
        let full = String(repeating: "a", count: 200)
        try store.rename(id, to: "  " + full + "x")
        XCTAssertEqual(store.items().first(where: { $0.id == id })?.name, full)
        XCTAssertEqual(store.uniqueName(full, besides: ""), full.dropLast(2) + " 2")
        let cluster = "👨‍👩‍👧‍👦"
        let long = String(repeating: cluster, count: 160)
        XCTAssertEqual(long.utf8.count, 4000)
        try store.rename(id, to: long + cluster)
        XCTAssertEqual(store.items().first(where: { $0.id == id })?.name, long)
        XCTAssertEqual(store.uniqueName(long, besides: ""), long.dropLast() + " 2")
    }

    func testImportKeepsTheBytesAndTheName() throws {
        let store = ClassicSkinStore(folder: folder)
        let data = skinArchive()
        let imported = try store.importSkin(from: try write(data, name: "My Skin.wsz"))

        XCTAssertEqual(imported.item.name, "My Skin")
        XCTAssertEqual(imported.item.size, data.count)
        XCTAssertEqual(imported.item.id.count, 20)
        XCTAssertTrue(imported.item.id.hasSuffix(".wsz"))
        XCTAssertEqual(imported.report.status, .compatibleWithFallback)

        let items = store.items()
        XCTAssertEqual(items, [imported.item])
        XCTAssertEqual(items.first?.name, "My Skin")
        let file = folder.appendingPathComponent(imported.item.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: file), data)
        let sidecar = folder.appendingPathComponent(String(imported.item.id.dropLast(4)) + ".name")
        let savedName = (try? Data(contentsOf: sidecar)).flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(savedName, "My Skin")
    }

    func testTheSameBytesTwiceGiveOneItem() throws {
        let store = ClassicSkinStore(folder: folder)
        let data = skinArchive()
        let first = try store.importSkin(from: try write(data, name: "one.wsz"))
        let second = try store.importSkin(from: try write(data, name: "two.wsz"))

        XCTAssertEqual(first.item.id, second.item.id)
        XCTAssertEqual(store.items().count, 1)
        XCTAssertEqual(store.items().first?.id, first.item.id)
    }

    func testAFolderImportsAsASkin() throws {
        let store = ClassicSkinStore(folder: folder)
        let unpacked = try skinFolder("My Skin")
        let imported = try store.importSkin(from: unpacked)

        XCTAssertEqual(imported.item.name, "My Skin")
        XCTAssertEqual(imported.item.id.count, 20)
        XCTAssertTrue(imported.item.id.hasSuffix(".wsz"))
        XCTAssertEqual(imported.report.status, .compatibleWithFallback)

        // One item, the file is there, and its size is the archive the folder was packed into.
        let items = store.items()
        XCTAssertEqual(items, [imported.item])
        let file = folder.appendingPathComponent(imported.item.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: file).count, imported.item.size)
        let sidecar = folder.appendingPathComponent(String(imported.item.id.dropLast(4)) + ".name")
        let savedName = (try? Data(contentsOf: sidecar)).flatMap { String(data: $0, encoding: .utf8) }
        XCTAssertEqual(savedName, "My Skin")

        // The skin loads back, and its sheet is the folder's.
        let skin = try store.load(imported.item.id)
        let expected = try ClassicBitmap(bmp: sheetData())
        XCTAssertEqual(skin.sheets[.main], expected)
        XCTAssertEqual(skin.sheets.count, 1)
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
    }

    func testTheSameFolderTwiceGivesOneItem() throws {
        let store = ClassicSkinStore(folder: folder)
        let first = try store.importSkin(from: try skinFolder("one"))
        let second = try store.importSkin(from: try skinFolder("two"))

        XCTAssertEqual(first.item.id, second.item.id)
        XCTAssertEqual(store.items().count, 1)
        XCTAssertEqual(store.items().first?.id, first.item.id)
    }

    func testAFolderThatIsNoSkinLeavesNothing() throws {
        let store = ClassicSkinStore(folder: folder)
        let empty = sources.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

        XCTAssertThrowsError(try store.importSkin(from: empty)) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .notAnArchive)
        }
        XCTAssertEqual(contents(), [])
    }

    func testANonSkinZipLeavesNothing() throws {
        var zip = SkinZip()
        zip.add("README.TXT", Data("hello".utf8))
        let source = try write(zip.build(), name: "notes.wsz")
        let store = ClassicSkinStore(folder: folder)

        XCTAssertThrowsError(try store.importSkin(from: source)) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinError, .notASkin)
        }
        XCTAssertEqual(contents(), [])
    }

    func testAFileOverTheLimitIsRefusedWithoutBeingRead() throws {
        let url = sources.appendingPathComponent("huge.wsz")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 40 * 1024 * 1024)
        try handle.close()
        let store = ClassicSkinStore(folder: folder)

        XCTAssertThrowsError(try store.importSkin(from: url)) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinStoreError, .tooLarge)
        }
        XCTAssertEqual(contents(), [])
    }

    // MARK: Reading and removing

    func testLoadReadsTheSkinBack() throws {
        let store = ClassicSkinStore(folder: folder)
        let imported = try store.importSkin(from: try write(skinArchive(), name: "Mine.wsz"))

        let skin = try store.load(imported.item.id)
        XCTAssertEqual(skin.sheets[.main]?.width, 275)
        XCTAssertEqual(skin.sheets[.main]?.height, 116)
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
    }

    func testRemoveDeletesTheFileAndItsName() throws {
        let store = ClassicSkinStore(folder: folder)
        let imported = try store.importSkin(from: try write(skinArchive(), name: "Mine.wsz"))
        let stem = String(imported.item.id.dropLast(4))

        try store.remove(imported.item.id)

        XCTAssertTrue(store.items().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(imported.item.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(stem + ".name").path))
        XCTAssertEqual(contents(), [])
    }

    func testAnIdentifierOutsideTheFolderIsRefused() throws {
        let store = ClassicSkinStore(folder: folder)
        XCTAssertThrowsError(try store.remove("../x")) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinStoreError, .badID)
        }
        XCTAssertThrowsError(try store.load("../../etc/passwd")) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinStoreError, .badID)
        }
    }
}
