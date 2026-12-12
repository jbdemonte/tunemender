import XCTest
import Compression
import Foundation
@testable import TuneMenderCore

/// Builds PNG files in memory. Every byte is written here by hand — stored deflate blocks, the
/// zlib header, the Adler-32 trailer and the CRC-32s — so the reader is tested against bytes the
/// test owns and every expected pixel below can be recomputed from the builder's own inputs.
/// `rows` holds the picture as the file stores it: one filtered row per row, each a filter byte
/// and the stride bytes (the filters are undone by the reader, so the tests compute filtered
/// rows themselves when they test a filter).
private struct PNGBuilder {
    var width = 1
    var height = 1
    var depth = 8
    var colourType = 2
    /// The IHDR fields compression, filter and interlace; 0, 0 and 0 in every file but the
    /// refusals that name them.
    var compression = 0
    var filterMethod = 0
    var interlace = 0
    /// Chunks between the IHDR and the IDATs, in file order: PLTE, tRNS, ancillary chunks
    /// (gAMA and the like) and, for the refusals, a second IHDR or an unknown critical chunk.
    var extras: [(type: String, data: [UInt8])] = []
    /// One filtered row each: a filter byte and the stride bytes.
    var rows: [[UInt8]] = []
    /// Splits the zlib stream into IDAT chunks of these sizes, cycled; 0 is an empty chunk.
    /// Empty means one chunk holding the whole stream.
    var idatSplit: [Int] = []
    /// Data for IEND; empty in every file but the refusal that names it.
    var iendData: [UInt8] = []
    /// Bytes appended after IEND, which the reader ignores.
    var afterIEND: [UInt8] = []
    /// The type of a chunk whose declared CRC is flipped, for the checksum refusals.
    var breakCRCOf: String? = nil
    /// The two zlib header bytes; 0x78 0x9C in every file but the refusals that name them.
    var zlibHeader: [UInt8] = [0x78, 0x9C]

    func build() -> Data {
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let header: [UInt8] = [
            UInt8(truncatingIfNeeded: width >> 24), UInt8(truncatingIfNeeded: width >> 16),
            UInt8(truncatingIfNeeded: width >> 8), UInt8(truncatingIfNeeded: width),
            UInt8(truncatingIfNeeded: height >> 24), UInt8(truncatingIfNeeded: height >> 16),
            UInt8(truncatingIfNeeded: height >> 8), UInt8(truncatingIfNeeded: height),
            UInt8(depth), UInt8(colourType), UInt8(compression), UInt8(filterMethod),
            UInt8(interlace),
        ]
        file += chunk("IHDR", header)
        for extra in extras {
            file += chunk(extra.type, extra.data)
        }
        let stream = zlibStream()
        for piece in pieces(of: stream) {
            file += chunk("IDAT", piece)
        }
        file += chunk("IEND", iendData)
        file += afterIEND
        return Data(file)
    }

    /// One chunk: the length, the type, the data and the CRC over type and data. `breakCRCOf`
    /// flips the declared CRC of the chunk whose type it names.
    private func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(12 + data.count)
        let length = UInt32(data.count)
        out += [UInt8(truncatingIfNeeded: length >> 24), UInt8(truncatingIfNeeded: length >> 16),
                UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length)]
        out += Array(type.utf8)
        out += data
        var crc = Self.crc32(Array(type.utf8) + data)
        if type == breakCRCOf {
            crc ^= 0xFF
        }
        out += [UInt8(truncatingIfNeeded: crc >> 24), UInt8(truncatingIfNeeded: crc >> 16),
                UInt8(truncatingIfNeeded: crc >> 8), UInt8(truncatingIfNeeded: crc)]
        return out
    }

    /// The zlib stream of `rows`: the header (CMF 0x78, FLG 0x9C: 30 876 is a multiple of 31),
    /// the rows as stored deflate blocks — one final block, or blocks of at most 65 535 bytes —
    /// and the Adler-32 of the rows, big-endian. A stored block holds every byte it carries, so
    /// the final block ends after every useful byte was produced.
    private func zlibStream() -> [UInt8] {
        var raw = [UInt8]()
        for row in rows {
            raw += row
        }
        var blocks = [[UInt8]]()
        var start = 0
        while start < raw.count {
            let end = min(start + 65_535, raw.count)
            blocks.append(Array(raw[start ..< end]))
            start = end
        }
        if blocks.isEmpty {
            blocks.append([])
        }
        var stream: [UInt8] = zlibHeader
        for (index, block) in blocks.enumerated() {
            stream.append(index == blocks.count - 1 ? 0x01 : 0x00)
            let length = UInt16(truncatingIfNeeded: block.count)
            let complement = ~length
            stream += [UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8),
                       UInt8(truncatingIfNeeded: complement), UInt8(truncatingIfNeeded: complement >> 8)]
            stream += block
        }
        let adler = Self.adler32(raw)
        stream += [UInt8(truncatingIfNeeded: adler >> 24), UInt8(truncatingIfNeeded: adler >> 16),
                   UInt8(truncatingIfNeeded: adler >> 8), UInt8(truncatingIfNeeded: adler)]
        return stream
    }

    /// The stream split into IDAT chunks by `idatSplit` (sizes cycled, 0 an empty chunk), or the
    /// whole stream in one chunk.
    private func pieces(of stream: [UInt8]) -> [[UInt8]] {
        guard !idatSplit.isEmpty else { return [stream] }
        var pieces = [[UInt8]]()
        var index = 0
        var next = 0
        var skipped = 0
        while index < stream.count, skipped < idatSplit.count {
            let size = idatSplit[next % idatSplit.count]
            next += 1
            if size == 0 {
                skipped += 1
                pieces.append([])
                continue
            }
            let end = min(index + size, stream.count)
            pieces.append(Array(stream[index ..< end]))
            index = end
        }
        return pieces
    }

    /// A private copy of the CRC-32 the reader computes, polynomial 0xEDB88320.
    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0 ..< 256 {
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            table[index] = value
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    /// A private copy of the Adler-32 the reader checks against the trailer.
    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        return (b << 16) | a
    }
}

/// The file with the four CRC bytes of its first chunk of `type` replaced by `crc`
/// (the refusals that name a checksum).
private func replacingCRC(of file: Data, type: String, with crc: UInt32) -> Data {
    var out = [UInt8](file)
    var offset = 8
    while offset + 8 <= out.count {
        let length = Int(out[offset]) << 24 | Int(out[offset + 1]) << 16
            | Int(out[offset + 2]) << 8 | Int(out[offset + 3])
        let typeBytes = [out[offset + 4], out[offset + 5], out[offset + 6], out[offset + 7]]
        if String(decoding: typeBytes, as: UTF8.self) == type {
            let crcAt = offset + 8 + length
            guard crcAt + 4 <= out.count else { return Data(file) }
            out[crcAt] = UInt8(truncatingIfNeeded: crc >> 24)
            out[crcAt + 1] = UInt8(truncatingIfNeeded: crc >> 16)
            out[crcAt + 2] = UInt8(truncatingIfNeeded: crc >> 8)
            out[crcAt + 3] = UInt8(truncatingIfNeeded: crc)
            return Data(out)
        }
        guard length <= out.count - offset - 8 else { return Data(file) }
        offset += 12 + length
    }
    return Data(file)
}

/// The file with its single IDAT chunk made whole again: `dataLength` is what the chunk's data
/// now holds, the declared length is set to it, and the declared CRC is recomputed over the
/// type and the data. A test that grows or shrinks IDAT data by hand uses this so the walk
/// passes and the check the test names — the inflate's, not the walk's — refuses the file.
private func repairingIDATCRC(of file: Data, dataLength: Int) -> Data {
    var out = [UInt8](file)
    var offset = 8
    while offset + 8 <= out.count {
        let length = Int(out[offset]) << 24 | Int(out[offset + 1]) << 16
            | Int(out[offset + 2]) << 8 | Int(out[offset + 3])
        let typeBytes = [out[offset + 4], out[offset + 5], out[offset + 6], out[offset + 7]]
        if String(decoding: typeBytes, as: UTF8.self) == "IDAT" {
            let dataStart = offset + 8
            let crcAt = dataStart + dataLength
            guard dataLength >= 0, crcAt + 4 <= out.count else { return Data(file) }
            let lengthBytes = UInt32(dataLength)
            out[offset] = UInt8(truncatingIfNeeded: lengthBytes >> 24)
            out[offset + 1] = UInt8(truncatingIfNeeded: lengthBytes >> 16)
            out[offset + 2] = UInt8(truncatingIfNeeded: lengthBytes >> 8)
            out[offset + 3] = UInt8(truncatingIfNeeded: lengthBytes)
            let crc = PNGBuilderCRC.crc32(Array("IDAT".utf8) + Array(out[dataStart ..< crcAt]))
            out[crcAt] = UInt8(truncatingIfNeeded: crc >> 24)
            out[crcAt + 1] = UInt8(truncatingIfNeeded: crc >> 16)
            out[crcAt + 2] = UInt8(truncatingIfNeeded: crc >> 8)
            out[crcAt + 3] = UInt8(truncatingIfNeeded: crc)
            return Data(out)
        }
        guard length <= out.count - offset - 8 else { return Data(file) }
        offset += 12 + length
    }
    return Data(file)
}

/// The file with the four Adler-32 trailer bytes of its single IDAT chunk replaced by `adler`.
/// The chunk's declared CRC still covers the old bytes, so the file fails the walk's checksum;
/// `repairingIDATCRC` fixes that when the test means the inflate's own adler check to refuse it.
private func replacingAdler(of file: Data, adler: UInt32) -> Data {
    var out = [UInt8](file)
    var offset = 8
    while offset + 8 <= out.count {
        let length = Int(out[offset]) << 24 | Int(out[offset + 1]) << 16
            | Int(out[offset + 2]) << 8 | Int(out[offset + 3])
        let typeBytes = [out[offset + 4], out[offset + 5], out[offset + 6], out[offset + 7]]
        if String(decoding: typeBytes, as: UTF8.self) == "IDAT" {
            // The trailer is the last four bytes of the chunk's data.
            let at = offset + 8 + length - 4
            guard at >= offset + 8 else { return Data(file) }
            out[at] = UInt8(truncatingIfNeeded: adler >> 24)
            out[at + 1] = UInt8(truncatingIfNeeded: adler >> 16)
            out[at + 2] = UInt8(truncatingIfNeeded: adler >> 8)
            out[at + 3] = UInt8(truncatingIfNeeded: adler)
            return Data(out)
        }
        guard length <= out.count - offset - 8 else { return Data(file) }
        offset += 12 + length
    }
    return Data(file)
}

/// One chunk as the file writes it: length, type, data and the CRC over type and data.
private func chunkBytes(_ type: String, _ data: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    let length = UInt32(data.count)
    out += [UInt8(truncatingIfNeeded: length >> 24), UInt8(truncatingIfNeeded: length >> 16),
            UInt8(truncatingIfNeeded: length >> 8), UInt8(truncatingIfNeeded: length)]
    out += Array(type.utf8)
    out += data
    let crc = PNGBuilderCRC.crc32(Array(type.utf8) + data)
    out += [UInt8(truncatingIfNeeded: crc >> 24), UInt8(truncatingIfNeeded: crc >> 16),
            UInt8(truncatingIfNeeded: crc >> 8), UInt8(truncatingIfNeeded: crc)]
    return out
}

/// The CRC-32 the reader computes, exposed for the helpers above (a private copy of the same
/// polynomial, 0xEDB88320).
private enum PNGBuilderCRC {
    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0 ..< 256 {
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            table[index] = value
        }
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

/// The RGBA bytes of one row of `bitmap`, counting rows from the top.
private func row(_ bitmap: ClassicBitmap, _ y: Int) -> [UInt8] {
    Array(bitmap.pixels[4 * bitmap.width * y ..< 4 * bitmap.width * (y + 1)])
}

/// A deterministic splitmix64, fixed seed: the fuzz mutations are the same on every run.
private struct FuzzRandom {
    private var state: UInt64 = 0x5EED_1985

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return z
    }
}

final class ClassicPNGTests: XCTestCase {
    // MARK: Helpers

    private func decode(_ data: Data, limits: ClassicBitmapLimits = .standard,
                        workBudget: Int = 128 * 1024 * 1024,
                        isCancelled: @escaping () -> Bool = { false }) throws -> ClassicBitmap {
        try ClassicPNG.decode(data, limits: limits, workBudget: workBudget, isCancelled: isCancelled)
    }

    private func expect(_ data: Data, limits: ClassicBitmapLimits = .standard,
                        workBudget: Int = 128 * 1024 * 1024,
                        _ error: ClassicPNGError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(
            try ClassicPNG.decode(data, limits: limits, workBudget: workBudget),
            file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, error, file: file, line: line)
        }
    }

    // MARK: Grey at every depth

    func testGrey1Bit() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 2
        builder.depth = 1
        builder.colourType = 0
        // stride = 1: four 1-bit samples per row, packed from the most significant bit.
        // Row 0 is 0b1001_0000 (samples 1, 0, 0, 1), row 1 all zero.
        builder.rows = [[0x00, 0x90], [0x00, 0x00]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(bitmap.width, 4)
        XCTAssertEqual(bitmap.height, 2)
        // 1-bit grey scales value x 255 / 1: 0 stays 0, 1 becomes 255.
        XCTAssertEqual(row(bitmap, 0), [255, 255, 255, 255, 0, 0, 0, 255, 0, 0, 0, 255,
                                        255, 255, 255, 255])
        XCTAssertEqual(row(bitmap, 1), [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255])
    }

    func testGrey2Bit() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 1
        builder.depth = 2
        builder.colourType = 0
        // stride = 1: samples 3, 1, 2, 0 packed as 0b11_01_10_00 = 0xD8.
        // 2-bit grey scales value x 255 / 3: 3 becomes 255, 1 becomes 85, 2 becomes 170.
        builder.rows = [[0x00, 0xD8]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [255, 255, 255, 255, 85, 85, 85, 255,
                                        170, 170, 170, 255, 0, 0, 0, 255])
    }

    func testGrey4Bit() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 1
        builder.depth = 4
        builder.colourType = 0
        // stride = 2: samples F, 0, A, 5 packed as 0xF0, 0xA5. 4-bit grey scales value x 255 /
        // 15, that is value x 17.
        builder.rows = [[0x00, 0xF0, 0xA5]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [255, 255, 255, 255, 0, 0, 0, 255,
                                        170, 170, 170, 255, 85, 85, 85, 255])
    }

    func testGrey8Bit() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 2
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x00, 0x80, 0xFF], [0x00, 0x01, 0x7F, 0xFE]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0, 0, 0, 255, 128, 128, 128, 255, 255, 255, 255, 255])
        XCTAssertEqual(row(bitmap, 1), [1, 1, 1, 255, 127, 127, 127, 255, 254, 254, 254, 255])
    }

    func testGrey16BitKeepsTheHighByte() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 1
        builder.depth = 16
        builder.colourType = 0
        // stride = 6: 1234, 00FF and FFFF big-endian; the low byte never reaches the output.
        builder.rows = [[0x00, 0x12, 0x34, 0x00, 0xFF, 0xFF, 0xFF]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x12, 0x12, 255, 0x00, 0x00, 0x00, 255,
                                        0xFF, 0xFF, 0xFF, 255])
    }

    // MARK: True colour

    func testRgb8Bit() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 2
        builder.depth = 8
        builder.colourType = 2
        builder.rows = [
            [0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF],
            [0x00, 0x10, 0x20, 0x30, 0x80, 0x40, 0xC0],
        ]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [255, 0, 0, 255, 0, 0, 255, 255])
        XCTAssertEqual(row(bitmap, 1), [16, 32, 48, 255, 128, 64, 192, 255])
    }

    func testRgb16BitKeepsTheHighByte() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 16
        builder.colourType = 2
        // stride = 12: (1234, 5678, 9ABC) and (0000, FFFF, 0100) big-endian.
        builder.rows = [[0x00,
                         0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC,
                         0x00, 0x00, 0xFF, 0xFF, 0x01, 0x00]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x56, 0x9A, 255, 0x00, 0xFF, 0x01, 255])
    }

    // MARK: Indexed

    func testIndexed8Bit() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 2
        builder.depth = 8
        builder.colourType = 3
        builder.extras = [("PLTE", [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E, 0xFA, 0xFB, 0xFC])]
        builder.rows = [
            [0x00, 0x00, 0x01],
            [0x00, 0x01, 0x02],
        ]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [200, 100, 50, 255, 10, 20, 30, 255])
        XCTAssertEqual(row(bitmap, 1), [10, 20, 30, 255, 250, 251, 252, 255])
    }

    func testIndexed4BitWidthNotAMultipleOfEight() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 2
        builder.depth = 4
        builder.colourType = 3
        // 16 entries: entry i is (17 i, 17 i + 17, 17 i + 34) wrapped, so entry 15 is
        // (255, 16, 33).
        var entries = [UInt8]()
        for index in 0 ..< 16 {
            entries += [UInt8(truncatingIfNeeded: 17 * index), UInt8(truncatingIfNeeded: 17 * index + 17),
                        UInt8(truncatingIfNeeded: 17 * index + 34)]
        }
        builder.extras = [("PLTE", entries)]
        // stride = 2: three 4-bit samples per row, the last nibble of the second byte padding.
        // Row 0 is samples 1, 2, 3 packed 0x12_30; row 1 samples 0, 0xF, 7 packed 0x0F_70.
        builder.rows = [
            [0x00, 0x12, 0x30],
            [0x00, 0x0F, 0x70],
        ]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [17, 34, 51, 255, 34, 51, 68, 255, 51, 68, 85, 255])
        XCTAssertEqual(row(bitmap, 1), [0, 17, 34, 255, 255, 16, 33, 255, 119, 136, 153, 255])
    }

    func testIndexed1Bit() throws {
        var builder = PNGBuilder()
        builder.width = 8
        builder.height = 1
        builder.depth = 1
        builder.colourType = 3
        builder.extras = [("PLTE", [0x01, 0x02, 0x03, 0x11, 0x22, 0x33])]
        // stride = 1: samples 1, 0, 1, 1, 0, 0, 1, 0 packed 0xB2.
        builder.rows = [[0x00, 0xB2]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [
            17, 34, 51, 255, 1, 2, 3, 255, 17, 34, 51, 255, 17, 34, 51, 255,
            1, 2, 3, 255, 1, 2, 3, 255, 17, 34, 51, 255, 1, 2, 3, 255,
        ])
    }

    func testPaletteIndexOutsideThePaletteIsRefused() {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 3
        builder.extras = [("PLTE", [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E, 0xFA, 0xFB, 0xFC])]
        // The second pixel names entry 3, and the palette holds three.
        builder.rows = [[0x00, 0x00, 0x03]]
        expect(builder.build(), .badData)
    }

    func testIndexedWithTransparency() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 1
        builder.depth = 8
        builder.colourType = 3
        builder.extras = [
            ("PLTE", [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E, 0xFA, 0xFB, 0xFC]),
            ("tRNS", [0x80, 0x00, 0xC0]),
        ]
        builder.rows = [[0x00, 0x00, 0x01, 0x02]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [200, 100, 50, 128, 10, 20, 30, 0, 250, 251, 252, 192])
    }

    func testPaletteAlphasBeyondTheTransparencyLengthAreOpaque() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 1
        builder.depth = 8
        builder.colourType = 3
        builder.extras = [
            ("PLTE", [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E, 0xFA, 0xFB, 0xFC]),
            ("tRNS", [0x80]),
        ]
        builder.rows = [[0x00, 0x00, 0x01, 0x02]]
        let bitmap = try decode(builder.build())
        // One alpha byte for three entries: entry 0 is 128, entries 1 and 2 stay 255.
        XCTAssertEqual(row(bitmap, 0), [200, 100, 50, 128, 10, 20, 30, 255, 250, 251, 252, 255])
    }

    // MARK: Grey with alpha and true colour with alpha

    func testGreyAlpha8Bit() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 4
        builder.rows = [[0x00, 0x10, 0x20, 0x30, 0x40]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [16, 16, 16, 32, 48, 48, 48, 64])
    }

    func testGreyAlpha16BitKeepsTheHighByte() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 16
        builder.colourType = 4
        // stride = 8: (1234, 5678) and (9ABC, 0000) big-endian.
        builder.rows = [[0x00, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0x00, 0x00]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x12, 0x12, 0x56, 0x9A, 0x9A, 0x9A, 0x00])
    }

    func testRgba8Bit() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 6
        builder.rows = [[0x00, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [16, 32, 48, 64, 80, 96, 112, 128])
    }

    func testRgba16BitKeepsTheHighByte() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 16
        builder.colourType = 6
        // stride = 16: (1234, 5678, 9ABC, DEF0) and (0000, FFFF, 0100, 8000) big-endian.
        builder.rows = [[0x00,
                         0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0,
                         0x00, 0x00, 0xFF, 0xFF, 0x01, 0x00, 0x80, 0x00]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x56, 0x9A, 0xDE, 0x00, 0xFF, 0x01, 0x80])
    }

    // MARK: The five filters

    func testFilterNone() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 2
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x0A, 0x14, 0x1E], [0x00, 0xC8, 0x64, 0x32]]
        let bitmap = try decode(builder.build())
        // Filter 0 stores the bytes as they are: 10, 20, 30 and 200, 100, 50.
        XCTAssertEqual(row(bitmap, 0), [10, 10, 10, 255, 20, 20, 20, 255, 30, 30, 30, 255])
        XCTAssertEqual(row(bitmap, 1), [200, 200, 200, 255, 100, 100, 100, 255, 50, 50, 50, 255])
    }

    func testFilterSub() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 3
        builder.depth = 8
        builder.colourType = 0
        // Sub adds the byte to the left — this row's own reconstruction, so far — so only
        // the first byte of a row stands as it is stored. Row 0 stores 10, 10, 10, 10 and
        // comes out 10, 20, 30, 40; row 1 stores 5, 5, 5, 5 over the all-zero row above and
        // comes out 5, 10, 15, 20; row 2 stores 1, 2, 3, 4 and comes out 1, 3, 6, 10.
        builder.rows = [
            [0x01, 0x0A, 0x0A, 0x0A, 0x0A],
            [0x01, 0x05, 0x05, 0x05, 0x05],
            [0x01, 0x01, 0x02, 0x03, 0x04],
        ]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [10, 10, 10, 255, 20, 20, 20, 255,
                                        30, 30, 30, 255, 40, 40, 40, 255])
        XCTAssertEqual(row(bitmap, 1), [5, 5, 5, 255, 10, 10, 10, 255,
                                        15, 15, 15, 255, 20, 20, 20, 255])
        XCTAssertEqual(row(bitmap, 2), [1, 1, 1, 255, 3, 3, 3, 255,
                                        6, 6, 6, 255, 10, 10, 10, 255])
    }

    func testFilterUp() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 3
        builder.depth = 8
        builder.colourType = 0
        // Row 0 is stored as it is: 100, 150, 200. Row 1 stores the differences over it:
        // 50, 50, 50, giving 150, 200, 250. Row 2 stores -100 (0x9C), -50 (0xCE), 0 over
        // row 1, giving 50, 150, 250.
        builder.rows = [
            [0x02, 0x64, 0x96, 0xC8],
            [0x02, 0x32, 0x32, 0x32],
            [0x02, 0x9C, 0xCE, 0x00],
        ]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [100, 100, 100, 255, 150, 150, 150, 255, 200, 200, 200, 255])
        XCTAssertEqual(row(bitmap, 1), [150, 150, 150, 255, 200, 200, 200, 255, 250, 250, 250, 255])
        XCTAssertEqual(row(bitmap, 2), [50, 50, 50, 255, 150, 150, 150, 255, 250, 250, 250, 255])
    }

    func testFilterAverage() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 2
        builder.depth = 8
        builder.colourType = 0
        // Row 0 over the all-zero row above stores target minus half of what is left and above:
        // 50 - 0 = 50 (0x32), 100 - (50 + 0) / 2 = 75 (0x4B), 175 - (100 + 0) / 2 = 125 (0x7D).
        // Row 1 over it: 60 - (0 + 50) / 2 = 35 (0x23), 165 - (60 + 100) / 2 = 85 (0x55),
        // 44 - (165 + 175) / 2 = -126, which is 130 (0x82) modulo 256.
        builder.rows = [
            [0x03, 0x32, 0x4B, 0x7D],
            [0x03, 0x23, 0x55, 0x82],
        ]
        let bitmap = try decode(builder.build())
        // Row 0: 50 + 0 = 50; 75 + (50 + 0) / 2 = 100; 125 + (100 + 0) / 2 = 175.
        XCTAssertEqual(row(bitmap, 0), [50, 50, 50, 255, 100, 100, 100, 255, 175, 175, 175, 255])
        // Row 1: 35 + (0 + 50) / 2 = 60; 85 + (60 + 100) / 2 = 165;
        // 130 + (165 + 175) / 2 = 300, modulo 256 = 44.
        XCTAssertEqual(row(bitmap, 1), [60, 60, 60, 255, 165, 165, 165, 255, 44, 44, 44, 255])
    }

    func testFilterPaeth() throws {
        var builder = PNGBuilder()
        builder.width = 3
        builder.height = 3
        builder.depth = 8
        builder.colourType = 0
        // The predictor for a byte is the nearest of the byte to the left (this row's own
        // reconstruction, so far), the byte above and the byte above-left; the row above the
        // first is all zero. The rows are stored so the reconstruction comes out
        // 100, 250, 94 / 150, 44, 94 / 200, 250, 200; row 0 stores 100, 150, 100, row 1
        // stores 50, 50, 50 (0x32) and row 2 stores 50, 206 (0xCE), 206.
        builder.rows = [
            [0x04, 0x64, 0x96, 0x64],
            [0x04, 0x32, 0x32, 0x32],
            [0x04, 0x32, 0xCE, 0xCE],
        ]
        let bitmap = try decode(builder.build())
        // Row 0: predictor 0 for the first byte (100 stands); paeth(100, 0, 0) = 100, so
        // 150 + 100 = 250; paeth(250, 0, 0) = 250, so 100 + 250 = 350, modulo 256 = 94.
        XCTAssertEqual(row(bitmap, 0), [100, 100, 100, 255, 250, 250, 250, 255, 94, 94, 94, 255])
        // Row 1: paeth(0, 100, 0) = 100, so 50 + 100 = 150; paeth(150, 250, 100) = 250, so
        // 50 + 250 = 300, modulo 256 = 44; paeth(44, 94, 250) = 44, so 50 + 44 = 94.
        XCTAssertEqual(row(bitmap, 1), [150, 150, 150, 255, 44, 44, 44, 255, 94, 94, 94, 255])
        // Row 2: paeth(0, 150, 0) = 150, so 50 + 150 = 200; paeth(200, 44, 150) = 44, so
        // 206 + 44 = 250; paeth(250, 94, 44) = 250, so 206 + 250 = 456, modulo 256 = 200.
        XCTAssertEqual(row(bitmap, 2), [200, 200, 200, 255, 250, 250, 250, 255, 200, 200, 200, 255])
    }

    func testFilterSubAndPaethOverThreeBytes() throws {
        // RGB 8 bits: the filter distance is 3 bytes. Sub, 2 x 1: stored 10, 20, 30 then 5, 6, 7;
        // the second pixel adds the first: 15, 26, 37 (a distance of 1 would give 65, 71, 78).
        var sub = PNGBuilder()
        sub.width = 2
        sub.height = 1
        sub.colourType = 2
        sub.rows = [[0x01, 10, 20, 30, 5, 6, 7]]
        XCTAssertEqual(row(try decode(sub.build()), 0), [10, 20, 30, 255, 15, 26, 37, 255])
        // Paeth, 2 x 2: row 0 (None) is the pixel 50, 60, 70 twice. Row 1 stores 10, 20, 30 then
        // 1, 2, 3. First pixel: left and above-left 0, the predictor is the byte above: 60, 80,
        // 100. Second pixel: above equals above-left, so p = left and the predictor is the left
        // byte: 1 + 60, 2 + 80, 3 + 100 (a distance of 1 would give 110 for the third byte).
        var paeth = PNGBuilder()
        paeth.width = 2
        paeth.height = 2
        paeth.colourType = 2
        paeth.rows = [[0x00, 50, 60, 70, 50, 60, 70], [0x04, 10, 20, 30, 1, 2, 3]]
        let bitmap = try decode(paeth.build())
        XCTAssertEqual(row(bitmap, 0), [50, 60, 70, 255, 50, 60, 70, 255])
        XCTAssertEqual(row(bitmap, 1), [60, 80, 100, 255, 61, 82, 103, 255])
    }

    func testFilterSubAndPaethOverEightBytes() throws {
        // RGBA 16 bits: the filter distance is 8 bytes, and the output keeps each high byte.
        // Sub, 2 x 1: the second pixel's bytes add the first's: 0x11, 0x22, 0x33, 0x44.
        var sub = PNGBuilder()
        sub.width = 2
        sub.height = 1
        sub.colourType = 6
        sub.depth = 16
        sub.rows = [[0x01, 0x10, 0, 0x20, 0, 0x30, 0, 0x40, 0, 0x01, 0, 0x02, 0, 0x03, 0, 0x04, 0]]
        XCTAssertEqual(row(try decode(sub.build()), 0),
                       [0x10, 0x20, 0x30, 0x40, 0x11, 0x22, 0x33, 0x44])
        // Paeth, 2 x 2: row 0 is the same pixel twice; row 1's first pixel adds the bytes above
        // (0x15, 0x26, 0x37, 0x48), its second the bytes to the left, 8 bytes back, since above
        // equals above-left there (0x16, 0x27, 0x38, 0x49; a distance of 1 gives 0x11 first).
        var paeth = PNGBuilder()
        paeth.width = 2
        paeth.height = 2
        paeth.colourType = 6
        paeth.depth = 16
        let pixel: [UInt8] = [0x10, 0, 0x20, 0, 0x30, 0, 0x40, 0]
        paeth.rows = [[0x00] + pixel + pixel,
                      [0x04, 0x05, 0, 0x06, 0, 0x07, 0, 0x08, 0, 0x01, 0, 0x01, 0, 0x01, 0, 0x01, 0]]
        let bitmap = try decode(paeth.build())
        XCTAssertEqual(row(bitmap, 0), [0x10, 0x20, 0x30, 0x40, 0x10, 0x20, 0x30, 0x40])
        XCTAssertEqual(row(bitmap, 1), [0x15, 0x26, 0x37, 0x48, 0x16, 0x27, 0x38, 0x49])
    }

    func testFilterByteAboveFourIsRefused() {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x05, 0x10, 0x20]]
        expect(builder.build(), .badData)
    }

    // MARK: tRNS for grey and RGB

    func testGreyTransparentColour() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 16
        builder.colourType = 0
        // The key 0x1234; the second pixel is 0x1200, which differs only in its low byte
        // and must not match.
        builder.extras = [("tRNS", [0x12, 0x34])]
        builder.rows = [[0x00, 0x12, 0x34, 0x12, 0x00]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x12, 0x12, 0, 0x12, 0x12, 0x12, 255])
    }

    func testGreyTransparentColourBelowEightBits() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 1
        builder.depth = 4
        builder.colourType = 0
        // The key is one 16-bit big-endian value at every depth (the PNG spec): 10, stored as
        // 0x00 0x0A; the sample is the packed 4-bit value, compared at the file's own depth.
        builder.extras = [("tRNS", [0x00, 0x0A])]
        // Samples F, A, 5, A packed 0xFA_5A.
        builder.rows = [[0x00, 0xFA, 0x5A]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [255, 255, 255, 255, 170, 170, 170, 0,
                                        85, 85, 85, 255, 170, 170, 170, 0])
    }

    func testRgbTransparentColour() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 2
        builder.extras = [("tRNS", [0x00, 0xFF, 0x00, 0x00, 0x00, 0x80])]
        // The second pixel differs from the key only in its blue.
        builder.rows = [[0x00, 0xFF, 0x00, 0x80, 0xFF, 0x00, 0x81]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [255, 0, 128, 0, 255, 0, 129, 255])
    }

    func testRgbTransparentColour16Bit() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 16
        builder.colourType = 2
        // The key 0x1234 0000 0000; the second pixel is 0x1234 0000 0001, differing only
        // in its last low byte, and must not match.
        builder.extras = [("tRNS", [0x12, 0x34, 0x00, 0x00, 0x00, 0x00])]
        builder.rows = [[0x00, 0x12, 0x34, 0x00, 0x00, 0x00, 0x00, 0x12, 0x34, 0x00, 0x00, 0x00, 0x01]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [0x12, 0x00, 0x00, 0, 0x12, 0x00, 0x00, 255])
    }

    // MARK: Chunks around the picture

    func testExtraAncillaryChunksAreSkipped() throws {
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.extras = [
            ("gAMA", [0x00, 0x00, 0x4E, 0x45]),
            ("cHRM", [0x00, 0x01]),
            ("sRGB", [0x00]),
        ]
        builder.rows = [[0x00, 0x2A]]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [42, 42, 42, 255])
    }

    func testSeveralIdatChunksOneOfThemEmpty() throws {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x0A, 0x14]]
        // The zlib stream split in three, the middle piece empty: the join is what matters.
        builder.idatSplit = [3, 0, 100]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [10, 10, 10, 255, 20, 20, 20, 255])
    }

    func testRealCompressedStream() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 4
        builder.depth = 8
        builder.colourType = 0
        // A gradient, compressed for real by the system framework below.
        var raw = [UInt8]()
        for y in 0 ..< 4 {
            raw.append(0x00)
            for x in 0 ..< 4 {
                raw.append(UInt8(y * 16 + x * 3))
            }
        }
        // `compression_encode_buffer` with COMPRESSION_ZLIB writes RAW DEFLATE — no zlib header
        // and no Adler-32 trailer, in either direction (the fact the ZIP reader of
        // `ClassicArchive` relies on) — so the test wraps its output itself: the 2-byte header
        // 0x78 0x9C, the encoder's bytes, and the big-endian Adler-32 of the rows. The reader
        // feeds only the bytes between the header and the trailer to the stream.
        let capacity = raw.count + raw.count / 2 + 1024
        var deflate = [UInt8](repeating: 0, count: capacity)
        let written = deflate.withUnsafeMutableBufferPointer { destination -> Int in
            raw.withUnsafeBufferPointer { source in
                compression_encode_buffer(destination.baseAddress!, destination.count,
                                          source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        XCTAssertGreaterThan(written, 0)
        deflate.removeSubrange(written...)
        var stream: [UInt8] = [0x78, 0x9C]
        stream += deflate
        let adler = PNGBuilderAdler.adler32(raw)
        stream += [UInt8(truncatingIfNeeded: adler >> 24), UInt8(truncatingIfNeeded: adler >> 16),
                   UInt8(truncatingIfNeeded: adler >> 8), UInt8(truncatingIfNeeded: adler)]
        // The same picture, byte for byte, as the stored-block writer produces.
        var stored = PNGBuilder()
        stored.width = 4
        stored.height = 4
        stored.depth = 8
        stored.colourType = 0
        var rows = [[UInt8]]()
        var index = 0
        for _ in 0 ..< 4 {
            rows.append(Array(raw[index ..< index + 5]))
            index += 5
        }
        stored.rows = rows
        let expected = try decode(stored.build())
        // Splice the real stream in: signature, IHDR, IDAT, IEND.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 4, height: 4, depth: 8, colourType: 0))
        file += chunkBytes("IDAT", stream)
        file += chunkBytes("IEND", [])
        let bitmap = try decode(Data(file))
        XCTAssertEqual(bitmap.pixels.count, expected.pixels.count)
        XCTAssertEqual(bitmap.pixels, expected.pixels)
    }

    func testStreamEndingAfterEveryUsefulByte() throws {
        // The stored-block stream the builder writes ends exactly so: the final block ends
        // after every useful byte was produced, and nothing follows the Adler-32 trailer. A
        // decode must take it and leave no input and no output over.
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 2
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [
            [0x00, 0x01, 0x02],
            [0x00, 0x03, 0x04],
        ]
        let file = builder.build()
        let bitmap = try decode(file)
        XCTAssertEqual(row(bitmap, 0), [1, 1, 1, 255, 2, 2, 2, 255])
        XCTAssertEqual(row(bitmap, 1), [3, 3, 3, 255, 4, 4, 4, 255])
        // The stream holds the two rows and nothing else: 2 of header, 5 of stored block
        // header, the 6 bytes of the rows and 4 of Adler-32 trailer — 17 bytes, so the file is
        // the signature, the IHDR chunk, the IDAT chunk (12 + 17) and IEND.
        XCTAssertEqual(file.count, 8 + 25 + 12 + 17 + 12)
    }

    func testFinalEmptyBlockAfterEveryUsefulByte() throws {
        // A stored block that is not final holds every byte of the picture; an empty final block
        // follows. The decoder must go on past the last useful byte to meet the end.
        let raw: [UInt8] = [0x00, 0x01, 0x02, 0x00, 0x03, 0x04]
        var stream: [UInt8] = [0x78, 0x9C, 0x00, 0x06, 0x00, 0xF9, 0xFF]
        stream += raw
        stream += [0x01, 0x00, 0x00, 0xFF, 0xFF]
        let adler = PNGBuilderAdler.adler32(raw)
        stream += [UInt8(truncatingIfNeeded: adler >> 24), UInt8(truncatingIfNeeded: adler >> 16),
                   UInt8(truncatingIfNeeded: adler >> 8), UInt8(truncatingIfNeeded: adler)]
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 2, height: 2, depth: 8, colourType: 0))
        file += chunkBytes("IDAT", stream)
        file += chunkBytes("IEND", [])
        let bitmap = try decode(Data(file))
        XCTAssertEqual(row(bitmap, 0), [1, 1, 1, 255, 2, 2, 2, 255])
        XCTAssertEqual(row(bitmap, 1), [3, 3, 3, 255, 4, 4, 4, 255])
    }

    /// 255 x 256 grey 8 bits: 256 rows of 1 + 255 bytes, exactly 65 536 inflated bytes — one
    /// whole 64 KiB output slice, then a call for the spare byte. Pixel (x, y) is (x + y) mod 256.
    private func sliceBoundaryPicture() -> Data {
        var builder = PNGBuilder()
        builder.width = 255
        builder.height = 256
        builder.depth = 8
        builder.colourType = 0
        builder.rows = (0 ..< 256).map { y in [0x00] + (0 ..< 255).map { x in UInt8(truncatingIfNeeded: x + y) } }
        return builder.build()
    }

    func testExactlyOneOutputSliceDecodes() throws {
        let bitmap = try decode(sliceBoundaryPicture())
        XCTAssertEqual(bitmap.width, 255)
        XCTAssertEqual(bitmap.height, 256)
        XCTAssertEqual(Array(row(bitmap, 0).prefix(8)), [0, 0, 0, 255, 1, 1, 1, 255])
        XCTAssertEqual(Array(row(bitmap, 255).suffix(4)), [253, 253, 253, 255])
        XCTAssertEqual(Array(row(bitmap, 1).suffix(4)), [255, 255, 255, 255])
    }

    func testCancellationAtEveryCheckStopsTheDecode() {
        // Count the checks of a decode that is never cancelled, then cancel at each of them in
        // turn — between the inflate's calls among them: every one stops the decode with a
        // CancellationError, nothing else.
        let file = sliceBoundaryPicture()
        var checks = 0
        XCTAssertNoThrow(try decode(file, isCancelled: { checks += 1; return false }))
        XCTAssertGreaterThanOrEqual(checks, 4)
        for stop in 1 ... checks {
            var calls = 0
            XCTAssertThrowsError(try decode(file, isCancelled: { calls += 1; return calls >= stop })) { thrown in
                XCTAssertTrue(thrown is CancellationError, "cancelled at check \(stop): \(thrown)")
            }
        }
    }

    func testBytesAfterIendAreIgnored() throws {
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x2A]]
        builder.afterIEND = [0x00, 0x00, 0x00, 0x0D, 0x4A, 0x45, 0x46, 0x46]
        let bitmap = try decode(builder.build())
        XCTAssertEqual(row(bitmap, 0), [42, 42, 42, 255])
    }

    // MARK: Refusals of the head (rule 1 and the sizes of rule 3)

    func testFileOverTheLimitIsRefused() {
        var limits = ClassicBitmapLimits()
        limits.fileBytes = 8
        let builder = PNGBuilder()
        expect(builder.build(), limits: limits, .tooLarge)
    }

    func testBadSignature() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        var file = [UInt8](builder.build())
        file[0] = 0x88
        expect(Data(file), .notAPNG)
        expect(Data(), .notAPNG)
        expect(Data([0x89, 0x50, 0x4E, 0x47]), .notAPNG)
    }

    func testFirstChunkNotIhdr() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        // A PLTE where the IHDR must be.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("PLTE", [0x00])
        file += [UInt8](builder.build()[33...])
        expect(Data(file), .notAPNG)
        // An IHDR whose length is not 13.
        var short = PNGBuilder()
        short.rows = [[0x00, 0x00]]
        var head = [UInt8](short.build())
        head[8] = 0x00
        head[9] = 0x00
        head[10] = 0x00
        head[11] = 0x0C
        expect(Data(head), .notAPNG)
        // The first chunk is not IHDR and a later chunk carries a bad CRC: the walk answers on
        // the first error it meets in file order — the file is not a PNG at all, not a checksum
        // failure further in.
        var laterCrc = [UInt8](builder.build())
        let iendAt = laterCrc.count - 12
        laterCrc[iendAt + 8] ^= 0xFF
        var misplaced: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        misplaced += chunkBytes("PLTE", [0x00])
        misplaced += laterCrc[33...]
        expect(Data(misplaced), .notAPNG)
    }

    func testBadSizes() {
        var zeroWidth = PNGBuilder()
        zeroWidth.width = 0
        zeroWidth.rows = [[0x00]]
        expect(zeroWidth.build(), .badSize)
        var zeroHeight = PNGBuilder()
        zeroHeight.height = 0
        zeroHeight.rows = []
        expect(zeroHeight.build(), .badSize)
        var tooWide = PNGBuilder()
        tooWide.width = 4097
        tooWide.height = 1
        tooWide.rows = [[0x00]]
        expect(tooWide.build(), .badSize)
        // The pixel limit alone: 33 x 32 = 1 056 is within the side limit and over a pixel limit
        // of 1 024, while 32 x 32 = 1 024 is exactly the limit and decodes.
        var limits = ClassicBitmapLimits()
        limits.pixels = 1024
        var tooManyPixels = PNGBuilder()
        tooManyPixels.width = 33
        tooManyPixels.height = 32
        tooManyPixels.rows = [[UInt8]](repeating: [0x00] + [UInt8](repeating: 0, count: 99), count: 32)
        expect(tooManyPixels.build(), limits: limits, .badSize)
        var exactly = PNGBuilder()
        exactly.width = 32
        exactly.height = 32
        exactly.rows = [[UInt8]](repeating: [0x00] + [UInt8](repeating: 0, count: 96), count: 32)
        XCTAssertNoThrow(try decode(exactly.build(), limits: limits))
    }

    func testSizesThatDoNotFitAnIntAreTooLarge() {
        // Custom limits far over the standard ones: 2^30 x 2^30 RGBA 16 bits has 2^60 pixels,
        // within these limits, but its inflated size, 2^30 x (1 + 2^33), does not fit an Int.
        // info and decode both refuse it as too large instead of trapping.
        var limits = ClassicBitmapLimits()
        limits.side = Int.max
        limits.pixels = Int.max
        var builder = PNGBuilder()
        builder.width = 1 << 30
        builder.height = 1 << 30
        builder.colourType = 6
        builder.depth = 16
        builder.rows = []
        let file = builder.build()
        XCTAssertThrowsError(try ClassicPNG.info(file, limits: limits)) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .tooLarge)
        }
        expect(file, limits: limits, .tooLarge)
    }

    func testBadCompressionAndFilterMethods() {
        var compression = PNGBuilder()
        compression.compression = 1
        compression.rows = [[0x00, 0x00]]
        expect(compression.build(), .badData)
        var filter = PNGBuilder()
        filter.filterMethod = 1
        filter.rows = [[0x00, 0x00]]
        expect(filter.build(), .badData)
    }

    func testInterlacedIsRefused() {
        var builder = PNGBuilder()
        builder.interlace = 1
        builder.rows = [[0x00, 0x00]]
        expect(builder.build(), .unsupported("interlaced"))
        var other = PNGBuilder()
        other.interlace = 2
        other.rows = [[0x00, 0x00]]
        expect(other.build(), .badData)
    }

    func testZlibHeaderRefusals() {
        // The header bytes are checked before anything is inflated: a preset dictionary is the
        // format's own feature the decoder does not read; the method must be deflate; the two
        // bytes must form a multiple of 31.
        var dictionary = PNGBuilder()
        dictionary.zlibHeader = [0x78, 0xBB]
        dictionary.rows = [[0x00, 0x00]]
        expect(dictionary.build(), .unsupported("preset dictionary"))
        var notDeflate = PNGBuilder()
        notDeflate.zlibHeader = [0x71, 0x1A]
        notDeflate.rows = [[0x00, 0x00]]
        expect(notDeflate.build(), .badData)
        var notMultipleOf31 = PNGBuilder()
        notMultipleOf31.zlibHeader = [0x78, 0x9D]
        notMultipleOf31.rows = [[0x00, 0x00]]
        expect(notMultipleOf31.build(), .badData)
    }

    func testColourTypeAndDepthTable() {
        // Every pair the decoder reads.
        for (colourType, depth) in [(0, 1), (0, 2), (0, 4), (0, 8), (0, 16),
                                    (2, 8), (2, 16), (3, 1), (3, 2), (3, 4), (3, 8),
                                    (4, 8), (4, 16), (6, 8), (6, 16)] {
            var builder = PNGBuilder()
            builder.colourType = colourType
            builder.depth = depth
            if colourType == 3 {
                builder.extras = [("PLTE", [0x00, 0x00, 0x00])]
            }
            let channels = [0: 1, 2: 3, 3: 1, 4: 2, 6: 4][colourType] ?? 1
            builder.rows = [[0x00] + [UInt8](repeating: 0, count: (channels * depth + 7) / 8)]
            XCTAssertNoThrow(try decode(builder.build()),
                             "colour type \(colourType), \(depth) bits must be read")
        }
        // The pairs it refuses: type 5, depth 3, type 0 at 12 bits.
        var typeFive = PNGBuilder()
        typeFive.colourType = 5
        typeFive.depth = 8
        typeFive.rows = [[0x00, 0x00]]
        expect(typeFive.build(), .unsupported("colour type 5, 8 bits"))
        var depthThree = PNGBuilder()
        depthThree.colourType = 0
        depthThree.depth = 3
        depthThree.rows = [[0x00, 0x00]]
        expect(depthThree.build(), .unsupported("colour type 0, 3 bits"))
        var indexed16 = PNGBuilder()
        indexed16.colourType = 3
        indexed16.depth = 16
        indexed16.rows = [[0x00, 0x00]]
        expect(indexed16.build(), .unsupported("colour type 3, 16 bits"))
    }

    // MARK: Refusals of the chunk walk (rule 2)

    func testChunkLengthOverTheMaximum() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        let file = [UInt8](builder.build())
        // The IDAT length (at 33, after the signature and the IHDR) becomes 0x8000_0000.
        var idat = file
        idat[33] = 0x80
        idat[34] = 0x00
        idat[35] = 0x00
        idat[36] = 0x00
        expect(Data(idat), .badData)
        // The same on the first chunk: it is not a 13-byte IHDR, so the file is not a PNG, for
        // decode and info alike.
        var ihdr = file
        ihdr[8] = 0x80
        ihdr[9] = 0x00
        ihdr[10] = 0x00
        ihdr[11] = 0x00
        expect(Data(ihdr), .notAPNG)
        XCTAssertThrowsError(try ClassicPNG.info(Data(ihdr))) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .notAPNG)
        }
    }

    func testChunkTypeMustBeLetters() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        let file = [UInt8](builder.build())
        // The IDAT type (at 37) becomes "IDA1": a digit is not a letter.
        var idat = file
        idat[40] = UInt8(ascii: "1")
        expect(Data(idat), .badData)
        // "IHD1" as the first chunk is not an IHDR: not a PNG.
        var ihdr = file
        ihdr[15] = UInt8(ascii: "1")
        expect(Data(ihdr), .notAPNG)
    }

    func testChunkPastTheEndOfTheFile() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        let file = builder.build()
        // Cut inside the IHDR: the chunk runs past the end.
        expect(Data(file.prefix(20)), .truncated)
        // Cut inside the IDAT.
        expect(Data(file.prefix(file.count - 6)), .truncated)
        // No IEND at all.
        var noIend = [UInt8](file)
        noIend.removeSubrange((noIend.count - 12)...)
        expect(Data(noIend), .truncated)
        // Cut inside the last chunk's CRC: the chunk needs its twelve bytes plus its data from
        // its offset, so a file whose last chunk has no — or not all — CRC bytes is refused
        // before any read can run past the end. (The walk used to reach the CRC bytes of such a
        // file and trap.)
        for missing in 1 ... 3 {
            var cut = [UInt8](file)
            cut.removeSubrange((cut.count - missing)...)
            expect(Data(cut), .truncated)
        }
    }

    func testBadChunkChecksum() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        builder.breakCRCOf = "IDAT"
        expect(builder.build(), .badChecksum)
        builder.breakCRCOf = "IEND"
        expect(builder.build(), .badChecksum)
        // A declared CRC over 0x7FFFFFFF still compares right when it is correct; here the
        // IHDR CRC is replaced by 0xFFFF_FFFF, which the picture does not carry.
        var ihdrBroken = PNGBuilder()
        ihdrBroken.rows = [[0x00, 0x00]]
        expect(replacingCRC(of: ihdrBroken.build(), type: "IHDR", with: 0xFFFF_FFFF), .badChecksum)
        // And the same file with the true CRC decodes.
        var trueCrc = PNGBuilder()
        trueCrc.rows = [[0x00, 0x00, 0x00, 0x00]]
        let fixed = replacingCRC(of: trueCrc.build(), type: "IHDR",
                                 with: PNGBuilderCRC.crc32(
                                     Array("IHDR".utf8)
                                     + headerBytes(width: 1, height: 1, depth: 8, colourType: 2)))
        XCTAssertNoThrow(try decode(fixed))
    }

    func testBadAdler() {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x0A, 0x14]]
        // The trailer wrong, the chunk's length and CRC recomputed so the walk passes: the
        // inflate meets the wrong Adler-32 and refuses it with the checksum named. The picture
        // is 2 x 1 grey: the stream is 2 + 5 + 3 + 4 = 14 bytes and stays so.
        let broken = repairingIDATCRC(
            of: replacingAdler(of: builder.build(), adler: 0x1234_5678), dataLength: 14)
        expect(broken, .badChecksum)
        // The same file with its true Adler-32 decodes.
        XCTAssertNoThrow(try decode(builder.build()))
    }

    func testStreamTooShort() {
        // A file whose whole IDAT is five bytes of stream — under the six the format needs,
        // two of header and four of trailer. The walk passes it and the join refuses it.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 1, height: 1, depth: 8, colourType: 0))
        file += chunkBytes("IDAT", [0x78, 0x9C, 0x01, 0x02, 0x00])
        file += chunkBytes("IEND", [])
        expect(Data(file), .truncated)
    }

    func testStreamTooLong() {
        // The picture is 1 x 2 grey: 2 x (1 + 1) = 4 bytes, its stream 2 + 5 + 4 + 4 = 15.
        // The stored block claims six — two more than the picture holds, one more than the
        // inflate buffer can take — its complement matching, and the first two bytes of the
        // Adler-32 trailer go in as its last data. The output fills at five bytes and the
        // block still wants one, so the stream stops with input left, before any end or
        // checksum can be met: a stream that produces more than the picture is refused.
        let rows: [[UInt8]] = [[0x00, 0x2A], [0x00, 0x2B]]
        var stream = zlibStreamOf(rows: rows)
        XCTAssertEqual(stream.count, 15)
        stream[3] = 0x06
        stream[4] = 0x00
        stream[5] = 0xF9 // the complement of six, little-endian
        stream[6] = 0xFF
        stream.insert(0x2A, at: 11)
        stream.insert(0x2B, at: 12)
        XCTAssertEqual(stream.count, 17)
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 1, height: 2, depth: 8, colourType: 0))
        file += chunkBytes("IDAT", stream)
        file += chunkBytes("IEND", [])
        expect(Data(file), .badData)
    }

    func testTruncatedIdatData() {
        // A file cut short inside the picture: the IDAT holds the first ten bytes of the
        // stream — the header, a block header claiming the six row bytes, and the first three
        // of them — with its CRC right, so the walk passes and the inflate meets the end of
        // the input inside the block: a file cut short. The picture is 2 x (1 + 2) = 6 bytes
        // and the stream 2 + 5 + 6 + 4 = 17.
        let rows: [[UInt8]] = [
            [0x00, 0x01, 0x02],
            [0x00, 0x03, 0x04],
        ]
        let stream = zlibStreamOf(rows: rows)
        XCTAssertEqual(stream.count, 17)
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 2, height: 2, depth: 8, colourType: 0))
        file += chunkBytes("IDAT", Array(stream.prefix(10)))
        file += chunkBytes("IEND", [])
        expect(Data(file), .truncated)
    }

    func testDataAfterTheStreamIsRefused() {
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x2A]]
        let file = builder.build()
        // One byte appended after the stream's end, inside the IDAT chunk's data, the chunk's
        // length and CRC made right so the walk passes: the stream is 2 + 5 + 2 + 4 = 13 bytes.
        // The framework takes every byte after the end of the deflate data, so the extra byte
        // cannot be seen as input left; it moves the trailer instead, and the Adler-32 check
        // refuses the file.
        var grown = [UInt8](file)
        grown.insert(0x00, at: 41 + 13)
        expect(Data(repairingIDATCRC(of: Data(grown), dataLength: 14)), .badChecksum)
    }

    func testBytesBetweenTheDeflateEndAndAnIntactTrailerAreTolerated() {
        // The framework takes every byte after the end of the deflate data, so where that data
        // ends cannot be known: one byte slipped in before an intact trailer leaves the output
        // and its Adler-32 unchanged, and the file decodes (the tolerance is stated in the spec).
        // The stream is 2 + 5 + 2 + 4 = 13 bytes; the deflate data ends at stream offset 9, file
        // offset 41 + 9.
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x2A]]
        var grown = [UInt8](builder.build())
        grown.insert(0x00, at: 41 + 9)
        let repaired = repairingIDATCRC(of: Data(grown), dataLength: 14)
        XCTAssertNotEqual(repaired, Data(grown))
        XCTAssertEqual(row(try decode(repaired), 0), [42, 42, 42, 255])
    }

    func testIendMissingOrNotEmpty() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        builder.iendData = [0x00]
        expect(builder.build(), .badData)
        // No IEND: cut the file before it.
        var file = [UInt8](builder.build())
        file.removeSubrange((file.count - 12)...)
        expect(Data(file), .truncated)
    }

    func testSecondIhdr() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        builder.extras = [("IHDR", headerBytes(width: 1, height: 1, depth: 8, colourType: 2))]
        expect(builder.build(), .badData)
    }

    func testUnknownCriticalChunk() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        builder.extras = [("XXXX", [0x00])]
        expect(builder.build(), .unsupported("chunk XXXX"))
    }

    func testAnimatedIsRefused() {
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x00]]
        // An acTL anywhere in the file: the picture is animated, which this decoder does not
        // read (the walk refuses it in file order, before the IDATs).
        builder.extras = [("acTL", [0x00, 0x00, 0x00, 0x01])]
        expect(builder.build(), .unsupported("animated"))
    }

    // MARK: Refusals of PLTE and tRNS (rule 4)

    func testPlteRefusals() {
        let entries: [UInt8] = [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E]
        var grey = PNGBuilder()
        grey.colourType = 0
        grey.rows = [[0x00, 0x00]]
        grey.extras = [("PLTE", entries)]
        expect(grey.build(), .badData)
        var greyAlpha = PNGBuilder()
        greyAlpha.colourType = 4
        greyAlpha.rows = [[0x00, 0x00, 0x00]]
        greyAlpha.extras = [("PLTE", entries)]
        expect(greyAlpha.build(), .badData)
        var twice = PNGBuilder()
        twice.colourType = 3
        twice.depth = 4
        twice.rows = [[0x00, 0x00]]
        twice.extras = [("PLTE", entries), ("PLTE", entries)]
        expect(twice.build(), .badData)
        var notMultipleOfThree = PNGBuilder()
        notMultipleOfThree.colourType = 3
        notMultipleOfThree.depth = 4
        notMultipleOfThree.rows = [[0x00, 0x00]]
        notMultipleOfThree.extras = [("PLTE", [0x00, 0x01, 0x02, 0x03])]
        expect(notMultipleOfThree.build(), .badData)
        var empty = PNGBuilder()
        empty.colourType = 3
        empty.depth = 4
        empty.rows = [[0x00, 0x00]]
        empty.extras = [("PLTE", [])]
        expect(empty.build(), .badData)
        var over256 = PNGBuilder()
        over256.colourType = 3
        over256.depth = 8
        over256.rows = [[0x00, 0x00]]
        over256.extras = [("PLTE", [UInt8](repeating: 0, count: 257 * 3))]
        expect(over256.build(), .badData)
        var overTwoToTheDepth = PNGBuilder()
        overTwoToTheDepth.colourType = 3
        overTwoToTheDepth.depth = 1
        overTwoToTheDepth.rows = [[0x00, 0x00]]
        // Three entries at depth 1: more than 2^1 = 2, the most the depth allows. The walk
        // refuses the palette where it stands, before any pixel is read.
        overTwoToTheDepth.extras = [("PLTE", [0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xC8, 0x64, 0x32])]
        expect(overTwoToTheDepth.build(), .badData)
        var missing = PNGBuilder()
        missing.colourType = 3
        missing.depth = 8
        missing.rows = [[0x00, 0x00]]
        expect(missing.build(), .badData)
        // The missing PLTE is certain at the first IDAT: it wins over a bad CRC further on, and
        // over a budget of 0.
        missing.breakCRCOf = "IEND"
        expect(missing.build(), .badData)
        expect(missing.build(), workBudget: 0, .badData)
    }

    func testPlteAfterTrnsIsRefused() {
        // Colour type 2 allows a suggested palette and a 6-byte tRNS: in that order the file
        // decodes, the other way round the PLTE comes after tRNS and is refused.
        var rightOrder = PNGBuilder()
        rightOrder.colourType = 2
        rightOrder.rows = [[0x00, 0x01, 0x02, 0x03]]
        rightOrder.extras = [("PLTE", [0x00, 0x00, 0x00]), ("tRNS", [0x00, 0x09, 0x00, 0x09, 0x00, 0x09])]
        XCTAssertNoThrow(try decode(rightOrder.build()))
        var wrongOrder = rightOrder
        wrongOrder.extras = [("tRNS", [0x00, 0x09, 0x00, 0x09, 0x00, 0x09]), ("PLTE", [0x00, 0x00, 0x00])]
        expect(wrongOrder.build(), .badData)
    }

    func testPlteAfterIdatIsRefused() {
        var builder = PNGBuilder()
        builder.colourType = 3
        builder.depth = 8
        builder.rows = [[0x00, 0x00]]
        // The PLTE goes in after the first IDAT, which the chunk order refuses; built by
        // hand, since the builder puts its extras before the IDATs.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 1, height: 1, depth: 8, colourType: 3))
        let stream = zlibStreamOf(rows: [[0x00, 0x00]])
        file += chunkBytes("IDAT", stream)
        file += chunkBytes("PLTE", [0xC8, 0x64, 0x32])
        file += chunkBytes("IEND", [])
        expect(Data(file), .badData)
    }

    func testTrnsRefusals() {
        let entries: [UInt8] = [0xC8, 0x64, 0x32, 0x0A, 0x14, 0x1E]
        // A grey tRNS is exactly 2 bytes at every depth: one byte is a wrong length.
        var greyWrongLength = PNGBuilder()
        greyWrongLength.colourType = 0
        greyWrongLength.depth = 8
        greyWrongLength.rows = [[0x00, 0x00]]
        greyWrongLength.extras = [("tRNS", [0x00])]
        expect(greyWrongLength.build(), .badData)
        var grey16WrongLength = PNGBuilder()
        grey16WrongLength.colourType = 0
        grey16WrongLength.depth = 16
        grey16WrongLength.rows = [[0x00, 0x00, 0x00]]
        grey16WrongLength.extras = [("tRNS", [0x00])]
        expect(grey16WrongLength.build(), .badData)
        var rgbWrongLength = PNGBuilder()
        rgbWrongLength.colourType = 2
        rgbWrongLength.depth = 8
        rgbWrongLength.rows = [[0x00, 0x00, 0x00, 0x00]]
        rgbWrongLength.extras = [("tRNS", [0x00, 0x00])]
        expect(rgbWrongLength.build(), .badData)
        var twice = PNGBuilder()
        twice.colourType = 3
        twice.depth = 4
        twice.rows = [[0x00, 0x00]]
        twice.extras = [("PLTE", entries), ("tRNS", [0x80]), ("tRNS", [0x40])]
        expect(twice.build(), .badData)
        var beforePlte = PNGBuilder()
        beforePlte.colourType = 3
        beforePlte.depth = 4
        beforePlte.rows = [[0x00, 0x00]]
        beforePlte.extras = [("tRNS", [0x80]), ("PLTE", entries)]
        expect(beforePlte.build(), .badData)
        var overPalette = PNGBuilder()
        overPalette.colourType = 3
        overPalette.depth = 4
        overPalette.rows = [[0x00, 0x00]]
        overPalette.extras = [("PLTE", entries), ("tRNS", [0x80, 0x40, 0x20])]
        expect(overPalette.build(), .badData)
        var afterIdat = PNGBuilder()
        afterIdat.colourType = 3
        afterIdat.depth = 4
        afterIdat.rows = [[0x00, 0x00]]
        afterIdat.extras = [("PLTE", entries), ("tRNS", [0x80])]
        // Built by hand: PLTE, IDAT, tRNS.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 1, height: 1, depth: 4, colourType: 3))
        file += chunkBytes("PLTE", entries)
        let stream = zlibStreamOf(rows: [[0x00, 0x00]])
        file += chunkBytes("IDAT", stream)
        file += chunkBytes("tRNS", [0x80])
        file += chunkBytes("IEND", [])
        expect(Data(file), .badData)
        var greyAlpha = PNGBuilder()
        greyAlpha.colourType = 4
        greyAlpha.rows = [[0x00, 0x00, 0x00]]
        greyAlpha.extras = [("tRNS", [0x80])]
        expect(greyAlpha.build(), .badData)
        var rgba = PNGBuilder()
        rgba.colourType = 6
        rgba.rows = [[0x00, 0x00, 0x00, 0x00]]
        rgba.extras = [("tRNS", [0x80])]
        expect(rgba.build(), .badData)
    }

    func testTrnsKeyOutOfRange() {
        // A grey or RGB key is one or three 16-bit values at every depth, and each must be at
        // most 2^depth − 1: one past the largest sample the depth holds is refused, whatever
        // the depth (grey at 1, 2, 4 and 8; RGB at 8, in each of the three channels).
        var grey1 = PNGBuilder()
        grey1.colourType = 0
        grey1.depth = 1
        grey1.rows = [[0x00, 0b10101010]]
        grey1.extras = [("tRNS", [0x00, 0x02])]
        expect(grey1.build(), .badData)
        var grey2 = PNGBuilder()
        grey2.colourType = 0
        grey2.depth = 2
        grey2.rows = [[0x00, 0b10101010]]
        grey2.extras = [("tRNS", [0x00, 0x04])]
        expect(grey2.build(), .badData)
        var grey4 = PNGBuilder()
        grey4.colourType = 0
        grey4.depth = 4
        grey4.rows = [[0x00, 0x0A]]
        grey4.extras = [("tRNS", [0x00, 0x10])]
        expect(grey4.build(), .badData)
        var grey8 = PNGBuilder()
        grey8.colourType = 0
        grey8.depth = 8
        grey8.rows = [[0x00, 0x0A]]
        grey8.extras = [("tRNS", [0x01, 0x00])]
        expect(grey8.build(), .badData)
        var rgbRed = PNGBuilder()
        rgbRed.colourType = 2
        rgbRed.depth = 8
        rgbRed.rows = [[0x00, 0x10, 0x20, 0x30]]
        rgbRed.extras = [("tRNS", [0x01, 0x00, 0x00, 0x00, 0x00, 0x00])]
        expect(rgbRed.build(), .badData)
        var rgbGreen = PNGBuilder()
        rgbGreen.colourType = 2
        rgbGreen.depth = 8
        rgbGreen.rows = [[0x00, 0x10, 0x20, 0x30]]
        rgbGreen.extras = [("tRNS", [0x00, 0x00, 0x01, 0x00, 0x00, 0x00])]
        expect(rgbGreen.build(), .badData)
        var rgbBlue = PNGBuilder()
        rgbBlue.colourType = 2
        rgbBlue.depth = 8
        rgbBlue.rows = [[0x00, 0x10, 0x20, 0x30]]
        rgbBlue.extras = [("tRNS", [0x00, 0x00, 0x00, 0x00, 0x01, 0x00])]
        expect(rgbBlue.build(), .badData)
    }

    func testIdatMissingOrSplit() {
        // No IDAT at all: met at IEND, before the budget is weighed, so even a budget of 0
        // answers the structural error.
        var file: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        file += chunkBytes("IHDR", headerBytes(width: 1, height: 1, depth: 8, colourType: 0))
        file += chunkBytes("IEND", [])
        expect(Data(file), .badData)
        expect(Data(file), workBudget: 0, .badData)
        // Two IDATs with a chunk between them.
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [[0x00, 0x2A]]
        var split = [UInt8](builder.build())
        // Insert a gAMA between the IDAT chunks: split the IDAT in two first.
        let idatAt = 33
        let length = Int(split[idatAt]) << 24 | Int(split[idatAt + 1]) << 16
            | Int(split[idatAt + 2]) << 8 | Int(split[idatAt + 3])
        let half = length / 2
        var rebuilt: [UInt8] = []
        rebuilt += split[0 ..< idatAt]
        rebuilt += chunkBytes("IDAT", Array(split[(idatAt + 8) ..< (idatAt + 8 + half)]))
        rebuilt += chunkBytes("gAMA", [0x00])
        rebuilt += chunkBytes("IDAT", Array(split[(idatAt + 8 + half) ..< (idatAt + 8 + length)]))
        rebuilt += split[(idatAt + 8 + length + 4)...]
        expect(Data(rebuilt), .badData)
    }

    // MARK: The work budget (rule 5)

    func testWorkBudgetExactlyEnoughAndOneByteShort() throws {
        var builder = PNGBuilder()
        builder.width = 4
        builder.height = 3
        builder.depth = 8
        builder.colourType = 2
        builder.rows = [
            [0x00] + (1 ... 12).map { UInt8($0) },
            [0x00] + (13 ... 24).map { UInt8($0) },
            [0x00] + (25 ... 36).map { UInt8($0) },
        ]
        let file = builder.build()
        // The work, from the file itself: the joined IDAT, the inflated size plus one, the
        // decoded size and one row (stride 12 here).
        var idatTotal = 0
        var offset = 33
        while offset + 8 <= file.count {
            let length = Int(file[offset]) << 24 | Int(file[offset + 1]) << 16
                | Int(file[offset + 2]) << 8 | Int(file[offset + 3])
            let type = String(decoding: [file[offset + 4], file[offset + 5], file[offset + 6],
                                         file[offset + 7]], as: UTF8.self)
            if type == "IDAT" {
                idatTotal += length
            }
            offset += 12 + length
            if type == "IEND" {
                break
            }
        }
        let raw = 3 * (1 + 12)
        let work = idatTotal + (raw + 1) + 4 * 4 * 3 + 12
        XCTAssertNoThrow(try decode(file, workBudget: work))
        expect(file, workBudget: work - 1, .tooLarge)
    }

    // MARK: info

    func testInfoReadsAFileWithABrokenIdat() throws {
        var builder = PNGBuilder()
        builder.width = 5
        builder.height = 2
        builder.depth = 8
        builder.colourType = 6
        // Two rows of a filter byte and 5 x 4 = 20 bytes.
        builder.rows = [
            [0x00] + (1 ... 20).map { UInt8($0) },
            [0x00] + (21 ... 40).map { UInt8($0) },
        ]
        var file = [UInt8](builder.build())
        // The intact file decodes: its first pixel is 1, 2, 3, 4.
        XCTAssertEqual(Array(try decode(Data(file)).pixels.prefix(4)), [1, 2, 3, 4])
        // Break the IDAT data: the header still answers. A byte of the stored block changes,
        // the chunk's CRC is recomputed so the walk passes, and the stream then completes with
        // its Adler-32 no longer matching the trailer: the inflate refuses it with the
        // checksum named. The block data starts at stream offset 7, the IDAT data at file
        // offset 41 (signature and IHDR).
        file[48] ^= 0xFF
        // The stream is 2 + 5 + 42 + 4 = 53 bytes and stays so.
        let flipped = Data(file)
        let broken = Data(repairingIDATCRC(of: flipped, dataLength: 53))
        // The CRC was really recomputed (the helper returns the file unchanged when the length
        // it is given does not fit).
        XCTAssertNotEqual(broken, flipped)
        let info = try ClassicPNG.info(broken)
        XCTAssertEqual(info.width, 5)
        XCTAssertEqual(info.height, 2)
        XCTAssertEqual(info.colourType, 6)
        XCTAssertEqual(info.depth, 8)
        // stride = 5 x 4 x 8 / 8 = 20; inflated = 2 x 21; decoded = 4 x 5 x 2.
        XCTAssertEqual(info.inflatedBytes, 42)
        XCTAssertEqual(info.decodedBytes, 40)
        expect(broken, .badChecksum)
    }

    func testInfoRunsTheHeaderRules() {
        var builder = PNGBuilder()
        builder.interlace = 1
        builder.rows = [[0x00, 0x00]]
        XCTAssertThrowsError(try ClassicPNG.info(builder.build())) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .unsupported("interlaced"))
        }
        var badSize = PNGBuilder()
        badSize.width = 0
        badSize.rows = [[0x00]]
        XCTAssertThrowsError(try ClassicPNG.info(badSize.build())) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .badSize)
        }
    }

    func testInfoOfABadSignature() {
        XCTAssertThrowsError(try ClassicPNG.info(Data())) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .notAPNG)
        }
    }

    func testEveryPrefixOfTheHeadIsRefusedWithoutReadingPastIt() {
        // Each prefix of 0 to 32 bytes of a valid file, given to info and to decode as its own
        // Data (so a read past it would leave the buffer): under 8 bytes there is no signature,
        // from 8 on the file is cut short. Both functions say the same.
        var builder = PNGBuilder()
        builder.rows = [[0x00, 0x01, 0x02, 0x03]]
        let file = [UInt8](builder.build())
        for count in 0 ... 32 {
            let prefix = Data(file.prefix(count))
            let expected: ClassicPNGError = count < 8 ? .notAPNG : .truncated
            XCTAssertThrowsError(try ClassicPNG.info(prefix), "info of \(count) bytes") { thrown in
                XCTAssertEqual(thrown as? ClassicPNGError, expected, "info of \(count) bytes")
            }
            expect(prefix, expected)
        }
        // 16 bytes whose first chunk is not a 13-byte IHDR: not a PNG, for both.
        var other = [UInt8](file.prefix(16))
        other[12] = UInt8(ascii: "P")
        XCTAssertThrowsError(try ClassicPNG.info(Data(other))) { thrown in
            XCTAssertEqual(thrown as? ClassicPNGError, .notAPNG)
        }
        expect(Data(other), .notAPNG)
    }

    // MARK: Slices and cancellation

    func testSliceWithANonZeroStartIndexDecodes() throws {
        var builder = PNGBuilder()
        builder.width = 1
        builder.height = 1
        builder.depth = 8
        builder.colourType = 2
        builder.rows = [[0x00, 0x10, 0x20, 0x30]]
        let png = builder.build()
        // The picture inside a larger Data, at a start index other than 0.
        var big = Data([0xDE, 0xAD, 0xBE, 0xEF])
        big += png
        big += Data([0x00, 0x11])
        let slice = big[4 ..< 4 + png.count]
        XCTAssertEqual(slice.startIndex, 4)
        let bitmap = try decode(slice)
        XCTAssertEqual(row(bitmap, 0), [16, 32, 48, 255])
        // info reads the same slice.
        let info = try ClassicPNG.info(slice)
        XCTAssertEqual(info.width, 1)
        XCTAssertEqual(info.height, 1)
    }

    func testCancellationStopsADecode() {
        var builder = PNGBuilder()
        builder.width = 2
        builder.height = 2
        builder.depth = 8
        builder.colourType = 0
        builder.rows = [
            [0x00, 0x01, 0x02],
            [0x00, 0x03, 0x04],
        ]
        let file = builder.build()
        XCTAssertThrowsError(try decode(file, isCancelled: { true })) { thrown in
            XCTAssertTrue(thrown is CancellationError)
        }
        // A cancellation that never fires decodes as usual.
        XCTAssertNoThrow(try decode(file, isCancelled: { false }))
    }

    // MARK: Fuzz

    func testFuzzNeverTraps() {
        // A small true-colour picture, mutated 2 000 times from a fixed seed: byte flips,
        // truncations and length changes. Every second mutation also gets its chunk CRCs
        // recomputed (and, when the mutation stayed inside the IDAT, a fresh Adler-32), so
        // the deeper layers — inflate, unfilter, conversion — are reached too. Each input
        // throws or decodes; none traps.
        var builder = PNGBuilder()
        builder.width = 8
        builder.height = 8
        builder.depth = 8
        builder.colourType = 2
        var rows = [[UInt8]]()
        for y in 0 ..< 8 {
            rows.append([0x00] + [UInt8](repeating: UInt8(y * 16), count: 24))
        }
        builder.rows = rows
        let base = builder.build()
        var random = FuzzRandom()
        for iteration in 0 ..< 2000 {
            var file = [UInt8](base)
            switch iteration % 4 {
            case 0:
                // A byte flip.
                let at = Int(random.next() % UInt64(file.count))
                file[at] ^= UInt8(truncatingIfNeeded: random.next() >> 56) | 0x01
            case 1:
                // A truncation.
                let cut = Int(random.next() % UInt64(file.count))
                file.removeSubrange(cut...)
            case 2:
                // Any byte replaced by a random value — it may land in a length field.
                let at = Int(random.next() % UInt64(file.count))
                file[at] = UInt8(truncatingIfNeeded: random.next() >> 56)
            default:
                // A byte replaced by a random value after the IHDR, where the picture lives.
                let at = 33 + Int(random.next() % UInt64(max(1, file.count - 33)))
                if at < file.count {
                    file[at] = UInt8(truncatingIfNeeded: random.next())
                }
            }
            guard !file.isEmpty else { continue }
            if iteration % 2 == 0 {
                // Recompute the IDAT's Adler-32 trailer and then every chunk CRC, so the walk
                // and the checksum let the file through to the deeper layers; the data itself
                // stays mutated. The Adler-32 first: `recomputingAdler` rewrites the trailer
                // bytes, and the CRC of the IDAT must cover them as they end up. The trailer
                // becomes the Adler-32 of the mutated stream's inflated output where it still
                // inflates, so the decoder reaches the unfilter and the conversion; a stream
                // that no longer inflates keeps a trailer that matches nothing, which is one of
                // the answers the fuzz accepts — the point is that no input traps.
                file = recomputingAdler(of: file)
                file = recomputingCRCs(of: file)
            }
            do {
                _ = try ClassicPNG.decode(Data(file))
            } catch {
                XCTAssertNotNil(error as? ClassicPNGError, "iteration \(iteration)")
            }
        }
    }

    /// The file with every chunk's declared CRC replaced by the CRC of its type and data as
    /// they now stand (the walk then passes whatever the data says).
    private func recomputingCRCs(of file: [UInt8]) -> [UInt8] {
        var out = file
        guard out.count >= 8 else { return out }
        var offset = 8
        while offset + 8 <= out.count {
            let length = Int(out[offset]) << 24 | Int(out[offset + 1]) << 16
                | Int(out[offset + 2]) << 8 | Int(out[offset + 3])
            guard length <= out.count - offset - 8 else { break }
            let crcAt = offset + 8 + length
            guard crcAt + 4 <= out.count else { break }
            let crc = PNGBuilderCRC.crc32(Array(out[(offset + 4) ..< (offset + 8 + length)]))
            out[crcAt] = UInt8(truncatingIfNeeded: crc >> 24)
            out[crcAt + 1] = UInt8(truncatingIfNeeded: crc >> 16)
            out[crcAt + 2] = UInt8(truncatingIfNeeded: crc >> 8)
            out[crcAt + 3] = UInt8(truncatingIfNeeded: crc)
            let type = String(decoding: [out[offset + 4], out[offset + 5], out[offset + 6],
                                         out[offset + 7]], as: UTF8.self)
            offset = crcAt + 4
            if type == "IEND" {
                break
            }
        }
        return out
    }

    /// The file with its single IDAT chunk's Adler-32 trailer — the last four bytes of the
    /// chunk's data — replaced by the Adler-32 of the stream's inflated output, so a mutation
    /// that leaves the deflate data inflatable ends on a trailer that matches and the decoder
    /// reaches the unfilter and the conversion (the fuzz's checksum repair: the chunk's CRC is
    /// recomputed after this, by `recomputingCRCs`). The body is inflated as raw deflate —
    /// `COMPRESSION_ZLIB` writes and reads no zlib header and no trailer — into a buffer bounded
    /// by the IHDR's own sizes, so a mutated stream that would inflate past it is left alone.
    /// A stream that no longer inflates keeps its old trailer: the decode then ends on the
    /// checksum, which the fuzz accepts like any other answer.
    private func recomputingAdler(of file: [UInt8]) -> [UInt8] {
        var out = file
        // The inflated size the IHDR asks for, when the head is intact: the bound on the buffer
        // the repair inflates into.
        var rawBound = 0
        if out.count >= 33 {
            let width = Int(out[16]) << 24 | Int(out[17]) << 16 | Int(out[18]) << 8 | Int(out[19])
            let height = Int(out[20]) << 24 | Int(out[21]) << 16 | Int(out[22]) << 8 | Int(out[23])
            let depth = Int(out[24])
            let channels: Int
            switch Int(out[25]) {
            case 0, 3: channels = 1
            case 2: channels = 3
            case 4: channels = 2
            default: channels = 4
            }
            // The bound only on what the decoder itself would accept — a mutated header outside
            // it is refused before the inflate, so no repair is owed (and the products below
            // stay far inside an Int).
            guard width >= 1, width <= 4096, height >= 1, height <= 4096, depth <= 16 else {
                return out
            }
            let stride = (width * channels * depth + 7) / 8
            rawBound = height * (1 + stride)
        }
        guard rawBound > 0, rawBound <= 4 * 1024 * 1024 else { return out }
        var offset = 8
        while offset + 8 <= out.count {
            let length = Int(out[offset]) << 24 | Int(out[offset + 1]) << 16
                | Int(out[offset + 2]) << 8 | Int(out[offset + 3])
            guard length <= out.count - offset - 8 else { break }
            let dataStart = offset + 8
            let type = String(decoding: [out[offset + 4], out[offset + 5], out[offset + 6],
                                         out[offset + 7]], as: UTF8.self)
            if type == "IDAT", length >= 6 {
                let bodyEnd = dataStart + length - 4
                // The raw deflate bytes: between the 2-byte header and the old trailer.
                let body = Array(out[(dataStart + 2) ..< bodyEnd])
                var plain = [UInt8](repeating: 0, count: rawBound)
                let written = plain.withUnsafeMutableBufferPointer { destination -> Int in
                    body.withUnsafeBufferPointer { source in
                        compression_decode_buffer(destination.baseAddress!, destination.count,
                                                  source.baseAddress!, source.count, nil,
                                                  COMPRESSION_ZLIB)
                    }
                }
                if written > 0 {
                    let adler = PNGBuilderAdler.adler32(Array(plain.prefix(written)))
                    out[bodyEnd] = UInt8(truncatingIfNeeded: adler >> 24)
                    out[bodyEnd + 1] = UInt8(truncatingIfNeeded: adler >> 16)
                    out[bodyEnd + 2] = UInt8(truncatingIfNeeded: adler >> 8)
                    out[bodyEnd + 3] = UInt8(truncatingIfNeeded: adler)
                }
            }
            offset += 12 + length
            if type == "IEND" {
                break
            }
        }
        return out
    }
}

// MARK: - Helpers shared by the refusals built by hand

/// The 13 IHDR data bytes.
private func headerBytes(width: Int, height: Int, depth: Int, colourType: Int) -> [UInt8] {
    [
        UInt8(truncatingIfNeeded: width >> 24), UInt8(truncatingIfNeeded: width >> 16),
        UInt8(truncatingIfNeeded: width >> 8), UInt8(truncatingIfNeeded: width),
        UInt8(truncatingIfNeeded: height >> 24), UInt8(truncatingIfNeeded: height >> 16),
        UInt8(truncatingIfNeeded: height >> 8), UInt8(truncatingIfNeeded: height),
        UInt8(depth), UInt8(colourType), 0, 0, 0,
    ]
}

/// The zlib stream of `rows` (a filter byte and the stride bytes each), with the stored
/// deflate blocks, the header and the Adler-32 — the same stream `PNGBuilder` writes, for the
/// files assembled chunk by chunk above. One stored block holds every byte, so the rows must
/// be at most 65 535 in total.
private func zlibStreamOf(rows: [[UInt8]]) -> [UInt8] {
    var raw = [UInt8]()
    for row in rows {
        raw += row
    }
    var stream: [UInt8] = [0x78, 0x9C, 0x01]
    let length = UInt16(truncatingIfNeeded: raw.count)
    let complement = ~length
    stream += [UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8),
               UInt8(truncatingIfNeeded: complement), UInt8(truncatingIfNeeded: complement >> 8)]
    stream += raw
    let adler = PNGBuilderAdler.adler32(raw)
    stream += [UInt8(truncatingIfNeeded: adler >> 24), UInt8(truncatingIfNeeded: adler >> 16),
               UInt8(truncatingIfNeeded: adler >> 8), UInt8(truncatingIfNeeded: adler)]
    return stream
}

/// The Adler-32 for the hand-built streams.
private enum PNGBuilderAdler {
    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        return (b << 16) | a
    }
}