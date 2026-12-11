import Foundation
import XCTest
@testable import TuneMenderCore

/// Builds BMP files in memory. Rows are given top-down in the test and written bottom-up by the
/// builder unless `topDown` is set (which writes them as they are and stores a negative height).
private struct BMPBuilder {
    var width: Int = 2
    /// Positive = rows stored bottom-up; the builder negates it when `topDown` is set.
    var height: Int = 2
    var bits: Int = 24
    var compression: UInt32 = 0
    /// 12 (BITMAPCOREHEADER) or one of 40, 52, 56, 108, 124.
    var headerSize: UInt32 = 40
    /// Written at 46; nil writes 0 (the header then implies 2^bits entries).
    var colorsUsed: UInt32?
    /// Palette entries as (blue, green, red); a reserved 0 byte is added for header sizes ≥ 40.
    var palette: [(blue: UInt8, green: UInt8, red: UInt8)] = []
    /// Colour masks for BI_BITFIELDS: inside the header for sizes ≥ 52, after it for size 40.
    var masks: (red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32)?
    /// Raw pixel bytes of each row, top-down. Padded to the row's byte count with zeros.
    var rows: [[UInt8]] = []
    /// Raw pixel-data bytes (RLE streams, or rows without their last padding); replaces `rows`.
    var pixelData: [UInt8]?
    var topDown: Bool = false
    /// bfOffBits; nil computes the end of the palette (plus masks for size 40 bit fields).
    var offBits: Int?
    /// Drops this many bytes from the end of the file, to cut data short.
    var dropTrailingBytes: Int = 0

    func build() -> Data {
        var out = Data()
        out += Data([0x42, 0x4D])                       // "BM"
        out += Self.u32(0)                             // file size, ignored
        out += Self.u32(0)                             // reserved
        let paletteBytes = palette.count * (headerSize == 12 ? 3 : 4)
        var computedOffBits = 14 + Int(headerSize) + paletteBytes
        if headerSize == 40 && compression == 3 { computedOffBits += 12 }
        out += Self.u32(UInt32(offBits ?? computedOffBits))

        // Info header.
        out += Self.u32(headerSize)
        if headerSize == 12 {
            out += Self.u16(UInt16(width))
            out += Self.i16(Int16(height))
            out += Self.u16(1)                         // planes
            out += Self.u16(UInt16(bits))
        } else {
            out += Self.i32(Int32(width))
            out += Self.i32(Int32(topDown ? -height : height))
            out += Self.u16(1)                         // planes
            out += Self.u16(UInt16(bits))
            out += Self.u32(compression)
            out += Self.u32(0)                         // image size, ignored
            out += Self.i32(0)                         // x ppm
            out += Self.i32(0)                         // y ppm
            out += Self.u32(colorsUsed ?? 0)
            out += Self.u32(0)                         // important colours
            if headerSize >= 52 {
                // The masks sit inside the header for 52 and above: red at 54, green at 58,
                // blue at 62, alpha at 66 when the size is 56 or more.
                if let masks {
                    out += Self.u32(masks.red)
                    out += Self.u32(masks.green)
                    out += Self.u32(masks.blue)
                    if headerSize >= 56 {
                        out += Self.u32(masks.alpha)   // alpha mask, 56 and above
                        for _ in 0 ..< (headerSize - 56) / 4 { out += Self.u32(0) }
                    }
                } else {
                    for _ in 0 ..< (headerSize - 40) / 4 { out += Self.u32(0) }
                }
            }
        }
        // The three masks that follow a size-40 BI_BITFIELDS header.
        if headerSize == 40, compression == 3, let masks {
            out += Self.u32(masks.red)
            out += Self.u32(masks.green)
            out += Self.u32(masks.blue)
        }

        // Palette: blue, green, red (, reserved for sizes ≥ 40).
        for entry in palette {
            out += Data([entry.blue, entry.green, entry.red])
            if headerSize >= 40 { out += Data([0]) }
        }

        // Pixel data.
        if let pixelData {
            out += Data(pixelData)
        } else {
            let rowBytes = ((bits * width + 31) / 32) * 4
            let stored = topDown ? rows : rows.reversed()
            for row in stored {
                var padded = row
                if padded.count < rowBytes {
                    padded += [UInt8](repeating: 0, count: rowBytes - padded.count)
                }
                out += Data(padded)
            }
        }

        if dropTrailingBytes > 0 {
            out.removeLast(min(dropTrailingBytes, out.count))
        }
        return out
    }

    // MARK: Little-endian writers

    static func u16(_ value: UInt16) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    static func i16(_ value: Int16) -> Data { u16(UInt16(bitPattern: value)) }

    static func u32(_ value: UInt32) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    static func i32(_ value: Int32) -> Data { u32(UInt32(bitPattern: value)) }
}

/// A palette of `count` entries, entry i = (blue 0, green i × 8, red 255 − i × 8), so every entry
/// is easy to tell apart. The arithmetic wraps, which is fine: the tests look entries up by index.
private func palette(_ count: Int) -> [(blue: UInt8, green: UInt8, red: UInt8)] {
    (0 ..< count).map {
        (blue: 0, green: UInt8(truncatingIfNeeded: $0 * 8), red: UInt8(truncatingIfNeeded: 255 - $0 * 8))
    }
}

/// The small palette the RLE tests use: 0 black, 1 red, 2 green, 3 blue.
private let rlePalette: [(blue: UInt8, green: UInt8, red: UInt8)] = [
    (blue: 0, green: 0, red: 0),
    (blue: 0, green: 0, red: 255),
    (blue: 0, green: 255, red: 0),
    (blue: 255, green: 0, red: 0),
]

/// The RGBA bytes of one row of `bitmap`, counting rows from the top.
private func row(_ bitmap: ClassicBitmap, _ y: Int) -> [UInt8] {
    Array(bitmap.pixels[4 * bitmap.width * y ..< 4 * bitmap.width * (y + 1)])
}

/// The RGBA bytes of `indices` looked up in `palette`.
private func expected(_ indices: [Int], _ palette: [(blue: UInt8, green: UInt8, red: UInt8)]) -> [UInt8] {
    indices.flatMap { [palette[$0].red, palette[$0].green, palette[$0].blue, 255] }
}

final class ClassicBitmapTests: XCTestCase {
    // MARK: Helpers

    private func decode(_ data: Data, _ limits: ClassicBitmapLimits = .standard) throws -> ClassicBitmap {
        try ClassicBitmap(bmp: data, limits: limits)
    }

    private func expect(_ data: Data, limits: ClassicBitmapLimits = .standard,
                        _ error: ClassicBitmapError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try decode(data, limits), file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicBitmapError, error, file: file, line: line)
        }
    }

    // MARK: 24 bits

    func test24BitBottomUpAndTopDownAgree() throws {
        // Row 0 on top, row 1 below; the builder stores it bottom-up.
        let topRow: [UInt8] = [255, 0, 0,   0, 255, 0,   0, 0, 255]
        let bottomRow: [UInt8] = [10, 20, 30,   40, 50, 60,   70, 80, 90]
        let bottomUp = BMPBuilder(width: 3, height: 2, bits: 24, rows: [topRow, bottomRow]).build()
        let topDown = BMPBuilder(width: 3, height: 2, bits: 24, rows: [topRow, bottomRow],
                                 topDown: true).build()

        let first = try decode(bottomUp)
        let second = try decode(topDown)
        XCTAssertEqual(first.width, 3)
        XCTAssertEqual(first.height, 2)
        XCTAssertEqual(first.pixels, second.pixels, "top-down and bottom-up must give the same pixels")

        // BGR in, RGBA out, alpha 255.
        XCTAssertEqual(row(first, 0), [0, 0, 255, 255,   0, 255, 0, 255,   255, 0, 0, 255])
        XCTAssertEqual(row(first, 1), [30, 20, 10, 255,   60, 50, 40, 255,   90, 80, 70, 255])
        XCTAssertEqual(first.pixel(x: 0, y: 0)?.blue, 255)
        XCTAssertEqual(first.pixel(x: 1, y: 1)?.green, 50)
    }

    // MARK: Palettes

    func test8BitWithFullPalette() throws {
        let data = BMPBuilder(width: 3, height: 2, bits: 8,
                              colorsUsed: 0,          // the header implies 256 entries
                              palette: palette(256),
                              rows: [[0, 1, 2], [255, 254, 3]]).build()
        let bitmap = try decode(data)
        let entries = palette(256)
        XCTAssertEqual(row(bitmap, 0), expected([0, 1, 2], entries))
        XCTAssertEqual(row(bitmap, 1), expected([255, 254, 3], entries))
    }

    func test8BitWithShortPalette() throws {
        // colours used = 4: only four entries exist; index 9 decodes as black.
        let data = BMPBuilder(width: 3, height: 1, bits: 8,
                              colorsUsed: 4,
                              palette: palette(4),
                              rows: [[0, 1, 9]]).build()
        let bitmap = try decode(data)
        let entries = palette(4)
        XCTAssertEqual(row(bitmap, 0), expected([0, 1], entries) + [0, 0, 0, 255])
    }

    func test4BitOddWidth() throws {
        // 3 pixels per row: high nibble first, the row is 2 bytes of pixels + 2 of padding.
        let data = BMPBuilder(width: 3, height: 2, bits: 4,
                              colorsUsed: 16,
                              palette: palette(16),
                              rows: [[0x12, 0x30], [0x45, 0x67]]).build()
        let bitmap = try decode(data)
        let entries = palette(16)
        XCTAssertEqual(row(bitmap, 0), expected([1, 2, 3], entries))
        XCTAssertEqual(row(bitmap, 1), expected([4, 5, 6], entries))
    }

    func test1BitWidthNine() throws {
        // 9 pixels: two bytes of pixels (most significant bit first) + 2 bytes of padding.
        let data = BMPBuilder(width: 9, height: 1, bits: 1,
                              colorsUsed: 2,
                              palette: palette(2),
                              rows: [[0b1010_0000, 0b11]]).build()
        let bitmap = try decode(data)
        let entries = palette(2)
        // 0b1010_0000 then 0b0000_0011: the ninth pixel is the top bit of the second byte, 0.
        XCTAssertEqual(row(bitmap, 0), expected([1, 0, 1, 0, 0, 0, 0, 0, 0], entries))
    }

    func testCoreHeader8BitWithThreeBytePalette() throws {
        let data = BMPBuilder(width: 3, height: 1, bits: 8, headerSize: 12,
                              palette: palette(256),
                              rows: [[0, 1, 2]]).build()
        let bitmap = try decode(data)
        // The core palette is blue, green, red with no reserved byte.
        let entries = palette(256)
        XCTAssertEqual(row(bitmap, 0), expected([0, 1, 2], entries))
    }

    // MARK: 16 and 32 bits

    func test16Bit555() throws {
        // Pure red 0x7C00 → 255, 0, 0; pure green 0x03E0 → 0, 255, 0; pure blue 0x001F → 0, 0, 255.
        let values: [UInt32] = [0x7C00, 0x03E0, 0x001F]
        let pixels: [[UInt8]] = values.map { value in
            [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
        }
        let data = BMPBuilder(width: 3, height: 1, bits: 16, rows: [pixels.flatMap { $0 }]).build()
        let bitmap = try decode(data)
        XCTAssertEqual(row(bitmap, 0), [255, 0, 0, 255,   0, 255, 0, 255,   0, 0, 255, 255])
    }

    func test16BitBitFields565() throws {
        // 5-6-5 with the masks given: pure green 0x07E0 → 0, 255, 0. The second pixel, 0x7C00:
        // red 0x7800 >> 11 = 15 → 15 × 255 / 31 = 123; green 0x0400 >> 5 = 32 → 32 × 255 / 63 = 129.
        let data = BMPBuilder(width: 2, height: 1, bits: 16, compression: 3,
                              masks: (red: 0x0000F800, green: 0x000007E0,
                                      blue: 0x0000001F, alpha: 0),
                              pixelData: [0xE0, 0x07,   0x00, 0x7C]).build()
        let bitmap = try decode(data)
        XCTAssertEqual(row(bitmap, 0), [0, 255, 0, 255,   123, 129, 0, 255])
    }

    func test32BitCompressionZeroIgnoresFourthByte() throws {
        let data = BMPBuilder(width: 2, height: 1, bits: 32,
                              rows: [[0x11, 0x22, 0x33, 0x00,   0x44, 0x55, 0x66, 0xFF]]).build()
        let bitmap = try decode(data)
        XCTAssertEqual(row(bitmap, 0), [0x33, 0x22, 0x11, 255,   0x66, 0x55, 0x44, 255])
    }

    func test32BitBitFieldsWithAlpha() throws {
        // Header size 124, masks inside the header, alpha mask 0xFF000000.
        let data = BMPBuilder(width: 2, height: 1, bits: 32, compression: 3, headerSize: 124,
                              masks: (red: 0x00FF0000, green: 0x0000FF00,
                                      blue: 0x000000FF, alpha: 0xFF000000),
                              pixelData: [0x10, 0x20, 0x30, 0x80,   0x40, 0x50, 0x60, 0x00]).build()
        let bitmap = try decode(data)
        // Alpha 0x80 → 128; alpha 0x00 → 0 (the mask is not 0, so the byte is not ignored).
        XCTAssertEqual(row(bitmap, 0), [0x30, 0x20, 0x10, 128,   0x60, 0x50, 0x40, 0])
    }

    func test32BitBitFieldsWithoutAlphaMask() throws {
        // Header size 56, alpha mask 0: alpha is 255.
        let data = BMPBuilder(width: 1, height: 1, bits: 32, compression: 3, headerSize: 56,
                              masks: (red: 0x00FF0000, green: 0x0000FF00,
                                      blue: 0x000000FF, alpha: 0),
                              pixelData: [0x01, 0x02, 0x03, 0x04]).build()
        let bitmap = try decode(data)
        XCTAssertEqual(row(bitmap, 0), [0x03, 0x02, 0x01, 255])
    }

    // MARK: RLE8

    func testRLE8RunsAbsoluteEndOfLineEndOfBitmapAndDelta() throws {
        // 3×2, bottom-up. Stream: one red on the bottom row; delta right 1; end of line; an
        // absolute run of three (odd length: one padding byte); end of bitmap.
        var stream = [UInt8]()
        stream += [1, 1]              // one pixel of index 1 (bottom row, x 0)
        stream += [0, 2, 1, 0]        // delta: right 1 → x 2, no row change
        stream += [0, 0]              // end of line → top row, x 0
        stream += [0, 3]              // absolute run of 3 pixels: indices 0, 1, 2 …
        stream += [0, 1, 2]           //   … then one padding byte (odd run)
        stream += [0]
        stream += [0, 1]              // end of bitmap
        let data = BMPBuilder(width: 3, height: 2, bits: 8, compression: 1,
                              colorsUsed: 4, palette: rlePalette, pixelData: stream).build()
        let bitmap = try decode(data)
        // Bottom row: red, then black. Top row: black, red, green (the absolute run).
        XCTAssertEqual(row(bitmap, 0), expected([0, 1, 2], rlePalette))
        XCTAssertEqual(row(bitmap, 1), expected([1, 0, 0], rlePalette))
    }

    func testRLE8WithoutEndMarkerStillDecodes() throws {
        // Two red pixels, then the data simply stops.
        let stream: [UInt8] = [2, 1]
        let data = BMPBuilder(width: 3, height: 2, bits: 8, compression: 1,
                              colorsUsed: 4, palette: rlePalette, pixelData: stream).build()
        let bitmap = try decode(data)
        // The bottom row starts with the two red; everything else stays at palette index 0.
        XCTAssertEqual(row(bitmap, 1), expected([1, 1, 0], rlePalette))
        XCTAssertEqual(row(bitmap, 0), expected([0, 0, 0], rlePalette))
    }

    func testRLE8RunOverflowingTheRowIsClipped() throws {
        // A run of ten pixels on a 3×2 image: three on the bottom row, the rest clipped at the
        // end of the row without crashing; the top row stays at index 0.
        let stream: [UInt8] = [10, 1, 0, 1]
        let data = BMPBuilder(width: 3, height: 2, bits: 8, compression: 1,
                              colorsUsed: 4, palette: rlePalette, pixelData: stream).build()
        let bitmap = try decode(data)
        XCTAssertEqual(row(bitmap, 1), expected([1, 1, 1], rlePalette))
        XCTAssertEqual(row(bitmap, 0), expected([0, 0, 0], rlePalette))
    }

    // MARK: RLE4

    func testRLE4EncodedRunAndAbsoluteRun() throws {
        // 5×2, bottom-up. The absolute run comes first, on the bottom row: five pixels from
        // 0x10, 0x45, 0x31 → 1, 0, 4, 5, 3 (high nibble first; ceil(5 / 2) = 3 bytes, an odd
        // count leaves one padding byte). After an end of line, the encoded run on the top row:
        // two pixels alternating the nibbles of 0x23 → 2, 3.
        var stream = [UInt8]()
        stream += [0, 5]
        stream += [0x10, 0x45, 0x31, 0x00]   // three bytes of run + one padding byte
        stream += [0, 0]                     // end of line
        stream += [2, 0x23]                  // encoded run on the top row
        stream += [0, 1]                     // end of bitmap
        // A sixteen-entry palette, so every nibble 0…15 is a real entry.
        let data = BMPBuilder(width: 5, height: 2, bits: 4, compression: 2,
                              colorsUsed: 16, palette: palette(16), pixelData: stream).build()
        let bitmap = try decode(data)
        let entries = palette(16)
        XCTAssertEqual(row(bitmap, 0), expected([2, 3, 0, 0, 0], entries))
        XCTAssertEqual(row(bitmap, 1), expected([1, 0, 4, 5, 3], entries))
    }

    // MARK: Sizes, offsets and padding

    func testLastRowMayMissItsPadding() throws {
        // 3×2, 24 bits: rowBytes is 12, a row of pixels is 9. The builder writes the first
        // (stored, i.e. bottom) row whole and the second row without its padding.
        let topRow: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8, 9]
        let bottomRow: [UInt8] = topRow.map { UInt8(255 - $0) }
        let data = BMPBuilder(width: 3, height: 2, bits: 24,
                              pixelData: bottomRow + [0, 0, 0] + topRow).build()
        let bitmap = try decode(data)
        // Blue, green, red in the file; red, green, blue, alpha out.
        XCTAssertEqual(row(bitmap, 0), [3, 2, 1, 255,   6, 5, 4, 255,   9, 8, 7, 255])
        XCTAssertEqual(row(bitmap, 1), [252, 253, 254, 255,   249, 250, 251, 255,   246, 247, 248, 255])
    }

    func testZeroOffBitsFallsBackToTheEndOfThePalette() throws {
        // 3×1, 8 bits, a palette of 4 entries (16 bytes). bfOffBits = 0: the pixels must be
        // found at the end of the palette, not at byte 0.
        let data = BMPBuilder(width: 3, height: 1, bits: 8, colorsUsed: 4,
                              palette: palette(4), rows: [[1, 2, 3]]).build()
        var bytes = [UInt8](data)
        // bfOffBits is the UInt32 at 10.
        bytes[10] = 0; bytes[11] = 0; bytes[12] = 0; bytes[13] = 0
        let bitmap = try decode(Data(bytes))
        let entries = palette(4)
        XCTAssertEqual(row(bitmap, 0), expected([1, 2, 3], entries))
    }

    func testOffBitsBeforeTheEndOfThePaletteIsIgnored() throws {
        // bfOffBits points into the middle of the palette: the decoder uses the end of the
        // palette instead, and the pixels are still found.
        let builder = BMPBuilder(width: 3, height: 1, bits: 8, colorsUsed: 4,
                                 palette: palette(4), rows: [[1, 2, 3]], offBits: 60)
        // The palette starts at 54 and ends at 70, so 60 is inside it.
        let bitmap = try decode(builder.build())
        let entries = palette(4)
        XCTAssertEqual(row(bitmap, 0), expected([1, 2, 3], entries))
    }

    // MARK: Errors

    func testNotABitmap() {
        expect(Data("NOT A BMP FILE AT ALL, REALLY".utf8), .notABitmap)
        expect(Data(), .notABitmap)
        expect(Data([0x42, 0x4D]), .notABitmap)               // "BM" and nothing else
        expect(Data(repeating: 0x42, count: 10), .notABitmap) // ten bytes of data
    }

    func testUnsupportedHeaders() {
        expect(BMPBuilder(width: 2, height: 2, bits: 24, headerSize: 16).build(),
               .unsupported("header 16"))
        expect(BMPBuilder(width: 2, height: 2, bits: 24, headerSize: 64).build(),
               .unsupported("header 64"))
    }

    func testUnsupportedDepthsAndCompressions() {
        expect(BMPBuilder(width: 2, height: 2, bits: 2).build(), .unsupported("2 bits"))
        expect(BMPBuilder(width: 2, height: 2, bits: 24, compression: 4).build(),
               .unsupported("compression 4"))
        expect(BMPBuilder(width: 2, height: 2, bits: 24, compression: 1).build(),
               .unsupported("compression 1"))   // RLE8 needs 8 bits
        expect(BMPBuilder(width: 2, height: 2, bits: 8, compression: 2).build(),
               .unsupported("compression 2"))   // RLE4 needs 4 bits
        expect(BMPBuilder(width: 2, height: 2, bits: 16, compression: 1).build(),
               .unsupported("compression 1"))   // RLE8 needs 8 bits
    }

    func testBadSizes() {
        expect(BMPBuilder(width: 0, height: 2, bits: 24).build(), .badSize)
        expect(BMPBuilder(width: 2, height: 0, bits: 24).build(), .badSize)
        expect(BMPBuilder(width: 5000, height: 2, bits: 24).build(), .badSize)
        expect(BMPBuilder(width: 2, height: 5000, bits: 24).build(), .badSize)

        var limits = ClassicBitmapLimits()
        limits.pixels = 1_000_000
        expect(BMPBuilder(width: 3000, height: 3000, bits: 24).build(), limits: limits, .badSize)
    }

    func testTruncatedData() {
        // Pixel data cut short: the rows do not fit.
        let pixelCut = BMPBuilder(width: 3, height: 2, bits: 24,
                                  rows: [[1, 2, 3], [4, 5, 6]], dropTrailingBytes: 5)
        expect(pixelCut.build(), .truncated)

        // Palette cut short.
        let paletteCut = BMPBuilder(width: 3, height: 1, bits: 8, colorsUsed: 4,
                                    palette: palette(4), rows: [[1, 2, 3]], dropTrailingBytes: 10)
        expect(paletteCut.build(), .truncated)
    }

    func testTooLarge() {
        var limits = ClassicBitmapLimits()
        limits.fileBytes = 64
        let data = BMPBuilder(width: 3, height: 2, bits: 24,
                              rows: [[1, 2, 3], [4, 5, 6]]).build()
        expect(data, limits: limits, .tooLarge)
    }

    // MARK: pixel and cropped

    func testPixelOutsideIsNil() {
        let bitmap = ClassicBitmap(width: 4, height: 4,
                                   pixels: [UInt8](repeating: 0, count: 4 * 4 * 4))
        XCTAssertNotNil(bitmap.pixel(x: 0, y: 0))
        XCTAssertNotNil(bitmap.pixel(x: 3, y: 3))
        XCTAssertNil(bitmap.pixel(x: -1, y: 0))
        XCTAssertNil(bitmap.pixel(x: 0, y: -1))
        XCTAssertNil(bitmap.pixel(x: 4, y: 0))
        XCTAssertNil(bitmap.pixel(x: 0, y: 4))
    }

    func testCropped() throws {
        var pixels = [UInt8]()
        for y in 0 ..< 4 {
            for x in 0 ..< 4 {
                pixels += [UInt8(x), UInt8(y), 0, 255]
            }
        }
        let bitmap = ClassicBitmap(width: 4, height: 4, pixels: pixels)

        let middle = try XCTUnwrap(bitmap.cropped(ClassicRect(x: 1, y: 1, width: 2, height: 2)))
        XCTAssertEqual(middle.width, 2)
        XCTAssertEqual(middle.height, 2)
        XCTAssertEqual(middle.pixel(x: 0, y: 0)?.red, 1)
        XCTAssertEqual(middle.pixel(x: 0, y: 0)?.green, 1)
        XCTAssertEqual(middle.pixel(x: 1, y: 0)?.red, 2)
        XCTAssertEqual(middle.pixel(x: 0, y: 1)?.green, 2)
        XCTAssertEqual(middle.pixel(x: 1, y: 1)?.red, 2)
        XCTAssertEqual(middle.pixel(x: 1, y: 1)?.green, 2)

        // Crosses an edge, zero size, negative x or y: nil.
        XCTAssertNil(bitmap.cropped(ClassicRect(x: 3, y: 0, width: 2, height: 1)))
        XCTAssertNil(bitmap.cropped(ClassicRect(x: 0, y: 3, width: 1, height: 2)))
        XCTAssertNil(bitmap.cropped(ClassicRect(x: 0, y: 0, width: 0, height: 1)))
        XCTAssertNil(bitmap.cropped(ClassicRect(x: 0, y: 0, width: 1, height: 0)))
        XCTAssertNil(bitmap.cropped(ClassicRect(x: -1, y: 0, width: 1, height: 1)))
        XCTAssertNil(bitmap.cropped(ClassicRect(x: 0, y: -1, width: 1, height: 1)))
        // The whole image is allowed.
        XCTAssertNotNil(bitmap.cropped(ClassicRect(x: 0, y: 0, width: 4, height: 4)))
    }

    func testMemberwiseInitKeepsWhatItIsGiven() {
        let pixels: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
        let bitmap = ClassicBitmap(width: 2, height: 1, pixels: pixels)
        XCTAssertEqual(bitmap.width, 2)
        XCTAssertEqual(bitmap.height, 1)
        XCTAssertEqual(bitmap.pixels, pixels)
        XCTAssertEqual(bitmap.pixel(x: 0, y: 0)?.red, 1)
        XCTAssertEqual(bitmap.pixel(x: 0, y: 0)?.alpha, 4)
        XCTAssertEqual(bitmap.pixel(x: 1, y: 0)?.red, 5)
    }
}