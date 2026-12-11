import Foundation

/// The bounds a Classic skin BMP must stay within. Skins come from the internet, so the decoder
/// refuses anything oversized instead of trusting the file.
public struct ClassicBitmapLimits: Sendable {
    /// The largest width and the largest height.
    public var side = 4096
    /// width × height.
    public var pixels = 16 * 1024 * 1024
    /// The whole file.
    public var fileBytes = 16 * 1024 * 1024

    public static let standard = ClassicBitmapLimits()

    public init() {}
}

/// Why an untrusted BMP was refused.
public enum ClassicBitmapError: Error, Equatable {
    /// The file is over `limits.fileBytes`.
    case tooLarge
    /// No "BM" signature, or a header too short to read.
    case notABitmap
    /// A header size, bit depth or compression this decoder does not read: what it was.
    case unsupported(String)
    /// Width or height zero, or over the limits.
    case badSize
    /// The palette or the pixel data runs past the end of the file.
    case truncated
}

/// A small Windows BMP decoded to top-down RGBA. The decoder is bounded (`ClassicBitmapLimits`),
/// deterministic and reads only what the file holds: no AppKit, no ImageIO. It reads the headers
/// Windows tools wrote between 1997 and 2010 — BITMAPCOREHEADER (12), BITMAPINFOHEADER (40) and
/// the V2 to V5 headers (52, 56, 108, 124), with or without colour masks — at 1, 4, 8, 16, 24 or
/// 32 bits, with BI_RGB, BI_RLE8, BI_RLE4 or BI_BITFIELDS compression.
public struct ClassicBitmap: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// RGBA, 8 bits each, row by row from the TOP row, 4 × width × height bytes. Alpha is 255
    /// except where a 32-bit file declares an alpha mask.
    public let pixels: [UInt8]

    /// `pixels.count` must be 4 × width × height.
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == 4 * width * height, "pixels must hold one RGBA value per pixel")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Decodes an untrusted BMP. A file this decoder refuses throws `ClassicBitmapError`; RLE data
    /// that runs out before its end marker is not an error — what was decoded is kept.
    public init(bmp data: Data, limits: ClassicBitmapLimits = .standard) throws {
        let decoded = try ClassicBMPDecoder(data: data, limits: limits).decode()
        self.init(width: decoded.width, height: decoded.height, pixels: decoded.pixels)
    }

    /// The four bytes of a pixel; nil outside the image.
    public func pixel(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let at = 4 * (y * width + x)
        return (pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3])
    }

    /// A copy of a rectangle; nil unless the rectangle lies entirely inside the image and has a
    /// positive size.
    public func cropped(_ rect: ClassicRect) -> ClassicBitmap? {
        guard rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0 else { return nil }
        // The subtraction checks cannot overflow: each right operand is no larger than its left.
        guard rect.x <= width, rect.y <= height,
              rect.width <= width - rect.x, rect.height <= height - rect.y else { return nil }
        var copy = [UInt8]()
        copy.reserveCapacity(4 * rect.width * rect.height)
        for row in rect.y ..< rect.y + rect.height {
            let start = 4 * (row * width + rect.x)
            copy += pixels[start ..< start + 4 * rect.width]
        }
        return ClassicBitmap(width: rect.width, height: rect.height, pixels: copy)
    }
}

// MARK: - The reader

/// One copy of the file, read byte by byte behind bounds checks: no unaligned loads, no traps, no
/// unchecked `Data` subscript.
private struct BMPReader {
    private let bytes: [UInt8]

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var count: Int { bytes.count }

    /// The byte at `offset`, or nil when `offset` is outside the file.
    func byte(at offset: Int) -> UInt8? {
        guard offset >= 0, offset < bytes.count else { return nil }
        return bytes[offset]
    }

    /// Little endian, assembled one byte at a time.
    func u16(at offset: Int) -> UInt16? {
        guard let low = byte(at: offset), let high = byte(at: offset + 1) else { return nil }
        return UInt16(low) | (UInt16(high) << 8)
    }

    func i16(at offset: Int) -> Int16? {
        guard let value = u16(at: offset) else { return nil }
        return Int16(bitPattern: value)
    }

    /// Little endian, assembled one byte at a time.
    func u32(at offset: Int) -> UInt32? {
        guard let b0 = byte(at: offset), let b1 = byte(at: offset + 1),
              let b2 = byte(at: offset + 2), let b3 = byte(at: offset + 3) else { return nil }
        return UInt32(b0) | (UInt32(b1) << 8) | (UInt32(b2) << 16) | (UInt32(b3) << 24)
    }

    func i32(at offset: Int) -> Int32? {
        guard let value = u32(at: offset) else { return nil }
        return Int32(bitPattern: value)
    }

    /// `length` bytes from `offset`; nil when they do not all fit.
    func slice(at offset: Int, length: Int) -> [UInt8]? {
        guard length >= 0, offset >= 0, offset + length <= bytes.count else { return nil }
        return Array(bytes[offset ..< offset + length])
    }
}

// MARK: - The decoder

/// What the info header said, in units the rest of the decoder works with.
private struct BMPHeader {
    var width: Int
    /// The raw height: negative means the rows are stored top-down.
    var height: Int
    var bits: Int
    var compression: UInt32
    /// Colours used from the header, or nil when the header does not carry it
    /// (BITMAPCOREHEADER).
    var colorsUsed: Int?
    /// Where the info header ends; the palette starts there.
    var paletteStart: Int
    /// Bytes of one palette entry: 3 for BITMAPCOREHEADER, 4 otherwise.
    var paletteEntryBytes: Int
    /// The colour masks of a BI_BITFIELDS file — red, green, blue, alpha — or nil.
    var masks: (red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32)?
}

/// The bounded BMP decoder: one function per pixel format, every read bounds-checked.
private struct ClassicBMPDecoder {
    private let reader: BMPReader
    private let limits: ClassicBitmapLimits

    init(data: Data, limits: ClassicBitmapLimits) {
        reader = BMPReader(data)
        self.limits = limits
    }

    func decode() throws -> (width: Int, height: Int, pixels: [UInt8]) {
        // 0. The whole file must fit the limits — before anything else is read.
        guard reader.count <= limits.fileBytes else { throw ClassicBitmapError.tooLarge }

        // 1. File header: "BM" at 0, pixel data offset at 10.
        guard reader.byte(at: 0) == 0x42, reader.byte(at: 1) == 0x4D else {
            throw ClassicBitmapError.notABitmap
        }
        guard let declaredOffset = reader.u32(at: 10) else {
            throw ClassicBitmapError.notABitmap
        }

        // 2. Info header at 14; its size is the UInt32 at 14.
        guard let headerSize = reader.u32(at: 14) else {
            throw ClassicBitmapError.notABitmap
        }
        let header = try infoHeader(size: headerSize)

        // 3. Size. Width and the row count are checked before they are multiplied, so nothing
        // overflows. (The bit depth and the compression were checked inside infoHeader.)
        let width = header.width
        let rows = header.height < 0 ? -header.height : header.height
        guard width > 0, rows > 0 else { throw ClassicBitmapError.badSize }
        guard width <= limits.side, rows <= limits.side else { throw ClassicBitmapError.badSize }
        guard rows <= limits.pixels / width else { throw ClassicBitmapError.badSize }

        // 6. Palette (1, 4, 8 bits): it starts right after the info header.
        let palette = try palette(header: header, declaredOffset: declaredOffset)

        // 7. Pixel data starts at bfOffBits; when that is 0 or before the end of the palette,
        // use the end of the palette (some old tools wrote 0).
        let pixelStart = max(Int(declaredOffset), header.paletteStart + palette.count * header.paletteEntryBytes)

        // 8. The result is always top-down RGBA.
        let pixels: [UInt8]
        switch header.compression {
        case 1:
            pixels = decodeRLE8(width: width, rows: rows, topDown: header.height < 0,
                                palette: palette, pixelStart: pixelStart)
        case 2:
            pixels = decodeRLE4(width: width, rows: rows, topDown: header.height < 0,
                                palette: palette, pixelStart: pixelStart)
        default:
            pixels = try decodePlain(width: width, rows: rows, topDown: header.height < 0,
                                     header: header, palette: palette, pixelStart: pixelStart)
        }
        return (width: width, height: rows, pixels: pixels)
    }

    // MARK: The info header

    private func infoHeader(size: UInt32) throws -> BMPHeader {
        switch size {
        case 12:
            // BITMAPCOREHEADER: width UInt16 at 18, height UInt16 at 20, planes at 22 (ignored),
            // bits per pixel UInt16 at 24. Palette entries are 3 bytes (blue, green, red).
            // Never compressed.
            guard let width = reader.u16(at: 18), let height = reader.i16(at: 20),
                  let bits = reader.u16(at: 24) else {
                throw ClassicBitmapError.notABitmap
            }
            let depth = Int(bits)
            try checkDepth(depth, compression: 0)
            return BMPHeader(width: Int(width), height: Int(height), bits: depth, compression: 0,
                             colorsUsed: nil, paletteStart: 26, paletteEntryBytes: 3, masks: nil)

        case 40, 52, 56, 108, 124:
            // BITMAPINFOHEADER and later: width Int32 at 18, height Int32 at 22 (negative = rows
            // stored top-down), bits per pixel UInt16 at 28, compression UInt32 at 30, colours
            // used UInt32 at 46. Palette entries are 4 bytes (blue, green, red, reserved).
            guard reader.slice(at: 14, length: Int(size))?.count == Int(size),
                  let width = reader.i32(at: 18), let height = reader.i32(at: 22),
                  let bits = reader.u16(at: 28), let compression = reader.u32(at: 30),
                  let colorsUsed = reader.u32(at: 46) else {
                throw ClassicBitmapError.notABitmap
            }
            let depth = Int(bits)
            try checkDepth(depth, compression: compression)
            var masks: (red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32)?
            var paletteStart = 14 + Int(size)
            if compression == 3 {
                // BI_BITFIELDS, 16 and 32 bits only. For 52 and above the masks are inside the
                // header — red at 54, green at 58, blue at 62, alpha at 66 when the size is 56 or
                // more. For size 40 the three masks follow the header at 54.
                guard let red = reader.u32(at: 54), let green = reader.u32(at: 58),
                      let blue = reader.u32(at: 62) else {
                    throw ClassicBitmapError.notABitmap
                }
                var alpha: UInt32 = 0
                if size >= 56, let declared = reader.u32(at: 66) { alpha = declared }
                masks = (red: red, green: green, blue: blue, alpha: alpha)
                if size == 40 { paletteStart += 12 }
            }
            return BMPHeader(width: Int(width), height: Int(height), bits: depth,
                             compression: compression, colorsUsed: Int(colorsUsed),
                             paletteStart: paletteStart, paletteEntryBytes: 4, masks: masks)

        default:
            throw ClassicBitmapError.unsupported("header \(size)")
        }
    }

    /// Bit depths and compressions this decoder reads (steps 4 and 5 of the format).
    private func checkDepth(_ bits: Int, compression: UInt32) throws {
        switch bits {
        case 1, 4, 8, 16, 24, 32:
            break
        default:
            throw ClassicBitmapError.unsupported("\(bits) bits")
        }
        switch (compression, bits) {
        case (0, _), (1, 8), (2, 4), (3, 16), (3, 32):
            break
        default:
            throw ClassicBitmapError.unsupported("compression \(compression)")
        }
    }

    // MARK: The palette

    /// The palette as RGB entries, black where the file has none. Entry count = colours used when
    /// it is between 1 and 2^bits, otherwise 2^bits; but never more entries than fit before
    /// `bfOffBits` when that is larger than the palette start (old files with short palettes).
    private func palette(header: BMPHeader, declaredOffset: UInt32) throws -> [(red: UInt8, green: UInt8, blue: UInt8)] {
        switch header.bits {
        case 1, 4, 8:
            break
        default:
            return []
        }
        let full = 1 << header.bits
        var count: Int
        let declared: Bool
        if let used = header.colorsUsed, used >= 1, used <= full {
            count = used
            declared = true
        } else {
            count = full
            declared = false
        }
        // Old files with short palettes declare no count and put the pixels right after the
        // entries they hold: bfOffBits bounds the palette. A declared count is trusted, and a
        // bfOffBits inside it is a bogus offset (the pixels then start at the palette's end).
        if !declared, declaredOffset > UInt64(header.paletteStart) {
            let room = Int(declaredOffset) - header.paletteStart
            count = min(count, max(0, room / header.paletteEntryBytes))
        }
        guard let bytes = reader.slice(at: header.paletteStart, length: count * header.paletteEntryBytes) else {
            throw ClassicBitmapError.truncated
        }
        var entries = [(red: UInt8, green: UInt8, blue: UInt8)]()
        entries.reserveCapacity(count)
        var at = 0
        for _ in 0 ..< count {
            // 4 bytes (blue, green, red, reserved) or 3 (blue, green, red); a byte past the end
            // of what was read is black.
            let blue = at < bytes.count ? bytes[at] : 0
            let green = at + 1 < bytes.count ? bytes[at + 1] : 0
            let red = at + 2 < bytes.count ? bytes[at + 2] : 0
            entries.append((red: red, green: green, blue: blue))
            at += header.paletteEntryBytes
        }
        return entries
    }

    // MARK: Plain pixels (BI_RGB, BI_BITFIELDS)

    /// One function per bit depth. Rows are stored bottom-up unless the height is negative; the
    /// result is always top-down.
    private func decodePlain(width: Int, rows: Int, topDown: Bool, header: BMPHeader,
                             palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                             pixelStart: Int) throws -> [UInt8] {
        let rowBytes = ((header.bits * width + 31) / 32) * 4
        // Data shorter than rowBytes × rows is truncated — except that the padding of the very
        // last stored row may be missing.
        let needed = rowBytes * (rows - 1) + (header.bits * width + 7) / 8
        guard let data = reader.slice(at: pixelStart, length: needed) else {
            throw ClassicBitmapError.truncated
        }

        var out = [UInt8](repeating: 0, count: 4 * width * rows)
        for stored in 0 ..< rows {
            // The first stored row is the bottom one unless the file is top-down.
            let targetRow = topDown ? stored : rows - 1 - stored
            let rowStart = stored * rowBytes
            // The very last stored row may be missing its padding, so the row is as long as the
            // data left; the pixels of a row never reach into the padding.
            let row = Array(data[rowStart ..< min(rowStart + rowBytes, data.count)])
            switch header.bits {
            case 1: decode1Bit(width: width, row: row, palette: palette, into: &out, row: targetRow)
            case 4: decode4Bit(width: width, row: row, palette: palette, into: &out, row: targetRow)
            case 8: decode8Bit(width: width, row: row, palette: palette, into: &out, row: targetRow)
            case 16: decode16Bit(width: width, row: row, header: header, into: &out, row: targetRow)
            case 24: decode24Bit(width: width, row: row, into: &out, row: targetRow)
            default: decode32Bit(width: width, row: row, header: header, into: &out, row: targetRow)
            }
        }
        return out
    }

    /// 1 bit, most significant bit first.
    private func decode1Bit(width: Int, row: [UInt8], palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                            into out: inout [UInt8], row targetRow: Int) {
        for x in 0 ..< width {
            let bit = (row[x / 8] >> UInt8(7 - x % 8)) & 1
            write(&out, width: width, row: targetRow, x: x, index: Int(bit), palette: palette)
        }
    }

    /// 4 bits, high nibble first.
    private func decode4Bit(width: Int, row: [UInt8], palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                            into out: inout [UInt8], row targetRow: Int) {
        for x in 0 ..< width {
            let byte = row[x / 2]
            let nibble = x % 2 == 0 ? byte >> 4 : byte & 0x0F
            write(&out, width: width, row: targetRow, x: x, index: Int(nibble), palette: palette)
        }
    }

    /// 8 bits: one index per pixel.
    private func decode8Bit(width: Int, row: [UInt8], palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                            into out: inout [UInt8], row targetRow: Int) {
        for x in 0 ..< width {
            write(&out, width: width, row: targetRow, x: x, index: Int(row[x]), palette: palette)
        }
    }

    /// 16 bits. Compression 0 is 5-5-5 (red 0x7C00, green 0x03E0, blue 0x001F); with
    /// BI_BITFIELDS the masks the file gave.
    private func decode16Bit(width: Int, row: [UInt8], header: BMPHeader,
                             into out: inout [UInt8], row targetRow: Int) {
        let masks = header.masks ?? (red: 0x7C00, green: 0x03E0, blue: 0x001F, alpha: 0)
        for x in 0 ..< width {
            let value = UInt32(row[2 * x]) | (UInt32(row[2 * x + 1]) << 8)
            let at = 4 * (targetRow * width + x)
            out[at] = scale(value, masks.red)
            out[at + 1] = scale(value, masks.green)
            out[at + 2] = scale(value, masks.blue)
            out[at + 3] = 255
        }
    }

    /// 24 bits: blue, green, red. Alpha 255.
    private func decode24Bit(width: Int, row: [UInt8], into out: inout [UInt8], row targetRow: Int) {
        for x in 0 ..< width {
            let at = 4 * (targetRow * width + x)
            out[at] = row[3 * x + 2]
            out[at + 1] = row[3 * x + 1]
            out[at + 2] = row[3 * x]
            out[at + 3] = 255
        }
    }

    /// 32 bits. Compression 0: blue, green, red, then one byte that is ignored (alpha 255) — old
    /// tools leave garbage there. With BI_BITFIELDS: the masks; alpha from the alpha mask when it
    /// is not 0, else 255.
    private func decode32Bit(width: Int, row: [UInt8], header: BMPHeader,
                             into out: inout [UInt8], row targetRow: Int) {
        let masks = header.masks ?? (red: 0x00FF0000, green: 0x0000FF00, blue: 0x000000FF, alpha: 0)
        for x in 0 ..< width {
            let value = UInt32(row[4 * x]) | (UInt32(row[4 * x + 1]) << 8)
                | (UInt32(row[4 * x + 2]) << 16) | (UInt32(row[4 * x + 3]) << 24)
            let at = 4 * (targetRow * width + x)
            out[at] = scale(value, masks.red)
            out[at + 1] = scale(value, masks.green)
            out[at + 2] = scale(value, masks.blue)
            if masks.alpha == 0 {
                out[at + 3] = 255
            } else {
                out[at + 3] = scale(value, masks.alpha)
            }
        }
    }

    /// An index outside the palette decodes as black.
    private func write(_ out: inout [UInt8], width: Int, row: Int, x: Int, index: Int,
                       palette: [(red: UInt8, green: UInt8, blue: UInt8)]) {
        let entry = index >= 0 && index < palette.count ? palette[index] : (red: 0, green: 0, blue: 0)
        let at = 4 * (row * width + x)
        out[at] = entry.red
        out[at + 1] = entry.green
        out[at + 2] = entry.blue
        out[at + 3] = 255
    }

    /// Scales one channel of a masked value to 8 bits: for a mask with `n` bits and the n-bit
    /// value `v`, `v × 255 / (2^n − 1)`; a mask of 0 gives 0. Everything is widened to UInt64 so
    /// that a mask near 2^32 cannot overflow.
    private func scale(_ value: UInt32, _ mask: UInt32) -> UInt8 {
        guard mask != 0 else { return 0 }
        // The position of the mask's lowest set bit, and the number of bits it spans (counted
        // from that bit, so a mask of 0x7C00 — five bits — gives n = 5, not 15).
        var shift = 0
        var top = mask
        while top & 1 == 0 {
            top >>= 1
            shift += 1
        }
        var bits = 1
        while top > 1 {
            top >>= 1
            bits += 1
        }
        let v = UInt64((value & mask) >> UInt32(shift))
        let denominator = (UInt64(1) << UInt64(bits)) - 1
        return UInt8(truncatingIfNeeded: v * 255 / denominator)
    }

    // MARK: RLE

    /// RLE8: start with every pixel at palette index 0, position at the first stored row (the
    /// bottom row unless top-down), x = 0. A run past the end of its row is clipped there: only an
    /// end of line or a delta moves to another row. Running out of data ends the decoding without error —
    /// old files often lack the end marker; what was decoded is kept. Pixels written outside the
    /// image are dropped silently.
    private func decodeRLE8(width: Int, rows: Int, topDown: Bool,
                            palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                            pixelStart: Int) -> [UInt8] {
        var out = blankCanvas(width: width, rows: rows, palette: palette)
        var offset = pixelStart
        var row = topDown ? 0 : rows - 1
        var x = 0

        while true {
            // A pair of bytes; running out of data ends the decoding.
            guard let count = reader.byte(at: offset), let value = reader.byte(at: offset + 1) else { return out }
            offset += 2
            if count > 0 {
                // Repeat: `count` pixels of index `value`.
                for _ in 0 ..< Int(count) {
                    paint(&out, width: width, row: row, x: x, index: Int(value), palette: palette)
                    x += 1
                }
            } else if value == 0 {
                // End of line.
                x = 0
                row = topDown ? row + 1 : row - 1
            } else if value == 1 {
                // End of bitmap.
                return out
            } else if value == 2 {
                // Delta: move right `dx` and `dy` rows further. The move may land outside the
                // image; the pixels written from there are dropped, never crash.
                guard let dx = reader.byte(at: offset), let dy = reader.byte(at: offset + 1) else { return out }
                offset += 2
                x += Int(dx)
                row += topDown ? Int(dy) : -Int(dy)
            } else {
                // Absolute run of `value` pixels: `value` bytes follow, then padding so that the
                // run's byte count is even.
                let runBytes = Int(value)
                guard let run = reader.slice(at: offset, length: runBytes) else { return out }
                offset += runBytes
                for index in run {
                    paint(&out, width: width, row: row, x: x, index: Int(index), palette: palette)
                    x += 1
                }
                if value % 2 == 1 { offset += 1 }
            }
        }
    }

    /// RLE4: as RLE8, but a run alternates the high and low nibble of `value`, and an absolute run
    /// holds `ceil(value / 2)` bytes, high nibble first.
    private func decodeRLE4(width: Int, rows: Int, topDown: Bool,
                            palette: [(red: UInt8, green: UInt8, blue: UInt8)],
                            pixelStart: Int) -> [UInt8] {
        var out = blankCanvas(width: width, rows: rows, palette: palette)
        var offset = pixelStart
        var row = topDown ? 0 : rows - 1
        var x = 0

        while true {
            guard let count = reader.byte(at: offset), let value = reader.byte(at: offset + 1) else { return out }
            offset += 2
            if count > 0 {
                // Repeat: `count` pixels alternating the high and low nibble of `value`.
                for position in 0 ..< Int(count) {
                    let nibble = position % 2 == 0 ? Int(value) >> 4 : Int(value) & 0x0F
                    paint(&out, width: width, row: row, x: x, index: nibble, palette: palette)
                    x += 1
                }
            } else if value == 0 {
                x = 0
                row = topDown ? row + 1 : row - 1
            } else if value == 1 {
                return out
            } else if value == 2 {
                // Delta, as in RLE8.
                guard let dx = reader.byte(at: offset), let dy = reader.byte(at: offset + 1) else { return out }
                offset += 2
                x += Int(dx)
                row += topDown ? Int(dy) : -Int(dy)
            } else {
                // Absolute run of `value` pixels: ceil(value / 2) bytes, high nibble first, then
                // padding so that the run's byte count is even.
                let runBytes = (Int(value) + 1) / 2
                guard let run = reader.slice(at: offset, length: runBytes) else { return out }
                offset += runBytes
                for position in 0 ..< Int(value) {
                    let byteIndex = position / 2
                    let byte = byteIndex < run.count ? run[byteIndex] : 0
                    let nibble = position % 2 == 0 ? Int(byte) >> 4 : Int(byte) & 0x0F
                    paint(&out, width: width, row: row, x: x, index: nibble, palette: palette)
                    x += 1
                }
                // The run holds ceil(value / 2) bytes; an odd count leaves one padding byte.
                if runBytes % 2 == 1 { offset += 1 }
            }
        }
    }

    /// Every pixel starts at palette index 0, resolved like any other index: entry 0, or black
    /// when the file has no palette, with alpha 255.
    private func blankCanvas(width: Int, rows: Int,
                             palette: [(red: UInt8, green: UInt8, blue: UInt8)]) -> [UInt8] {
        let entry = palette.first ?? (red: 0, green: 0, blue: 0)
        var out = [UInt8]()
        out.reserveCapacity(4 * width * rows)
        for _ in 0 ..< width * rows {
            out += [entry.red, entry.green, entry.blue, 255]
        }
        return out
    }

    /// One pixel of an RLE run; outside the image it is dropped silently (clip, never crash).
    private func paint(_ out: inout [UInt8], width: Int, row: Int, x: Int, index: Int,
                       palette: [(red: UInt8, green: UInt8, blue: UInt8)]) {
        guard row >= 0, x >= 0, x < width, row * width + x < out.count / 4 else { return }
        write(&out, width: width, row: row, x: x, index: index, palette: palette)
    }
}