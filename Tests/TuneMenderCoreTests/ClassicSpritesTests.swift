import Foundation
import XCTest
@testable import TuneMenderCore

/// Checks `ClassicSprites.swift` against the extracted reference data.
final class ClassicSpritesTests: XCTestCase {
    /// One entry of the fixture: `{sheet, name, x, y, width, height}`.
    private struct FixtureSprite: Decodable {
        let sheet: String
        let name: String
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    private struct Fixture: Decodable {
        let sprites: [FixtureSprite]
    }

    private func fixture() throws -> [FixtureSprite] {
        let url = Bundle.module.url(forResource: "Fixtures/classic-sprites.json", withExtension: nil)!
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Fixture.self, from: data).sprites
    }

    func testCatalogueMatchesFixture() throws {
        let expected = try fixture()
        XCTAssertEqual(ClassicSpriteCatalog.all.count, expected.count,
                       "the catalogue holds \(ClassicSpriteCatalog.all.count) sprites, the fixture \(expected.count)")
        for (index, entry) in expected.enumerated() where index < ClassicSpriteCatalog.all.count {
            let sprite = ClassicSpriteCatalog.all[index]
            XCTAssertEqual(sprite.name, entry.name, "index \(index): name")
            XCTAssertEqual(sprite.sheet.rawValue, entry.sheet, "index \(index): sheet")
            XCTAssertEqual(sprite.source.x, entry.x, "index \(index): x")
            XCTAssertEqual(sprite.source.y, entry.y, "index \(index): y")
            XCTAssertEqual(sprite.source.width, entry.width, "index \(index): width")
            XCTAssertEqual(sprite.source.height, entry.height, "index \(index): height")
        }
    }

    func testNamesAreUniqueAndFindable() throws {
        let names = ClassicSpriteCatalog.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "duplicate names in the catalogue")
        for name in names {
            let found = ClassicSpriteCatalog.sprite(name)
            XCTAssertNotNil(found, "sprite(_:) did not find \(name)")
            XCTAssertEqual(found?.name, name)
        }
        for entry in try fixture() {
            XCTAssertNotNil(ClassicSpriteCatalog.sprite(entry.name), "fixture name not found: \(entry.name)")
        }
        XCTAssertNil(ClassicSpriteCatalog.sprite("NO_SUCH_SPRITE"))
    }

    func testSpotChecks() throws {
        let background = try XCTUnwrap(ClassicSpriteCatalog.sprite("MAIN_WINDOW_BACKGROUND"))
        XCTAssertEqual(background.sheet, .main)
        XCTAssertEqual(background.source, ClassicRect(x: 0, y: 0, width: 275, height: 116))

        let play = try XCTUnwrap(ClassicSpriteCatalog.sprite("MAIN_PLAY_BUTTON"))
        XCTAssertEqual(play.sheet, .cbuttons)
        XCTAssertEqual(play.source, ClassicRect(x: 23, y: 0, width: 23, height: 18))

        let playActive = try XCTUnwrap(ClassicSpriteCatalog.sprite("MAIN_PLAY_BUTTON_ACTIVE"))
        XCTAssertEqual(playActive.sheet, .cbuttons)
        XCTAssertEqual(playActive.source, ClassicRect(x: 23, y: 18, width: 23, height: 18))

        let digit0 = try XCTUnwrap(ClassicSpriteCatalog.sprite("DIGIT_0"))
        XCTAssertEqual(digit0.sheet, .numbers)
        XCTAssertEqual(digit0.source, ClassicRect(x: 0, y: 0, width: 9, height: 13))
    }

    func testFits() throws {
        let background = try XCTUnwrap(ClassicSpriteCatalog.sprite("MAIN_WINDOW_BACKGROUND"))
        XCTAssertTrue(ClassicSpriteCatalog.fits(background, sheetWidth: 275, sheetHeight: 116))
        XCTAssertFalse(ClassicSpriteCatalog.fits(background, sheetWidth: 274, sheetHeight: 116))
        XCTAssertFalse(ClassicSpriteCatalog.fits(background, sheetWidth: 275, sheetHeight: 115))

        let negativeX = ClassicSprite(name: "NEGATIVE_X", sheet: .main,
                                      source: ClassicRect(x: -1, y: 0, width: 10, height: 10))
        XCTAssertFalse(ClassicSpriteCatalog.fits(negativeX, sheetWidth: 100, sheetHeight: 100))

        let zeroWidth = ClassicSprite(name: "ZERO_WIDTH", sheet: .main,
                                      source: ClassicRect(x: 0, y: 0, width: 0, height: 10))
        XCTAssertFalse(ClassicSpriteCatalog.fits(zeroWidth, sheetWidth: 100, sheetHeight: 100))
    }

    func testEverySpriteIsSane() {
        for sprite in ClassicSpriteCatalog.all {
            XCTAssertGreaterThanOrEqual(sprite.source.x, 0, "\(sprite.name): x")
            XCTAssertGreaterThanOrEqual(sprite.source.y, 0, "\(sprite.name): y")
            XCTAssertGreaterThan(sprite.source.width, 0, "\(sprite.name): width")
            XCTAssertGreaterThan(sprite.source.height, 0, "\(sprite.name): height")
        }
    }

    func testSheets() {
        let fileNames = ClassicSheet.allCases.map(\.fileName)
        XCTAssertEqual(Set(fileNames).count, fileNames.count, "duplicate sheet file names")
        for name in fileNames {
            XCTAssertTrue(name.hasSuffix(".BMP"), "\(name) does not end with .BMP")
        }
        for sprite in ClassicSpriteCatalog.all {
            XCTAssertNotEqual(sprite.sheet, .text, "\(sprite.name) is on the TEXT sheet")
        }
        // The TEXT sheet is in the enum but holds no catalogue sprite.
        XCTAssertTrue(ClassicSpriteCatalog.sprites(of: .text).isEmpty)
    }

    func testSpritesOfASheetAreInReferenceOrder() throws {
        let expected = try fixture().filter { $0.sheet == "CBUTTONS" }.map(\.name)
        XCTAssertEqual(ClassicSpriteCatalog.sprites(of: .cbuttons).map(\.name), expected)
    }

    func testGlyphCells() throws {
        func cell(_ character: Character, file: StaticString = #filePath, line: UInt = #line) throws -> (row: Int, column: Int) {
            let found = try XCTUnwrap(ClassicGlyphs.cell(for: character),
                                      "no glyph for \(character)", file: file, line: line)
            return found
        }
        func assertCell(_ character: Character, _ row: Int, _ column: Int,
                        file: StaticString = #filePath, line: UInt = #line) throws {
            let found = try cell(character, file: file, line: line)
            XCTAssertEqual(found.row, row, "row of \(character)", file: file, line: line)
            XCTAssertEqual(found.column, column, "column of \(character)", file: file, line: line)
        }

        try assertCell("a", 0, 0)
        try assertCell("A", 0, 0)
        try assertCell("0", 1, 0)
        try assertCell("…", 1, 10)
        try assertCell("Å", 2, 0)
        try assertCell("å", 2, 0)

        let open = try cell("<")
        let bracket = try cell("[")
        XCTAssertEqual(open.row, bracket.row, "'<' and '[' share a row")
        XCTAssertEqual(open.column, bracket.column, "'<' and '[' share a column")
        let close = try cell(">")
        let closing = try cell("]")
        XCTAssertEqual(close.row, closing.row, "'>' and ']' share a row")
        XCTAssertEqual(close.column, closing.column, "'>' and ']' share a column")

        XCTAssertNil(ClassicGlyphs.cell(for: "é"))

        XCTAssertEqual(ClassicGlyphs.width, 5)
        XCTAssertEqual(ClassicGlyphs.height, 6)
        XCTAssertEqual(ClassicGlyphs.source(for: "b"), ClassicRect(x: 5, y: 0, width: 5, height: 6))
        XCTAssertEqual(ClassicGlyphs.source(for: "…"), ClassicRect(x: 50, y: 6, width: 5, height: 6))
        XCTAssertNil(ClassicGlyphs.source(for: "é"))
    }
}