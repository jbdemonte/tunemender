import XCTest
@testable import TuneMenderCore

final class ClassicStandInTests: XCTestCase {
    // MARK: Sizes

    func testStandardSizes() {
        let main = ClassicStandIn.standardSize(of: .main)
        XCTAssertEqual(main.width, 275)
        XCTAssertEqual(main.height, 116)
        let text = ClassicStandIn.standardSize(of: .text)
        XCTAssertEqual(text.width, 155)
        XCTAssertEqual(text.height, 18)
        let playpaus = ClassicStandIn.standardSize(of: .playpaus)
        XCTAssertEqual(playpaus.width, 48) // the catalogue is wider than the historical 42
        XCTAssertEqual(playpaus.height, 9)
        let balance = ClassicStandIn.standardSize(of: .balance)
        XCTAssertEqual(balance.width, 68)
        XCTAssertEqual(balance.height, 433)
    }

    func testEverySheetIsAtLeastTheExtentOfItsSprites() {
        for sheet in ClassicSheet.allCases {
            let size = ClassicStandIn.standardSize(of: sheet)
            var extentWidth = 0
            var extentHeight = 0
            for sprite in ClassicSpriteCatalog.sprites(of: sheet) {
                extentWidth = max(extentWidth, sprite.source.x + sprite.source.width)
                extentHeight = max(extentHeight, sprite.source.y + sprite.source.height)
            }
            XCTAssertGreaterThanOrEqual(size.width, extentWidth, "\(sheet.rawValue) width")
            XCTAssertGreaterThanOrEqual(size.height, extentHeight, "\(sheet.rawValue) height")
        }
    }

    // MARK: The sheets

    func testStandInSheetsHaveStandardSizeAndFullAlpha() {
        for sheet in ClassicSheet.allCases {
            let bitmap = ClassicStandIn.sheet(sheet)
            let size = ClassicStandIn.standardSize(of: sheet)
            XCTAssertEqual(bitmap.width, size.width, "\(sheet.rawValue) width")
            XCTAssertEqual(bitmap.height, size.height, "\(sheet.rawValue) height")
            for offset in stride(from: 3, to: bitmap.pixels.count, by: 4) {
                XCTAssertEqual(bitmap.pixels[offset], 255, "\(sheet.rawValue) alpha")
            }
        }
    }

    func testEverySpriteFitsAndIsNotAFlatColour() throws {
        for sprite in ClassicSpriteCatalog.all {
            guard sprite.source.width >= 3, sprite.source.height >= 3 else { continue }
            let bitmap = ClassicStandIn.sheet(sprite.sheet)
            let crop = try XCTUnwrap(bitmap.cropped(sprite.source),
                                     "\(sprite.name) does not fit \(sprite.sheet.rawValue)")
            var colours = Set<String>()
            for y in 0 ..< crop.height {
                for x in 0 ..< crop.width {
                    let p = try XCTUnwrap(crop.pixel(x: x, y: y), "\(sprite.name) pixel")
                    colours.insert("\(p.red),\(p.green),\(p.blue),\(p.alpha)")
                }
            }
            XCTAssertGreaterThanOrEqual(colours.count, 2, "\(sprite.name) is flat")
        }
    }

    // MARK: The glyph sheet and the digits

    func testEveryTableCharacterHasALitGlyph() throws {
        // Space is in the table but is blank by design, so it is not in this list.
        let characters = Array("abcdefghijklmnopqrstuvwxyz0123456789\"@….:()-'!_+\\/[]^&%,$#=??*ÅÖÄåöä<>{}")
        let bitmap = ClassicStandIn.sheet(.text)
        for character in characters {
            let source = try XCTUnwrap(ClassicGlyphs.source(for: character),
                                       "\(character) has no cell in the table")
            let crop = try XCTUnwrap(bitmap.cropped(source), "\(character) crop")
            var lit = 0
            for y in 0 ..< crop.height {
                for x in 0 ..< crop.width {
                    let p = try XCTUnwrap(crop.pixel(x: x, y: y), "\(character) pixel")
                    if p.red == 92, p.green == 242, p.blue == 160 { lit += 1 }
                }
            }
            XCTAssertGreaterThan(lit, 0, "\(character) has no lit pixel")
        }
    }

    func testSevenSegmentEightLightsMoreThanOne() throws {
        let bitmap = ClassicStandIn.sheet(.numbers)
        let eight = try XCTUnwrap(ClassicSpriteCatalog.sprite("DIGIT_8"))
        let one = try XCTUnwrap(ClassicSpriteCatalog.sprite("DIGIT_1"))
        let eightCrop = try XCTUnwrap(bitmap.cropped(eight.source))
        let oneCrop = try XCTUnwrap(bitmap.cropped(one.source))
        var eightLit = 0
        var oneLit = 0
        for y in 0 ..< eightCrop.height {
            for x in 0 ..< eightCrop.width {
                let p = try XCTUnwrap(eightCrop.pixel(x: x, y: y))
                if p.red == 92, p.green == 242, p.blue == 160 { eightLit += 1 }
            }
        }
        for y in 0 ..< oneCrop.height {
            for x in 0 ..< oneCrop.width {
                let p = try XCTUnwrap(oneCrop.pixel(x: x, y: y))
                if p.red == 92, p.green == 242, p.blue == 160 { oneLit += 1 }
            }
        }
        XCTAssertGreaterThan(eightLit, oneLit, "eight lights \(eightLit), one lights \(oneLit)")
    }

    // MARK: The window buttons inside the frame pictures

    /// The stand-in palette, spelled out so a test pixel is a hand-computed expectation.
    private static let face = (r: UInt8(46), g: UInt8(50), b: UInt8(58))
    private static let faceLight = (r: UInt8(74), g: UInt8(80), b: UInt8(92))
    private static let faceDark = (r: UInt8(22), g: UInt8(24), b: UInt8(28))
    private static let lcd = (r: UInt8(10), g: UInt8(14), b: UInt8(14))
    private static let accent = (r: UInt8(8), g: UInt8(153), b: UInt8(168))
    private static let ink = (r: UInt8(216), g: UInt8(222), b: UInt8(230))
    private static let inkDim = (r: UInt8(120), g: UInt8(128), b: UInt8(140))

    private func assertColour(_ expected: (r: UInt8, g: UInt8, b: UInt8), atX x: Int, y: Int,
                              in bitmap: ClassicBitmap, _ what: String,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        let p = try XCTUnwrap(bitmap.pixel(x: x, y: y), "\(what) at (\(x), \(y))")
        XCTAssertEqual(p.red, expected.r, "\(what) red at (\(x), \(y))", file: file, line: line)
        XCTAssertEqual(p.green, expected.g, "\(what) green at (\(x), \(y))", file: file, line: line)
        XCTAssertEqual(p.blue, expected.b, "\(what) blue at (\(x), \(y))", file: file, line: line)
    }

    private func spriteCrop(_ name: String, _ sheet: ClassicSheet) throws -> ClassicBitmap {
        let sprite = try XCTUnwrap(ClassicSpriteCatalog.sprite(name), "\(name) is in the catalogue")
        let bitmap = ClassicStandIn.sheet(sheet)
        return try XCTUnwrap(bitmap.cropped(sprite.source), "\(name) fits \(sheet.rawValue)")
    }

    func testTitleBarFramesCarryTheirWindowButtons() throws {
        // MAIN_TITLE_BAR at sheet (27, 15). The options button's bevel starts at (6, 3) relative
        // to the picture: (33, 18) is its faceLight top-left edge, (37, 22) its ink dot.
        let titlebar = ClassicStandIn.sheet(.titlebar)
        try assertColour(Self.faceLight, atX: 33, y: 18, in: titlebar, "options bevel")
        try assertColour(Self.ink, atX: 37, y: 22, in: titlebar, "options dot")
        // The close button at (264, 3): (291, 18) its bevel edge, (295, 22) the × centre.
        try assertColour(Self.faceLight, atX: 291, y: 18, in: titlebar, "close bevel")
        try assertColour(Self.ink, atX: 295, y: 22, in: titlebar, "close mark")
        // The minimise bar at (275, 24) and the shade square at (284, 21).
        try assertColour(Self.ink, atX: 275, y: 24, in: titlebar, "minimise bar")
        try assertColour(Self.ink, atX: 284, y: 21, in: titlebar, "shade square")

        // MAIN_SHADE_BACKGROUND at sheet (27, 42): its shade button shows the restore mark, an
        // upward triangle whose apex is (285, 47).
        try assertColour(Self.ink, atX: 285, y: 47, in: titlebar, "restore apex")
        try assertColour(Self.ink, atX: 284, y: 48, in: titlebar, "restore base")
        // The transport icons are ink on face, the face erasing the stripe inside each cell: the
        // previous icon's bar at (196, 49), and the stripe row (197, 49) inside its cell is face,
        // not stripe.
        try assertColour(Self.ink, atX: 196, y: 49, in: titlebar, "previous bar")
        try assertColour(Self.face, atX: 197, y: 49, in: titlebar, "previous cell face")

        // EQ_TITLE_BAR at eqmain (0, 149): the shade square at (257, 155), the × centre at
        // (268, 156), and no options or minimise button at (6, 3): plain face.
        let eqmain = ClassicStandIn.sheet(.eqmain)
        try assertColour(Self.ink, atX: 257, y: 155, in: eqmain, "EQ shade square")
        try assertColour(Self.ink, atX: 268, y: 156, in: eqmain, "EQ close mark")
        try assertColour(Self.face, atX: 6, y: 152, in: eqmain, "EQ no options button")

        // EQ_SHADE_BACKGROUND at eqEx (0, 15): the volume well (61, 19, 97, 6) and the balance
        // well (164, 19, 43, 6) are lcd; the restore apex is (258, 20) — the shade button's
        // centre is (258, 22) and the triangle's apex is two pixels above it.
        let eqEx = ClassicStandIn.sheet(.eqEx)
        try assertColour(Self.lcd, atX: 61, y: 19, in: eqEx, "volume well")
        try assertColour(Self.lcd, atX: 164, y: 19, in: eqEx, "balance well")
        try assertColour(Self.ink, atX: 258, y: 20, in: eqEx, "EQ restore apex")
        try assertColour(Self.face, atX: 30, y: 19, in: eqEx, "EQ left of the volume well")
    }

    func testTitleBarStripeStopsShortOfTheWord() throws {
        // MAIN_TITLE_BAR_SELECTED at sheet (27, 0): the accent stripe runs at rows 6…8, stops
        // 3 pixels short of the word on each side. The word TUNEMENDER is centred: its first
        // letter starts at x = 27 + (275 − 49) / 2 = 140, its last at 188.
        let crop = try spriteCrop("MAIN_TITLE_BAR_SELECTED", .titlebar)
        try assertColour(Self.accent, atX: 0, y: 7, in: crop, "stripe left of the word")
        try assertColour(Self.accent, atX: 274, y: 7, in: crop, "stripe right of the word")
        // The 3-pixel gaps: face between the stripe and the word on both sides.
        try assertColour(Self.face, atX: 110, y: 7, in: crop, "gap left of the word")
        try assertColour(Self.face, atX: 111, y: 7, in: crop, "gap left of the word")
        try assertColour(Self.face, atX: 112, y: 7, in: crop, "gap left of the word")
        try assertColour(Self.face, atX: 162, y: 7, in: crop, "gap right of the word")
        try assertColour(Self.face, atX: 163, y: 7, in: crop, "gap right of the word")
        try assertColour(Self.face, atX: 164, y: 7, in: crop, "gap right of the word")
        // No stripe colour inside the word band at the stripe row: only face or ink.
        for x in 113 ... 161 {
            let p = try XCTUnwrap(crop.pixel(x: x, y: 7), "word band pixel \(x)")
            XCTAssertFalse(p.red == Self.accent.r && p.green == Self.accent.g && p.blue == Self.accent.b,
                           "stripe runs through the word at x \(x)")
        }
        // The word is drawn: at least one ink pixel in the band at the stripe row (the T's stem).
        var inkInBand = 0
        for x in 113 ... 161 {
            let p = try XCTUnwrap(crop.pixel(x: x, y: 7), "word band pixel \(x)")
            if p.red == Self.ink.r && p.green == Self.ink.g && p.blue == Self.ink.b { inkInBand += 1 }
        }
        XCTAssertGreaterThan(inkInBand, 0, "no word pixels in the band")
    }

    func testPlaylistFramesCarryTheirContents() throws {
        // PLAYLIST_TOP_RIGHT_CORNER at pledit (153, 21): the shade bevel at (4, 3) → (157, 24),
        // its square mark at (160, 27); the close bevel at (14, 3) → (167, 24), its × centre at
        // (171, 27).
        let corner = try spriteCrop("PLAYLIST_TOP_RIGHT_CORNER", .pledit)
        try assertColour(Self.faceLight, atX: 4, y: 3, in: corner, "shade bevel")
        try assertColour(Self.ink, atX: 160 - 153, y: 27 - 21, in: corner, "shade square")
        try assertColour(Self.faceLight, atX: 14, y: 3, in: corner, "close bevel")
        try assertColour(Self.ink, atX: 18, y: 7, in: corner, "close mark")

        // PLAYLIST_SHADE_BACKGROUND_RIGHT at pledit (99, 57): the resize mark's three diagonal
        // pixels at (125, 63), (124, 64) and (123, 65); the shade (restore) bevel at (128, 60)
        // with its triangle apex at (132, 62); the close bevel at (138, 60).
        let shadeRight = try spriteCrop("PLAYLIST_SHADE_BACKGROUND_RIGHT", .pledit)
        try assertColour(Self.ink, atX: 125 - 99, y: 63 - 57, in: shadeRight, "resize pixel 1")
        try assertColour(Self.ink, atX: 124 - 99, y: 64 - 57, in: shadeRight, "resize pixel 2")
        try assertColour(Self.ink, atX: 123 - 99, y: 65 - 57, in: shadeRight, "resize pixel 3")
        try assertColour(Self.faceLight, atX: 29, y: 3, in: shadeRight, "shade bevel")
        try assertColour(Self.ink, atX: 132 - 99, y: 62 - 57, in: shadeRight, "restore apex")
        try assertColour(Self.faceLight, atX: 39, y: 3, in: shadeRight, "close bevel")

        // PLAYLIST_BOTTOM_LEFT_CORNER at pledit (0, 72): the four raised bevels at (14, 8),
        // (43, 8), (72, 8) and (101, 8), each 22 × 18, with their words.
        let bottomLeft = try spriteCrop("PLAYLIST_BOTTOM_LEFT_CORNER", .pledit)
        for x in [14, 43, 72, 101] {
            try assertColour(Self.faceLight, atX: x, y: 8, in: bottomLeft, "bevel at \(x)")
            // The bottom-left pixel belongs to the left (light) edge: the bottom edge starts one further.
            try assertColour(Self.faceDark, atX: x + 1, y: 25, in: bottomLeft, "bevel bottom at \(x)")
        }
        // The words sit at y = 8 + (18 − 5) / 2 = 14 in the crop. ADD starts at
        // x = 14 + (22 − 14) / 2 = 18; its A's top row is .##., so the first lit pixel is (19, 14).
        try assertColour(Self.ink, atX: 19, y: 14, in: bottomLeft, "ADD word")
        // REM starts at 43 + 4 = 47; R's top row is .##. → (48, 14).
        try assertColour(Self.ink, atX: 48, y: 14, in: bottomLeft, "REM word")
        // SEL starts at 72 + 4 = 76; S's top row is .### → (77, 14).
        try assertColour(Self.ink, atX: 77, y: 14, in: bottomLeft, "SEL word")
        // MISC starts at 101 + (22 − 19) / 2 = 102; M's top row is #..# → (102, 14).
        try assertColour(Self.ink, atX: 102, y: 14, in: bottomLeft, "MISC word")

        // PLAYLIST_BOTTOM_RIGHT_CORNER at pledit (126, 72): the LIST bevel at (232, 80), the
        // lcd time box at (133, 82, 60, 8), and the transport row at y = 94 (cells 10 × 10, so
        // cy = 99): the play icon at cell x = 139 has its centre at 144 and its tip at (147, 99);
        // the pause icon at cell x = 149 has its centre at 154 and its bars at (152, 99) and
        // (155, 99).
        let bottomRight = try spriteCrop("PLAYLIST_BOTTOM_RIGHT_CORNER", .pledit)
        try assertColour(Self.faceLight, atX: 106, y: 8, in: bottomRight, "LIST bevel")
        try assertColour(Self.lcd, atX: 7, y: 10, in: bottomRight, "time box")
        try assertColour(Self.ink, atX: 21, y: 27, in: bottomRight, "play tip")
        try assertColour(Self.ink, atX: 26, y: 27, in: bottomRight, "pause bar 1")
        try assertColour(Self.ink, atX: 29, y: 27, in: bottomRight, "pause bar 2")
    }

    func testSelectedFrameNeighbourIsNotAMenuButton() throws {
        // The bug the follow-up fixes: PLAYLIST_TOP_LEFT_SELECTED is a frame tile, not the SEL
        // menu button — its name merely carries the word SELECTED. It draws the tile: face, an
        // accent stripe when focused, and no ink word.
        let crop = try spriteCrop("PLAYLIST_TOP_LEFT_SELECTED", .pledit)
        try assertColour(Self.face, atX: 2, y: 2, in: crop, "tile face")
        try assertColour(Self.accent, atX: 12, y: 10, in: crop, "accent stripe")
        var inkPixels = 0
        for y in 0 ..< crop.height {
            for x in 0 ..< crop.width {
                let p = try XCTUnwrap(crop.pixel(x: x, y: y), "pixel")
                if p.red == Self.ink.r && p.green == Self.ink.g && p.blue == Self.ink.b { inkPixels += 1 }
            }
        }
        XCTAssertEqual(inkPixels, 0, "a frame tile drew menu ink")
        // A real menu item does draw its word: PLAYLIST_ADD_URL's bevel and its own word, URL.
        let addURL = try spriteCrop("PLAYLIST_ADD_URL", .pledit)
        try assertColour(Self.faceLight, atX: 0, y: 0, in: addURL, "ADD_URL bevel")
        // URL is centred in 22 × 18: it starts at x = 4, y = 6; the U's top row is #..#, so
        // (4, 6) is lit and (5, 6) is not.
        try assertColour(Self.ink, atX: 4, y: 6, in: addURL, "ADD_URL word")
        let between = try XCTUnwrap(addURL.pixel(x: 5, y: 6), "pixel")
        XCTAssertFalse(between.red == Self.ink.r && between.green == Self.ink.g && between.blue == Self.ink.b,
                       "the U is hollow")
    }

    func testFontLettersArePlainCapitalsAndDistinct() throws {
        // The 4 × 5 font is plain capitals. The cells the follow-up called out, each at its
        // ClassicGlyphs column: "l" at column 11 is a stem over a foot, "j" at column 9 hangs
        // right, "o" at column 14 is an oval that "a" at column 0 is not.
        let bitmap = ClassicStandIn.sheet(.text)
        // "l": #... #... #... #... #### — the top-left pixel is lit, the bottom row fully lit.
        let lSource = try XCTUnwrap(ClassicGlyphs.source(for: "l"))
        XCTAssertEqual(lSource.x, 55) // column 11 × 5
        let lTopLeft = try XCTUnwrap(bitmap.pixel(x: 55, y: 0), "l top-left")
        XCTAssertEqual(lTopLeft.red, 92)
        XCTAssertEqual(lTopLeft.green, 242)
        XCTAssertEqual(lTopLeft.blue, 160)
        let lFoot = try XCTUnwrap(bitmap.pixel(x: 58, y: 4), "l foot")
        XCTAssertEqual(lFoot.red, 92)
        // "j": ...# ...# ...# #..# .##. — the stem hangs right: the top-right pixel is lit and
        // the top-left is dark, so "j" no longer reads like "l" or "i".
        let jSource = try XCTUnwrap(ClassicGlyphs.source(for: "j"))
        XCTAssertEqual(jSource.x, 45) // column 9 × 5
        let jTopRight = try XCTUnwrap(bitmap.pixel(x: 48, y: 0), "j top-right")
        XCTAssertEqual(jTopRight.red, 92)
        let jTopLeft = try XCTUnwrap(bitmap.pixel(x: 45, y: 0), "j top-left")
        XCTAssertEqual(jTopLeft.red, 10) // lcd: dark
        // "o" and "a" differ at row 2: "o" is #..# (column 1 dark), "a" is #### (column 1 lit).
        let oSource = try XCTUnwrap(ClassicGlyphs.source(for: "o"))
        let aSource = try XCTUnwrap(ClassicGlyphs.source(for: "a"))
        XCTAssertEqual(oSource.x, 70) // column 14 × 5
        XCTAssertEqual(aSource.x, 0) // column 0 × 5
        let oRow2 = try XCTUnwrap(bitmap.pixel(x: 71, y: 2), "o row 2")
        XCTAssertEqual(oRow2.red, 10) // dark
        let aRow2 = try XCTUnwrap(bitmap.pixel(x: 1, y: 2), "a row 2")
        XCTAssertEqual(aRow2.red, 92) // lit
    }

    // MARK: withStandIns()

    func testWithStandInsFillsAMissingSheetAndKeepsTheRest() throws {
        let size = ClassicStandIn.standardSize(of: .main)
        let main = ClassicBitmap(width: size.width, height: size.height,
                                 pixels: fillPixels(size.width, size.height, 200, 100, 50))
        let skin = ClassicSkin(sheets: [.main: main], playlist: ClassicPlaylistStyle(),
                               visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                               report: ClassicSkinReport(lines: [], status: .partial))
        let result = skin.withStandIns()
        let cbuttons = try XCTUnwrap(result.sheets[.cbuttons])
        let expected = ClassicStandIn.standardSize(of: .cbuttons)
        XCTAssertEqual(cbuttons.width, expected.width)
        XCTAssertEqual(cbuttons.height, expected.height)
        XCTAssertEqual(result.sheets[.main], main) // untouched, it is not too short
    }

    func testWithStandInsOverlaysAShortVolume() throws {
        // 68 × 100: too short for the catalogue (the background runs to y = 420), so the
        // stand-in goes underneath and the skin's pixels stay over its top-left corner.
        let volume = ClassicBitmap(width: 68, height: 100,
                                   pixels: fillPixels(68, 100, 200, 100, 50))
        let skin = ClassicSkin(sheets: [.volume: volume], playlist: ClassicPlaylistStyle(),
                               visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                               report: ClassicSkinReport(lines: [], status: .partial))
        let result = skin.withStandIns()
        let filled = try XCTUnwrap(result.sheets[.volume])
        let expected = ClassicStandIn.standardSize(of: .volume)
        XCTAssertEqual(filled.width, expected.width)
        XCTAssertEqual(filled.height, expected.height)
        for y in 0 ..< 100 {
            for x in 0 ..< 68 {
                let p = try XCTUnwrap(filled.pixel(x: x, y: y))
                XCTAssertEqual(p.red, 200, "x \(x) y \(y)")
                XCTAssertEqual(p.green, 100, "x \(x) y \(y)")
                XCTAssertEqual(p.blue, 50, "x \(x) y \(y)")
            }
        }
    }

    func testWithStandInsBalanceFallsBackToTheSkinsVolume() throws {
        let volume = ClassicBitmap(width: 68, height: 433,
                                   pixels: fillPixels(68, 433, 30, 60, 90))
        let skin = ClassicSkin(sheets: [.volume: volume], playlist: ClassicPlaylistStyle(),
                               visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                               report: ClassicSkinReport(lines: [], status: .partial))
        let result = skin.withStandIns()
        XCTAssertEqual(result.sheets[.balance], volume)
    }

    func testWithStandInsFillsAShortVolumeUsedAsBalance() throws {
        // A VOLUME of 68 × 420, without its thumbs, stands for the missing BALANCE: the balance
        // keeps the skin's pixels and gets the stand-in's thumbs below them.
        let volume = ClassicBitmap(width: 68, height: 420,
                                   pixels: fillPixels(68, 420, 30, 60, 90))
        let skin = ClassicSkin(sheets: [.volume: volume], playlist: ClassicPlaylistStyle(),
                               visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                               report: ClassicSkinReport(lines: [], status: .partial))
        let result = skin.withStandIns()
        XCTAssertNotNil(result.bitmap(for: "MAIN_BALANCE_THUMB"))
        XCTAssertNotNil(result.bitmap(for: "MAIN_BALANCE_THUMB_ACTIVE"))
        let balance = try XCTUnwrap(result.sheets[.balance])
        XCTAssertEqual(Array(balance.pixels[0 ..< 4]), [30, 60, 90, 255])
    }

    func testWithStandInsLeavesTheOtherDigitsSheetMissing() throws {
        let numbers = ClassicBitmap(width: 99, height: 13,
                                    pixels: fillPixels(99, 13, 10, 14, 14))
        let skin = ClassicSkin(sheets: [.numbers: numbers], playlist: ClassicPlaylistStyle(),
                               visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                               report: ClassicSkinReport(lines: [], status: .partial))
        let result = skin.withStandIns()
        XCTAssertNil(result.sheets[.numsEx])
        XCTAssertEqual(result.sheets[.numbers], numbers)
    }

    // MARK: The built-in skin

    func testBuiltInIsCompatible() {
        XCTAssertEqual(ClassicSkin.builtIn.report.status, .compatible)
    }

    func testSheetsAreDeterministic() {
        for sheet in ClassicSheet.allCases {
            XCTAssertEqual(ClassicStandIn.sheet(sheet), ClassicStandIn.sheet(sheet),
                           "\(sheet.rawValue)")
        }
    }

    // MARK: Helpers

    private func fillPixels(_ width: Int, _ height: Int,
                            _ red: UInt8, _ green: UInt8, _ blue: UInt8) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        for index in 0 ..< width * height {
            let at = 4 * index
            pixels[at] = red
            pixels[at + 1] = green
            pixels[at + 2] = blue
            pixels[at + 3] = 255
        }
        return pixels
    }
}