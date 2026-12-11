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
        let none = try parse(##"{"name": "Mine"}"##)
        XCTAssertNil(none.basedOn)
        XCTAssertEqual(none.baseID, "night")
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

    // MARK: The three skins supplied as files

    /// The repository is three folders above this file: its Skins/ holds the skins the application
    /// supplies, installed into the user's folder at launch.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let shippedFolder = root.appendingPathComponent("Skins")

    /// Every expected value of the three supplied files, frozen here as literals so that a change to
    /// `Skins/*.tmskin` is noticed: hex strings, as the file writes colours, and numbers.
    private struct FrozenSkin {
        let name: String
        let backdrop: [String]
        let plate: [String]
        let edge: String
        let corner: Double
        let text: String
        let dim: String
        let deckA: String
        let deckB: String
        let accent: String
        let knob: [String]
        let knobMark: String
        let cap: [String]
        let slot: String
        let buttonFace: String
        let screen: String
        let screenText: String
        let disc: [String]
        let groove: String
        let metal: [String]
        let waveLow: String
        let waveMid: String
        let waveHigh: String
        let font: SkinFile.FontDesign
        let glow: Double
        let screws: Bool
        let scheme: SkinFile.Scheme
        let buttonStyle: SkinFile.ButtonStyle
        let buttonCorner: Double
        let knobStyle: SkinFile.KnobStyle
        let faderStyle: SkinFile.FaderStyle
        let platterStyle: SkinFile.PlatterStyle
        let controlScale: Double
        let labelSize: Double
        let layout: SkinFile.Layout
    }

    private static let today = SkinFile.Layout(
        mixer: .centre, waves: .top, platter: .outer,
        deckOrder: SkinFile.DeckRow.allCases, lower: .shown)

    private static let frozen: [String: FrozenSkin] = [
        "neon": FrozenSkin(
            name: "Neon",
            backdrop: ["#080012", "#000000"],
            plate: ["#12051F", "#05000D"],
            edge: "#BF40FF8C",
            corner: 18,
            text: "#F2E6FF",
            dim: "#9E80CC",
            deckA: "#1AFFBF",
            deckB: "#FF26BF",
            accent: "#F2F233",
            knob: ["#291442", "#0A0014"],
            knobMark: "#1AFFF2",
            cap: ["#BF59FF", "#591499"],
            slot: "#7326B359",
            buttonFace: "#170826",
            screen: "#000000",
            screenText: "#1AFFF2",
            disc: ["#12051F", "#000000"],
            groove: "#BF40FF29",
            metal: ["#7333B3", "#1A0533"],
            waveLow: "#8C26FF",
            waveMid: "#FF26BF",
            waveHigh: "#1AFFF2",
            font: .rounded,
            glow: 1,
            screws: false,
            scheme: .dark,
            buttonStyle: .raised,
            buttonCorner: 8,
            knobStyle: .dial,
            faderStyle: .cap,
            platterStyle: .record,
            controlScale: 1,
            labelSize: 1,
            layout: today),
        "sorbet": FrozenSkin(
            name: "Sorbet",
            backdrop: ["#FCF2ED", "#F0E6F5"],
            plate: ["#FFFFFF", "#F5F2FA"],
            edge: "#00000014",
            corner: 22,
            text: "#38334D",
            dim: "#8C859E",
            deckA: "#FA8C38",
            deckB: "#40BFAD",
            accent: "#9973F2",
            knob: ["#FFFFFF", "#DBD9EB"],
            knobMark: "#4D4566",
            cap: ["#FFFFFF", "#D6D4E6"],
            slot: "#4D456629",
            buttonFace: "#F2F0FA",
            screen: "#403B57",
            screenText: "#FFFFFF",
            disc: ["#4D4566", "#2E2942"],
            groove: "#FFFFFF1A",
            metal: ["#FFFFFF", "#CCC9E0"],
            waveLow: "#9973F2",
            waveMid: "#FF8C80",
            waveHigh: "#FFD173",
            font: .rounded,
            glow: 0.2,
            screws: false,
            scheme: .light,
            buttonStyle: .raised,
            buttonCorner: 8,
            knobStyle: .dial,
            faderStyle: .cap,
            platterStyle: .record,
            controlScale: 1,
            labelSize: 1,
            layout: today),
        "terminal": FrozenSkin(
            name: "Terminal",
            backdrop: ["#000A03", "#000000"],
            plate: ["#051208", "#000803"],
            edge: "#33FF6659",
            corner: 3,
            text: "#73FF8C",
            dim: "#33994D",
            deckA: "#4DFF73",
            deckB: "#FFBF33",
            accent: "#59D9F2",
            knob: ["#0D2912", "#000D05"],
            knobMark: "#73FF8C",
            cap: ["#59E673", "#1A662E"],
            slot: "#33FF6626",
            buttonFace: "#030F05",
            screen: "#000000",
            screenText: "#73FF8C",
            disc: ["#051408", "#000000"],
            groove: "#33FF6624",
            metal: ["#1A5926", "#001408"],
            waveLow: "#1A8C40",
            waveMid: "#4DFF73",
            waveHigh: "#D9FFD9",
            font: .monospaced,
            glow: 0.8,
            screws: false,
            scheme: .dark,
            buttonStyle: .raised,
            buttonCorner: 4.5,
            knobStyle: .dial,
            faderStyle: .cap,
            platterStyle: .record,
            controlScale: 1,
            labelSize: 1,
            layout: today)
    ]

    /// Each supplied file holds, field for field, the values frozen above. Colours are compared as
    /// the file writes them, since the format keeps them to 8 bits a channel.
    func testTheSkinsSuppliedAsFilesHoldTheFrozenValues() throws {
        let found = SkinFile.load(in: Self.shippedFolder)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.map(\.id), ["cargo", "grand-prix", "hifi", "industrial",
                                               "mp3-1999", "neon", "nordic", "sorbet",
                                               "studio-pro", "terminal", "verre"])
        for skin in found.skins {
            XCTAssertNil(skin.basedOn, skin.id)
            XCTAssertTrue(skin.warnings.isEmpty, skin.id)
            // The three skins of version 1 keep, field for field, the values frozen above.
            if let frozen = Self.frozen[skin.id] { assertSame(skin, frozen) }
        }
    }

    private func assertSame(_ skin: SkinFile, _ frozen: FrozenSkin,
                            file: StaticString = #filePath, line: UInt = #line) {
        func colour(_ field: String, _ loaded: SkinColor?, _ wanted: String) {
            XCTAssertEqual(loaded?.hex, wanted, "\(skin.id).\(field)", file: file, line: line)
        }
        func gradient(_ field: String, _ loaded: [SkinColor]?, _ wanted: [String]) {
            XCTAssertEqual(loaded?.map(\.hex), wanted, "\(skin.id).\(field)", file: file, line: line)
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

    // MARK: One folder

    /// A skin is named by its file name without its extension, with no prefix.
    func testASkinIsNamedByItsFile() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "Sorbet"}"##, "sorbet.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.map(\.id), ["sorbet"])
    }

    /// A setting saved by yesterday as "file:<name>" names <name>.
    func testASavedFilePrefixIsReadAsTheName() {
        XCTAssertEqual(SkinFile.chosenID("file:sorbet"), "sorbet")
        XCTAssertEqual(SkinFile.chosenID("sorbet"), "sorbet")
        XCTAssertEqual(SkinFile.chosenID("night"), "night")
    }

    /// A file may not take a name the application draws in code.
    func testNamesDrawnInCodeAreReserved() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        for name in SkinFile.baseIDs {
            try write(##"{"name": "Mine"}"##, name + ".tmskin", in: folder)
        }
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.count, SkinFile.baseIDs.count)
        for failure in found.failures {
            XCTAssertEqual(failure.message, L("This name is reserved by the application."), failure.url.lastPathComponent)
        }
    }

    /// A skin may be based on another file of the folder, which itself reaches one drawn in code.
    func testASkinMayBeBasedOnAFileOfTheFolder() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "Base", "based_on": "steel", "deck_a": "#112233"}"##, "base.tmskin", in: folder)
        try write(##"{"name": "Mine", "based_on": "base", "deck_b": "#445566"}"##, "mine.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertEqual(found.failures, [])
        let mine = try XCTUnwrap(found.skins.first { $0.id == "mine" })
        XCTAssertEqual(mine.basedOn, "base")
        XCTAssertEqual(mine.deckB?.hex, "#445566")
    }

    /// A base that no readable file holds, and that the code does not draw, is an error.
    func testAMissingBaseIsAnError() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "Mine", "based_on": "plaid"}"##, "mine.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.count, 1)
        XCTAssertEqual(found.failures.first?.message, L("Unknown base skin “%@” in based_on.", "plaid"))
    }

    /// Two files based on one another are both refused, and the error names the files.
    func testACycleNamesTheFiles() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "A", "based_on": "b"}"##, "a.tmskin", in: folder)
        try write(##"{"name": "B", "based_on": "a"}"##, "b.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.count, 2)
        let message = L("These skins are based on one another: %@.", "a.tmskin, b.tmskin")
        XCTAssertEqual(Set(found.failures.map(\.message)), [message])
        XCTAssertEqual(Set(found.failures.map(\.url.lastPathComponent)), ["a.tmskin", "b.tmskin"])
    }

    /// A file based on itself is a cycle of one.
    func testASkinBasedOnItselfIsACycle() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "Mine", "based_on": "mine"}"##, "mine.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.first?.message, L("These skins are based on one another: %@.", "mine.tmskin"))
    }

    /// A file of the folder named like a supplied one is simply that skin: there is one folder.
    func testAFileNamedLikeASuppliedOneIsAFileOfTheFolder() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try write(##"{"name": "My own Sorbet"}"##, "sorbet.tmskin", in: folder)
        let found = SkinFile.load(in: folder)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.map(\.id), ["sorbet"])
        XCTAssertEqual(found.skins.first?.name, "My own Sorbet")
    }

    /// A broken file is set aside with what is wrong with it.
    func testABrokenFileIsSetAside() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Skins")
        try "not a skin".write(to: folder.appendingPathComponent("neon.tmskin"), atomically: true, encoding: .utf8)
        let found = SkinFile.load(in: folder)
        XCTAssertTrue(found.skins.isEmpty)
        XCTAssertEqual(found.failures.map(\.url.lastPathComponent), ["neon.tmskin"])
    }

    // MARK: Foundation

    func testSchemaVersion() throws {
        XCTAssertEqual(try parse(##"{"name": "Mine"}"##).schemaVersion, 1)
        let second = try parse(##"{"name": "Mine", "schema_version": 2}"##)
        XCTAssertEqual(second.schemaVersion, 2)
        XCTAssertTrue(second.warnings.isEmpty)
        let newer = try parse(##"{"name": "Mine", "schema_version": 3}"##)
        XCTAssertEqual(newer.schemaVersion, 3)
        XCTAssertEqual(newer.warnings, [L("Written for a newer TuneMender: some of it may not be drawn.")])
        let wrong = message(##"{"name": "Mine", "schema_version": "2"}"##)
        XCTAssertTrue(wrong?.contains("schema_version") == true, wrong ?? "")
    }

    func testNullOnAKnownFieldIsAnError() {
        let top = message(##"{"name": "Mine", "corner": null}"##)
        XCTAssertTrue(top?.contains("corner") == true, top ?? "")
        let nested = message(##"{"name": "Mine", "surfaces": {"panel": {"texture": null}}}"##)
        XCTAssertTrue(nested?.contains("surfaces.panel.texture") == true, nested ?? "")
    }

    func testUnknownFieldsAreWarningsNotErrors() throws {
        let skin = try parse(##"{"name": "Mine", "sparkle": true, "layout": {"mixer": "left", "tilt": 12}}"##)
        XCTAssertEqual(skin.warnings, [L("Not understood, ignored: %@", "layout.tilt, sparkle")])
        let controls = try parse(##"{"name": "Mine", "controls": {"button": {"glow": 2}, "knobs": {}}}"##)
        XCTAssertEqual(controls.warnings, [L("Not understood, ignored: %@", "controls.button.glow, controls.knobs")])
    }

    func testNestedObjectsMergeAlongBasedOnAndArraysReplace() throws {
        let parent = try parse(##"""
        {"name": "Base", "surfaces": {"panel": {"shape": "rectangle", "texture": "carbon", "texture_opacity": 0.2}},
         "controls": {"button": {"style": "flat", "corner": 2},
                      "roles": {"play": {"indicator": "dot"}}}}
        """##, "base")
        let child = try parse(##"""
        {"name": "Mine", "based_on": "base", "backdrop": ["#FFFFFF", "#000000"],
         "surfaces": {"panel": {"texture": "grid"}},
         "controls": {"button": {"corner": 9},
                      "roles": {"play": {"shape": "circle"}}}}
        """##, "mine")
        let merged = child.merged(over: parent)
        let panel = merged.styles.surfaceStyle(.panel)
        XCTAssertEqual(panel.shape?.value, .rectangle)
        XCTAssertEqual(panel.texture?.value, .grid)
        XCTAssertEqual(panel.textureOpacity?.value, 0.2)
        let button = merged.styles.controlStyle(.button, role: .default)
        XCTAssertEqual(button.style?.value, .flat)
        XCTAssertEqual(button.corner?.value, 9)
        let play = merged.styles.controlStyle(.button, role: .play)
        XCTAssertEqual(play.indicator?.value, .dot)
        XCTAssertEqual(play.shape?.value, .circle)
        XCTAssertEqual(merged.backdrop?.map(\.hex), ["#FFFFFF", "#000000"])
    }

    func testTheChildWinsWhateverFormItUsed() throws {
        let parent = try parse(##"{"name": "Base", "controls": {"button": {"style": "flat", "corner": 2}}}"##, "base")
        let child = try parse(##"{"name": "Mine", "based_on": "base", "button_style": "glass", "button_corner": 11}"##, "mine")
        let button = child.merged(over: parent).styles.controlStyle(.button, role: .default)
        XCTAssertEqual(button.style?.value, .glass)
        XCTAssertEqual(button.corner?.value, 11)
        // Within one file the object wins over the version 1 fields.
        let both = try parse(##"""
        {"name": "Mine", "button_style": "glass", "button_corner": 11,
         "controls": {"button": {"style": "outlined", "corner": 4}}}
        """##)
        let inside = both.styles.controlStyle(.button, role: .default)
        XCTAssertEqual(inside.style?.value, .outlined)
        XCTAssertEqual(inside.corner?.value, 4)
    }

    /// A child written in V1 form overrides a parent written in V2 form, and conversely.
    func testV1ChildOverV2ParentAndV2ChildOverV1Parent() throws {
        let v2Parent = try parse(##"""
        {"name": "P", "surfaces": {"panel": {"corner": 9}},
         "controls": {"button": {"style": "flat", "corner": 5}}}
        """##, "p")
        let v1Child = try parse(##"""
        {"name": "C", "based_on": "p", "button_style": "glass", "button_corner": 11, "corner": 17}
        """##, "c")
        let upward = v1Child.merged(over: v2Parent).styles
        XCTAssertEqual(upward.controlStyle(.button, role: .default).style?.value, .glass)
        XCTAssertEqual(upward.controlStyle(.button, role: .default).corner?.value, 11)
        XCTAssertEqual(upward.surfaceStyle(.panel).corner?.value, 17)

        let v1Parent = try parse(##"""
        {"name": "P", "button_style": "flat", "button_corner": 5, "corner": 9}
        """##, "p")
        let v2Child = try parse(##"""
        {"name": "C", "based_on": "p",
         "surfaces": {"panel": {"corner": 17}},
         "controls": {"button": {"style": "glass", "corner": 11}}}
        """##, "c")
        let downward = v2Child.merged(over: v1Parent).styles
        XCTAssertEqual(downward.controlStyle(.button, role: .default).style?.value, .glass)
        XCTAssertEqual(downward.controlStyle(.button, role: .default).corner?.value, 11)
        XCTAssertEqual(downward.surfaceStyle(.panel).corner?.value, 17)
    }

    // MARK: @native

    func testNativeOnAFieldRemovesTheInheritedValue() throws {
        let parent = try parse(##"{"name": "P", "surfaces": {"panel": {"texture": "carbon", "border_width": 2}}}"##, "p")
        let plain = try parse(##"{"name": "P", "surfaces": {"panel": {"border_width": 2}}}"##, "p")
        let child = try parse(##"{"name": "C", "based_on": "p", "surfaces": {"panel": {"texture": "@native"}}}"##, "c")
        let withNative = child.merged(over: parent).styles.surfaceStyle(.panel)
        let withoutOverride = child.merged(over: plain).styles.surfaceStyle(.panel)
        XCTAssertEqual(withNative, withoutOverride)
        XCTAssertNil(withNative.texture)
        XCTAssertEqual(withNative.borderWidth?.value, 2)
    }

    func testNativeOnAStateRemovesIt() throws {
        let parent = try parse(##"""
        {"name": "P", "controls": {"button": {"states": {
          "normal": {"fill": "#000000"}, "active": {"fill": "#FF0000"},
          "pressed": {"opacity": 0.5}}}}}
        """##, "p")
        let child = try parse(##"{"name": "C", "based_on": "p", "controls": {"button": {"states": {"active": "@native"}}}}"##, "c")
        let states = try XCTUnwrap(child.merged(over: parent).styles.controlStyle(.button).states?.value)
        XCTAssertNil(states.active)
        XCTAssertNotNil(states.normal)
        XCTAssertNotNil(states.pressed)
    }

    func testNativeOnARoleRemovesIt() throws {
        let parent = try parse(##"""
        {"name": "P", "controls": {"button": {"style": "flat"},
         "roles": {"play": {"corner": 9}, "cue": {"corner": 5}}}}
        """##, "p")
        let child = try parse(##"{"name": "C", "based_on": "p", "controls": {"roles": {"play": "@native"}}}"##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertNil(styles.controlStyle(.button, role: .play).corner)
        XCTAssertEqual(styles.controlStyle(.button, role: .cue).corner?.value, 5)
        XCTAssertEqual(styles.controlStyle(.button, role: .default).style?.value, .flat)
    }

    func testNativeOnAZoneRemovesIt() throws {
        let parent = try parse(##"""
        {"name": "P", "zones": {"deck": {"surfaces": {"panel": {"texture": "carbon", "border_width": 2}}}}}
        """##, "p")
        let child = try parse(##"{"name": "C", "based_on": "p", "zones": {"deck": "@native"}}"##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertTrue(styles.zones?.value?.isEmpty ?? true)
        XCTAssertTrue(styles.surfaceStyle(.panel, zone: .deck).isEmpty)
    }

    func testNativeOnAWholeFamilyRemovesIt() throws {
        let parent = try parse(##"""
        {"name": "P", "controls": {"button": {"style": "flat"},
         "roles": {"play": {"corner": 4}}}}
        """##, "p")
        let child = try parse(##"{"name": "C", "based_on": "p", "controls": {"button": "@native"}}"##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertTrue(styles.controlStyle(.button, role: .default).isEmpty)
        XCTAssertEqual(styles.controlStyle(.button, role: .play).corner?.value, 4)
    }

    func testNativeIsRefusedInV1Fields() {
        for text in [##"{"name": "Mine", "deck_a": "@native"}"##,
                     ##"{"name": "Mine", "corner": "@native"}"##,
                     ##"{"name": "Mine", "button_style": "@native"}"##,
                     ##"{"name": "Mine", "button_corner": "@native"}"##] {
            let error = message(text)
            XCTAssertNotNil(error, text)
            XCTAssertTrue(error?.contains("@native") == true || error?.contains("corner") == true || error?.contains("button") == true,
                          error ?? "")
        }
    }

    // MARK: Priorities of the cascade

    func testFamilyBeforeRole() throws {
        let skin = try parse(##"{"name": "M", "controls": {"button": {"corner": 2}, "roles": {"play": {"corner": 9}}}}"##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .default).corner?.value, 2)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .play).corner?.value, 9)
    }

    func testRoleBeforeZoneFamily() throws {
        let skin = try parse(##"""
        {"name": "M", "controls": {"roles": {"play": {"corner": 9}}},
         "zones": {"deck": {"controls": {"button": {"corner": 4}}}}}
        """##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .play, zone: .deck).corner?.value, 4)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .cue, zone: .deck).corner?.value, 4)
    }

    func testZoneFamilyBeforeZoneRole() throws {
        let skin = try parse(##"""
        {"name": "M", "zones": {"deck": {"controls": {
          "button": {"corner": 4}, "roles": {"play": {"corner": 11}}}}}}
        """##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .play, zone: .deck).corner?.value, 11)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .cue, zone: .deck).corner?.value, 4)
    }

    func testDeckBeforeDeckA() throws {
        let skin = try parse(##"""
        {"name": "M", "zones": {
          "deck": {"controls": {"button": {"corner": 4}}},
          "deck_a": {"controls": {"button": {"corner": 6}}}}}
        """##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .default, zone: .deck_a).corner?.value, 6)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .default, zone: .deck_b).corner?.value, 4)
    }

    func testAPlayOverrideDoesNotChangeCue() throws {
        let skin = try parse(##"{"name": "M", "controls": {"roles": {"play": {"corner": 9}}}}"##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .play).corner?.value, 9)
        XCTAssertNil(skin.styles.controlStyle(.button, role: .cue).corner)
    }

    func testADeckAOverrideDoesNotChangeDeckB() throws {
        let skin = try parse(##"""
        {"name": "M", "zones": {"deck_a": {"controls": {"button": {"corner": 6}}}}}
        """##)
        XCTAssertEqual(skin.styles.controlStyle(.button, role: .default, zone: .deck_a).corner?.value, 6)
        XCTAssertNil(skin.styles.controlStyle(.button, role: .default, zone: .deck_b).corner)
    }

    func testStatesMergeStateByStateThenFieldByField() throws {
        let skin = try parse(##"""
        {"name": "M",
         "controls": {"button": {"states": {
           "active": {"fill": "#FF0000", "glow": 0.5},
           "pressed": {"opacity": 0.4}}}},
         "zones": {"deck": {"controls": {"button": {"states": {
           "active": {"glow": 0.2}}}}}}}
        """##)
        let states = try XCTUnwrap(skin.styles.controlStyle(.button, zone: .deck).states?.value)
        XCTAssertEqual(try XCTUnwrap(states.active?.fill?.value), SkinFill.paint(.colour(SkinColor(hex: "#FF0000")!)))
        XCTAssertEqual(states.active?.glow?.value, 0.2)
        XCTAssertEqual(states.pressed?.opacity?.value, 0.4)
    }

    // MARK: Tokens in context

    func testNativePaletteTokensInContext() {
        let a = SkinColor.rgb(0.1, 0.2, 0.3)
        let b = SkinColor.rgb(0.4, 0.5, 0.6)
        let accent = SkinColor.rgb(0.7, 0.8, 0.9)
        let shades = SkinColor.grey(0.5)
        let base = SkinPalette(deckA: a, deckB: b, accent: accent, text: shades, dim: shades,
                               screenText: shades, deck: a)
        XCTAssertEqual(base.colour(.token("@deck")), a)
        XCTAssertEqual(base.colour(.token("@deck_a")), a)
        XCTAssertEqual(base.colour(.token("@deck_b")), b)
        let deckB = SkinPalette(deckA: a, deckB: b, accent: accent, text: shades, dim: shades,
                                screenText: shades, deck: b)
        XCTAssertEqual(deckB.colour(.token("@deck")), b)
        let mixer = SkinPalette(deckA: a, deckB: b, accent: accent, text: shades, dim: shades,
                                screenText: shades)
        XCTAssertEqual(mixer.colour(.token("@deck")), accent)
        let tinted = SkinPalette(deckA: a, deckB: b, accent: accent, text: shades, dim: shades,
                                 screenText: shades, deck: a, tint: b)
        XCTAssertEqual(tinted.colour(.token("@deck")), b)
    }

    // MARK: Texture cache

    func testTextureCacheRendersOneTilePerKeyAndByteSize() {
        let cache = TextureTileCache<String, Int>()
        var made = 0
        func tile() -> Int? {
            return cache.value(for: "a") {
                made += 1
                return (made, 10)
            }
        }
        XCTAssertEqual(tile(), 1)
        XCTAssertEqual(tile(), 1)
        XCTAssertEqual(made, 1)
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.byteCount, 10)
    }

    func testTextureCacheEvictsTheOldestTile() {
        let cache = TextureTileCache<String, Int>()
        for index in 0..<33 { cache.insert(index, bytes: 1, for: "k\(index)") }
        XCTAssertEqual(cache.count, 32)
        XCTAssertNil(cache.value(for: "k0"))
        XCTAssertEqual(cache.value(for: "k32"), 32)
    }

    func testTextureCacheKeepsTheRecentlyUsedTile() {
        let cache = TextureTileCache<String, Int>()
        for index in 0..<32 { cache.insert(index, bytes: 1, for: "k\(index)") }
        _ = cache.value(for: "k0")            // k0 is now the most recently used
        cache.insert(32, bytes: 1, for: "k32") // 33 tiles: the least recent (k1) goes
        XCTAssertNotNil(cache.value(for: "k0"))
        XCTAssertNil(cache.value(for: "k1"))
    }

    func testTextureCacheHoldsSixteenMebibytesAtBackingScaleTwo() {
        let cache = TextureTileCache<Int, Int>()
        // A 512×512 pt tile at backing scale 2: 4096 bytes per row over 1024 rows = 4 MiB.
        let tileBytes = (512 * 2 * 4) * (512 * 2)
        for index in 0..<5 { cache.insert(index, bytes: tileBytes, for: index) }
        XCTAssertLessThanOrEqual(cache.byteCount, 16 << 20)
        XCTAssertEqual(cache.count, 4)
        XCTAssertEqual(cache.byteCount, 16 << 20)
    }

    // MARK: Every field has a visible effect

    func testEveryFieldOfSectionSixHasAVisibleEffect() throws {
        let surfaces: [(String, String)] = [
            ("fill", "[\"#FF0000\", \"#00FF00\"]"), ("corner", "7"), ("shape", "\"rectangle\""),
            ("chamfer", "9"), ("border_width", "2"), ("border_color", "\"@accent\""),
            ("inner_border_width", "2"), ("inner_border_color", "\"@text\""), ("relief", "0.5"),
            ("shadow", "\"hard\""), ("texture", "\"grain\""), ("texture_opacity", "0.2"),
            ("texture_scale", "2"), ("texture_color", "\"@dim\""), ("texture_angle", "45"),
        ]
        for (field, value) in surfaces {
            let skin = try parse("{\"name\": \"Mine\", \"surfaces\": {\"panel\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.surfaceStyle(.panel), SurfaceStyle(), field)
        }
        let buttons: [(String, String)] = [
            ("style", "\"flat\""), ("shape", "\"rectangle\""), ("chamfer", "9"), ("corner", "7"),
            ("border_width", "2"), ("indicator", "\"dot\""), ("indicator_color", "\"@accent\""),
            ("icon_scale", "1.2"),
        ]
        for (field, value) in buttons {
            let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"button\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.controlStyle(.button), ControlStyle(), field)
        }
        let states: [(String, String)] = [
            ("fill", "[\"#FF0000\", \"#00FF00\"]"), ("text", "\"@text\""),
            ("border", "\"@accent\""), ("glow", "0.5"), ("opacity", "0.5"),
        ]
        for (field, value) in states {
            for name in ["normal", "active"] {
                let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"button\": {\"states\": {\"\(name)\": {\"\(field)\": \(value)}}}}}")
                XCTAssertNotEqual(skin.styles.controlStyle(.button), ControlStyle(), "\(name).\(field)")
            }
        }
    }

    func testTheResolutionCascade() throws {
        let skin = try parse(##"""
        {"name": "Mine",
         "surfaces": {"panel": {"texture": "carbon"}},
         "controls": {"button": {"style": "raised", "corner": 3},
                      "roles": {"play": {"style": "glass", "indicator": "dot"}}},
         "zones": {"deck": {"surfaces": {"panel": {"shape": "rectangle"}},
                            "controls": {"button": {"shape": "rectangle"},
                                         "roles": {"play": {"indicator": "stripe"}}}},
                   "deck_a": {"surfaces": {"panel": {"border_width": 2}},
                              "controls": {"button": {"shape": "capsule"},
                                           "roles": {"play": {"corner": 12}}}}}}
        """##)
        let global = skin.styles.controlStyle(.button, role: .play)
        XCTAssertEqual(global.style?.value, .glass)
        XCTAssertEqual(global.indicator?.value, .dot)
        XCTAssertEqual(global.corner?.value, 3)
        XCTAssertNil(global.shape)
        let deck = skin.styles.controlStyle(.button, role: .play, zone: .deck)
        XCTAssertEqual(deck.shape?.value, .rectangle)
        XCTAssertEqual(deck.indicator?.value, .stripe)
        let deckA = skin.styles.controlStyle(.button, role: .play, zone: .deck_a)
        XCTAssertEqual(deckA.shape?.value, .capsule)
        XCTAssertEqual(deckA.indicator?.value, .stripe)
        XCTAssertEqual(deckA.corner?.value, 12)
        XCTAssertEqual(deckA.style?.value, .glass)
        let deckB = skin.styles.controlStyle(.button, role: .play, zone: .deck_b)
        XCTAssertEqual(deckB.shape?.value, .rectangle)
        XCTAssertEqual(deckB.indicator?.value, .stripe)
        XCTAssertEqual(deckB.corner?.value, 3)
        XCTAssertEqual(skin.styles.surfaceStyle(.panel, zone: .deck).shape?.value, .rectangle)
        XCTAssertEqual(skin.styles.surfaceStyle(.panel, zone: .deck_a).shape?.value, .rectangle)
        XCTAssertEqual(skin.styles.surfaceStyle(.panel, zone: .deck_a).borderWidth?.value, 2)
        XCTAssertNil(skin.styles.surfaceStyle(.panel, zone: .deck_b).borderWidth)
        XCTAssertNil(skin.styles.surfaceStyle(.panel, zone: .mixer).shape)
    }

    func testEverySurfaceField() throws {
        let skin = try parse(##"""
        {"name": "Mine",
         "surfaces": {
           "panel": {"fill": ["#FF0000", "@accent"], "corner": 12, "shape": "chamfered",
                     "chamfer": 12, "border_width": 0, "border_color": "@accent",
                     "inner_border_width": 2, "inner_border_color": "#112233",
                     "relief": 1, "shadow": "hard", "texture": "carbon",
                     "texture_opacity": 0.25, "texture_scale": 0.5,
                     "texture_color": "@screen_text", "texture_angle": 45},
           "screen": {"shape": "rectangle", "shadow": "none", "texture": "scanlines"}}}
        """##)
        let panel = try XCTUnwrap(skin.styles.surfaces?.value?[.panel]?.value)
        XCTAssertEqual(try XCTUnwrap(panel.fill?.value),
                       SkinFill.gradient(.colour(SkinColor(hex: "#FF0000")!), .token("@accent")))
        XCTAssertEqual(panel.corner?.value, 12)
        XCTAssertEqual(panel.shape?.value, .chamfered)
        XCTAssertEqual(panel.chamfer?.value, 12)
        XCTAssertEqual(panel.borderWidth?.value, 0)
        XCTAssertEqual(panel.borderColor?.value, SkinPaint.token("@accent"))
        XCTAssertEqual(panel.innerBorderWidth?.value, 2)
        XCTAssertEqual(panel.innerBorderColor?.value, SkinPaint.colour(SkinColor(hex: "#112233")!))
        XCTAssertEqual(panel.relief?.value, 1)
        XCTAssertEqual(panel.shadow?.value, .hard)
        XCTAssertEqual(panel.texture?.value, .carbon)
        XCTAssertEqual(panel.textureOpacity?.value, 0.25)
        XCTAssertEqual(panel.textureScale?.value, 0.5)
        XCTAssertEqual(panel.textureColor?.value, SkinPaint.token("@screen_text"))
        XCTAssertEqual(panel.textureAngle?.value, 45)
        let screen = try XCTUnwrap(skin.styles.surfaces?.value?[.screen]?.value)
        XCTAssertEqual(screen.shape?.value, .rectangle)
        XCTAssertEqual(screen.shadow?.value, SurfaceShadow.none)
        XCTAssertEqual(screen.texture?.value, .scanlines)
    }

    func testSurfaceFieldsOutOfRangeOrUnknownNameTheirPath() {
        let cases: [(String, String)] = [
            (##"{"name": "Mine", "surfaces": {"panel": {"chamfer": 13}}}"##, "surfaces.panel.chamfer"),
            (##"{"name": "Mine", "surfaces": {"panel": {"border_width": 4}}}"##, "surfaces.panel.border_width"),
            (##"{"name": "Mine", "surfaces": {"panel": {"inner_border_width": 3}}}"##, "surfaces.panel.inner_border_width"),
            (##"{"name": "Mine", "surfaces": {"panel": {"relief": 2}}}"##, "surfaces.panel.relief"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_opacity": 0.3}}}"##, "surfaces.panel.texture_opacity"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_scale": 4}}}"##, "surfaces.panel.texture_scale"),
            (##"{"name": "Mine", "surfaces": {"panel": {"shape": "hexagon"}}}"##, "surfaces.panel.shape"),
            (##"{"name": "Mine", "surfaces": {"panel": {"shadow": "glow"}}}"##, "surfaces.panel.shadow"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture": "dots"}}}"##, "surfaces.panel.texture"),
            (##"{"name": "Mine", "surfaces": {"panel": {"chamfer": "twelve"}}}"##, "surfaces.panel.chamfer"),
            (##"{"name": "Mine", "surfaces": {"panel": {"shape": 3}}}"##, "surfaces.panel.shape"),
            (##"{"name": "Mine", "surfaces": {"panel": {"border_color": 4}}}"##, "surfaces.panel.border_color"),
            (##"{"name": "Mine", "surfaces": {"panel": {"relief": "much"}}}"##, "surfaces.panel.relief"),
            (##"{"name": "Mine", "surfaces": {"panel": {"shadow": 2}}}"##, "surfaces.panel.shadow"),
            (##"{"name": "Mine", "surfaces": {"panel": {"border_width": "wide"}}}"##, "surfaces.panel.border_width"),
            (##"{"name": "Mine", "surfaces": {"panel": {"inner_border_width": "two"}}}"##, "surfaces.panel.inner_border_width"),
            (##"{"name": "Mine", "surfaces": {"panel": {"inner_border_color": 5}}}"##, "surfaces.panel.inner_border_color"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture": 2}}}"##, "surfaces.panel.texture"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_opacity": "much"}}}"##, "surfaces.panel.texture_opacity"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_scale": true}}}"##, "surfaces.panel.texture_scale"),
            (##"{"name": "Mine", "surfaces": {"panel": {"corner": 29}}}"##, "surfaces.panel.corner"),
            (##"{"name": "Mine", "surfaces": {"panel": {"corner": "many"}}}"##, "surfaces.panel.corner"),
            (##"{"name": "Mine", "surfaces": {"panel": {"fill": ["#FF0000"]}}}"##, "surfaces.panel.fill"),
            (##"{"name": "Mine", "surfaces": {"panel": {"fill": ["#FF0000", "#00FF00", "#0000FF"]}}}"##, "surfaces.panel.fill"),
            (##"{"name": "Mine", "surfaces": {"panel": {"fill": 3}}}"##, "surfaces.panel.fill"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_color": "@brand"}}}"##, "surfaces.panel.texture_color"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_angle": 360}}}"##, "surfaces.panel.texture_angle"),
            (##"{"name": "Mine", "surfaces": {"panel": {"texture_angle": "tilted"}}}"##, "surfaces.panel.texture_angle"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    func testEveryButtonField() throws {
        let skin = try parse(##"""
        {"name": "Mine",
         "controls": {"button": {"style": "bevel", "shape": "circle", "chamfer": 12,
                                  "corner": 16, "border_width": 3, "indicator": "corner",
                                  "indicator_color": "@deck", "icon_scale": 1.25,
                                  "states": {
                                    "normal": {"fill": ["#000000", "#111111"], "text": "@dim",
                                                "border": "@text", "glow": 0, "opacity": 0.9},
                                    "active": {"fill": "#FF0000", "text": "@text",
                                                "border": "@accent", "glow": 1, "opacity": 0.5}}}}}
        """##)
        let button = try XCTUnwrap(skin.styles.controls?.value?.families[.button]?.value)
        XCTAssertEqual(button.style?.value, .bevel)
        XCTAssertEqual(button.shape?.value, .circle)
        XCTAssertEqual(button.chamfer?.value, 12)
        XCTAssertEqual(button.corner?.value, 16)
        XCTAssertEqual(button.borderWidth?.value, 3)
        XCTAssertEqual(button.indicator?.value, .corner)
        XCTAssertEqual(button.indicatorColor?.value, SkinPaint.token("@deck"))
        XCTAssertEqual(button.iconScale?.value, 1.25)
        let states = try XCTUnwrap(button.states?.value)
        XCTAssertEqual(try XCTUnwrap(states.normal?.fill?.value),
                       SkinFill.gradient(.colour(SkinColor(hex: "#000000")!),
                                         .colour(SkinColor(hex: "#111111")!)))
        XCTAssertEqual(states.normal?.text?.value, SkinPaint.token("@dim"))
        XCTAssertEqual(states.normal?.border?.value, SkinPaint.token("@text"))
        XCTAssertEqual(states.normal?.glow?.value, 0)
        XCTAssertEqual(states.normal?.opacity?.value, 0.9)
        XCTAssertEqual(try XCTUnwrap(states.active?.fill?.value), SkinFill.paint(.colour(SkinColor(hex: "#FF0000")!)))
        XCTAssertEqual(states.active?.text?.value, SkinPaint.token("@text"))
        XCTAssertEqual(states.active?.border?.value, SkinPaint.token("@accent"))
        XCTAssertEqual(states.active?.glow?.value, 1)
        XCTAssertEqual(states.active?.opacity?.value, 0.5)
    }

    func testButtonFieldsOutOfRangeOrUnknownNameTheirPath() {
        let cases: [(String, String)] = [
            (##"{"name": "Mine", "controls": {"button": {"chamfer": 13}}}"##, "controls.button.chamfer"),
            (##"{"name": "Mine", "controls": {"button": {"corner": 17}}}"##, "controls.button.corner"),
            (##"{"name": "Mine", "controls": {"button": {"border_width": 4}}}"##, "controls.button.border_width"),
            (##"{"name": "Mine", "controls": {"button": {"icon_scale": 0.5}}}"##, "controls.button.icon_scale"),
            (##"{"name": "Mine", "controls": {"button": {"shape": "star"}}}"##, "controls.button.shape"),
            (##"{"name": "Mine", "controls": {"button": {"indicator": "ring"}}}"##, "controls.button.indicator"),
            (##"{"name": "Mine", "controls": {"button": {"icon_scale": "big"}}}"##, "controls.button.icon_scale"),
            (##"{"name": "Mine", "controls": {"roles": {"play": {"states": {"active": {"glow": 2}}}}}}"##, "controls.roles.play.states.active.glow"),
            (##"{"name": "Mine", "controls": {"roles": {"play": {"states": {"active": {"opacity": -1}}}}}}"##, "controls.roles.play.states.active.opacity"),
            (##"{"name": "Mine", "controls": {"button": {"style": 3}}}"##, "controls.button.style"),
            (##"{"name": "Mine", "controls": {"button": {"indicator": 3}}}"##, "controls.button.indicator"),
            (##"{"name": "Mine", "controls": {"button": {"states": "on"}}}"##, "controls.button.states"),
            (##"{"name": "Mine", "controls": {"button": {"states": {"active": {"fill": 3}}}}}"##, "controls.button.states.active.fill"),
            (##"{"name": "Mine", "controls": {"button": {"indicator_color": true}}}"##, "controls.button.indicator_color"),
            (##"{"name": "Mine", "controls": {"button": {"shape": true}}}"##, "controls.button.shape"),
            (##"{"name": "Mine", "controls": {"button": {"chamfer": "six"}}}"##, "controls.button.chamfer"),
            (##"{"name": "Mine", "controls": {"button": {"corner": "ten"}}}"##, "controls.button.corner"),
            (##"{"name": "Mine", "controls": {"button": {"border_width": "wide"}}}"##, "controls.button.border_width"),
            (##"{"name": "Mine", "controls": {"button": {"states": {"active": {"text": 3}}}}}"##, "controls.button.states.active.text"),
            (##"{"name": "Mine", "controls": {"button": {"states": {"active": {"border": 3}}}}}"##, "controls.button.states.active.border"),
            (##"{"name": "Mine", "controls": {"button": {"states": {"active": {"glow": "hot"}}}}}"##, "controls.button.states.active.glow"),
            (##"{"name": "Mine", "controls": {"button": {"states": {"active": {"opacity": "half"}}}}}"##, "controls.button.states.active.opacity"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    // MARK: The families of lot 2

    func testEveryKnobField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"knob": {
          "style": "segmented", "ticks": 12, "tick_length": 4, "tick_color": "@dim",
          "indicator": "arc", "mark_color": "@text", "mark_width": 2.5,
          "body_fill": ["#112233", "#445566"], "track_color": "@accent",
          "value_color": "@deck", "arc_width": 5, "center_mark": true}}}
        """##)
        let knob = skin.styles.knobStyle()
        XCTAssertEqual(knob.knobStyle?.value, .segmented)
        XCTAssertEqual(knob.ticks?.value, 12)
        XCTAssertEqual(knob.tickLength?.value, 4)
        XCTAssertEqual(knob.tickColor?.value, SkinPaint.token("@dim"))
        XCTAssertEqual(knob.knobIndicator?.value, .arc)
        XCTAssertEqual(knob.markColor?.value, SkinPaint.token("@text"))
        XCTAssertEqual(knob.markWidth?.value, 2.5)
        XCTAssertEqual(try XCTUnwrap(knob.bodyFill?.value),
                       SkinFill.gradient(.colour(SkinColor(hex: "#112233")!),
                                         .colour(SkinColor(hex: "#445566")!)))
        XCTAssertEqual(knob.trackColor?.value, SkinPaint.token("@accent"))
        XCTAssertEqual(knob.valueColor?.value, SkinPaint.token("@deck"))
        XCTAssertEqual(knob.arcWidth?.value, 5)
        XCTAssertEqual(knob.centerMark?.value, true)
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testEveryFaderField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"fader": {
          "style": "segmented", "cap_shape": "chamfered",
          "cap_fill": ["#112233", "#445566"], "cap_mark": "double",
          "track_width": 9, "track_color": "@dim", "value_color": "@accent",
          "segments": 24, "segment_gap": 2, "center_mark": true}}}
        """##)
        let fader = skin.styles.faderStyle()
        XCTAssertEqual(fader.faderStyle?.value, .segmented)
        XCTAssertEqual(fader.capShape?.value, .chamfered)
        XCTAssertEqual(try XCTUnwrap(fader.capFill?.value),
                       SkinFill.gradient(.colour(SkinColor(hex: "#112233")!),
                                         .colour(SkinColor(hex: "#445566")!)))
        XCTAssertEqual(fader.capMark?.value, FaderCapMark.double)
        XCTAssertEqual(fader.trackWidth?.value, 9)
        XCTAssertEqual(fader.trackColor?.value, SkinPaint.token("@dim"))
        XCTAssertEqual(fader.valueColor?.value, SkinPaint.token("@accent"))
        XCTAssertEqual(fader.faderSegments?.value, 24)
        XCTAssertEqual(fader.segmentGap?.value, 2)
        XCTAssertEqual(fader.centerMark?.value, true)
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testEveryPlatterField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"platter": {
          "style": "mechanical", "rim_width": 12, "rim_fill": "@accent",
          "rim_ticks": 48, "disc_fill": ["#112233", "#445566"],
          "groove_color": "@dim", "groove_count": 20, "marker": "triangle",
          "marker_color": "@text", "marker_size": 6, "center": "label",
          "center_fraction": 0.5}}}
        """##)
        let platter = skin.styles.platterStyle()
        XCTAssertEqual(platter.platterStyle?.value, .mechanical)
        XCTAssertEqual(platter.rimWidth?.value, 12)
        XCTAssertEqual(platter.rimFill?.value, SkinFill.paint(.token("@accent")))
        XCTAssertEqual(platter.rimTicks?.value, 48)
        XCTAssertEqual(try XCTUnwrap(platter.discFill?.value),
                       SkinFill.gradient(.colour(SkinColor(hex: "#112233")!),
                                         .colour(SkinColor(hex: "#445566")!)))
        XCTAssertEqual(platter.grooveColor?.value, SkinPaint.token("@dim"))
        XCTAssertEqual(platter.grooveCount?.value, 20)
        XCTAssertEqual(platter.marker?.value, .triangle)
        XCTAssertEqual(platter.markerColor?.value, SkinPaint.token("@text"))
        XCTAssertEqual(platter.markerSize?.value, 6)
        XCTAssertEqual(platter.center?.value, .label)
        XCTAssertEqual(platter.centerFraction?.value, 0.5)
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testEveryMeterField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"meter": {
          "style": "analog", "segments": 24, "segment_gap": 3,
          "low_color": "@accent", "mid_color": "@text", "high_color": "@deck_b",
          "off_color": "@dim", "peak_hold": false, "peak_color": "@screen_text",
          "needle_color": "@text", "needle_width": 2.5}}}
        """##)
        let meter = skin.styles.meterStyle()
        XCTAssertEqual(meter.meterStyle?.value, MeterStyle.analog)
        XCTAssertEqual(meter.meterSegments?.value, 24)
        XCTAssertEqual(meter.segmentGap?.value, 3)
        XCTAssertEqual(meter.lowColor?.value, SkinPaint.token("@accent"))
        XCTAssertEqual(meter.midColor?.value, SkinPaint.token("@text"))
        XCTAssertEqual(meter.highColor?.value, SkinPaint.token("@deck_b"))
        XCTAssertEqual(meter.offColor?.value, SkinPaint.token("@dim"))
        XCTAssertEqual(meter.peakHold?.value, false)
        XCTAssertEqual(meter.peakColor?.value, SkinPaint.token("@screen_text"))
        XCTAssertEqual(meter.needleColor?.value, SkinPaint.token("@text"))
        XCTAssertEqual(meter.needleWidth?.value, 2.5)
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testTheFourNewFamiliesNameTheirFieldWhenOutOfRangeOrOfTheWrongKind() {
        let cases: [(String, String)] = [
            (##"{"name": "M", "controls": {"knob": {"ticks": 25}}}"##, "controls.knob.ticks"),
            (##"{"name": "M", "controls": {"knob": {"tick_length": 7}}}"##, "controls.knob.tick_length"),
            (##"{"name": "M", "controls": {"knob": {"mark_width": 5}}}"##, "controls.knob.mark_width"),
            (##"{"name": "M", "controls": {"knob": {"arc_width": 7}}}"##, "controls.knob.arc_width"),
            (##"{"name": "M", "controls": {"knob": {"indicator": "stripe"}}}"##, "controls.knob.indicator"),
            (##"{"name": "M", "controls": {"knob": {"style": "glass"}}}"##, "controls.knob.style"),
            (##"{"name": "M", "controls": {"knob": {"center_mark": "yes"}}}"##, "controls.knob.center_mark"),
            (##"{"name": "M", "controls": {"knob": {"tick_color": 3}}}"##, "controls.knob.tick_color"),
            (##"{"name": "M", "controls": {"knob": {"body_fill": ["#000000"]}}}"##, "controls.knob.body_fill"),
            (##"{"name": "M", "controls": {"knob": {"ticks": "many"}}}"##, "controls.knob.ticks"),
            (##"{"name": "M", "controls": {"fader": {"track_width": 13}}}"##, "controls.fader.track_width"),
            (##"{"name": "M", "controls": {"fader": {"segments": 41}}}"##, "controls.fader.segments"),
            (##"{"name": "M", "controls": {"fader": {"segments": 3}}}"##, "controls.fader.segments"),
            (##"{"name": "M", "controls": {"fader": {"segment_gap": 4}}}"##, "controls.fader.segment_gap"),
            (##"{"name": "M", "controls": {"fader": {"cap_shape": "circle"}}}"##, "controls.fader.cap_shape"),
            (##"{"name": "M", "controls": {"fader": {"cap_mark": "dot"}}}"##, "controls.fader.cap_mark"),
            (##"{"name": "M", "controls": {"fader": {"cap_fill": 3}}}"##, "controls.fader.cap_fill"),
            (##"{"name": "M", "controls": {"fader": {"value_color": "@brand"}}}"##, "controls.fader.value_color"),
            (##"{"name": "M", "controls": {"fader": {"style": "record"}}}"##, "controls.fader.style"),
            (##"{"name": "M", "controls": {"platter": {"rim_width": 19}}}"##, "controls.platter.rim_width"),
            (##"{"name": "M", "controls": {"platter": {"rim_ticks": 73}}}"##, "controls.platter.rim_ticks"),
            (##"{"name": "M", "controls": {"platter": {"groove_count": 33}}}"##, "controls.platter.groove_count"),
            (##"{"name": "M", "controls": {"platter": {"marker": "cross"}}}"##, "controls.platter.marker"),
            (##"{"name": "M", "controls": {"platter": {"marker_size": 11}}}"##, "controls.platter.marker_size"),
            (##"{"name": "M", "controls": {"platter": {"center": "cover"}}}"##, "controls.platter.center"),
            (##"{"name": "M", "controls": {"platter": {"center_fraction": 0.7}}}"##, "controls.platter.center_fraction"),
            (##"{"name": "M", "controls": {"platter": {"rim_fill": ["#000000"]}}}"##, "controls.platter.rim_fill"),
            (##"{"name": "M", "controls": {"meter": {"segments": 49}}}"##, "controls.meter.segments"),
            (##"{"name": "M", "controls": {"meter": {"segments": 7}}}"##, "controls.meter.segments"),
            (##"{"name": "M", "controls": {"meter": {"needle_width": 4}}}"##, "controls.meter.needle_width"),
            (##"{"name": "M", "controls": {"meter": {"peak_hold": "yes"}}}"##, "controls.meter.peak_hold"),
            (##"{"name": "M", "controls": {"meter": {"low_color": 3}}}"##, "controls.meter.low_color"),
            (##"{"name": "M", "controls": {"meter": {"style": "leds"}}}"##, "controls.meter.style"),
            (##"{"name": "M", "controls": {"roles": {"gain": {"ticks": 25}}}}"##, "controls.roles.gain.ticks"),
            (##"{"name": "M", "controls": {"roles": {"gain": {"segments": 49}}}}"##, "controls.roles.gain.segments"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    func testTheNewFamiliesCascade() throws {
        let skin = try parse(##"""
        {"name": "M",
         "controls": {"knob": {"ticks": 8, "mark_width": 2},
                      "roles": {"gain": {"ticks": 12}}},
         "zones": {
           "deck": {"controls": {"knob": {"ticks": 16},
                                 "roles": {"gain": {"mark_width": 3}}}},
           "deck_a": {"controls": {"knob": {"ticks": 20},
                                   "roles": {"gain": {"ticks": 22}}}}}}
        """##)
        XCTAssertEqual(skin.styles.controlStyle(.knob).ticks?.value, 8)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain").ticks?.value, 12)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain", zone: .deck).ticks?.value, 16)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain", zone: .deck).markWidth?.value, 3)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain", zone: .deck_a).ticks?.value, 22)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain", zone: .deck_a).markWidth?.value, 3)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain", zone: .deck_b).ticks?.value, 16)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "eq_low", zone: .deck).ticks?.value, 16)
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "eq_low", zone: .deck).markWidth?.value, 2)
    }

    func testAgainRoleDoesNotStyleEqLowAndAKnobRoleDoesNotStyleAButton() throws {
        let skin = try parse(##"""
        {"name": "M",
         "controls": {"roles": {"gain": {"ticks": 12, "corner": 9}}}}
        """##)
        // `gain` is a knob role: the family reads it, the others do not.
        XCTAssertEqual(skin.styles.controlStyle(.knob, role: "gain").ticks?.value, 12)
        XCTAssertNil(skin.styles.controlStyle(.knob, role: "eq_low").ticks)
        XCTAssertNil(skin.styles.controlStyle(.button, role: .default).corner)
        XCTAssertNil(skin.styles.controlStyle(.button, role: "play").corner)
    }

    func testAnUnknownRoleNameIsAWarning() throws {
        let skin = try parse(##"""
        {"name": "M", "controls": {"roles": {"sparkle": {"ticks": 3}}}}
        """##)
        XCTAssertEqual(skin.warnings, [L("Not understood, ignored: %@", "controls.roles.sparkle")])
    }

    func testTheV1AndV2FormsOfTheThreeStylesAreOneProperty() throws {
        let parent = try parse(##"""
        {"name": "P", "controls": {"knob": {"style": "segmented"},
                                   "fader": {"style": "bar"},
                                   "platter": {"style": "flat"}}}
        """##, "p")
        let child = try parse(##"""
        {"name": "C", "based_on": "p", "knob_style": "ring",
         "fader_style": "cap", "platter_style": "record"}
        """##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertEqual(styles.knobStyle().knobStyle?.value, .ring)
        XCTAssertEqual(styles.faderStyle().faderStyle?.value, .cap)
        XCTAssertEqual(styles.platterStyle().platterStyle?.value, .record)
        // Within one file the version 2 form wins.
        let both = try parse(##"""
        {"name": "M", "knob_style": "ring", "fader_style": "bar", "platter_style": "flat",
         "controls": {"knob": {"style": "vintage"}, "fader": {"style": "segmented"},
                      "platter": {"style": "jog"}}}
        """##)
        XCTAssertEqual(both.styles.knobStyle().knobStyle?.value, .vintage)
        XCTAssertEqual(both.styles.faderStyle().faderStyle?.value, .segmented)
        XCTAssertEqual(both.styles.platterStyle().platterStyle?.value, .jog)
        // And a version 2 child over a version 1 parent.
        let v1Parent = try parse(##"""
        {"name": "P", "knob_style": "ring", "fader_style": "bar", "platter_style": "flat"}
        """##, "p")
        let v2Child = try parse(##"""
        {"name": "C", "based_on": "p",
         "controls": {"knob": {"style": "pointer"}, "fader": {"style": "segmented"},
                      "platter": {"style": "mechanical"}}}
        """##, "c")
        let downward = v2Child.merged(over: v1Parent).styles
        XCTAssertEqual(downward.knobStyle().knobStyle?.value, .pointer)
        XCTAssertEqual(downward.faderStyle().faderStyle?.value, .segmented)
        XCTAssertEqual(downward.platterStyle().platterStyle?.value, .mechanical)
    }

    func testNativeOnAKnobFieldTheMeterObjectAndAKnobRole() throws {
        let parent = try parse(##"""
        {"name": "P",
         "controls": {"knob": {"ticks": 12},
                      "meter": {"style": "analog"},
                      "roles": {"gain": {"ticks": 10}}}}
        """##, "p")
        let child = try parse(##"""
        {"name": "C", "based_on": "p", "controls": {
          "knob": {"ticks": "@native"}, "meter": "@native",
          "roles": {"gain": {"ticks": "@native"}}}}
        """##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertNil(styles.controlStyle(.knob).ticks)
        XCTAssertTrue(styles.controlStyle(.meter).isEmpty)
        XCTAssertNil(styles.controlStyle(.knob, role: "gain").ticks)
    }

    func testEveryFieldOfTheFourNewFamiliesHasAVisibleEffect() throws {
        let knobs: [(String, String)] = [
            ("style", "\"vintage\""), ("ticks", "12"), ("tick_length", "4"),
            ("tick_color", "\"@dim\""), ("indicator", "\"arc\""), ("mark_color", "\"@text\""),
            ("mark_width", "2"), ("body_fill", "[\"#FF0000\", \"#00FF00\"]"),
            ("track_color", "\"@accent\""), ("value_color", "\"@deck\""),
            ("arc_width", "5"), ("center_mark", "true"),
        ]
        for (field, value) in knobs {
            let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"knob\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.knobStyle(), ControlStyle(), field)
        }
        let faders: [(String, String)] = [
            ("style", "\"segmented\""), ("cap_shape", "\"rectangle\""),
            ("cap_fill", "[\"#FF0000\", \"#00FF00\"]"), ("cap_mark", "\"double\""),
            ("track_width", "3"), ("track_color", "\"@accent\""),
            ("value_color", "\"@text\""), ("segments", "8"), ("segment_gap", "2"),
            ("center_mark", "true"),
        ]
        for (field, value) in faders {
            let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"fader\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.faderStyle(), ControlStyle(), field)
        }
        let platters: [(String, String)] = [
            ("style", "\"jog\""), ("rim_width", "3"), ("rim_fill", "\"@accent\""),
            ("rim_ticks", "12"), ("disc_fill", "[\"#FF0000\", \"#00FF00\"]"),
            ("groove_color", "\"@dim\""), ("groove_count", "4"), ("marker", "\"dot\""),
            ("marker_color", "\"@accent\""), ("marker_size", "4"), ("center", "\"label\""),
            ("center_fraction", "0.5"),
        ]
        for (field, value) in platters {
            let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"platter\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.platterStyle(), ControlStyle(), field)
        }
        let meters: [(String, String)] = [
            ("style", "\"analog\""), ("segments", "10"), ("segment_gap", "2"),
            ("low_color", "\"@accent\""), ("mid_color", "\"@text\""),
            ("high_color", "\"@deck_b\""), ("off_color", "\"@dim\""),
            ("peak_hold", "false"), ("peak_color", "\"@accent\""),
            ("needle_color", "\"@text\""), ("needle_width", "2"),
        ]
        for (field, value) in meters {
            let skin = try parse("{\"name\": \"Mine\", \"controls\": {\"meter\": {\"\(field)\": \(value)}}}")
            XCTAssertNotEqual(skin.styles.meterStyle(), ControlStyle(), field)
        }
    }

    func testTheSixButtonStatesAreKeptAndOnlyFocusedWaits() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"button": {"states": {
          "normal": {"fill": "#000000"},
          "active": {"fill": "#FF0000"},
          "pressed": {"opacity": 0.5},
          "hover": {},
          "disabled": {"glow": 0},
          "focused": {"border": "@accent"}}}}}
        """##)
        let states = try XCTUnwrap(skin.styles.controls?.value?.families[.button]?.value?.states?.value)
        XCTAssertEqual(try XCTUnwrap(states.normal?.fill?.value), SkinFill.paint(.colour(SkinColor(hex: "#000000")!)))
        XCTAssertEqual(try XCTUnwrap(states.active?.fill?.value), SkinFill.paint(.colour(SkinColor(hex: "#FF0000")!)))
        XCTAssertNotNil(states.pressed)
        XCTAssertNotNil(states.hover)
        XCTAssertNotNil(states.disabled)
        XCTAssertNotNil(states.focused)
        XCTAssertEqual(skin.warnings, [L("Not drawn: TuneMender shows no focus ring.")])
    }

    func testThePriorityOfButtonStatesIsDisabledPressedActiveHoverNormal() {
        XCTAssertEqual(ButtonStateOrder.drawn(lit: false, pressed: false, hovered: false, enabled: true),
                       ButtonDrawnState.normal)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: false, pressed: false, hovered: true, enabled: true),
                       ButtonDrawnState.hover)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: false, hovered: true, enabled: true),
                       ButtonDrawnState.active)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: true, hovered: true, enabled: true),
                       ButtonDrawnState.pressed)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: true, hovered: true, enabled: false),
                       ButtonDrawnState.disabled)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: false, pressed: false, hovered: true, enabled: false),
                       ButtonDrawnState.disabled)
    }

    func testAStylesObjectOnAKnobIsAWarning() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"knob": {"states": {"normal": {"fill": "#000000"}}}}}
        """##)
        XCTAssertEqual(skin.warnings, [L("Not drawn yet by this version: %@", "states")])
        let fader = try parse(##"""
        {"name": "Mine", "controls": {"fader": {"states": {"hover": {"glow": 0.5}}}}}
        """##)
        XCTAssertEqual(fader.warnings, [L("Not drawn yet by this version: %@", "states")])
    }

    func testTokensAreAcceptedInNewFieldsAndRefusedInV1Fields() throws {
        let skin = try parse(##"""
        {"name": "Mine",
         "surfaces": {"panel": {"border_color": "@deck", "inner_border_color": "@deck_b"}},
         "controls": {"button": {"indicator_color": "@screen_text"}}}
        """##)
        XCTAssertEqual(skin.styles.surfaces?.value?[.panel]?.value?.borderColor?.value,
                       SkinPaint.token("@deck"))
        XCTAssertEqual(skin.styles.surfaces?.value?[.panel]?.value?.innerBorderColor?.value,
                       SkinPaint.token("@deck_b"))
        XCTAssertEqual(skin.styles.controls?.value?.families[.button]?.value?.indicatorColor?.value,
                       SkinPaint.token("@screen_text"))
        let v1 = message(##"{"name": "Mine", "deck_a": "@accent"}"##)
        XCTAssertTrue(v1?.contains("deck_a") == true, v1 ?? "")
        XCTAssertTrue(v1?.contains("@accent") == true, v1 ?? "")
        let unknown = message(##"{"name": "Mine", "surfaces": {"panel": {"border_color": "@brand"}}}"##)
        XCTAssertTrue(unknown?.contains("border_color") == true, unknown ?? "")
        let zones = message(##"{"name": "Mine", "zones": []}"##)
        XCTAssertTrue(zones?.contains("zones") == true, zones ?? "")
    }

    func testMetadata() throws {
        let skin = try parse(##"""
        {"name": "Mine", "metadata": {"author": "Me", "description": "A booth",
         "version": "1", "license": "CC0", "tags": ["calm", "dark"]}}
        """##)
        XCTAssertEqual(skin.metadata?.author, "Me")
        XCTAssertEqual(skin.metadata?.description, "A booth")
        XCTAssertEqual(skin.metadata?.version, "1")
        XCTAssertEqual(skin.metadata?.license, "CC0")
        XCTAssertEqual(skin.metadata?.tags, ["calm", "dark"])

        let author = message("{\"name\": \"Mine\", \"metadata\": {\"author\": \"\(String(repeating: "a", count: 129))\"}}")
        XCTAssertTrue(author?.contains("metadata.author") == true, author ?? "")
        let tags = (0..<13).map { "\"t\($0)\"" }.joined(separator: ",")
        let tooMany = message("{\"name\": \"Mine\", \"metadata\": {\"tags\": [\(tags)]}}")
        XCTAssertTrue(tooMany?.contains("metadata.tags") == true, tooMany ?? "")
        let longTag = message("{\"name\": \"Mine\", \"metadata\": {\"tags\": [\"\(String(repeating: "a", count: 33))\"]}}")
        XCTAssertTrue(longTag?.contains("metadata.tags") == true, longTag ?? "")
        let wrongAuthor = message("{\"name\": \"Mine\", \"metadata\": {\"author\": 3}}")
        XCTAssertTrue(wrongAuthor?.contains("metadata.author") == true, wrongAuthor ?? "")
        for field in ["description", "version", "license"] {
            let wrong = message("{\"name\": \"Mine\", \"metadata\": {\"\(field)\": 3}}")
            XCTAssertTrue(wrong?.contains("metadata.\(field)") == true, "\(field): \(wrong ?? "")")
        }
        let wrongTags = message("{\"name\": \"Mine\", \"metadata\": {\"tags\": \"calm\"}}")
        XCTAssertTrue(wrongTags?.contains("metadata.tags") == true, wrongTags ?? "")
        XCTAssertNil(try parse(##"{"name": "Mine", "metadata": {"tips": "no"}}"##).metadata)
    }

    func testADuplicateWritesTheNewObjects() throws {
        let skin = try parse(##"""
        {"name": "Mine", "schema_version": 2, "metadata": {"author": "Me"},
         "surfaces": {"panel": {"texture": "grid"}},
         "controls": {"roles": {"play": {"shape": "circle"}}},
         "zones": {"mixer": {"controls": {"button": {"corner": 3}},
                             "waveform": {"line_width": 2},
                             "typography": {"tracking": 0.5}}},
         "waveform": {"style": "line", "roles": {"scrolling": {"line_width": 3}}},
         "displays": {"padding": 5, "roles": {"time": {"numeric_color": "@text"}}},
         "typography": {"family": "serif", "numeric_family": "digital"},
         "button_style": "flat", "button_corner": 5}
        """##)
        let data = try skin.encoded()
        let text = String(decoding: data, as: UTF8.self)
        for key in ["schema_version", "metadata", "surfaces", "controls", "zones", "texture", "roles",
                    "waveform", "displays", "typography", "numeric_color", "tracking"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        let reread = try SkinFile.parse(data, url: URL(fileURLWithPath: "/tmp/Mine copy.tmskin"))
        XCTAssertEqual(reread.styles, skin.styles)
        XCTAssertEqual(reread.metadata, skin.metadata)
        XCTAssertEqual(reread.schemaVersion, 2)
    }

    func testTheFilesOfTheRepositoryLoadWithoutErrorOrWarning() throws {
        let found = SkinFile.load(in: Self.shippedFolder)
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.skins.count, 11)
        for skin in found.skins { XCTAssertTrue(skin.warnings.isEmpty, skin.id) }
        let examples = Self.root.appendingPathComponent("docs/examples")
        let files = try FileManager.default.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == SkinFile.fileExtension }
        XCTAssertFalse(files.isEmpty)
        for url in files {
            let skin = try SkinFile.parse(Data(contentsOf: url), url: url)
            XCTAssertTrue(skin.warnings.isEmpty, url.lastPathComponent)
        }
    }

    // MARK: Lot 3: waveforms, displays, typography

    func testEveryWaveformField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "waveform": {
          "style": "line", "mirror": false, "color_mode": "monochrome",
          "line_color": "@accent", "line_width": 3, "bar_width": 5, "bar_gap": 0.5,
          "background": ["#FF0000", "#00FF00"], "grid": "bars", "grid_color": "@dim",
          "grid_opacity": 0.4, "playhead_style": "line_triangle", "playhead_width": 3,
          "playhead_color": "@text", "cue_color": "@accent", "loop_color": "@deck_b",
          "played_opacity": 0.3, "unplayed_opacity": 0.9}}
        """##)
        let style = skin.styles.waveformStyle(.scrolling)
        XCTAssertEqual(style.style?.value, .line)
        XCTAssertEqual(style.mirror?.value, false)
        XCTAssertEqual(style.colorMode?.value, .monochrome)
        XCTAssertEqual(style.lineColor?.value, .token("@accent"))
        XCTAssertEqual(style.lineWidth?.value, 3)
        XCTAssertEqual(style.barWidth?.value, 5)
        XCTAssertEqual(style.barGap?.value, 0.5)
        XCTAssertEqual(style.background?.value,
                       .gradient(.colour(SkinColor(hex: "#FF0000")!), .colour(SkinColor(hex: "#00FF00")!)))
        XCTAssertEqual(style.grid?.value, .bars)
        XCTAssertEqual(style.gridColor?.value, .token("@dim"))
        XCTAssertEqual(style.gridOpacity?.value, 0.4)
        XCTAssertEqual(style.playheadStyle?.value, .line_triangle)
        XCTAssertEqual(style.playheadWidth?.value, 3)
        XCTAssertEqual(style.playheadColor?.value, .token("@text"))
        XCTAssertEqual(style.cueColor?.value, .token("@accent"))
        XCTAssertEqual(style.loopColor?.value, .token("@deck_b"))
        XCTAssertEqual(style.playedOpacity?.value, 0.3)
        XCTAssertEqual(style.unplayedOpacity?.value, 0.9)
    }

    func testEveryDisplayField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "displays": {
          "style": "crt", "background": ["#FF0000", "#00FF00"], "border_color": "@text",
          "padding": 9, "scanline_opacity": 0.12, "numeric_color": "@accent",
          "inactive_color": "#11223344", "time_emphasis": "large"}}
        """##)
        let style = skin.styles.displayStyle(.time)
        XCTAssertEqual(style.style?.value, .crt)
        XCTAssertEqual(style.background?.value,
                       .gradient(.colour(SkinColor(hex: "#FF0000")!), .colour(SkinColor(hex: "#00FF00")!)))
        XCTAssertEqual(style.borderColor?.value, .token("@text"))
        XCTAssertEqual(style.padding?.value, 9)
        XCTAssertEqual(style.scanlineOpacity?.value, 0.12)
        XCTAssertEqual(style.numericColor?.value, .token("@accent"))
        XCTAssertEqual(style.inactiveColor?.value, .colour(SkinColor(hex: "#11223344")!))
        XCTAssertEqual(style.timeEmphasis?.value, .large)
    }

    func testEveryTypographyField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "typography": {
          "family": "serif", "numeric_family": "digital", "title_weight": "heavy",
          "label_weight": "bold", "numeric_scale": 1.5, "label_scale": 1.3,
          "tracking": 1.5}}
        """##)
        let style = skin.styles.typographyStyle()
        XCTAssertEqual(style.family?.value, .serif)
        XCTAssertEqual(style.numericFamily?.value, .digital)
        XCTAssertEqual(style.titleWeight?.value, .heavy)
        XCTAssertEqual(style.labelWeight?.value, .bold)
        XCTAssertEqual(style.numericScale?.value, 1.5)
        XCTAssertEqual(style.labelScale?.value, 1.3)
        XCTAssertEqual(style.tracking?.value, 1.5)
    }

    func testTheFieldsOfLotThreeNameTheirPathWhenOutOfRangeOrOfTheWrongKind() {
        let waveformNumbers: [(String, String)] = [
            ("line_width", "0.5"), ("line_width", "4"), ("bar_width", "0"), ("bar_width", "7"),
            ("bar_gap", "-1"), ("bar_gap", "5"), ("grid_opacity", "-0.1"), ("grid_opacity", "0.6"),
            ("playhead_width", "0"), ("playhead_width", "5"),
            ("played_opacity", "0.1"), ("played_opacity", "1.1"),
            ("unplayed_opacity", "0.1"), ("unplayed_opacity", "1.1"),
        ]
        for (field, value) in waveformNumbers {
            let error = message("{\"name\": \"Mine\", \"waveform\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("waveform.\(field)") == true, "\(field): \(error ?? "")")
        }
        let waveformKinds: [(String, String)] = [
            ("style", "3"), ("mirror", "\"yes\""), ("color_mode", "true"),
            ("background", "3"), ("grid", "false"), ("playhead_style", "2"),
            ("line_color", "3"), ("cue_color", "\"@brand\""),
        ]
        for (field, value) in waveformKinds {
            let error = message("{\"name\": \"Mine\", \"waveform\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("waveform.\(field)") == true, "\(field): \(error ?? "")")
        }
        let displayNumbers: [(String, String)] = [
            ("padding", "1"), ("padding", "13"), ("scanline_opacity", "-0.1"),
            ("scanline_opacity", "0.2"),
        ]
        for (field, value) in displayNumbers {
            let error = message("{\"name\": \"Mine\", \"displays\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("displays.\(field)") == true, "\(field): \(error ?? "")")
        }
        for (field, value) in [("style", "1"), ("background", "true"), ("time_emphasis", "3")] {
            let error = message("{\"name\": \"Mine\", \"displays\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("displays.\(field)") == true, "\(field): \(error ?? "")")
        }
        let typographyNumbers: [(String, String)] = [
            ("numeric_scale", "0.8"), ("numeric_scale", "1.6"),
            ("label_scale", "0.8"), ("label_scale", "1.4"),
            ("tracking", "-0.6"), ("tracking", "2.1"),
        ]
        for (field, value) in typographyNumbers {
            let error = message("{\"name\": \"Mine\", \"typography\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("typography.\(field)") == true, "\(field): \(error ?? "")")
        }
        for (field, value) in [("family", "1"), ("numeric_family", "\"text\""),
                               ("title_weight", "\"black\""), ("label_weight", "\"heavy\""),
                               ("tracking", "\"wide\"")] {
            let error = message("{\"name\": \"Mine\", \"typography\": {\"\(field)\": \(value)}}")
            XCTAssertTrue(error?.contains("typography.\(field)") == true, "\(field): \(error ?? "")")
        }
    }

    func testTheLotThreeCascade() throws {
        let skin = try parse(##"""
        {"name": "M",
         "waveform": {"line_width": 1, "bar_width": 1.5,
                      "roles": {"scrolling": {"line_width": 2, "bar_width": 2}}},
         "displays": {"padding": 3,
                      "roles": {"time": {"numeric_color": "@text"},
                                "bpm": {"numeric_color": "@accent"}}},
         "typography": {"family": "serif", "label_scale": 1.1},
         "zones": {
           "waveform": {"waveform": {"line_width": 2.2,
                                     "roles": {"scrolling": {"bar_width": 3}}}},
           "deck": {"waveform": {"line_width": 2.5},
                    "displays": {"padding": 4},
                    "typography": {"family": "rounded"}},
           "deck_a": {"waveform": {"line_width": 2.8},
                      "displays": {"padding": 5},
                      "typography": {"family": "monospaced", "label_scale": 1.2}}}}
        """##)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling).lineWidth?.value, 2)
        XCTAssertEqual(skin.styles.waveformStyle(.overview).lineWidth?.value, 1)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling, zone: .waveform).lineWidth?.value, 2.2)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling, zone: .waveform).barWidth?.value, 3)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling, zone: .deck_a).lineWidth?.value, 2.8)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling, zone: .deck_a).barWidth?.value, 3)
        XCTAssertEqual(skin.styles.waveformStyle(.scrolling, zone: .deck_b).lineWidth?.value, 2.5)
        XCTAssertEqual(skin.styles.displayStyle(.time, zone: .deck_a).padding?.value, 5)
        XCTAssertEqual(skin.styles.displayStyle(.time, zone: .deck_a).numericColor?.value, .token("@text"))
        XCTAssertEqual(skin.styles.displayStyle(.bpm, zone: .deck_a).numericColor?.value, .token("@accent"))
        XCTAssertEqual(skin.styles.displayStyle(.bpm, zone: .deck_a).padding?.value, 5)
        XCTAssertNil(skin.styles.displayStyle(.key, zone: .deck_a).numericColor)
        XCTAssertEqual(skin.styles.typographyStyle(zone: .deck_a).family?.value, .monospaced)
        XCTAssertEqual(skin.styles.typographyStyle(zone: .deck_a).labelScale?.value, 1.2)
        XCTAssertEqual(skin.styles.typographyStyle(zone: .deck_b).family?.value, .rounded)
        XCTAssertEqual(skin.styles.typographyStyle(zone: .deck_b).labelScale?.value, 1.1)
    }

    func testTheTimeRoleDoesNotStyleBPM() throws {
        let skin = try parse(##"""
        {"name": "M", "displays": {"roles": {"time": {"numeric_color": "@text"}}}}
        """##)
        XCTAssertEqual(skin.styles.displayStyle(.time).numericColor?.value, .token("@text"))
        XCTAssertNil(skin.styles.displayStyle(.bpm).numericColor)
    }

    func testTheV1AndV2FormsOfTypographyAreOneProperty() throws {
        let v2Parent = try parse(##"""
        {"name": "P", "typography": {"family": "serif", "label_scale": 1.2}}
        """##, "p")
        let v1Child = try parse(##"""
        {"name": "C", "based_on": "p", "font": "rounded", "label_size": 0.9}
        """##, "c")
        let upward = v1Child.merged(over: v2Parent).styles
        XCTAssertEqual(upward.typographyStyle().family?.value, .rounded)
        XCTAssertEqual(upward.typographyStyle().labelScale?.value, 0.9)

        let v1Parent = try parse(##"""
        {"name": "P", "font": "serif", "label_size": 1.2}
        """##, "p")
        let v2Child = try parse(##"""
        {"name": "C", "based_on": "p",
         "typography": {"family": "rounded", "label_scale": 0.9}}
        """##, "c")
        let downward = v2Child.merged(over: v1Parent).styles
        XCTAssertEqual(downward.typographyStyle().family?.value, .rounded)
        XCTAssertEqual(downward.typographyStyle().labelScale?.value, 0.9)

        // Within one file the version 2 form wins.
        let both = try parse(##"""
        {"name": "M", "font": "serif", "label_size": 1.2,
         "typography": {"family": "rounded", "label_scale": 0.9}}
        """##)
        XCTAssertEqual(both.styles.typographyStyle().family?.value, .rounded)
        XCTAssertEqual(both.styles.typographyStyle().labelScale?.value, 0.9)
    }

    func testNativeOnLotThreeFieldsRolesAndFamilies() throws {
        let parent = try parse(##"""
        {"name": "P",
         "waveform": {"style": "bars", "line_width": 3,
                      "roles": {"scrolling": {"bar_width": 4}}},
         "displays": {"padding": 7,
                      "roles": {"time": {"numeric_color": "@text"}}},
         "typography": {"family": "serif"}}
        """##, "p")
        let child = try parse(##"""
        {"name": "C", "based_on": "p",
         "waveform": {"style": "@native", "roles": {"scrolling": "@native"}},
         "displays": {"padding": "@native"},
         "typography": "@native"}
        """##, "c")
        let styles = child.merged(over: parent).styles
        XCTAssertNil(styles.waveformStyle(.scrolling).style)
        XCTAssertEqual(styles.waveformStyle(.scrolling).lineWidth?.value, 3)
        XCTAssertNil(styles.waveformStyle(.scrolling).barWidth)
        XCTAssertNil(styles.displayStyle(.time).padding)
        XCTAssertEqual(styles.displayStyle(.time).numericColor?.value, .token("@text"))
        XCTAssertTrue(styles.typographyStyle().isEmpty)

        let whole = try parse(##"{"name": "W", "based_on": "p", "waveform": "@native"}"##, "w")
        XCTAssertTrue(whole.merged(over: parent).styles.waveformStyle(.scrolling).isEmpty)
    }

    func testTheLitSegmentsOfTheDigits() {
        XCTAssertEqual(DigitalDigits.glyphs(of: "−0:07"), [
            .minus,
            .segments([.a, .b, .c, .d, .e, .f]),
            .colon,
            .segments([.a, .b, .c, .d, .e, .f]),
            .segments([.a, .b, .c]),
        ])
        XCTAssertEqual(DigitalDigits.glyphs(of: "128.0"), [
            .segments([.b, .c]),
            .segments([.a, .b, .g, .e, .d]),
            .segments([.a, .b, .c, .d, .e, .f, .g]),
            .point,
            .segments([.a, .b, .c, .d, .e, .f]),
        ])
        XCTAssertEqual(DigitalDigits.glyph("-"), .minus)
        XCTAssertEqual(DigitalDigits.glyph(":"), .colon)
        XCTAssertEqual(DigitalDigits.glyph("."), .point)
        XCTAssertEqual(DigitalDigits.glyph("x"), .fallback("x"))
    }

    func testEveryFieldOfSectionThreeHasAVisibleEffect() throws {
        let waveforms: [(String, String)] = [
            ("style", "\"line\""), ("mirror", "false"), ("color_mode", "\"deck\""),
            ("line_color", "\"@accent\""), ("line_width", "3"), ("bar_width", "5"),
            ("bar_gap", "2"), ("background", "[\"#FF0000\", \"#00FF00\"]"),
            ("grid", "\"bars\""), ("grid_color", "\"@dim\""), ("grid_opacity", "0.4"),
            ("playhead_style", "\"triangle\""), ("playhead_width", "3"),
            ("playhead_color", "\"@text\""), ("cue_color", "\"@accent\""),
            ("loop_color", "\"@deck\""), ("played_opacity", "0.3"),
            ("unplayed_opacity", "0.9"),
        ]
        for (field, value) in waveforms {
            let skin = try parse("{\"name\": \"Mine\", \"waveform\": {\"\(field)\": \(value)}}")
            XCTAssertNotEqual(skin.styles.waveformStyle(.scrolling), WaveformStyle(), field)
        }
        let displays: [(String, String)] = [
            ("style", "\"crt\""), ("background", "[\"#FF0000\", \"#00FF00\"]"),
            ("border_color", "\"@text\""), ("padding", "9"), ("scanline_opacity", "0.12"),
            ("numeric_color", "\"@accent\""), ("inactive_color", "\"#11223344\""),
            ("time_emphasis", "\"large\""),
        ]
        for (field, value) in displays {
            let skin = try parse("{\"name\": \"Mine\", \"displays\": {\"\(field)\": \(value)}}")
            XCTAssertNotEqual(skin.styles.displayStyle(.time), DisplayStyle(), field)
        }
        let typography: [(String, String)] = [
            ("family", "\"serif\""), ("numeric_family", "\"digital\""),
            ("title_weight", "\"heavy\""), ("label_weight", "\"bold\""),
            ("numeric_scale", "1.5"), ("label_scale", "1.3"), ("tracking", "1.5"),
        ]
        for (field, value) in typography {
            let skin = try parse("{\"name\": \"Mine\", \"typography\": {\"\(field)\": \(value)}}")
            XCTAssertNotEqual(skin.styles.typographyStyle(), TypographyStyle(), field)
        }
    }

    // MARK: Lot 4a

    func testAGradientWithStopsAndAnAngle() throws {
        let skin = try parse(##"""
        {"name": "Mine", "surfaces": {"panel": {"fill": {
          "stops": [["#101827", 0], ["#344B66", 0.6], ["@deck", 1]], "angle": 90}}}}
        """##)
        let fill = try XCTUnwrap(skin.styles.surfaceStyle(.panel).fill?.value)
        XCTAssertEqual(fill, .stops([
            SkinGradientStop(.colour(SkinColor(hex: "#101827")!), at: 0),
            SkinGradientStop(.colour(SkinColor(hex: "#344B66")!), at: 0.6),
            SkinGradientStop(.token("@deck"), at: 1),
        ], angle: 90))
        XCTAssertEqual(fill.paints, [.colour(SkinColor(hex: "#101827")!),
                                     .colour(SkinColor(hex: "#344B66")!), .token("@deck")])
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testAGradientWithStopsNamesItsPathWhenItIsWrong() {
        let cases: [(String, String)] = [
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0]]}}}}"##,
             "surfaces.panel.fill.stops"),
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0], ["#111111", 0.5], ["#222222", 0.4]]}}}}"##,
             "stops"),
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0], ["#111111", 1.5]]}}}}"##,
             "surfaces.panel.fill.stops[1].position"),
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0], ["#111111", 1]], "angle": 361}}}}"##,
             "surfaces.panel.fill.angle"),
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0], ["@brand", 1]]}}}}"##,
             "surfaces.panel.fill.stops[1]"),
            (##"{"name": "M", "surfaces": {"panel": {"fill": {"stops": [["#000000", 0], ["#111111", "end"]]}}}}"##,
             "stops"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    func testEveryLibraryField() throws {
        let skin = try parse(##"""
        {"name": "Mine", "library": {
          "row_height": 1.2, "row_fill": "#111111", "row_alternate": "#222222",
          "row_corner": 8, "selection_fill": ["#000000", "#111111"],
          "selection_text": "#FFFFFF", "separator": "line", "separator_color": "#333333",
          "header_fill": "#444444", "header_text": "#EEEEEE", "text": "#DDDDDD",
          "secondary_text": "#AAAAAA"}}
        """##)
        let library = skin.styles.libraryStyle()
        XCTAssertEqual(library.rowHeight?.value, 1.2)
        XCTAssertEqual(library.rowFill?.value, .colour(SkinColor(hex: "#111111")!))
        XCTAssertEqual(library.rowAlternate?.value, .colour(SkinColor(hex: "#222222")!))
        XCTAssertEqual(library.rowCorner?.value, 8)
        XCTAssertEqual(library.selectionFill?.value,
                       .gradient(.colour(SkinColor(hex: "#000000")!), .colour(SkinColor(hex: "#111111")!)))
        XCTAssertEqual(library.selectionText?.value, .colour(SkinColor(hex: "#FFFFFF")!))
        XCTAssertEqual(library.separator?.value, .line)
        XCTAssertEqual(library.separatorColor?.value, .colour(SkinColor(hex: "#333333")!))
        XCTAssertEqual(library.headerFill?.value, .colour(SkinColor(hex: "#444444")!))
        XCTAssertEqual(library.headerText?.value, .colour(SkinColor(hex: "#EEEEEE")!))
        XCTAssertEqual(library.text?.value, .colour(SkinColor(hex: "#DDDDDD")!))
        XCTAssertEqual(library.secondaryText?.value, .colour(SkinColor(hex: "#AAAAAA")!))
        XCTAssertNotEqual(library, LibraryStyle())
        XCTAssertTrue(skin.warnings.isEmpty)
    }

    func testTheLibraryFieldsNameTheirPathWhenWrong() {
        let cases: [(String, String)] = [
            (##"{"name": "M", "library": {"row_height": 0.8}}"##, "library.row_height"),
            (##"{"name": "M", "library": {"row_height": 1.5}}"##, "library.row_height"),
            (##"{"name": "M", "library": {"row_corner": 11}}"##, "library.row_corner"),
            (##"{"name": "M", "library": {"separator": "dash"}}"##, "library.separator"),
            (##"{"name": "M", "library": {"row_fill": 3}}"##, "library.row_fill"),
            (##"{"name": "M", "library": {"selection_fill": ["#000000"]}}"##, "library.selection_fill"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    func testEveryLibraryFieldHasAVisibleEffect() throws {
        let cases: [(String, String)] = [
            ("row_height", "1.2"), ("row_fill", "\"#111111\""), ("row_alternate", "\"#222222\""),
            ("row_corner", "8"), ("selection_fill", "[\"#000000\", \"#111111\"]"),
            ("selection_text", "\"#FFFFFF\""), ("separator", "\"line\""),
            ("separator_color", "\"#333333\""), ("header_fill", "\"#444444\""),
            ("header_text", "\"#EEEEEE\""), ("text", "\"#DDDDDD\""),
            ("secondary_text", "\"#AAAAAA\""),
        ]
        for (field, value) in cases {
            let skin = try parse("{\"name\": \"Mine\", \"library\": {\"\(field)\": \(value)}}")
            XCTAssertNotEqual(skin.styles.libraryStyle(), LibraryStyle(), field)
        }
    }

    func testTheLibraryZoneWinsOverTheGlobalLibrary() throws {
        let skin = try parse(##"""
        {"name": "Mine",
         "library": {"row_fill": "#111111", "row_corner": 2},
         "zones": {"library": {"library": {"row_fill": "#222222"}}}}
        """##)
        let library = skin.styles.libraryStyle(zone: .library)
        XCTAssertEqual(library.rowFill?.value, .colour(SkinColor(hex: "#222222")!))
        XCTAssertEqual(library.rowCorner?.value, 2)
        XCTAssertEqual(skin.styles.libraryStyle().rowFill?.value,
                       .colour(SkinColor(hex: "#111111")!))
    }

    func testTheLayoutMeasures() throws {
        let skin = try parse(##"""
        {"name": "Mine", "layout": {
          "gap": 1.3, "wave_height": 0.8, "platter_scale": 1.1, "library_fraction": 0.45}}
        """##)
        XCTAssertEqual(skin.layout?.gap, 1.3)
        XCTAssertEqual(skin.layout?.waveHeight, 0.8)
        XCTAssertEqual(skin.layout?.platterScale, 1.1)
        XCTAssertEqual(skin.layout?.libraryFraction, 0.45)
        let cases: [(String, String)] = [
            (##"{"name": "M", "layout": {"gap": 0.5}}"##, "layout.gap"),
            (##"{"name": "M", "layout": {"gap": 1.7}}"##, "layout.gap"),
            (##"{"name": "M", "layout": {"wave_height": 1.7}}"##, "layout.wave_height"),
            (##"{"name": "M", "layout": {"platter_scale": 1.2}}"##, "layout.platter_scale"),
            (##"{"name": "M", "layout": {"library_fraction": 0.1}}"##, "layout.library_fraction"),
        ]
        for (text, path) in cases {
            let error = message(text)
            XCTAssertNotNil(error, path)
            XCTAssertTrue(error?.contains(path) == true, "\(path): \(error ?? "")")
        }
    }

    func testTheAssignedStateOfThePads() throws {
        let skin = try parse(##"""
        {"name": "Mine", "controls": {"roles": {"pad": {"states": {"assigned": {
          "fill": "#123456", "text": "#FFFFFF", "border": "@accent", "glow": 0.4, "opacity": 1}}}}}}
        """##)
        let assigned = try XCTUnwrap(skin.styles.controlStyle(.button, role: .pad).states?.value?.assigned)
        XCTAssertEqual(assigned.fill?.value, .paint(.colour(SkinColor(hex: "#123456")!)))
        XCTAssertEqual(assigned.text?.value, .colour(SkinColor(hex: "#FFFFFF")!))
        XCTAssertTrue(skin.warnings.isEmpty)

        // The same state on another role is kept but warned.
        let other = try parse(##"""
        {"name": "Mine", "controls": {"roles": {"play": {"states": {"assigned": {"fill": "#123456"}}}}}}
        """##)
        XCTAssertEqual(other.warnings, [L("Only the pads have this state.")])
    }

    func testThePriorityOfTheButtonStates() {
        XCTAssertEqual(ButtonStateOrder.drawn(lit: false, pressed: false, hovered: false, enabled: true),
                       .normal)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: false, pressed: false, hovered: true, enabled: true,
                                              assigned: true), .assigned)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: false, hovered: true, enabled: true,
                                              assigned: true), .active)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: true, hovered: true, enabled: true,
                                              assigned: true), .pressed)
        XCTAssertEqual(ButtonStateOrder.drawn(lit: true, pressed: true, hovered: true, enabled: false,
                                              assigned: true), .disabled)
    }

    func testTheContrastRatio() {
        XCTAssertEqual(SkinContrast.ratio(SkinColor(white: 0), SkinColor(white: 1)), 21, accuracy: 0.001)
        XCTAssertEqual(SkinContrast.ratio(SkinColor(white: 0.4), SkinColor(white: 0.4)), 1, accuracy: 0.001)
        XCTAssertEqual(SkinContrast.ratio(SkinColor(white: 1), SkinColor(white: 0)), 21, accuracy: 0.001)
    }

    func testASkinThatIsHardToReadWarnsButLoads() throws {
        let skin = try parse(##"""
        {"name": "Mine", "text": "#222222", "plate": ["#333333", "#333333"]}
        """##)
        XCTAssertEqual(skin.name, "Mine")
        let warning = try XCTUnwrap(skin.warnings.first { $0.hasPrefix("Hard to read") })
        XCTAssertTrue(warning.contains("text"), warning)
        XCTAssertTrue(warning.contains("plate"), warning)
        XCTAssertTrue(warning.contains("3 wanted"), warning)
    }

    func testTokensAreResolvedBeforeTheContrastIsChecked() throws {
        // `@deck` is checked with both deck colours: the blue one is hard to read, the pink one is not,
        // and the warning follows the worse one.
        let skin = try parse(##"""
        {"name": "Mine",
         "deck_a": "#111111", "deck_b": "#FFFFFF", "accent": "#111111",
         "controls": {"button": {"states": {"active": {"fill": "@deck", "text": "#222222"}}}}}
        """##)
        XCTAssertTrue(skin.warnings.contains { $0.hasPrefix("Hard to read") }, "\(skin.warnings)")
    }

    // MARK: Lot 4b: the schema, the supplied skins

    /// The schema shipped in `docs/`, and the two example skins beside it.
    private static let schemaURL = root.appendingPathComponent("docs/tmskin.schema.json")
    private static let examplesFolder = root.appendingPathComponent("docs/examples")

    private func schemaObject() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.schemaURL)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func schemaEnum(_ defs: [String: Any], _ name: String) throws -> Set<String> {
        let def = try XCTUnwrap(defs[name] as? [String: Any], name)
        return Set(try XCTUnwrap(def["enum"] as? [String], name))
    }

    /// Every supplied skin file, in `Skins/` and in `docs/examples/`.
    private func suppliedFileURLs() throws -> [URL] {
        var urls: [URL] = []
        for folder in [Self.shippedFolder, Self.examplesFolder] {
            let files = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == SkinFile.fileExtension }
            urls += files
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The schema file parses as JSON and names Draft 2020-12.
    func testTheSchemaIsDraft202012() throws {
        let schema = try schemaObject()
        XCTAssertEqual(schema["$schema"] as? String,
                       "https://json-schema.org/draft/2020-12/schema")
        XCTAssertEqual(schema["type"] as? String, "object")
        XCTAssertEqual(schema["additionalProperties"] as? Bool, true)
        XCTAssertEqual(schema["required"] as? [String], ["name"])
    }

    /// Its top-level properties are exactly the keys the parser knows, both ways.
    func testTheSchemaTopLevelKeysMatchTheParser() throws {
        let schema = try schemaObject()
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let declared = Set(properties.keys)
        let parser = Set(SkinFile.knownTopLevelKeys)
        XCTAssertEqual(declared, parser)
        XCTAssertTrue(parser.isSubset(of: declared))
        XCTAssertTrue(declared.isSubset(of: parser))
        // The schema key an editor reads is one of the keys the parser must accept and ignore.
        XCTAssertTrue(declared.contains("$schema"))
    }

    /// The zone, role and state names of the schema are exactly the parser's, both ways.
    func testTheSchemaZoneRoleAndStateNamesMatchTheParser() throws {
        let schema = try schemaObject()
        let defs = try XCTUnwrap(schema["$defs"] as? [String: Any])

        let zones = Set(BoothZone.allCases.map(\.rawValue))
        XCTAssertEqual(try schemaEnum(defs, "zoneName"), zones)
        let zonesDef = try XCTUnwrap(defs["zones"] as? [String: Any])
        let zoneProperties = try XCTUnwrap(zonesDef["properties"] as? [String: Any])
        XCTAssertEqual(Set(zoneProperties.keys), zones)

        XCTAssertEqual(try schemaEnum(defs, "padRole"), Set(PadRole.allCases.map(\.rawValue)))
        XCTAssertEqual(try schemaEnum(defs, "knobRole"), Set(KnobRole.allCases.map(\.rawValue)))
        XCTAssertEqual(try schemaEnum(defs, "faderRole"), Set(FaderRole.allCases.map(\.rawValue)))
        XCTAssertEqual(try schemaEnum(defs, "meterRole"), Set(MeterRole.allCases.map(\.rawValue)))
        let rolesDef = try XCTUnwrap(defs["roles"] as? [String: Any])
        let roleProperties = try XCTUnwrap(rolesDef["properties"] as? [String: Any])
        XCTAssertEqual(Set(roleProperties.keys), ControlRoleNames.known)

        let states = Set(SkinFile.knownStateNames)
        XCTAssertEqual(try schemaEnum(defs, "stateName"), states)
        let statesDef = try XCTUnwrap(defs["states"] as? [String: Any])
        let stateProperties = try XCTUnwrap(statesDef["properties"] as? [String: Any])
        XCTAssertEqual(Set(stateProperties.keys), states)
    }

    /// Every supplied file writes only top-level keys the schema declares.
    func testEverySuppliedFileUsesTopLevelKeysTheSchemaDeclares() throws {
        let schema = try schemaObject()
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        let declared = Set(properties.keys)
        let urls = try suppliedFileURLs()
        XCTAssertEqual(urls.count, 13)
        for url in urls {
            let object = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                url.lastPathComponent)
            XCTAssertTrue(Set(object.keys).isSubset(of: declared), url.lastPathComponent)
        }
    }

    /// The `$schema` key is accepted and ignored without a warning.
    func testTheSchemaKeyIsAcceptedAndIgnored() throws {
        let skin = try parse(##"""
        {"$schema": "../docs/tmskin.schema.json", "name": "Mine", "deck_a": "#112233"}
        """##)
        XCTAssertEqual(skin.deckA?.hex, "#112233")
        XCTAssertTrue(skin.warnings.isEmpty, "\(skin.warnings)")
    }

    /// The thirteen supplied names are distinct, and the six new skins differ in silhouette from one
    /// another and from the seven that were already there.
    func testTheSuppliedSkinsAreNamedAndDrawnDifferently() throws {
        let skins = try suppliedFileURLs().map {
            try SkinFile.parse(Data(contentsOf: $0), url: $0)
        }
        XCTAssertEqual(skins.count, 13)
        XCTAssertEqual(Set(skins.map(\.name)).count, skins.count)

        let newIDs: Set<String> = ["nordic", "cargo", "verre", "industrial", "mp3-1999", "studio-pro"]
        let oldIDs: Set<String> = ["grand-prix", "hifi", "neon", "sorbet", "terminal",
                                   "daylight", "low-table"]
        let new = skins.filter { newIDs.contains($0.id) }
        let old = skins.filter { oldIDs.contains($0.id) }
        XCTAssertEqual(new.count, 6)
        XCTAssertEqual(old.count, 7)
        XCTAssertEqual(Set(skins.map(\.id)), newIDs.union(oldIDs))

        struct Silhouette: Hashable {
            let shape, knob, fader, platter, meter, wave, display: String
        }
        func silhouette(_ skin: SkinFile) -> Silhouette {
            let styles = skin.styles
            return Silhouette(
                shape: styles.controlStyle(.button).shape?.value?.rawValue ?? ButtonShape.rounded.rawValue,
                knob: styles.knobStyle().knobStyle?.value?.rawValue ?? SkinFile.KnobStyle.dial.rawValue,
                fader: styles.faderStyle().faderStyle?.value?.rawValue ?? SkinFile.FaderStyle.cap.rawValue,
                platter: styles.platterStyle().platterStyle?.value?.rawValue ?? SkinFile.PlatterStyle.record.rawValue,
                meter: styles.meterStyle().meterStyle?.value?.rawValue ?? MeterStyle.led.rawValue,
                wave: styles.waveformStyle(.scrolling).style?.value?.rawValue ?? WaveformStyleKind.filled.rawValue,
                display: styles.displayStyle().style?.value?.rawValue ?? DisplayStyleKind.flat.rawValue)
        }
        var seen: [Silhouette: String] = [:]
        for skin in new {
            let now = silhouette(skin)
            XCTAssertNil(seen[now], "\(skin.id) has the same silhouette as \(seen[now] ?? "")")
            seen[now] = skin.id
            for other in old {
                XCTAssertNotEqual(now, silhouette(other), "\(skin.id) and \(other.id) look alike")
            }
        }
    }

    @discardableResult
    private func write(_ text: String, _ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// The rule that installs the supplied files into the one folder, and the ledger that remembers it.
final class SuppliedFilesTests: XCTestCase {
    private var root: URL!
    private var source: URL!
    private var folder: URL!
    private var ledger: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("supplied-\(UUID().uuidString)", isDirectory: true)
        source = root.appendingPathComponent("source", isDirectory: true)
        folder = root.appendingPathComponent("folder", isDirectory: true)
        ledger = root.appendingPathComponent("ledger.json")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func supply(_ text: String, _ name: String) throws {
        try text.write(to: source.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func user(_ text: String, _ name: String) throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func content(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    private func install() -> SuppliedFiles.Outcome {
        SuppliedFiles.install(from: source, into: folder, ledger: ledger, fileExtension: "tmskin")
    }

    private func restore(replacingChanged: Bool) -> SuppliedFiles.Outcome {
        SuppliedFiles.restore(from: source, into: folder, ledger: ledger, fileExtension: "tmskin",
                              replacingChanged: replacingChanged)
    }

    func testTheHashIsSHA256() {
        XCTAssertEqual(SuppliedFiles.hash(of: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testFirstInstallCopiesAllAndWritesTheLedger() throws {
        try supply("A", "a.tmskin")
        try supply("B", "b.tmskin")
        let outcome = install()
        XCTAssertEqual(outcome.copied.sorted(), ["a.tmskin", "b.tmskin"])
        XCTAssertEqual(outcome.replaced, [])
        XCTAssertEqual(try content("a.tmskin"), "A")
        XCTAssertEqual(try content("b.tmskin"), "B")
        let recorded = SuppliedFiles.recorded(in: ledger)
        XCTAssertEqual(recorded["a.tmskin"], SuppliedFiles.hash(of: Data("A".utf8)))
        XCTAssertEqual(recorded["b.tmskin"], SuppliedFiles.hash(of: Data("B".utf8)))
    }

    func testSecondRunDoesNothing() throws {
        try supply("A", "a.tmskin")
        _ = install()
        let outcome = install()
        XCTAssertEqual(outcome, SuppliedFiles.Outcome())
        XCTAssertEqual(try content("a.tmskin"), "A")
    }

    func testADeletedFileDoesNotReturn() throws {
        try supply("A", "a.tmskin")
        _ = install()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a.tmskin"))
        let outcome = install()
        XCTAssertEqual(outcome.missing, ["a.tmskin"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.tmskin").path))
    }

    func testAChangedFileIsKeptWhenTheSuppliedOneChanges() throws {
        try supply("A", "a.tmskin")
        _ = install()
        try user("mine", "a.tmskin")
        try supply("A2", "a.tmskin")
        let outcome = install()
        XCTAssertEqual(outcome.kept, ["a.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "mine")
        XCTAssertEqual(SuppliedFiles.recorded(in: ledger)["a.tmskin"], SuppliedFiles.hash(of: Data("A".utf8)))
    }

    func testAnUntouchedFileIsReplacedWhenTheSuppliedOneChanges() throws {
        try supply("A", "a.tmskin")
        _ = install()
        try supply("A2", "a.tmskin")
        let outcome = install()
        XCTAssertEqual(outcome.replaced, ["a.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "A2")
        XCTAssertEqual(SuppliedFiles.recorded(in: ledger)["a.tmskin"], SuppliedFiles.hash(of: Data("A2".utf8)))
    }

    func testAPreExistingUserFileOfTheSameNameIsKeptAndRecorded() throws {
        try user("mine", "a.tmskin")
        try supply("A", "a.tmskin")
        let outcome = install()
        XCTAssertEqual(outcome.kept, ["a.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "mine")
        XCTAssertEqual(SuppliedFiles.recorded(in: ledger)["a.tmskin"], SuppliedFiles.hash(of: Data("A".utf8)))
        // And a later supplied change does not take it either.
        try supply("A2", "a.tmskin")
        let again = install()
        XCTAssertEqual(again.kept, ["a.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "mine")
    }

    func testRestoreReplacesChangedFiles() throws {
        try supply("A", "a.tmskin")
        _ = install()
        try user("mine", "a.tmskin")
        try supply("A2", "a.tmskin")
        XCTAssertEqual(SuppliedFiles.changed(from: source, in: folder, fileExtension: "tmskin"), ["a.tmskin"])
        let outcome = restore(replacingChanged: true)
        XCTAssertEqual(outcome.replaced, ["a.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "A2")
        XCTAssertEqual(SuppliedFiles.recorded(in: ledger)["a.tmskin"], SuppliedFiles.hash(of: Data("A2".utf8)))
    }

    func testRestoreKeepingMineRestoresOnlyTheMissingOnes() throws {
        try supply("A", "a.tmskin")
        try supply("B", "b.tmskin")
        _ = install()
        try user("mine", "a.tmskin")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("b.tmskin"))
        let outcome = restore(replacingChanged: false)
        XCTAssertEqual(outcome.kept, ["a.tmskin"])
        XCTAssertEqual(outcome.copied, ["b.tmskin"])
        XCTAssertEqual(try content("a.tmskin"), "mine")
        XCTAssertEqual(try content("b.tmskin"), "B")
        XCTAssertEqual(SuppliedFiles.recorded(in: ledger)["b.tmskin"], SuppliedFiles.hash(of: Data("B".utf8)))
    }

    func testChangedListsExactlyTheModifiedOnes() throws {
        try supply("same", "same.tmskin")
        try supply("changed", "changed.tmskin")
        try supply("missing", "missing.tmskin")
        try user("same", "same.tmskin")
        try user("other", "changed.tmskin")
        XCTAssertEqual(SuppliedFiles.changed(from: source, in: folder, fileExtension: "tmskin"), ["changed.tmskin"])
    }

    func testOnlyTheFilesOfTheExtensionAreInstalled() throws {
        try supply("A", "a.tmskin")
        try supply("B", "b.txt")
        let outcome = install()
        XCTAssertEqual(outcome.copied, ["a.tmskin"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("b.txt").path))
    }
}
