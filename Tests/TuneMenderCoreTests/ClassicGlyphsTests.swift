import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal BMP writer (copied from ClassicPlaylistWindowTests.swift, proven there)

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

// MARK: - The sheets

/// Every pixel of a sheet at (red, green, blue), except the overrides painted on top.
private func flatSheet(width: Int, height: Int, colour: (red: Int, green: Int, blue: Int),
                       overrides: [(x: Int, y: Int, colour: (red: Int, green: Int, blue: Int))])
    throws -> Data {
    var rows = [[UInt8]]()
    rows.reserveCapacity(height)
    for y in 0 ..< height {
        var row = [UInt8](repeating: 0, count: 3 * width)
        for x in 0 ..< width {
            row[3 * x] = UInt8(truncatingIfNeeded: colour.blue)
            row[3 * x + 1] = UInt8(truncatingIfNeeded: colour.green)
            row[3 * x + 2] = UInt8(truncatingIfNeeded: colour.red)
        }
        rows.append(row)
    }
    for override in overrides {
        rows[override.y][3 * override.x] = UInt8(truncatingIfNeeded: override.colour.blue)
        rows[override.y][3 * override.x + 1] = UInt8(truncatingIfNeeded: override.colour.green)
        rows[override.y][3 * override.x + 2] = UInt8(truncatingIfNeeded: override.colour.red)
    }
    return BMP24.build(width: width, height: height, rows: rows)
}

/// A positional sheet: a pixel read back from a source (x, y) is (x & 0xFF, y & 0xFF, blue, 255).
private func positionalSheet(width: Int, height: Int, blue: UInt8) throws -> Data {
    var rows = [[UInt8]]()
    rows.reserveCapacity(height)
    for y in 0 ..< height {
        var row = [UInt8](repeating: 0, count: 3 * width)
        for x in 0 ..< width {
            row[3 * x] = blue
            row[3 * x + 1] = UInt8(y & 0xFF)
            row[3 * x + 2] = UInt8(x & 0xFF)
        }
        rows.append(row)
    }
    return BMP24.build(width: width, height: height, rows: rows)
}

/// A skin holding one TEXT.BMP of the given data. The skin parses: only a skin without a single
/// decodable sheet is refused.
private func textSkin(_ text: Data) throws -> ClassicSkin {
    try ClassicSkin.parse(ClassicMemorySource(files: ["TEXT.BMP": text]))
}

/// A skin with a positional TEXT.BMP of 155 × 18, the size of the real one: the glyph cell of
/// "e" (row 0, column 4) then reads source (20, 0) as (20, 0, 54, 255).
private func positionalTextSkin() throws -> ClassicSkin {
    try textSkin(positionalSheet(width: 155, height: 18, blue: 54))
}

/// The pixel of a bitmap as Ints: (red, green, blue, alpha).
private func pixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> [Int] {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    return [Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)]
}

final class ClassicGlyphsTests: XCTestCase {

    // MARK: fold

    func testFoldAccents() {
        // The spec's example: the accents go, the em dash becomes a plain one.
        XCTAssertEqual(ClassicGlyphs.fold("Beyoncé — Déjà vu"), "Beyonce - Deja vu")
        // The six characters with glyphs of their own are kept.
        XCTAssertEqual(ClassicGlyphs.fold("Ålborg Öl"), "Ålborg Öl")
        XCTAssertEqual(ClassicGlyphs.fold("Ärlig Å Ö ä å ö"), "Ärlig Å Ö ä å ö")
        // A few more accented letters.
        XCTAssertEqual(ClassicGlyphs.fold("Ça façade"), "Ca facade")
        XCTAssertEqual(ClassicGlyphs.fold("ÑOÑO"), "NONO")
    }

    func testFoldReplacements() {
        // The letters the table has no key for.
        XCTAssertEqual(ClassicGlyphs.fold("Straße"), "Strasse")
        XCTAssertEqual(ClassicGlyphs.fold("ÆØŒ"), "AEOOE")
        XCTAssertEqual(ClassicGlyphs.fold("æøœ"), "AEOOE")
        XCTAssertEqual(ClassicGlyphs.fold("Łódź"), "Lodz")
        // The curly quotes and the dashes.
        XCTAssertEqual(ClassicGlyphs.fold("‘a’ „b“ ′c″"), "'a' \"b\" 'c\"")
        XCTAssertEqual(ClassicGlyphs.fold("–—‒−"), "----")
        // "…" keeps its glyph, and so does every character the font has.
        XCTAssertEqual(ClassicGlyphs.fold("a…z"), "a…z")
        XCTAssertEqual(ClassicGlyphs.fold("Hello, World! 42"), "Hello, World! 42")
    }

    func testFoldSpaces() {
        // The non-breaking space, the other Unicode spaces and the tab all become " ".
        XCTAssertEqual(ClassicGlyphs.fold("a\u{00A0}b"), "a b")
        XCTAssertEqual(ClassicGlyphs.fold("a\u{2003}b"), "a b")   // em space
        XCTAssertEqual(ClassicGlyphs.fold("a\u{3000}b"), "a b")   // ideographic space
        XCTAssertEqual(ClassicGlyphs.fold("a\tb"), "a b")
        // The empty text folds to the empty text.
        XCTAssertEqual(ClassicGlyphs.fold(""), "")
    }

    func testFoldKeepsWhatItCannotShow() {
        // Japanese and Cyrillic have no folding and no glyph: kept as they are, they will draw
        // as spaces (and `covers` says they are not covered).
        XCTAssertEqual(ClassicGlyphs.fold("東京"), "東京")
        XCTAssertEqual(ClassicGlyphs.fold("Привет"), "Привет")
    }

    // MARK: covers

    func testCovers() {
        XCTAssertTrue(ClassicGlyphs.covers("Déjà vu"))       // folds to covered letters
        XCTAssertTrue(ClassicGlyphs.covers("Å Ö Ä å ö ä"))    // the kept six
        XCTAssertTrue(ClassicGlyphs.covers("Straße … 42"))    // the replacements and the ellipsis
        XCTAssertTrue(ClassicGlyphs.covers(""))               // the empty text is covered
        XCTAssertFalse(ClassicGlyphs.covers("東京"))          // no glyph at all
        XCTAssertFalse(ClassicGlyphs.covers("Hello 世界"))     // one character too many
    }

    // MARK: colours

    func testColours() throws {
        // A TEXT.BMP all one colour but a few pixels of another in the "a"…"z" cells: the first
        // is the paper, the second the ink.
        let paper = (red: 10, green: 20, blue: 30)
        let ink = (red: 200, green: 100, blue: 50)
        let sheet = try flatSheet(width: 155, height: 18, colour: paper, overrides: [
            (x: 0, y: 0, colour: ink), (x: 5, y: 1, colour: ink), (x: 100, y: 5, colour: ink),
        ])
        let colours = try XCTUnwrap(ClassicGlyphs.colours(try textSkin(sheet)), "no colours")
        XCTAssertEqual(colours.paper.red, 10)
        XCTAssertEqual(colours.paper.green, 20)
        XCTAssertEqual(colours.paper.blue, 30)
        XCTAssertEqual(colours.ink.red, 200)
        XCTAssertEqual(colours.ink.green, 100)
        XCTAssertEqual(colours.ink.blue, 50)
    }

    func testColoursMostFrequent() throws {
        // Two inks: the most frequent wins, whatever the order they are met in.
        let paper = (red: 255, green: 255, blue: 255)
        let rare = (red: 10, green: 10, blue: 10)
        let frequent = (red: 240, green: 30, blue: 30)
        let sheet = try flatSheet(width: 155, height: 18, colour: paper, overrides: [
            (x: 0, y: 0, colour: rare),
            (x: 50, y: 0, colour: frequent), (x: 51, y: 0, colour: frequent),
            (x: 52, y: 0, colour: frequent),
        ])
        let colours = try XCTUnwrap(ClassicGlyphs.colours(try textSkin(sheet)), "no colours")
        XCTAssertEqual(colours.ink.red, 240)
        XCTAssertEqual(colours.ink.green, 30)
        XCTAssertEqual(colours.ink.blue, 30)
        XCTAssertEqual(colours.paper.red, 255)
    }

    func testColoursTieGoesToTheFirstMet() throws {
        // Two inks met the same number of times: the one met first, row by row, wins. The pixel
        // (0,0) is met before (5,0) and before any pixel of a lower row.
        let paper = (red: 0, green: 0, blue: 0)
        let first = (red: 11, green: 12, blue: 13)
        let second = (red: 21, green: 22, blue: 23)
        let sheet = try flatSheet(width: 155, height: 18, colour: paper, overrides: [
            (x: 0, y: 0, colour: first), (x: 5, y: 0, colour: second),
        ])
        let colours = try XCTUnwrap(ClassicGlyphs.colours(try textSkin(sheet)), "no colours")
        XCTAssertEqual(colours.ink.red, 11)
        XCTAssertEqual(colours.ink.green, 12)
        XCTAssertEqual(colours.ink.blue, 13)
    }

    func testColoursNilCases() throws {
        // No TEXT.BMP at all: the skin has no sheet… which makes it no skin. The nil case that
        // matters is a skin without TEXT among its other sheets.
        let main = try positionalSheet(width: 275, height: 116, blue: 42)
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: ["MAIN.BMP": main]))
        XCTAssertNil(ClassicGlyphs.colours(skin))
        // A sheet too short for the cells of "a"…"z" and of " " (155 × 6 pixels at least).
        let short = try flatSheet(width: 100, height: 18,
                                  colour: (red: 1, green: 2, blue: 3), overrides: [])
        XCTAssertNil(ClassicGlyphs.colours(try textSkin(short)))
        let low = try flatSheet(width: 155, height: 5,
                                colour: (red: 1, green: 2, blue: 3), overrides: [])
        XCTAssertNil(ClassicGlyphs.colours(try textSkin(low)))
        // Every pixel of "a"…"z" is the paper: no ink.
        let plain = try flatSheet(width: 155, height: 18,
                                  colour: (red: 9, green: 9, blue: 9), overrides: [])
        XCTAssertNil(ClassicGlyphs.colours(try textSkin(plain)))
    }

    // MARK: The ticker folds its input

    func testComposeTickerFoldsAccents() throws {
        let skin = try positionalTextSkin()
        var accented = ClassicMainState()
        accented.ticker = "É"
        var plain = ClassicMainState()
        plain.ticker = "e"
        // "É" folds to "E", whose glyph is the cell of "e": the two tickers draw the same pixels.
        // The rest of the window is black (no other sheet), so the pictures are comparable.
        XCTAssertEqual(ClassicMainWindow.compose(skin, accented).pixels,
                       ClassicMainWindow.compose(skin, plain).pixels)
        // The first ticker cell is at (111, 27) and shows the "e" glyph, the cell (0,4) of the
        // sheet: source (20, 0), so (111, 27) reads (20, 0, 54, 255).
        let composed = ClassicMainWindow.compose(skin, accented)
        XCTAssertEqual(try pixel(composed, 111, 27), [20, 0, 54, 255])
        XCTAssertEqual(try pixel(composed, 115, 32), [24, 5, 54, 255])
    }

    func testTickerWindowFolds() {
        // The fold happens inside tickerWindow: the scroll arithmetic runs on the folded text, so
        // "É" gives the window of "E" exactly.
        XCTAssertEqual(ClassicMainWindow.tickerWindow("É", step: 0),
                       ClassicMainWindow.tickerWindow("E", step: 0))
        XCTAssertEqual(ClassicMainWindow.tickerWindow("É", step: 3),
                       ClassicMainWindow.tickerWindow("E", step: 3))
        // A short text is padded with spaces, as before.
        let window = ClassicMainWindow.tickerWindow("ab", step: 0)
        XCTAssertEqual(window.count, 31)
        XCTAssertEqual(Array(window.prefix(2)), ["a", "b"])
        XCTAssertEqual(Array(window.suffix(29)), [Character](repeating: " ", count: 29))
    }
}