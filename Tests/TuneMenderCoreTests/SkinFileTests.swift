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
        XCTAssertEqual(found.skins.map(\.id), ["neon", "sorbet", "terminal"])
        for skin in found.skins {
            XCTAssertNil(skin.basedOn, skin.id)
            assertSame(skin, try XCTUnwrap(Self.frozen[skin.id], skin.id))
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
