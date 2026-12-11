import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal BMP writer (copied from ClassicMainWindowTests.swift, proven there)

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
        out += i32(height == 0 ? 0 : Int32(height))    // positive: rows stored bottom-up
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

// MARK: - The sheets (copied from ClassicMainWindowTests.swift, proven there)

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits.
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// The blue constant of each sheet in the positional encoding below. All under 56, so they never
/// collide with the red or green of the coordinates they sit next to (TITLEBAR is the one sheet
/// wider than 255: its red wraps past x 255, which is why the tests check the wrap).
private let sheetBlues: [ClassicSheet: UInt8] = [
    .balance: 40, .cbuttons: 41, .main: 42, .monoster: 43, .numbers: 44, .numsEx: 45,
    .playpaus: 46, .pledit: 47, .eqEx: 48, .eqmain: 49, .posbar: 50, .shufrep: 51,
    .titlebar: 52, .volume: 53, .text: 54,
]

/// The rows of a positional sheet, top-down: red = x & 0xFF, green = y & 0xFF, blue = the
/// constant. A pixel read back from a source (x, y) of the sheet is then (x & 0xFF, y & 0xFF,
/// blue, 255), which tells exactly which sheet and which source pixel landed at a destination.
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

/// A sheet whose pixels encode their own position.
private func positionalSheet(_ sheet: ClassicSheet) throws -> Data {
    let entry = try XCTUnwrap(sheetSizes.first(where: { $0.0 == sheet }), "no size for \(sheet)")
    let blue = try XCTUnwrap(sheetBlues[sheet], "no blue for \(sheet)")
    return BMP24.build(width: entry.width, height: entry.height,
                       rows: positionalRows(width: entry.width, height: entry.height, blue: blue))
}

/// Every sheet positional, except `overrides` (replaced by the data given) and `missing`
/// (removed).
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

/// The 24 visualizer colours used by the Part B tests: index × 10 in every channel, so a pixel
/// names its palette index.
private func twentyFourColours() -> [ClassicColor] {
    (0 ..< 24).map { (index: Int) -> ClassicColor in
        let value = UInt8(index * 10)
        return ClassicColor(red: value, green: value, blue: value)
    }
}

/// A pixel of a visualiser picture as its palette index (red / 10).
private func visPixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> Int {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    XCTAssertEqual(p.green, p.red)
    XCTAssertEqual(p.blue, p.red)
    XCTAssertEqual(p.alpha, 255)
    return Int(p.red) / 10
}

// MARK: - Part A: the shade form

final class ClassicMainShadeTests: XCTestCase {

    func testControlAtEveryRectangle() {
        // One point inside each control's rectangle.
        let points: [(ClassicMainControl, Int, Int)] = [
            (.options, 6, 3), (.minimise, 244, 3), (.shade, 254, 3), (.close, 264, 3),
            (.previous, 169, 2), (.play, 176, 2), (.pause, 186, 2), (.stop, 195, 2),
            (.next, 204, 2), (.eject, 215, 2), (.position, 226, 4), (.time, 127, 4),
        ]
        for (control, x, y) in points {
            XCTAssertEqual(ClassicMainShade.control(at: x, y), control, "at (\(x), \(y))")
        }
        // The last pixel of each rectangle belongs to it, and the first pixel past it does not:
        // options is x 6…14, y 3…11.
        XCTAssertEqual(ClassicMainShade.control(at: 14, 11), .options)
        XCTAssertEqual(ClassicMainShade.control(at: 15, 11), .titleBar)
        XCTAssertEqual(ClassicMainShade.control(at: 6, 12), .titleBar)
        // The bare strip is the title bar: a point between the transport buttons and the time.
        XCTAssertEqual(ClassicMainShade.control(at: 100, 7), .titleBar)
        XCTAssertEqual(ClassicMainShade.control(at: 0, 0), .titleBar)
        XCTAssertEqual(ClassicMainShade.control(at: 274, 13), .titleBar)
        // (250, 2): inside the minimise button's x range but one row above it — the title bar.
        XCTAssertEqual(ClassicMainShade.control(at: 250, 2), .titleBar)
        // Outside the strip: nothing.
        XCTAssertNil(ClassicMainShade.control(at: -1, 0))
        XCTAssertNil(ClassicMainShade.control(at: 0, -1))
        XCTAssertNil(ClassicMainShade.control(at: 275, 7))
        XCTAssertNil(ClassicMainShade.control(at: 0, 14))
    }

    func testFrames() {
        XCTAssertEqual(ClassicMainShade.frame(of: .options), ClassicRect(x: 6, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicMainShade.frame(of: .minimise), ClassicRect(x: 244, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicMainShade.frame(of: .shade), ClassicRect(x: 254, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicMainShade.frame(of: .close), ClassicRect(x: 264, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicMainShade.frame(of: .previous), ClassicRect(x: 169, y: 2, width: 7, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .play), ClassicRect(x: 176, y: 2, width: 10, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .pause), ClassicRect(x: 186, y: 2, width: 9, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .stop), ClassicRect(x: 195, y: 2, width: 9, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .next), ClassicRect(x: 204, y: 2, width: 10, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .eject), ClassicRect(x: 215, y: 2, width: 10, height: 10))
        XCTAssertEqual(ClassicMainShade.frame(of: .position), ClassicRect(x: 226, y: 4, width: 17, height: 7))
        XCTAssertEqual(ClassicMainShade.frame(of: .time), ClassicRect(x: 127, y: 4, width: 30, height: 6))
        // The title bar is the whole strip.
        XCTAssertEqual(ClassicMainShade.frame(of: .titleBar),
                       ClassicRect(x: 0, y: 0, width: 275, height: 14))
        // Controls this strip has no room for.
        for control: ClassicMainControl in [.ticker, .volume, .balance, .equaliser, .playlist,
                                            .shuffle, .repeating] {
            XCTAssertNil(ClassicMainShade.frame(of: control), "\(control)")
        }
    }

    func testComposeBackgroundFocusedAndNot() throws {
        let skin = try positionalSkin()
        // Not focused: MAIN_SHADE_BACKGROUND, TITLEBAR (27, 42, 275, 14): (0, 0) ← (27, 42);
        // (274, 13) ← (27 + 274 = 301, 55), red 301 & 0xFF = 45.
        let unfocused = ClassicMainShade.compose(skin, state { $0.focused = false })
        XCTAssertEqual(try pixel(unfocused, 0, 0), [27, 42, 52, 255])
        XCTAssertEqual(try pixel(unfocused, 274, 13), [45, 55, 52, 255])
        // Focused: MAIN_SHADE_BACKGROUND_SELECTED, TITLEBAR (27, 29): (0, 0) ← (27, 29);
        // (274, 13) ← (301, 42), red 45.
        let focused = ClassicMainShade.compose(skin, state { $0.focused = true })
        XCTAssertEqual(try pixel(focused, 0, 0), [27, 29, 52, 255])
        XCTAssertEqual(try pixel(focused, 274, 13), [45, 42, 52, 255])
        XCTAssertNotEqual(try pixel(focused, 0, 0), try pixel(unfocused, 0, 0))
    }

    func testComposeWindowButtons() throws {
        let skin = try positionalSkin()
        // The shade button is drawn selected always: MAIN_SHADE_BUTTON_SELECTED, TITLEBAR (0, 27):
        // (254, 3) ← (0, 27); (262, 11) ← (8, 27 + 8) = (8, 35).
        let plain = ClassicMainShade.compose(skin, state())
        XCTAssertEqual(try pixel(plain, 254, 3), [0, 27, 52, 255])
        XCTAssertEqual(try pixel(plain, 262, 11), [8, 35, 52, 255])
        // While pressed: MAIN_SHADE_BUTTON_SELECTED_DEPRESSED, TITLEBAR (9, 27):
        // (254, 3) ← (9, 27).
        let pressedShade = ClassicMainShade.compose(skin, state { $0.pressed = .shade })
        XCTAssertEqual(try pixel(pressedShade, 254, 3), [9, 27, 52, 255])
        // Another button pressed leaves the shade button selected.
        let pressedOptions = ClassicMainShade.compose(skin, state { $0.pressed = .options })
        XCTAssertEqual(try pixel(pressedOptions, 254, 3), [0, 27, 52, 255])
        // Options pressed: MAIN_OPTIONS_BUTTON_DEPRESSED, TITLEBAR (0, 9): (6, 3) ← (0, 9).
        XCTAssertEqual(try pixel(pressedOptions, 6, 3), [0, 9, 52, 255])
        // Minimise pressed: MAIN_MINIMIZE_BUTTON_DEPRESSED, TITLEBAR (9, 9): (244, 3) ← (9, 9).
        let pressedMinimise = ClassicMainShade.compose(skin, state { $0.pressed = .minimise })
        XCTAssertEqual(try pixel(pressedMinimise, 244, 3), [9, 9, 52, 255])
        // Close pressed: MAIN_CLOSE_BUTTON_DEPRESSED, TITLEBAR (18, 9): (264, 3) ← (18, 9).
        let pressedClose = ClassicMainShade.compose(skin, state { $0.pressed = .close })
        XCTAssertEqual(try pixel(pressedClose, 264, 3), [18, 9, 52, 255])
        // Not pressed: the background carries those buttons — (6, 3) ← the selected background
        // (27, 29) + (6, 3) = (33, 32); (244, 3) ← (271, 32), red 271 & 0xFF = 15;
        // (264, 3) ← (291, 32), red 291 & 0xFF = 35.
        XCTAssertEqual(try pixel(plain, 6, 3), [33, 32, 52, 255])
        XCTAssertEqual(try pixel(plain, 244, 3), [15, 32, 52, 255])
        XCTAssertEqual(try pixel(plain, 264, 3), [35, 32, 52, 255])
        // A transport button pressed: no picture of its own in this form — (176, 2) keeps the
        // background, ← (27 + 176 = 203, 29 + 2 = 31).
        let pressedPlay = ClassicMainShade.compose(skin, state { $0.pressed = .play })
        XCTAssertEqual(try pixel(pressedPlay, 176, 2), [203, 31, 52, 255])
    }

    func testComposePositionThumb() throws {
        let skin = try positionalSkin()
        // Playing, duration 100, elapsed 10: fraction 0.1 → thumb x = 226 + Int((0.1 × 14)
        // .rounded()) = 226 + 1 = 227; 0.1 < 1/3 → THUMB_LEFT, TITLEBAR (17, 36, 3, 7):
        // (227, 4) ← (17, 36); (229, 10) ← (19, 42). The background, TITLEBAR (0, 36, 17, 7),
        // at (226, 4): (226, 4) ← (0, 36); (230, 4) is the first background column right of the
        // thumb ← (4, 36).
        let tenth = ClassicMainShade.compose(skin, state {
            $0.transport = .playing
            $0.duration = 100
            $0.elapsed = 10
        })
        XCTAssertEqual(try pixel(tenth, 227, 4), [17, 36, 52, 255])
        XCTAssertEqual(try pixel(tenth, 229, 10), [19, 42, 52, 255])
        XCTAssertEqual(try pixel(tenth, 226, 4), [0, 36, 52, 255])
        XCTAssertEqual(try pixel(tenth, 230, 4), [4, 36, 52, 255])
        // Elapsed 50: fraction 0.5 → thumb x = 226 + 7 = 233 (0.5 × 14 = 7 exactly);
        // 1/3 ≤ 0.5 < 2/3 → THUMB, TITLEBAR (20, 36): (233, 4) ← (20, 36); (235, 10) ← (22, 42).
        let half = ClassicMainShade.compose(skin, state {
            $0.transport = .playing
            $0.duration = 100
            $0.elapsed = 50
        })
        XCTAssertEqual(try pixel(half, 233, 4), [20, 36, 52, 255])
        XCTAssertEqual(try pixel(half, 235, 10), [22, 42, 52, 255])
        // Elapsed 90: fraction 0.9 → thumb x = 226 + Int((0.9 × 14).rounded()) = 226 + 13 = 239
        // (0.9 × 14 = 12.6); 0.9 ≥ 2/3 → THUMB_RIGHT, TITLEBAR (23, 36): (239, 4) ← (23, 36);
        // (241, 10) ← (25, 42). (242, 4) is the background's last column ← (16, 36).
        let ninth = ClassicMainShade.compose(skin, state {
            $0.transport = .playing
            $0.duration = 100
            $0.elapsed = 90
        })
        XCTAssertEqual(try pixel(ninth, 239, 4), [23, 36, 52, 255])
        XCTAssertEqual(try pixel(ninth, 241, 10), [25, 42, 52, 255])
        XCTAssertEqual(try pixel(ninth, 242, 4), [16, 36, 52, 255])
        // Stopped: no position at all — (226, 4) is the focused background, MAIN_SHADE_BACKGROUND_
        // SELECTED (27, 29) + (226, 4) = (253, 33); (239, 4) ← (266, 33), red 266 & 0xFF = 10.
        let stopped = ClassicMainShade.compose(skin, state())
        XCTAssertEqual(try pixel(stopped, 226, 4), [253, 33, 52, 255])
        XCTAssertEqual(try pixel(stopped, 239, 4), [10, 33, 52, 255])
        // Playing without a duration: no thumb either.
        let noDuration = ClassicMainShade.compose(skin, state { $0.transport = .playing })
        XCTAssertEqual(try pixel(noDuration, 226, 4), [253, 33, 52, 255])
        // Dragging the position slider shows the dragged value even while stopped: value 0.9 →
        // the same pixels as the "ninth" picture above.
        let dragged = ClassicMainShade.compose(skin, state {
            $0.dragging = (.position, 0.9)
        })
        XCTAssertEqual(try pixel(dragged, 239, 4), [23, 36, 52, 255])
    }

    func testComposeMiniTime() throws {
        let skin = try positionalSkin()
        // Playing, elapsed 83 s, no duration shown: digits(83) = [0, 1, 2, 3], no minus:
        // " 0123" over the five cells at x = 128, 134, 139, 147, 152, y = 4. The glyphs are the
        // TEXT sheet's (blue 54): " " is cell (0, 30) → source (150, 0); "0" is cell (1, 0) →
        // (0, 6); "1" is cell (1, 1) → (5, 6); "2" is cell (1, 2) → (10, 6); "3" is cell (1, 3) →
        // (15, 6). (128, 4) ← (150, 0); (132, 9) ← (154, 5); (134, 4) ← (0, 6); (139, 4) ← (5, 6);
        // (147, 4) ← (10, 6); (152, 4) ← (15, 6).
        let composed = ClassicMainShade.compose(skin, state {
            $0.transport = .playing
            $0.elapsed = 83
        })
        XCTAssertEqual(try pixel(composed, 128, 4), [150, 0, 54, 255])
        XCTAssertEqual(try pixel(composed, 132, 9), [154, 5, 54, 255])
        XCTAssertEqual(try pixel(composed, 134, 4), [0, 6, 54, 255])
        XCTAssertEqual(try pixel(composed, 139, 4), [5, 6, 54, 255])
        XCTAssertEqual(try pixel(composed, 147, 4), [10, 6, 54, 255])
        XCTAssertEqual(try pixel(composed, 152, 4), [15, 6, 54, 255])
        // Remaining time, duration 100, elapsed 17: shown = 83, the same digits, plus the minus at
        // the first cell: "-" is cell (1, 15) → source (75, 6): (128, 4) ← (75, 6); the second
        // cell is now "0" again ← (0, 6) at (134, 4) — the same as above; the last cell is "3".
        let remaining = ClassicMainShade.compose(skin, state {
            $0.transport = .playing
            $0.showsRemaining = true
            $0.duration = 100
            $0.elapsed = 17
        })
        XCTAssertEqual(try pixel(remaining, 128, 4), [75, 6, 54, 255])
        XCTAssertEqual(try pixel(remaining, 134, 4), [0, 6, 54, 255])
        XCTAssertEqual(try pixel(remaining, 139, 4), [5, 6, 54, 255])
        XCTAssertEqual(try pixel(remaining, 147, 4), [10, 6, 54, 255])
        XCTAssertEqual(try pixel(remaining, 152, 4), [15, 6, 54, 255])
    }

    func testComposeMiniTimeStoppedAndBlink() throws {
        let skin = try positionalSkin()
        // Stopped: five spaces — every cell draws the space glyph, source (150, 0). The fifth cell
        // at x = 152 covers x 152…156, so (152, 4) ← (150, 0) and (156, 9) ← (154, 5).
        let stopped = ClassicMainShade.compose(skin, state())
        XCTAssertEqual(try pixel(stopped, 128, 4), [150, 0, 54, 255])
        XCTAssertEqual(try pixel(stopped, 152, 4), [150, 0, 54, 255])
        XCTAssertEqual(try pixel(stopped, 156, 9), [154, 5, 54, 255])
        // The same pixels as the stopped picture when paused and the blink is off: tickerStep 4,
        // (4 / 4) % 2 == 1.
        let blinkOff = ClassicMainShade.compose(skin, state {
            $0.transport = .paused
            $0.tickerStep = 4
            $0.elapsed = 83
        })
        XCTAssertEqual(try pixel(blinkOff, 134, 4), [150, 0, 54, 255])
        XCTAssertEqual(try pixel(blinkOff, 147, 4), [150, 0, 54, 255])
        // tickerStep 8: (8 / 4) % 2 == 0 — the digits are drawn, as in testComposeMiniTime.
        let blinkOn = ClassicMainShade.compose(skin, state {
            $0.transport = .paused
            $0.tickerStep = 8
            $0.elapsed = 83
        })
        XCTAssertEqual(try pixel(blinkOn, 134, 4), [0, 6, 54, 255])
        XCTAssertEqual(try pixel(blinkOn, 139, 4), [5, 6, 54, 255])
        XCTAssertEqual(try pixel(blinkOn, 147, 4), [10, 6, 54, 255])
    }

    func testComposeSmallVisualiser() throws {
        let skin = try positionalSkin()
        // A 2 × 1 picture, opaque red: at (79, 5) it covers (79, 5) and (80, 5) only.
        let red = ClassicBitmap(width: 2, height: 1,
                                pixels: [255, 0, 0, 255, 255, 0, 0, 255])
        let composed = ClassicMainShade.compose(skin, state(), small: red)
        XCTAssertEqual(try pixel(composed, 79, 5), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 80, 5), [255, 0, 0, 255])
        // Everything else is the background: (78, 5) ← MAIN_SHADE_BACKGROUND_SELECTED (27, 29) +
        // (78, 5) = (105, 34); (81, 5) ← (108, 34); (79, 6) ← (106, 35).
        XCTAssertEqual(try pixel(composed, 78, 5), [105, 34, 52, 255])
        XCTAssertEqual(try pixel(composed, 81, 5), [108, 34, 52, 255])
        XCTAssertEqual(try pixel(composed, 79, 6), [106, 35, 52, 255])
        // Without `small`: (79, 5) is the background.
        let plain = ClassicMainShade.compose(skin, state())
        XCTAssertEqual(try pixel(plain, 79, 5), [106, 34, 52, 255])
    }

    func testComposeSizeAndDeterminism() throws {
        let skin = try positionalSkin()
        let s = state {
            $0.focused = true
            $0.transport = .playing
            $0.elapsed = 59
            $0.duration = 300
            $0.showsRemaining = true
        }
        let first = ClassicMainShade.compose(skin, s)
        let second = ClassicMainShade.compose(skin, s)
        XCTAssertEqual(first.width, 275)
        XCTAssertEqual(first.height, 14)
        XCTAssertEqual(first.pixels.count, 275 * 14 * 4)
        XCTAssertEqual(first.pixels, second.pixels)
    }

    func testComposeWithoutTitlebarSheet() throws {
        // A skin with only MAIN.BMP: composes without crash — every TITLEBAR sprite is skipped,
        // the strip is the opaque black fill.
        var files = [String: Data]()
        for entry in sheetSizes where entry.0 == .main {
            files[entry.0.fileName] = try positionalSheet(entry.0)
        }
        let skin = try ClassicSkin.parse(ClassicMemorySource(files: files))
        let composed = ClassicMainShade.compose(skin, state())
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 14)
        XCTAssertEqual(try pixel(composed, 0, 0), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 274, 13), [0, 0, 0, 255])
    }
}

// MARK: - Part B: the small visualiser

final class ClassicVisualiserSmallTests: XCTestCase {

    func testSizeAndBackground() throws {
        let colours = twentyFourColours()
        // Off: 38 × 5 of colour 0, no dots.
        let off = ClassicVisualiser.renderSmall(colours, mode: .off, bands: [], samples: [])
        XCTAssertEqual(off.width, ClassicVisualiser.smallSize.width)
        XCTAssertEqual(off.height, ClassicVisualiser.smallSize.height)
        XCTAssertEqual(off.width, 38)
        XCTAssertEqual(off.height, 5)
        XCTAssertEqual(try visPixel(off, 0, 0), 0)
        XCTAssertEqual(try visPixel(off, 37, 4), 0)
        // A dot position (x even, y odd) in the main visualiser's background would be colour 1
        // there; here it is colour 0 too: (2, 1).
        XCTAssertEqual(try visPixel(off, 2, 1), 0)
        // The picture of the empty spectrum and the empty oscilloscope is the same.
        let spectrum = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: [], samples: [])
        XCTAssertEqual(spectrum.pixels, off.pixels)
        let scope = ClassicVisualiser.renderSmall(colours, mode: .oscilloscope, bands: [],
                                                  samples: [])
        XCTAssertEqual(scope.pixels, off.pixels)
    }

    func testSpectrumFullBarRows() throws {
        let colours = twentyFourColours()
        // 38 bands, all 1: every bar is full (h = 5), rows 0…4. The row colours from the top are
        // [4, 8, 11, 14, 17].
        let bands = [Float](repeating: 1, count: 38)
        let picture = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: bands,
                                                    samples: [])
        for x in 0 ..< 38 {
            XCTAssertEqual(try visPixel(picture, x, 0), 4, "column \(x) row 0")
            XCTAssertEqual(try visPixel(picture, x, 1), 8, "column \(x) row 1")
            XCTAssertEqual(try visPixel(picture, x, 2), 11, "column \(x) row 2")
            XCTAssertEqual(try visPixel(picture, x, 3), 14, "column \(x) row 3")
            XCTAssertEqual(try visPixel(picture, x, 4), 17, "column \(x) row 4")
        }
    }

    func testSpectrumHeightsAndResample() throws {
        let colours = twentyFourColours()
        // 30 bands resampled to 38: bar i takes the maximum of the bands with index × 38 / 30 ==
        // i. With more bars than bands each bar takes at most one band:
        // band 0 → 0 × 38 / 30 = 0 → bar 0; band 15 → 570 / 30 = 19 → bar 19; band 29 →
        // 1102 / 30 = 36 (integer division) → bar 36. All other bars are 0.
        // Heights, Int((v × 5).rounded()) with .rounded() half away from zero:
        // 0.9 × 5 = 4.5 → 5 (full); 1.0 → 5; 0.8 × 5 = 4.0 → 4 (rows 1…4).
        var bands = [Float](repeating: 0, count: 30)
        bands[0] = 0.9
        bands[15] = 1.0
        bands[29] = 0.8
        let picture = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: bands,
                                                    samples: [])
        // Bar 0: full, rows 0…4 coloured 4, 8, 11, 14, 17.
        XCTAssertEqual(try visPixel(picture, 0, 0), 4)
        XCTAssertEqual(try visPixel(picture, 0, 4), 17)
        // Bar 19: full.
        XCTAssertEqual(try visPixel(picture, 19, 0), 4)
        XCTAssertEqual(try visPixel(picture, 19, 4), 17)
        // Bar 36: h = 4 — row 0 is empty, rows 1…4 coloured 8, 11, 14, 17.
        XCTAssertEqual(try visPixel(picture, 36, 0), 0)
        XCTAssertEqual(try visPixel(picture, 36, 1), 8)
        XCTAssertEqual(try visPixel(picture, 36, 2), 11)
        XCTAssertEqual(try visPixel(picture, 36, 3), 14)
        XCTAssertEqual(try visPixel(picture, 36, 4), 17)
        // Bars without a band: nothing.
        for x in [1, 18, 20, 35, 37] {
            XCTAssertEqual(try visPixel(picture, x, 4), 0, "bar \(x)")
        }
        // The maximum rule itself needs more bands than bars: 60 bands, two per bar — bar i takes
        // bands 2i and 2i + 1 (2i × 38 / 60 = i, (2i + 1) × 38 / 60 = i for i ≤ 18, and the last
        // bar takes the rest). Bands 0 = 0.4 and 1 = 0.8 give bar 0 the maximum 0.8 → h = 4;
        // bands 2 = 0.95 and 3 = 0.2 give bar 1 the maximum 0.95 → h = 5.
        var wide = [Float](repeating: 0, count: 60)
        wide[0] = 0.4
        wide[1] = 0.8
        wide[2] = 0.95
        wide[3] = 0.2
        let maximised = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: wide,
                                                      samples: [])
        // Bar 0: h = 4, so row 0 is empty and row 1 is colour 8 — the maximum, not the first band.
        XCTAssertEqual(try visPixel(maximised, 0, 0), 0)
        XCTAssertEqual(try visPixel(maximised, 0, 1), 8)
        // Bar 1: full.
        XCTAssertEqual(try visPixel(maximised, 1, 0), 4)
        XCTAssertEqual(try visPixel(maximised, 1, 4), 17)
        // Bar 2 would be 0.2 × 5 = 1.0 → h = 1 if bands 4, 5 were 0.2; they are 0, so bar 2 is
        // empty — the bands of bar 2 are 4 and 5, not 2 and 3.
        XCTAssertEqual(try visPixel(maximised, 2, 4), 0)
    }

    func testSpectrumRoundingBoundaries() throws {
        let colours = twentyFourColours()
        // The heights at the rounding boundaries, one band per bar (38 bands of a single value):
        // 0.1 → Int((0.5).rounded()) = 1 (half away from zero); 0.05 → Int((0.25).rounded()) = 0;
        // 1.5 is outside 0…1 → clamped to 1 → 5.
        let bands: [Float] = [0.05, 0.1] + [Float](repeating: 0, count: 36)
        let picture = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: bands,
                                                    samples: [])
        // Bar 0: 0.05 × 5 = 0.25 → h = 0: nothing.
        XCTAssertEqual(try visPixel(picture, 0, 4), 0)
        // Bar 1: 0.1 × 5 = 0.5 → h = 1: row 4 only, colour 17.
        XCTAssertEqual(try visPixel(picture, 1, 3), 0)
        XCTAssertEqual(try visPixel(picture, 1, 4), 17)
        // Clamping: a band above 1 gives the full bar.
        let over = [Float](repeating: 1.5, count: 38)
        let clamped = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: over,
                                                    samples: [])
        XCTAssertEqual(try visPixel(clamped, 0, 0), 4)
        XCTAssertEqual(try visPixel(clamped, 0, 4), 17)
    }

    func testOscilloscopeSilence() throws {
        let colours = twentyFourColours()
        // Silence (all samples 0): every column's row is Int(((1 − 0) / 2 × 4).rounded()) =
        // Int(2.0) = 2, colour 18, and every line from 2 to 2 is that one pixel.
        let samples = [Float](repeating: 0, count: 38)
        let picture = ClassicVisualiser.renderSmall(colours, mode: .oscilloscope, bands: [],
                                                    samples: samples)
        for x in 0 ..< 38 {
            XCTAssertEqual(try visPixel(picture, x, 2), 18, "column \(x)")
            XCTAssertEqual(try visPixel(picture, x, 1), 0, "column \(x) row 1")
            XCTAssertEqual(try visPixel(picture, x, 3), 0, "column \(x) row 3")
        }
    }

    func testOscilloscopeExtremesAndLines() throws {
        let colours = twentyFourColours()
        // Sample −1 → row Int(((1 + 1) / 2 × 4).rounded()) = 4; sample +1 → row 0; a jump between
        // them draws the whole column. 38 samples: column x takes index x × 38 / 38 = x, so the
        // first half is −1 (rows … 4) and the second half +1 (row 0): the lines at the boundary
        // connect them.
        var samples = [Float](repeating: -1, count: 38)
        for x in 19 ..< 38 { samples[x] = 1 }
        let picture = ClassicVisualiser.renderSmall(colours, mode: .oscilloscope, bands: [],
                                                    samples: samples)
        // Columns 0…18: row 4 only.
        XCTAssertEqual(try visPixel(picture, 0, 4), 18)
        XCTAssertEqual(try visPixel(picture, 18, 4), 18)
        XCTAssertEqual(try visPixel(picture, 0, 0), 0)
        // Column 19: the sample is +1 → row 0, and the line from the previous row 4 to 0 fills
        // rows 0…4.
        for y in 0 ..< 5 {
            XCTAssertEqual(try visPixel(picture, 19, y), 18, "row \(y)")
        }
        // Columns 20…37: row 0 only.
        XCTAssertEqual(try visPixel(picture, 37, 0), 18)
        XCTAssertEqual(try visPixel(picture, 37, 1), 0)
        // Fewer samples than columns: 3 samples, index x × 3 / 38: columns 0…12 take index 0,
        // 13…25 index 1, 26…37 index 2. Samples −1, 0, +1 → rows 4, 2, 0, each with the line to
        // the next: column 12's line runs 4…4 (previous row 4), column 13's runs 2…4.
        let three = ClassicVisualiser.renderSmall(colours, mode: .oscilloscope, bands: [],
                                                  samples: [-1, 0, 1])
        XCTAssertEqual(try visPixel(three, 12, 4), 18)
        XCTAssertEqual(try visPixel(three, 12, 3), 0)
        XCTAssertEqual(try visPixel(three, 13, 2), 18)
        XCTAssertEqual(try visPixel(three, 13, 3), 18)
        XCTAssertEqual(try visPixel(three, 13, 4), 18)
        XCTAssertEqual(try visPixel(three, 25, 2), 18)
        XCTAssertEqual(try visPixel(three, 26, 0), 18)
        XCTAssertEqual(try visPixel(three, 26, 1), 18)
        XCTAssertEqual(try visPixel(three, 26, 2), 18)
        XCTAssertEqual(try visPixel(three, 26, 3), 0)
    }

    func testRenderSmallIsDeterministic() throws {
        let colours = twentyFourColours()
        let bands: [Float] = (0 ..< 30).map { Float($0 % 5) * 0.2 }
        let samples: [Float] = (0 ..< 40).map { Float($0 % 7) * 0.3 - 0.9 }
        let first = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: bands,
                                                  samples: samples)
        let second = ClassicVisualiser.renderSmall(colours, mode: .spectrum, bands: bands,
                                                   samples: samples)
        XCTAssertEqual(first.pixels, second.pixels)
    }
}

// MARK: - Part C: window shapes

final class ClassicShapeTests: XCTestCase {

    func testFullRectangleCoversEveryPixel() throws {
        // The rectangle of the main window: every pixel's centre is inside.
        let polygon = [ClassicPoint(x: 0, y: 0), ClassicPoint(x: 275, y: 0),
                       ClassicPoint(x: 275, y: 116), ClassicPoint(x: 0, y: 116)]
        let mask = try XCTUnwrap(ClassicShape.mask([polygon], width: 275, height: 116))
        XCTAssertEqual(mask.count, 275 * 116)
        // The corner pixels and a sample of the interior: (0, 0), (274, 0), (0, 115), (274, 115),
        // (137, 58).
        for (x, y) in [(0, 0), (274, 0), (0, 115), (274, 115), (137, 58)] {
            XCTAssertTrue(mask[y * 275 + x], "(\(x), \(y))")
        }
    }

    func testNoPolygonsGivesNil() throws {
        XCTAssertNil(ClassicShape.mask([[]], width: 275, height: 116))
        XCTAssertNil(ClassicShape.mask([], width: 275, height: 116))
    }

    func testTriangleInsideAndOutside() throws {
        // The triangle (0, 0), (10, 0), (0, 10): the centres (x + 0.5, y + 0.5) inside are the
        // ones with x + y ≤ 9 — e.g. (0, 0) centre (0.5, 0.5): sum 1; (4, 4) centre (4.5, 4.5):
        // sum 9; (5, 4) centre (5.5, 4.5): sum 10 → outside (the hypotenuse x + y = 10 passes
        // exactly through the centre… (5.5, 4.5) has x + y = 10: the crossing test counts the
        // centre on the edge as inside or outside? The edge from (10, 0) to (0, 10): a ray to the
        // right from (5.5, 4.5) — the edge's x at y = 4.5 is 5.5, and the test uses crossing > x,
        // so 5.5 > 5.5 is false → the crossing is not counted. The other edge (0, 0)-(0, 10) is
        // vertical at x = 0, no crossing to the right. The edge (0, 0)-(10, 0) is at y = 0, the
        // centre's y = 4.5 is not straddled. So no crossings → outside. Good: the boundary case
        // lands outside with strict >.
        let triangle = [ClassicPoint(x: 0, y: 0), ClassicPoint(x: 10, y: 0),
                        ClassicPoint(x: 0, y: 10)]
        let mask = try XCTUnwrap(ClassicShape.mask([triangle], width: 12, height: 12))
        // Inside: (0, 0), (4, 4), (8, 0), (0, 8).
        for (x, y) in [(0, 0), (4, 4), (8, 0), (0, 8)] {
            XCTAssertTrue(mask[y * 12 + x], "(\(x), \(y)) inside")
        }
        // Outside: (5, 4) (the boundary, see above), (6, 5), (11, 0), (0, 11).
        for (x, y) in [(5, 4), (6, 5), (11, 0), (0, 11)] {
            XCTAssertFalse(mask[y * 12 + x], "(\(x), \(y)) outside")
        }
    }

    func testTwoPolygonsAreAUnion() throws {
        // Two disjoint squares: (0, 0)-(3, 3) and (8, 8)-(11, 11).
        let left = [ClassicPoint(x: 0, y: 0), ClassicPoint(x: 3, y: 0),
                    ClassicPoint(x: 3, y: 3), ClassicPoint(x: 0, y: 3)]
        let right = [ClassicPoint(x: 8, y: 8), ClassicPoint(x: 11, y: 8),
                     ClassicPoint(x: 11, y: 11), ClassicPoint(x: 8, y: 11)]
        let mask = try XCTUnwrap(ClassicShape.mask([left, right], width: 12, height: 12))
        XCTAssertTrue(mask[0])                       // (0, 0)
        // A square from 0 to 3 covers the pixels 0…2, as a region fills on screen: (2, 2) is in,
        // (2, 3) is not; the same for the right one, 8…10.
        XCTAssertTrue(mask[2 * 12 + 2])              // (2, 2)
        XCTAssertFalse(mask[3 * 12 + 2])             // (2, 3)
        XCTAssertTrue(mask[8 * 12 + 8])              // (8, 8)
        XCTAssertTrue(mask[10 * 12 + 10])            // (10, 10)
        XCTAssertFalse(mask[11 * 12 + 11])           // (11, 11)
        // Between them: nothing.
        XCTAssertFalse(mask[5 * 12 + 5])
        XCTAssertFalse(mask[0 * 12 + 8])
        // A pixel inside both (an overlap) is true once: the overlapping square (2, 2)-(4, 4)
        // union the left one.
        let overlap = [ClassicPoint(x: 2, y: 2), ClassicPoint(x: 4, y: 2),
                       ClassicPoint(x: 4, y: 4), ClassicPoint(x: 2, y: 4)]
        let union = try XCTUnwrap(ClassicShape.mask([left, overlap], width: 12, height: 12))
        XCTAssertTrue(union[2 * 12 + 2])
        XCTAssertTrue(union[3 * 12 + 3])
        XCTAssertFalse(union[5 * 12 + 2])
    }

    func testConcaveNotchIsExcluded() throws {
        // A 10 × 10 square with a notch cut into its top edge: (0, 0) (3, 0) (3, 5) (6, 5)
        // (6, 0) (9, 0) (9, 9) (0, 9). The notch (x 3…6 above y 5) is outside; the rest is in.
        let notch = [ClassicPoint(x: 0, y: 0), ClassicPoint(x: 3, y: 0),
                     ClassicPoint(x: 3, y: 5), ClassicPoint(x: 6, y: 5),
                     ClassicPoint(x: 6, y: 0), ClassicPoint(x: 9, y: 0),
                     ClassicPoint(x: 9, y: 9), ClassicPoint(x: 0, y: 9)]
        let mask = try XCTUnwrap(ClassicShape.mask([notch], width: 10, height: 10))
        // Inside the notch: (4, 0), (4, 2), (5, 4) — centres (4.5, 0.5), (4.5, 2.5), (5.5, 4.5).
        for (x, y) in [(4, 0), (4, 2), (5, 4)] {
            XCTAssertFalse(mask[y * 10 + x], "(\(x), \(y)) in the notch")
        }
        // Outside the notch, inside the square (pixels 0…8): (1, 0), (8, 0), (4, 6), (0, 8).
        for (x, y) in [(1, 0), (8, 0), (4, 6), (0, 8)] {
            XCTAssertTrue(mask[y * 10 + x], "(\(x), \(y)) in the square")
        }
        // Row 9 and column 9 are past the square's right and bottom edges.
        XCTAssertFalse(mask[9 * 10 + 0])
        XCTAssertFalse(mask[0 * 10 + 9])
    }

    func testDegeneratePolygonContainsNothing() throws {
        // Collinear points: a "polygon" on the line y = 3.
        let line = [ClassicPoint(x: 0, y: 3), ClassicPoint(x: 5, y: 3), ClassicPoint(x: 9, y: 3)]
        let mask = try XCTUnwrap(ClassicShape.mask([line], width: 10, height: 10))
        for index in 0 ..< 100 {
            XCTAssertFalse(mask[index])
        }
        // Two points only: left out as the reference's parser does, so no shape at all.
        let pair = [ClassicPoint(x: 0, y: 0), ClassicPoint(x: 9, y: 9)]
        XCTAssertNil(ClassicShape.mask([pair], width: 10, height: 10))
    }

    func testApplyZeroesOnlyOutside() throws {
        // An opaque 3 × 1 bitmap; the mask true, false, true.
        let bitmap = ClassicBitmap(width: 3, height: 1,
                                   pixels: [10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255])
        let shaped = ClassicShape.apply([true, false, true], to: bitmap)
        XCTAssertEqual(shaped.pixels, [10, 20, 30, 255, 40, 50, 60, 0, 70, 80, 90, 255])
        // The input is not touched.
        XCTAssertEqual(bitmap.pixels, [10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255])
        // A wrong mask size: the bitmap comes back unchanged (same pixels).
        let wrong = ClassicShape.apply([true, false], to: bitmap)
        XCTAssertEqual(wrong.pixels, bitmap.pixels)
        let empty = ClassicShape.apply([], to: bitmap)
        XCTAssertEqual(empty.pixels, bitmap.pixels)
    }

    func testMaskForSkinModes() throws {
        // A skin without REGION.TXT: every mode gives nil.
        let plain = try positionalSkin()
        for mode in ClassicRegionMode.allCases {
            XCTAssertNil(ClassicShape.mask(plain, mode), "\(mode)")
        }
        // A REGION.TXT with a WINDOWSHADE section only (plus the one sheet parse needs):
        // windowShade gives a 275 × 14 mask, the other modes nil.
        let regionTxt = """
        [WINDOWSHADE]
        numpoints=4
        pointlist=0,0 274,0 274,13 0,13

        """
        var files = [String: Data]()
        files[ClassicSheet.main.fileName] = try positionalSheet(.main)
        files["REGION.TXT"] = Data(regionTxt.utf8)
        let shaped = try ClassicSkin.parse(ClassicMemorySource(files: files))
        let shadeMask = try XCTUnwrap(ClassicShape.mask(shaped, .windowShade))
        XCTAssertEqual(shadeMask.count, 275 * 14)
        // The points 0…274 and 0…13 cover the pixels 0…273 and 0…12.
        XCTAssertTrue(shadeMask[0])
        XCTAssertTrue(shadeMask[12 * 275 + 273])
        XCTAssertFalse(shadeMask[13 * 275 + 274])
        XCTAssertNil(ClassicShape.mask(shaped, .normal))
        XCTAssertNil(ClassicShape.mask(shaped, .equalizer))
        XCTAssertNil(ClassicShape.mask(shaped, .equalizerShade))
    }

    func testLargeCoordinatesDoNotCrash() throws {
        // Points at ±4096: the crossing products must not overflow. A square from (−4096, −4096)
        // to (4096, 4096) covers every centre of a small mask; a mask entirely outside (the
        // triangle (4000, 4000), (4090, 4000), (4000, 4090) against a 10 × 10 mask) covers
        // nothing.
        let big = [ClassicPoint(x: -4096, y: -4096), ClassicPoint(x: 4096, y: -4096),
                   ClassicPoint(x: 4096, y: 4096), ClassicPoint(x: -4096, y: 4096)]
        let mask = try XCTUnwrap(ClassicShape.mask([big], width: 10, height: 10))
        for index in 0 ..< 100 {
            XCTAssertTrue(mask[index])
        }
        let far = [ClassicPoint(x: 4000, y: 4000), ClassicPoint(x: 4090, y: 4000),
                   ClassicPoint(x: 4000, y: 4090)]
        let outside = try XCTUnwrap(ClassicShape.mask([far], width: 10, height: 10))
        for index in 0 ..< 100 {
            XCTAssertFalse(outside[index])
        }
        // A polygon straddling the whole mask with a hole at ±4096 vertices: nothing crashes and
        // the centres inside are true.
        let ring = [ClassicPoint(x: -4096, y: 0), ClassicPoint(x: 4096, y: 0),
                    ClassicPoint(x: 4096, y: 4096), ClassicPoint(x: -4096, y: 4096)]
        let half = try XCTUnwrap(ClassicShape.mask([ring], width: 10, height: 10))
        // Every centre (x + 0.5, y + 0.5) has y ≥ 0.5 > 0 and y < 4096.5, x between −4096 and
        // 4096: all inside.
        for index in 0 ..< 100 {
            XCTAssertTrue(half[index])
        }
    }
}