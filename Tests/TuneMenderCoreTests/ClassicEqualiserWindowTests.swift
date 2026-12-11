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

// MARK: - The sheets (sizes and blues copied from ClassicMainWindowTests.swift, proven there)

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits: the largest x + width and the largest y + height of the sprites of the sheet in
/// ClassicSpriteCatalog. EQMAIN is 275 × 315 because of EQ_PREAMP_LINE (y 314 + 1).
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// The blue constant of each sheet in the positional encoding below. The two sheets the
/// equaliser reads are EQ_EX (48) and EQMAIN (49).
private let sheetBlues: [ClassicSheet: UInt8] = [
    .balance: 40, .cbuttons: 41, .main: 42, .monoster: 43, .numbers: 44, .numsEx: 45,
    .playpaus: 46, .pledit: 47, .eqEx: 48, .eqmain: 49, .posbar: 50, .shufrep: 51,
    .titlebar: 52, .volume: 53, .text: 54,
]

/// A sheet whose pixels encode their own position: a pixel read back from a source (x, y) of the
/// sheet is then (x, y, blue, 255), which tells exactly which sheet and which source pixel landed
/// at a destination. Remember the wrap: red = x & 0xFF and green = y & 0xFF, so a source y of 300
/// reads as 44.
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

/// The rows of a positional sheet, top-down: blue = the constant, green = y & 0xFF, red =
/// x & 0xFF (the file stores blue, green, red).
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

/// The pixel of a bitmap as Ints: (red, green, blue, alpha).
private func pixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> [Int] {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    return [Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)]
}

/// The default equaliser state, with the pieces a test wants changed.
private func eqState(_ configure: (inout ClassicEqualiserState) -> Void = { _ in })
    -> ClassicEqualiserState {
    var s = ClassicEqualiserState()
    configure(&s)
    return s
}

/// The positional EQMAIN sheet at a smaller height: every sprite of the catalogue still fits
/// (its largest extent is y 294 + 19 = 313) except EQ_PREAMP_LINE (y 314), whose sprite then does
/// not fit and is skipped silently.
private func shortEqMainSheet() throws -> Data {
    BMP24.build(width: 275, height: 313,
                rows: positionalRows(width: 275, height: 313, blue: 49))
}

final class ClassicEqualiserWindowTests: XCTestCase {

    // MARK: The pure functions

    func testSliderFrame() throws {
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(0), 0)
        // 0.5 × 27 = 13.5, rounded away from zero.
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(0.5), 14)
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(1), 27)
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(-3), 0)
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(5), 27)
        XCTAssertEqual(ClassicEqualiserWindow.sliderFrame(.nan), 0)
    }

    func testThumbY() throws {
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(1), 38)
        // 38 + ((1 − 0.5) × 51).rounded() = 38 + 25.5 → 38 + 26.
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(0.5), 64)
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(0), 89)
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(-2), 89)
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(4), 38)
        XCTAssertEqual(ClassicEqualiserWindow.thumbY(.nan), 38)
    }

    func testSliderValueVertical() throws {
        // The track is rows 38…100 (63 tall): the bottom row is 0, the top row 1, over the
        // 62-pixel span; the middle (0.5) snaps within ±0.04.
        let top = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: 0, y: 38))
        XCTAssertEqual(top, 1, accuracy: 0.0001)
        let bottom = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: 0, y: 100))
        XCTAssertEqual(bottom, 0, accuracy: 0.0001)
        let middle = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: 0, y: 69))
        XCTAssertEqual(middle, 0.5, accuracy: 0.0001)
        // 32/62 ≈ 0.5161: within ±0.04 of 0.5, snapped.
        let nearMiddle = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: 0, y: 68))
        XCTAssertEqual(nearMiddle, 0.5, accuracy: 0.0001)
        // 64/62 clamps to 1; −2/62 clamps to 0. x does not matter.
        let clampedTop = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: 999, y: 36))
        XCTAssertEqual(clampedTop, 1, accuracy: 0.0001)
        let clampedBottom = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.preamp, x: -5, y: 102))
        XCTAssertEqual(clampedBottom, 0, accuracy: 0.0001)
        // The bands behave the same (band 3 sits at x 132…145, rows 38…100).
        let bandTop = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.band(3), x: 132, y: 38))
        XCTAssertEqual(bandTop, 1, accuracy: 0.0001)
        let bandBottom = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.band(3), x: 145, y: 100))
        XCTAssertEqual(bandBottom, 0, accuracy: 0.0001)
        let bandMiddle = try XCTUnwrap(ClassicEqualiserWindow.sliderValue(.band(3), x: 139, y: 69))
        XCTAssertEqual(bandMiddle, 0.5, accuracy: 0.0001)
        // Out-of-range bands and the other controls have no slider value.
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.band(10), x: 0, y: 38))
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.band(-1), x: 0, y: 38))
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.on, x: 14, y: 18))
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.titleBar, x: 100, y: 5))
    }

    func testSliderValueShade() throws {
        // Volume: x 61…158 (97 wide), 0 at the left, 1 at the right, clamped.
        let volumeLeft = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeVolume, x: 61, y: 4))
        XCTAssertEqual(volumeLeft, 0, accuracy: 0.0001)
        let volumeRight = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeVolume, x: 158, y: 4))
        XCTAssertEqual(volumeRight, 1, accuracy: 0.0001)
        let volumeClampLow = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeVolume, x: 0, y: 4))
        XCTAssertEqual(volumeClampLow, 0, accuracy: 0.0001)
        let volumeClampHigh = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeVolume, x: 300, y: 4))
        XCTAssertEqual(volumeClampHigh, 1, accuracy: 0.0001)
        // Balance: x 164…207 (43 wide), −1 at the left, 1 at the right, snapped to 0 within
        // ±0.08 like the main window's.
        let balanceLeft = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeBalance, x: 164, y: 4))
        XCTAssertEqual(balanceLeft, -1, accuracy: 0.0001)
        let balanceRight = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeBalance, x: 207, y: 4))
        XCTAssertEqual(balanceRight, 1, accuracy: 0.0001)
        let balanceMiddle = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeBalance, x: 185, y: 4))
        XCTAssertEqual(balanceMiddle, 0, accuracy: 0.0001)
        // x 186 is 1/43 ≈ 0.0233 from the middle: snapped to 0.
        let balanceSnap = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeBalance, x: 186, y: 4))
        XCTAssertEqual(balanceSnap, 0, accuracy: 0.0001)
        // x 188 is 5/43 ≈ 0.1163: outside the snap.
        let balanceNoSnap = try XCTUnwrap(
            ClassicEqualiserWindow.sliderValue(.shadeBalance, x: 188, y: 4))
        XCTAssertGreaterThan(balanceNoSnap, 0.1)
        // The full-form controls have no shade slider value here (and the shade ones none in
        // the full form — sliderValue does not take the form, so both are simply nil or not).
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.on, x: 14, y: 18))
        XCTAssertNil(ClassicEqualiserWindow.sliderValue(.shade, x: 254, y: 3))
    }

    func testCurve() throws {
        // All bands equal: the spline is flat. 0.5 is 9 (the middle), 1.0 is 0 (top), 0.0 is 18.
        let flat = ClassicEqualiserWindow.curve(Array(repeating: 0.5, count: 10))
        XCTAssertEqual(flat.count, 109)
        XCTAssertEqual(flat, Array(repeating: 9, count: 109))
        XCTAssertEqual(ClassicEqualiserWindow.curve(Array(repeating: 1.0, count: 10)),
                       Array(repeating: 0, count: 109))
        XCTAssertEqual(ClassicEqualiserWindow.curve(Array(repeating: 0.0, count: 10)),
                       Array(repeating: 18, count: 109))
        // A falling ramp of bands (band i at 1 − i/9): the points (12 i, (1 − band) × 18) are
        // collinear on y = 2 x / 12, the natural spline's second derivatives are all zero and it
        // is the line itself, so the heights are the line's rounded values: from 0 at x 0 to 18
        // at x 108, never going backwards.
        let falling = ClassicEqualiserWindow.curve((0...9).map { 1.0 - Double($0) / 9.0 })
        XCTAssertEqual(falling.count, 109)
        XCTAssertEqual(falling.first, 0)
        XCTAssertEqual(falling.last, 18)
        for x in 1..<109 {
            XCTAssertGreaterThanOrEqual(falling[x], falling[x - 1])
        }
        // The mirror image (bands rising 0→1) falls from 18 to 0.
        let rising = ClassicEqualiserWindow.curve((0...9).map { Double($0) / 9.0 })
        XCTAssertEqual(rising.first, 18)
        XCTAssertEqual(rising.last, 0)
        for x in 1..<109 {
            XCTAssertLessThanOrEqual(rising[x], rising[x - 1])
        }
        // Fewer than two bands: a flat curve at 9, nothing to crash on.
        XCTAssertEqual(ClassicEqualiserWindow.curve([]), Array(repeating: 9, count: 109))
        XCTAssertEqual(ClassicEqualiserWindow.curve([0.5]), Array(repeating: 9, count: 109))
    }

    func testFrameOf() throws {
        // The title bar, shade and close buttons exist in both forms.
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .titleBar, shaded: false),
                       ClassicRect(x: 0, y: 0, width: 275, height: 14))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .titleBar, shaded: true),
                       ClassicRect(x: 0, y: 0, width: 275, height: 14))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .shade, shaded: false),
                       ClassicRect(x: 254, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .shade, shaded: true),
                       ClassicRect(x: 254, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .close, shaded: false),
                       ClassicRect(x: 264, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .close, shaded: true),
                       ClassicRect(x: 264, y: 3, width: 9, height: 9))
        // The full-form controls.
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .on, shaded: false),
                       ClassicRect(x: 14, y: 18, width: 26, height: 12))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .on, shaded: true))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .auto, shaded: false),
                       ClassicRect(x: 40, y: 18, width: 32, height: 12))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .auto, shaded: true))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .presets, shaded: false),
                       ClassicRect(x: 217, y: 18, width: 44, height: 12))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .presets, shaded: true))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .preamp, shaded: false),
                       ClassicRect(x: 21, y: 38, width: 14, height: 63))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .preamp, shaded: true))
        // The bands: 78 + 18 × i, and nothing outside 0…9.
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .band(0), shaded: false),
                       ClassicRect(x: 78, y: 38, width: 14, height: 63))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .band(3), shaded: false),
                       ClassicRect(x: 132, y: 38, width: 14, height: 63))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .band(9), shaded: false),
                       ClassicRect(x: 240, y: 38, width: 14, height: 63))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .band(3), shaded: true))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .band(10), shaded: false))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .band(-1), shaded: false))
        // The shade-form controls.
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .shadeVolume, shaded: false))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .shadeVolume, shaded: true),
                       ClassicRect(x: 61, y: 4, width: 97, height: 6))
        XCTAssertNil(ClassicEqualiserWindow.frame(of: .shadeBalance, shaded: false))
        XCTAssertEqual(ClassicEqualiserWindow.frame(of: .shadeBalance, shaded: true),
                       ClassicRect(x: 164, y: 4, width: 43, height: 6))
    }

    func testControlAtPoints() throws {
        // Full form: every control at a point inside its rectangle, and the title-bar fallback.
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 254, 3, shaded: false), .shade)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 264, 3, shaded: false), .close)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 14, 18, shaded: false), .on)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 40, 18, shaded: false), .auto)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 217, 18, shaded: false), .presets)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 21, 38, shaded: false), .preamp)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 78, 38, shaded: false), .band(0))
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 132, 38, shaded: false), .band(3))
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 240, 38, shaded: false), .band(9))
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 100, 5, shaded: false), .titleBar)
        // Nothing: the graph is not a control, and the points outside the window are not either.
        XCTAssertNil(ClassicEqualiserWindow.control(at: 100, 25, shaded: false))
        XCTAssertNil(ClassicEqualiserWindow.control(at: 5, 50, shaded: false))
        XCTAssertNil(ClassicEqualiserWindow.control(at: -1, 5, shaded: false))
        XCTAssertNil(ClassicEqualiserWindow.control(at: 5, 116, shaded: false))
        // Shaded form: the whole strip is title bar except the three buttons and the two
        // sliders; outside the 14-tall window there is nothing.
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 254, 3, shaded: true), .shade)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 264, 3, shaded: true), .close)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 61, 4, shaded: true), .shadeVolume)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 164, 4, shaded: true), .shadeBalance)
        // (100, 5) lies on the volume slider (61…157); the bare strip is left of it.
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 100, 5, shaded: true), .shadeVolume)
        XCTAssertEqual(ClassicEqualiserWindow.control(at: 30, 5, shaded: true), .titleBar)
        XCTAssertNil(ClassicEqualiserWindow.control(at: 5, 50, shaded: true))
        XCTAssertNil(ClassicEqualiserWindow.control(at: 5, 14, shaded: true))
        XCTAssertNil(ClassicEqualiserWindow.control(at: 300, 5, shaded: true))
    }

    // MARK: Composing the full form

    func testComposeBackgroundAndTitleBar() throws {
        let skin = try positionalSkin()
        // The background: EQ_WINDOW_BACKGROUND (eqmain 0,0) covers the whole window; a point no
        // other sprite reaches keeps its source pixel (200, 60) → red 200, green 60, blue 49.
        let composed = ClassicEqualiserWindow.compose(skin, eqState())
        XCTAssertEqual(try pixel(composed, 200, 60), [200, 60, 49, 255])
        // The focused title bar: EQ_TITLE_BAR_SELECTED (eqmain 0,134) at (0,0); (100, 5) reads
        // source (100, 139).
        XCTAssertEqual(try pixel(composed, 100, 5), [100, 139, 49, 255])
        // Unfocused: EQ_TITLE_BAR (eqmain 0,149); (100, 5) reads source (100, 154).
        let unfocused = ClassicEqualiserWindow.compose(
            skin, eqState { $0.focused = false })
        XCTAssertEqual(try pixel(unfocused, 100, 5), [100, 154, 49, 255])
        XCTAssertNotEqual(try pixel(composed, 100, 5), try pixel(unfocused, 100, 5))
    }

    func testComposeWindowButtonsPressed() throws {
        let skin = try positionalSkin()
        // Close pressed: EQ_CLOSE_BUTTON_ACTIVE (eqmain 0,125) at (264,3); (265, 4) reads source
        // (1, 126).
        let closePressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.pressed = .close })
        XCTAssertEqual(try pixel(closePressed, 265, 4), [1, 126, 49, 255])
        // Shade pressed: EQ_MAXIMIZE_BUTTON_ACTIVE (eqEx 1,38) at (254,3); (255, 4) reads
        // source (2, 39).
        let shadePressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.pressed = .shade })
        XCTAssertEqual(try pixel(shadePressed, 255, 4), [2, 39, 48, 255])
        // Without EQ_EX: EQ_MAXIMIZE_BUTTON_ACTIVE_FALLBACK (eqmain 254,152); (255, 4) reads
        // (255, 153).
        let withoutEx = try positionalSkin(missing: [.eqEx])
        let fallback = ClassicEqualiserWindow.compose(withoutEx, eqState { $0.pressed = .shade })
        XCTAssertEqual(try pixel(fallback, 255, 4), [255, 153, 49, 255])
        // Not pressed: the title bar shows through at the close button (it covers the whole
        // top strip): EQ_TITLE_BAR_SELECTED (eqmain 0,134) at (0,0); (265, 4) reads source
        // (265, 138), red 265 & 0xFF = 9.
        let plain = ClassicEqualiserWindow.compose(skin, eqState())
        XCTAssertEqual(try pixel(plain, 265, 4), [9, 138, 49, 255])
        XCTAssertNotEqual(try pixel(closePressed, 265, 4), try pixel(plain, 265, 4))
    }

    func testComposeOnAutoPresets() throws {
        let skin = try positionalSkin()
        // On lit: EQ_ON_BUTTON_SELECTED (eqmain 69,119) at (14,18); (15, 19) reads source
        // (70, 120).
        let onLit = ClassicEqualiserWindow.compose(skin, eqState { $0.on = true })
        XCTAssertEqual(try pixel(onLit, 15, 19), [70, 120, 49, 255])
        // On not lit: EQ_ON_BUTTON (eqmain 10,119); (15, 19) reads source (11, 120).
        let plain = ClassicEqualiserWindow.compose(skin, eqState())
        XCTAssertEqual(try pixel(plain, 15, 19), [11, 120, 49, 255])
        XCTAssertNotEqual(try pixel(onLit, 15, 19), try pixel(plain, 15, 19))
        // On pressed: EQ_ON_BUTTON_SELECTED_DEPRESSED (eqmain 187,119); (15, 19) reads source
        // (188, 120).
        let onPressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.on = true; $0.pressed = .on })
        XCTAssertEqual(try pixel(onPressed, 15, 19), [188, 120, 49, 255])
        // Auto lit: EQ_AUTO_BUTTON_SELECTED (eqmain 95,119) at (40,18); (41, 19) reads source
        // (96, 120). Auto plain: EQ_AUTO_BUTTON (eqmain 36,119); source (37, 120).
        let autoLit = ClassicEqualiserWindow.compose(skin, eqState { $0.auto = true })
        XCTAssertEqual(try pixel(autoLit, 41, 19), [96, 120, 49, 255])
        XCTAssertEqual(try pixel(plain, 41, 19), [37, 120, 49, 255])
        XCTAssertNotEqual(try pixel(autoLit, 41, 19), try pixel(plain, 41, 19))
        // Presets pressed: EQ_PRESETS_BUTTON_SELECTED (eqmain 224,176) at (217,18); (218, 19)
        // reads source (225, 177).
        let presetsPressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.pressed = .presets })
        XCTAssertEqual(try pixel(presetsPressed, 218, 19), [225, 177, 49, 255])
    }

    func testComposeGraphBackgroundPreampLineAndCurve() throws {
        let skin = try positionalSkin()
        let composed = ClassicEqualiserWindow.compose(skin, eqState())
        // The graph background: EQ_GRAPH_BACKGROUND (eqmain 0,294) at (86,17); (87, 18) reads
        // source (1, 295) — green wraps: 295 & 0xFF = 39.
        XCTAssertEqual(try pixel(composed, 87, 18), [1, 39, 49, 255])
        // The preamp line at its default 0.5: row 17 + 9 = 26; EQ_PREAMP_LINE (eqmain 0,314);
        // (87, 26) reads source (1, 314) — green wraps: 314 & 0xFF = 58. (At x 88 the curve
        // paints over the line; see below.)
        XCTAssertEqual(try pixel(composed, 87, 26), [1, 58, 49, 255])
        // The curve pixel at x 0 (graph x 88), row 9 for the flat default: EQ_GRAPH_LINE_COLORS
        // (eqmain 115,294), row 9 → source (115, 303): red 115, green 303 & 0xFF = 47.
        XCTAssertEqual(try pixel(composed, 88, 26), [115, 47, 49, 255])
        // Preamp at 1.0: the line sits at row 17; (87, 17) reads source (1, 314).
        let fullPreamp = ClassicEqualiserWindow.compose(skin, eqState { $0.preamp = 1.0 })
        XCTAssertEqual(try pixel(fullPreamp, 87, 17), [1, 58, 49, 255])
    }

    func testComposeCurveFallsBackToGreen() throws {
        // EQMAIN shortened to 313 rows: EQ_PREAMP_LINE (y 314) no longer fits and is skipped;
        // EQ_GRAPH_LINE_COLORS (y 294…312) still does, so the curve keeps its own colours.
        let shortSkin = try positionalSkin(overrides: [(.eqmain, try shortEqMainSheet())])
        let composed = ClassicEqualiserWindow.compose(shortSkin, eqState())
        // The graph background still paints (source (1, 295) → green 39).
        XCTAssertEqual(try pixel(composed, 87, 18), [1, 39, 49, 255])
        // The curve pixel at (88, 26) still comes from EQ_GRAPH_LINE_COLORS row 9.
        XCTAssertEqual(try pixel(composed, 88, 26), [115, 47, 49, 255])
        // The preamp line is gone: (87, 26) shows the graph background instead, source
        // (1, 294 + 9) = (1, 303), green 303 & 0xFF = 47.
        XCTAssertEqual(try pixel(composed, 87, 26), [1, 47, 49, 255])

        // With the line colours missing too (a sheet too short even for them), the curve falls
        // back to (0, 255, 0). 293 rows: EQ_GRAPH_LINE_COLORS (y 294) no longer fits.
        let noColors = try BMP24.build(width: 275, height: 293,
                                       rows: positionalRows(width: 275, height: 293, blue: 49))
        let bareSkin = try positionalSkin(overrides: [(.eqmain, noColors)])
        let bare = ClassicEqualiserWindow.compose(bareSkin, eqState())
        XCTAssertEqual(try pixel(bare, 88, 26), [0, 255, 0, 255])
    }

    func testComposeBandSliders() throws {
        let skin = try positionalSkin()
        // Band 3 (x 132…145) at value 1.0: frame 27 → the background patch is cut from EQMAIN
        // (13 + 13 × 15, 164 + 65) = (208, 229); the thumb (EQ_SLIDER_THUMB, eqmain 0,164) sits
        // at (133, 38).
        var bands = [Double](repeating: 0.5, count: 10)
        bands[3] = 1.0
        let composed = ClassicEqualiserWindow.compose(skin, eqState { $0.bands = bands })
        // The thumb (eqmain 0,164) sits at (133, 38) and covers (133…143, 38…48): (135, 40)
        // reads its source (0 + 2, 164 + 2) = (2, 166).
        XCTAssertEqual(try pixel(composed, 135, 40), [2, 166, 49, 255])
        // Outside the thumb, the background frame shows. (132, 40) is the frame's first column
        // (the thumb starts at x 133): source (208, 229 + 2) = (208, 231).
        XCTAssertEqual(try pixel(composed, 132, 40), [208, 231, 49, 255])
        // (145, 40) is the frame's last column (the thumb ends at x 143): source (208 + 13,
        // 231) = (221, 231). (135, 55) is below the thumb (which ends at y 48): source
        // (208 + 3, 229 + 17) = (211, 246).
        XCTAssertEqual(try pixel(composed, 145, 40), [221, 231, 49, 255])
        XCTAssertEqual(try pixel(composed, 135, 55), [211, 246, 49, 255])
        // Dragging band 3: the thumb is EQ_SLIDER_THUMB_SELECTED (eqmain 0,176) instead;
        // (135, 40) reads its source (2, 176 + 2) = (2, 178).
        let dragging = ClassicEqualiserWindow.compose(
            skin, eqState { $0.bands = bands; $0.dragging = .band(3) })
        XCTAssertEqual(try pixel(dragging, 135, 40), [2, 178, 49, 255])
        // The preamp at its default 0.5: frame 14, the first of the second row → patch from
        // (13, 164 + 65) = (13, 229); the thumb at (22, 64) covers (22…32, 64…74): (25, 66) reads
        // the thumb's source (3, 166); (21, 66) (left of the thumb) reads the frame's source
        // (13, 229 + 28) = (13, 257), green 257 & 0xFF = 1; (34, 66) reads (26, 257).
        let plain = ClassicEqualiserWindow.compose(skin, eqState())
        XCTAssertEqual(try pixel(plain, 25, 66), [3, 166, 49, 255])
        XCTAssertEqual(try pixel(plain, 21, 66), [13, 1, 49, 255])
        XCTAssertEqual(try pixel(plain, 34, 66), [26, 1, 49, 255])
    }

    func testComposeSkinWithoutEqMain() throws {
        // No EQMAIN: nothing from the full form's own sheet paints, but the compose must not
        // crash and the canvas stays opaque black.
        let skin = try positionalSkin(missing: [.eqmain])
        let composed = ClassicEqualiserWindow.compose(skin, eqState())
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 116)
        XCTAssertEqual(try pixel(composed, 200, 60), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 100, 5), [0, 0, 0, 255])
        // The curve still paints with its fallback colour (no EQ_GRAPH_LINE_COLORS either).
        XCTAssertEqual(try pixel(composed, 88, 26), [0, 255, 0, 255])
        // With EQ_EX present, a shaded compose still works (covered below); here the full form
        // simply keeps its black background.
    }

    func testComposeIsDeterministic() throws {
        let skin = try positionalSkin()
        var bands = [Double](repeating: 0.5, count: 10)
        bands[0] = 0.25
        bands[9] = 0.75
        let state = eqState { $0.on = true; $0.bands = bands; $0.pressed = .close }
        let a = ClassicEqualiserWindow.compose(skin, state)
        let b = ClassicEqualiserWindow.compose(skin, state)
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        XCTAssertEqual(a.pixels, b.pixels)
    }

    // MARK: Composing the shade form

    func testComposeShade() throws {
        let skin = try positionalSkin()
        let shaded = ClassicEqualiserWindow.compose(skin, eqState { $0.shaded = true })
        XCTAssertEqual(shaded.width, 275)
        XCTAssertEqual(shaded.height, 14)
        // The focused shade background: EQ_SHADE_BACKGROUND_SELECTED (eqEx 0,0) at (0,0);
        // (100, 5) reads source (100, 5), blue 48.
        XCTAssertEqual(try pixel(shaded, 100, 5), [100, 5, 48, 255])
        // Unfocused: EQ_SHADE_BACKGROUND (eqEx 0,15); (100, 5) reads source (100, 20).
        let unfocused = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.focused = false })
        XCTAssertEqual(try pixel(unfocused, 100, 5), [100, 20, 48, 255])
        XCTAssertNotEqual(try pixel(shaded, 100, 5), try pixel(unfocused, 100, 5))
    }

    func testComposeShadeVolumeThumb() throws {
        let skin = try positionalSkin()
        // Volume 0.1: LEFT thumb (eqEx 1,30) at x 61 + 9 = 70, drawn at y 4; (70, 4) is its
        // first pixel: source (1, 30).
        let low = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.volume = 0.1 })
        XCTAssertEqual(try pixel(low, 70, 4), [1, 30, 48, 255])
        // Volume 0.5: CENTER thumb (eqEx 4,30) at x 61 + 47 = 108; (108, 4) reads source (4, 30).
        let middle = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.volume = 0.5 })
        XCTAssertEqual(try pixel(middle, 108, 4), [4, 30, 48, 255])
        // Volume 0.9: RIGHT thumb (eqEx 7,30) at x 61 + 85 = 146; (146, 4) reads source (7, 30).
        let high = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.volume = 0.9 })
        XCTAssertEqual(try pixel(high, 146, 4), [7, 30, 48, 255])
        // The three thumbs differ.
        XCTAssertNotEqual(try pixel(low, 70, 4), try pixel(middle, 108, 4))
    }

    func testComposeShadeButtons() throws {
        let skin = try positionalSkin()
        // Close pressed: EQ_SHADE_CLOSE_BUTTON_ACTIVE (eqEx 11,47) at (264,3); (265, 4) reads
        // source (12, 48).
        let closePressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.pressed = .close })
        XCTAssertEqual(try pixel(closePressed, 265, 4), [12, 48, 48, 255])
        // Close plain: EQ_SHADE_CLOSE_BUTTON (eqEx 11,38); (265, 4) reads source (12, 39).
        let plain = ClassicEqualiserWindow.compose(skin, eqState { $0.shaded = true })
        XCTAssertEqual(try pixel(plain, 265, 4), [12, 39, 48, 255])
        XCTAssertNotEqual(try pixel(closePressed, 265, 4), try pixel(plain, 265, 4))
        // Shade (restore) pressed: EQ_MINIMIZE_BUTTON_ACTIVE (eqEx 1,47) at (254,3); (255, 4)
        // reads source (2, 48).
        let shadePressed = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.pressed = .shade })
        XCTAssertEqual(try pixel(shadePressed, 255, 4), [2, 48, 48, 255])
        // Balance thumb at −1: LEFT (eqEx 11,30) at x 164 + 0 = 164, drawn at y 4; (164, 4)
        // reads source (11, 30).
        let leftBalance = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.balance = -1 })
        XCTAssertEqual(try pixel(leftBalance, 164, 4), [11, 30, 48, 255])
        // Balance thumb at 1: RIGHT (eqEx 17,30) at x 164 + 40 = 204; (204, 4) reads source
        // (17, 30).
        let rightBalance = ClassicEqualiserWindow.compose(
            skin, eqState { $0.shaded = true; $0.balance = 1 })
        XCTAssertEqual(try pixel(rightBalance, 204, 4), [17, 30, 48, 255])
    }

    func testComposeShadeWithoutEqEx() throws {
        // No EQ_EX: the shade form keeps its opaque black canvas and does not crash.
        let skin = try positionalSkin(missing: [.eqEx])
        let composed = ClassicEqualiserWindow.compose(skin, eqState { $0.shaded = true })
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 14)
        XCTAssertEqual(try pixel(composed, 100, 5), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 265, 4), [0, 0, 0, 255])
    }
}
