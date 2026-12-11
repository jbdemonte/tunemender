import Foundation
import XCTest
@testable import TuneMenderCore

// MARK: - Helpers

/// 24 distinct colours: index × 10 in every channel (0, 10, 20, …, 230), so a pixel of the picture
/// names the palette index it was drawn with.
private let twentyFourColours: [ClassicColor] = (0 ..< 24).map { (index: Int) -> ClassicColor in
    let value = UInt8(index * 10)
    return ClassicColor(red: value, green: value, blue: value)
}

/// The pixel of a bitmap as Ints: (red, green, blue, alpha), as an array — the array comparison the
/// other Classic tests use, never a tuple.
private func pixel(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> [Int] {
    let p = try XCTUnwrap(bmp.pixel(x: x, y: y), "no pixel at (\(x), \(y))")
    return [Int(p.red), Int(p.green), Int(p.blue), Int(p.alpha)]
}

/// The palette index a picture's pixel shows: the index of `twentyFourColours` whose colour is
/// exactly that pixel (alpha 255), or −1 when no colour matches.
private func colourIndex(_ bmp: ClassicBitmap, _ x: Int, _ y: Int) throws -> Int {
    let p = try pixel(bmp, x, y)
    for index in 0 ..< twentyFourColours.count {
        let color = twentyFourColours[index]
        if p == [Int(color.red), Int(color.green), Int(color.blue), 255] {
            return index
        }
    }
    return -1
}

/// The palette indices of a whole row of a picture, left to right.
private func rowIndices(_ bmp: ClassicBitmap, _ y: Int) throws -> [Int] {
    var indices = [Int]()
    indices.reserveCapacity(ClassicVisualiser.size.width)
    for x in 0 ..< ClassicVisualiser.size.width {
        indices.append(try colourIndex(bmp, x, y))
    }
    return indices
}

/// The row of dots the background draws: colour 1 at every even x, colour 0 at every odd x.
private var dottedRow: [Int] {
    var row = [Int](repeating: 0, count: ClassicVisualiser.size.width)
    for x in stride(from: 0, to: ClassicVisualiser.size.width, by: 2) { row[x] = 1 }
    return row
}

/// An opaque black destination for `place`: every pixel (0, 0, 0, 255).
private func blackDestination(width: Int, height: Int) -> ClassicBitmap {
    var pixels = [UInt8](repeating: 0, count: 4 * width * height)
    for index in 0 ..< width * height { pixels[4 * index + 3] = 255 }
    return ClassicBitmap(width: width, height: height, pixels: pixels)
}

/// A picture whose every pixel is palette index `index` of `twentyFourColours`, opaque.
private func solidPicture(width: Int, height: Int, index: Int) -> ClassicBitmap {
    var pixels = [UInt8](repeating: 0, count: 4 * width * height)
    for at in stride(from: 0, to: pixels.count, by: 4) {
        pixels[at] = UInt8(index * 10)
        pixels[at + 1] = UInt8(index * 10)
        pixels[at + 2] = UInt8(index * 10)
        pixels[at + 3] = 255
    }
    return ClassicBitmap(width: width, height: height, pixels: pixels)
}

final class ClassicVisualiserTests: XCTestCase {

    // MARK: The layout

    func testOriginSizeAndMode() throws {
        XCTAssertEqual(ClassicVisualiser.origin.x, 24)
        XCTAssertEqual(ClassicVisualiser.origin.y, 43)
        XCTAssertEqual(ClassicVisualiser.size.width, 76)
        XCTAssertEqual(ClassicVisualiser.size.height, 16)
        XCTAssertEqual(ClassicVisualiser.wideBars, 19)
        XCTAssertEqual(ClassicVisualiser.thinBars, 75)
        XCTAssertEqual(ClassicVisualiserMode.allCases, [.spectrum, .oscilloscope, .off])
        XCTAssertEqual(ClassicVisualiserMode.spectrum.rawValue, "spectrum")
        XCTAssertEqual(ClassicVisualiserMode.oscilloscope.rawValue, "oscilloscope")
        XCTAssertEqual(ClassicVisualiserMode.off.rawValue, "off")
    }

    // MARK: The background and the dots

    func testBackgroundAndDots() throws {
        let off = ClassicVisualiser.render(twentyFourColours, mode: .off, bands: [], peaks: [],
                                           samples: [])
        XCTAssertEqual(off.width, 76)
        XCTAssertEqual(off.height, 16)
        XCTAssertEqual(off.pixels.count, 4 * 76 * 16)
        // Every pixel opaque, on the last row.
        var alphas: [UInt8] = []
        alphas.reserveCapacity(76)
        for x in 0 ..< 76 {
            alphas.append(try XCTUnwrap(off.pixel(x: x, y: 15)).alpha)
        }
        XCTAssertEqual(alphas, [UInt8](repeating: 255, count: 76))
        // The dots are at x even and y odd. (0,0) background, (1,0) background, (0,1) dot, (1,1)
        // background, (2,1) dot, (3,1) background, (74,1) dot, (75,1) background; row 15 is odd
        // too, so (0,15) is a dot and (75,15) is not.
        XCTAssertEqual(try colourIndex(off, 0, 0), 0)
        XCTAssertEqual(try colourIndex(off, 1, 0), 0)
        XCTAssertEqual(try colourIndex(off, 0, 1), 1)
        XCTAssertEqual(try colourIndex(off, 1, 1), 0)
        XCTAssertEqual(try colourIndex(off, 2, 1), 1)
        XCTAssertEqual(try colourIndex(off, 3, 1), 0)
        XCTAssertEqual(try colourIndex(off, 74, 1), 1)
        XCTAssertEqual(try colourIndex(off, 75, 1), 0)
        XCTAssertEqual(try colourIndex(off, 0, 15), 1)
        XCTAssertEqual(try colourIndex(off, 75, 15), 0)
        // The whole picture: rows 0 and 14 (y even) are pure background; rows 1 and 15 (y odd)
        // carry a dot at every even x.
        XCTAssertEqual(try rowIndices(off, 0), [Int](repeating: 0, count: 76))
        XCTAssertEqual(try rowIndices(off, 14), [Int](repeating: 0, count: 76))
        XCTAssertEqual(try rowIndices(off, 1), dottedRow)
        XCTAssertEqual(try rowIndices(off, 15), dottedRow)
    }

    // MARK: Off

    func testOffDrawsNothingMore() throws {
        // Bands, peaks and samples given, but the mode is off: still only the background and the
        // dots — a bar at 1.0 would have filled x 0…2 rows 0…15, and none of it is here.
        let off = ClassicVisualiser.render(twentyFourColours, mode: .off,
                                           bands: [1.0, 0.5], peaks: [0.75],
                                           samples: [0, 0.5, -1])
        let plain = ClassicVisualiser.render(twentyFourColours, mode: .off, bands: [], peaks: [],
                                             samples: [])
        XCTAssertEqual(off.pixels, plain.pixels)
        XCTAssertEqual(try colourIndex(off, 0, 0), 0)    // background, not a bar
        XCTAssertEqual(try colourIndex(off, 2, 15), 1)   // a dot, not a bar
        XCTAssertEqual(try colourIndex(off, 1, 8), 0)
    }

    // MARK: The spectrum, wide bars

    func testSpectrumWideBarFull() throws {
        // One band at 1.0. The count is neither 19 nor 75, so it is resampled to 19 wide bars:
        // bar 0 takes the maximum of the bands whose index × 19 / 1 equals 0 — only index 0 — so
        // bar 0 is 1.0 and the other 18 bars are 0.
        // Bar 0: h = Int((1.0 × 16).rounded()) = 16, rows 16 − 16 = 0 … 15, x 0…2; the pixel of
        // row y takes colour 2 + y, so row 0 is colour 2 and row 15 is colour 17. No peak.
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: [1.0], peaks: [], samples: [])
        for y in 0 ..< 16 {
            XCTAssertEqual(try colourIndex(drawn, 0, y), 2 + y, "row \(y) of bar 0")
            XCTAssertEqual(try colourIndex(drawn, 1, y), 2 + y, "row \(y) of bar 0")
            XCTAssertEqual(try colourIndex(drawn, 2, y), 2 + y, "row \(y) of bar 0")
        }
        // The gap column x 3 (odd: no dots there) keeps the background on every row; the next
        // even column, empty bar 1's first, shows the dots: (4,1) and (4,15).
        XCTAssertEqual(try colourIndex(drawn, 3, 0), 0)
        XCTAssertEqual(try colourIndex(drawn, 3, 1), 0)
        XCTAssertEqual(try colourIndex(drawn, 3, 15), 0)
        XCTAssertEqual(try colourIndex(drawn, 4, 1), 1)
        XCTAssertEqual(try colourIndex(drawn, 4, 15), 1)
        // Row 0 (y even) has no dots: the bar's three pixels, then the background everywhere else.
        XCTAssertEqual(try rowIndices(drawn, 0), [2, 2, 2] + [Int](repeating: 0, count: 73))
        // Row 15 (y odd): the bar covers x 0…2 over the dots, the gap and the rest keep the dot
        // pattern.
        var expectedRow15 = dottedRow
        for x in 0 ..< 3 { expectedRow15[x] = 17 }
        XCTAssertEqual(try rowIndices(drawn, 15), expectedRow15)
    }

    func testSpectrumWideBarHalf() throws {
        // 0.5 → h = Int((0.5 × 16).rounded()) = 8: rows 16 − 8 = 8 … 15, colours 10 … 17.
        // The count is 75, so these are thin bars: bar i is the single column x = i.
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: Array(repeating: 0.5, count: 75),
                                             peaks: [], samples: [])
        for y in 8 ..< 16 {
            XCTAssertEqual(try colourIndex(drawn, 0, y), 2 + y, "row \(y)")
        }
        // Row 7 is above the bar: x 0 is even and y 7 is odd, so the dot shows through.
        XCTAssertEqual(try colourIndex(drawn, 0, 7), 1)
        XCTAssertEqual(try colourIndex(drawn, 0, 8), 10)
        // The same 0.5 in the wide mode is 8 high too: one band resampled to 19 gives bar 0 = 0.5.
        let wide = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                            bands: [0.5], peaks: [], samples: [])
        XCTAssertEqual(try colourIndex(wide, 0, 7), 1)
        XCTAssertEqual(try colourIndex(wide, 0, 8), 10)
        XCTAssertEqual(try colourIndex(wide, 0, 15), 17)
    }

    func testSpectrumPeak() throws {
        // 0.75 → p = Int((0.75 × 16).rounded()) = 12 ≥ 1: the peak is on row 16 − 12 = 4, colour
        // 23, across the bar's width (x 0…2), drawn after the bar. One band resamples to bar 0 at
        // 1.0, so the bar fills rows 0…15 under the peak.
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: [1.0], peaks: [0.75], samples: [])
        XCTAssertEqual(try colourIndex(drawn, 0, 4), 23)
        XCTAssertEqual(try colourIndex(drawn, 1, 4), 23)
        XCTAssertEqual(try colourIndex(drawn, 2, 4), 23)
        // The bar is still under it: row 3 is colour 5, row 5 colour 7.
        XCTAssertEqual(try colourIndex(drawn, 0, 3), 5)
        XCTAssertEqual(try colourIndex(drawn, 0, 5), 7)
        // The peak stops at the bar's width: x 3 is the gap, and y 4 is even, so it is the
        // background.
        XCTAssertEqual(try colourIndex(drawn, 3, 4), 0)
        // A peak of 0 draws nothing (p = 0 < 1), and a missing peak draws nothing either: row 0
        // stays the bar's colour 2.
        let zeroPeak = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                                bands: [1.0], peaks: [0.0], samples: [])
        XCTAssertEqual(try colourIndex(zeroPeak, 0, 0), 2)
        let noPeaks = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                               bands: [1.0], peaks: [], samples: [])
        XCTAssertEqual(try colourIndex(noPeaks, 0, 0), 2)
    }

    func testSpectrumResample() throws {
        // 30 bands resampled to 19: bar i takes the maximum of the bands whose index × 19 / 30
        // equals i. Hand-checked with integer division:
        //   bar 0 ← indices 0, 1   (0/30 = 0, 19/30 = 0)
        //   bar 1 ← indices 2, 3   (38/30 = 1, 57/30 = 1)
        //   bar 2 ← index 4        (76/30 = 2)
        //   bar 3 ← indices 5, 6   (95/30 = 3, 114/30 = 3)
        //   bar 4 ← index 7        (133/30 = 4)
        //   bar 18 ← index 29      (551/30 = 18)
        // The odd-indexed bands are 1.0 and the even ones 0, so the bars whose group holds an odd
        // index are full and the others are empty.
        var bands = [Float](repeating: 0, count: 30)
        for index in stride(from: 1, to: 30, by: 2) { bands[index] = 1.0 }
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: bands, peaks: [], samples: [])
        // Bar 0 (x 0…2) ← max(0, 1.0) = 1.0 → full height, row 0 is colour 2.
        XCTAssertEqual(try colourIndex(drawn, 0, 0), 2)
        // Bar 1 (x 4…6) ← max(0, 1.0) = 1.0 → full.
        XCTAssertEqual(try colourIndex(drawn, 4, 0), 2)
        // Bar 2 (x 8…10) ← bands[4] = 0 → nothing drawn.
        XCTAssertEqual(try colourIndex(drawn, 8, 0), 0)
        // Bar 3 (x 12…14) ← max(1.0, 0) = 1.0 → full.
        XCTAssertEqual(try colourIndex(drawn, 12, 0), 2)
        // Bar 4 (x 16…18) ← bands[7] = 1.0 → full.
        XCTAssertEqual(try colourIndex(drawn, 16, 0), 2)
        // Bar 18 (x 72…74) ← bands[29] = 1.0 → full: the last band reaches the last bar.
        XCTAssertEqual(try colourIndex(drawn, 72, 0), 2)
        XCTAssertEqual(try colourIndex(drawn, 74, 0), 2)
        // A group of 0.5: h = 8, rows 8…15, colours 10…17 — the maximum rule keeps the 0.5 of
        // bands[3] over the 0 of bands[2].
        var half = [Float](repeating: 0, count: 30)
        half[3] = 0.5
        let mixed = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: half, peaks: [], samples: [])
        XCTAssertEqual(try colourIndex(mixed, 4, 7), 1)    // the dot above the bar
        XCTAssertEqual(try colourIndex(mixed, 4, 8), 10)
        XCTAssertEqual(try colourIndex(mixed, 4, 15), 17)
        // And a group whose bands are all 0 draws nothing at all.
        XCTAssertEqual(try colourIndex(mixed, 8, 0), 0)
    }

    // MARK: The spectrum, thin bars

    func testSpectrumThinBars() throws {
        // 75 bands → thin bars: bar i is the single column x = i. Bar 5 at 1.0 fills rows 0…15
        // with colours 2…17; every other band is 0, so nothing else is drawn.
        var bands = [Float](repeating: 0, count: 75)
        bands[5] = 1.0
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: bands, peaks: [], samples: [])
        for y in 0 ..< 16 {
            XCTAssertEqual(try colourIndex(drawn, 5, y), 2 + y, "row \(y) of bar 5")
        }
        // The neighbours keep the background and the dots: x 4 and x 6 are even, so their odd rows
        // carry dots and their even rows the background.
        XCTAssertEqual(try colourIndex(drawn, 4, 0), 0)
        XCTAssertEqual(try colourIndex(drawn, 4, 1), 1)
        XCTAssertEqual(try colourIndex(drawn, 6, 0), 0)
        XCTAssertEqual(try colourIndex(drawn, 6, 1), 1)
        // The last thin bar is x 74; x 75 is never drawn, so it keeps the background — and x 75 is
        // odd, so not even a dot.
        XCTAssertEqual(try colourIndex(drawn, 74, 0), 0)
        XCTAssertEqual(try colourIndex(drawn, 75, 0), 0)
        XCTAssertEqual(try colourIndex(drawn, 75, 1), 0)
    }

    // MARK: The oscilloscope

    func testOscilloscopeSilence() throws {
        // Silence: every sample 0. y = Int(((1 − 0) / 2 × 15).rounded()) = Int(7.5.rounded()) = 8
        // (Swift rounds halves away from zero), clamped 0…15 → row 8. The band of row 8 is 1, so
        // the colour is 18 + 1 = 19. The first column draws only its pixel; every later column's
        // line runs from row 8 to row 8, which is that one pixel.
        let silence = [Float](repeating: 0, count: 75)
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .oscilloscope,
                                             bands: [], peaks: [], samples: silence)
        for x in 0 ..< 75 {
            XCTAssertEqual(try colourIndex(drawn, x, 8), 19, "column \(x)")
        }
        // Nothing else is drawn: the rows around the line keep the background and the dots.
        XCTAssertEqual(try colourIndex(drawn, 0, 7), 1)   // x 0 even, y 7 odd → a dot
        XCTAssertEqual(try colourIndex(drawn, 1, 7), 0)
        XCTAssertEqual(try colourIndex(drawn, 0, 9), 1)   // x 0 even, y 9 odd → a dot
        XCTAssertEqual(try colourIndex(drawn, 1, 9), 0)
        // The scope stops at x 74, so x 75 keeps the background; (74,0) is above the line.
        XCTAssertEqual(try colourIndex(drawn, 75, 8), 0)
        XCTAssertEqual(try colourIndex(drawn, 74, 0), 0)
    }

    func testOscilloscopeStep() throws {
        // 75 samples: the first 38 are −1, the rest 1. −1 → y = Int(((1 + 1) / 2 × 15).rounded())
        // = 15; 1 → y = Int(0) = 0. The column takes the sample at index x × 75 / 75 = x, so
        // columns 0…37 sit at row 15 and columns 38…74 at row 0. Between two columns the line runs
        // from the previous row to this one: column 38 draws rows 0…15, a full vertical line, and
        // every pixel of row r takes colour 18 + band(r).
        var samples = [Float](repeating: -1, count: 75)
        for x in 38 ..< 75 { samples[x] = 1 }
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .oscilloscope,
                                             bands: [], peaks: [], samples: samples)
        // Columns 0…37: row 15 only, band(15) = 4 → colour 22.
        for x in 0 ..< 38 {
            XCTAssertEqual(try colourIndex(drawn, x, 15), 22, "column \(x)")
        }
        // Columns 38…74: row 0 only, band(0) = 3 → colour 21.
        for x in 38 ..< 75 {
            XCTAssertEqual(try colourIndex(drawn, x, 0), 21, "column \(x)")
        }
        // The rows between are untouched: (0,13) is a dot (x even, y odd), (1,13) and (0,14)
        // the background.
        XCTAssertEqual(try colourIndex(drawn, 0, 13), 1)
        XCTAssertEqual(try colourIndex(drawn, 1, 13), 0)
        XCTAssertEqual(try colourIndex(drawn, 0, 14), 0)
        // The step column 38, rows 0…15: band(r) is 3,3,2,2,1,1,0,0,1,1,2,2,3,3,4,4, so the
        // colours are 21,21,20,20,19,19,18,18,19,19,20,20,21,21,22,22.
        let line: [Int] = [21, 21, 20, 20, 19, 19, 18, 18, 19, 19, 20, 20, 21, 21, 22, 22]
        for (r, colour) in line.enumerated() {
            XCTAssertEqual(try colourIndex(drawn, 38, r), colour, "row \(r) of column 38")
        }
        // The column before the step is still only row 15: x 37 is odd, so (37,14) is the
        // background, not a dot.
        XCTAssertEqual(try colourIndex(drawn, 37, 14), 0)
        XCTAssertEqual(try colourIndex(drawn, 37, 15), 22)
    }

    func testOscilloscopeEmptySamples() throws {
        // Empty samples: nothing is drawn, only the background and the dots.
        let drawn = ClassicVisualiser.render(twentyFourColours, mode: .oscilloscope,
                                             bands: [], peaks: [], samples: [])
        let plain = ClassicVisualiser.render(twentyFourColours, mode: .off, bands: [], peaks: [],
                                             samples: [])
        XCTAssertEqual(drawn.pixels, plain.pixels)
    }

    // MARK: place

    func testPlaceCopiesAndSkipsTransparent() throws {
        // A 2 × 2 picture: (0,0) opaque red (230,0,0), (1,0) opaque index 1 (10,10,10),
        // (0,1) alpha 0, (1,1) opaque index 2 (20,20,20).
        var picturePixels = [UInt8](repeating: 0, count: 4 * 2 * 2)
        picturePixels[0] = 230                       // (0,0)
        picturePixels[1] = 0
        picturePixels[2] = 0
        picturePixels[3] = 255
        picturePixels[4] = 10                        // (1,0)
        picturePixels[5] = 10
        picturePixels[6] = 10
        picturePixels[7] = 255
        picturePixels[8] = 9                         // (0,1): alpha 0
        picturePixels[9] = 9
        picturePixels[10] = 9
        picturePixels[11] = 0
        picturePixels[12] = 20                       // (1,1)
        picturePixels[13] = 20
        picturePixels[14] = 20
        picturePixels[15] = 255
        let picture = ClassicBitmap(width: 2, height: 2, pixels: picturePixels)

        let black = blackDestination(width: 4, height: 4)
        let before = black.pixels
        let placed = ClassicVisualiser.place(picture, on: black, x: 1, y: 1)
        XCTAssertEqual(placed.width, 4)
        XCTAssertEqual(placed.height, 4)
        // (1,1) ← picture (0,0): red. (2,1) ← (1,0): index 1. (1,2) ← (0,1): alpha 0, skipped, so
        // the black stays. (2,2) ← (1,1): index 2.
        XCTAssertEqual(try pixel(placed, 1, 1), [230, 0, 0, 255])
        XCTAssertEqual(try pixel(placed, 2, 1), [10, 10, 10, 255])
        XCTAssertEqual(try pixel(placed, 1, 2), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(placed, 2, 2), [20, 20, 20, 255])
        // Nothing outside the picture's rectangle.
        XCTAssertEqual(try pixel(placed, 0, 0), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(placed, 3, 3), [0, 0, 0, 255])
        // Pure: the destination is not touched.
        XCTAssertEqual(black.pixels, before)
    }

    func testPlaceClips() throws {
        let picture = solidPicture(width: 2, height: 2, index: 5)
        let black = blackDestination(width: 4, height: 4)

        // Off the right and the bottom: only the picture's (0,0) lands inside, at (3,3).
        let corner = ClassicVisualiser.place(picture, on: black, x: 3, y: 3)
        XCTAssertEqual(try pixel(corner, 3, 3), [50, 50, 50, 255])
        XCTAssertEqual(try pixel(corner, 2, 2), [0, 0, 0, 255])
        // Off the left and the top: placed at (−1,−1) the picture's (1,1) lands at (0,0).
        let top = ClassicVisualiser.place(picture, on: black, x: -1, y: -1)
        XCTAssertEqual(try pixel(top, 0, 0), [50, 50, 50, 255])
        XCTAssertEqual(try pixel(top, 1, 0), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(top, 0, 1), [0, 0, 0, 255])
        // Entirely outside: nothing copied, the destination unchanged.
        let outside = ClassicVisualiser.place(picture, on: black, x: 10, y: 10)
        XCTAssertEqual(outside.pixels, black.pixels)
        let outsideTop = ClassicVisualiser.place(picture, on: black, x: -10, y: -10)
        XCTAssertEqual(outsideTop.pixels, black.pixels)
    }

    // MARK: Colours, determinism, sizes

    func testSilentSpectrumDrawsNoBar() throws {
        // Every band at 0, wide and thin: no bar, no peak, only the background and the dots (a
        // bar of height 0 once made an empty closed range and crashed).
        for count in [19, 75, 30] {
            let silent = [Float](repeating: 0, count: count)
            let drawn = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                                 bands: silent, peaks: silent, samples: [])
            for y in 0 ..< 16 {
                for x in 0 ..< 76 {
                    XCTAssertEqual(try colourIndex(drawn, x, y), x % 2 == 0 && y % 2 == 1 ? 1 : 0)
                }
            }
        }
    }

    func testFewerColoursAndDeterminism() throws {
        // Fewer than 24 colours: the missing indices are black. With 3 colours the bar of index
        // 2 + y is (20,20,20) on row 0 (index 2 exists) and black on every row below it (index
        // ≥ 3 is missing); the peak (index 23) is black too. No crash, and the size is right.
        let three = [ClassicColor](twentyFourColours.prefix(3))
        let drawn = ClassicVisualiser.render(three, mode: .spectrum,
                                             bands: [1.0], peaks: [0.75], samples: [])
        XCTAssertEqual(try pixel(drawn, 0, 0), [20, 20, 20, 255])
        XCTAssertEqual(try pixel(drawn, 0, 1), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(drawn, 0, 4), [0, 0, 0, 255])
        // The dots (index 1) and the background (index 0) still show: (4,1) is a dot, (3,0) the
        // background.
        XCTAssertEqual(try pixel(drawn, 4, 1), [10, 10, 10, 255])
        XCTAssertEqual(try pixel(drawn, 3, 0), [0, 0, 0, 255])
        XCTAssertEqual(drawn.width, 76)
        XCTAssertEqual(drawn.height, 16)

        // Determinism: the same input twice gives the same picture, byte for byte.
        let first = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                             bands: [0.25, 0.75, 1.0], peaks: [0.5, 1.0, 0.25],
                                             samples: [])
        let second = ClassicVisualiser.render(twentyFourColours, mode: .spectrum,
                                              bands: [0.25, 0.75, 1.0], peaks: [0.5, 1.0, 0.25],
                                              samples: [])
        XCTAssertEqual(first.pixels, second.pixels)
        // And a different mode gives a different picture.
        let off = ClassicVisualiser.render(twentyFourColours, mode: .off, bands: [], peaks: [],
                                           samples: [])
        XCTAssertNotEqual(first.pixels, off.pixels)
    }

    func testOutputSize() throws {
        // Every mode draws the same 76 × 16 picture, and nothing outside it.
        for mode in ClassicVisualiserMode.allCases {
            let drawn = ClassicVisualiser.render(twentyFourColours, mode: mode,
                                                 bands: [0.5, 1.0], peaks: [0.5],
                                                 samples: [0, 0.5, -1, 1])
            XCTAssertEqual(drawn.width, 76, "\(mode)")
            XCTAssertEqual(drawn.height, 16, "\(mode)")
            XCTAssertEqual(drawn.pixels.count, 4 * 76 * 16, "\(mode)")
            XCTAssertNotNil(drawn.pixel(x: 0, y: 0), "\(mode)")
            XCTAssertNotNil(drawn.pixel(x: 75, y: 15), "\(mode)")
            XCTAssertNil(drawn.pixel(x: 76, y: 0), "\(mode)")
            XCTAssertNil(drawn.pixel(x: 0, y: 16), "\(mode)")
        }
    }
}