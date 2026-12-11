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

    // MARK: The three skins shipped as files

    /// The repository is three folders above this file: its Skins/ holds the skins that used to be
    /// drawn in Swift.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let shippedFolder = root.appendingPathComponent("Skins")

    /// Each shipped file holds, field for field, the values its Swift skin had. `SkinFile.builtIns`
    /// is the frozen copy of those values; colours are compared as the file writes them, since the
    /// format keeps them to 8 bits a channel.
    func testTheSkinsShippedAsFilesHoldTheValuesOfTheSwiftSkins() throws {
        let found = SkinFile.load(in: Self.shippedFolder)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.map(\.id), ["neon", "sorbet", "terminal"])
        for skin in found.skins {
            XCTAssertNil(skin.basedOn, skin.id)
            assertSame(skin, try XCTUnwrap(SkinFile.builtIn(skin.id)))
        }
    }

    private func assertSame(_ skin: SkinFile, _ frozen: SkinFile,
                            file: StaticString = #filePath, line: UInt = #line) {
        func colour(_ field: String, _ loaded: SkinColor?, _ wanted: SkinColor?) {
            XCTAssertEqual(loaded?.hex, wanted?.hex, "\(skin.id).\(field)", file: file, line: line)
        }
        func gradient(_ field: String, _ loaded: [SkinColor]?, _ wanted: [SkinColor]?) {
            XCTAssertEqual(loaded?.map(\.hex), wanted?.map(\.hex), "\(skin.id).\(field)", file: file, line: line)
        }
        XCTAssertEqual(skin.name, frozen.name, skin.id, file: file, line: line)
        gradient("backdrop", skin.backdrop, frozen.backdrop)
        gradient("plate", skin.plate, frozen.plate)
        colour("edge", skin.edge, frozen.edge)
        XCTAssertEqual(skin.corner, frozen.corner, "\(skin.id).corner", file: file, line: line)
        colour("text", skin.text, frozen.text)
        colour("dim", skin.dim, frozen.dim)
        colour("deck_a", skin.deckA, frozen.deckA)
        colour("deck_b", skin.deckB, frozen.deckB)
        colour("accent", skin.accent, frozen.accent)
        gradient("knob", skin.knob, frozen.knob)
        colour("knob_mark", skin.knobMark, frozen.knobMark)
        gradient("cap", skin.cap, frozen.cap)
        colour("slot", skin.slot, frozen.slot)
        colour("button_face", skin.buttonFace, frozen.buttonFace)
        colour("screen", skin.screen, frozen.screen)
        colour("screen_text", skin.screenText, frozen.screenText)
        gradient("disc", skin.disc, frozen.disc)
        colour("groove", skin.groove, frozen.groove)
        gradient("metal", skin.metal, frozen.metal)
        colour("wave_low", skin.waveLow, frozen.waveLow)
        colour("wave_mid", skin.waveMid, frozen.waveMid)
        colour("wave_high", skin.waveHigh, frozen.waveHigh)
        XCTAssertEqual(skin.font, frozen.font, "\(skin.id).font", file: file, line: line)
        XCTAssertEqual(skin.glow, frozen.glow, "\(skin.id).glow", file: file, line: line)
        XCTAssertEqual(skin.screws, frozen.screws, "\(skin.id).screws", file: file, line: line)
        XCTAssertEqual(skin.scheme, frozen.scheme, "\(skin.id).scheme", file: file, line: line)
        XCTAssertEqual(skin.buttonStyle, frozen.buttonStyle, "\(skin.id).button_style", file: file, line: line)
        XCTAssertEqual(skin.buttonCorner, frozen.buttonCorner, "\(skin.id).button_corner", file: file, line: line)
        XCTAssertEqual(skin.knobStyle, frozen.knobStyle, "\(skin.id).knob_style", file: file, line: line)
        XCTAssertEqual(skin.faderStyle, frozen.faderStyle, "\(skin.id).fader_style", file: file, line: line)
        XCTAssertEqual(skin.platterStyle, frozen.platterStyle, "\(skin.id).platter_style", file: file, line: line)
        XCTAssertEqual(skin.controlScale, frozen.controlScale, "\(skin.id).control_scale", file: file, line: line)
        XCTAssertEqual(skin.labelSize, frozen.labelSize, "\(skin.id).label_size", file: file, line: line)
        XCTAssertEqual(skin.layout, frozen.layout, "\(skin.id).layout", file: file, line: line)
    }

    /// A user file may name a shipped file as its base, even though that one is now a file too.
    func testAUserSkinBasedOnAShippedFileLoads() throws {
        let scratch = Scratch()
        let added = scratch.folder("Skins")
        try ##"{"name": "Mine", "based_on": "sorbet", "deck_a": "#FF0000"}"##
            .write(to: added.appendingPathComponent("mine.tmskin"), atomically: true, encoding: .utf8)
        let found = SkinFile.load(shipped: Self.shippedFolder, added: added)
        XCTAssertEqual(found.shippedFailures, [])
        XCTAssertEqual(found.failures, [])
        let mine = try XCTUnwrap(found.skins.first { $0.id == "file:mine" })
        XCTAssertEqual(mine.skin.baseID, "sorbet")
        XCTAssertEqual(mine.skin.deckA?.hex, "#FF0000")
        XCTAssertEqual(found.skins.first { $0.id == "sorbet" }?.shipped, true)
    }

    /// The setting saved by users of yesterday — "sorbet" — still names the shipped skin.
    func testAChosenShippedSkinIsFoundUnderItsOwnID() throws {
        let found = SkinFile.load(shipped: Self.shippedFolder, added: nil)
        let chosen = try XCTUnwrap(found.skins.first { $0.id == "sorbet" })
        XCTAssertTrue(chosen.shipped)
        XCTAssertEqual(chosen.skin.name, "Sorbet")
        XCTAssertNil(chosen.skin.basedOn)
    }

    /// A file of the user named like a shipped one is another skin, under "file:<name>".
    func testAUserFileNamedLikeAShippedOneDoesNotReplaceIt() throws {
        let scratch = Scratch()
        let added = scratch.folder("Skins")
        try ##"{"name": "My own Sorbet", "based_on": "sorbet", "accent": "#000000"}"##
            .write(to: added.appendingPathComponent("sorbet.tmskin"), atomically: true, encoding: .utf8)
        let found = SkinFile.load(shipped: Self.shippedFolder, added: added)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.filter { $0.skin.id == "sorbet" }.map(\.id), ["sorbet", "file:sorbet"])
        XCTAssertEqual(found.skins.first { $0.id == "sorbet" }?.skin.name, "Sorbet")
        XCTAssertEqual(found.skins.first { $0.id == "file:sorbet" }?.skin.name, "My own Sorbet")
    }

    /// A shipped file that cannot be read is set aside, not mixed with the files of the user.
    func testABrokenShippedFileIsSetAside() throws {
        let scratch = Scratch()
        let shipped = scratch.folder("Skins")
        try "not a skin".write(to: shipped.appendingPathComponent("neon.tmskin"), atomically: true, encoding: .utf8)
        let found = SkinFile.load(shipped: shipped, added: nil)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.shippedFailures.map(\.url.lastPathComponent), ["neon.tmskin"])
    }
}
