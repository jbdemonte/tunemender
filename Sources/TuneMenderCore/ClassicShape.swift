import Foundation

// Task 075, lot C2: the main window's shade form (a 275 × 14 strip), the small visualiser of that
// strip (38 × 5), and the window shapes a skin can give it with REGION.TXT polygons.
//
// The rectangles and the cell positions come from the reference layout
// (tasks/classic-ref/packages_webamp_css_main-window.css, MIT, section "Shade View": the transport
// buttons, the position slider, the mini time at (127, 4) and the visualiser at (79, 5)); the
// polygon test follows tasks/classic-ref/packages_webamp_js_regionParser.ts and the standard
// crossing-number rule.

// MARK: - Part A: the main window's shade form

public enum ClassicMainShade {
    /// The shaded main window: 275 × 14 pixels.
    public static let size = (width: 275, height: 14)

    // MARK: Layout

    /// The control under a point of the shaded strip, or nil. The buttons and sliders are checked
    /// first (in the order the layout sheet lists them), then `titleBar` for any other point of the
    /// strip; a point outside the strip gives nil.
    public static func control(at x: Int, _ y: Int) -> ClassicMainControl? {
        let candidates: [(ClassicMainControl, ClassicRect)] = [
            (.options, optionsButton), (.minimise, minimiseButton), (.shade, shadeButton),
            (.close, closeButton), (.previous, previousButton), (.play, playButton),
            (.pause, pauseButton), (.stop, stopButton), (.next, nextButton),
            (.eject, ejectButton), (.position, positionSlider), (.time, miniTime),
        ]
        for (control, rect) in candidates where contains(rect, x: x, y: y) {
            return control
        }
        if x >= 0, x < size.width, y >= 0, y < size.height { return .titleBar }
        return nil
    }

    /// The destination rectangle of a control (the click area), or nil for a control this strip has
    /// no room for. `titleBar` is the whole strip.
    public static func frame(of control: ClassicMainControl) -> ClassicRect? {
        switch control {
        case .options: return optionsButton
        case .minimise: return minimiseButton
        case .shade: return shadeButton
        case .close: return closeButton
        case .time: return miniTime
        case .position: return positionSlider
        case .previous: return previousButton
        case .play: return playButton
        case .pause: return pauseButton
        case .stop: return stopButton
        case .next: return nextButton
        case .eject: return ejectButton
        case .titleBar: return ClassicRect(x: 0, y: 0, width: size.width, height: size.height)
        default: return nil
        }
    }

    /// The options button (the "O" of the clutter bar is not in this form).
    static let optionsButton = ClassicRect(x: 6, y: 3, width: 9, height: 9)
    /// The minimise button.
    static let minimiseButton = ClassicRect(x: 244, y: 3, width: 9, height: 9)
    /// The shade button — the restore button while shaded.
    static let shadeButton = ClassicRect(x: 254, y: 3, width: 9, height: 9)
    /// The close button.
    static let closeButton = ClassicRect(x: 264, y: 3, width: 9, height: 9)
    /// Previous / play / pause / stop / next / eject: the transport buttons of the shade form.
    static let previousButton = ClassicRect(x: 169, y: 2, width: 7, height: 10)
    static let playButton = ClassicRect(x: 176, y: 2, width: 10, height: 10)
    static let pauseButton = ClassicRect(x: 186, y: 2, width: 9, height: 10)
    static let stopButton = ClassicRect(x: 195, y: 2, width: 9, height: 10)
    static let nextButton = ClassicRect(x: 204, y: 2, width: 10, height: 10)
    static let ejectButton = ClassicRect(x: 215, y: 2, width: 10, height: 10)
    /// The position slider (17 wide; the thumb is 3 × 7).
    static let positionSlider = ClassicRect(x: 226, y: 4, width: 17, height: 7)
    /// The mini time (its click area; the five glyph cells sit inside it at x 128, 134, 139, 147,
    /// 152).
    static let miniTime = ClassicRect(x: 127, y: 4, width: 30, height: 6)
    /// The x of each of the five glyph cells of the mini time, from the reference's
    /// `.mini-time { left: 127px }` with its characters at 1, 7, 12, 20, 25.
    static let miniTimeCells = [128, 134, 139, 147, 152]
    /// Where the small visualiser picture sits when `compose` is given one.
    static let smallOrigin = (x: 79, y: 5)
    /// How far the shade thumb travels: the position rectangle is 17 wide and the thumb 3.
    static let thumbTravel = 14

    // MARK: Composing

    /// The 275 × 14 picture of the shaded strip. `small` is the 38 × 5 visualiser picture (Part B),
    /// drawn at (79, 5) when given.
    ///
    /// "Draw S at R" takes `skin.bitmap(for: S)` and copies its pixels to the destination top-left
    /// of R, clipped to the strip and to R; a missing sprite is skipped silently, as in the main
    /// window.
    public static func compose(_ skin: ClassicSkin, _ state: ClassicMainState,
                               small: ClassicBitmap? = nil) -> ClassicBitmap {
        var canvas = ClassicCanvas(width: size.width, height: size.height, opaque: true)
        draw(skin, state, small: small, in: &canvas)
        return canvas.bitmap()
    }

    /// The same strip as a record (A7): the operations that drew it and the 1× picture, which is
    /// `compose`'s bytes. The small visualiser is the one `picture` operation: it is not a sheet,
    /// so it is copied as it stands at every density.
    public static func drawing(_ skin: ClassicSkin, _ state: ClassicMainState,
                               small: ClassicBitmap? = nil) -> ClassicDrawing {
        var canvas = ClassicCanvas(width: size.width, height: size.height, opaque: true,
                                   recording: true)
        draw(skin, state, small: small, in: &canvas)
        return ClassicDrawing(width: size.width, height: size.height, ops: canvas.ops,
                              bitmap: canvas.bitmap())
    }

    /// The strip, drawn into `canvas` — the whole of `compose`'s body, recording or not as the
    /// canvas asks.
    private static func draw(_ skin: ClassicSkin, _ state: ClassicMainState, small: ClassicBitmap?,
                             in canvas: inout ClassicCanvas) {
        // The picture, filled with opaque black: (0, 0, 0, 255) per pixel. Recorded first, so a
        // replay of any part of the strip starts from the strip's own background.
        canvas.record(.fill(ClassicRect(x: 0, y: 0, width: size.width, height: size.height),
                            .opaqueBlack))

        // 1. The background.
        draw(skin, state.focused ? "MAIN_SHADE_BACKGROUND_SELECTED" : "MAIN_SHADE_BACKGROUND",
             at: ClassicRect(x: 0, y: 0, width: size.width, height: size.height), into: &canvas)

        // 2. The depressed window buttons. The shade button is drawn selected always — it is the
        // restore button of the shaded form — and selected-depressed while pressed; the options,
        // minimise and close buttons are drawn only while pressed (the background carries their
        // resting picture). The transport buttons have no picture of their own in this form.
        if let pressed = state.pressed {
            switch pressed {
            case .options:
                draw(skin, "MAIN_OPTIONS_BUTTON_DEPRESSED", at: optionsButton, into: &canvas)
            case .minimise:
                draw(skin, "MAIN_MINIMIZE_BUTTON_DEPRESSED", at: minimiseButton, into: &canvas)
            case .close:
                draw(skin, "MAIN_CLOSE_BUTTON_DEPRESSED", at: closeButton, into: &canvas)
            default:
                break
            }
        }
        draw(skin, state.pressed == .shade ? "MAIN_SHADE_BUTTON_SELECTED_DEPRESSED"
                                           : "MAIN_SHADE_BUTTON_SELECTED",
             at: shadeButton, into: &canvas)

        // 3. The position slider, only when a track is loaded — the same condition the main window
        // uses for its position thumb.
        let fraction = positionFraction(state)
        if let fraction {
            draw(skin, "MAIN_SHADE_POSITION_BACKGROUND", at: positionSlider, into: &canvas)
            let thumbX = positionSlider.x + Int((fraction * Double(thumbTravel)).rounded())
            let thumbSprite: String
            if fraction < 1.0 / 3.0 {
                thumbSprite = "MAIN_SHADE_POSITION_THUMB_LEFT"
            } else if fraction < 2.0 / 3.0 {
                thumbSprite = "MAIN_SHADE_POSITION_THUMB"
            } else {
                thumbSprite = "MAIN_SHADE_POSITION_THUMB_RIGHT"
            }
            draw(skin, thumbSprite,
                 at: ClassicRect(x: thumbX, y: positionSlider.y, width: 3, height: 7),
                 into: &canvas)
        }

        // 4. The mini time: five glyph cells of the TEXT sheet, computed exactly as the main window
        // computes its time (ClassicMainWindow.digits and its blink rule). Stopped, no time, or
        // the blink off: five spaces.
        let characters = miniTimeCharacters(state)
        for (index, cellX) in miniTimeCells.enumerated() {
            // The character folded first, as the main window's ticker does, then its glyph, the
            // space glyph as the fallback: a character without a glyph still draws a space.
            // (The mini time is digits, spaces and a minus, so the fold is the identity here.)
            let folded = ClassicGlyphs.fold(String(characters[index]))
            let character = folded.first ?? characters[index]
            let source = ClassicGlyphs.source(for: character) ?? ClassicGlyphs.source(for: " ")
            guard let source else { continue }               // no glyph at all: nothing to draw
            drawGlyph(skin, source,
                      at: ClassicRect(x: cellX, y: 4, width: ClassicGlyphs.width,
                                      height: ClassicGlyphs.height),
                      into: &canvas)
        }

        // 5. The small visualiser, when given.
        if let small {
            canvas.blit(small, source: ClassicRect(x: 0, y: 0, width: small.width, height: small.height),
                        destinationX: smallOrigin.x, destinationY: smallOrigin.y)
            canvas.record(.picture(small, x: smallOrigin.x, y: smallOrigin.y))
        }
    }

    /// The position fraction the thumb shows, or nil when no track is loaded: the main window's own
    /// rule — the dragged value while the position slider is dragged, else elapsed / duration when
    /// playing, paused or stopped-with-a-duration and the duration is known and positive.
    static func positionFraction(_ state: ClassicMainState) -> Double? {
        if state.dragging?.control == .position {
            return min(1, max(0, state.dragging?.value ?? 0))
        }
        guard state.transport != .stopped, let duration = state.duration, duration > 0 else {
            return nil
        }
        return min(1, max(0, state.elapsed / duration))
    }

    /// The five characters of the mini time, as the main window would show them: the minus sign
    /// when it shows the remaining time, then the four digits; five spaces when the main window
    /// would show nothing (stopped, no time) or blink them off (paused).
    static func miniTimeCharacters(_ state: ClassicMainState) -> [Character] {
        let spaces: [Character] = [" ", " ", " ", " ", " "]
        guard state.transport != .stopped else { return spaces }
        // The blink, as the main window does it: while paused the digits are visible on even
        // quarters of the ticker step.
        if state.transport == .paused, (state.tickerStep / 4) % 2 != 0 { return spaces }
        let shown: Double
        if state.showsRemaining, let duration = state.duration {
            shown = max(0, duration - state.elapsed)
        } else {
            shown = state.elapsed
        }
        let digits = ClassicMainWindow.digits(shown)
        let minus: Character = state.showsRemaining ? "-" : " "
        return [minus, Character(String(digits[0])), Character(String(digits[1])),
                Character(String(digits[2])), Character(String(digits[3]))]
    }

    // MARK: Drawing helpers (private)

    /// Whether a point is inside a rectangle.
    private static func contains(_ rect: ClassicRect, x: Int, y: Int) -> Bool {
        x >= rect.x && y >= rect.y && x < rect.x + rect.width && y < rect.y + rect.height
    }

    /// The sprite of a name in the skin's sheets, or nil: the same lookup `skin.bitmap(for:)`
    /// makes, kept here because the canvas blits the sheet directly and needs its sheet name and
    /// its rectangle in that sheet to record.
    private static func spriteIn(_ skin: ClassicSkin, _ name: String) -> ClassicSprite? {
        guard let sprite = ClassicSpriteCatalog.sprite(name),
              let sheet = skin.sheets[sprite.sheet],
              ClassicSpriteCatalog.fits(sprite, sheetWidth: sheet.width,
                                        sheetHeight: sheet.height) else { return nil }
        return sprite
    }

    /// "Draw S at R", as in the main window: the sprite's pixels copied to the destination
    /// top-left of R, clipped to the strip and to R's width and height; alpha copied as it is.
    /// Recorded as one `copy` of the sprite's rectangle, cut to R, in its sheet.
    private static func draw(_ skin: ClassicSkin, _ spriteName: String, at destination: ClassicRect,
                             into canvas: inout ClassicCanvas) {
        guard let sprite = spriteIn(skin, spriteName),
              let sheet = skin.sheets[sprite.sheet] else { return }
        let width = min(sprite.source.width, destination.width)
        let height = min(sprite.source.height, destination.height)
        guard width > 0, height > 0 else { return }
        let source = ClassicRect(x: sprite.source.x, y: sprite.source.y,
                                 width: width, height: height)
        canvas.blit(sheet, source: source,
                    destinationX: destination.x, destinationY: destination.y)
        canvas.record(.copy(sheet: sprite.sheet, source: source,
                            x: destination.x, y: destination.y))
    }

    /// A glyph of TEXT.BMP drawn from the sheet itself, clipped to the destination and the strip,
    /// as in the main window. Recorded as one `copy` of the glyph's cell, cut to the destination,
    /// in TEXT.
    private static func drawGlyph(_ skin: ClassicSkin, _ source: ClassicRect,
                                  at destination: ClassicRect, into canvas: inout ClassicCanvas) {
        guard let sheet = skin.sheets[.text] else { return }
        let width = min(source.width, destination.width)
        let height = min(source.height, destination.height)
        guard width > 0, height > 0 else { return }
        let patch = ClassicRect(x: source.x, y: source.y, width: width, height: height)
        // A cell that does not lie entirely in the sheet is skipped, as `cropped` skipped it: a
        // short TEXT.BMP loses the cells below it.
        guard patch.x >= 0, patch.y >= 0,
              patch.x + patch.width <= sheet.width,
              patch.y + patch.height <= sheet.height else { return }
        canvas.blit(sheet, source: patch,
                    destinationX: destination.x, destinationY: destination.y)
        canvas.record(.copy(sheet: .text, source: patch, x: destination.x, y: destination.y))
    }
}

// MARK: - Part B: the small visualiser (shade form)

extension ClassicVisualiser {
    /// The picture of the shaded strip: 38 × 5.
    public static let smallSize = (width: 38, height: 5)

    /// The row colours of a small spectrum bar, top row first: the reference's `colorssmall`.
    private static let smallBarColours = [4, 8, 11, 14, 17]

    /// The 38 × 5 picture of the shaded strip: colour 0 everywhere (no dots), then
    /// - spectrum: 38 one-pixel bars; bar i takes the maximum of the bands whose index × 38 / count
    ///   equals i; height Int((v × 5).rounded()), clamped 0…5; the pixels of a bar from row 5 − h
    ///   to 4, row y coloured [4, 8, 11, 14, 17][y]; no peaks.
    /// - oscilloscope: 38 columns, the sample at index x × count / 38, y = Int(((1 − s) / 2 × 4)
    ///   .rounded()), clamped 0…4, a vertical line from the previous column's y, colour 18.
    /// - off: colour 0 only.
    public static func renderSmall(_ colours: [ClassicColor], mode: ClassicVisualiserMode,
                                   bands: [Float], samples: [Float]) -> ClassicBitmap {
        // The picture, filled with opaque colour 0 (black); no dots in this form.
        var pixels = [UInt8](repeating: 0, count: 4 * smallSize.width * smallSize.height)
        for index in 0 ..< smallSize.width * smallSize.height {
            pixels[4 * index + 3] = 255
        }
        var canvas = SmallCanvas(width: smallSize.width, height: smallSize.height, pixels: pixels)
        switch mode {
        case .off:
            break
        case .spectrum:
            paintSmallSpectrum(colours, bands: bands, in: &canvas)
        case .oscilloscope:
            paintSmallOscilloscope(colours, samples: samples, in: &canvas)
        }
        return ClassicBitmap(width: smallSize.width, height: smallSize.height, pixels: canvas.pixels)
    }

    /// The 38 bars, each from row 5 − h to 4. An empty band array draws nothing (there is no index
    /// to take a maximum of).
    private static func paintSmallSpectrum(_ colours: [ClassicColor], bands: [Float],
                                           in canvas: inout SmallCanvas) {
        guard !bands.isEmpty else { return }
        let values = resampleSmall(bands, to: smallSize.width)
        for index in 0 ..< smallSize.width {
            let height = smallBarHeight(values[index])
            guard height > 0 else { continue }
            for y in (smallSize.height - height) ..< smallSize.height {
                paintSmall(smallBarColours[y], colours: colours, at: (x: index, y: y),
                           in: &canvas)
            }
        }
    }

    /// The bands resampled to 38: for bar i, the maximum of the bands whose index × 38 / count
    /// equals i. (The same rule as the main visualiser's resample to 19.)
    private static func resampleSmall(_ bands: [Float], to count: Int) -> [Float] {
        var resampled = [Float]()
        resampled.reserveCapacity(count)
        for bar in 0 ..< count {
            var value: Float = 0
            for index in 0 ..< bands.count where index * count / bands.count == bar {
                value = max(value, bands[index])
            }
            resampled.append(value)
        }
        return resampled
    }

    /// The height of a small bar: Int((value × 5).rounded()), clamped 0…5 — the same rule as the
    /// main visualiser's barHeight, at a height of 5 instead of 16.
    private static func smallBarHeight(_ value: Float) -> Int {
        let finite = value.isFinite ? value : 0
        let clamped = min(1, max(0, finite))
        return Int(min(5, max(0, (clamped * 5).rounded())))
    }

    /// The 38 columns of the small oscilloscope: the sample at index x × count / 38, a vertical
    /// line from the previous column's row to this one, colour 18. The first column draws only its
    /// own pixel. No samples: nothing.
    private static func paintSmallOscilloscope(_ colours: [ClassicColor], samples: [Float],
                                               in canvas: inout SmallCanvas) {
        guard !samples.isEmpty else { return }
        var previous: Int? = nil
        for x in 0 ..< smallSize.width {
            let index = x * samples.count / smallSize.width
            guard index < samples.count else { break }
            let row = smallOscilloscopeRow(samples[index])
            var from = row
            var to = row
            if let previous {
                from = min(previous, row)
                to = max(previous, row)
            }
            for y in from...to {
                paintSmall(18, colours: colours, at: (x: x, y: y), in: &canvas)
            }
            previous = row
        }
    }

    /// The row of a small oscilloscope sample: Int(((1 − sample) / 2 × 4).rounded()), clamped
    /// 0…4 — the same rule as the main visualiser's oscilloscopeRow, at 4 rows instead of 15.
    private static func smallOscilloscopeRow(_ sample: Float) -> Int {
        let finite = sample.isFinite ? sample : 0
        let clamped = min(1, max(-1, finite))
        return Int(min(4, max(0, ((1 - clamped) / 2 * 4).rounded())))
    }

    // MARK: The canvas (private)

    /// The picture being drawn: the pixels plus the size the writers clip to.
    private struct SmallCanvas {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    /// The colour of palette index `index`: the skin's colour, black when the array is shorter.
    private static func smallColour(_ colours: [ClassicColor], _ index: Int) -> ClassicColor {
        guard index >= 0, index < colours.count else {
            return ClassicColor(red: 0, green: 0, blue: 0)
        }
        return colours[index]
    }

    /// One palette index written at a point, clipped to the canvas, alpha 255.
    private static func paintSmall(_ index: Int, colours: [ClassicColor], at point: (x: Int, y: Int),
                                   in canvas: inout SmallCanvas) {
        guard point.x >= 0, point.y >= 0, point.x < canvas.width, point.y < canvas.height else {
            return
        }
        let color = smallColour(colours, index)
        let at = 4 * (point.y * canvas.width + point.x)
        canvas.pixels[at] = color.red
        canvas.pixels[at + 1] = color.green
        canvas.pixels[at + 2] = color.blue
        canvas.pixels[at + 3] = 255
    }
}

// MARK: - Part C: window shapes

public enum ClassicShape {
    /// A mask of width × height booleans, row by row from the top: true where the pixel's centre
    /// (x + 0.5, y + 0.5) lies inside at least one polygon (each polygon tested with the
    /// even-odd rule). nil when there are no polygons (no shape: the whole rectangle).
    ///
    /// The coordinates are widened to `Double` first: a skin can give points up to ±4096 and the
    /// crossing products must not overflow. A degenerate polygon (all points on a line) contains
    /// nothing — every crossing of such a polygon cancels out.
    public static func mask(_ polygons: [[ClassicPoint]], width: Int, height: Int) -> [Bool]? {
        // A polygon of fewer than three points encloses nothing: as the reference's parser, it is
        // left out, and with no polygon left there is no shape.
        let polygons = polygons.filter { $0.count >= 3 }
        guard !polygons.isEmpty else { return nil }
        guard width > 0, height > 0 else { return [] }
        var mask = [Bool](repeating: false, count: width * height)
        let centres = polygons.map { polygon -> [(x: Double, y: Double)] in
            polygon.map { point in (x: Double(point.x), y: Double(point.y)) }
        }
        for y in 0 ..< height {
            let cy = Double(y) + 0.5
            for x in 0 ..< width {
                let cx = Double(x) + 0.5
                for polygon in centres where contains(polygon, x: cx, y: cy) {
                    mask[y * width + x] = true
                    break
                }
            }
        }
        return mask
    }

    /// The crossing-number test on one polygon: the edges from point i to point i + 1 and the last
    /// back to the first, the rows half-open (y0 ≤ y < y1 or y1 ≤ y < y0) and the crossing's x
    /// counted only when it is strictly right of the point — a centre exactly on an edge or on a
    /// vertex is therefore not inside. Fewer than three points: nothing.
    private static func contains(_ polygon: [(x: Double, y: Double)], x: Double, y: Double) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var index = 0
        while index < polygon.count {
            let next = (index + 1) % polygon.count
            let (x0, y0) = (polygon[index].x, polygon[index].y)
            let (x1, y1) = (polygon[next].x, polygon[next].y)
            // The edge straddles the point's row: y0 ≤ y < y1 or y1 ≤ y < y0.
            let straddles = (y0 <= y && y < y1) || (y1 <= y && y < y0)
            if straddles {
                // The crossing's x, compared with the point's x (a vertical edge has x0 == x1).
                let crossing = x0 + (y - y0) * (x1 - x0) / (y1 - y0)
                if crossing > x {
                    inside.toggle()
                }
            }
            index += 1
        }
        return inside
    }

    /// The bitmap with alpha set to 0 where the mask is false. The mask must have width × height
    /// entries; otherwise the bitmap is returned unchanged.
    public static func apply(_ mask: [Bool], to bitmap: ClassicBitmap) -> ClassicBitmap {
        guard mask.count == bitmap.width * bitmap.height else { return bitmap }
        var pixels = bitmap.pixels
        for index in 0 ..< mask.count where !mask[index] {
            pixels[4 * index + 3] = 0
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }

    /// The same mask on a picture at `density`: the mask is the window's, `maskWidth × maskHeight`
    /// cells in skin pixels, and `origin` is the top-left, in skin pixels, of the picture within
    /// the window — so a tile or a patch takes the right part of the mask, cell
    /// `(origin.y + y) × maskWidth + origin.x + x` for the picture's skin pixel (x, y). A cell of
    /// the mask that is false sets the alpha of its c × c square to 0 only (the three other bytes
    /// are kept, so HD detail stays); cells outside the mask, and the pixels of a picture whose
    /// width or height is not a multiple of c, leave their pixels as they are.
    ///
    /// The mask must have `maskWidth × maskHeight` entries, as `apply(_:to:)` asks for the
    /// picture's: otherwise the picture is returned unchanged. `density: 1, origin: (0, 0)` with
    /// `maskWidth` and `maskHeight` the picture's size gives exactly what `apply(_:to:)` gives.
    public static func apply(_ mask: [Bool], maskWidth: Int, maskHeight: Int,
                             to bitmap: ClassicBitmap, density: Int = 1,
                             origin: (x: Int, y: Int) = (0, 0)) -> ClassicBitmap {
        let c = max(1, density)
        let (cells, overflow) = maskWidth.multipliedReportingOverflow(by: maskHeight)
        guard maskWidth >= 0, maskHeight >= 0, !overflow, mask.count == cells,
              classicOverlap(origin.x, bitmap.width / c, within: maskWidth) != nil,
              classicOverlap(origin.y, bitmap.height / c, within: maskHeight) != nil else {
            return bitmap
        }
        var pixels = bitmap.pixels
        pixels.withUnsafeMutableBytes { bytes in
            apply(mask, maskWidth: maskWidth, maskHeight: maskHeight, to: bytes,
                  width: bitmap.width, height: bitmap.height, density: density, origin: origin)
        }
        return ClassicBitmap(width: bitmap.width, height: bitmap.height, pixels: pixels)
    }

    /// The same mask applied in place over `bytes`, a picture of `width` × `height` pixels of four
    /// bytes, row by row from the top: a tile's or a patch's own storage, so nothing is copied
    /// (task 084, B2). A mask of the wrong length, or bytes too few for the picture, leave it as
    /// it is.
    public static func apply(_ mask: [Bool], maskWidth: Int, maskHeight: Int,
                             to bytes: UnsafeMutableRawBufferPointer, width: Int, height: Int,
                             density: Int = 1, origin: (x: Int, y: Int) = (0, 0)) {
        let c = max(1, density)
        let columns = width / c
        let rows = height / c
        let (cells, overflow) = maskWidth.multipliedReportingOverflow(by: maskHeight)
        guard maskWidth >= 0, maskHeight >= 0, !overflow, mask.count == cells,
              classicHolds(bytes, width: width, height: height),
              let windowColumns = classicOverlap(origin.x, columns, within: maskWidth),
              let windowRows = classicOverlap(origin.y, rows, within: maskHeight) else {
            return
        }
        // The window's cells the picture covers: windowX - origin.x is the picture's column, and
        // the cell index is below mask.count.
        for windowY in windowRows {
            let y = windowY - origin.y
            for windowX in windowColumns {
                let x = windowX - origin.x
                let cell = windowY * maskWidth + windowX
                guard !mask[cell] else { continue }
                // The c × c square of this skin pixel: its alpha only.
                let baseX = x * c
                let baseY = y * c
                for row in baseY ..< baseY + c {
                    let lineStart = row * width
                    for column in baseX ..< baseX + c {
                        bytes[4 * (lineStart + column) + 3] = 0
                    }
                }
            }
        }
    }

    /// The mask of a skin for a window: `.normal` 275 × 116, `.windowShade` 275 × 14,
    /// `.equalizer` 275 × 116, `.equalizerShade` 275 × 14; nil when the skin gives no region for
    /// it.
    public static func mask(_ skin: ClassicSkin, _ mode: ClassicRegionMode) -> [Bool]? {
        guard let polygons = skin.regions[mode] else { return nil }
        let size: (width: Int, height: Int)
        switch mode {
        case .normal, .equalizer:
            size = (275, 116)
        case .windowShade, .equalizerShade:
            size = (275, 14)
        }
        return mask(polygons, width: size.width, height: size.height)
    }
}