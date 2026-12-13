import Foundation

// The writer side of a Classic skin: BMP pictures and `.wsz` (ZIP) archives, produced for the
// bundled readers — `ClassicBitmap(bmp:)` and `ClassicArchive(data:)`. A `.wsz` is a ZIP of BMP
// pictures at the fixed rectangles of `ClassicSpriteCatalog`, plus the optional text files
// PLEDIT.TXT, VISCOLOR.TXT and REGION.TXT. Everything here is written by code; no picture file.

// MARK: - The skin writer

public enum ClassicSkinWriter {
    /// A 24-bit uncompressed bottom-up BMP of the bitmap (alpha dropped). The layout is the one
    /// `ClassicBitmap(bmp:)` reads: a 54-byte header (a 40-byte `BITMAPINFOHEADER`), then the rows
    /// from the bottom up, each pixel blue, green, red, each row padded to a multiple of 4 bytes.
    public static func bmp(_ bitmap: ClassicBitmap) -> Data {
        let width = bitmap.width
        let height = bitmap.height
        let rowBytes = ((24 * width + 31) / 32) * 4
        let pixelBytes = rowBytes * height
        var out = [UInt8](repeating: 0, count: 54 + pixelBytes)

        // The file header (14 bytes): "BM", the file size, reserved 0, the pixel data at 54.
        out[0] = 0x42 // 'B'
        out[1] = 0x4D // 'M'
        writeLE32(&out, 2, UInt32(54 + pixelBytes))
        writeLE32(&out, 10, 54)

        // The info header (40 bytes at 14): size 40, width, a positive height (bottom-up),
        // 24 bits, BI_RGB compression. The image size and the colour counts are 0.
        writeLE32(&out, 14, 40)
        writeLE32(&out, 18, UInt32(width))
        writeLE32(&out, 22, UInt32(height))
        writeLE16(&out, 26, 1)  // planes
        writeLE16(&out, 28, 24) // bits per pixel
        writeLE32(&out, 30, 0)  // compression BI_RGB

        // The pixels: the bitmap's rows from the bottom up, BGR, each row padded to 4 bytes.
        let pixels = bitmap.pixels
        for y in 0 ..< height {
            let stored = height - 1 - y
            let rowStart = 54 + stored * rowBytes
            for x in 0 ..< width {
                let at = 4 * (y * width + x)
                out[rowStart + 3 * x + 0] = pixels[at + 2] // blue
                out[rowStart + 3 * x + 1] = pixels[at + 1] // green
                out[rowStart + 3 * x + 2] = pixels[at + 0] // red
                // The row's padding bytes stay 0.
            }
        }
        return Data(out)
    }

    /// A ZIP archive, method 0 (stored), with a correct CRC-32 for each entry, in the given order.
    /// The layout is the one `ClassicArchive(data:)` reads: a local header and the bytes of each
    /// entry, then the central directory, then the end-of-central-directory record.
    public static func zip(_ entries: [(name: String, data: Data)]) -> Data {
        var out = [UInt8]()
        // The local file headers and the data, in order; the offset of each is kept for the
        // central directory.
        var offsets = [Int]()
        offsets.reserveCapacity(entries.count)
        for entry in entries {
            offsets.append(out.count)
            let nameBytes = [UInt8](entry.name.utf8)
            let crc = ClassicSkinWriter.crc32([UInt8](entry.data))
            let size = UInt32(entry.data.count)
            // The local header: 30 bytes, then the name, then the data.
            appendSignature(&out, 0x04034b50)
            writeLE16(&out, out.count, 20)   // version needed
            writeLE16(&out, out.count, 0)    // flags: not encrypted, not a patch descriptor
            writeLE16(&out, out.count, 0)    // method 0: stored
            writeLE16(&out, out.count, 0)    // mod time
            writeLE16(&out, out.count, 0)    // mod date
            writeLE32(&out, out.count, crc)
            writeLE32(&out, out.count, size) // compressed size
            writeLE32(&out, out.count, size) // uncompressed size
            writeLE16(&out, out.count, UInt16(nameBytes.count))
            writeLE16(&out, out.count, 0)    // extra length
            out.append(contentsOf: nameBytes)
            out.append(contentsOf: entry.data)
        }

        // The central directory: one 46-byte header and the name per entry.
        let directoryStart = out.count
        for (index, entry) in entries.enumerated() {
            let nameBytes = [UInt8](entry.name.utf8)
            let crc = ClassicSkinWriter.crc32([UInt8](entry.data))
            let size = UInt32(entry.data.count)
            appendSignature(&out, 0x02014b50)
            writeLE16(&out, out.count, 20)   // made by: MS-DOS, so the reader never checks a Unix link
            writeLE16(&out, out.count, 20)   // version needed
            writeLE16(&out, out.count, 0)    // flags
            writeLE16(&out, out.count, 0)    // method 0: stored
            writeLE16(&out, out.count, 0)    // mod time
            writeLE16(&out, out.count, 0)    // mod date
            writeLE32(&out, out.count, crc)
            writeLE32(&out, out.count, size) // compressed size
            writeLE32(&out, out.count, size) // uncompressed size
            writeLE16(&out, out.count, UInt16(nameBytes.count))
            writeLE16(&out, out.count, 0)    // extra length
            writeLE16(&out, out.count, 0)    // comment length
            writeLE16(&out, out.count, 0)    // disk start
            writeLE16(&out, out.count, 0)    // internal attributes
            writeLE32(&out, out.count, 0)    // external attributes
            writeLE32(&out, out.count, UInt32(offsets[index])) // the local header's offset
            out.append(contentsOf: nameBytes)
        }
        let directorySize = out.count - directoryStart

        // The end-of-central-directory record: 22 bytes.
        appendSignature(&out, 0x06054b50)
        writeLE16(&out, out.count, 0)                  // disk number
        writeLE16(&out, out.count, 0)                  // directory disk
        writeLE16(&out, out.count, UInt16(entries.count)) // entries on this disk
        writeLE16(&out, out.count, UInt16(entries.count)) // total entries
        writeLE32(&out, out.count, UInt32(directorySize))
        writeLE32(&out, out.count, UInt32(directoryStart))
        writeLE16(&out, out.count, 0)                  // comment length
        return Data(out)
    }

    /// The original skin as a `.wsz`: every sheet's BMP at its standard size, PLEDIT.TXT,
    /// VISCOLOR.TXT and a README.TXT. `ClassicSkin.parse` reads it back as `.compatible`.
    public static func builtInArchive() -> Data {
        var entries = [(name: String, data: Data)]()
        for sheet in ClassicSheet.allCases {
            entries.append((name: sheet.fileName, data: bmp(ClassicStandIn.sheet(sheet))))
        }
        entries.append((name: "PLEDIT.TXT", data: Data(pleditText.utf8)))
        entries.append((name: "VISCOLOR.TXT", data: Data(viscolorText.utf8)))
        entries.append((name: "README.TXT", data: Data(readmeText.utf8)))
        return zip(entries)
    }

    // MARK: The text files

    /// PLEDIT.TXT: a `[Text]` section with the playlist colours of the original skin and the font
    /// name. The reader takes `#RRGGBB` or a bare hex value, and a font only when it is not empty.
    static var pleditText: String {
        let style = ClassicStandIn.playlist
        var text = "[Text]\r\n"
        text += "Normal=#\(hex(style.normal))\r\n"
        text += "Current=#\(hex(style.current))\r\n"
        text += "NormalBG=#\(hex(style.normalBackground))\r\n"
        text += "SelectedBG=#\(hex(style.selectedBackground))\r\n"
        text += "Font=\(style.font ?? "Arial")\r\n"
        return text
    }

    /// VISCOLOR.TXT: the 24 visualiser colours, one `r,g,b, // n` line each. The reader takes the
    /// three numbers and ignores the rest of the line.
    static var viscolorText: String {
        var text = ""
        for (index, colour) in ClassicStandIn.visualizer.enumerated() {
            text += "\(colour.red),\(colour.green),\(colour.blue), // \(index)\r\n"
        }
        return text
    }

    /// README.TXT: what the archive is. The reader ignores it (it is not a known resource), so it
    /// never affects the parse; it is here for a person who opens the `.wsz`.
    static var readmeText: String {
        """
        TuneMender Classic — the built-in skin.

        This archive is the original TuneMender Classic skin, drawn entirely by code: no picture
        file is copied from a historical skin and nothing imitates one. Every sheet is a BMP at the
        fixed rectangle the player expects, PLEDIT.TXT and VISCOLOR.TXT give the playlist and
        visualiser colours, and REGION.TXT is absent so the window uses its default regions.

        It is free to change and to share. The sprite coordinates come from the webamp project
        (MIT licence); see COORDINATES.md in the author kit for the per-sheet tables.
        """
    }

    /// One colour as six uppercase hex digits, without a `#`.
    private static func hex(_ colour: ClassicColor) -> String {
        String(format: "%02X%02X%02X", colour.red, colour.green, colour.blue)
    }

    // MARK: The little-endian writers and the CRC

    private static func appendSignature(_ out: inout [UInt8], _ value: UInt32) {
        writeLE32(&out, out.count, value)
    }

    /// Writes the bytes at `at`, growing the array when they go past its end (`at == out.count`
    /// appends).
    private static func writeBytes(_ out: inout [UInt8], _ at: Int, _ bytes: [UInt8]) {
        if out.count < at + bytes.count {
            out.append(contentsOf: [UInt8](repeating: 0, count: at + bytes.count - out.count))
        }
        for (offset, byte) in bytes.enumerated() { out[at + offset] = byte }
    }

    private static func writeLE16(_ out: inout [UInt8], _ at: Int, _ value: UInt16) {
        writeBytes(&out, at, [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
    }

    private static func writeLE32(_ out: inout [UInt8], _ at: Int, _ value: UInt32) {
        writeBytes(&out, at, [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
                              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    /// CRC-32 of the bytes, the standard reflected polynomial 0xEDB88320, table-driven. The check
    /// value of "123456789" is 0xCBF43926. Internal so the test can check that value; the reader
    /// (`ClassicArchive`) uses the same polynomial.
    static func crc32(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = ClassicSkinWriter.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static let crcTable: [UInt32] = {
        (0 ..< 256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()
}

// MARK: - The author kit

/// What a person needs to draw a Classic skin: a template of every sheet at its standard size, a
/// Markdown document with the rectangle of every sprite, and the built-in skin as a `.wsz` to start
/// from. Everything is produced by code; no picture file is added.
public enum ClassicAuthorKit {
    /// A template of the sheet at its standard size: a white background, every sprite of the sheet
    /// filled with a pale colour of its own (its hue from its index in `sprites(of:)`, saturation
    /// 0.35, brightness 0.95) and outlined 1 pixel in a darker shade of that colour.
    public static func template(_ sheet: ClassicSheet) -> ClassicBitmap {
        let size = ClassicStandIn.standardSize(of: sheet)
        var pixels = [UInt8](repeating: 0, count: 4 * size.width * size.height)
        // The white background, opaque.
        for index in 0 ..< size.width * size.height {
            let at = 4 * index
            pixels[at] = 255
            pixels[at + 1] = 255
            pixels[at + 2] = 255
            pixels[at + 3] = 255
        }
        let sprites = ClassicSpriteCatalog.sprites(of: sheet)
        for (index, sprite) in sprites.enumerated() {
            let hue = Double(index) / Double(max(1, sprites.count))
            let fill = ClassicAuthorKit.hsvToRGB(hue: hue, saturation: 0.35, value: 0.95)
            let edge = ClassicAuthorKit.hsvToRGB(hue: hue, saturation: 0.55, value: 0.60)
            fillRect(&pixels, width: size.width, height: size.height, rect: sprite.source, colour: fill)
            frameRect(&pixels, width: size.width, height: size.height, rect: sprite.source, colour: edge)
        }
        return ClassicBitmap(width: size.width, height: size.height, pixels: pixels)
    }

    /// A Markdown document: a title, a paragraph on how a Classic skin is made, then per sheet a
    /// table of every sprite's rectangle in catalogue order, then the text files' formats, and a
    /// line crediting the coordinates to the webamp project.
    public static func coordinates() -> String {
        var text = "# TuneMender Classic — sprite coordinates\n\n"
        text += "A Classic skin is a `.wsz` file: a ZIP archive of BMP pictures at fixed "
        text += "rectangles, plus optional text files. The player reads each sheet, cuts every "
        text += "sprite out of it at the rectangle below, and draws it. A sheet that is missing or "
        text += "too small is replaced by the built-in original. The tables list every sprite of "
        text += "every sheet, in catalogue order, at the sheet's standard size.\n\n"
        for sheet in ClassicSheet.allCases {
            let sprites = ClassicSpriteCatalog.sprites(of: sheet)
            text += "## \(sheet.rawValue)\n\n"
            if sprites.isEmpty {
                text += "_No sprite: the sheet is a grid of \(ClassicGlyphs.width) × "
                text += "\(ClassicGlyphs.height) glyph cells._\n\n"
                continue
            }
            text += "| Sprite | x | y | width | height |\n"
            text += "| --- | --- | --- | --- | --- |\n"
            for sprite in sprites {
                let r = sprite.source
                text += "| \(sprite.name) | \(r.x) | \(r.y) | \(r.width) | \(r.height) |\n"
            }
            text += "\n"
        }
        text += "## The text files\n\n"
        text += "PLEDIT.TXT is an INI file with a `[Text]` section. The keys are `Normal`, "
        text += "`Current`, `NormalBG` and `SelectedBG`, each a colour as `#RRGGBB` or a bare hex "
        text += "value, and `Font`, a font name (a name only; no font is ever loaded). "
        text += "VISCOLOR.TXT is 24 lines of `r,g,b`, one colour per line, top to bottom: line 0 is "
        text += "the analyser background, line 1 its grid, lines 2…17 the analyser rows, lines "
        text += "18…22 the oscilloscope and line 23 the peaks. REGION.TXT names the visual regions "
        text += "in its `[NORMAL]`, `[WINDOWSHADE]`, `[EQUALIZER]` and `[EQUALIZERWS]` sections, "
        text += "each a list of polygons; a skin without it uses the default regions.\n\n"
        text += "The sprite coordinates come from the webamp project (MIT licence).\n"
        return text
    }

    /// Every file of the kit: a template of each sheet, the coordinates document and the built-in
    /// skin, as (path, data) pairs ready to write to a folder.
    public static func files() -> [(path: String, data: Data)] {
        var files = [(path: String, data: Data)]()
        for sheet in ClassicSheet.allCases {
            files.append((path: "templates/\(sheet.fileName)", data: ClassicSkinWriter.bmp(template(sheet))))
        }
        files.append((path: "COORDINATES.md", data: Data(coordinates().utf8)))
        files.append((path: "webamp-LICENSE.txt", data: Data(webampLicense.utf8)))
        files.append((path: "TuneMender Classic.wsz", data: ClassicSkinWriter.builtInArchive()))
        return files
    }

    /// The notice of the webamp project, whose coordinates COORDINATES.md reproduces: its MIT
    /// licence asks for it in every copy.
    public static let webampLicense = """
        The coordinates in COORDINATES.md (the rectangles of the pictures of a skin, the places of
        the controls in its windows and the table of its letters) come from the webamp project
        (https://github.com/captbaritone/webamp, revision 435cc18a0774369168027c556e0e6c79523e318b).

        The MIT License (MIT)

        Copyright (c) [2015] [Jordan Eldredge]

        Permission is hereby granted, free of charge, to any person obtaining a copy
        of this software and associated documentation files (the "Software"), to deal
        in the Software without restriction, including without limitation the rights
        to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
        copies of the Software, and to permit persons to whom the Software is
        furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all
        copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
        IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
        FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
        AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
        LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
        SOFTWARE.

        """

    // MARK: Colour helpers

    /// HSV to 8-bit RGB. The hue is a fraction of the colour circle, the saturation and the
    /// brightness 0…1; the result is opaque.
    private static func hsvToRGB(hue: Double, saturation: Double, value: Double) -> (UInt8, UInt8, UInt8) {
        let h = hue * 6.0 // the sector position on the colour circle, 0…6
        let i = Int(h.rounded(.down)) % 6
        let f = h - h.rounded(.down)
        let p = value * (1.0 - saturation)
        let q = value * (1.0 - saturation * f)
        let t = value * (1.0 - saturation * (1.0 - f))
        let r: Double, g: Double, b: Double
        switch i {
        case 0: r = value; g = t; b = p
        case 1: r = q; g = value; b = p
        case 2: r = p; g = value; b = t
        case 3: r = p; g = q; b = value
        case 4: r = t; g = p; b = value
        default: r = value; g = p; b = q
        }
        return (byte(r), byte(g), byte(b))
    }

    private static func byte(_ component: Double) -> UInt8 {
        let clamped = min(1.0, max(0.0, component))
        return UInt8((clamped * 255.0).rounded())
    }

    private static func fillRect(_ pixels: inout [UInt8], width: Int, height: Int,
                                 rect: ClassicRect, colour: (UInt8, UInt8, UInt8)) {
        let x0 = max(0, rect.x), y0 = max(0, rect.y)
        let x1 = min(width, rect.x + rect.width), y1 = min(height, rect.y + rect.height)
        guard x0 < x1, y0 < y1 else { return }
        for y in y0 ..< y1 {
            for x in x0 ..< x1 {
                setPixel(&pixels, width: width, x: x, y: y, colour: colour)
            }
        }
    }

    private static func frameRect(_ pixels: inout [UInt8], width: Int, height: Int,
                                  rect: ClassicRect, colour: (UInt8, UInt8, UInt8)) {
        let x1 = rect.x + rect.width, y1 = rect.y + rect.height
        for x in rect.x ..< x1 {
            setPixel(&pixels, width: width, x: x, y: rect.y, colour: colour)
            setPixel(&pixels, width: width, x: x, y: y1 - 1, colour: colour)
        }
        for y in rect.y ..< y1 {
            setPixel(&pixels, width: width, x: rect.x, y: y, colour: colour)
            setPixel(&pixels, width: width, x: x1 - 1, y: y, colour: colour)
        }
    }

    private static func setPixel(_ pixels: inout [UInt8], width: Int, x: Int, y: Int,
                                 colour: (UInt8, UInt8, UInt8)) {
        guard x >= 0, y >= 0 else { return }
        let at = 4 * (y * width + x)
        guard at >= 0, at + 3 < pixels.count else { return }
        pixels[at] = colour.0
        pixels[at + 1] = colour.1
        pixels[at + 2] = colour.2
        pixels[at + 3] = 255
    }
}