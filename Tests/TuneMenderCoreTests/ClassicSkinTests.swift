import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal BMP writer

/// Builds 24-bit BMP files in memory: BITMAPINFOHEADER (40 bytes), rows stored bottom-up and
/// padded to 4 bytes, pixels blue, green, red in the file — the order the decoder expects, so the
/// red, green and blue given here are the ones that come out.
private struct BMP24 {
    /// `rows` are given top-down, each holding width × 3 bytes (blue, green, red); the builder
    /// stores them bottom-up.
    static func build(width: Int, height: Int, rows: [[UInt8]]) -> Data {
        var out = Data()
        out += Data([0x42, 0x4D])                       // "BM"
        out += u32(0)                                  // file size, ignored
        out += u32(0)                                  // reserved
        out += u32(54)                                 // pixel data starts after the 54-byte header
        // BITMAPINFOHEADER, 40 bytes.
        out += u32(40)                                 // header size
        out += i32(Int32(width))
        out += i32(Int32(height))                      // positive: rows stored bottom-up
        out += u16(1)                                  // planes
        out += u16(24)                                 // bits per pixel
        out += u32(0)                                  // BI_RGB
        out += u32(0)                                  // image size, ignored
        out += i32(0)                                  // x resolution
        out += i32(0)                                  // y resolution
        out += u32(0)                                  // colours used
        out += u32(0)                                  // important colours
        let rowBytes = ((24 * width + 31) / 32) * 4
        for row in rows.reversed() {
            out += Data(row)
            if row.count < rowBytes {
                out += Data([UInt8](repeating: 0, count: rowBytes - row.count))
            }
        }
        return out
    }

    /// A solid-colour BMP: every pixel `color`.
    static func solid(width: Int, height: Int,
                      color: (red: UInt8, green: UInt8, blue: UInt8)) -> Data {
        let pixelBytes = 3 * width
        var row = [UInt8](repeating: 0, count: pixelBytes)
        for x in 0 ..< width {
            row[3 * x] = color.blue
            row[3 * x + 1] = color.green
            row[3 * x + 2] = color.red
        }
        var rows = [[UInt8]]()
        rows.reserveCapacity(height)
        for _ in 0 ..< height { rows.append(row) }
        return build(width: width, height: height, rows: rows)
    }

    // MARK: Little-endian writers

    static func u16(_ value: UInt16) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    static func i32(_ value: Int32) -> Data { u32(UInt32(bitPattern: value)) }

    static func u32(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }
}

// MARK: - Test helpers

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits: the largest x + width and the largest y + height of the sprites of the sheet in
/// ClassicSpriteCatalog. MAIN is the 275×116 the spec names; EQMAIN is 275×315 because of
/// EQ_PREAMP_LINE (y 314 + 1); PLEDIT 280×186 because of PLAYLIST_REMOVE_MISC (y 168 + 18);
/// TITLEBAR 344×86 because of MAIN_EASTER_EGG_TITLE_BAR (y 72 + 14); TEXT 155×18 because the
/// glyph grid is 31 columns by 3 rows of 5 × 6.
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// Every sheet, each a solid BMP of its size.
private func allSheets(color: (red: UInt8, green: UInt8, blue: UInt8) = (red: 10, green: 20, blue: 30)) -> [String: Data] {
    var files = [String: Data]()
    for (sheet, width, height) in sheetSizes {
        files[sheet.fileName] = BMP24.solid(width: width, height: height, color: color)
    }
    return files
}

/// A source holding every sheet, plus whatever `extra` adds.
private func fullSkin(_ extra: [String: Data] = [:]) -> ClassicMemorySource {
    ClassicMemorySource(files: allSheets().merging(extra) { _, new in new })
}

/// The line of a resource in a report.
private func line(_ report: ClassicSkinReport, _ resource: String) -> ClassicSkinReport.Line {
    guard let found = report.lines.first(where: { $0.resource == resource }) else {
        return ClassicSkinReport.Line(resource: resource, status: .missing, detail: "no such line")
    }
    return found
}

final class ClassicSkinTests: XCTestCase {
    // MARK: The full set

    func testFullSet() throws {
        let skin = try ClassicSkin.parse(fullSkin())
        XCTAssertEqual(skin.sheets.count, 15)
        XCTAssertEqual(skin.report.status, .compatible)
        // Default playlist.
        XCTAssertEqual(skin.playlist, ClassicPlaylistStyle())
        // Default visualizer: 24 colours, the spec's list.
        XCTAssertEqual(skin.visualizer.count, 24)
        XCTAssertEqual(skin.visualizer, ClassicSkin.defaultVisualizer)
        XCTAssertEqual(skin.visualizer[1], ClassicColor(red: 24, green: 33, blue: 41))
        XCTAssertEqual(skin.visualizer[23], ClassicColor(red: 150, green: 150, blue: 150))
        // No regions, no text files: the three lines are missing.
        XCTAssertTrue(skin.regions.isEmpty)
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .missing)
        XCTAssertEqual(line(skin.report, "VISCOLOR.TXT").status, .missing)
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .missing)
        // Every sheet provided, at its size, its pixels the solid colour that was written: the
        // file holds blue, green, red and the decoder gives red, green, blue, alpha.
        for (sheet, width, height) in sheetSizes {
            XCTAssertEqual(line(skin.report, sheet.fileName).status, .provided)
            let bitmap = try XCTUnwrap(skin.sheets[sheet])
            XCTAssertEqual(bitmap.width, width)
            XCTAssertEqual(bitmap.height, height)
            let pixel = try XCTUnwrap(bitmap.pixel(x: 0, y: 0))
            XCTAssertEqual(pixel.red, 10)
            XCTAssertEqual(pixel.green, 20)
            XCTAssertEqual(pixel.blue, 30)
            XCTAssertEqual(pixel.alpha, 255)
        }
        // No invalid line anywhere: compatible.
        XCTAssertFalse(skin.report.lines.contains(where: { $0.status == .invalid }))
    }

    func testMemorySourceNormalisesItsKeys() throws {
        // "main.bmp" is found as "MAIN.BMP".
        let files = allSheets()
        var renamed = files
        renamed["MAIN.BMP"] = nil
        renamed["main.bmp"] = files["MAIN.BMP"]
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: renamed))
        XCTAssertEqual(skin.sheets[.main]?.width, 275)
        XCTAssertEqual(line(skin.report, "MAIN.BMP").status, .provided)
    }

    // MARK: Refusals

    func testModernSkinIsRefused() {
        var files = allSheets()
        files["SKIN.XML"] = Data("<skin/>".utf8)
        XCTAssertThrowsError(try ClassicSkin.parse(ClassicMemorySource(files: files))) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinError, .modern)
        }
    }

    func testOnlyAReadmeIsNotASkin() {
        XCTAssertThrowsError(try ClassicSkin.parse(ClassicMemorySource(files: ["README.TXT": Data("hello".utf8)]))) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinError, .notASkin)
        }
    }

    func testTinyDecodedBytesIsTooLarge() {
        var limits = ClassicSkinLimits()
        limits.decodedBytes = 1000
        // The first sheet, BALANCE, alone is 4 × 47 × 433 = 81 404 bytes, over the limit.
        XCTAssertThrowsError(try ClassicSkin.parse(fullSkin(), limits: limits)) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinError, .tooLarge)
        }
    }

    // MARK: One bad file

    func testOneCorruptSheetKeepsTheOthers() throws {
        var files = allSheets()
        files["CBUTTONS.BMP"] = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x11, 0x22, 0x33])
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        XCTAssertNil(skin.sheets[.cbuttons])
        XCTAssertEqual(line(skin.report, "CBUTTONS.BMP").status, .invalid)
        // The corrupt sheet is not MAIN, and no line is missing among the required ones...
        XCTAssertNotEqual(skin.report.status, .partial)
        // ...but an invalid line keeps it from being compatible.
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
        // The other sheets are kept.
        XCTAssertEqual(skin.sheets[.main]?.width, 275)
        XCTAssertEqual(line(skin.report, "MAIN.BMP").status, .provided)
        XCTAssertEqual(line(skin.report, "TITLEBAR.BMP").status, .provided)
    }

    func testMainMissingIsPartial() throws {
        var files = allSheets()
        files["MAIN.BMP"] = nil
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        XCTAssertEqual(line(skin.report, "MAIN.BMP").status, .missing)
        XCTAssertNil(skin.sheets[.main])
        XCTAssertEqual(skin.report.status, .partial)
    }

    func testNumsExWithoutNumbersIsAnAlias() throws {
        var files = allSheets()
        files["NUMBERS.BMP"] = nil
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        XCTAssertEqual(line(skin.report, "NUMS_EX.BMP").status, .provided)
        let numbersLine = line(skin.report, "NUMBERS.BMP")
        XCTAssertEqual(numbersLine.status, .alias)
        XCTAssertEqual(numbersLine.detail, "NUMS_EX.BMP")
        // The other way round: NUMBERS without NUMS_EX.
        var other = allSheets()
        other["NUMS_EX.BMP"] = nil
        let second = try ClassicSkin.parse(ClassicMemorySource(files: other))
        XCTAssertEqual(line(second.report, "NUMBERS.BMP").status, .provided)
        let numsExLine = line(second.report, "NUMS_EX.BMP")
        XCTAssertEqual(numsExLine.status, .alias)
        XCTAssertEqual(numsExLine.detail, "NUMBERS.BMP")
    }

    // MARK: bitmap(for:)

    func testBitmapForSprite() throws {
        let skin = try ClassicSkin.parse(fullSkin())
        // MAIN_PLAY_BUTTON: 23×18 on CBUTTONS.
        let play = try XCTUnwrap(skin.bitmap(for: "MAIN_PLAY_BUTTON"))
        XCTAssertEqual(play.width, 23)
        XCTAssertEqual(play.height, 18)
        // An unknown name.
        XCTAssertNil(skin.bitmap(for: "NO_SUCH_SPRITE"))
    }

    func testBitmapForSpriteTooShortForTheSheet() throws {
        // CBUTTONS only 20 pixels high: the pressed row (y 18 … 36) does not fit.
        var files = allSheets()
        files["CBUTTONS.BMP"] = BMP24.solid(width: 136, height: 20, color: (red: 4, green: 5, blue: 6))
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        XCTAssertNil(skin.bitmap(for: "MAIN_PLAY_BUTTON_ACTIVE"))
        // The first row (y 0 … 18) still fits.
        XCTAssertNotNil(skin.bitmap(for: "MAIN_PLAY_BUTTON"))
    }

    func testBitmapForSpriteWhenTheSheetIsMissing() throws {
        var files = allSheets()
        files["CBUTTONS.BMP"] = nil
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        XCTAssertNil(skin.bitmap(for: "MAIN_PLAY_BUTTON"))
    }

    // MARK: PLEDIT.TXT

    func testPleditWithTextSection() throws {
        let text = """
        [Text]
        Normal=FF0000
        Current=#00FF00
        NormalBG=#0000ff
        SelectedBG=010203
        Font=Arial
        """
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .provided)
        XCTAssertEqual(skin.playlist.normal, ClassicColor(red: 255, green: 0, blue: 0))
        XCTAssertEqual(skin.playlist.current, ClassicColor(red: 0, green: 255, blue: 0))
        XCTAssertEqual(skin.playlist.normalBackground, ClassicColor(red: 0, green: 0, blue: 255))
        XCTAssertEqual(skin.playlist.selectedBackground, ClassicColor(red: 1, green: 2, blue: 3))
        XCTAssertEqual(skin.playlist.font, "Arial")
    }

    func testPleditMixedCaseKeysAndComments() throws {
        let text = """
        ; a comment line
        [TEXT]
          nOrMaL  =  123456
        CuRrEnT=FFFFFF
        ; another comment
        """
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .provided)
        XCTAssertEqual(skin.playlist.normal, ClassicColor(red: 0x12, green: 0x34, blue: 0x56))
        XCTAssertEqual(skin.playlist.current, ClassicColor(red: 255, green: 255, blue: 255))
        // The keys that were not given keep their default.
        XCTAssertEqual(skin.playlist.normalBackground, ClassicColor(red: 0, green: 0, blue: 0))
        XCTAssertNil(skin.playlist.font)
    }

    func testPleditBadColourKeepsTheDefault() throws {
        let text = """
        [Text]
        Normal=ZZZZZZ
        Current=12345
        """
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.playlist.normal, ClassicColor(red: 0, green: 255, blue: 0))
        XCTAssertEqual(skin.playlist.current, ClassicColor(red: 255, green: 255, blue: 255))
        // Neither key was read: the line is invalid.
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .invalid)
    }

    func testPleditWithoutSection() throws {
        let text = """
        Normal=010203
        Font=Verdana
        """
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .provided)
        XCTAssertEqual(skin.playlist.normal, ClassicColor(red: 1, green: 2, blue: 3))
        XCTAssertEqual(skin.playlist.font, "Verdana")
    }

    func testPleditLatin1Font() throws {
        // "Café" in ISO Latin 1: 0x43 0x61 0x66 0xE9 — not valid UTF-8.
        let bytes = [UInt8]("[Text]\nFont=Caf".utf8) + [0xE9]
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(bytes)]))
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .provided)
        XCTAssertEqual(skin.playlist.font, "Café")
    }

    func testPleditOverTheLimit() throws {
        var limits = ClassicSkinLimits()
        limits.textBytes = 10
        let text = "[Text]\nNormal=FF0000\n"   // 22 bytes, over the limit
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]), limits: limits)
        let pleditLine = line(skin.report, "PLEDIT.TXT")
        XCTAssertEqual(pleditLine.status, .invalid)
        XCTAssertEqual(pleditLine.detail, "too large")
        // The defaults are kept.
        XCTAssertEqual(skin.playlist, ClassicPlaylistStyle())
    }

    func testPleditKeysOutsideTheSectionAreIgnored() throws {
        let text = """
        [Other]
        Normal=FF0000
        """
        let skin = try ClassicSkin.parse(fullSkin(["PLEDIT.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "PLEDIT.TXT").status, .invalid)
        XCTAssertEqual(skin.playlist.normal, ClassicColor(red: 0, green: 255, blue: 0))
    }

    // MARK: VISCOLOR.TXT

    func testViscolorTwentyFourLinesWithComments() throws {
        var lines = [String]()
        for index in 0 ..< 24 {
            lines.append("\(index),\(index + 1),\(index + 2) // peak")
        }
        let skin = try ClassicSkin.parse(fullSkin(["VISCOLOR.TXT": Data(lines.joined(separator: "\n").utf8)]))
        XCTAssertEqual(line(skin.report, "VISCOLOR.TXT").status, .provided)
        XCTAssertEqual(skin.visualizer.count, 24)
        for index in 0 ..< 24 {
            XCTAssertEqual(skin.visualizer[index],
                           ClassicColor(red: UInt8(index), green: UInt8(index + 1), blue: UInt8(index + 2)))
        }
    }

    func testViscolorThreeLinesOnly() throws {
        let text = "1,2,3\n4,5,6\n7,8,9\n"
        let skin = try ClassicSkin.parse(fullSkin(["VISCOLOR.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "VISCOLOR.TXT").status, .provided)
        XCTAssertEqual(skin.visualizer[0], ClassicColor(red: 1, green: 2, blue: 3))
        XCTAssertEqual(skin.visualizer[1], ClassicColor(red: 4, green: 5, blue: 6))
        XCTAssertEqual(skin.visualizer[2], ClassicColor(red: 7, green: 8, blue: 9))
        // The other 21 are the defaults.
        XCTAssertEqual(skin.visualizer[3], ClassicSkin.defaultVisualizer[3])
        XCTAssertEqual(skin.visualizer[23], ClassicSkin.defaultVisualizer[23])
    }

    func testViscolorBadLineKeepsItsDefault() throws {
        let text = """
        1,2,3
        not a colour line
        7,8,9
        """
        let skin = try ClassicSkin.parse(fullSkin(["VISCOLOR.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.visualizer[0], ClassicColor(red: 1, green: 2, blue: 3))
        // The bad line keeps the default of index 1...
        XCTAssertEqual(skin.visualizer[1], ClassicSkin.defaultVisualizer[1])
        // ...and the next line still lands on the next index.
        XCTAssertEqual(skin.visualizer[2], ClassicColor(red: 7, green: 8, blue: 9))
    }

    func testViscolorWindowsLineEndsAreOneLineEach() throws {
        // Most skins were written on Windows: "\r\n" ends one line, not two.
        let text = "1,2,3\r\n4,5,6\r\n7,8,9\r\n"
        let skin = try ClassicSkin.parse(fullSkin(["VISCOLOR.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.visualizer[0], ClassicColor(red: 1, green: 2, blue: 3))
        XCTAssertEqual(skin.visualizer[1], ClassicColor(red: 4, green: 5, blue: 6))
        XCTAssertEqual(skin.visualizer[2], ClassicColor(red: 7, green: 8, blue: 9))
        XCTAssertEqual(skin.visualizer[3], ClassicSkin.defaultVisualizer[3])
    }

    func testViscolorValuesOver255AreBad() throws {
        let text = """
        300,2,3
        4,5,6
        """
        let skin = try ClassicSkin.parse(fullSkin(["VISCOLOR.TXT": Data(text.utf8)]))
        // The first line has no three valid numbers: its default stays.
        XCTAssertEqual(skin.visualizer[0], ClassicSkin.defaultVisualizer[0])
        XCTAssertEqual(skin.visualizer[1], ClassicColor(red: 4, green: 5, blue: 6))
    }

    // MARK: REGION.TXT

    func testRegionOnePolygon() throws {
        let text = """
        [Normal]
        NumPoints=4
        PointList=0,0, 275,0, 275,116, 0,116
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .provided)
        XCTAssertEqual(skin.regions[.normal],
                       [[ClassicPoint(x: 0, y: 0), ClassicPoint(x: 275, y: 0),
                         ClassicPoint(x: 275, y: 116), ClassicPoint(x: 0, y: 116)]])
    }

    func testRegionTwoSections() throws {
        let text = """
        [Normal]
        NumPoints=3,3
        PointList=0,0, 1,0, 0,1, 10,10, 11,10, 10,11
        [Equalizer]
        NumPoints=3
        PointList=5,5, 6,5, 5,6
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .provided)
        XCTAssertEqual(skin.regions[.normal],
                       [[ClassicPoint(x: 0, y: 0), ClassicPoint(x: 1, y: 0), ClassicPoint(x: 0, y: 1)],
                        [ClassicPoint(x: 10, y: 10), ClassicPoint(x: 11, y: 10), ClassicPoint(x: 10, y: 11)]])
        XCTAssertEqual(skin.regions[.equalizer],
                       [[ClassicPoint(x: 5, y: 5), ClassicPoint(x: 6, y: 5), ClassicPoint(x: 5, y: 6)]])
    }

    func testRegionLowerCaseSectionNames() throws {
        let text = """
        [normal]
        NumPoints=3
        PointList=1,2, 3,4, 5,6
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.regions[.normal],
                       [[ClassicPoint(x: 1, y: 2), ClassicPoint(x: 3, y: 4), ClassicPoint(x: 5, y: 6)]])
    }

    func testRegionPointListContinuedOnASecondLine() throws {
        let text = """
        [Normal]
        NumPoints=4
        PointList=0,0, 275,0,
        275,116, 0,116
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .provided)
        XCTAssertEqual(skin.regions[.normal],
                       [[ClassicPoint(x: 0, y: 0), ClassicPoint(x: 275, y: 0),
                         ClassicPoint(x: 275, y: 116), ClassicPoint(x: 0, y: 116)]])
    }

    func testRegionCountMismatchDropsThatSection() throws {
        let text = """
        [Normal]
        NumPoints=4
        PointList=0,0, 1,0, 0,1
        [Equalizer]
        NumPoints=3
        PointList=5,5, 6,5, 5,6
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        // The Normal section is dropped whole; the line is invalid...
        let regionLine = line(skin.report, "REGION.TXT")
        XCTAssertEqual(regionLine.status, .invalid)
        XCTAssertFalse(regionLine.detail.isEmpty)
        // ...while the other valid section is kept.
        XCTAssertEqual(skin.regions[.equalizer],
                       [[ClassicPoint(x: 5, y: 5), ClassicPoint(x: 6, y: 5), ClassicPoint(x: 5, y: 6)]])
        XCTAssertNil(skin.regions[.normal])
    }

    func testRegionCountBelowThreeIsDropped() throws {
        let text = """
        [Normal]
        NumPoints=2
        PointList=0,0, 1,1
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertTrue(skin.regions.isEmpty)
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .invalid)
    }

    func testRegionWithCommentsOnlyIsIgnoredAndHarmless() throws {
        let text = """
        ; [Normal]
        ; NumPoints=4
        ; PointList=0,0, 275,0, 275,116, 0,116
        // created by a skin tool
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertTrue(skin.regions.isEmpty)
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .ignored)
        XCTAssertEqual(skin.report.status, .compatible)
    }

    func testAnEmptyRegionSectionIsSkippedNotDropped() throws {
        let text = """
        [Normal]
        NumPoints = 3
        PointList = 0,0, 10,0, 0,10
        [WindowShade]
        NumPoints =
        PointList =
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.regions[.normal]?.count, 1)
        XCTAssertNil(skin.regions[.windowShade])
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .provided)
    }

    func testRegionWithHundredsOfRectanglesIsKept() throws {
        let rectangles = (0..<322).map { index in "\(index % 275),0 \(index % 275 + 1),0 \(index % 275 + 1),1 \(index % 275),1" }
        let text = "[Normal]\nNumPoints=" + Array(repeating: "4", count: 322).joined(separator: ",")
            + "\nPointList=" + rectangles.joined(separator: " ") + "\n"
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]))
        XCTAssertEqual(skin.regions[.normal]?.count, 322)
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .provided)
    }

    func testRegionTooManyPolygonsIsDropped() throws {
        var limits = ClassicSkinLimits()
        limits.polygons = 2
        // Three polygons of three points: more than the limit.
        let text = """
        [Normal]
        NumPoints=3,3,3
        PointList=0,0, 1,0, 0,1, 2,0, 3,0, 2,1, 4,0, 5,0, 4,1
        """
        let skin = try ClassicSkin.parse(fullSkin(["REGION.TXT": Data(text.utf8)]), limits: limits)
        XCTAssertTrue(skin.regions.isEmpty)
        XCTAssertEqual(line(skin.report, "REGION.TXT").status, .invalid)
    }

    // MARK: Digits

    func testEitherDigitSheetIsEnoughToBeCompatible() throws {
        var numbersOnly = allSheets()
        numbersOnly["NUMS_EX.BMP"] = nil
        XCTAssertEqual(try ClassicSkin.parse(ClassicMemorySource(files: numbersOnly)).report.status, .compatible)
        var extendedOnly = allSheets()
        extendedOnly["NUMBERS.BMP"] = nil
        XCTAssertEqual(try ClassicSkin.parse(ClassicMemorySource(files: extendedOnly)).report.status, .compatible)
        var neither = allSheets()
        neither["NUMBERS.BMP"] = nil
        neither["NUMS_EX.BMP"] = nil
        XCTAssertEqual(try ClassicSkin.parse(ClassicMemorySource(files: neither)).report.status, .compatibleWithFallback)
    }

    // MARK: Other files

    func testOtherFilesAreIgnored() throws {
        var files = allSheets()
        files["README.TXT"] = Data("read me".utf8)
        files["X.CUR"] = Data([0, 1, 2])
        files["GEN.BMP"] = Data([9, 9, 9])
        files["Z.CUR"] = Data([3])
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        // Sorted among themselves.
        let ignored = skin.report.lines.filter { $0.status == .ignored }.map(\.resource)
        XCTAssertEqual(ignored, ["GEN.BMP", "README.TXT", "X.CUR", "Z.CUR"])
        // The five .BMP names and .CUR get the detail; the rest is empty.
        XCTAssertEqual(line(skin.report, "GEN.BMP").detail, "not used by this version")
        XCTAssertEqual(line(skin.report, "X.CUR").detail, "not used by this version")
        XCTAssertEqual(line(skin.report, "README.TXT").detail, "")
        XCTAssertEqual(line(skin.report, "Z.CUR").detail, "not used by this version")
        // An ignored file does not spoil the status.
        XCTAssertEqual(skin.report.status, .compatible)
    }

    // MARK: The report order

    func testReportOrder() throws {
        var files = allSheets()
        files["README.TXT"] = Data("read me".utf8)
        files["ZZZ.TXT"] = Data("z".utf8)
        files["AAA.TXT"] = Data("a".utf8)
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        let resources = skin.report.lines.map(\.resource)
        // The 15 sheets in allCases order...
        XCTAssertEqual(Array(resources.prefix(15)), ClassicSheet.allCases.map(\.fileName))
        // ...then the three text files...
        XCTAssertEqual(Array(resources.dropFirst(15).prefix(3)), ["PLEDIT.TXT", "VISCOLOR.TXT", "REGION.TXT"])
        // ...then the ignored names sorted.
        XCTAssertEqual(Array(resources.suffix(3)), ["AAA.TXT", "README.TXT", "ZZZ.TXT"])
        // 15 sheets, 3 text files, 3 ignored names.
        XCTAssertEqual(resources.count, 21)
    }

    /// The sheet shows a reason in words, not the decoder's name for it; the JSON keeps the name.
    func testReportLinesShowReasonsInWords() throws {
        let skin = try ClassicSkin.parse(fullSkin(["TEXT.BMP": Data("not a picture".utf8),
                                                   "NUMBERS.BMP": Data(),
                                                   "GEN.BMP": Data([1])]))
        let text = line(skin.report, "TEXT.BMP")
        XCTAssertEqual(text.status, .invalid)
        XCTAssertEqual(text.detail, "notABitmap")
        XCTAssertEqual(text.shownDetail, "not a BMP picture")
        XCTAssertEqual(text.shownText, "TEXT.BMP \u{2014} unreadable \u{2014} not a BMP picture")
        XCTAssertEqual(line(skin.report, "GEN.BMP").shownText,
                       "GEN.BMP \u{2014} ignored \u{2014} not used by this version")
        // Two lines saying the same thing are equal whatever words they are shown in.
        XCTAssertEqual(ClassicSkinReport.Line(resource: "A", status: .missing, detail: "", shownDetail: "x"),
                       ClassicSkinReport.Line(resource: "A", status: .missing, detail: ""))
    }

    func testDecoderReasonsHaveWords() {
        XCTAssertEqual(ClassicSkin.shownReason(ClassicBitmapError.unsupported("header 64")),
                       "a BMP header of 64 bytes, which this player does not read")
        XCTAssertEqual(ClassicSkin.shownReason(ClassicBitmapError.unsupported("2 bits")),
                       "2 bits per pixel, which this player does not read")
        XCTAssertEqual(ClassicSkin.shownReason(ClassicBitmapError.unsupported("compression 4")),
                       "BMP compression 4, which this player does not read for this picture")
        XCTAssertEqual(ClassicSkin.shownReason(ClassicArchiveError.badChecksum("MAIN.BMP")), "damaged in the archive")
    }
}