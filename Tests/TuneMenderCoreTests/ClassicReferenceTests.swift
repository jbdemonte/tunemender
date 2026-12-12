import Foundation
import XCTest
@testable import TuneMenderCore

/// Fingerprints of the Classic pictures as the composers drew them before task 084 (HD pictures)
/// reworked their drawing helpers: the SHA-256 of the RGBA bytes of every window, form, menu and
/// overlay in a set of states, for the built-in skin, a skin whose pixels encode their own position,
/// and the same skin with short and missing sheets. Recorded from the code of ce76a87 (2026-12-12) into
/// Fixtures/classic-reference-084.txt; any change to them means a skin without HD pictures is no
/// longer drawn exactly as it was.
///
/// To record them again on purpose: CLASSIC_REFERENCE_RECORD=<file> swift test --filter
/// ClassicReferenceTests, then copy the file over the fixture.
final class ClassicReferenceTests: XCTestCase {

    func testPicturesAreDrawnAsBefore() throws {
        let lines = try fingerprints().map { "\($0.name) \($0.hash)" }
        let text = lines.joined(separator: "\n") + "\n"
        if let path = ProcessInfo.processInfo.environment["CLASSIC_REFERENCE_RECORD"] {
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            throw XCTSkip("recorded \(lines.count) fingerprints to \(path)")
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/classic-reference-084.txt",
                                                  withExtension: nil), "no reference fixture")
        let expected = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, expected.count, "not the same number of pictures")
        for (line, reference) in zip(lines, expected) {
            XCTAssertEqual(line, reference)
        }
    }

    // MARK: - The pictures

    private func fingerprints() throws -> [(name: String, hash: String)] {
        var out = [(name: String, hash: String)]()
        func add(_ name: String, _ bitmap: ClassicBitmap) {
            let header = "\(bitmap.width)x\(bitmap.height)"
            out.append((name: "\(name) \(header)", hash: ImageInspector.sha256(Data(bitmap.pixels))))
        }
        let positional = try Self.positionalSkin(region: true)
        let short = try Self.shortSkin()
        let skins: [(String, ClassicSkin)] = [
            ("builtin", ClassicSkin.builtIn),
            ("positional", positional),
            ("short", short),
            ("short+standins", short.withStandIns()),
        ]
        for (skinName, skin) in skins {
            for (stateName, state) in Self.mainStates() {
                let main = ClassicMainWindow.compose(skin, state)
                add("\(skinName) main \(stateName)", main)
            }
            // The overlays, in the order the app applies them: visualiser, mask, focus outline.
            let playing = Self.mainStates()[1].1
            var main = ClassicMainWindow.compose(skin, playing)
            for mode in [ClassicVisualiserMode.spectrum, .oscilloscope] {
                let picture = ClassicVisualiser.render(skin.visualizer, mode: mode, bands: Self.bands(19),
                                                       peaks: Self.bands(19).map { min(1, $0 + 0.1) },
                                                       samples: Self.samples(76))
                add("\(skinName) visualiser \(mode.rawValue)", picture)
                main = ClassicVisualiser.place(picture, on: main,
                                               x: ClassicVisualiser.origin.x, y: ClassicVisualiser.origin.y)
                add("\(skinName) main+visualiser \(mode.rawValue)", main)
            }
            if let mask = ClassicShape.mask(skin, .normal) {
                main = ClassicShape.apply(mask, to: main)
                add("\(skinName) main+mask", main)
            }
            add("\(skinName) main+focus", ClassicFocus.outline(main, ClassicRect(x: 39, y: 88, width: 23, height: 18)))
            add("\(skinName) main+focus-odd", ClassicFocus.outline(main, ClassicRect(x: 24, y: 43, width: 76, height: 16)))

            for (stateName, state) in Self.mainStates() {
                add("\(skinName) shade \(stateName)", ClassicMainShade.compose(skin, state))
            }
            for mode in [ClassicVisualiserMode.spectrum, .oscilloscope, .off] {
                let small = ClassicVisualiser.renderSmall(skin.visualizer, mode: mode, bands: Self.bands(19),
                                                         samples: Self.samples(38))
                add("\(skinName) shade-small \(mode.rawValue)", small)
                var shade = ClassicMainShade.compose(skin, playing, small: small)
                add("\(skinName) shade+small \(mode.rawValue)", shade)
                if let mask = ClassicShape.mask(skin, .windowShade) {
                    shade = ClassicShape.apply(mask, to: shade)
                    add("\(skinName) shade+small+mask \(mode.rawValue)", shade)
                }
            }

            for (stateName, state) in Self.equaliserStates() {
                var picture = ClassicEqualiserWindow.compose(skin, state)
                add("\(skinName) equaliser \(stateName)", picture)
                if let mask = ClassicShape.mask(skin, state.shaded ? .equalizerShade : .equalizer) {
                    picture = ClassicShape.apply(mask, to: picture)
                    add("\(skinName) equaliser+mask \(stateName)", picture)
                }
            }

            for (stateName, state) in Self.playlistStates() {
                add("\(skinName) playlist \(stateName)", ClassicPlaylistWindow.compose(skin, state))
            }
            for menu in ClassicPlaylistMenu.allCases {
                add("\(skinName) menu \(menu) none", ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: nil))
                for item in menu.items {
                    add("\(skinName) menu \(menu) \(item.rawValue)",
                        ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: item))
                }
            }
        }
        return out
    }

    // MARK: - States

    private static func mainStates() -> [(String, ClassicMainState)] {
        var stopped = ClassicMainState()
        stopped.ticker = "TuneMender"

        var playing = ClassicMainState()
        playing.transport = .playing
        playing.elapsed = 83.4
        playing.duration = 245
        playing.kbps = 320
        playing.khz = 44
        playing.channels = 2
        playing.volume = 0.6
        playing.balance = -0.3
        playing.shuffle = true
        playing.repeating = true
        playing.equaliserShown = true
        playing.playlistShown = true
        playing.ticker = "Harbour Lights - The Long Evening (Remastered 2026) *** "
        playing.tickerStep = 7

        var pausedShown = playing
        pausedShown.transport = .paused
        pausedShown.tickerStep = 8
        var pausedHidden = playing
        pausedHidden.transport = .paused
        pausedHidden.tickerStep = 4

        var remaining = playing
        remaining.showsRemaining = true
        remaining.channels = 1
        remaining.kbps = 1411
        remaining.khz = 192

        var pressed = playing
        pressed.pressed = .play
        pressed.focused = false

        var titlePressed = playing
        titlePressed.pressed = .close

        var dragging = playing
        dragging.dragging = (control: .volume, value: 0.25)
        var draggingBalance = playing
        draggingBalance.dragging = (control: .balance, value: 0.8)
        var draggingPosition = playing
        draggingPosition.dragging = (control: .position, value: 0.5)

        var unknown = playing
        unknown.duration = nil
        unknown.kbps = nil
        unknown.khz = nil
        unknown.channels = nil
        unknown.ticker = "é ü ñ 東京 ♪"

        return [("stopped", stopped), ("playing", playing), ("paused-shown", pausedShown),
                ("paused-hidden", pausedHidden), ("remaining", remaining), ("pressed", pressed),
                ("title-pressed", titlePressed), ("drag-volume", dragging),
                ("drag-balance", draggingBalance), ("drag-position", draggingPosition),
                ("unknown", unknown)]
    }

    private static func equaliserStates() -> [(String, ClassicEqualiserState)] {
        let plain = ClassicEqualiserState()
        var set = ClassicEqualiserState()
        set.on = true
        set.auto = true
        set.preamp = 0.7
        set.bands = [0, 0.1, 0.3, 0.45, 0.5, 0.55, 0.7, 0.9, 1, 0.65]
        set.pressed = .presets
        var dragging = set
        dragging.pressed = nil
        dragging.dragging = .band(3)
        dragging.focused = false
        var shaded = ClassicEqualiserState()
        shaded.shaded = true
        shaded.volume = 0.4
        shaded.balance = 0.5
        var shadedPressed = shaded
        shadedPressed.pressed = .shade
        shadedPressed.dragging = .shadeVolume
        return [("plain", plain), ("set", set), ("dragging", dragging), ("shaded", shaded),
                ("shaded-pressed", shadedPressed)]
    }

    private static func playlistStates() -> [(String, ClassicPlaylistState)] {
        let plain = ClassicPlaylistState()
        var large = ClassicPlaylistState()
        large.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 5)
        large.scroll = 0.4
        large.pressed = .add
        var unfocused = large
        unfocused.focused = false
        unfocused.pressed = .scrollBar
        unfocused.scroll = 1
        var shaded = ClassicPlaylistState()
        shaded.shaded = true
        shaded.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0)
        shaded.stripTitle = "12. HARBOUR LIGHTS - THE LONG EVENING"
        shaded.stripTime = "4:05"
        var shadedPressed = shaded
        shadedPressed.pressed = .close
        return [("plain", plain), ("large", large), ("unfocused", unfocused), ("shaded", shaded),
                ("shaded-pressed", shadedPressed)]
    }

    private static func bands(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(($0 * 37 + 11) % 100) / 100 }
    }

    private static func samples(_ count: Int) -> [Float] {
        (0 ..< count).map { Float(sin(Double($0) * 0.37)) }
    }

    // MARK: - Skins

    /// The size of every sheet so that every sprite of the catalogue fits.
    private static let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
        (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
        (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
        (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
        (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
    ]

    /// A sheet whose pixels encode their position and their sheet.
    private static func positionalSheet(_ index: Int, width: Int, height: Int) -> Data {
        var rows = [[UInt8]]()
        for y in 0 ..< height {
            var row = [UInt8]()
            for x in 0 ..< width {
                let blue = UInt8(truncatingIfNeeded: 16 * index + (x >> 8) + 4 * (y >> 8))
                row += [blue, UInt8(truncatingIfNeeded: y), UInt8(truncatingIfNeeded: x)]
            }
            rows.append(row)
        }
        return bmp24(width: width, height: height, rows: rows)
    }

    private static let regionText = """
    [Normal]
    NumPoints=8
    PointList=0,3 3,0 272,0 275,3 275,113 272,116 3,116 0,113
    [WindowShade]
    NumPoints=6
    PointList=1,0 274,0 274,12 270,14 5,14 1,12
    [Equalizer]
    NumPoints=8
    PointList=0,0 275,0 275,100 260,116 15,116 0,100 0,50 0,0
    [EqualizerWS]
    NumPoints=4
    PointList=2,0 273,0 273,14 2,14

    """

    private static func positionalSkin(region: Bool) throws -> ClassicSkin {
        var files = [String: Data]()
        for (index, entry) in sheetSizes.enumerated() {
            files[entry.0.fileName] = positionalSheet(index, width: entry.width, height: entry.height)
        }
        if region { files["REGION.TXT"] = Data(regionText.utf8) }
        return try ClassicSkin.parse(ClassicMemorySource(files: files))
    }

    /// Sheets too short for some sprites (PLAYPAUS 42 × 9, TEXT 155 × 10, CBUTTONS 100 × 36,
    /// PLEDIT 200 × 120, EQMAIN 275 × 200), others missing (NUMS_EX, BALANCE, EQ_EX, SHUFREP).
    private static func shortSkin() throws -> ClassicSkin {
        let short: [ClassicSheet: (Int, Int)] = [
            .playpaus: (42, 9), .text: (155, 10), .cbuttons: (100, 36), .pledit: (200, 120),
            .eqmain: (275, 200),
        ]
        let missing: Set<ClassicSheet> = [.numsEx, .balance, .eqEx, .shufrep]
        var files = [String: Data]()
        for (index, entry) in sheetSizes.enumerated() where !missing.contains(entry.0) {
            let size = short[entry.0] ?? (entry.width, entry.height)
            files[entry.0.fileName] = positionalSheet(index, width: size.0, height: size.1)
        }
        return try ClassicSkin.parse(ClassicMemorySource(files: files))
    }

    /// A 24-bit BMP, rows given top-down as blue, green, red.
    private static func bmp24(width: Int, height: Int, rows: [[UInt8]]) -> Data {
        func u16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)] }
        func u32(_ value: Int) -> [UInt8] {
            [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF),
             UInt8((value >> 24) & 0xFF)]
        }
        var out = [UInt8]([0x42, 0x4D]) + u32(0) + u32(0) + u32(54)
        out += u32(40) + u32(width) + u32(height) + u16(1) + u16(24) + u32(0) + u32(0)
        out += u32(0) + u32(0) + u32(0) + u32(0)
        let rowBytes = ((24 * width + 31) / 32) * 4
        for row in rows.reversed() {
            out += row
            out += [UInt8](repeating: 0, count: rowBytes - row.count)
        }
        return Data(out)
    }
}
