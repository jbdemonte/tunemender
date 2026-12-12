import Foundation

/// The small visualiser of a Classic ("webamp") skin: the 76 × 16 picture drawn at (24, 43) of the
/// main window, from the bands, peaks and samples the app computes from what it hears
/// (`Spectrum.swift`). Pure and deterministic: the colours come from the skin
/// (`ClassicSkin.visualizer`, always 24 colours), and the picture is one array of 4 bytes per
/// pixel, every pixel opaque.
///
/// The colour meaning is the classic one: 0 background, 1 grid dots, 2…17 analyser rows from the
/// top row (2) to the bottom row (17), 18…22 oscilloscope, 23 analyser peaks.

// MARK: - The mode

/// What the small visualiser shows.
public enum ClassicVisualiserMode: String, CaseIterable, Equatable, Sendable {
    case spectrum, oscilloscope, off
}

// MARK: - The visualiser

public enum ClassicVisualiser {
    /// Where the picture sits in the main window.
    public static let origin = (x: 24, y: 43)
    /// The picture's size.
    public static let size = (width: 76, height: 16)
    /// 19 wide bars (3 pixels and a 1-pixel gap) or 75 thin bars (1 pixel each).
    public static let wideBars = 19
    public static let thinBars = 75

    // MARK: Rendering

    /// The 76 × 16 picture: background, then the dots, then the drawing.
    ///
    /// - `colours`: the 24 colours of the skin; a shorter array leaves the missing indices black.
    /// - `mode`: `.off` draws nothing over the background and the dots.
    /// - `bands`, `peaks`: 0…1 each; their count chooses wide (19) or thin (75) bars; any other
    ///   count is resampled to 19 by taking, for bar i, the maximum of the bands whose index × 19 /
    ///   count equals i. `peaks` follows `bands` bar for bar; a missing peak draws no peak.
    /// - `samples`: −1…1, any count; used by the oscilloscope only.
    public static func render(_ colours: [ClassicColor], mode: ClassicVisualiserMode,
                              bands: [Float], peaks: [Float], samples: [Float]) -> ClassicBitmap {
        // The picture, filled with opaque black; the background and the dots are written over it.
        var pixels = [UInt8](repeating: 0, count: 4 * size.width * size.height)
        for index in 0 ..< size.width * size.height {
            pixels[4 * index + 3] = 255
        }
        var canvas = Canvas(width: size.width, height: size.height, pixels: pixels)
        paintBackground(colours, in: &canvas)
        switch mode {
        case .off:
            break
        case .spectrum:
            paintSpectrum(colours, bands: bands, peaks: peaks, in: &canvas)
        case .oscilloscope:
            paintOscilloscope(colours, samples: samples, in: &canvas)
        }
        return ClassicBitmap(width: size.width, height: size.height, pixels: canvas.pixels)
    }

    /// The bitmap with `picture` copied over it at (x, y), clipped; pixels of `picture` whose alpha
    /// is 0 are skipped. Pure: returns a new bitmap, `bitmap` is not touched.
    ///
    /// At `density` d the destination is d times the size of the window in skin pixels and `picture`
    /// is the 1× picture: `x` and `y` stay in window skin pixels and every pixel of the picture
    /// covers a d × d square of the destination, so `place(picture, on: window, x: x, y: y,
    /// density: d)` gives the same pixels as `expand(place(picture, on: window, x: x, y: y), by: d)`
    /// did. `density: 1` is today's call.
    public static func place(_ picture: ClassicBitmap, on bitmap: ClassicBitmap,
                             x: Int, y: Int, density: Int = 1) -> ClassicBitmap {
        var pixels = bitmap.pixels
        pixels.withUnsafeMutableBytes { bytes in
            place(picture, on: bytes, width: bitmap.width, height: bitmap.height, x: x, y: y,
                  density: density)
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }

    /// The same placing done in place over `bytes`, a picture of `width` × `height` pixels of four
    /// bytes, row by row from the top: the visualiser patch's own storage, so nothing is copied
    /// (task 084, B2). Bytes too few for the picture are left as they are.
    public static func place(_ picture: ClassicBitmap, on bytes: UnsafeMutableRawBufferPointer,
                             width: Int, height: Int, x: Int, y: Int, density: Int = 1) {
        let c = max(1, density)
        guard classicHolds(bytes, width: width, height: height) else { return }
        // The skin pixels of the destination, the last one cut when its width or height is not a
        // multiple of c; the picture's columns and rows that land on them, without overflow.
        let skinWidth = width / c + (width % c == 0 ? 0 : 1)
        let skinHeight = height / c + (height % c == 0 ? 0 : 1)
        guard let columns = classicOverlap(x, picture.width, within: skinWidth),
              let lines = classicOverlap(y, picture.height, within: skinHeight) else { return }
        let left = columns.lowerBound * c
        let top = lines.lowerBound * c
        let right = min(columns.upperBound, width / c) == columns.upperBound
            ? columns.upperBound * c : width
        let bottom = min(lines.upperBound, height / c) == lines.upperBound
            ? lines.upperBound * c : height
        picture.pixels.withUnsafeBufferPointer { from in
            for row in top ..< bottom {
                // The picture's row and column: a destination pixel is in the square of the skin
                // pixel it divides by c, and the picture starts at the skin pixel (x, y).
                let sourceRow = row / c - y
                for column in left ..< right {
                    let sourceColumn = column / c - x
                    let source = 4 * (sourceRow * picture.width + sourceColumn)
                    guard source + 3 < from.count else { continue }
                    // A pixel of the picture whose alpha is 0 is skipped: the destination keeps
                    // what it had.
                    guard from[source + 3] != 0 else { continue }
                    let destination = 4 * (row * width + column)
                    bytes[destination] = from[source]
                    bytes[destination + 1] = from[source + 1]
                    bytes[destination + 2] = from[source + 2]
                    bytes[destination + 3] = from[source + 3]
                }
            }
        }
    }

    // MARK: The background

    /// Colour 0 everywhere, then the grid dots of colour 1: a dot at every pixel with x even and
    /// y odd.
    private static func paintBackground(_ colours: [ClassicColor], in canvas: inout Canvas) {
        for y in 0 ..< canvas.height {
            for x in 0 ..< canvas.width {
                let dot = x % 2 == 0 && y % 2 == 1
                paint(dot ? 1 : 0, colours: colours, at: (x: x, y: y), in: &canvas)
            }
        }
    }

    // MARK: The analyser

    /// The bars, then the peaks over them. The bar width follows the band count: 19 bands are the
    /// wide bars, 75 the thin ones, any other count is resampled to 19.
    private static func paintSpectrum(_ colours: [ClassicColor], bands: [Float], peaks: [Float],
                                      in canvas: inout Canvas) {
        let wide = bands.count != thinBars
        let values = wide && bands.count != wideBars ? resample(bands, to: wideBars) : bands
        let barCount = wide ? wideBars : thinBars
        for index in 0 ..< barCount {
            let height = barHeight(values[index])
            let span = wide ? (4 * index)...(4 * index + 2) : index...index
            // The bar: rows 16 − h … 15, the pixel of row y taking colour 2 + y; none when h is 0.
            for y in (16 - height) ..< 16 {
                for x in span {
                    paint(2 + y, colours: colours, at: (x: x, y: y), in: &canvas)
                }
            }
            // The peak, after the bar: row 16 − p across the bar's width, colour 23, when p ≥ 1.
            guard index < peaks.count else { continue }
            let peak = barHeight(peaks[index])
            guard peak >= 1 else { continue }
            for x in span {
                paint(23, colours: colours, at: (x: x, y: 16 - peak), in: &canvas)
            }
        }
    }

    /// The bands resampled to `wideBars`: for bar i, the maximum of the bands whose index ×
    /// `wideBars` / count equals i. The count is never 0 or `wideBars` here — those keep their own
    /// bar width.
    private static func resample(_ bands: [Float], to wideBars: Int) -> [Float] {
        var resampled = [Float]()
        resampled.reserveCapacity(wideBars)
        for bar in 0 ..< wideBars {
            var value: Float = 0
            for index in 0 ..< bands.count where index * wideBars / bands.count == bar {
                value = max(value, bands[index])
            }
            resampled.append(value)
        }
        return resampled
    }

    /// The height of a bar or a peak: Int((value × 16).rounded()), clamped 0…16.
    private static func barHeight(_ value: Float) -> Int {
        let finite = value.isFinite ? value : 0
        let clamped = min(1, max(0, finite))
        return Int(min(16, max(0, (clamped * 16).rounded())))
    }

    // MARK: The oscilloscope

    /// 75 columns x = 0…74; the column takes the sample at index x × samples.count / 75 (none: the
    /// column is skipped) and draws a vertical line from the previous column's row to this one —
    /// the first column draws only its own pixel. Every pixel of row r takes colour 18 + band(r),
    /// the reference's `colorIndex` (VisPainter.ts).
    private static func paintOscilloscope(_ colours: [ClassicColor], samples: [Float],
                                          in canvas: inout Canvas) {
        guard !samples.isEmpty else { return }
        var previous: Int? = nil
        for x in 0 ..< thinBars {
            let index = x * samples.count / thinBars
            guard index < samples.count else { break }
            let row = oscilloscopeRow(samples[index])
            var from = row
            var to = row
            if let previous {
                from = min(previous, row)
                to = max(previous, row)
            }
            for y in from...to {
                paint(18 + oscilloscopeBand(y), colours: colours, at: (x: x, y: y), in: &canvas)
            }
            previous = row
        }
    }

    /// The row of a sample: Int(((1 − sample) / 2 × 15).rounded()), clamped 0…15.
    private static func oscilloscopeRow(_ sample: Float) -> Int {
        let finite = sample.isFinite ? sample : 0
        let clamped = min(1, max(-1, finite))
        return Int(min(15, max(0, ((1 - clamped) / 2 * 15).rounded())))
    }

    /// The colour band of a row, as in the reference's `colorIndex`: 4 for r ≥ 14, 3 for r ≥ 12,
    /// 2 for r ≥ 10, 1 for r ≥ 8, 0 for r ≥ 6, 1 for r ≥ 4, 2 for r ≥ 2, else 3.
    private static func oscilloscopeBand(_ row: Int) -> Int {
        if row >= 14 { return 4 }
        if row >= 12 { return 3 }
        if row >= 10 { return 2 }
        if row >= 8 { return 1 }
        if row >= 6 { return 0 }
        if row >= 4 { return 1 }
        if row >= 2 { return 2 }
        return 3
    }

    // MARK: The canvas (private)

    /// The picture being drawn: the pixels plus the size the writers clip to.
    private struct Canvas {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    /// The colour of palette index `index`: the skin's colour, black when the array is shorter.
    private static func colour(_ colours: [ClassicColor], _ index: Int) -> ClassicColor {
        guard index >= 0, index < colours.count else {
            return ClassicColor(red: 0, green: 0, blue: 0)
        }
        return colours[index]
    }

    /// One palette index written at a point, clipped to the canvas, alpha 255.
    private static func paint(_ index: Int, colours: [ClassicColor], at point: (x: Int, y: Int),
                              in canvas: inout Canvas) {
        guard point.x >= 0, point.y >= 0, point.x < canvas.width, point.y < canvas.height else {
            return
        }
        let color = colour(colours, index)
        let at = 4 * (point.y * canvas.width + point.x)
        canvas.pixels[at] = color.red
        canvas.pixels[at + 1] = color.green
        canvas.pixels[at + 2] = color.blue
        canvas.pixels[at + 3] = 255
    }
}