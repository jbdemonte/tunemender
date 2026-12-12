import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - The bitmaps

/// A flat bitmap: every pixel (red, green, blue, alpha).
private func flatBitmap(width: Int, height: Int,
                        colour: (red: Int, green: Int, blue: Int, alpha: Int)) -> ClassicBitmap {
    var pixels = [UInt8]()
    pixels.reserveCapacity(4 * width * height)
    for _ in 0 ..< width * height {
        pixels.append(UInt8(truncatingIfNeeded: colour.red))
        pixels.append(UInt8(truncatingIfNeeded: colour.green))
        pixels.append(UInt8(truncatingIfNeeded: colour.blue))
        pixels.append(UInt8(truncatingIfNeeded: colour.alpha))
    }
    return ClassicBitmap(width: width, height: height, pixels: pixels)
}

/// A positional bitmap: a pixel read back from (x, y) is (x & 0xFF, y & 0xFF, blue, 255), so the
/// inverted pixels of an outline say exactly which pixel was inverted. Remember the wrap: x over
/// 255 reads as x − 256.
private func positionalBitmap(width: Int, height: Int, blue: UInt8) -> ClassicBitmap {
    var pixels = [UInt8]()
    pixels.reserveCapacity(4 * width * height)
    for y in 0 ..< height {
        for x in 0 ..< width {
            pixels.append(UInt8(x & 0xFF))
            pixels.append(UInt8(y & 0xFF))
            pixels.append(blue)
            pixels.append(255)
        }
    }
    return ClassicBitmap(width: width, height: height, pixels: pixels)
}

/// The same flat bitmap with the pixels of `inverted` (packed as y × width + x) turned into their
/// complement (255 − each channel, the alpha kept): the picture a correct outline makes, built
/// here by hand rather than by the code under test.
private func complemented(_ bitmap: ClassicBitmap, inverted: Set<Int>) -> ClassicBitmap {
    var pixels = bitmap.pixels
    for at in inverted {
        let start = 4 * at
        pixels[start] = UInt8(255 - Int(pixels[start]))
        pixels[start + 1] = UInt8(255 - Int(pixels[start + 1]))
        pixels[start + 2] = UInt8(255 - Int(pixels[start + 2]))
    }
    return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
}

final class ClassicFocusTests: XCTestCase {

    func testOutlineFourByThreeFlat() throws {
        // A 10 × 8 flat bitmap, a 4 × 3 rect at (2, 1). The rect's border is its 12 pixels less
        // the 2 interior ones, (3,2) and (4,2); of the 10 border pixels, (x + y) is even at
        // (3,1), (5,1), (2,2), (3,3) and (5,3) — those five are inverted, the rest stays.
        let bitmap = flatBitmap(width: 10, height: 8,
                                colour: (red: 30, green: 40, blue: 50, alpha: 255))
        let before = bitmap.pixels
        let outlined = ClassicFocus.outline(bitmap, ClassicRect(x: 2, y: 1, width: 4, height: 3))
        XCTAssertEqual(outlined.width, 10)
        XCTAssertEqual(outlined.height, 8)
        let expected = complemented(bitmap, inverted: [
            1 * 10 + 3, 1 * 10 + 5, 2 * 10 + 2, 3 * 10 + 3, 3 * 10 + 5,
        ])
        XCTAssertEqual(outlined, expected)
        // One inverted pixel reads (255 − 30, 255 − 40, 255 − 50, 255); the alpha is kept.
        let p = try XCTUnwrap(outlined.pixel(x: 3, y: 1))
        XCTAssertEqual([Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)], [225, 215, 205, 255])
        // The bitmap given is not modified: it is a copy that comes back.
        XCTAssertEqual(bitmap.pixels, before)
    }

    func testOutlineOneWideRect() throws {
        // A 1-pixel-wide rect is a dotted line: the column x = 3 of a 6 × 8 bitmap, inverted
        // where (3 + y) is even, that is y = 1, 3, 5, 7.
        let bitmap = flatBitmap(width: 6, height: 8,
                                colour: (red: 30, green: 40, blue: 50, alpha: 255))
        let outlined = ClassicFocus.outline(bitmap, ClassicRect(x: 3, y: 0, width: 1, height: 8))
        let expected = complemented(bitmap, inverted: [1 * 6 + 3, 3 * 6 + 3, 5 * 6 + 3, 7 * 6 + 3])
        XCTAssertEqual(outlined, expected)
        // A 1-pixel-high rect is a dotted line too: the row y = 2, inverted where (x + 2) is
        // even, that is x = 0, 2, 4.
        let horizontal = ClassicFocus.outline(bitmap, ClassicRect(x: 0, y: 2, width: 6, height: 1))
        let expectedHorizontal = complemented(bitmap, inverted: [2 * 6 + 0, 2 * 6 + 2, 2 * 6 + 4])
        XCTAssertEqual(horizontal, expectedHorizontal)
    }

    func testOutlineClippedToTheBitmap() throws {
        // A positional 8 × 8 bitmap: (x, y) reads (x, y, 77, 255). The rect (6, 2, 4, 3) reaches
        // x 9, two pixels past the bitmap: only x 6 and x 7 are drawn. The border is still judged
        // against the unclipped rect, so the visible border pixels are the left edge (6, 2…4),
        // the top (7, 2) and the bottom (7, 4); of those, (x + y) is even at (6, 2) and (6, 4),
        // so those two are inverted. (7, 3) is interior to the rect and stays; the right edge
        // (x = 9) is outside the bitmap and draws nothing.
        let bitmap = positionalBitmap(width: 8, height: 8, blue: 77)
        let outlined = ClassicFocus.outline(bitmap, ClassicRect(x: 6, y: 2, width: 4, height: 3))
        let p62 = try XCTUnwrap(outlined.pixel(x: 6, y: 2))
        let p64 = try XCTUnwrap(outlined.pixel(x: 6, y: 4))
        let p63 = try XCTUnwrap(outlined.pixel(x: 6, y: 3))
        let p73 = try XCTUnwrap(outlined.pixel(x: 7, y: 3))
        // Inverted, blue too (the spec inverts r, g and b): (249, 253, 178) and (249, 251, 178).
        XCTAssertEqual([Int(p62.red), Int(p62.green), Int(p62.blue), Int(p62.alpha)],
                       [249, 253, 178, 255])
        XCTAssertEqual([Int(p64.red), Int(p64.green), Int(p64.blue), Int(p64.alpha)],
                       [249, 251, 178, 255])
        // Left as they are: the odd-parity border pixel and the interior one.
        XCTAssertEqual([Int(p63.red), Int(p63.green), Int(p63.blue), Int(p63.alpha)], [6, 3, 77, 255])
        XCTAssertEqual([Int(p73.red), Int(p73.green), Int(p73.blue), Int(p73.alpha)], [7, 3, 77, 255])
        // Nothing outside the rect changed: (5,3) and (6,5) keep their positional pixels.
        let p53 = try XCTUnwrap(outlined.pixel(x: 5, y: 3))
        XCTAssertEqual([Int(p53.red), Int(p53.green), Int(p53.blue), Int(p53.alpha)], [5, 3, 77, 255])
        let p65 = try XCTUnwrap(outlined.pixel(x: 6, y: 5))
        XCTAssertEqual([Int(p65.red), Int(p65.green), Int(p65.blue), Int(p65.alpha)], [6, 5, 77, 255])
        // A rect entirely outside changes nothing.
        let outside = ClassicFocus.outline(bitmap, ClassicRect(x: 20, y: 20, width: 4, height: 4))
        XCTAssertEqual(outside.pixels, bitmap.pixels)
        let left = ClassicFocus.outline(bitmap, ClassicRect(x: -8, y: 2, width: 4, height: 3))
        XCTAssertEqual(left.pixels, bitmap.pixels)
    }

    func testOutlineEmptyRect() throws {
        let bitmap = positionalBitmap(width: 8, height: 8, blue: 77)
        // An empty rect: the same pixels come back.
        let emptyWidth = ClassicFocus.outline(bitmap, ClassicRect(x: 2, y: 2, width: 0, height: 3))
        XCTAssertEqual(emptyWidth.pixels, bitmap.pixels)
        let emptyHeight = ClassicFocus.outline(bitmap, ClassicRect(x: 2, y: 2, width: 3, height: 0))
        XCTAssertEqual(emptyHeight.pixels, bitmap.pixels)
        let emptyBoth = ClassicFocus.outline(bitmap, ClassicRect(x: 2, y: 2, width: 0, height: 0))
        XCTAssertEqual(emptyBoth.pixels, bitmap.pixels)
        // The size is kept even when nothing is drawn.
        XCTAssertEqual(emptyWidth.width, bitmap.width)
        XCTAssertEqual(emptyWidth.height, bitmap.height)
    }

    func testOutlineWrapsAt256() throws {
        // A positional bitmap wider than 256: the pixel at x = 256 reads red 0 (256 & 0xFF), so
        // its inversion reads 255. The rect (255, 0, 2, 2) has the border pixel (256, 1) with
        // (256 + 1) odd — left as it is — and (255, 0) with 255 odd — also left; the even ones
        // are (255, 1) (256 even) and (256, 0) (256 even).
        let bitmap = positionalBitmap(width: 258, height: 4, blue: 9)
        let outlined = ClassicFocus.outline(bitmap, ClassicRect(x: 255, y: 0, width: 2, height: 2))
        let p2550 = try XCTUnwrap(outlined.pixel(x: 255, y: 0))
        let p2551 = try XCTUnwrap(outlined.pixel(x: 255, y: 1))
        let p2560 = try XCTUnwrap(outlined.pixel(x: 256, y: 0))
        let p2561 = try XCTUnwrap(outlined.pixel(x: 256, y: 1))
        // (255, 0): 255 + 0 odd — as it is: red 255, green 0.
        XCTAssertEqual([Int(p2550.red), Int(p2550.green)], [255, 0])
        // (255, 1): 256 even — inverted: 255 − 255 = 0, 255 − 1 = 254.
        XCTAssertEqual([Int(p2551.red), Int(p2551.green)], [0, 254])
        // (256, 0): 256 even — inverted: the pixel reads (0, 0), so 255 − 0 = 255, 255 − 0 = 255.
        XCTAssertEqual([Int(p2560.red), Int(p2560.green)], [255, 255])
        // (256, 1): 257 odd — as it is: the pixel reads (0, 1).
        XCTAssertEqual([Int(p2561.red), Int(p2561.green)], [0, 1])
        // An inverted pixel inverts its blue as well (255 − 9); the alpha is kept.
        XCTAssertEqual([Int(p2560.blue), Int(p2560.alpha)], [246, 255])
    }
}