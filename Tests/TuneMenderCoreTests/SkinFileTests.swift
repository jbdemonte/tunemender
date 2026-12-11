import XCTest
@testable import TuneMenderCore

final class SkinFileTests: XCTestCase {
    private func parse(_ text: String, _ name: String = "Mine") throws -> SkinFile {
        try SkinFile.parse(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/\(name).tmskin"))
    }

    private func message(_ text: String) -> String? {
        do { _ = try parse(text); return nil }
        catch let failure as SkinFile.Failure { return failure.message }
        catch { return error.localizedDescription }
    }

    /// Three lines are enough: a name, and what it changes.
    func testMinimalFile() throws {
        let skin = try parse(##"{"name": "Mine"}"##)
        XCTAssertEqual(skin.name, "Mine")
        XCTAssertEqual(skin.id, "Mine")
        XCTAssertNil(skin.basedOn)
        XCTAssertEqual(skin.baseID, "night")
        XCTAssertNil(skin.deckA)
        XCTAssertNil(skin.corner)
        XCTAssertNil(skin.layout)
    }

    func testBasedOn() throws {
        let skin = try parse(##"{"name": "Mine", "based_on": "steel"}"##)
        XCTAssertEqual(skin.basedOn, "steel")
        XCTAssertEqual(skin.baseID, "steel")
        let error = message(##"{"name": "Mine", "based_on": "plaid"}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("based_on") == true, error ?? "")
    }

    func testColours() throws {
        let skin = try parse("""
        {"name": "Mine", "deck_a": "#FF0000", "edge": "#11223344",
         "backdrop": ["#FFFFFF", "#000000"], "knob": ["#102030", "#40506080"]}
        """)
        XCTAssertEqual(skin.deckA, SkinColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(skin.edge, SkinColor(red: 17.0 / 255, green: 34.0 / 255, blue: 51.0 / 255, alpha: 68.0 / 255))
        XCTAssertEqual(skin.backdrop?.map(\.hex), ["#FFFFFF", "#000000"])
        XCTAssertEqual(skin.knob?.map(\.hex), ["#102030", "#40506080"])
    }

    func testANumberAndASwitch() throws {
        let skin = try parse(##"{"name": "Mine", "corner": 20, "glow": 0.2, "screws": true}"##)
        XCTAssertEqual(skin.corner, 20)
        XCTAssertEqual(skin.glow, 0.2)
        XCTAssertEqual(skin.screws, true)
    }

    func testEveryChoice() throws {
        let skin = try parse("""
        {"name": "Mine", "font": "serif", "scheme": "light",
         "button_style": "glass", "button_corner": 12, "knob_style": "ring",
         "fader_style": "bar", "platter_style": "flat",
         "control_scale": 1.3, "label_size": 0.85}
        """)
        XCTAssertEqual(skin.font, .serif)
        XCTAssertEqual(skin.scheme, .light)
        XCTAssertEqual(skin.buttonStyle, .glass)
        XCTAssertEqual(skin.buttonCorner, 12)
        XCTAssertEqual(skin.knobStyle, .ring)
        XCTAssertEqual(skin.faderStyle, .bar)
        XCTAssertEqual(skin.platterStyle, .flat)
        XCTAssertEqual(skin.controlScale, 1.3)
        XCTAssertEqual(skin.labelSize, 0.85)
    }

    func testLayout() throws {
        let skin = try parse("""
        {"name": "Mine", "layout": {"mixer": "bottom", "waves": "hidden", "platter": "inner",
         "deck_order": ["transport", "screen", "jumps"], "lower": "collapsed"}}
        """)
        XCTAssertEqual(skin.layout?.mixer, .bottom)
        XCTAssertEqual(skin.layout?.waves, .hidden)
        XCTAssertEqual(skin.layout?.platter, .inner)
        XCTAssertEqual(skin.layout?.deckOrder, [.transport, .screen, .jumps])
        XCTAssertEqual(skin.layout?.lower, .collapsed)
    }

    func testUnknownFieldsAreIgnored() throws {
        let skin = try parse("""
        {"name": "Mine", "sparkle": true, "deck_a": "#FF0000",
         "layout": {"mixer": "left", "tilt": 12}, "nested": {"what": [1, 2]}}
        """)
        XCTAssertEqual(skin.name, "Mine")
        XCTAssertEqual(skin.layout?.mixer, .left)
        XCTAssertEqual(skin.deckA?.hex, "#FF0000")
    }

    func testAnUnreadableColourNamesItsField() {
        let error = message(##"{"name": "Mine", "deck_a": "bleu"}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("deck_a") == true, error ?? "")
        XCTAssertTrue(error?.contains("bleu") == true, error ?? "")
    }

    func testAGradientNeedsTwoColours() {
        let error = message(##"{"name": "Mine", "backdrop": ["#FFFFFF"]}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("backdrop") == true, error ?? "")
    }

    func testAnOutOfRangeValueNamesItsField() {
        let corner = message(##"{"name": "Mine", "corner": 40}"##)
        XCTAssertNotNil(corner)
        XCTAssertTrue(corner?.contains("corner") == true, corner ?? "")
        let scale = message(##"{"name": "Mine", "control_scale": 2}"##)
        XCTAssertNotNil(scale)
        XCTAssertTrue(scale?.contains("control_scale") == true, scale ?? "")
    }

    func testAnUnknownChoiceNamesItsField() {
        let error = message(##"{"name": "Mine", "knob_style": "wheel"}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("knob_style") == true, error ?? "")
        XCTAssertTrue(error?.contains("wheel") == true, error ?? "")
    }

    func testABrokenValueNamesItsField() {
        let error = message(##"{"name": "Mine", "corner": "ten"}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("corner") == true, error ?? "")
    }

    func testBrokenJSONIsReadable() {
        let error = message(##"{"name": "Mine","##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("JSON") == true, error ?? "")
    }

    func testTheNameIsRequired() {
        let error = message(##"{"based_on": "neon"}"##)
        XCTAssertNotNil(error)
        XCTAssertTrue(error?.contains("name") == true, error ?? "")
    }

    func testAFileTooLargeIsRefused() {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        let heavy = folder.appendingPathComponent("heavy.tmskin")
        try! Data(repeating: 0x20, count: SkinFile.heaviestFile + 1).write(to: heavy)
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.count, 1)
        XCTAssertTrue(found.failures.first?.message.contains("256") == true, found.failures.first?.message ?? "")
    }

    /// A duplicated built-in, written and read again, holds the same values.
    func testDuplicatingEveryBuiltInGivesTheSameValues() throws {
        XCTAssertEqual(SkinFile.builtIns.map(\.id), SkinFile.baseIDs)
        for skin in SkinFile.builtIns {
            let first = try skin.encoded()
            let reread = try SkinFile.parse(first, url: URL(fileURLWithPath: "/tmp/\(skin.id) copie.tmskin"))
            let second = try reread.encoded()
            XCTAssertEqual(reread.name, skin.name, skin.id)
            XCTAssertEqual(second, first, skin.id)
            XCTAssertEqual(reread.corner, skin.corner, skin.id)
            XCTAssertEqual(reread.glow, skin.glow, skin.id)
            XCTAssertEqual(reread.controlScale, skin.controlScale, skin.id)
            XCTAssertEqual(reread.layout?.deckOrder, skin.layout?.deckOrder, skin.id)
        }
    }

    /// Every field of a built-in is written, so that a copy is complete.
    func testADuplicateHoldsEveryField() throws {
        let text = String(decoding: try XCTUnwrap(SkinFile.builtIn("night")).encoded(), as: UTF8.self)
        for key in ["name", "backdrop", "plate", "edge", "corner", "text", "dim", "deck_a", "deck_b",
                    "accent", "knob", "knob_mark", "cap", "slot", "button_face", "screen", "screen_text",
                    "disc", "groove", "metal", "wave_low", "wave_mid", "wave_high", "font", "glow",
                    "screws", "scheme", "button_style", "button_corner", "knob_style", "fader_style",
                    "platter_style", "control_scale", "label_size", "layout"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
    }

    func testTheFolderHoldsAtMostTwoHundredSkins() {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        for number in 0...SkinFile.mostSkins {
            try! Data(##"{"name": "Skin \##(number)"}"##.utf8).write(to: folder.appendingPathComponent("skin\(number).tmskin"))
        }
        let found = SkinFile.load(in: folder)
        XCTAssertEqual(found.skins.count, SkinFile.mostSkins)
        XCTAssertEqual(found.failures.count, 1)
        XCTAssertTrue(found.failures.first?.message.contains("200") == true, found.failures.first?.message ?? "")
    }
}
