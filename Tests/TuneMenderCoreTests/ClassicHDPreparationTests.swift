import Foundation
import XCTest
@testable import TuneMenderCore

// Stage 3 of tasks/084 (A6): the density a skin is composed at, the order in which a sheet's
// candidates are tried, the area resampling and the nearest expansion, the work budget of part 4,
// and the prepared pictures themselves.
//
// Every expected number below is computed by hand from the rules of A6 — the four memory parts, the
// footprints and the half-up roundings of the resampling, the source-over in a common denominator —
// or by `referenceResample`, the independent implementation of global area resampling written at the
// end of this file from the textbook definition alone. Nothing is read back from the code under
// test: `expanded`, `blend` and `referenceResample` are the test's own.
final class ClassicHDPreparationTests: XCTestCase {

    // MARK: The fixtures

    /// A bitmap of `width × height`, every pixel `colour` (straight RGBA, top row first).
    private func solid(_ width: Int, _ height: Int,
                       _ colour: (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8))
        -> ClassicBitmap {
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * width * height)
        for _ in 0 ..< width * height {
            pixels.append(colour.red)
            pixels.append(colour.green)
            pixels.append(colour.blue)
            pixels.append(colour.alpha)
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }

    /// A bitmap of `width × height` whose pixel (x, y) is `colour(x, y)` (straight RGBA).
    private func painted(_ width: Int, _ height: Int,
                         _ colour: (_ x: Int, _ y: Int) -> (red: UInt8, green: UInt8, blue: UInt8,
                                                            alpha: UInt8)) -> ClassicBitmap {
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let pixel = colour(x, y)
                pixels.append(pixel.red)
                pixels.append(pixel.green)
                pixels.append(pixel.blue)
                pixels.append(pixel.alpha)
            }
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }

    /// A complete skin: every sheet the stand-in at its standard size, `replacing` over the sheet it
    /// names and `omitting` left out altogether, with the HD pictures `hd`. Nothing else — no
    /// regions, no report lines — so a preparation only ever has the sheets and the candidates the
    /// test put in. With every sheet present at its standard size `withStandIns()` is a no-op on it.
    private func standInSkin(replacing: [ClassicSheet: ClassicBitmap] = [:],
                             omitting: Set<ClassicSheet> = [],
                             hd: ClassicHDPictures? = nil) -> ClassicSkin {
        var sheets = [ClassicSheet: ClassicBitmap]()
        for sheet in ClassicSheet.allCases {
            guard !omitting.contains(sheet) else { continue }
            sheets[sheet] = replacing[sheet] ?? ClassicStandIn.sheet(sheet)
        }
        return ClassicSkin(sheets: sheets, playlist: ClassicStandIn.playlist,
                           visualizer: ClassicSkin.defaultVisualizer, regions: [:],
                           report: ClassicSkinReport(lines: [], status: .compatible),
                           hd: hd, density: 1, hdSheets: [:])
    }

    /// The costs the IHDR alone gives for an RGBA8 picture of `width × height`: the stride is
    /// ⌈width × 4 × 8 / 8⌉ = width × 4, the inflated size is height × (1 + stride) and the decoded
    /// size is 4 × width × height. Written out here rather than taken from `ClassicPNG.info` so the
    /// work-budget tests below carry their own arithmetic.
    private func pngInfo(width: Int, height: Int) -> ClassicPNGInfo {
        let stride = width * 4
        return ClassicPNGInfo(width: width, height: height, colourType: 6, depth: 8,
                              inflatedBytes: height * (1 + stride),
                              decodedBytes: 4 * width * height)
    }

    /// One candidate: the PNG `png` of `logicalWidth × logicalHeight` at `density`, at `path`. Its
    /// `info` is the one the IHDR of that PNG gives, unless the test lies about it on purpose.
    private func candidate(density: Int, path: String, logicalWidth: Int, logicalHeight: Int,
                           png: Data, lying: (width: Int, height: Int)? = nil) -> ClassicHDCandidate {
        let size = lying ?? (width: logicalWidth * density, height: logicalHeight * density)
        return ClassicHDCandidate(density: density, path: path, logicalWidth: logicalWidth,
                                  logicalHeight: logicalHeight, quality: .unknown,
                                  info: pngInfo(width: size.width, height: size.height), png: png)
    }

    /// A skin with one candidate, at `largest`, on a 10 × 6 MONOSTER sheet. The sheet is small
    /// enough that part 2 never matters (4 · c² · 60 bytes) and part 3 alone is 765 600 · c², 49 MB
    /// at 8 — under the 192 MiB of parts 2 + 3 — so the density tests read the rules of A6 and
    /// nothing else. The picture is a real PNG of the size the IHDR gives (80 × 48 at 8), so the
    /// one density test that also prepares can decode it.
    private func skinWithLargest(_ largest: Int) -> ClassicSkin {
        let sheet = solid(10, 6, (red: 0, green: 0, blue: 0, alpha: 255))
        let picture = candidate(density: largest, path: "hd/\(largest)x/monoster.png",
                                logicalWidth: 10, logicalHeight: 6,
                                png: png(width: 10 * largest, height: 6 * largest))
        return standInSkin(replacing: [.monoster: sheet],
                           hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))
    }

    // MARK: The PNG writer (as ClassicHDTests', with the pixels)

    /// An RGBA8 PNG of exactly `width × height`: every pixel transparent black, or `pixels` when
    /// they are given (4 × width × height bytes, straight alpha, top row first).
    private func png(width: Int, height: Int, pixels: [UInt8]? = nil) -> Data {
        if let pixels { precondition(pixels.count == 4 * width * height) }
        var out = [UInt8]()
        out.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = [UInt8]()
        appendBE32(&ihdr, UInt32(width))
        appendBE32(&ihdr, UInt32(height))
        ihdr.append(8)   // depth
        ihdr.append(6)   // colour type 6: truecolour with alpha
        ihdr.append(0)   // compression: deflate
        ihdr.append(0)   // filter: adaptive
        ihdr.append(0)   // interlace: none
        out.append(contentsOf: chunk("IHDR", ihdr))
        // The image: one filter byte (0: none) per row, then width × 4 bytes.
        var raw = [UInt8]()
        raw.reserveCapacity(height * (1 + width * 4))
        for y in 0 ..< height {
            raw.append(0)
            if let pixels {
                let start = 4 * width * y
                raw.append(contentsOf: pixels[start ..< start + 4 * width])
            } else {
                raw.append(contentsOf: [UInt8](repeating: 0, count: width * 4))
            }
        }
        out.append(contentsOf: chunk("IDAT", zlib(raw)))
        out.append(contentsOf: chunk("IEND", []))
        return Data(out)
    }

    /// A blank PNG: the header only, so a test that never decodes it still has bytes.
    private func blankPNG(width: Int, height: Int) -> Data {
        png(width: width, height: height)
    }

    /// A zlib stream: the header 0x78 0x9C, the bytes in stored deflate blocks (at most 65 535
    /// each, the last one final), then the Adler-32 of the uncompressed bytes, big-endian.
    private func zlib(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x9C]
        var start = 0
        while true {
            let end = min(start + 65_535, raw.count)
            let final = end == raw.count
            let len = UInt16(truncatingIfNeeded: end - start)
            out.append(final ? 0x01 : 0x00)
            out.append(UInt8(truncatingIfNeeded: len))
            out.append(UInt8(truncatingIfNeeded: len >> 8))
            out.append(UInt8(truncatingIfNeeded: ~len))
            out.append(UInt8(truncatingIfNeeded: (~len) >> 8))
            out.append(contentsOf: raw[start ..< end])
            start = end
            if final { break }
        }
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in raw {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        let adler = (b << 16) | a
        out.append(UInt8(truncatingIfNeeded: adler >> 24))
        out.append(UInt8(truncatingIfNeeded: adler >> 16))
        out.append(UInt8(truncatingIfNeeded: adler >> 8))
        out.append(UInt8(truncatingIfNeeded: adler))
        return out
    }

    /// One chunk: the length, the type, the data, then the CRC-32 over the type and the data.
    private func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        appendBE32(&out, UInt32(data.count))
        let typeBytes = [UInt8](type.utf8)
        out.append(contentsOf: typeBytes)
        out.append(contentsOf: data)
        appendBE32(&out, crc32(typeBytes + data))
        return out
    }

    private func appendBE32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8(truncatingIfNeeded: value >> 24))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value))
    }

    /// The standard reflected CRC-32, the polynomial 0xEDB88320.
    private func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            crc = Self.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crcTable: [UInt32] = {
        (0 ..< 256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = (value & 1) == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()

    // MARK: A 32-bit BMP writer (ClassicSkinWriter writes 24-bit, which carries no alpha)

    /// A 32-bit BI_BITFIELDS BMP of `width × height`: BITMAPINFOHEADER of 56 bytes, the four masks
    /// inside it (red at 54, green at 58, blue at 62, alpha at 66), the rows stored bottom-up, four
    /// bytes per pixel in RGBA8 straight alpha. `ClassicBitmap(bmp:)` reads the alpha back from the
    /// alpha mask, so a pixel of alpha 0 stays transparent.
    private func bmp32(_ width: Int, _ height: Int, _ pixels: [UInt8]) -> Data {
        precondition(pixels.count == 4 * width * height)
        let rowBytes = width * 4
        let pixelStart = 70
        var out = [UInt8](repeating: 0, count: pixelStart + rowBytes * height)
        func put32(_ at: Int, _ value: UInt32) {
            out[at] = UInt8(truncatingIfNeeded: value)
            out[at + 1] = UInt8(truncatingIfNeeded: value >> 8)
            out[at + 2] = UInt8(truncatingIfNeeded: value >> 16)
            out[at + 3] = UInt8(truncatingIfNeeded: value >> 24)
        }
        out[0] = 0x42  // "BM"
        out[1] = 0x4D
        put32(2, UInt32(out.count))
        put32(10, UInt32(pixelStart))
        put32(14, 56)                    // the info header's size
        put32(18, UInt32(width))
        put32(22, UInt32(height))        // positive: the rows are stored bottom-up
        out[26] = 1                      // planes
        out[28] = 32                     // bits per pixel
        put32(30, 3)                     // BI_BITFIELDS
        put32(34, UInt32(rowBytes * height))
        put32(46, 0)                     // colours used
        put32(54, 0x00FF_0000)           // red
        put32(58, 0x0000_FF00)           // green
        put32(62, 0x0000_00FF)           // blue
        put32(66, 0xFF00_0000)           // alpha
        for stored in 0 ..< height {
            let source = height - 1 - stored
            for x in 0 ..< width {
                let from = 4 * (source * width + x)
                let at = pixelStart + stored * rowBytes + 4 * x
                out[at] = pixels[from]
                out[at + 1] = pixels[from + 1]
                out[at + 2] = pixels[from + 2]
                out[at + 3] = pixels[from + 3]
            }
        }
        return Data(out)
    }

    // MARK: The test's own pictures

    /// Half up, as every division of A6 does: `(n + d / 2) / d`.
    private func halfUp(_ n: Int, _ d: Int) -> Int {
        precondition(d > 0)
        return (n + d / 2) / d
    }

    /// The nearest expansion, written out here rather than taken from `ClassicHD.expand`.
    private func expanded(_ base: ClassicBitmap, by c: Int) -> ClassicBitmap {
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * base.width * c * base.height * c)
        for y in 0 ..< base.height * c {
            for x in 0 ..< base.width * c {
                let from = 4 * ((y / c) * base.width + x / c)
                pixels.append(contentsOf: base.pixels[from ..< from + 4])
            }
        }
        return ClassicBitmap(width: base.width * c, height: base.height * c, pixels: pixels)
    }

    /// Source-over of a straight-alpha picture over a straight-alpha BMP, from the definition and
    /// not from `ClassicSkin.composited`: with N = 255·αs + αd·(255 − αs), αo is N / 65 025 as a
    /// fraction — so 255·N / 65 025 as a byte — and the colour is Σw·colour·α over N, both half up.
    /// A fully transparent source leaves the BMP alone. (αo is then never 0 for αs ≥ 1: N ≥ 255
    /// gives 255·N / 65 025 ≥ 1 — the branch is here so the reference cannot drift.)
    private func blend(_ under: (red: Int, green: Int, blue: Int, alpha: Int),
                       _ over: (red: Int, green: Int, blue: Int, alpha: Int))
        -> (red: Int, green: Int, blue: Int, alpha: Int) {
        let sourceAlpha = over.alpha
        guard sourceAlpha > 0 else { return under.alpha > 0 ? under : (0, 0, 0, 0) }
        let weight = 255 - sourceAlpha
        let numerator = 255 * sourceAlpha + under.alpha * weight
        let outAlpha = halfUp(255 * numerator, 65_025)
        guard outAlpha > 0 else { return (0, 0, 0, 0) }
        let sumRed = over.red * sourceAlpha * 255 + under.red * under.alpha * weight
        let sumGreen = over.green * sourceAlpha * 255 + under.green * under.alpha * weight
        let sumBlue = over.blue * sourceAlpha * 255 + under.blue * under.alpha * weight
        return (halfUp(sumRed, numerator), halfUp(sumGreen, numerator), halfUp(sumBlue, numerator),
                outAlpha)
    }

    /// The pixels of `bmp` at `c`, with `picture` — the resampled intersection — put source-over
    /// them at the top-left, pixel by pixel, through `blend`. The expected picture of a preparation.
    private func composed(_ base: ClassicBitmap, _ picture: ClassicBitmap, at c: Int) -> ClassicBitmap {
        let width = base.width * c
        let height = base.height * c
        let reachWidth = min(picture.width, width)
        let reachHeight = min(picture.height, height)
        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let under = 4 * ((y / c) * base.width + x / c)
                var result = (red: Int(base.pixels[under]), green: Int(base.pixels[under + 1]),
                              blue: Int(base.pixels[under + 2]), alpha: Int(base.pixels[under + 3]))
                if x < reachWidth, y < reachHeight {
                    let from = 4 * (y * picture.width + x)
                    let source = (red: Int(picture.pixels[from]), green: Int(picture.pixels[from + 1]),
                                  blue: Int(picture.pixels[from + 2]), alpha: Int(picture.pixels[from + 3]))
                    result = blend(result, source)
                }
                pixels.append(UInt8(clamping: result.red))
                pixels.append(UInt8(clamping: result.green))
                pixels.append(UInt8(clamping: result.blue))
                pixels.append(UInt8(clamping: result.alpha))
            }
        }
        return ClassicBitmap(width: width, height: height, pixels: pixels)
    }

    // MARK: The density (A6)

    /// A6's table: (scale, backing, the largest density the pictures hold) → composed. `t` is
    /// max(scale, 1 / backing) × backing and c is ⌈t − 0.000001⌉, capped at 8, lowered to
    /// `largestDensity` when that is below c and an exact divisor of it.
    func testTheTableOfA6() {
        let rows: [(scale: Double, backing: Double, largest: Int, composed: Int, asked: Double)] = [
            (1, 2, 4, 2, 2),        // t = max(1, 0.5) × 2 = 2
            (2, 2, 4, 4, 4),        // t = 4
            (4, 2, 4, 4, 8),        // t = 8, capped at 8, then 8 % 4 == 0 → 4
            (3, 2, 4, 6, 6),        // t = 6; 6 % 4 == 2, so the largest does not apply
            (2.5, 2, 4, 5, 5),      // t = 5; 5 % 4 == 1
            (3.5, 2, 4, 7, 7),      // t = 7; 7 % 4 == 3
            (1.5, 2, 4, 3, 3),      // t = 3; 3 % 4 == 3
            (1.5, 1, 4, 2, 1.5),    // t = max(1.5, 1) × 1 = 1.5, rounded up
            (1, 1, 4, 1, 1),        // t = 1
            (0.5, 2, 4, 1, 1),      // t = max(0.5, 0.5) × 2 = 1
            (4, 2, 2, 2, 8),        // t = 8, then 8 % 2 == 0 → 2
            (4, 2, 8, 8, 8),        // t = 8; the largest is not below c
            (2, 1, 8, 2, 2),        // t = max(2, 1) × 1 = 2
        ]
        for (index, row) in rows.enumerated() {
            let density = skinWithLargest(row.largest).hdDensity(scale: row.scale,
                                                                backing: row.backing, enabled: true,
                                                                playlistArea: 0)
            XCTAssertEqual(density.composed, row.composed, "row \(index): \(row)")
            XCTAssertEqual(density.asked, row.asked, accuracy: 0.000_000_1, "row \(index): \(row)")
            XCTAssertFalse(density.budgetLimited, "row \(index): the budget must not apply")
            XCTAssertEqual(density.playlistArea, 0)
        }

        // A backing scale above one: t is the screen pixels per skin pixel, so 2 × 1.5 = 3.
        let backing = skinWithLargest(4).hdDensity(scale: 2, backing: 1.5, enabled: true,
                                                   playlistArea: 0)
        XCTAssertEqual(backing.asked, 3, accuracy: 0.000_000_1)
        XCTAssertEqual(backing.composed, 3)

        // HD switched off: composed 1, and the ask is still what the screen said.
        let disabled = skinWithLargest(4).hdDensity(scale: 3, backing: 2, enabled: false,
                                                    playlistArea: 0)
        XCTAssertEqual(disabled.composed, 1)
        XCTAssertEqual(disabled.asked, 6, accuracy: 0.000_000_1)
        XCTAssertFalse(disabled.budgetLimited)

        // No HD picture at all: composed 1 whatever the screen asks.
        let bare = standInSkin().hdDensity(scale: 4, backing: 2, enabled: true, playlistArea: 0)
        XCTAssertEqual(bare.composed, 1)
        XCTAssertEqual(bare.asked, 8, accuracy: 0.000_000_1)
        XCTAssertFalse(bare.budgetLimited)
    }

    /// The budget, always: while part 2 + part 3 exceeds 192 MiB (201 326 592) and c > 1, c takes
    /// the next lower value and `budgetLimited` becomes true.
    ///
    /// With two 1000 × 1000 sheets and no playlist, part 2 is 4 · (1000c)² × 2 = 8 000 000 · c² and
    /// part 3 is 12 · c² · (275 × 116 + 275 × 116) = 765 600 · c², so the cost is 8 765 600 · c²:
    ///   c = 8 → 560 998 400  over;  c = 7 → 429 514 400  over;  c = 6 → 315 561 600  over;
    ///   c = 5 → 219 140 000  over;  c = 4 → 140 249 600  under.
    func testTheBudgetLowersAComposedDensity() {
        let sheet = solid(1000, 1000, (red: 0, green: 0, blue: 0, alpha: 255))
        let pictures = ClassicHDPictures(version: 2, candidates: [
            .monoster: [candidate(density: 8, path: "hd/8x/monoster.png", logicalWidth: 1000,
                                  logicalHeight: 1000, png: Data())],
            .main: [candidate(density: 8, path: "hd/8x/main.png", logicalWidth: 1000,
                              logicalHeight: 1000, png: Data())],
        ])
        let skin = standInSkin(replacing: [.monoster: sheet, .main: sheet], hd: pictures)

        let density = skin.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 0)
        XCTAssertEqual(density.composed, 4)
        XCTAssertTrue(density.budgetLimited)
        // The ask is the screen's, whatever the budget made of it.
        XCTAssertEqual(density.asked, 8, accuracy: 0.000_000_1)

        // One sheet only: part 2 is 4 000 000 · c², so 4 765 600 · c² — c = 6 is 171 561 600, under,
        // and c = 7 is 233 514 400, over.
        let one = standInSkin(replacing: [.monoster: sheet],
                              hd: ClassicHDPictures(version: 2, candidates: [
                                  .monoster: [candidate(density: 8, path: "hd/8x/monoster.png",
                                                        logicalWidth: 1000, logicalHeight: 1000,
                                                        png: Data())],
                              ]))
        let lowered = one.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 0)
        XCTAssertEqual(lowered.composed, 6)
        XCTAssertTrue(lowered.budgetLimited)

        // Under the budget nothing is lowered and nothing is flagged.
        let small = skinWithLargest(8).hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 0)
        XCTAssertEqual(small.composed, 8)
        XCTAssertFalse(small.budgetLimited)
    }

    /// A forced density is clamped to 1 … 8 and still lowered by the budget — the budget is checked
    /// always, not only for the density the screen asked.
    func testAForcedDensityIsClampedAndLoweredByTheBudget() {
        let sheet = solid(1000, 1000, (red: 0, green: 0, blue: 0, alpha: 255))
        let big = standInSkin(replacing: [.monoster: sheet],
                              hd: ClassicHDPictures(version: 2, candidates: [
                                  .monoster: [candidate(density: 8, path: "hd/8x/monoster.png",
                                                        logicalWidth: 1000, logicalHeight: 1000,
                                                        png: Data())],
                              ]))

        // The same 4 765 600 · c² as above: forced 8 comes down to 6.
        let lowered = big.hdDensity(scale: 1, backing: 1, enabled: true, playlistArea: 0, forced: 8)
        XCTAssertEqual(lowered.composed, 6)
        XCTAssertTrue(lowered.budgetLimited)
        // The ask stays what the screen said, not what the user forced.
        XCTAssertEqual(lowered.asked, 1, accuracy: 0.000_000_1)

        // Clamped to 8 from above, and kept when it fits.
        let clamped = skinWithLargest(8).hdDensity(scale: 1, backing: 1, enabled: true,
                                                   playlistArea: 0, forced: 12)
        XCTAssertEqual(clamped.composed, 8)
        XCTAssertFalse(clamped.budgetLimited)
        let floor = skinWithLargest(8).hdDensity(scale: 4, backing: 2, enabled: true,
                                                 playlistArea: 0, forced: 0)
        XCTAssertEqual(floor.composed, 1, "a forced density below 1 is clamped to 1")

        // A forced density is not adjusted by `largestDensity`: that rule belongs to the screen's
        // ask alone, and the layer then enlarges the picture.
        let forced = skinWithLargest(2).hdDensity(scale: 1, backing: 1, enabled: true,
                                                  playlistArea: 0, forced: 4)
        XCTAssertEqual(forced.composed, 4)
    }

    /// A forced density with HD off or with no HD picture is 1: neither can be prepared.
    func testForcedWithHDOffOrNoHDPicturesGivesOne() {
        let off = skinWithLargest(4).hdDensity(scale: 4, backing: 2, enabled: false, playlistArea: 0,
                                               forced: 8)
        XCTAssertEqual(off.composed, 1)
        XCTAssertFalse(off.budgetLimited)
        XCTAssertEqual(off.asked, 8, accuracy: 0.000_000_1)

        let none = standInSkin().hdDensity(scale: 4, backing: 2, enabled: true, playlistArea: 0,
                                           forced: 8)
        XCTAssertEqual(none.composed, 1)
        XCTAssertFalse(none.budgetLimited)
        XCTAssertEqual(none.asked, 8, accuracy: 0.000_000_1)
    }

    /// A non-finite or non-positive input, or a negative playlist area, answers composed 1: there is
    /// nothing to go on. `t` cannot be computed with them either, so the ask is 1 as well.
    func testNonFiniteOrNonPositiveInputsGiveOne() {
        let skin = skinWithLargest(8)
        let unusable: [(scale: Double, backing: Double, playlistArea: Int)] = [
            (.nan, 2, 0), (1, .nan, 0), (.infinity, 2, 0), (1, .infinity, 0),
            (-.infinity, 2, 0), (1, -.infinity, 0),
            (0, 2, 0), (2, 0, 0), (-1, 2, 0), (2, -1, 0),
            (2, 2, -1),
            // Finite, but the product is not.
            (.greatestFiniteMagnitude, 2, 0),
        ]
        for (index, input) in unusable.enumerated() {
            let density = skin.hdDensity(scale: input.scale, backing: input.backing, enabled: true,
                                         playlistArea: input.playlistArea)
            XCTAssertEqual(density.composed, 1, "row \(index): \(input)")
            XCTAssertFalse(density.budgetLimited, "row \(index): \(input)")
            XCTAssertEqual(density.asked, 1, accuracy: 0.000_000_1, "row \(index): \(input)")
            XCTAssertEqual(density.playlistArea, 0, "row \(index): \(input)")
        }
        // Finite and usable however extreme: never a trap, capped at 8 or floored at 1.
        let huge = skin.hdDensity(scale: 1e20, backing: 1, enabled: true, playlistArea: 0)
        XCTAssertEqual(huge.composed, 8)
        XCTAssertEqual(huge.asked, 1e20)
        let tiny = skin.hdDensity(scale: 1, backing: .leastNonzeroMagnitude, enabled: true, playlistArea: 0)
        XCTAssertEqual(tiny.composed, 1)
        XCTAssertEqual(tiny.asked, 1)
        let forcedHuge = skin.hdDensity(scale: 1e300, backing: 1e10, enabled: true, playlistArea: 0, forced: 4)
        XCTAssertEqual(forcedHuge.composed, 1, "a product that overflows is not usable, forced or not")
        XCTAssertTrue(forcedHuge.asked.isFinite)
    }

    /// B2: a playlist is drawn at c when its area at c² still fits 4 194 304 pixels, and at 1 when
    /// it does not — then it costs what it costs today and is not counted in part 3.
    ///
    /// At c = 8, c² = 64 and 4 194 304 / 64 = 65 536, so a playlist of 65 536 pixels is counted and
    /// one of 65 537 is not. Part 3 is 765 600 · c² = 48 998 400 at c = 8, and the counted playlist
    /// adds 12 · 64 · 65 536 = 50 331 648, so 99 330 048 — under the 192 MiB.
    func testAPlaylistJustUnderAndJustOverTheThreshold() {
        let skin = skinWithLargest(8)

        // The costs themselves: 65 536 · 64 = 4 194 304 is counted, one pixel more is not.
        XCTAssertEqual(ClassicHDDensity.presentationBytes(composed: 8, playlistArea: 65_536), 99_330_048)
        XCTAssertEqual(ClassicHDDensity.presentationBytes(composed: 8, playlistArea: 65_537), 48_998_400)
        // A sheet large enough that the two decisions part: 4 · 64 · 400 000 = 102 400 000 for the
        // picture, so the counted playlist goes over the budget at 8 and the other does not.
        let large = standInSkin(replacing: [.main: solid(800, 500, (red: 0, green: 0, blue: 0, alpha: 255))],
                                hd: ClassicHDPictures(version: 2, candidates: [
                                    .main: [candidate(density: 8, path: "hd/8x/main.png", logicalWidth: 800,
                                                      logicalHeight: 500, png: Data())],
                                ]))
        let counted = large.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 65_536)
        XCTAssertEqual(counted.composed, 7)
        XCTAssertTrue(counted.budgetLimited)
        let notCounted = large.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 65_537)
        XCTAssertEqual(notCounted.composed, 8)
        XCTAssertFalse(notCounted.budgetLimited)

        let under = skin.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 65_536)
        XCTAssertEqual(under.composed, 8)
        XCTAssertFalse(under.budgetLimited, "99 330 048 is well under 201 326 592")
        XCTAssertEqual(under.playlistArea, 65_536)

        let over = skin.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 65_537)
        XCTAssertEqual(over.composed, 8, "the playlist falls back to 1, so its cost is not counted")
        XCTAssertFalse(over.budgetLimited, "48 998 400 alone is under the budget")
        XCTAssertEqual(over.playlistArea, 65_537,
                       "the area is still reported; B2 decides where it is drawn")
    }

    /// The same c admitted with a small playlist and lowered with a large one, and `prepared()`
    /// refusing to go past the large one's density.
    ///
    /// Two 1000 × 1200 sheets: part 2 is 4 · 1 200 000 · c² per sheet, so 9 600 000 · c² for the two,
    /// and part 3 is 765 600 · c² — 10 365 600 · c² together. A playlist is counted while
    /// area × c² ≤ 4 194 304, and a counted one adds 12 · c² · area.
    ///
    /// With 200 000 pixels — counted at every c ≤ 4, since 200 000 × 16 = 3 200 000 ≤ 4 194 304 — the
    /// cost at c = 4 is 10 365 600 · 16 + 12 · 16 · 200 000 = 165 849 600 + 38 400 000 =
    /// 204 249 600, just over the 192 MiB, and at c = 3 it is 93 290 400 + 21 600 000 =
    /// 114 890 400, under: composed 3.
    ///
    /// With 100 000 pixels — counted at every c ≤ 6 — the cost at c = 4 is 165 849 600 +
    /// 12 · 16 · 100 000 = 185 049 600, under, so c stays at 4. The same c, admitted with the small
    /// playlist and lowered with the large one.
    func testTheSameCDensityWithASmallAndALargePlaylist() throws {
        let sheet = solid(1000, 1200, (red: 0, green: 0, blue: 0, alpha: 255))
        let pictures = ClassicHDPictures(version: 2, candidates: [
            .monoster: [candidate(density: 8, path: "hd/8x/monoster.png", logicalWidth: 1000,
                                  logicalHeight: 1200, png: Data())],
            .main: [candidate(density: 8, path: "hd/8x/main.png", logicalWidth: 1000,
                              logicalHeight: 1200, png: Data())],
        ])
        let skin = standInSkin(replacing: [.monoster: sheet, .main: sheet], hd: pictures)

        // The screen asks 8, and two 1000 × 1200 sheets are far over the budget there (614 400 000
        // for the pictures alone): the budget brings c down in both cases. The small playlist:
        // 185 049 600 at c = 4, under — so c stops at 4.
        let small = skin.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 100_000)
        XCTAssertEqual(small.composed, 4)
        XCTAssertTrue(small.budgetLimited)

        // The large one: 204 249 600 at c = 4, over by 2 923 008 — so c comes down to 3.
        let large = skin.hdDensity(scale: 8, backing: 1, enabled: true, playlistArea: 200_000)
        XCTAssertEqual(large.composed, 3)
        XCTAssertTrue(large.budgetLimited)
        XCTAssertEqual(large.playlistArea, 200_000)
        XCTAssertNotEqual(large.composed, small.composed)

        // And `prepared` re-checks the same budget, so a caller cannot get past it. The PNGs are
        // empty here, so every candidate fails as "not a PNG" and no sheet gets a picture: the
        // preparation comes back as the skin itself at density 1, with the two choices and their
        // failures. What the re-check decides is the density the pictures would have been made at,
        // and `hdDensity` on the same skin shows it: 4 with the small playlist, 3 with the large one.
        let asked = ClassicHDDensity(asked: 8, composed: 8, budgetLimited: false, playlistArea: 200_000)
        let preparation = try skin.prepared(density: asked)
        XCTAssertEqual(preparation.skin.density, 1, "no sheet got a picture")
        XCTAssertEqual(preparation.choices.count, 2)
        XCTAssertEqual(preparation.choices.map(\.failures.count), [1, 1])
        XCTAssertEqual(preparation.preparedBytes, 0)
        XCTAssertEqual(preparation.density, asked, "the density that was asked travels with the result")

        // The same preparation with the small playlist goes further up: the walk admits 4 there and 3
        // here, so the pictures it would have made are 4000 × 4800 instead of 3000 × 3600. The PNGs are
        // empty in this fixture, so neither gets a picture and both come back at density 1 with two
        // choices each; the two `hdDensity` calls below are what the re-check decides.
        let calm = ClassicHDDensity(asked: 8, composed: 8, budgetLimited: false, playlistArea: 100_000)
        let kept = try skin.prepared(density: calm)
        XCTAssertEqual(kept.skin.density, 1)
        XCTAssertEqual(kept.choices.count, 2)
        XCTAssertEqual(kept.choices.map(\.failures.count), [1, 1])
        XCTAssertEqual(kept.preparedBytes, 0, "the PNGs are empty in this fixture")
        XCTAssertEqual(small.composed, 4)
        XCTAssertEqual(large.composed, 3)
    }

    /// `prepared` re-checks the budget with `density.playlistArea`, so a caller cannot get past it.
    /// What the re-check decides shows in the work budget of part 4: two sheets of A skin pixels,
    /// each with a 2× candidate, need 8 · A · c² bytes of work per candidate (the expanded base and
    /// the resampled intersection). Past 128 MiB the candidate is "too large to prepare" before
    /// anything is read; under it, the candidate is read — and its empty PNG fails as such.
    func testPreparedRefusesToGoPastTheBudget() throws {
        func skin(width: Int, height: Int, sheets: [ClassicSheet]) -> ClassicSkin {
            let sheet = solid(width, height, (red: 0, green: 0, blue: 0, alpha: 255))
            var candidates = [ClassicSheet: [ClassicHDCandidate]]()
            for name in sheets {
                candidates[name] = [candidate(density: 2, path: "hd/2x/\(name).png",
                                              logicalWidth: width, logicalHeight: height, png: Data())]
            }
            return standInSkin(replacing: Dictionary(uniqueKeysWithValues: sheets.map { ($0, sheet) }),
                               hd: ClassicHDPictures(version: 2, candidates: candidates))
        }
        func details(_ skin: ClassicSkin, composed: Int, playlistArea: Int) throws -> [String] {
            let density = ClassicHDDensity(asked: Double(composed), composed: composed,
                                           budgetLimited: false, playlistArea: playlistArea)
            let preparation = try skin.prepared(density: density)
            XCTAssertEqual(preparation.density, density, "the density asked travels with the result")
            XCTAssertEqual(preparation.skin.density, 1, "an empty PNG makes no picture")
            return preparation.choices.flatMap(\.failures).map(\.detail)
        }

        // 600 × 500, A = 300 000. Two sheets at c = 8: 64 · (2 · 4 · 300 000 + 765 600) =
        // 202 598 400, over the 201 326 592 of parts 2 + 3, so the re-check brings c to 7 (155 114 400)
        // and the work there is 117 600 000: read. Without the re-check the work at 8 would be
        // 153 600 000, too large — and that is what one sheet alone gets, since it fits at 8
        // (125 798 400).
        let two = skin(width: 600, height: 500, sheets: [.main, .eqmain])
        let twoDetails = try details(two, composed: 8, playlistArea: 0)
        XCTAssertEqual(twoDetails.count, 2)
        XCTAssertFalse(twoDetails.contains("too large to prepare"), "\(twoDetails)")
        let one = skin(width: 600, height: 500, sheets: [.main])
        XCTAssertEqual(try details(one, composed: 8, playlistArea: 0), ["too large to prepare"])

        // 800 × 500, A = 400 000, asked 7. With no playlist: 49 · 3 965 600 = 194 314 400, under, so
        // c stays at 7 and the work is 156 800 000: too large. With a playlist of 20 000 skin pixels,
        // counted at 7 (20 000 · 49 ≤ 4 194 304): 206 074 400, over, so c comes down to 6, where the
        // work is 115 200 000: read. A playlist of 4 000 000 is past the cap at 7 (it falls back to
        // density 1 and is not counted): c stays at 7, too large again.
        let large = skin(width: 800, height: 500, sheets: [.main, .eqmain])
        XCTAssertEqual(try details(large, composed: 7, playlistArea: 0),
                       ["too large to prepare", "too large to prepare"])
        let lowered = try details(large, composed: 7, playlistArea: 20_000)
        XCTAssertEqual(lowered.count, 2)
        XCTAssertFalse(lowered.contains("too large to prepare"), "\(lowered)")
        XCTAssertEqual(try details(large, composed: 7, playlistArea: 4_000_000),
                       ["too large to prepare", "too large to prepare"])
    }

    /// The same re-check, far enough: a 4000 × 4000 sheet is 16 000 000 pixels, so part 2 at c = 2 is
    /// 4 · 4 · 16 000 000 = 256 000 000 — over the 192 MiB — and at c = 1 it is 64 000 000, under.
    /// The preparation comes back at the skin itself, with no choice.
    func testTheBudgetCheckCanBringAPreparationDownToOne() throws {
        let sheet = solid(4000, 4000, (red: 0, green: 0, blue: 0, alpha: 255))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [
                                   .monoster: [candidate(density: 2, path: "hd/2x/monoster.png",
                                                         logicalWidth: 4000, logicalHeight: 4000,
                                                         png: Data())],
                               ]))
        let density = ClassicHDDensity(asked: 2, composed: 2, budgetLimited: false, playlistArea: 0)

        let preparation = try skin.prepared(density: density)
        XCTAssertEqual(preparation.skin.density, 1, "the skin itself, at density 1")
        XCTAssertTrue(preparation.skin.hdSheets.isEmpty)
        XCTAssertTrue(preparation.choices.isEmpty, "nothing was even looked at")
        XCTAssertEqual(preparation.preparedBytes, 0)
        XCTAssertEqual(preparation.density, density)

        // The same skin through `hdDensity` says the same thing.
        let measured = skin.hdDensity(scale: 2, backing: 1, enabled: true, playlistArea: 0)
        XCTAssertEqual(measured.composed, 1)
        XCTAssertTrue(measured.budgetLimited)
    }

    // MARK: The choice order (A6)

    /// Candidates with density ≥ c in ascending order, then those below c in descending order.
    func testTheChoiceOrder() {
        func at(_ density: Int) -> ClassicHDCandidate {
            candidate(density: density, path: "hd/\(density)x/sheet.png", logicalWidth: 4,
                      logicalHeight: 4, png: Data())
        }
        let candidates = [at(2), at(4), at(8)]

        // c = 6: those at least 6 ascending (8), then those below 6 descending (4, 2).
        XCTAssertEqual(ClassicSkin.choiceOrder(candidates, composed: 6).map(\.density), [8, 4, 2])
        // c = 4: 4 and 8 ascending, then 2.
        XCTAssertEqual(ClassicSkin.choiceOrder(candidates, composed: 4).map(\.density), [4, 8, 2])
        // c = 2: every one, ascending.
        XCTAssertEqual(ClassicSkin.choiceOrder(candidates, composed: 2).map(\.density), [2, 4, 8])
        // c = 8: only 8 is at least 8, then the rest descending.
        XCTAssertEqual(ClassicSkin.choiceOrder(candidates, composed: 8).map(\.density), [8, 4, 2])
        // c = 9: nothing is at least 9, so every one descending.
        XCTAssertEqual(ClassicSkin.choiceOrder(candidates, composed: 9).map(\.density), [8, 4, 2])
        // The two halves are never mixed, and an equal density keeps the input's order.
        let tied = [at(4), at(2), at(4)]
        XCTAssertEqual(ClassicSkin.choiceOrder(tied, composed: 4).map(\.density), [4, 4, 2])
        // Nothing to choose.
        XCTAssertTrue(ClassicSkin.choiceOrder([], composed: 4).isEmpty)
    }

    // MARK: The work budget (A6, part 4)

    /// Part 4 reserves 4 · c² · (w · h + iw · ih) before anything is read; a candidate whose
    /// reservation is over 128 MiB is skipped with "too large to prepare" and never read.
    ///
    /// A 2048 × 2048 sheet at c = 4: the expanded base alone is 4 · 16 · 2048 · 2048 = 268 435 456
    /// bytes, over the 134 217 728 of part 4 — so a candidate with no bytes at all still answers
    /// this way, which is what proves it was not read.
    func testTheWorkBudgetSkipsACandidateThatDoesNotFit() throws {
        let sheet = solid(2048, 2048, (red: 0, green: 0, blue: 0, alpha: 255))
        let picture = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 2048,
                                logicalHeight: 2048, png: Data(), lying: (width: 8192, height: 8192))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)

        let preparation = try skin.prepared(density: density)
        // No sheet got a picture: the skin itself at density 1, with the choice and its failure.
        XCTAssertEqual(preparation.skin.density, 1)
        XCTAssertTrue(preparation.skin.hdSheets.isEmpty)
        XCTAssertEqual(preparation.preparedBytes, 0)
        XCTAssertEqual(preparation.choices.count, 1)
        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.sheet, .monoster)
        XCTAssertNil(choice.used)
        XCTAssertEqual(choice.failures.count, 1)
        XCTAssertEqual(choice.failures[0].path, "hd/4x/monoster.png")
        XCTAssertEqual(choice.failures[0].density, 4)
        XCTAssertEqual(choice.failures[0].detail, "too large to prepare")
        XCTAssertEqual(choice.failures[0].shownDetail, "too large to prepare",
                       "the key is not in the catalogues yet, so L answers the key itself")
    }

    /// The minimal cost of decoding, from the IHDR alone — the inflated size plus one, the decoded
    /// size, and the stride the inflated size still misses — over the budget left skips the
    /// candidate before it is read.
    ///
    /// A 300 × 300 sheet at c = 8 reserves 4 · 64 · (90 000 + 90 000) = 46 080 000, leaving
    /// 134 217 728 − 46 080 000 = 88 137 728. A candidate whose IHDR asks for 2000 × 2000 has a
    /// minimal cost of 16 002 000 + 1 + 16 000 000 + (8001 − 1) = 32 010 001, under; one asking for
    /// 4000 × 4000 has 64 004 000 + 1 + 64 000 000 + (16 001 − 1) = 128 020 001, over.
    func testAMinimalCostOverTheBudgetLeftSkipsTheCandidate() throws {
        let sheet = solid(300, 300, (red: 0, green: 0, blue: 0, alpha: 255))
        // No bytes at all: if the candidate were read, this would fail as "not a PNG", not as
        // "too large to prepare".
        let picture = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 1000,
                                logicalHeight: 1000, png: Data(), lying: (width: 4000, height: 4000))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))
        let density = ClassicHDDensity(asked: 8, composed: 8, budgetLimited: false, playlistArea: 0)

        let preparation = try skin.prepared(density: density)
        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.failures.map(\.detail), ["too large to prepare"])
        XCTAssertNil(choice.used)

        // The same sheet and the same candidate at half the size: 32 010 000 is under the
        // 88 137 728 left, so this one is read — and fails as "not a PNG", which is the proof.
        let small = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 1000,
                              logicalHeight: 1000, png: Data(), lying: (width: 2000, height: 2000))
        let other = standInSkin(replacing: [.monoster: sheet],
                                hd: ClassicHDPictures(version: 2, candidates: [.monoster: [small]]))
        let read = try other.prepared(density: density)
        let readChoice = try XCTUnwrap(read.choices.first)
        XCTAssertEqual(readChoice.failures.map(\.detail), ["\(ClassicPNGError.notAPNG)"])
    }

    /// The work budget counts the intersection of the candidate's logical rectangle with the sheet,
    /// not the whole logical rectangle: a 2× candidate of a 2048 × 300 EQMAIN cut by `withStandIns()`
    /// to 275 × 315 is prepared at 8, resampling only the intersection.
    ///
    ///   the intersection is min(2048, 275) × min(300, 315) = 275 × 300;
    ///   the reservation is 4 · 64 · (275 · 315 + 275 · 300) = 4 · 64 · 169 125 = 43 296 000, under
    ///     the 134 217 728 of part 4, leaving 90 921 728;
    ///   the whole logical rectangle would have reserved 4 · 64 · (86 625 + 614 400) = 179 462 400,
    ///     over — so counting the intersection is what admits this candidate at all;
    ///   the minimal cost of its 4096 × 600 header is 600 · 16 385 + 1 + 9 830 400 + 16 385 − 1 =
    ///     9 831 000 + 1 + 9 830 400 + 16 384 = 19 677 785, under the 90 921 728 left.
    func testTheWorkBudgetCountsTheIntersectionOnly() throws {
        // The sheet: 2048 × 300, too short for the EQMAIN sprites (EQ_PREAMP_LINE reaches
        // y + height = 315), so `withStandIns()` completes it to the standard 275 × 315 with the
        // skin's own sheet over its top-left.
        let eqmain = solid(2048, 300, (red: 40, green: 44, blue: 52, alpha: 255))
        let picture = candidate(density: 2, path: "hd/2x/eqmain.png", logicalWidth: 2048,
                                logicalHeight: 300, png: blankPNG(width: 4096, height: 600))
        let bare = standInSkin(replacing: [.eqmain: eqmain],
                               hd: ClassicHDPictures(version: 2, candidates: [.eqmain: [picture]]))
        let skin = bare.withStandIns()

        // The sheet is cut to the stand-in's size, and the candidate is kept as it was.
        XCTAssertEqual(skin.sheets[.eqmain]?.width, 275)
        XCTAssertEqual(skin.sheets[.eqmain]?.height, 315)
        XCTAssertEqual(skin.hd?.candidates[.eqmain]?.first?.logicalWidth, 2048)
        XCTAssertEqual(skin.hd?.candidates[.eqmain]?.first?.logicalHeight, 300)

        let density = ClassicHDDensity(asked: 8, composed: 8, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.used?.density, 2, "the 2× candidate is the only one, and it fits")
        XCTAssertTrue(choice.failures.isEmpty)

        let sheet = try XCTUnwrap(skin.sheets[.eqmain])
        let bmp = try XCTUnwrap(preparation.skin.hdSheets[.eqmain])
        // Always the sheet at c, whatever the candidate's own density.
        XCTAssertEqual(bmp.width, 275 * 8)
        XCTAssertEqual(bmp.height, 315 * 8)
        // The PNG is transparent black everywhere, so a transparent picture pixel leaves the BMP
        // alone: the whole picture is the expanded BMP, rows 2400 … 2519 (the last 15 of the sheet,
        // which the intersection does not reach) included.
        XCTAssertEqual(bmp, expanded(sheet, by: 8))
        // The bytes: Σ over hdSheets of 4 · width · height = 4 · 2200 · 2520 = 22 176 000.
        XCTAssertEqual(preparation.preparedBytes, 4 * 2200 * 2520)
    }

    // MARK: The resampling (A6)

    /// r == c is a copy: at one density the picture and the output hold the same pixels, so output
    /// pixel (tx, ty) is the source pixel the crop starts at plus (tx, ty) — no averaging, and no
    /// repeating of one row or one block.
    func testResampleAtTheSameDensityIsACopy() throws {
        // 12 × 8 at r = 4: three source pixels across and two down, so a crop can start away from the
        // corner and still hold whole pixels. The crop (1, 1, 2, 1) covers source columns 4 … 11 and
        // rows 4 … 7, so the output is 8 × 4 and every pixel is copied, not averaged.
        let source = painted(12, 8) { x, y in
            (red: UInt8(x * 20), green: UInt8(y * 30), blue: UInt8((x + y) * 10), alpha: 255)
        }
        let crop = ClassicRect(x: 1, y: 1, width: 2, height: 1)
        let out = try ClassicHD.resample(source, from: 4, to: 4, crop: crop)
        XCTAssertEqual(out.width, 8)
        XCTAssertEqual(out.height, 4)
        for ty in 0 ..< out.height {
            for tx in 0 ..< out.width {
                let x = 4 + tx
                let y = 4 + ty
                let at = 4 * (ty * out.width + tx)
                let from = 4 * (y * source.width + x)
                XCTAssertEqual(Array(out.pixels[at ..< at + 4]),
                               Array(source.pixels[from ..< from + 4]),
                               "at (\(tx), \(ty))")
            }
        }
        // One example, by hand: (0, 0) is source (4, 4) → red 80, green 120, blue 80; (7, 3) is
        // source (11, 7) → red 220, green 210, blue 180. A copy that averaged a 4 × 4 block, or that
        // repeated one row, would give something else here.
        XCTAssertEqual(Array(out.pixels[0 ..< 4]), [80, 120, 80, 255])
        XCTAssertEqual(Array(out.pixels[4 * (3 * 8 + 7) ..< 4 * (3 * 8 + 7) + 4]), [220, 210, 180, 255])
        XCTAssertEqual(out.pixels[4 * 8], source.pixels[4 * (5 * 12 + 4)],
                       "output row 1 is source row 5, not a repeat of source row 4")

        // The whole picture at r = c = 2 and at r = c = 4: the identity on every pixel.
        let whole2 = try ClassicHD.resample(source, from: 2, to: 2,
                                            crop: ClassicRect(x: 0, y: 0, width: 6, height: 4))
        XCTAssertEqual(whole2.width, 12)
        XCTAssertEqual(whole2.height, 8)
        XCTAssertEqual(whole2.pixels, source.pixels, "2 → 2 over the whole picture")
        let whole4 = try ClassicHD.resample(source, from: 4, to: 4,
                                            crop: ClassicRect(x: 0, y: 0, width: 3, height: 2))
        XCTAssertEqual(whole4.pixels, source.pixels, "4 → 4 over the whole picture")
    }

    /// A crop that starts away from the picture's corner reads that part of the picture, on both
    /// axes: the crop is in skin pixels, so it covers crop.width × r source pixels, and the
    /// footprints are measured from the crop's own edges.
    func testAResampleCropStartsWhereTheCropSays() throws {
        // 32 × 32 at r = 8: four source pixels across and down, so a crop can start away from the
        // corner. The crop (2, 1, 2, 2) covers source columns 16 … 31 and rows 8 … 23.
        let source = painted(32, 32) { x, y in
            (red: UInt8(x * 8), green: UInt8(y * 8), blue: 0, alpha: 255)
        }
        let crop = ClassicRect(x: 2, y: 1, width: 2, height: 2)
        let out = try ClassicHD.resample(source, from: 8, to: 4, crop: crop)
        // Two source pixels across at c = 4: eight output pixels, each the average of a 2 × 2 block.
        XCTAssertEqual(out.width, 8)
        XCTAssertEqual(out.height, 8)
        for ty in 0 ..< 8 {
            for tx in 0 ..< 8 {
                let x0 = 16 + 2 * tx
                let y0 = 8 + 2 * ty
                // The sums in Int: four bytes overflow a byte.
                let block = [(x0, y0), (x0 + 1, y0), (x0, y0 + 1), (x0 + 1, y0 + 1)].map { source.pixel(x: $0.0, y: $0.1)! }
                let red = (block.reduce(0) { $0 + Int($1.red) } + 2) / 4
                let green = (block.reduce(0) { $0 + Int($1.green) } + 2) / 4
                let at = 4 * (ty * out.width + tx)
                XCTAssertEqual(Int(out.pixels[at]), red, "red at (\(tx), \(ty))")
                XCTAssertEqual(Int(out.pixels[at + 1]), green, "green at (\(tx), \(ty))")
                XCTAssertEqual(out.pixels[at + 2], 0)
                XCTAssertEqual(out.pixels[at + 3], 255)
            }
        }
        // By hand for (0, 0): source columns 16 and 17, rows 8 and 9 → reds 128, 136, 128, 136 →
        // (128 + 136 + 128 + 136 + 2) / 4 = 132; greens 64, 64, 72, 72 → (64 + 64 + 72 + 72 + 2)/4 = 68.
        XCTAssertEqual(Array(out.pixels[0 ..< 4]), [132, 68, 0, 255])
        // The same picture, the same crop, through the reference: the two agree.
        XCTAssertEqual(out, referenceResample(source, from: 8, to: 4, crop: crop))
    }

    /// 8 → 4: every output pixel is the average of a 2 × 2 block, each weight 4 of the 16.
    func testEightToFourIsABox() throws {
        // 8 × 8 at r = 8: one source pixel per 8 × 8 block, so the whole picture is in it.
        let source = painted(8, 8) { x, y in
            (red: UInt8(x * 32), green: UInt8(y * 30), blue: 7, alpha: 255)
        }
        let out = try ClassicHD.resample(source, from: 8, to: 4,
                                         crop: ClassicRect(x: 0, y: 0, width: 8, height: 8))
        XCTAssertEqual(out.width, 4)
        XCTAssertEqual(out.height, 4)
        // Output (tx, ty) covers source columns 2tx and 2tx + 1, rows 2ty and 2ty + 1 — each of the
        // four weight 4 of the 16, so the average is the plain mean of the four, half-up.
        for ty in 0 ..< 4 {
            for tx in 0 ..< 4 {
                // The sums in Int: four bytes overflow a byte.
                let block = [(2 * tx, 2 * ty), (2 * tx + 1, 2 * ty), (2 * tx, 2 * ty + 1), (2 * tx + 1, 2 * ty + 1)]
                    .map { source.pixel(x: $0.0, y: $0.1)! }
                let red = UInt8((block.reduce(0) { $0 + Int($1.red) } + 2) / 4)
                let green = UInt8((block.reduce(0) { $0 + Int($1.green) } + 2) / 4)
                let at = 4 * (ty * 4 + tx)
                XCTAssertEqual(out.pixels[at], red, "red at (\(tx), \(ty))")
                XCTAssertEqual(out.pixels[at + 1], green, "green at (\(tx), \(ty))")
                XCTAssertEqual(out.pixels[at + 2], 7)
                XCTAssertEqual(out.pixels[at + 3], 255)
            }
        }
        // By hand: (0, 0) covers source (0, 0) = (0, 0, 7), (32, 0, 7), (0, 30, 7), (32, 30, 7) →
        // red (0 + 32 + 0 + 32 + 2) / 4 = 16, green (0 + 0 + 30 + 30 + 2) / 4 = 15.
        XCTAssertEqual(Array(out.pixels[0 ..< 4]), [16, 15, 7, 255])
        // And (3, 3) covers source columns 6, 7 and rows 6, 7 → reds 192, 224, 192, 224 → 208;
        // greens 180, 180, 210, 210 → 195.
        XCTAssertEqual(Array(out.pixels[4 * (3 * 4 + 3) ..< 4 * (3 * 4 + 3) + 4]), [208, 195, 7, 255])
        // The same through the independent reference.
        XCTAssertEqual(out, referenceResample(source, from: 8, to: 4,
                                              crop: ClassicRect(x: 0, y: 0, width: 8, height: 8)))
    }

    /// 4 → 8: nearest — the footprint of an output pixel is narrower than a source pixel, so it takes
    /// the colour of the pixel it falls in unaveraged. Output pixel (tx, ty) is source pixel
    /// (tx · r / c, ty · r / c) = (tx / 2, ty / 2): every source pixel duplicated 2 × 2, and the
    /// premultiplication leaves a half-transparent pixel exactly as it was — no dark fringe, no alpha
    /// drift.
    func testFourToEightIsNearest() throws {
        // 8 × 8 at r = 4: two source pixels across and down.
        let source = painted(8, 8) { x, y in
            (red: UInt8(10 + x * 30), green: UInt8(20 + y * 30), blue: 30, alpha: 128)
        }
        let out = try ClassicHD.resample(source, from: 4, to: 8,
                                         crop: ClassicRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertEqual(out.width, 16)
        XCTAssertEqual(out.height, 16)
        for ty in 0 ..< 16 {
            for tx in 0 ..< 16 {
                let from = 4 * ((ty / 2) * source.width + tx / 2)
                let at = 4 * (ty * out.width + tx)
                XCTAssertEqual(Array(out.pixels[at ..< at + 4]),
                               Array(source.pixels[from ..< from + 4]),
                               "at (\(tx), \(ty))")
            }
        }
        // By hand: (0, 0) and (1, 0) are source (0, 0) → (10, 20, 30, 128); (2, 0) is source (1, 0)
        // → (40, 20, 30, 128); (0, 2) is source (0, 1) → (10, 50, 30, 128). The weight of each is
        // 16 of the 16, so α stays 128 — (128 · 16 + 8) / 16 = 128.
        XCTAssertEqual(Array(out.pixels[0 ..< 4]), [10, 20, 30, 128])
        XCTAssertEqual(Array(out.pixels[4 * 2 ..< 4 * 2 + 4]), [40, 20, 30, 128])
        XCTAssertEqual(Array(out.pixels[4 * (2 * 16) ..< 4 * (2 * 16) + 4]), [10, 50, 30, 128])
    }

    /// A crop that holds no whole source pixel of the picture makes no picture. The crop is in skin
    /// pixels, so at r = 8 an 8 × 8 source holds exactly one source pixel and column 1 is past it.
    func testAnEmptyCropThrows() throws {
        let source = solid(8, 8, (red: 0, green: 0, blue: 0, alpha: 255))
        XCTAssertThrowsError(try ClassicHD.resample(source, from: 8, to: 4,
                                                    crop: ClassicRect(x: 1, y: 0, width: 4, height: 4))) {
            XCTAssertEqual($0 as? ClassicHDPictureError, .emptyCrop)
        }
        XCTAssertThrowsError(try ClassicHD.resample(source, from: 8, to: 4,
                                                    crop: ClassicRect(x: 0, y: 0, width: 0,
                                                                       height: 4))) {
            XCTAssertEqual($0 as? ClassicHDPictureError, .emptyCrop)
        }
        // A crop that reaches past the picture is cut to it.
        let cut = try ClassicHD.resample(source, from: 8, to: 4,
                                         crop: ClassicRect(x: 0, y: 0, width: 64, height: 64))
        XCTAssertEqual(cut.width, 4)
        XCTAssertEqual(cut.height, 4)
        // A negative origin: only the part inside the picture, measured from the origin itself.
        let wide = solid(8, 8, (red: 0, green: 0, blue: 0, alpha: 255))
        let inside = try ClassicHD.resample(wide, from: 2, to: 4,
                                            crop: ClassicRect(x: -1, y: 0, width: 2, height: 1))
        XCTAssertEqual(inside.width, 4)
        XCTAssertEqual(inside.height, 4)
        XCTAssertThrowsError(try ClassicHD.resample(wide, from: 2, to: 4,
                                                    crop: ClassicRect(x: -1, y: 0, width: 1, height: 1))) {
            XCTAssertEqual($0 as? ClassicHDPictureError, .emptyCrop)
        }
        // Extreme rectangles: no overflow, no trap.
        let all = try ClassicHD.resample(wide, from: 2, to: 4,
                                         crop: ClassicRect(x: -5, y: -5, width: Int.max, height: Int.max))
        XCTAssertEqual(all.width, 16)
        XCTAssertEqual(all.height, 16)
        for crop in [ClassicRect(x: Int.max, y: 0, width: Int.max, height: 1),
                     ClassicRect(x: Int.min, y: 0, width: Int.max, height: 1),
                     ClassicRect(x: 0, y: Int.min, width: 1, height: Int.min)] {
            XCTAssertThrowsError(try ClassicHD.resample(wide, from: 2, to: 4, crop: crop)) {
                XCTAssertEqual($0 as? ClassicHDPictureError, .emptyCrop)
            }
        }
    }

    /// The pictures the reference is run over: diagonals, circles, anti-aliased text-like strokes
    /// and alternating colour cells, each small enough that the reference — which walks the whole
    /// crop for every target pixel — stays quick. Every transparent pixel is transparent *black*,
    /// so that the r == c copy and the averaged path agree on it too.
    private func resamplePictures() -> [(name: String, bitmap: ClassicBitmap)] {
        var pictures = [(name: String, bitmap: ClassicBitmap)]()

        // A diagonal: one pixel of each row, moving right, plus its mirror.
        pictures.append(("diagonals", painted(16, 16) { x, y in
            (x == y || x == 15 - y) ? (red: 240, green: 60, blue: 20, alpha: 255)
                                    : (red: 10, green: 12, blue: 14, alpha: 255)
        }))

        // A circle: the pixels within a radius of the centre, with a half-transparent rim.
        pictures.append(("circle", painted(16, 16) { x, y in
            let dx = Double(x) - 7.5
            let dy = Double(y) - 7.5
            let distance = (dx * dx + dy * dy).squareRoot()
            if distance <= 4.5 { return (red: 200, green: 210, blue: 220, alpha: 255) }
            if distance <= 6.5 { return (red: 200, green: 210, blue: 220, alpha: 128) }
            return (red: 0, green: 0, blue: 0, alpha: 0)
        }))

        // Anti-aliased strokes: a "text-like" grid of bars whose edges fall between the pixels, so
        // every footprint of a 4 → 3 or 8 → 5 mixes several weights and several alphas.
        pictures.append(("strokes", painted(16, 16) { x, y in
            let bar = (x / 4) % 2 == 0
            let row = (y / 3) % 2 == 0
            if !bar { return (red: 235, green: 235, blue: 235, alpha: 255) }
            return row ? (red: 12, green: 200, blue: 90, alpha: 200)
                       : (red: 12, green: 200, blue: 90, alpha: 90)
        }))

        // Alternating colour cells: 2 × 2 blocks of four colours, so a footprint that straddles a
        // boundary mixes them and one that does not keeps a single colour.
        pictures.append(("cells", painted(16, 16) { x, y in
            switch (x / 2) % 2 {
            case 0:
                return (y / 2) % 2 == 0 ? (red: 255, green: 0, blue: 0, alpha: 255)
                                        : (red: 0, green: 255, blue: 0, alpha: 255)
            default:
                return (y / 2) % 2 == 0 ? (red: 0, green: 0, blue: 255, alpha: 255)
                                        : (red: 255, green: 255, blue: 0, alpha: 255)
            }
        }))

        // A half-transparent edge: four rows of white at alpha 128 over twelve rows of transparent
        // black, so a footprint that straddles the boundary mixes a faint white with nothing at all.
        pictures.append(("edge", painted(16, 16) { _, y in
            y < 4 ? (red: 255, green: 255, blue: 255, alpha: 128)
                  : (red: 0, green: 0, blue: 0, alpha: 0)
        }))
        return pictures
    }

    /// For 4 → 3, 8 → 6, 8 → 5, 8 → 7, 4 → 6 and 2 → 3 the code equals an independent reference of
    /// global area resampling, written from the textbook definition alone. Every picture is square
    /// and 8 divides its side, so every pair runs over every picture.
    func testResamplingEqualsTheIndependentReference() throws {
        let pairs: [(from: Int, to: Int)] = [(4, 3), (8, 6), (8, 5), (8, 7), (4, 6), (2, 3)]
        for picture in resamplePictures() {
            for pair in pairs {
                let whole = ClassicRect(x: 0, y: 0, width: picture.bitmap.width,
                                        height: picture.bitmap.height)
                let mine = try ClassicHD.resample(picture.bitmap, from: pair.from, to: pair.to,
                                                  crop: whole)
                let theirs = referenceResample(picture.bitmap, from: pair.from, to: pair.to,
                                               crop: whole)
                XCTAssertEqual(mine.width, theirs.width, "\(picture.name) \(pair)")
                XCTAssertEqual(mine.height, theirs.height, "\(picture.name) \(pair)")
                XCTAssertEqual(mine.pixels, theirs.pixels,
                               "\(picture.name) at \(pair.from) → \(pair.to) differs")
            }
        }
    }

    /// No output pixel of a cell takes colour from another cell: a footprint always lies inside its
    /// own cell's r × r source pixels, so when every cell is one colour, every output pixel of a cell
    /// is that colour exactly — premultiplied, whatever its neighbours are, and whether r and c divide
    /// each other or not.
    func testNoOutputPixelOfACellTakesColourFromAnotherCell() throws {
        // 3 × 2 cells: opaque, half-transparent, transparent (black, the only transparent colour a
        // premultiplied average gives back) and strong contrasts side by side.
        let cells: [(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)] = [
            (255, 255, 255, 255), (240, 60, 20, 128), (0, 0, 0, 0),
            (10, 200, 90, 1), (0, 0, 255, 255), (255, 255, 255, 128),
        ]
        let pairs: [(from: Int, to: Int)] = [(8, 4), (8, 2), (4, 2), (8, 3), (3, 8), (5, 2), (2, 7),
                                             (7, 7), (6, 4)]
        for pair in pairs {
            let r = pair.from
            let source = painted(3 * r, 2 * r) { x, y in cells[(y / r) * 3 + x / r] }
            let out = try ClassicHD.resample(source, from: r, to: pair.to,
                                             crop: ClassicRect(x: 0, y: 0, width: 3, height: 2))
            XCTAssertEqual(out.width, 3 * pair.to)
            XCTAssertEqual(out.height, 2 * pair.to)
            var wrong = 0
            for ty in 0 ..< out.height {
                for tx in 0 ..< out.width {
                    let cell = cells[(ty / pair.to) * 3 + tx / pair.to]
                    let at = 4 * (ty * out.width + tx)
                    if Array(out.pixels[at ..< at + 4]) != [cell.red, cell.green, cell.blue, cell.alpha] {
                        wrong += 1
                    }
                }
            }
            XCTAssertEqual(wrong, 0, "\(r) → \(pair.to): pixels that took another cell's colour")
        }
    }

    /// A premultiplied average of a half-transparent edge has no dark fringe: the colour of a
    /// footprint is Σw·colour·α / Σw·α, never Σw·colour / Σw, so a white pixel at half alpha beside a
    /// transparent one stays white and does not go grey.
    func testAPremultipliedHalfTransparentEdgeHasNoDarkFringe() throws {
        // The edge: four rows of white at alpha 128, then twelve rows of transparent black. The
        // boundary sits at unit 4c = 12 of the picture, which is not a multiple of r = 8, so the
        // footprint of output row 1 straddles it — that is the footprint a dark fringe would come
        // from. (A boundary that lands on a footprint edge mixes nothing: with W white rows the pair
        // mixes only when r does not divide c·W, and 8 divides 3·8.)
        let source = painted(16, 16) { _, y in
            y < 4 ? (red: 255, green: 255, blue: 255, alpha: 128)
                  : (red: 0, green: 0, blue: 0, alpha: 0)
        }

        // 8 → 3: the picture is 2 × 2 source pixels of 8 × 8, the output 6 × 6. Output row 1 covers
        // units 8 … 16, so source row 2 covers 1 of them, row 3 covers 3, row 4 covers 3 and row 5
        // covers 1 — the white (rows 0 … 3) covers 4 of the 8 and the transparent covers the other 4.
        let out = try ClassicHD.resample(source, from: 8, to: 3,
                                         crop: ClassicRect(x: 0, y: 0, width: 16, height: 16))
        XCTAssertEqual(out.width, 6)
        XCTAssertEqual(out.height, 6)
        // By hand for the straddling row: Σw = r · r = 64 over the 8 × 8 footprint, the white covers
        // 4 × 8 = 32 of them, so Σw·α = 128 × 32 = 4096 and α = (4096 + 32) / 64 = 64. The colour is
        // (255 × 128 × 32) / 4096 = 255 — white at a quarter of the alpha. Averaging the colour
        // without the alpha would have given 255 × 32 / 64 = 127: a grey fringe under a faint white.
        for tx in 0 ..< out.width {
            let at = 4 * (out.width + tx)
            XCTAssertEqual(Array(out.pixels[at ..< at + 4]), [255, 255, 255, 64],
                           "the straddling row at column \(tx)")
        }
        // Output row 0 covers source rows 0 … 2.67, all white: α = (128 × 64 + 32) / 64 = 128.
        for tx in 0 ..< out.width {
            let at = 4 * tx
            XCTAssertEqual(Array(out.pixels[at ..< at + 4]), [255, 255, 255, 128],
                           "the white row at column \(tx)")
        }
        // Output rows 2 … 5 are entirely transparent: α = 0 and the colour is 0, not a dark grey.
        for ty in 2 ..< out.height {
            for tx in 0 ..< out.width {
                let at = 4 * (ty * out.width + tx)
                XCTAssertEqual(Array(out.pixels[at ..< at + 4]), [0, 0, 0, 0],
                               "row \(ty), column \(tx)")
            }
        }
    }

    // MARK: The expansion (A6)

    /// Nearest: every pixel of the base a c × c square, the row built once and copied.
    func testExpansionIsNearest() throws {
        let base = painted(3, 2) { x, y in
            (red: UInt8(10 + x * 50), green: UInt8(20 + y * 70), blue: 30, alpha: 128)
        }
        for c in [1, 2, 3, 4, 8] {
            let out = try ClassicHD.expand(base, by: c)
            XCTAssertEqual(out.width, 3 * c)
            XCTAssertEqual(out.height, 2 * c)
            XCTAssertEqual(out, expanded(base, by: c), "at c = \(c)")
        }
        // An empty base has nothing to expand.
        let empty = ClassicBitmap(width: 0, height: 0, pixels: [])
        XCTAssertThrowsError(try ClassicHD.expand(empty, by: 2)) { error in
            XCTAssertEqual(error as? ClassicHDPictureError, .emptyCrop)
        }
    }

    // MARK: The preparation (A6)

    /// A skin with one candidate on a MONOSTER sheet (58 × 24, its standard size, so
    /// `withStandIns()` leaves it alone), its picture made of `pixels` at `density`.
    private func monosterSkin(pixels: [UInt8], density: Int) -> ClassicSkin {
        let width = 58 * density
        let height = 24 * density
        let picture = candidate(density: density, path: "hd/\(density)x/monoster.png",
                                logicalWidth: 58, logicalHeight: 24,
                                png: png(width: width, height: height, pixels: pixels))
        return standInSkin(hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))
    }

    /// A transparent HD pixel shows the BMP; an opaque one wins over it.
    func testTransparentHDPixelsShowTheBMPAndOpaqueOnesWin() throws {
        let bmp = ClassicStandIn.sheet(.monoster)
        XCTAssertEqual(bmp.width, 58)
        XCTAssertEqual(bmp.height, 24)

        // A picture whose bottom-right 2 × 2 is an opaque red and whose other pixels are transparent
        // black, at 4× — so 232 × 96.
        var pixels = [UInt8](repeating: 0, count: 4 * 58 * 4 * 24 * 4)
        func paint(_ x: Int, _ y: Int, _ colour: (UInt8, UInt8, UInt8, UInt8)) {
            let at = 4 * (y * 58 * 4 + x)
            pixels[at] = colour.0
            pixels[at + 1] = colour.1
            pixels[at + 2] = colour.2
            pixels[at + 3] = colour.3
        }
        for y in 22 * 4 ..< 24 * 4 {
            for x in 56 * 4 ..< 58 * 4 {
                paint(x, y, (255, 0, 0, 255))
            }
        }
        let skin = monosterSkin(pixels: pixels, density: 4)
        let density = ClassicHDDensity(asked: 2, composed: 2, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let picture = try XCTUnwrap(preparation.skin.hdSheets[.monoster])
        XCTAssertEqual(picture.width, 116)
        XCTAssertEqual(picture.height, 48)

        // The whole expected picture: the BMP expanded, with the red 2 × 2 of the source over it.
        var expected = expanded(bmp, by: 2).pixels
        for (x, y) in [(56, 22), (57, 22), (56, 23), (57, 23)] {
            for dy in 0 ..< 2 {
                for dx in 0 ..< 2 {
                    let at = 4 * ((y * 2 + dy) * 116 + x * 2 + dx)
                    expected[at] = 255
                    expected[at + 1] = 0
                    expected[at + 2] = 0
                    expected[at + 3] = 255
                }
            }
        }
        XCTAssertEqual(picture.pixels, expected)
        // The bytes: 4 · 116 · 48 = 22 272.
        XCTAssertEqual(preparation.preparedBytes, 4 * 116 * 48)
        XCTAssertEqual(preparation.skin.density, 2)
        XCTAssertEqual(preparation.choices.first?.used?.density, 4,
                       "the picture came from the 4× candidate")
    }

    /// A 32-bit BMP that carries alpha keeps its transparency under transparent HD pixels, and never
    /// opens a hole the BMP did not have.
    func testAThirtyTwoBitBMPKeepsItsTransparency() throws {
        // A 58 × 24 sheet at its standard size: the left half fully transparent, the right half
        // opaque white.
        var bmpPixels = [UInt8](repeating: 0, count: 4 * 58 * 24)
        for y in 0 ..< 24 {
            for x in 29 ..< 58 {
                let at = 4 * (y * 58 + x)
                bmpPixels[at] = 255      // red
                bmpPixels[at + 1] = 255  // green
                bmpPixels[at + 2] = 255  // blue
                bmpPixels[at + 3] = 255  // alpha
            }
        }
        let data = bmp32(58, 24, bmpPixels)
        let decoded = try ClassicBitmap(bmp: data)
        XCTAssertEqual(decoded.width, 58)
        XCTAssertEqual(decoded.height, 24)
        XCTAssertEqual(decoded.pixel(x: 0, y: 0)?.alpha, 0, "the left half is transparent")
        XCTAssertEqual(decoded.pixel(x: 57, y: 23)?.alpha, 255)
        XCTAssertEqual(decoded.pixel(x: 57, y: 23)?.red, 255)
        XCTAssertEqual(decoded.pixel(x: 28, y: 12)?.alpha, 0)
        XCTAssertEqual(decoded.pixel(x: 29, y: 12)?.alpha, 255)

        // A fully transparent HD picture over it, at 2×.
        let skin = standInSkin(replacing: [.monoster: decoded],
                               hd: ClassicHDPictures(version: 2, candidates: [
                                   .monoster: [candidate(density: 2, path: "hd/2x/monoster.png",
                                                         logicalWidth: 58, logicalHeight: 24,
                                                         png: blankPNG(width: 116, height: 48))],
                               ]))
        let density = ClassicHDDensity(asked: 2, composed: 2, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let picture = try XCTUnwrap(preparation.skin.hdSheets[.monoster])
        XCTAssertEqual(picture.width, 116)
        XCTAssertEqual(picture.height, 48)
        // Every pixel is the BMP's, transparency included: a transparent HD pixel leaves it alone.
        XCTAssertEqual(picture, expanded(decoded, by: 2))
    }

    /// A completed sheet keeps its HD picture at the top-left: PLAYPAUS at 42 × 9 is too short for
    /// its sprites (MAIN_WORKING_INDICATOR reaches x + width = 48), so the stand-in completes it to
    /// 48 × 9, and the candidate — 42 × 9 at 4× — covers the top-left 42 columns of it.
    func testACompletedSheetKeepsItsHDPictureAtTheTopLeft() throws {
        let playpaus = solid(42, 9, (red: 10, green: 14, blue: 14, alpha: 255))
        var green = [UInt8]()
        for _ in 0 ..< 42 * 4 * 9 * 4 { green.append(contentsOf: [0, 200, 0, 255]) }
        let picture = candidate(density: 4, path: "hd/4x/playpaus.png", logicalWidth: 42,
                                logicalHeight: 9, png: png(width: 168, height: 36, pixels: green))
        let bare = standInSkin(replacing: [.playpaus: playpaus],
                               hd: ClassicHDPictures(version: 2, candidates: [.playpaus: [picture]]))
        let skin = bare.withStandIns()

        // Completed to the standard size, the candidate kept.
        XCTAssertEqual(skin.sheets[.playpaus]?.width, 48)
        XCTAssertEqual(skin.sheets[.playpaus]?.height, 9)
        XCTAssertEqual(skin.hd?.candidates[.playpaus]?.count, 1)

        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let sheet = try XCTUnwrap(skin.sheets[.playpaus])
        let bmp = try XCTUnwrap(preparation.skin.hdSheets[.playpaus])
        // Always the completed sheet at c, not the candidate's own rectangle.
        XCTAssertEqual(bmp.width, 48 * 4)
        XCTAssertEqual(bmp.height, 9 * 4)

        // The resampled picture reaches 42 × 9 at 4×, so the first 168 columns are the HD colour and
        // the last 24 are the stand-in's own.
        var expected = expanded(sheet, by: 4).pixels
        for y in 0 ..< 9 * 4 {
            for x in 0 ..< 42 * 4 {
                let at = 4 * (y * bmp.width + x)
                expected[at] = 0
                expected[at + 1] = 200
                expected[at + 2] = 0
                expected[at + 3] = 255
            }
        }
        XCTAssertEqual(bmp.pixels, expected)
        // And the part the candidate does not reach really is the stand-in's.
        for y in [0, 4 * 8, 4 * 8 + 3] {
            for x in [42 * 4, 48 * 4 - 1] {
                let at = 4 * (y * bmp.width + x)
                let source = 4 * ((y / 4) * sheet.width + x / 4)
                XCTAssertEqual(Array(bmp.pixels[at ..< at + 4]),
                               Array(sheet.pixels[source ..< source + 4]),
                               "(\(x), \(y)) is the stand-in's own")
            }
        }
    }

    /// A sheet too short in one dimension and too wide in the other: PLAYPAUS at 20 × 30 is narrower
    /// than the 48 the sprites need and taller than the 9 they fit, so the completed sheet is 48 × 9
    /// and the candidate's 20 × 30 is cut to the 20 × 9 the sheet holds.
    func testASheetTooShortInOneDimensionAndTooWideInOther() throws {
        let sheet = solid(20, 30, (red: 20, green: 20, blue: 20, alpha: 255))
        var red = [UInt8]()
        for _ in 0 ..< 20 * 2 * 30 * 2 { red.append(contentsOf: [255, 0, 0, 255]) }
        let picture = candidate(density: 2, path: "hd/2x/playpaus.png", logicalWidth: 20,
                                logicalHeight: 30, png: png(width: 40, height: 60, pixels: red))
        let bare = standInSkin(replacing: [.playpaus: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.playpaus: [picture]]))
        let skin = bare.withStandIns()

        // The completed sheet is the stand-in's size: wider than the BMP (48 > 20) and shorter
        // (9 < 30).
        XCTAssertEqual(skin.sheets[.playpaus]?.width, 48)
        XCTAssertEqual(skin.sheets[.playpaus]?.height, 9)

        let density = ClassicHDDensity(asked: 2, composed: 2, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let completed = try XCTUnwrap(skin.sheets[.playpaus])
        let bmp = try XCTUnwrap(preparation.skin.hdSheets[.playpaus])
        XCTAssertEqual(bmp.width, 96)
        XCTAssertEqual(bmp.height, 18)
        XCTAssertEqual(preparation.choices.first?.failures ?? [], [])

        // The resampled picture reaches 20 × 9 at 2×, so the first 40 columns are the HD colour and
        // the rest is the stand-in's own.
        var expected = expanded(completed, by: 2).pixels
        for y in 0 ..< 18 {
            for x in 0 ..< 40 {
                let at = 4 * (y * bmp.width + x)
                expected[at] = 255
                expected[at + 1] = 0
                expected[at + 2] = 0
                expected[at + 3] = 255
            }
        }
        XCTAssertEqual(bmp.pixels, expected)
    }

    /// BALANCE taken from VOLUME, as is and completed: it gets VOLUME's candidates, under the same
    /// rule — the intersection of the candidate's logical rectangle with the completed sheet.
    func testBalanceFromVolumeAsIsAndCompleted() throws {
        let volumeSize = ClassicStandIn.standardSize(of: .volume)
        XCTAssertEqual(volumeSize.width, 68)
        XCTAssertEqual(volumeSize.height, 433)

        // As is: a VOLUME at the standard size is not too short for the BALANCE sprites (whose
        // extent is 47 × 433), so BALANCE is VOLUME and keeps VOLUME's candidates.
        let volume = solid(68, 433, (red: 34, green: 37, blue: 43, alpha: 255))
        var opaque = [UInt8]()
        for _ in 0 ..< 68 * 2 * 433 * 2 { opaque.append(contentsOf: [9, 153, 168, 255]) }
        let picture = candidate(density: 2, path: "hd/2x/volume.png", logicalWidth: 68,
                                logicalHeight: 433, png: png(width: 136, height: 866, pixels: opaque))
        let pictures = ClassicHDPictures(version: 2, candidates: [.volume: [picture]])

        // A skin without BALANCE.BMP: the sheet is taken from VOLUME.
        let withoutBalance = standInSkin(replacing: [.volume: volume], omitting: [.balance],
                                         hd: pictures)
        let filled = withoutBalance.withStandIns()
        XCTAssertEqual(filled.sheets[.balance]?.width, 68)
        XCTAssertEqual(filled.sheets[.balance]?.height, 433)
        XCTAssertEqual(filled.hd?.candidates[.balance]?.first, picture)
        XCTAssertEqual(filled.hd?.candidates[.volume]?.first, picture)

        let density = ClassicHDDensity(asked: 2, composed: 2, budgetLimited: false, playlistArea: 0)
        let preparation = try filled.prepared(density: density)
        let balance = try XCTUnwrap(preparation.skin.hdSheets[.balance])
        XCTAssertEqual(balance.width, 136)
        XCTAssertEqual(balance.height, 866)
        // The whole sheet is the HD picture: the intersection is the whole 68 × 433.
        XCTAssertEqual(balance, solid(136, 866, (red: 9, green: 153, blue: 168, alpha: 255)))
        let volumePicture = try XCTUnwrap(preparation.skin.hdSheets[.volume])
        XCTAssertEqual(volumePicture, balance)

        // Completed: a VOLUME of 68 × 430 is too short for the BALANCE thumb (which reaches
        // y + height = 433) and for its own, so both become the stand-in's at 68 × 433 with the
        // skin's 68 × 430 over their top-left. The candidate matches the BMP it came with (A5: its
        // logical size is the BMP's, 68 × 430): it covers the first 430 rows only.
        let shortVolume = solid(68, 430, (red: 34, green: 37, blue: 43, alpha: 255))
        var shortOpaque = [UInt8]()
        for _ in 0 ..< 68 * 2 * 430 * 2 { shortOpaque.append(contentsOf: [9, 153, 168, 255]) }
        let shortPicture = candidate(density: 2, path: "hd/2x/volume.png", logicalWidth: 68,
                                     logicalHeight: 430, png: png(width: 136, height: 860, pixels: shortOpaque))
        let shortSkin = standInSkin(replacing: [.volume: shortVolume], omitting: [.balance],
                                    hd: ClassicHDPictures(version: 2, candidates: [.volume: [shortPicture]]))
        let completed = shortSkin.withStandIns()
        XCTAssertEqual(completed.sheets[.balance]?.width, 68)
        XCTAssertEqual(completed.sheets[.balance]?.height, 433)
        XCTAssertEqual(completed.sheets[.volume]?.height, 433, "VOLUME is completed too")
        XCTAssertEqual(completed.hd?.candidates[.balance]?.first, shortPicture)

        let second = try completed.prepared(density: density)
        let completedBalance = try XCTUnwrap(second.skin.hdSheets[.balance])
        XCTAssertEqual(completedBalance.width, 136)
        XCTAssertEqual(completedBalance.height, 866)
        // The first 430 rows are the HD picture, the last 3 the stand-in's own.
        for y in [0, 429 * 2] {
            for x in [0, 135] {
                let at = 4 * (y * 136 + x)
                XCTAssertEqual(Array(completedBalance.pixels[at ..< at + 4]), [9, 153, 168, 255],
                               "(\(x), \(y)) is the HD picture")
            }
        }
        let completedSheet = try XCTUnwrap(completed.sheets[.balance])
        for y in [430 * 2, 865] {
            for x in [0, 135] {
                let at = 4 * (y * 136 + x)
                let source = 4 * ((y / 2) * 68 + x / 2)
                XCTAssertEqual(Array(completedBalance.pixels[at ..< at + 4]),
                               Array(completedSheet.pixels[source ..< source + 4]),
                               "(\(x), \(y)) is the stand-in's own")
            }
        }
    }

    /// A 4× that fails then a 2× that works: the failure is kept with its reason and the next
    /// candidate is tried.
    func testAFailingFourThenAWorkingTwo() throws {
        let sheet = solid(20, 10, (red: 34, green: 37, blue: 43, alpha: 255))
        // The 4×: a PNG whose size is not the logical one at its density, so the decoder's picture
        // is refused and the failure carries the pixels' wording.
        let wrong = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 20,
                              logicalHeight: 10, png: png(width: 79, height: 40),
                              lying: (width: 80, height: 40))
        // The 2×: a good one.
        var teal = [UInt8]()
        for _ in 0 ..< 20 * 2 * 10 * 2 { teal.append(contentsOf: [0, 120, 140, 255]) }
        let good = candidate(density: 2, path: "hd/2x/monoster.png", logicalWidth: 20,
                             logicalHeight: 10, png: png(width: 40, height: 20, pixels: teal))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2,
                                                     candidates: [.monoster: [wrong, good]]))
        // Composed at 4: the choice order puts the 4× first (at least c, ascending) and it fails;
        // the 2× (below c, descending) then works, enlarged to 4, so the sheet's picture is the
        // 2× one. (At 2 the 2× would come first and nothing would fail.)
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)

        let preparation = try skin.prepared(density: density)
        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.used, good)
        guard choice.failures.count == 1 else {
            XCTFail("expected one failure, got \(choice.failures)")
            return
        }
        XCTAssertEqual(choice.failures[0].path, "hd/4x/monoster.png")
        XCTAssertEqual(choice.failures[0].density, 4)
        // The decoded picture is 79 × 40; the candidate asks for 20 × 4 at 4× = 80 × 40.
        XCTAssertEqual(choice.failures[0].detail, "79 × 40 pixels instead of 80 × 40")
        XCTAssertEqual(choice.failures[0].shownDetail, "79 × 40 pixels instead of 80 × 40",
                       "the catalogue is not built here, so L answers the key with its arguments")
        let bmp = try XCTUnwrap(preparation.skin.hdSheets[.monoster])
        XCTAssertEqual(bmp.width, 80)
        XCTAssertEqual(bmp.height, 40)
        XCTAssertEqual(Array(bmp.pixels[0 ..< 4]), [0, 120, 140, 255])
    }

    /// Every candidate failing: the result is the skin itself at density 1, with the choices and
    /// their failures, so the app does not try again for this generation and density.
    func testEveryFailureGivesTheSkinAtOneWithTheFailures() throws {
        let sheet = solid(20, 10, (red: 34, green: 37, blue: 43, alpha: 255))
        let broken = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 20,
                               logicalHeight: 10, png: Data("not a PNG at all".utf8))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2,
                                                     candidates: [.monoster: [broken]]))
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)

        let preparation = try skin.prepared(density: density)
        // The skin itself: the one it was given, not a copy at another density.
        XCTAssertEqual(preparation.skin.sheets, skin.sheets)
        XCTAssertEqual(preparation.skin.hd, skin.hd)
        XCTAssertEqual(preparation.skin.report, skin.report)
        XCTAssertEqual(preparation.skin.density, 1)
        XCTAssertTrue(preparation.skin.hdSheets.isEmpty)
        XCTAssertEqual(preparation.preparedBytes, 0)
        XCTAssertEqual(preparation.density, density, "the density that was asked travels with it")

        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.sheet, .monoster)
        XCTAssertNil(choice.used)
        XCTAssertEqual(choice.failures.count, 1)
        // The reason is the decoder's own, in words.
        XCTAssertEqual(choice.failures[0].path, "hd/4x/monoster.png")
        XCTAssertEqual(choice.failures[0].density, 4)
        XCTAssertEqual(choice.failures[0].detail, "\(ClassicPNGError.notAPNG)")
        XCTAssertEqual(choice.failures[0].shownDetail, "not a PNG picture")

        // And a skin whose density is not 1 comes back unchanged, with no choice at all.
        let twice = ClassicSkin(sheets: skin.sheets, playlist: skin.playlist,
                                visualizer: skin.visualizer, regions: skin.regions,
                                report: skin.report, hd: skin.hd, density: 4,
                                hdSheets: [.monoster: solid(80, 40, (0, 0, 0, 255))])
        let again = try twice.prepared(density: density)
        XCTAssertEqual(again.skin.density, 4)
        XCTAssertTrue(again.choices.isEmpty)
        XCTAssertEqual(again.preparedBytes, 4 * 80 * 40)
    }

    /// Cancellation stops a preparation and is not recorded as a failure: it leaves at once, with no
    /// choice and no picture.
    func testCancellationStopsAPreparationAndIsNotRecorded() throws {
        let sheet = solid(20, 10, (red: 34, green: 37, blue: 43, alpha: 255))
        var teal = [UInt8]()
        for _ in 0 ..< 20 * 2 * 10 * 2 { teal.append(contentsOf: [0, 120, 140, 255]) }
        let picture = candidate(density: 2, path: "hd/2x/monoster.png", logicalWidth: 20,
                                logicalHeight: 10, png: png(width: 40, height: 20, pixels: teal))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)

        // A first preparation counts the questions; it is never cancelled.
        var asked = 0
        let calm = try skin.prepared(density: density, isCancelled: { asked += 1; return false })
        XCTAssertEqual(calm.skin.density, 4)
        XCTAssertEqual(calm.choices.first?.failures ?? [], [])
        XCTAssertGreaterThan(asked, 5, "questions between sheets, candidates, and inside the work")

        // Then a cancellation at every one of them, once and for good: each time the preparation
        // leaves with CancellationError, never with a failure recorded or a picture made. The
        // single answer must not be absorbed by a later question.
        for position in 1 ... asked {
            for lasting in [false, true] {
                var calls = 0
                XCTAssertThrowsError(try skin.prepared(density: density, isCancelled: {
                    calls += 1
                    return lasting ? calls >= position : calls == position
                }), "cancelled at question \(position) of \(asked)") { error in
                    XCTAssertTrue(error is CancellationError, "got \(error) at \(position)")
                }
            }
        }
    }

    /// The expansion asks once for every block of c rows that holds a multiple of 64, plus once
    /// before it allocates: every 64 output rows, whatever c.
    func testTheExpansionAsksEverySixtyFourRows() throws {
        for c in 1 ... 8 {
            for height in [1, 9, 10, 64, 100] {
                var calls = 0
                _ = try ClassicHD.expand(solid(3, height, (red: 1, green: 2, blue: 3, alpha: 255)), by: c,
                                         isCancelled: { calls += 1; return false })
                let rows = height * c
                XCTAssertEqual(calls, 1 + (rows + 63) / 64, "c = \(c), \(height) rows")
            }
        }
    }

    /// Source-over with two intermediate alphas, and a transparent pixel over a transparent BMP
    /// pixel that still holds a colour: αo = 0 gives colour 0 (A6).
    func testSourceOverWithIntermediateAndZeroAlphas() throws {
        let blue = solid(1, 1, (red: 0, green: 0, blue: 255, alpha: 128))
        let red = solid(1, 1, (red: 255, green: 0, blue: 0, alpha: 128))
        XCTAssertEqual(try ClassicSkin.composited(base: blue, picture: red, at: 1).pixels, [170, 0, 85, 192])
        let hidden = solid(1, 1, (red: 255, green: 0, blue: 0, alpha: 0))
        let clear = solid(1, 1, (red: 0, green: 255, blue: 0, alpha: 0))
        let clearAtTwo = solid(2, 2, (red: 0, green: 255, blue: 0, alpha: 0))
        XCTAssertEqual(try ClassicSkin.composited(base: hidden, picture: clearAtTwo, at: 2).pixels,
                       [UInt8](repeating: 0, count: 16))
        // A transparent HD pixel over a BMP pixel that has alpha keeps the BMP's own colour.
        let half = solid(1, 1, (red: 9, green: 8, blue: 7, alpha: 100))
        XCTAssertEqual(try ClassicSkin.composited(base: half, picture: clear, at: 1).pixels, [9, 8, 7, 100])
    }

    /// The fall-back A5 lets through: a 4× whose IHDR is right and whose data is broken fails in
    /// the decoder, keeps the decoder's reason, and the 2× is used.
    func testAFourWithBrokenDataThenAWorkingTwo() throws {
        let sheet = solid(20, 10, (red: 34, green: 37, blue: 43, alpha: 255))
        var broken = [UInt8](png(width: 80, height: 40))
        // The first IDAT's data: after the signature (8), IHDR (25) and the IDAT's length and type.
        broken[8 + 25 + 8 + 4] ^= 0xFF
        let four = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 20, logicalHeight: 10,
                             png: Data(broken))
        let two = candidate(density: 2, path: "hd/2x/monoster.png", logicalWidth: 20, logicalHeight: 10,
                            png: png(width: 40, height: 20))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.monoster: [two, four]]))
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        let choice = try XCTUnwrap(preparation.choices.first)
        XCTAssertEqual(choice.used, two)
        XCTAssertEqual(choice.failures.map(\.path), ["hd/4x/monoster.png"])
        XCTAssertEqual(choice.failures.first?.detail, "\(try decodeError(Data(broken)))")
        XCTAssertEqual(preparation.skin.density, 4)
    }

    private func decodeError(_ data: Data) throws -> Error {
        do {
            _ = try ClassicPNG.decode(data, workBudget: 1 << 30, isCancelled: { false })
        } catch {
            return error
        }
        throw XCTSkip("the broken PNG decoded")
    }

    /// `hdSheets[sheet]` is always `sheets[sheet]` × c, whatever the candidate's own density, and
    /// `preparedBytes` is the Σ of their pixel bytes.
    func testHDSheetsAreTheSheetsTimesC() throws {
        let sheet = solid(20, 10, (red: 34, green: 37, blue: 43, alpha: 255))
        var pixels = [UInt8]()
        for _ in 0 ..< 20 * 4 * 10 * 4 { pixels.append(contentsOf: [7, 8, 9, 255]) }
        let picture = candidate(density: 4, path: "hd/4x/monoster.png", logicalWidth: 20,
                                logicalHeight: 10, png: png(width: 80, height: 40, pixels: pixels))
        let skin = standInSkin(replacing: [.monoster: sheet],
                               hd: ClassicHDPictures(version: 2, candidates: [.monoster: [picture]]))

        for c in [2, 3, 4, 8] {
            let density = ClassicHDDensity(asked: Double(c), composed: c, budgetLimited: false,
                                           playlistArea: 0)
            let preparation = try skin.prepared(density: density)
            let bmp = try XCTUnwrap(preparation.skin.hdSheets[.monoster], "at c = \(c)")
            XCTAssertEqual(bmp.width, 20 * c, "at c = \(c)")
            XCTAssertEqual(bmp.height, 10 * c, "at c = \(c)")
            XCTAssertEqual(bmp, solid(20 * c, 10 * c, (red: 7, green: 8, blue: 9, alpha: 255)),
                           "at c = \(c): the whole sheet is the opaque HD picture")
            XCTAssertEqual(preparation.preparedBytes, 4 * 20 * c * 10 * c, "at c = \(c)")
            XCTAssertEqual(preparation.skin.density, c)
            // The pictures of the other sheets are not there: only MONOSTER had a candidate.
            XCTAssertEqual(preparation.skin.hdSheets.count, 1)
        }
    }

    // MARK: The independent reference of the area resampling (A8)

    /// Global area resampling, written from the textbook definition alone: for every output pixel,
    /// the exact overlap of its footprint with every source pixel of the crop it can meet, the
    /// weights summed, then the two half-up divisions. No row buffer, no footprint bound, no cell
    /// rule, and the total weight is counted rather than assumed to be r · r — it walks the whole
    /// crop for every output pixel, which is why the pictures above are small.
    private func referenceResample(_ source: ClassicBitmap, from r: Int, to c: Int,
                                   crop: ClassicRect) -> ClassicBitmap {
        // The crop is in skin pixels, so it covers crop.width × r by crop.height × r source pixels,
        // clamped to whole source pixels of the picture: a side that is not a multiple of r holds no
        // whole pixel and is left out. Everything below is in source pixels.
        let wholeColumns = source.width / r
        let wholeRows = source.height / r
        let fromColumn = min(max(crop.x, 0), wholeColumns) * r
        let fromRow = min(max(crop.y, 0), wholeRows) * r
        let toColumn = min(crop.x + crop.width, wholeColumns) * r
        let toRow = min(crop.y + crop.height, wholeRows) * r
        precondition(toColumn > fromColumn, "the reference has nothing to average")
        precondition(toRow > fromRow, "the reference has nothing to average")
        let columns = (toColumn - fromColumn) / r
        let rows = (toRow - fromRow) / r

        var pixels = [UInt8]()
        pixels.reserveCapacity(4 * columns * c * rows * c)
        for ty in 0 ..< rows * c {
            for tx in 0 ..< columns * c {
                // The footprint, in units of 1/c source pixel from the crop's top-left corner: the
                // output pixel tx covers [tx · r, (tx + 1) · r), and source pixel i of the crop covers
                // [i · c, (i + 1) · c).
                let lowX = tx * r
                let highX = lowX + r
                let lowY = ty * r
                let highY = lowY + r
                var totalWeight = 0
                var weightedAlpha = 0
                var weightedRed = 0
                var weightedGreen = 0
                var weightedBlue = 0
                // Clamped to the crop's source pixels (rows × r by columns × r of them).
                let firstRow = max(0, lowY / c)
                let lastRow = min(rows * r - 1, (highY - 1) / c)
                let firstColumn = max(0, lowX / c)
                let lastColumn = min(columns * r - 1, (highX - 1) / c)
                for j in firstRow ... lastRow {
                    let overlapY = max(0, min(highY, (j + 1) * c) - max(lowY, j * c))
                    guard overlapY > 0 else { continue }
                    for i in firstColumn ... lastColumn {
                        let overlapX = max(0, min(highX, (i + 1) * c) - max(lowX, i * c))
                        let weight = overlapX * overlapY
                        guard weight > 0 else { continue }
                        let pixel = try! XCTUnwrap(source.pixel(x: fromColumn + i, y: fromRow + j))
                        totalWeight += weight
                        weightedAlpha += weight * Int(pixel.alpha)
                        weightedRed += weight * Int(pixel.red) * Int(pixel.alpha)
                        weightedGreen += weight * Int(pixel.green) * Int(pixel.alpha)
                        weightedBlue += weight * Int(pixel.blue) * Int(pixel.alpha)
                    }
                }
                // The total is counted, not assumed: it comes out at r · r for every pair of
                // densities, and the two divisions are half up.
                let alpha = halfUp(weightedAlpha, totalWeight)
                pixels.append(UInt8(clamping: weightedAlpha > 0
                    ? halfUp(weightedRed, weightedAlpha) : 0))
                pixels.append(UInt8(clamping: weightedAlpha > 0
                    ? halfUp(weightedGreen, weightedAlpha) : 0))
                pixels.append(UInt8(clamping: weightedAlpha > 0
                    ? halfUp(weightedBlue, weightedAlpha) : 0))
                pixels.append(UInt8(clamping: alpha))
            }
        }
        return ClassicBitmap(width: columns * c, height: rows * c, pixels: pixels)
    }
}