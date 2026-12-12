import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - A minimal BMP writer (copied from ClassicEqualiserWindowTests.swift, proven there)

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

// MARK: - The sheets (sizes and blues copied from ClassicEqualiserWindowTests.swift, proven there)

/// The file sizes of every sheet at the size of its largest sprite extent, so that every sprite
/// fits: the largest x + width and the largest y + height of the sprites of the sheet in
/// ClassicSpriteCatalog. PLEDIT is 280 × 186 because of PLAYLIST_REMOVE_MISC (y 168 + 18); its
/// largest x extent is PLAYLIST_LIST_BAR (250 + 3), so 280 is enough.
private let sheetSizes: [(ClassicSheet, width: Int, height: Int)] = [
    (.balance, 47, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 56, 24),
    (.numbers, 90, 13), (.numsEx, 108, 13), (.playpaus, 48, 9), (.pledit, 280, 186),
    (.eqEx, 275, 56), (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 75, 85),
    (.titlebar, 344, 86), (.volume, 68, 433), (.text, 155, 18),
]

/// The blue constant of each sheet in the positional encoding below. The playlist reads only
/// PLEDIT (47), so every pixel of the composed picture carries blue 47 wherever a sprite landed,
/// and the other sheets' blues (40…46, 48…54) never appear.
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

/// The default playlist state, with the pieces a test wants changed.
private func playlistState(_ configure: (inout ClassicPlaylistState) -> Void = { _ in })
    -> ClassicPlaylistState {
    var s = ClassicPlaylistState()
    configure(&s)
    return s
}

final class ClassicPlaylistWindowTests: XCTestCase {

    // MARK: The size

    func testSizeStepsAndPixels() throws {
        let zero = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
        XCTAssertEqual(zero.width, 275)
        XCTAssertEqual(zero.height, 116)
        // One step each way: 275 + 25 and 116 + 29.
        let one = ClassicPlaylistSize(widthSteps: 1, heightSteps: 1)
        XCTAssertEqual(one.width, 300)
        XCTAssertEqual(one.height, 145)
        // Two by three: 275 + 50 and 116 + 87.
        let twoThree = ClassicPlaylistSize(widthSteps: 2, heightSteps: 3)
        XCTAssertEqual(twoThree.width, 325)
        XCTAssertEqual(twoThree.height, 203)
        // Three steps wide: the visualiser background's step.
        let three = ClassicPlaylistSize(widthSteps: 3, heightSteps: 0)
        XCTAssertEqual(three.width, 350)
        XCTAssertEqual(three.height, 116)
        // Negative steps become 0.
        let negative = ClassicPlaylistSize(widthSteps: -4, heightSteps: -1)
        XCTAssertEqual(negative.widthSteps, 0)
        XCTAssertEqual(negative.heightSteps, 0)
        XCTAssertEqual(negative, zero)
        // The steps are clamped, so the arithmetic of width and height cannot overflow.
        let huge = ClassicPlaylistSize(widthSteps: Int.max, heightSteps: Int.max)
        XCTAssertLessThan(huge.widthSteps, Int.max)
        XCTAssertGreaterThan(huge.width, 0)
        XCTAssertGreaterThan(huge.height, 0)
    }

    func testNearest() throws {
        // Exactly a whole step.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 275, height: 116),
                       ClassicPlaylistSize(widthSteps: 0, heightSteps: 0))
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 300, height: 145),
                       ClassicPlaylistSize(widthSteps: 1, heightSteps: 1))
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 325, height: 203),
                       ClassicPlaylistSize(widthSteps: 2, heightSteps: 3))
        // Rounded to the nearest step: 287 is 12/25 = 0.48 of a step above 275 and 130 is 14/29 ≈
        // 0.483 above 116, so both round down; 288 (13/25 = 0.52) and 131 (15/29 ≈ 0.517) round up.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 287, height: 130),
                       ClassicPlaylistSize(widthSteps: 0, heightSteps: 0))
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 288, height: 131),
                       ClassicPlaylistSize(widthSteps: 1, heightSteps: 1))
        // 301 × 146: 26/25 = 1.04 and 30/29 ≈ 1.034, both round to 1 × 1.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 301, height: 146),
                       ClassicPlaylistSize(widthSteps: 1, heightSteps: 1))
        // The two axes round independently: 287 wide stays at 0 steps, 146 high takes 1.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 287, height: 146),
                       ClassicPlaylistSize(widthSteps: 0, heightSteps: 1))
        // Below the base: clamped to 0 steps.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 100, height: 20),
                       ClassicPlaylistSize(widthSteps: 0, heightSteps: 0))
        // A huge wanted size: no trap, and the steps stay inside Int.
        let huge = ClassicPlaylistSize.nearest(width: Int.max, height: Int.max)
        XCTAssertLessThan(huge.widthSteps, Int.max)
        XCTAssertLessThan(huge.heightSteps, Int.max)
        // 100 000 wide is exactly (100 000 − 275)/25 = 3989 steps; 100 000 high is
        // (100 000 − 116)/29 = 3444.27… → 3444.
        XCTAssertEqual(ClassicPlaylistSize.nearest(width: 100_000, height: 100_000),
                       ClassicPlaylistSize(widthSteps: 3989, heightSteps: 3444))
        // Nearest is the inverse of the steps for whole-step sizes.
        let roundTrip: [(Int, Int)] = [(1, 0), (0, 2), (4, 5)]
        for steps in roundTrip {
            let size = ClassicPlaylistSize(widthSteps: steps.0, heightSteps: steps.1)
            XCTAssertEqual(ClassicPlaylistSize.nearest(width: size.width, height: size.height), size)
        }
    }

    // MARK: The rows (drawn by the app)

    func testRowsAreaAndVisibleRows() throws {
        // 0×0: x 12 … 255 (243 wide), y 23 … 75 (116 − 20 − 38 − 6 = 52 high) → 52/13 = 4 rows.
        let zero = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
        XCTAssertEqual(ClassicPlaylistWindow.rowsArea(zero),
                       ClassicRect(x: 12, y: 23, width: 243, height: 52))
        XCTAssertEqual(ClassicPlaylistWindow.visibleRows(zero), 4)
        // 2×3: 325 wide → 293; 203 high → 203 − 64 = 139 high → 139/13 = 10 rows (130 pixels).
        let twoThree = ClassicPlaylistSize(widthSteps: 2, heightSteps: 3)
        XCTAssertEqual(ClassicPlaylistWindow.rowsArea(twoThree),
                       ClassicRect(x: 12, y: 23, width: 293, height: 139))
        XCTAssertEqual(ClassicPlaylistWindow.visibleRows(twoThree), 10)
        // One step high: 145 − 64 = 81 → 81/13 = 6 rows (78 pixels).
        let oneHigh = ClassicPlaylistSize(widthSteps: 0, heightSteps: 1)
        XCTAssertEqual(ClassicPlaylistWindow.rowsArea(oneHigh),
                       ClassicRect(x: 12, y: 23, width: 243, height: 81))
        XCTAssertEqual(ClassicPlaylistWindow.visibleRows(oneHigh), 6)
        // One step wide: 300 − 32 = 268.
        let oneWide = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0)
        XCTAssertEqual(ClassicPlaylistWindow.rowsArea(oneWide),
                       ClassicRect(x: 12, y: 23, width: 268, height: 52))
        XCTAssertEqual(ClassicPlaylistWindow.visibleRows(oneWide), 4)
        XCTAssertEqual(ClassicPlaylistWindow.rowHeight, 13)
        // The area never leaves the frame: x 12 … W − 20, y 23 … H − 41.
        let all: [ClassicPlaylistSize] = [zero, oneWide, oneHigh, twoThree]
        for size in all {
            let area = ClassicPlaylistWindow.rowsArea(size)
            XCTAssertGreaterThanOrEqual(area.x, 0)
            XCTAssertGreaterThanOrEqual(area.y, 0)
            XCTAssertLessThanOrEqual(area.x + area.width, size.width)
            XCTAssertLessThanOrEqual(area.y + area.height, size.height)
        }
    }

    // MARK: The scroll bar

    func testScrollValue() throws {
        let zero = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
        // The area is 58 high (rows 20…77), the handle 18, so the travel is 40 and the handle's top
        // runs from 20 to 60.
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 20, zero), 0, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 60, zero), 1, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 40, zero), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 30, zero), 0.25, accuracy: 0.0001)
        // Clamped above and below; the 20 pixels above the area are the title bar.
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 0, zero), 0, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: -5, zero), 0, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 78, zero), 1, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 100, zero), 1, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 1000, zero), 1, accuracy: 0.0001)
        // A taller frame: 203 high → the area is 145 high (rows 20…164), the travel 127.
        let twoThree = ClassicPlaylistSize(widthSteps: 2, heightSteps: 3)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 20, twoThree), 0, accuracy: 0.0001)
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 147, twoThree), 1, accuracy: 0.0001)
        // (84 − 20)/127 = 64/127 ≈ 0.5039.
        XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: 84, twoThree), 64.0 / 127.0,
                       accuracy: 0.0001)
        // The fraction and the handle's position agree: the scrollValue of the row the handle's top
        // is drawn at is the fraction it was drawn for.
        let probes: [(ClassicPlaylistSize, Double)] = [(zero, 0.5), (zero, 0.0), (twoThree, 0.25)]
        for (size, fraction) in probes {
            let travel = Double(size.height - 20 - 38 - 18)
            let y = 20 + Int((fraction * travel).rounded())
            XCTAssertEqual(ClassicPlaylistWindow.scrollValue(y: y, size), fraction, accuracy: 0.02)
        }
    }

    // MARK: Frames

    func testFramesFullForm() throws {
        let state = playlistState()          // 0×0: 275 × 116
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .titleBar, state),
                       ClassicRect(x: 0, y: 0, width: 275, height: 116))
        // The window buttons of the full form: close at the right, shade to its left, the resize
        // corner at the bottom right.
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .close, state),
                       ClassicRect(x: 264, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .shade, state),
                       ClassicRect(x: 254, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .resize, state),
                       ClassicRect(x: 255, y: 96, width: 20, height: 20))
        // The scroll bar: 8 wide under the right tile, 58 high (the middle).
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .scrollBar, state),
                       ClassicRect(x: 260, y: 20, width: 8, height: 58))
        // The rows area.
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .rows, state),
                       ClassicRect(x: 12, y: 23, width: 243, height: 52))
        // The five menu buttons, 22 × 18 at y H − 30 = 86.
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .add, state),
                       ClassicRect(x: 14, y: 86, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .remove, state),
                       ClassicRect(x: 43, y: 86, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .select, state),
                       ClassicRect(x: 72, y: 86, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .misc, state),
                       ClassicRect(x: 101, y: 86, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .list, state),
                       ClassicRect(x: 231, y: 86, width: 22, height: 18))
        // The six small transport buttons, 10 × 10 at y H − 16 = 100, x = W − 147 + 10 i.
        let transport: [(ClassicPlaylistControl, Int)] = [
            (.previous, 128), (.play, 138), (.pause, 148), (.stop, 158), (.next, 168), (.eject, 178),
        ]
        for (control, x) in transport {
            XCTAssertEqual(ClassicPlaylistWindow.frame(of: control, state),
                           ClassicRect(x: x, y: 100, width: 10, height: 10),
                           "\(control) at \(x)")
        }

        // A wider and taller frame: 2 × 3 is 325 × 203.
        let big = playlistState { $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 3) }
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .titleBar, big),
                       ClassicRect(x: 0, y: 0, width: 325, height: 203))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .close, big),
                       ClassicRect(x: 314, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .shade, big),
                       ClassicRect(x: 304, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .resize, big),
                       ClassicRect(x: 305, y: 183, width: 20, height: 20))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .scrollBar, big),
                       ClassicRect(x: 310, y: 20, width: 8, height: 145))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .rows, big),
                       ClassicRect(x: 12, y: 23, width: 293, height: 139))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .add, big),
                       ClassicRect(x: 14, y: 173, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .list, big),
                       ClassicRect(x: 281, y: 173, width: 22, height: 18))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .previous, big),
                       ClassicRect(x: 178, y: 187, width: 10, height: 10))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .eject, big),
                       ClassicRect(x: 228, y: 187, width: 10, height: 10))
    }

    func testFramesShadeForm() throws {
        let state = playlistState { $0.shaded = true }
        // The shaded form is 14 high and as wide as the full one.
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .titleBar, state),
                       ClassicRect(x: 0, y: 0, width: 275, height: 14))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .close, state),
                       ClassicRect(x: 264, y: 3, width: 9, height: 9))
        // The shade button is the restore button, and the resize button sits to its left, at
        // W − 29 as in the reference (right: 20px, 9 wide).
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .shade, state),
                       ClassicRect(x: 254, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .resize, state),
                       ClassicRect(x: 246, y: 3, width: 9, height: 9))
        // The full-form controls do not exist while shaded.
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .scrollBar, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .rows, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .add, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .remove, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .select, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .misc, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .list, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .previous, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .play, state))
        XCTAssertNil(ClassicPlaylistWindow.frame(of: .eject, state))

        // Shaded and one step wider: the width still follows the steps, the height stays 14.
        let wide = playlistState {
            $0.shaded = true
            $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0)
        }
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .titleBar, wide),
                       ClassicRect(x: 0, y: 0, width: 300, height: 14))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .close, wide),
                       ClassicRect(x: 289, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .shade, wide),
                       ClassicRect(x: 279, y: 3, width: 9, height: 9))
        XCTAssertEqual(ClassicPlaylistWindow.frame(of: .resize, wide),
                       ClassicRect(x: 271, y: 3, width: 9, height: 9))
    }

    // MARK: Hit testing

    func testControlAtFullForm() throws {
        let state = playlistState()          // 0×0
        // The window buttons.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 264, 3, state), .close)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 254, 3, state), .shade)
        // The menu buttons (y 86…103).
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 20, 90, state), .add)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 50, 90, state), .remove)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 80, 90, state), .select)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 110, 90, state), .misc)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 240, 90, state), .list)
        // The six transport buttons (y 100…109).
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 130, 105, state), .previous)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 140, 105, state), .play)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 150, 105, state), .pause)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 160, 105, state), .stop)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 170, 105, state), .next)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 180, 105, state), .eject)
        // The scroll bar: the handle sits at the top while scroll is 0, but the whole area is the
        // scroll bar.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 262, 22, state), .scrollBar)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 262, 50, state), .scrollBar)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 262, 77, state), .scrollBar)
        // The resize corner, which lies under the last transport button's column.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 260, 100, state), .resize)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 270, 110, state), .resize)
        // The rows area.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 20, 30, state), .rows)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 250, 70, state), .rows)
        // The title bar: the top 20 rows, y 0…19; nothing outside the window.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 100, 5, state), .titleBar)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 0, 19, state), .titleBar)
        // Row 20 is neither title bar (y < 20) nor rows (y ≥ 23), so it belongs to nothing.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 130, 19, state), .titleBar)
        XCTAssertNil(ClassicPlaylistWindow.control(at: 130, 20, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 130, 22, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: -1, 5, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 275, 5, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 5, 116, state))
        // The bottom strip is not title bar, so a point of it no control takes is nothing: the
        // pixels to the left of the first menu button, the gap between the last transport button
        // and the resize corner, and the column under the scroll bar.
        XCTAssertNil(ClassicPlaylistWindow.control(at: 5, 90, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 200, 105, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 262, 90, state))
    }

    func testControlAtShadeForm() throws {
        let state = playlistState { $0.shaded = true }
        // The three buttons of the shaded bar: close, the restore button (the shade control), the
        // resize button to its left.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 264, 3, state), .close)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 254, 3, state), .shade)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 246, 3, state), .resize)
        // The rest of the 14-tall bar is title bar; row 14 and below is outside the bar, and the
        // window's own width still bounds it.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 100, 5, state), .titleBar)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 0, 13, state), .titleBar)
        XCTAssertNil(ClassicPlaylistWindow.control(at: 5, 14, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 275, 5, state))
        // The hit test takes its rectangles from `frame(of:_:)`, so the shaded form's three buttons
        // are hit where they are drawn and the full-form controls have no rectangle at all: every
        // point below the 14-row bar is nothing, even where the unshaded window would have had the
        // rows, a menu button, a transport button or the scroll bar.
        XCTAssertNil(ClassicPlaylistWindow.control(at: 20, 30, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 20, 90, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 240, 90, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 130, 105, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 262, 30, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 260, 100, state))
        XCTAssertNil(ClassicPlaylistWindow.control(at: 262, 90, state))
        // A point of the bar that is no button is the title bar; the resize button's own rows
        // (x 244…252, y 3…11) are the button, and the row below it is the bar again.
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 200, 5, state), .titleBar)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 250, 5, state), .resize)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 250, 12, state), .titleBar)
        // The same points on a shaded frame one step wider.
        let wide = playlistState {
            $0.shaded = true
            $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0)
        }
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 289, 3, wide), .close)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 279, 3, wide), .shade)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 271, 3, wide), .resize)
        XCTAssertEqual(ClassicPlaylistWindow.control(at: 100, 5, wide), .titleBar)
        XCTAssertNil(ClassicPlaylistWindow.control(at: 300, 5, wide))
    }

    // MARK: Composing the full form

    func testComposeTopStrip() throws {
        let skin = try positionalSkin()
        // The picture is PLEDIT everywhere, so every pixel a sprite lands on carries blue 47.
        // Unfocused: the top strip reads from the second row of that strip of the sheet (y 21…40).
        let plain = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        // PLAYLIST_TOP_LEFT_CORNER (0,21) at (0,0): (5,5) reads source (5,26).
        XCTAssertEqual(try pixel(plain, 5, 5), [5, 26, 47, 255])
        // The title is centred: (275 − 100)/2 = 87, PLAYLIST_TITLE_BAR (26,21); (100,5) is 13 into
        // it, so it reads source (39,26).
        XCTAssertEqual(try pixel(plain, 100, 5), [39, 26, 47, 255])
        // PLAYLIST_TOP_RIGHT_CORNER (153,21) at (250,0): (260,4) reads source (163,25).
        XCTAssertEqual(try pixel(plain, 260, 4), [163, 25, 47, 255])
        // The left gap (x 25…86, 62 wide) is two whole tiles of PLAYLIST_TOP_TILE (127,21) and a
        // 12-pixel one: (30,5) is 5 into the first tile → source (132,26); (60,5) is 10 into the
        // second → source (137,26); (75,5) is the clipped third tile's first column → source
        // (127,26); (86,5) its last column → source (138,26).
        XCTAssertEqual(try pixel(plain, 30, 5), [132, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 60, 5), [137, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 75, 5), [127, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 86, 5), [138, 26, 47, 255])
        // The right gap (x 187…249, 63 wide) is two whole tiles and a 13-pixel one: (190,5) →
        // source (130,26); (220,5) is 8 into the second tile → source (135,26); (237,5) is the
        // clipped tile's first column → source (127,26); (249,5) its last → source (139,26).
        XCTAssertEqual(try pixel(plain, 190, 5), [130, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 220, 5), [135, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 237, 5), [127, 26, 47, 255])
        XCTAssertEqual(try pixel(plain, 249, 5), [139, 26, 47, 255])
        // Focused: the `_SELECTED` variants, all from the first row of that strip (y 0…19). The
        // left corner (0,0): (5,5) → (5,5). The title (26,0): (100,5) → (39,5). The right corner
        // (153,0): (260,4) → (163,4). A tile (127,0): (30,5) → (132,5).
        let focused = ClassicPlaylistWindow.compose(skin, playlistState())
        XCTAssertEqual(try pixel(focused, 5, 5), [5, 5, 47, 255])
        XCTAssertEqual(try pixel(focused, 100, 5), [39, 5, 47, 255])
        XCTAssertEqual(try pixel(focused, 260, 4), [163, 4, 47, 255])
        XCTAssertEqual(try pixel(focused, 30, 5), [132, 5, 47, 255])
        XCTAssertNotEqual(try pixel(plain, 5, 5), try pixel(focused, 5, 5))
        XCTAssertNotEqual(try pixel(plain, 100, 5), try pixel(focused, 100, 5))
        XCTAssertNotEqual(try pixel(plain, 260, 4), try pixel(focused, 260, 4))
        XCTAssertNotEqual(try pixel(plain, 30, 5), try pixel(focused, 30, 5))
        // The last row of the strip: source y 40 unfocused, y 19 focused.
        XCTAssertEqual(try pixel(plain, 5, 19), [5, 40, 47, 255])
        XCTAssertEqual(try pixel(focused, 5, 19), [5, 19, 47, 255])
        // The title is centred in a wider frame too: (300 − 100)/2 = 100, so the title covers
        // x 100…199: (150,5) is 50 into it, source (26 + 50, 26) = (76,26); (199,5) its last
        // column, source (125,26); the tile starts right after it, so (200,5) is the tile's first
        // column, source (127,26); and the right corner moves to x 275, so (280,4) is 5 into it,
        // source (153 + 5, 21 + 4) = (158,25).
        let wide = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0) })
        XCTAssertEqual(try pixel(wide, 150, 5), [76, 26, 47, 255])
        XCTAssertEqual(try pixel(wide, 199, 5), [125, 26, 47, 255])
        XCTAssertEqual(try pixel(wide, 200, 5), [127, 26, 47, 255])
        XCTAssertEqual(try pixel(wide, 280, 4), [158, 25, 47, 255])
    }

    func testComposeWindowButtonsPressed() throws {
        let skin = try positionalSkin()
        // Nothing pressed: the buttons are part of the frame, so the corners and the tiles show
        // through. Both buttons sit under the right corner PLAYLIST_TOP_RIGHT_CORNER (153,21) at
        // (250,0), which covers x 250…274: (265,4) reads source (168,25), (255,4) (inside the shade
        // button) source (158,25), (253,4) (just left of it) source (156,25).
        let plain = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        XCTAssertEqual(try pixel(plain, 265, 4), [168, 25, 47, 255])
        XCTAssertEqual(try pixel(plain, 255, 4), [158, 25, 47, 255])
        XCTAssertEqual(try pixel(plain, 253, 4), [156, 25, 47, 255])
        // Close pressed: PLAYLIST_CLOSE_SELECTED (52,42) at (264,3); (265,4) reads source (53,43).
        let closePressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false; $0.pressed = .close })
        XCTAssertEqual(try pixel(closePressed, 265, 4), [53, 43, 47, 255])
        XCTAssertNotEqual(try pixel(closePressed, 265, 4), try pixel(plain, 265, 4))
        // Shade pressed: PLAYLIST_COLLAPSE_SELECTED (62,42) at (254,3); (255,4) reads source (63,43).
        let shadePressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false; $0.pressed = .shade })
        XCTAssertEqual(try pixel(shadePressed, 255, 4), [63, 43, 47, 255])
        // A pressed sprite covers only its 9 × 9: (265,4) keeps the corner's pixel and (253,4)
        // stays left of the shade button.
        XCTAssertEqual(try pixel(shadePressed, 265, 4), [168, 25, 47, 255])
        XCTAssertEqual(try pixel(shadePressed, 253, 4), [156, 25, 47, 255])
        XCTAssertNotEqual(try pixel(shadePressed, 255, 4), try pixel(plain, 255, 4))
        // Pressing the scroll bar does not touch the buttons.
        let scrollPressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false; $0.pressed = .scrollBar })
        XCTAssertEqual(try pixel(scrollPressed, 265, 4), [168, 25, 47, 255])
        XCTAssertEqual(try pixel(scrollPressed, 255, 4), [158, 25, 47, 255])
        // The two window buttons are unchanged by pressing the scroll bar: only its own handle
        // changes (checked in testComposeScrollBar).
        XCTAssertEqual(try pixel(scrollPressed, 265, 4), try pixel(plain, 265, 4))
        // The same in a wider frame: the close button moves to (289,3), so (290,4) reads source
        // (53,43).
        let wide = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false; $0.pressed = .close
                                  $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0) })
        XCTAssertEqual(try pixel(wide, 290, 4), [53, 43, 47, 255])
    }

    func testComposeSideTiles() throws {
        let skin = try positionalSkin()
        let plain = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        // The middle runs from y 20 to y 77 (58 high): two 29-tall tiles each side.
        // PLAYLIST_LEFT_TILE (0,42,12,29) at x 0: (6,40) is 20 rows into the first tile → source
        // (6,62); (6,60) is 11 rows into the second → source (6,53); (6,77) is its last row →
        // source (6,70).
        XCTAssertEqual(try pixel(plain, 6, 40), [6, 62, 47, 255])
        XCTAssertEqual(try pixel(plain, 6, 60), [6, 53, 47, 255])
        XCTAssertEqual(try pixel(plain, 6, 77), [6, 70, 47, 255])
        // PLAYLIST_RIGHT_TILE (31,42,20,29) at x W − 20 = 255: (260,40) → source (36,62);
        // (270,60) is 15 into the second tile → source (46,53).
        XCTAssertEqual(try pixel(plain, 260, 40), [36, 62, 47, 255])
        XCTAssertEqual(try pixel(plain, 270, 60), [46, 53, 47, 255])
        // The tiles stop at y 77, where the bottom strip starts.
        XCTAssertNotEqual(try pixel(plain, 6, 77), try pixel(plain, 6, 78))
        // The left tile is 12 wide, so x 12 onward is the rows area, which the Core does not draw:
        // (12,40) is black.
        XCTAssertEqual(try pixel(plain, 12, 40), [0, 0, 0, 255])
        // One step wider: W = 300, the right tile at x 280. (286,40) → source (37,62); (299,60) is
        // 19 into the second tile → source (50,53).
        let wide = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 0) })
        XCTAssertEqual(try pixel(wide, 286, 40), [37, 62, 47, 255])
        XCTAssertEqual(try pixel(wide, 299, 60), [50, 53, 47, 255])
        // One step taller: H = 145, the middle is 87 high = 3 × 29, so the third tile is whole:
        // (6,78) is its first row → source (6,42); (6,106) its last → source (6,70).
        let tall = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 0, heightSteps: 1) })
        XCTAssertEqual(try pixel(tall, 6, 78), [6, 42, 47, 255])
        XCTAssertEqual(try pixel(tall, 6, 106), [6, 70, 47, 255])
        XCTAssertEqual(tall.height, 145)
    }

    func testComposeBottomStrip() throws {
        let skin = try positionalSkin()
        let plain = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        // The bottom strip is 38 high, at y 78 = 116 − 38, so a destination y of 100 is row 22 of
        // the strip and reads source y 72 + 22 = 94 for the corners (source y 72) and 0 + 22 = 22
        // for the tile (source y 0).
        // PLAYLIST_BOTTOM_LEFT_CORNER (0,72,125,38) at (0,78): (50,100) reads source (50,94); its
        // last row (50,115) reads source (50,109); its last column (124,100) reads source (124,94)
        // — the corner is drawn at its own rectangle only.
        XCTAssertEqual(try pixel(plain, 50, 100), [50, 94, 47, 255])
        XCTAssertEqual(try pixel(plain, 50, 115), [50, 109, 47, 255])
        XCTAssertEqual(try pixel(plain, 124, 100), [124, 94, 47, 255])
        // PLAYLIST_BOTTOM_RIGHT_CORNER (126,72,150,38) at (125,78): (125,100) is its first column →
        // source (126,94); (200,100) is 75 into it → source (201,94). At W = 275 the left corner
        // reaches x 124 and the right corner starts at x 125, so no tile is drawn between them.
        XCTAssertEqual(try pixel(plain, 125, 100), [126, 94, 47, 255])
        XCTAssertEqual(try pixel(plain, 200, 100), [201, 94, 47, 255])
        XCTAssertEqual(plain.height, 116)

        // Two steps wider: W = 325, the gap x 125…174 is two 25-wide tiles of PLAYLIST_BOTTOM_TILE
        // (179,0,25,38), each showing the sprite's own left edge: (130,100) is 5 into the first →
        // source (184,22); (160,100) is 10 into the second → source (189,22); (174,100) is 24 into
        // the second, its last column → source (203,22). The right corner moves to x 175:
        // (200,100) is 25 into it → source (151,94).
        let wide = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0) })
        XCTAssertEqual(try pixel(wide, 130, 100), [184, 22, 47, 255])
        XCTAssertEqual(try pixel(wide, 160, 100), [189, 22, 47, 255])
        XCTAssertEqual(try pixel(wide, 174, 100), [203, 22, 47, 255])
        XCTAssertEqual(try pixel(wide, 200, 100), [151, 94, 47, 255])
        // Three steps wide: W = 350, the gap x 125…200 is three 25-wide tiles and the right corner
        // starts at x 200 — but at w ≥ 3 the visualiser background is drawn over the whole gap
        // (x 125…199), so the tiles no longer show: (199,100) is its last column → source (279,22),
        // and (200,100) the right corner's first column → source (126,94).
        let three = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 0) })
        XCTAssertEqual(try pixel(three, 199, 100), [279 & 0xFF, 22, 47, 255])
        XCTAssertEqual(try pixel(three, 200, 100), [126, 94, 47, 255])
        // One step taller: the strip moves to y 107, so (50,130) reads source (50, 72 + 23) =
        // (50,95).
        let tall = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 0, heightSteps: 1) })
        XCTAssertEqual(try pixel(tall, 50, 130), [50, 95, 47, 255])
        XCTAssertEqual(tall.height, 145)
    }

    func testComposeVisualiserBackground() throws {
        let skin = try positionalSkin()
        // w = 2: no visualiser background; the bottom strip is the tiles and the right corner. At
        // W = 325 (150,100) is the first column of the second bottom tile → source (179,22).
        let two = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0) })
        XCTAssertEqual(try pixel(two, 150, 100), [179, 22, 47, 255])
        // w = 3: PLAYLIST_VISUALIZER_BACKGROUND (205,0,75,38) at x W − 225 = 125, drawn over the
        // tiles: (150,100) is 25 into it → source (230,22); (150,115) its last row → source
        // (230,37); (199,100) its last column → source (279,22); and the right corner moves to
        // x W − 150 = 200, so (200,100) is its first column → source (126,94) and (250,100) is
        // 50 into it → source (176,94).
        let three = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 0) })
        XCTAssertEqual(try pixel(three, 150, 100), [230, 22, 47, 255])
        XCTAssertEqual(try pixel(three, 150, 115), [230, 37, 47, 255])
        XCTAssertEqual(try pixel(three, 199, 100), [279 & 0xFF, 22, 47, 255])
        XCTAssertEqual(try pixel(three, 200, 100), [126, 94, 47, 255])
        XCTAssertEqual(try pixel(three, 250, 100), [176, 94, 47, 255])
        // Three steps wide and two high: W = 350, H = 174, the strip at y 136 = 174 − 38, the
        // visualiser at x 125…199: (130,150) is 5 into it and 14 down → source (210,14).
        let big = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 2) })
        XCTAssertEqual(try pixel(big, 130, 150), [210, 14, 47, 255])
        XCTAssertEqual(big.width, 350)
        XCTAssertEqual(big.height, 174)
        // The visualiser background is not drawn in the shaded form: at 3 × 2 shaded the tile of
        // the shaded background covers (130,5), 5 into its first tile → source (77,62).
        let shaded = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true
                                  $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 2) })
        XCTAssertEqual(shaded.height, 14)
        XCTAssertEqual(try pixel(shaded, 130, 5), [77, 62, 47, 255])
    }

    func testComposeScrollBar() throws {
        let skin = try positionalSkin()
        // Scroll 0: PLAYLIST_SCROLL_HANDLE (52,53,8,18) at (260,20), so it covers x 260…267,
        // y 20…37: (262,25) reads source (54,58), (262,37) its last row → (54,70), (267,25) its
        // last column → (59,58). Below it the right tile shows through: (262,65) is 16 rows into
        // the second tile (which starts at y 49) → source (38,58).
        let top = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        XCTAssertEqual(try pixel(top, 262, 25), [54, 58, 47, 255])
        XCTAssertEqual(try pixel(top, 262, 37), [54, 70, 47, 255])
        XCTAssertEqual(try pixel(top, 267, 25), [59, 58, 47, 255])
        XCTAssertEqual(try pixel(top, 262, 65), [38, 58, 47, 255])
        // Scroll 1: the travel is 58 − 18 = 40, so the handle's top is 60 and it covers y 60…77:
        // (262,65) reads source (54,58) and (262,77) its last row → (54,70). Where the handle was,
        // the tile now shows: (262,25) is 5 rows into the first tile → source (38,47).
        let bottom = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.focused = false
            $0.scroll = 1
        })
        XCTAssertEqual(try pixel(bottom, 262, 65), [54, 58, 47, 255])
        XCTAssertEqual(try pixel(bottom, 262, 77), [54, 70, 47, 255])
        XCTAssertEqual(try pixel(bottom, 262, 25), [38, 47, 47, 255])
        XCTAssertNotEqual(try pixel(top, 262, 25), try pixel(bottom, 262, 25))
        // Halfway: the top is 20 + 20 = 40, the handle covers y 40…57: (262,40) is its first row →
        // source (54,53), (262,45) → (54,58), (262,57) its last → (54,70).
        let middle = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.focused = false
            $0.scroll = 0.5
        })
        XCTAssertEqual(try pixel(middle, 262, 40), [54, 53, 47, 255])
        XCTAssertEqual(try pixel(middle, 262, 45), [54, 58, 47, 255])
        XCTAssertEqual(try pixel(middle, 262, 57), [54, 70, 47, 255])
        // A fraction outside 0…1 is clamped: scroll 3 puts the handle where scroll 1 does.
        let clamped = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.focused = false
            $0.scroll = 3
        })
        XCTAssertEqual(try pixel(clamped, 262, 65), [54, 58, 47, 255])
        XCTAssertEqual(try pixel(clamped, 262, 25), [38, 47, 47, 255])
        // The scroll bar pressed: PLAYLIST_SCROLL_HANDLE_SELECTED (61,53,8,18) at (260,20);
        // (262,25) reads source (63,58).
        let pressed = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.focused = false
            $0.pressed = .scrollBar
        })
        XCTAssertEqual(try pixel(pressed, 262, 25), [63, 58, 47, 255])
        XCTAssertNotEqual(try pixel(pressed, 262, 25), try pixel(top, 262, 25))
        // The handle is 8 wide at x 260…267: (268,25) is the right tile's column, 13 into the first
        // tile (which starts at x 255) → source (44,47).
        XCTAssertEqual(try pixel(pressed, 268, 25), [44, 47, 47, 255])
        // In a taller frame the travel is longer: 2 × 3 is 325 × 203, the area 145 high, the travel
        // 145 − 18 = 127, so scroll 1 puts the handle's top at 20 + 127 = 147 and it covers
        // y 147…164 at x 310…317: (312,150) reads source (54,56), (312,164) its last row →
        // source (54,70).
        let tall = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.focused = false
            $0.scroll = 1
            $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 3)
        })
        XCTAssertEqual(try pixel(tall, 312, 150), [54, 56, 47, 255])
        XCTAssertEqual(try pixel(tall, 312, 164), [54, 70, 47, 255])
    }

    // MARK: Composing the shaded form

    func testComposeShadeForm() throws {
        let skin = try positionalSkin()
        // Shaded at 0 steps: 275 × 14.
        let plain = ClassicPlaylistWindow.compose(skin, playlistState { $0.shaded = true
                                                                       $0.focused = false })
        XCTAssertEqual(plain.width, 275)
        XCTAssertEqual(plain.height, 14)
        XCTAssertEqual(ClassicPlaylistWindow.shadeHeight, 14)
        // PLAYLIST_SHADE_BACKGROUND_LEFT (72,42,25,14) at x 0: (5,5) reads source (77,47).
        XCTAssertEqual(try pixel(plain, 5, 5), [77, 47, 47, 255])
        // The tile PLAYLIST_SHADE_BACKGROUND (72,57,25,14) runs from x 25 to x 225: (30,5) is 5
        // into the first tile → source (77,62); (220,5) is 20 into the last one (x 200…224) →
        // source (92,62).
        XCTAssertEqual(try pixel(plain, 30, 5), [77, 62, 47, 255])
        XCTAssertEqual(try pixel(plain, 220, 5), [92, 62, 47, 255])
        // The right piece PLAYLIST_SHADE_BACKGROUND_RIGHT (99,57,50,14) at x 225: (270,5) reads
        // source (144,62); its last row (270,13) → source (144,70).
        XCTAssertEqual(try pixel(plain, 270, 5), [144, 62, 47, 255])
        XCTAssertEqual(try pixel(plain, 270, 13), [144, 70, 47, 255])
        // Focused: the right piece is PLAYLIST_SHADE_BACKGROUND_RIGHT_SELECTED (99,42,50,14);
        // (270,5) reads source (144,47). The left piece and the tile do not change.
        let focused = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true })
        XCTAssertEqual(try pixel(focused, 270, 5), [144, 47, 47, 255])
        XCTAssertEqual(try pixel(focused, 5, 5), [77, 47, 47, 255])
        XCTAssertEqual(try pixel(focused, 30, 5), [77, 62, 47, 255])
        XCTAssertNotEqual(try pixel(plain, 270, 5), try pixel(focused, 270, 5))
        // Nothing is drawn over the buttons while they are not pressed: (265,4) keeps the right
        // piece's pixel, 40 into it and 4 down, source (99 + 40, 57 + 4) = (139,61).
        XCTAssertEqual(try pixel(plain, 265, 4), [139, 61, 47, 255])
        // Close pressed: PLAYLIST_CLOSE_SELECTED (52,42) at (264,3); (265,4) reads source (53,43).
        let closePressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true; $0.focused = false; $0.pressed = .close })
        XCTAssertEqual(try pixel(closePressed, 265, 4), [53, 43, 47, 255])
        // The restore button pressed: PLAYLIST_EXPAND_SELECTED (150,42) at (254,3); (255,4) reads
        // source (151,43).
        let restorePressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true; $0.focused = false; $0.pressed = .shade })
        XCTAssertEqual(try pixel(restorePressed, 255, 4), [151, 43, 47, 255])
        // The collapse sprite belongs to the full form, so (255,4) is not it here.
        XCTAssertNotEqual(try pixel(restorePressed, 255, 4),
                          try pixel(closePressed, 255, 4))

        // Shaded and two steps wide: 325 × 14. The right piece sits at x 275, so (320,5) reads
        // source (144,62); the tile runs from x 25 to x 275, so (250,5) is the first column of the
        // tenth tile → source (72,62). The left piece is unchanged by the width.
        let wide = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true; $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0) })
        XCTAssertEqual(wide.width, 325)
        XCTAssertEqual(wide.height, 14)
        XCTAssertEqual(try pixel(wide, 5, 5), [77, 47, 47, 255])
        XCTAssertEqual(try pixel(wide, 250, 5), [72, 62, 47, 255])
        XCTAssertEqual(try pixel(wide, 320, 5), [144, 62, 47, 255])
        // Shaded, one step high: the height is still 14, the steps only change the width.
        let tall = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true; $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 0, heightSteps: 1) })
        XCTAssertEqual(tall.width, 275)
        XCTAssertEqual(tall.height, 14)
    }

    // MARK: A skin without PLEDIT, and the output

    func testComposeWithoutPledit() throws {
        // The playlist reads only PLEDIT; without it every sprite is missing and the picture is the
        // opaque black the canvas starts with. The other sheets are still there, so the skin parses.
        let skin = try positionalSkin(missing: [.pledit])
        let composed = ClassicPlaylistWindow.compose(skin, playlistState())
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 116)
        XCTAssertEqual(try pixel(composed, 5, 5), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 100, 5), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 262, 25), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 50, 100), [0, 0, 0, 255])
        // Shaded, too.
        let shaded = ClassicPlaylistWindow.compose(skin, playlistState { $0.shaded = true })
        XCTAssertEqual(shaded.width, 275)
        XCTAssertEqual(shaded.height, 14)
        XCTAssertEqual(try pixel(shaded, 5, 5), [0, 0, 0, 255])
        // Every alpha is 255: the canvas is filled before anything is drawn, and the whole picture
        // is one array of 4 bytes per pixel.
        XCTAssertEqual(composed.pixels.count, 4 * 275 * 116)
        var alphas = [UInt8]()
        alphas.reserveCapacity(275)
        for x in 0 ..< 275 {
            alphas.append(try XCTUnwrap(composed.pixel(x: x, y: 100)).alpha)
        }
        XCTAssertEqual(alphas, [UInt8](repeating: 255, count: 275))
    }

    func testComposeWithAShortPleditSheet() throws {
        // PLEDIT cut to 60 rows: every sprite whose extent reaches below row 60 no longer fits and
        // is skipped silently, while the ones above still draw. Of what the playlist draws, what
        // still fits is: the top strip (y ≤ 40), the bottom tiles (y ≤ 37), the visualiser
        // background (y ≤ 37), the shade background left (y ≤ 55) and the three buttons (y ≤ 50).
        // What no longer fits: the side tiles and the scroll handle (y ≤ 70), the bottom corners
        // (y ≤ 109) and the two other shade pieces (y ≤ 70).
        let short = try BMP24.build(width: 280, height: 60,
                                    rows: positionalRows(width: 280, height: 60, blue: 47))
        let skin = try positionalSkin(overrides: [(.pledit, short)])
        // The full form: the top strip still draws, the rest of the frame is black except what the
        // bottom tiles cover.
        let composed = ClassicPlaylistWindow.compose(skin, playlistState { $0.focused = false })
        XCTAssertEqual(composed.width, 275)
        XCTAssertEqual(composed.height, 116)
        XCTAssertEqual(try pixel(composed, 5, 5), [5, 26, 47, 255])
        XCTAssertEqual(try pixel(composed, 100, 5), [39, 26, 47, 255])
        // The left tile is skipped: (6,40) is black.
        XCTAssertEqual(try pixel(composed, 6, 40), [0, 0, 0, 255])
        // The scroll handle is skipped, and with it the right tile: (262,25) is black.
        XCTAssertEqual(try pixel(composed, 262, 25), [0, 0, 0, 255])
        // Both bottom corners are skipped: (50,100) and (200,100) are black.
        XCTAssertEqual(try pixel(composed, 50, 100), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(composed, 200, 100), [0, 0, 0, 255])
        // The buttons still draw while pressed: (265,4) with the close pressed.
        let pressed = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false; $0.pressed = .close })
        XCTAssertEqual(try pixel(pressed, 265, 4), [53, 43, 47, 255])
        // Three steps wide, the visualiser background (y ≤ 37) still fits: (150,100) reads source
        // (230,22).
        let three = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.focused = false
                                  $0.size = ClassicPlaylistSize(widthSteps: 3, heightSteps: 0) })
        XCTAssertEqual(try pixel(three, 150, 100), [230, 22, 47, 255])
        // Shaded: the left piece draws, the tile and the right piece do not.
        let shaded = ClassicPlaylistWindow.compose(
            skin, playlistState { $0.shaded = true; $0.focused = false })
        XCTAssertEqual(shaded.height, 14)
        XCTAssertEqual(try pixel(shaded, 5, 5), [77, 47, 47, 255])
        XCTAssertEqual(try pixel(shaded, 30, 5), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(shaded, 270, 5), [0, 0, 0, 255])
    }

    func testComposeOutputSizesAndDeterminism() throws {
        let skin = try positionalSkin()
        // The sizes follow the steps, and the shaded form is always 14 high.
        let sizes: [(ClassicPlaylistSize, Int, Int)] = [
            (ClassicPlaylistSize(widthSteps: 0, heightSteps: 0), 275, 116),
            (ClassicPlaylistSize(widthSteps: 1, heightSteps: 0), 300, 116),
            (ClassicPlaylistSize(widthSteps: 0, heightSteps: 1), 275, 145),
            (ClassicPlaylistSize(widthSteps: 3, heightSteps: 2), 350, 174),
            (ClassicPlaylistSize(widthSteps: 5, heightSteps: 4), 400, 232),
        ]
        for (size, width, height) in sizes {
            let composed = ClassicPlaylistWindow.compose(skin, playlistState { $0.size = size })
            XCTAssertEqual(composed.width, width, "\(width) × \(height)")
            XCTAssertEqual(composed.height, height, "\(width) × \(height)")
            XCTAssertEqual(composed.pixels.count, 4 * width * height)
            let shaded = ClassicPlaylistWindow.compose(
                skin, playlistState { $0.size = size; $0.shaded = true })
            XCTAssertEqual(shaded.width, width)
            XCTAssertEqual(shaded.height, ClassicPlaylistWindow.shadeHeight)
            XCTAssertEqual(shaded.pixels.count, 4 * width * 14)
            // The picture covers the whole frame and nothing outside it.
            XCTAssertNotNil(composed.pixel(x: 0, y: 0))
            XCTAssertNotNil(composed.pixel(x: width - 1, y: height - 1))
            XCTAssertNil(composed.pixel(x: width, y: 0))
            XCTAssertNil(composed.pixel(x: 0, y: height))
        }
        // Determinism: the same state twice gives the same picture, byte for byte.
        let state = playlistState {
            $0.size = ClassicPlaylistSize(widthSteps: 1, heightSteps: 2)
            $0.focused = false
            $0.scroll = 0.25
            $0.pressed = .scrollBar
        }
        let first = ClassicPlaylistWindow.compose(skin, state)
        let second = ClassicPlaylistWindow.compose(skin, state)
        XCTAssertEqual(first.pixels, second.pixels)
        XCTAssertEqual(first.width, second.width)
        XCTAssertEqual(first.height, second.height)
        // And a different state gives a different picture.
        let other = ClassicPlaylistWindow.compose(skin, playlistState { $0.size = state.size })
        XCTAssertNotEqual(first.pixels, other.pixels)
    }

    // MARK: The strip's text (task 080)

    func testComposeStripTitleAndTime() throws {
        let skin = try positionalSkin()
        // Shaded, the strings empty: the picture is the strip alone.
        let bare = ClassicPlaylistWindow.compose(skin, playlistState { $0.shaded = true })
        let withText = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = "ab"
            $0.stripTime = "3:05"
        })
        // "ab" at x = 5, y = 4: "a" is the cell (0,0) of TEXT, so (5,4) reads source (0,0); the
        // cell runs to (9,9), so (9,9) reads source (4,5). "b" is the cell (0,1) at x 10: (10,4)
        // reads source (5,0). The blue 54 is the TEXT sheet's.
        XCTAssertEqual(try pixel(withText, 5, 4), [0, 0, 54, 255])
        XCTAssertEqual(try pixel(withText, 9, 9), [4, 5, 54, 255])
        XCTAssertEqual(try pixel(withText, 10, 4), [5, 0, 54, 255])
        // "3:05" right-aligned: its last glyph ends at x = 275 − 30 = 245, four glyphs of 5 start
        // at 225. "3" is the cell (1,3) → source (15,6); ":" (1,12) → (60,6); "0" (1,0) → (0,6);
        // "5" (1,5) → (25,6), its cell runs to (244,9), so (244,9) reads source (29,11).
        XCTAssertEqual(try pixel(withText, 225, 4), [15, 6, 54, 255])
        XCTAssertEqual(try pixel(withText, 230, 4), [60, 6, 54, 255])
        XCTAssertEqual(try pixel(withText, 235, 4), [0, 6, 54, 255])
        XCTAssertEqual(try pixel(withText, 240, 4), [25, 6, 54, 255])
        XCTAssertEqual(try pixel(withText, 244, 9), [29, 11, 54, 255])
        // The pixel just right of the last glyph is the strip's right piece, not a glyph: focused,
        // PLAYLIST_SHADE_BACKGROUND_RIGHT_SELECTED (99,42) at x 225, so (245,4) reads source
        // (119,46). And (4,4), left of the title, keeps the left piece: (72,42) at x 0 → (76,46).
        XCTAssertEqual(try pixel(withText, 245, 4), [119, 46, 47, 255])
        XCTAssertEqual(try pixel(withText, 4, 4), [76, 46, 47, 255])
        // The text is over the strip's tiles and under the buttons: with the close pressed,
        // (265,4) is the button, not the time (the time ends at 245 anyway).
        let pressed = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = "ab"
            $0.stripTime = "3:05"
            $0.pressed = .close
        })
        XCTAssertEqual(try pixel(pressed, 265, 4), [53, 43, 47, 255])
        // The strings empty draw nothing: the same pixels as the bare strip.
        let empty = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = ""
            $0.stripTime = ""
        })
        XCTAssertEqual(empty.pixels, bare.pixels)
        // And the full form ignores both strings: the same pixels as the full form without them.
        let fullBare = ClassicPlaylistWindow.compose(skin, playlistState())
        let fullText = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.stripTitle = "ab"
            $0.stripTime = "3:05"
        })
        XCTAssertEqual(fullText.pixels, fullBare.pixels)
    }

    func testComposeStripTitleCut() throws {
        let skin = try positionalSkin()
        // Zero steps: the limit is (205 + 0) / 5 = 41 characters.
        // Exactly 41: not cut, the last "a" is at index 40, x 205…209, reading source (0,0).
        let exact = String(repeating: "a", count: 41)
        let atLimit = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = exact
        })
        XCTAssertEqual(try pixel(atLimit, 205, 4), [0, 0, 54, 255])
        // 42: cut to 40 "a"s plus "…" — 41 cells, as the reference's slice(0, limit − 1) + "…",
        // the ellipsis at index 40, x 205…209. "…" is the cell (1,10) → source (50,6), so (205,4)
        // reads it and (209,9) its last pixel (54,11).
        let over = String(repeating: "a", count: 42)
        let cut = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = over
        })
        XCTAssertEqual(try pixel(cut, 205, 4), [50, 6, 54, 255])
        XCTAssertEqual(try pixel(cut, 209, 9), [54, 11, 54, 255])
        // The 40th cell is an "a": (200,4) reads source (0,0).
        XCTAssertEqual(try pixel(cut, 200, 4), [0, 0, 54, 255])
        // 45: still cut to 41 cells, the ellipsis at the same place.
        let longer = String(repeating: "a", count: 45)
        let cutLonger = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.stripTitle = longer
        })
        XCTAssertEqual(cutLonger.pixels, cut.pixels)
    }

    func testComposeStripTitleWidthSteps() throws {
        let skin = try positionalSkin()
        // Two steps: 325 wide, the limit is (205 + 50) / 5 = 51 characters.
        let exact = String(repeating: "a", count: 51)
        let atLimit = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0)
            $0.stripTitle = exact
        })
        XCTAssertEqual(atLimit.width, 325)
        // The last "a" is at index 50, x 255…259, reading source (0,0).
        XCTAssertEqual(try pixel(atLimit, 255, 4), [0, 0, 54, 255])
        // 52: cut to 50 "a"s plus "…" at index 50, x 255…259, source (50,6).
        let over = String(repeating: "a", count: 52)
        let cut = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0)
            $0.stripTitle = over
        })
        XCTAssertEqual(try pixel(cut, 255, 4), [50, 6, 54, 255])
        // The time of the wide strip: its last glyph ends at 325 − 30 = 295, so "3:05" starts at
        // 275: (275,4) reads the "3" cell (1,3) → source (15,6), (294,9) the "5" cell's last
        // pixel → source (29,11), and (295,4) is the right piece (99,42) at x 275 → (119,46).
        let timed = ClassicPlaylistWindow.compose(skin, playlistState {
            $0.shaded = true
            $0.size = ClassicPlaylistSize(widthSteps: 2, heightSteps: 0)
            $0.stripTime = "3:05"
        })
        XCTAssertEqual(try pixel(timed, 275, 4), [15, 6, 54, 255])
        XCTAssertEqual(try pixel(timed, 294, 9), [29, 11, 54, 255])
        XCTAssertEqual(try pixel(timed, 295, 4), [119, 46, 47, 255])
    }
}