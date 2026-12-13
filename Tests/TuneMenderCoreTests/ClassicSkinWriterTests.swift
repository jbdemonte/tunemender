import XCTest
@testable import TuneMenderCore

final class ClassicSkinWriterTests: XCTestCase {
    // MARK: BMP

    func testBmpRoundTripsForSmallWidths() throws {
        // Widths 1…5: the rows pad to 4, 8, 12, 12 and 16 bytes, so a writer that forgets the
        // padding would shift every pixel of the wider ones.
        for width in 1 ... 5 {
            let height = 2
            var pixels = [UInt8](repeating: 0, count: 4 * width * height)
            for index in 0 ..< width * height {
                let at = 4 * index
                pixels[at] = UInt8((index * 7 + 1) % 251)
                pixels[at + 1] = UInt8((index * 13 + 3) % 251)
                pixels[at + 2] = UInt8((index * 29 + 5) % 251)
                pixels[at + 3] = 255
            }
            let bitmap = ClassicBitmap(width: width, height: height, pixels: pixels)
            let decoded = try ClassicBitmap(bmp: ClassicSkinWriter.bmp(bitmap))
            XCTAssertEqual(decoded.width, width)
            XCTAssertEqual(decoded.height, height)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let p = try XCTUnwrap(decoded.pixel(x: x, y: y), "x \(x) y \(y)")
                    let at = 4 * (y * width + x)
                    XCTAssertEqual(p.red, pixels[at], "x \(x) y \(y) red")
                    XCTAssertEqual(p.green, pixels[at + 1], "x \(x) y \(y) green")
                    XCTAssertEqual(p.blue, pixels[at + 2], "x \(x) y \(y) blue")
                }
            }
        }
    }

    // MARK: ZIP

    func testZipRoundTripsThroughTheReader() throws {
        var pattern = [UInt8]()
        for index in 0 ..< 1000 { pattern.append(UInt8(index % 251)) }
        let entries = [(name: "A.TXT", data: Data("hello".utf8)),
                       (name: "B.BIN", data: Data(pattern))]
        let archive = try ClassicArchive(data: ClassicSkinWriter.zip(entries))
        XCTAssertEqual(archive.entries.map(\.name), ["A.TXT", "B.BIN"]) // the given order
        XCTAssertEqual(try archive.data(for: "A.TXT"), Data("hello".utf8))
        XCTAssertEqual(try archive.data(for: "B.BIN"), Data(pattern))
        XCTAssertEqual(archive.entries.map(\.size), [5, 1000])
    }

    func testCrcCheckValue() {
        XCTAssertEqual(ClassicSkinWriter.crc32(Array("123456789".utf8)), 0xCBF43926)
    }

    // MARK: The built-in archive

    func testBuiltInArchiveParsesAsACompatibleSkin() throws {
        let archive = try ClassicArchive(data: ClassicSkinWriter.builtInArchive())
        let skin = try ClassicSkin.parse(archive)
        XCTAssertEqual(skin.report.status, .compatible)
        for sheet in ClassicSheet.allCases {
            XCTAssertNotNil(skin.sheets[sheet], sheet.rawValue)
            XCTAssertTrue(skin.report.lines.contains {
                $0.resource == sheet.fileName && $0.status == .provided
            }, "\(sheet.rawValue) line")
        }
        // The playlist colours come back from PLEDIT.TXT. The font is not compared: the stand-in
        // has none and the archive names Arial.
        XCTAssertEqual(skin.playlist.normal, ClassicStandIn.playlist.normal)
        XCTAssertEqual(skin.playlist.current, ClassicStandIn.playlist.current)
        XCTAssertEqual(skin.playlist.normalBackground, ClassicStandIn.playlist.normalBackground)
        XCTAssertEqual(skin.playlist.selectedBackground, ClassicStandIn.playlist.selectedBackground)
        // The 24 visualiser colours come back from VISCOLOR.TXT.
        XCTAssertEqual(skin.visualizer, ClassicStandIn.visualizer)
    }

    // MARK: The author kit

    func testAuthorKitFiles() throws {
        let files = ClassicAuthorKit.files()
        let paths = files.map(\.path)
        var expectedPaths = ClassicSheet.allCases.map { "templates/\($0.fileName)" }
        expectedPaths.append("COORDINATES.md")
        expectedPaths.append("webamp-LICENSE.txt")
        expectedPaths.append("TuneMender Classic.wsz")
        XCTAssertEqual(paths, expectedPaths)

        // The coordinates go with the notice of the project they come from.
        let notice = try XCTUnwrap(files.first { $0.path == "webamp-LICENSE.txt" })
        let noticeText = try XCTUnwrap(String(data: notice.data, encoding: .utf8))
        // The whole licence, as the reference kept with the sources (third-party/webamp-LICENSE.txt).
        let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("third-party/webamp-LICENSE.txt")
        let licence = try String(contentsOf: reference, encoding: .utf8)
        XCTAssertTrue(licence.hasPrefix("The MIT License (MIT)"))
        XCTAssertTrue(noticeText.hasSuffix(licence))

        // Every template decodes at the standard size of its sheet.
        for sheet in ClassicSheet.allCases {
            let file = try XCTUnwrap(files.first { $0.path == "templates/\(sheet.fileName)" })
            let bitmap = try ClassicBitmap(bmp: file.data)
            let size = ClassicStandIn.standardSize(of: sheet)
            XCTAssertEqual(bitmap.width, size.width, sheet.rawValue)
            XCTAssertEqual(bitmap.height, size.height, sheet.rawValue)
        }

        // The coordinates mention every sprite name of the catalogue.
        let coordinates = try XCTUnwrap(files.first { $0.path == "COORDINATES.md" })
        let text = try XCTUnwrap(String(data: coordinates.data, encoding: .utf8))
        for sprite in ClassicSpriteCatalog.all {
            XCTAssertTrue(text.contains(sprite.name), sprite.name)
        }

        // The .wsz is the built-in skin, parseable as one.
        let archiveFile = try XCTUnwrap(files.first { $0.path == "TuneMender Classic.wsz" })
        let archive = try ClassicArchive(data: archiveFile.data)
        let skin = try ClassicSkin.parse(archive)
        XCTAssertEqual(skin.report.status, .compatible)
    }
}