import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal BMP writer (copied from ClassicSkinTests.swift, proven there)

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

// MARK: - The sheets (sizes copied from ClassicSkinTests.swift, proven there)

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits: the largest x + width and the largest y + height of the sprites of the sheet in
/// ClassicSpriteCatalog.
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// The blue constant of each sheet in the positional encoding below. All under 56, so they never
/// collide with the red or green of the coordinates they sit next to (TITLEBAR is the one sheet
/// wider than 255: its red wraps past x 255, which is why no test reads a title-bar pixel whose
/// source x is 256 or more).
private let sheetBlues: [ClassicSheet: UInt8] = [
    .balance: 40, .cbuttons: 41, .main: 42, .monoster: 43, .numbers: 44, .numsEx: 45,
    .playpaus: 46, .pledit: 47, .eqEx: 48, .eqmain: 49, .posbar: 50, .shufrep: 51,
    .titlebar: 52, .volume: 53, .text: 54,
]

/// A sheet whose pixels encode their own position: a pixel read back from a source (x, y) of the
/// sheet is then (x, y, blue, 255), which tells exactly which sheet and which source pixel landed
/// at a destination.
private func positionalSheet(_ sheet: ClassicSheet) throws -> Data {
    let entry = try XCTUnwrap(sheetSizes.first(where: { $0.0 == sheet }), "no size for \(sheet)")
    let blue = try XCTUnwrap(sheetBlues[sheet], "no blue for \(sheet)")
    return BMP24.build(width: entry.width, height: entry.height,
                       rows: positionalRows(width: entry.width, height: entry.height, blue: blue))
}

/// Every sheet positional, except `overrides` (replaced by the data given) and `missing`
/// (removed). `overrides` may also carry a sheet of a different size.
private func positionalSkin(overrides: [(ClassicSheet, Data)] = [],
                            missing: [ClassicSheet] = []) throws -> ClassicSkin {
    var files = [String: Data]()
    for entry in sheetSizes {
        files[entry.0.fileName] = try positionalSheet(entry.0)
    }
    for (sheet, data) in overrides {
        files[sheet.fileName] = data
    }
    for sheet in missing {
        files[sheet.fileName] = nil
    }
    return try ClassicSkin.parse(ClassicMemorySource(files: files))
}

/// The pixel of a bitmap as Ints: (red, green, blue, alpha).
private func pixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> [Int] {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    return [Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)]
}

/// The default state, with the pieces a test wants changed.
private func state(_ configure: (inout ClassicMainState) -> Void = { _ in }) -> ClassicMainState {
    var s = ClassicMainState()
    configure(&s)
    return s
}

final class ClassicMainWindowTests: XCTestCase {

    // MARK: The pure functions

    func testVolumeFrame() {
        XCTAssertEqual(ClassicMainWindow.volumeFrame(0), 0)
        XCTAssertEqual(ClassicMainWindow.volumeFrame(1), 27)
        // 0.5 × 27 = 13.5, rounded away from zero: 14.
        XCTAssertEqual(ClassicMainWindow.volumeFrame(0.5), 14)
        // Clamped.
        XCTAssertEqual(ClassicMainWindow.volumeFrame(-3), 0)
        XCTAssertEqual(ClassicMainWindow.volumeFrame(5), 27)
    }

    func testBalanceFrame() {
        XCTAssertEqual(ClassicMainWindow.balanceFrame(-1), 27)
        XCTAssertEqual(ClassicMainWindow.balanceFrame(1), 27)
        XCTAssertEqual(ClassicMainWindow.balanceFrame(0), 0)
        // 0.5 × 27 = 13.5, rounded down: 13.
        XCTAssertEqual(ClassicMainWindow.balanceFrame(0.5), 13)
        XCTAssertEqual(ClassicMainWindow.balanceFrame(-0.5), 13)
    }

    func testThumbPositions() {
        XCTAssertEqual(ClassicMainWindow.volumeThumbX(0), 107)
        XCTAssertEqual(ClassicMainWindow.volumeThumbX(1), 158)
        // 0.5 × 51 = 25.5, rounded away from zero: 26.
        XCTAssertEqual(ClassicMainWindow.volumeThumbX(0.5), 133)
        XCTAssertEqual(ClassicMainWindow.balanceThumbX(-1), 177)
        XCTAssertEqual(ClassicMainWindow.balanceThumbX(1), 201)
        XCTAssertEqual(ClassicMainWindow.balanceThumbX(0), 189)
        // (0.5 + 1) / 2 × 24 = 18.
        XCTAssertEqual(ClassicMainWindow.balanceThumbX(0.5), 195)
        XCTAssertEqual(ClassicMainWindow.positionThumbX(0), 16)
        XCTAssertEqual(ClassicMainWindow.positionThumbX(1), 235)
        // 0.5 × 219 = 109.5, rounded away from zero: 110.
        XCTAssertEqual(ClassicMainWindow.positionThumbX(0.5), 126)
    }

    func testDigits() {
        XCTAssertEqual(ClassicMainWindow.digits(0), [0, 0, 0, 0])
        XCTAssertEqual(ClassicMainWindow.digits(59.9), [0, 0, 5, 9])
        XCTAssertEqual(ClassicMainWindow.digits(3599), [5, 9, 5, 9])
        // 100 minutes wraps to zero.
        XCTAssertEqual(ClassicMainWindow.digits(6000), [0, 0, 0, 0])
        XCTAssertEqual(ClassicMainWindow.digits(-3), [0, 0, 0, 0])
        XCTAssertEqual(ClassicMainWindow.digits(Double.nan), [0, 0, 0, 0])
    }

    func testTickerWindowShortTextIsPaddedAndStill() {
        let expected = Array("Hi") + Array(repeating: " ", count: 29)
        for step in [0, 7, 100] {
            XCTAssertEqual(ClassicMainWindow.tickerWindow("Hi", step: step), expected)
        }
        // Exactly 31 characters is not "long".
        XCTAssertEqual(ClassicMainWindow.tickerWindow(String(repeating: "x", count: 31), step: 5),
                       Array(repeating: "x", count: 31))
    }

    func testTickerWindowLongTextMovesOneCharacterPerStepAndLoops() {
        let text = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcd"   // 40 characters
        let characters = Array(text)
        XCTAssertEqual(characters.count, 40)
        let separator: [Character] = [" ", " ", "*", "*", "*", " ", " "]
        // Step 0: the first 31 characters.
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: 0), Array(characters[0 ..< 31]))
        // Step 1: one character further.
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: 1), Array(characters[1 ..< 32]))
        // Step 31: the last 9 characters, the whole separator, then 15 of the next turn.
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: 31),
                       Array(characters[31 ..< 40]) + separator + Array(characters[0 ..< 15]))
        // Step 40: the separator first; one turn is 40 + 7 = 47 steps.
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: 40), separator + Array(characters[0 ..< 24]))
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: 47), ClassicMainWindow.tickerWindow(text, step: 0))
        // A negative step wraps the other way.
        XCTAssertEqual(ClassicMainWindow.tickerWindow(text, step: -1), ClassicMainWindow.tickerWindow(text, step: 46))
    }

    func testTickerWindowCountsCharacters() {
        // An emoji is one Character, however many code units.
        let text = String(repeating: "🎵", count: 40)
        XCTAssertEqual(Array(text).count, 40)
        let window = ClassicMainWindow.tickerWindow(text, step: 0)
        XCTAssertEqual(window.count, 31)
        XCTAssertEqual(window.first, "🎵")
        // A character without a glyph still counts and still moves the window.
        let windowAtStep = ClassicMainWindow.tickerWindow(text, step: 5)
        XCTAssertEqual(windowAtStep.first, "🎵")
        XCTAssertEqual(windowAtStep.count, 31)
    }

    // MARK: Hit testing and sliders

    func testControlAtPoints() {
        // One point inside each control.
        let points: [(ClassicMainControl, Int, Int)] = [
            (.options, 6, 3), (.minimise, 244, 3), (.shade, 254, 3), (.close, 264, 3),
            (.time, 39, 26), (.ticker, 111, 27), (.volume, 107, 57), (.balance, 177, 57),
            (.equaliser, 219, 58), (.playlist, 242, 58), (.position, 16, 72),
            (.previous, 16, 88), (.play, 39, 88), (.pause, 62, 88), (.stop, 85, 88),
            (.next, 108, 88), (.eject, 136, 89), (.shuffle, 164, 89), (.repeating, 215, 89),
        ]
        for (control, x, y) in points {
            XCTAssertEqual(ClassicMainWindow.control(at: x, y), control, "at (\(x), \(y))")
        }
        // The title bar, then nothing.
        XCTAssertEqual(ClassicMainWindow.control(at: 100, 5), .titleBar)
        XCTAssertNil(ClassicMainWindow.control(at: 5, 50))
        XCTAssertNil(ClassicMainWindow.control(at: -1, 5))
        XCTAssertNil(ClassicMainWindow.control(at: 5, 116))
    }

    func testSliderValue() {
        // Position and volume: 0…1 across the frame, clamped.
        XCTAssertEqual(ClassicMainWindow.sliderValue(.volume, x: 107), 0)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.volume, x: 175), 1)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.volume, x: 0), 0)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.volume, x: 300), 1)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.position, x: 16), 0)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.position, x: 264), 1)
        // Balance: −1…1, with a snap to 0 within ±0.08.
        XCTAssertEqual(ClassicMainWindow.sliderValue(.balance, x: 177), -1)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.balance, x: 215), 1)
        XCTAssertEqual(ClassicMainWindow.sliderValue(.balance, x: 196), 0)
        // (197 − 177) / 38 × 2 − 1 = 40/38 − 1 ≈ 0.0526: snapped to 0.
        XCTAssertEqual(ClassicMainWindow.sliderValue(.balance, x: 197), 0)
        // (198 − 177) / 38 × 2 − 1 = 42/38 − 1 ≈ 0.105: not snapped.
        let near = try? XCTUnwrap(ClassicMainWindow.sliderValue(.balance, x: 198))
        XCTAssertGreaterThan(near ?? 0, 0.1)
        // Not a slider.
        XCTAssertNil(ClassicMainWindow.sliderValue(.play, x: 40))
        XCTAssertNil(ClassicMainWindow.sliderValue(.titleBar, x: 100))
    }

    // MARK: Composing

    func testComposeBackgroundAndPlayButton() throws {
        let skin = try positionalSkin()
        // The background at (200, 20) comes from MAIN (200, 20).
        let plain = ClassicMainWindow.compose(skin, state())
        XCTAssertEqual(try pixel(plain, 200, 20), [200, 20, 42, 255])
        // The play button at (40, 89) comes from CBUTTONS (24, 1)...
        XCTAssertEqual(try pixel(plain, 40, 89), [24, 1, 41, 255])
        // ...and from CBUTTONS (24, 19) when pressed is play.
        let pressed = ClassicMainWindow.compose(skin, state { $0.pressed = .play })
        XCTAssertEqual(try pixel(pressed, 40, 89), [24, 19, 41, 255])
    }

    func testComposeTitleBar() throws {
        let skin = try positionalSkin()
        // Focused: MAIN_TITLE_BAR_SELECTED, TITLEBAR (27, 0): (100, 5) ← (127, 5).
        let focused = ClassicMainWindow.compose(skin, state { $0.focused = true })
        XCTAssertEqual(try pixel(focused, 100, 5), [127, 5, 52, 255])
        // Not focused: MAIN_TITLE_BAR, TITLEBAR (27, 15): (100, 5) ← (127, 20). The two differ.
        let unfocused = ClassicMainWindow.compose(skin, state { $0.focused = false })
        XCTAssertEqual(try pixel(unfocused, 100, 5), [127, 20, 52, 255])
        XCTAssertNotEqual(try pixel(focused, 100, 5), try pixel(unfocused, 100, 5))
        // Close pressed: MAIN_CLOSE_BUTTON_DEPRESSED, TITLEBAR (18, 9): (265, 4) ← (19, 10).
        let pressed = ClassicMainWindow.compose(skin, state { $0.pressed = .close })
        XCTAssertEqual(try pixel(pressed, 265, 4), [19, 10, 52, 255])
        // The clutter bar: TITLEBAR (304, 0) — the red wraps past 255, so only the green and the
        // blue are checked: (12, 24) ← (306 & 0xFF = 50, 2).
        XCTAssertEqual(try pixel(focused, 12, 24), [50, 2, 52, 255])
    }

    func testComposeIndicators() throws {
        let skin = try positionalSkin()
        // Stopped: MAIN_STOPPED_INDICATOR, PLAYPAUS (18, 0): (28, 30) ← (20, 2).
        let stopped = ClassicMainWindow.compose(skin, state { $0.transport = .stopped })
        XCTAssertEqual(try pixel(stopped, 28, 30), [20, 2, 46, 255])
        // Playing: MAIN_PLAYING_INDICATOR, PLAYPAUS (0, 0): (28, 30) ← (2, 2), and the
        // "not working" indicator over the left 3 pixels: (26, 28) ← (38, 0), (27, 28) is the
        // indicator's own second column: ← (1, 0).
        let playing = ClassicMainWindow.compose(skin, state { $0.transport = .playing })
        XCTAssertEqual(try pixel(playing, 28, 30), [2, 2, 46, 255])
        XCTAssertEqual(try pixel(playing, 26, 28), [38, 0, 46, 255])
        XCTAssertEqual(try pixel(playing, 27, 28), [1, 0, 46, 255])
        // Paused: MAIN_PAUSED_INDICATOR, PLAYPAUS (9, 0): (28, 30) ← (11, 2).
        let paused = ClassicMainWindow.compose(skin, state { $0.transport = .paused })
        XCTAssertEqual(try pixel(paused, 28, 30), [11, 2, 46, 255])
    }

    func testComposeVolumeBackground() throws {
        let skin = try positionalSkin()
        // Volume 0.5 → frame 14: the frame is VOLUME (0, 210, 68, 13), so (108, 58) ← (1, 211).
        let composed = ClassicMainWindow.compose(skin, state { $0.volume = 0.5 })
        XCTAssertEqual(try pixel(composed, 108, 58), [1, 211, 53, 255])
        // Volume 1 → frame 27: (108, 58) ← (1, 406), green 406 & 0xFF = 150.
        let full = ClassicMainWindow.compose(skin, state { $0.volume = 1 })
        XCTAssertEqual(try pixel(full, 108, 58), [1, 150, 53, 255])
    }

    func testComposeBalanceBackground() throws {
        let skin = try positionalSkin()
        // Balance 0.5 → frame 13: the frame is BALANCE (9, 195, 38, 13), so (180, 58) ← (12, 196).
        let composed = ClassicMainWindow.compose(skin, state { $0.balance = 0.5 })
        XCTAssertEqual(try pixel(composed, 180, 58), [12, 196, 40, 255])
        // Balance −1 → frame 27, BALANCE (9, 405, 38, 13); the thumb sits at x 177…190, so look
        // further right: (205, 60) ← (37, 408), green 408 & 0xFF = 152.
        let left = ClassicMainWindow.compose(skin, state { $0.balance = -1 })
        XCTAssertEqual(try pixel(left, 205, 60), [37, 152, 40, 255])
    }

    func testComposeTimeStoppedAndPlaying() throws {
        let skin = try positionalSkin()
        // Stopped: nothing drawn — the background shows.
        let stopped = ClassicMainWindow.compose(skin, state { $0.transport = .stopped })
        XCTAssertEqual(try pixel(stopped, 52, 30), [52, 30, 42, 255])
        // Playing, elapsed 0: the digits are [0, 0, 0, 0]. The skin has NUMS_EX, so its digits are
        // used: DIGIT_0_EX at (48, 26), so (52, 30) ← NUMS_EX (4, 4).
        let playing = ClassicMainWindow.compose(skin, state { $0.transport = .playing })
        XCTAssertEqual(try pixel(playing, 52, 30), [4, 4, 45, 255])
        // The minus sign: NO_MINUS_SIGN_EX, NUMS_EX (90, 0, 9, 13), at (38, 26): (40, 32) ← (92, 6).
        XCTAssertEqual(try pixel(playing, 40, 32), [92, 6, 45, 255])
    }

    func testComposeTimeRemaining() throws {
        let skin = try positionalSkin()
        // Duration 100, elapsed 10, remaining shown: 90 s, the digits are [0, 1, 3, 0]; the minute
        // units digit 1, DIGIT_1_EX at NUMS_EX (9, 0), at (60, 26): (64, 30) ← (13, 4). The second
        // tens digit 3, DIGIT_3_EX at NUMS_EX (27, 0), at (78, 26): (80, 30) ← (29, 4).
        let composed = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.showsRemaining = true
            $0.duration = 100
            $0.elapsed = 10
        })
        XCTAssertEqual(try pixel(composed, 64, 30), [13, 4, 45, 255])
        XCTAssertEqual(try pixel(composed, 80, 30), [29, 4, 45, 255])
        // The minus sign: MINUS_SIGN_EX, NUMS_EX (99, 0), at (38, 26): (40, 32) ← (101, 6).
        XCTAssertEqual(try pixel(composed, 40, 32), [101, 6, 45, 255])
    }

    func testComposeDigitSheetChoice() throws {
        // Elapsed 59: the digits are [0, 0, 5, 9]; the minute units digit 0 is at (60, 26),
        // so (64, 30) reads the sheet the digits came from.
        let composed = ClassicMainWindow.compose(try positionalSkin(), state {
            $0.transport = .playing
            $0.elapsed = 59
        })
        // The full skin has NUMS_EX: DIGIT_0_EX, NUMS_EX (0, 0): (64, 30) ← (4, 4).
        XCTAssertEqual(try pixel(composed, 64, 30), [4, 4, 45, 255])
        // Without NUMS_EX: DIGIT_0, NUMBERS (0, 0): (64, 30) ← (4, 4) from NUMBERS.
        let withoutEx = try positionalSkin(missing: [.numsEx])
        let plain = ClassicMainWindow.compose(withoutEx, state {
            $0.transport = .playing
            $0.elapsed = 59
        })
        XCTAssertEqual(try pixel(plain, 64, 30), [4, 4, 44, 255])
    }

    func testComposePausedBlink() throws {
        let skin = try positionalSkin()
        // Paused, tickerStep 8: (8 / 4) % 2 == 0 — the digits are drawn: (52, 30) ← NUMS_EX (4, 4).
        let on = ClassicMainWindow.compose(skin, state {
            $0.transport = .paused
            $0.tickerStep = 8
        })
        XCTAssertEqual(try pixel(on, 52, 30), [4, 4, 45, 255])
        // Paused, tickerStep 4: (4 / 4) % 2 == 1 — the digits blink off, the background shows.
        let off = ClassicMainWindow.compose(skin, state {
            $0.transport = .paused
            $0.tickerStep = 4
        })
        XCTAssertEqual(try pixel(off, 52, 30), [52, 30, 42, 255])
    }

    func testComposeTickerGlyphs() throws {
        let skin = try positionalSkin()
        // "Hi" playing: 'H' is the cell (0, 7), TEXT source (35, 0), at (111, 27):
        // (113, 29) ← (37, 2). 'i' is the cell (0, 8), TEXT source (40, 0), at (116, 27):
        // (118, 29) ← (42, 2). A character without a glyph draws the space glyph, cell (0, 30),
        // TEXT source (150, 0): the third glyph at (121, 27) puts (123, 29) ← (152, 2).
        let composed = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.ticker = "Hi"
        })
        XCTAssertEqual(try pixel(composed, 113, 29), [37, 2, 54, 255])
        XCTAssertEqual(try pixel(composed, 118, 29), [42, 2, 54, 255])
        XCTAssertEqual(try pixel(composed, 123, 29), [152, 2, 54, 255])
        // A long text (45 characters) loops as text + "  ***  " + text: at step 20 the window is
        // the loop from 20, so the separator (loop 45…51) lands at glyphs 25…30 — glyph 27 is a
        // '*', cell (2, 4), TEXT source (20, 12), at x = 111 + 5 × 27 = 246: (248, 29) ← (22, 14).
        let long = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.ticker = String(repeating: "0123456789", count: 4) + String(repeating: "*", count: 5)
            $0.tickerStep = 20
        })
        XCTAssertEqual(try pixel(long, 248, 29), [22, 14, 54, 255])
        // The last glyph is clipped to 154 pixels: glyph 30 starts at x = 261 and the ticker ends
        // at x = 265, so its last column never lands — here it is the separator's last space,
        // whose glyph would cover x 261…265; x 266 keeps the background, MAIN (266, 29), red
        // 266 & 0xFF = 10.
        XCTAssertEqual(try pixel(long, 266, 29), [10, 29, 42, 255])
    }

    func testComposeKbpsAndKhZ() throws {
        let skin = try positionalSkin()
        // kbps 128, playing: right-aligned in (111, 43, 15, 6), so "128" starts at x = 111.
        // '1' is the cell (1, 1), TEXT source (5, 6): (112, 44) ← (6, 7). '2' is the cell (1, 2),
        // TEXT source (10, 6), at (116, 43): (117, 44) ← (11, 7).
        let composed = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.kbps = 128
        })
        XCTAssertEqual(try pixel(composed, 112, 44), [6, 7, 54, 255])
        XCTAssertEqual(try pixel(composed, 117, 44), [11, 7, 54, 255])
        // kHz 44: right-aligned in (156, 43, 10, 6), "44" starts at x = 156. '4' is the cell
        // (1, 4), TEXT source (20, 6): (157, 44) ← (21, 7).
        let withKhZ = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.khz = 44
        })
        XCTAssertEqual(try pixel(withKhZ, 157, 44), [21, 7, 54, 255])
        // Stopped: neither is drawn — the background shows.
        let stopped = ClassicMainWindow.compose(skin, state { $0.transport = .stopped })
        XCTAssertEqual(try pixel(stopped, 112, 44), [112, 44, 42, 255])
    }

    func testComposeMonoStereo() throws {
        let skin = try positionalSkin()
        // Channels 1, playing: MAIN_MONO_SELECTED, MONOSTER (29, 0), at (212, 41):
        // (214, 43) ← (31, 2). MAIN_STEREO, MONOSTER (0, 12), at (239, 41): (241, 43) ← (2, 14).
        let mono = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.channels = 1
        })
        XCTAssertEqual(try pixel(mono, 214, 43), [31, 2, 43, 255])
        XCTAssertEqual(try pixel(mono, 241, 43), [2, 14, 43, 255])
        // Channels 2, playing: the other way round. MAIN_MONO, MONOSTER (29, 12):
        // (214, 43) ← (31, 14). MAIN_STEREO_SELECTED, MONOSTER (0, 0): (241, 43) ← (2, 2).
        let stereo = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.channels = 2
        })
        XCTAssertEqual(try pixel(stereo, 214, 43), [31, 14, 43, 255])
        XCTAssertEqual(try pixel(stereo, 241, 43), [2, 2, 43, 255])
        // Channels nil: neither selected, even while playing.
        let unknown = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.channels = nil
        })
        XCTAssertEqual(try pixel(unknown, 214, 43), [31, 14, 43, 255])
        XCTAssertEqual(try pixel(unknown, 241, 43), [2, 14, 43, 255])
    }

    func testComposeRepeatSelected() throws {
        let skin = try positionalSkin()
        // Repeat on: MAIN_REPEAT_BUTTON_SELECTED, SHUFREP (0, 30, 28, 15), at (210, 89):
        // (212, 92) ← (2, 33).
        let composed = ClassicMainWindow.compose(skin, state { $0.repeating = true })
        XCTAssertEqual(try pixel(composed, 212, 92), [2, 33, 51, 255])
        // Repeat pressed and on: MAIN_REPEAT_BUTTON_SELECTED_DEPRESSED, SHUFREP (0, 45):
        // (212, 92) ← (2, 48).
        let pressed = ClassicMainWindow.compose(skin, state {
            $0.repeating = true
            $0.pressed = .repeating
        })
        XCTAssertEqual(try pixel(pressed, 212, 92), [2, 48, 51, 255])
        // Shuffle on: MAIN_SHUFFLE_BUTTON_SELECTED, SHUFREP (28, 30, 47, 15), at (164, 89):
        // (166, 91) ← (30, 32).
        let shuffled = ClassicMainWindow.compose(skin, state { $0.shuffle = true })
        XCTAssertEqual(try pixel(shuffled, 166, 91), [30, 32, 51, 255])
    }

    func testComposePositionThumb() throws {
        let skin = try positionalSkin()
        // Playing, duration 100, elapsed 50: fraction 0.5 → thumb at x = 126. The thumb is
        // POSBAR (248, 0, 29, 10), at (126, 72): (128, 74) ← (250, 2).
        let composed = ClassicMainWindow.compose(skin, state {
            $0.transport = .playing
            $0.duration = 100
            $0.elapsed = 50
        })
        XCTAssertEqual(try pixel(composed, 128, 74), [250, 2, 50, 255])
        // Stopped: no thumb — the background of the slider shows: POSBAR (0, 0) at (16, 72):
        // (128, 74) ← (112, 2).
        let stopped = ClassicMainWindow.compose(skin, state { $0.transport = .stopped })
        XCTAssertEqual(try pixel(stopped, 128, 74), [112, 2, 50, 255])
    }

    func testComposeEqualiserAndPlaylistButtons() throws {
        let skin = try positionalSkin()
        // Equaliser shown: MAIN_EQ_BUTTON_SELECTED, SHUFREP (0, 73, 23, 12), at (219, 58):
        // (221, 60) ← (2, 75).
        let eq = ClassicMainWindow.compose(skin, state { $0.equaliserShown = true })
        XCTAssertEqual(try pixel(eq, 221, 60), [2, 75, 51, 255])
        // Playlist shown: MAIN_PLAYLIST_BUTTON_SELECTED, SHUFREP (23, 73), at (242, 58):
        // (244, 60) ← (25, 75).
        let list = ClassicMainWindow.compose(skin, state { $0.playlistShown = true })
        XCTAssertEqual(try pixel(list, 244, 60), [25, 75, 51, 255])
        // Neither: the base sprites. MAIN_EQ_BUTTON, SHUFREP (0, 61): (221, 60) ← (2, 63);
        // MAIN_PLAYLIST_BUTTON, SHUFREP (23, 61): (244, 60) ← (25, 63).
        let plain = ClassicMainWindow.compose(skin, state())
        XCTAssertEqual(try pixel(plain, 221, 60), [2, 63, 51, 255])
        XCTAssertEqual(try pixel(plain, 244, 60), [25, 63, 51, 255])
    }

    func testComposeNextButtonClippedToItsRectangle() throws {
        let skin = try positionalSkin()
        // The next sprite is 23 × 18 but its rectangle is 22 × 18: the sprite is clipped to the
        // rectangle. (129, 89) is the rectangle's last column ← CBUTTONS (92 + 21, 1) = (113, 1);
        // (130, 89) is past the rectangle: the sprite's 23rd column never lands, the background
        // shows.
        let composed = ClassicMainWindow.compose(skin, state())
        XCTAssertEqual(try pixel(composed, 129, 89), [113, 1, 41, 255])
        XCTAssertEqual(try pixel(composed, 130, 89), [130, 89, 42, 255])
    }

    func testComposeOnlyMainSheet() throws {
        // A skin with only MAIN.BMP: composes without crash and shows the background.
        var files = [String: Data]()
        for entry in sheetSizes where entry.0 == .main {
            files[entry.0.fileName] = try positionalSheet(entry.0)
        }
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        let composed = ClassicMainWindow.compose(skin, state())
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 116)
        XCTAssertEqual(try pixel(composed, 200, 20), [200, 20, 42, 255])
        XCTAssertEqual(try pixel(composed, 0, 0), [0, 0, 42, 255])
    }

    func testComposeShortVolumeSheet() throws {
        // VOLUME.BMP only 68 × 100: at volume 1 the frame (0, 405, 68, 13) lies out of the sheet
        // and is skipped; the thumb (15, 422) does not fit either and is skipped. The background
        // shows, and nothing crashes.
        let small = BMP24.build(width: 68, height: 100,
                                rows: positionalRows(width: 68, height: 100, blue: 53))
        let skin = try positionalSkin(overrides: [(.volume, small)])
        let composed = ClassicMainWindow.compose(skin, state { $0.volume = 1 })
        XCTAssertEqual(try pixel(composed, 108, 58), [108, 58, 42, 255])
        XCTAssertEqual(try pixel(composed, 158, 58), [158, 58, 42, 255])
    }

    func testComposeIsDeterministicAndTheRightSize() throws {
        let skin = try positionalSkin()
        let s = state {
            $0.transport = .playing
            $0.elapsed = 59
            $0.duration = 300
            $0.volume = 0.7
            $0.balance = -0.3
            $0.shuffle = true
            $0.repeating = true
            $0.kbps = 128
            $0.khz = 44
            $0.channels = 1
            $0.ticker = "a long ticker that scrolls"
            $0.tickerStep = 12
        }
        let first = ClassicMainWindow.compose(skin, s)
        let second = ClassicMainWindow.compose(skin, s)
        XCTAssertEqual(first.width, 275)
        XCTAssertEqual(first.height, 116)
        XCTAssertEqual(first.pixels.count, 275 * 116 * 4)
        XCTAssertEqual(first.pixels, second.pixels)
    }

    // MARK: State equality

    func testStateEquality() {
        var a = ClassicMainState()
        let b = ClassicMainState()
        XCTAssertEqual(a, b)
        a.transport = .playing
        XCTAssertNotEqual(a, b)
        a.transport = .paused
        XCTAssertNotEqual(a, b)
        a.transport = .stopped
        XCTAssertEqual(a, b)
        a.elapsed = 3
        XCTAssertNotEqual(a, b)
        a.elapsed = 0
        XCTAssertEqual(a, b)
        // The dragging tuple takes part in the comparison.
        a.dragging = (.volume, 0.5)
        XCTAssertNotEqual(a, b)
        a.dragging = nil
        XCTAssertEqual(a, b)
        a.dragging = (.balance, -1)
        XCTAssertNotEqual(a, b)
    }
}

/// The rows of a positional sheet, top-down: red = x & 0xFF, green = y & 0xFF, blue = the
/// constant. Shared by the sheet builder above and the short-sheet test.
private func positionalRows(width: Int, height: Int, blue: UInt8) -> [[UInt8]] {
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
    return rows
}