import Foundation

// The equaliser window of a Classic ("webamp") skin: 275 × 116 pixels (275 × 14 when shaded),
// laid out, composed in Core and mapped to controls, as in ClassicMainWindow. Everything here is
// pure and deterministic: the app only scales the picture (nearest neighbour) and routes clicks.
//
// The rectangles come from the reference's layout sheet
// (tasks/classic-ref/packages_webamp_css_equalizer-window.css, MIT). The sliders drive TuneMender's
// real ten-band equaliser (Equaliser.swift: gains and preamp in dB, ±Equaliser.range); the app
// converts. This file works with fractions 0…1, where 0.5 is 0 dB.

// MARK: - Controls

/// The clickable parts of the equaliser window.
public enum ClassicEqualiserControl: Equatable, Hashable, Sendable {
    case titleBar, shade, close, on, auto, presets, preamp, band(Int)
    case shadeVolume, shadeBalance
}

// MARK: - State

/// What the equaliser window shows at a moment.
public struct ClassicEqualiserState: Equatable, Sendable {
    public var focused = true
    public var shaded = false
    public var on = false
    public var auto = false                        // lit while the album playing keeps its own setting
    public var preamp: Double = 0.5                // 0…1, 0.5 = 0 dB
    public var bands: [Double] = Array(repeating: 0.5, count: 10)   // 0…1 each
    public var volume: Double = 1                  // shade form only, 0…1
    public var balance: Double = 0                 // shade form only, −1…1
    public var pressed: ClassicEqualiserControl? = nil
    /// The slider held while dragged: its thumb is drawn selected.
    public var dragging: ClassicEqualiserControl? = nil
    public init() {}
}

// MARK: - The window

public enum ClassicEqualiserWindow {
    public static let size = (width: 275, height: 116)
    public static let shadeHeight = 14

    // MARK: Layout (destination rectangles, pixels from the top-left of the window)

    /// Title bar: the top 14 pixels, also the whole shaded window.
    private static let titleBar = ClassicRect(x: 0, y: 0, width: 275, height: 14)
    /// Shade button (the restore button while shaded).
    private static let shadeButton = ClassicRect(x: 254, y: 3, width: 9, height: 9)
    /// Close button.
    private static let closeButton = ClassicRect(x: 264, y: 3, width: 9, height: 9)
    /// On button.
    private static let onButton = ClassicRect(x: 14, y: 18, width: 26, height: 12)
    /// Auto button (lit while the album playing keeps its own setting).
    private static let autoButton = ClassicRect(x: 40, y: 18, width: 32, height: 12)
    /// Presets button.
    private static let presetsButton = ClassicRect(x: 217, y: 18, width: 44, height: 12)
    /// The graph (not a control).
    private static let graph = ClassicRect(x: 86, y: 17, width: 113, height: 19)
    /// The preamp slider.
    private static let preampSlider = ClassicRect(x: 21, y: 38, width: 14, height: 63)
    /// Band i (0…9): 78 + 18 × i.
    private static func bandSlider(_ band: Int) -> ClassicRect {
        ClassicRect(x: 78 + 18 * band, y: 38, width: 14, height: 63)
    }
    /// The volume slider of the shade form.
    private static let shadeVolumeSlider = ClassicRect(x: 61, y: 4, width: 97, height: 6)
    /// The balance slider of the shade form.
    private static let shadeBalanceSlider = ClassicRect(x: 164, y: 4, width: 43, height: 6)

    /// The travel of the preamp and band thumbs: 51 pixels, the thumb 11 tall in the 63-tall track.
    private static let thumbTravel = 51

    // MARK: Frames and hit testing

    /// The destination rectangle of a control, or nil when the control does not exist in that
    /// form: the full-form controls (on, auto, presets, preamp, band) have no rectangle while
    /// shaded, and the shade-form controls (shadeVolume, shadeBalance) none otherwise. A band
    /// index outside 0…9 has no rectangle either.
    public static func frame(of control: ClassicEqualiserControl, shaded: Bool) -> ClassicRect? {
        switch control {
        case .titleBar:
            return titleBar
        case .shade:
            return shadeButton
        case .close:
            return closeButton
        case .on:
            return shaded ? nil : onButton
        case .auto:
            return shaded ? nil : autoButton
        case .presets:
            return shaded ? nil : presetsButton
        case .preamp:
            return shaded ? nil : preampSlider
        case .band(let band):
            guard (0...9).contains(band) else { return nil }
            return shaded ? nil : bandSlider(band)
        case .shadeVolume:
            return shaded ? shadeVolumeSlider : nil
        case .shadeBalance:
            return shaded ? shadeBalanceSlider : nil
        }
    }

    /// The control under a point of the window, or nil. Order of priority: buttons and sliders
    /// first, then `titleBar` for the points of the window that no other control takes (the whole
    /// shaded form is title bar), else nil. The graph is not a control.
    public static func control(at x: Int, _ y: Int, shaded: Bool) -> ClassicEqualiserControl? {
        // The rectangles do not overlap, so the order only matters for points they share
        // corners with (there are none).
        let candidates: [(ClassicEqualiserControl, ClassicRect)]
        if shaded {
            candidates = [
                (.shade, shadeButton), (.close, closeButton),
                (.shadeVolume, shadeVolumeSlider), (.shadeBalance, shadeBalanceSlider),
            ]
        } else {
            var full: [(ClassicEqualiserControl, ClassicRect)] = [
                (.shade, shadeButton), (.close, closeButton), (.on, onButton), (.auto, autoButton),
                (.presets, presetsButton), (.preamp, preampSlider),
            ]
            for band in 0...9 {
                full.append((.band(band), bandSlider(band)))
            }
            candidates = full
        }
        for (control, rect) in candidates where contains(rect, x: x, y: y) {
            return control
        }
        if y >= 0, y < titleBar.height, x >= 0, x < titleBar.width { return .titleBar }
        return nil
    }

    /// The value a slider takes at a point: the preamp and the bands follow y (top = 1, bottom =
    /// 0), clamped, with a snap to 0.5 within ±0.04; the shade volume and balance follow x like
    /// the main window's (balance with a snap to 0 within ±0.08). Nil for the other controls.
    public static func sliderValue(_ control: ClassicEqualiserControl, x: Int, y: Int) -> Double? {
        switch control {
        case .preamp:
            return verticalValue(y, in: preampSlider)
        case .band(let band):
            guard (0...9).contains(band) else { return nil }
            return verticalValue(y, in: bandSlider(band))
        case .shadeVolume:
            let rect = shadeVolumeSlider
            let value = Double(x - rect.x) / Double(rect.width)
            return min(1, max(0, value))
        case .shadeBalance:
            let rect = shadeBalanceSlider
            let value = Double(x - rect.x) / Double(rect.width) * 2 - 1
            let clamped = min(1, max(-1, value))
            return abs(clamped) <= 0.08 ? 0 : clamped
        default:
            return nil
        }
    }

    // MARK: The pure pieces

    /// The frame of the slider background: 0…27 = Int((value × 27).rounded()), clamped.
    public static func sliderFrame(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        // Clamp the Double before the Int conversion: a huge value would otherwise overflow.
        let scaled = min(27, max(0, (value * 27).rounded()))
        return Int(scaled)
    }

    /// The thumb's top: 38 + Int(((1 − value) × 51).rounded()), clamped to 38…89.
    public static func thumbY(_ value: Double) -> Int {
        guard value.isFinite else { return 38 }
        // Clamp the Double before the Int conversion: a huge value would otherwise overflow.
        let offset = min(Double(thumbTravel), max(0, ((1 - value) * Double(thumbTravel)).rounded()))
        return 38 + Int(offset)
    }

    /// The 109 heights of the curve (x = 0…108 inside the graph), each 0…18, from a natural cubic
    /// spline through the ten points (12 × i, (1 − bands[i]) × 18). Band values outside 0…1 are
    /// taken at their clamp. Fewer than two bands give a flat curve at 9.
    public static func curve(_ bands: [Double]) -> [Int] {
        let points = splinePoints(bands)
        guard points.count >= 2 else { return Array(repeating: 9, count: 109) }
        let secondDerivatives = naturalSplineSecondDerivatives(points)
        var heights = [Int]()
        heights.reserveCapacity(109)
        for x in 0...108 {
            let y = evaluateSpline(points, secondDerivatives: secondDerivatives, at: Double(x))
            // Round, then clamp the Double before the Int conversion.
            heights.append(Int(min(18, max(0, y.rounded()))))
        }
        return heights
    }

    // MARK: Composing

    /// The whole window as one picture: one array of 275 × 116 × 4 bytes (or 275 × 14 when
    /// shaded), written into once, no per-pixel objects. "Draw S at R" takes `skin.bitmap(for: S)`
    /// and copies its pixels to the destination top-left of R, clipped to the window and to R; a
    /// missing sprite (or one that does not fit the sheet) is skipped silently, never scaled.
    public static func compose(_ skin: ClassicSkin, _ state: ClassicEqualiserState) -> ClassicBitmap {
        var canvas = ClassicCanvas(width: size.width, height: canvasHeight(state), opaque: true)
        draw(skin, state, in: &canvas)
        return canvas.bitmap()
    }

    /// The same window as a record (A7): the operations that drew it and the 1× picture, which is
    /// `compose`'s bytes. The curve of the graph is one `points` operation.
    public static func drawing(_ skin: ClassicSkin, _ state: ClassicEqualiserState) -> ClassicDrawing {
        var canvas = ClassicCanvas(width: size.width, height: canvasHeight(state), opaque: true,
                                   recording: true)
        draw(skin, state, in: &canvas)
        return ClassicDrawing(width: size.width, height: canvasHeight(state), ops: canvas.ops,
                              bitmap: canvas.bitmap())
    }

    /// The height of the picture: 116 full, 14 shaded.
    private static func canvasHeight(_ state: ClassicEqualiserState) -> Int {
        state.shaded ? shadeHeight : size.height
    }

    /// The window, drawn into `canvas` — the whole of `compose`'s body, recording or not as the
    /// canvas asks.
    private static func draw(_ skin: ClassicSkin, _ state: ClassicEqualiserState,
                             in canvas: inout ClassicCanvas) {
        // The picture, filled with opaque black: (0, 0, 0, 255) per pixel. Recorded first, so a
        // replay of any part of the window starts from the window's own background.
        canvas.record(.fill(ClassicRect(x: 0, y: 0, width: canvas.width, height: canvas.height),
                            .opaqueBlack))
        if state.shaded {
            composeShade(skin, state, in: &canvas)
        } else {
            composeFull(skin, state, in: &canvas)
        }
    }

    /// The full form, in the order of the spec.
    private static func composeFull(_ skin: ClassicSkin, _ state: ClassicEqualiserState,
                                    in canvas: inout ClassicCanvas) {
        // 1. The background.
        draw(skin, "EQ_WINDOW_BACKGROUND", at: ClassicRect(x: 0, y: 0, width: size.width, height: size.height),
             in: &canvas)

        // 2. The title bar, then the pressed window buttons.
        draw(skin, state.focused ? "EQ_TITLE_BAR_SELECTED" : "EQ_TITLE_BAR", at: titleBar,
             in: &canvas)
        if let pressed = state.pressed {
            switch pressed {
            case .close:
                draw(skin, "EQ_CLOSE_BUTTON_ACTIVE", at: closeButton, in: &canvas)
            case .shade:
                // As the reference: the EQ_EX picture, else the one in EQMAIN for skins without it.
                let name = skin.bitmap(for: "EQ_MAXIMIZE_BUTTON_ACTIVE") != nil
                    ? "EQ_MAXIMIZE_BUTTON_ACTIVE" : "EQ_MAXIMIZE_BUTTON_ACTIVE_FALLBACK"
                draw(skin, name, at: shadeButton, in: &canvas)
            default:
                break
            }
        }

        // 3. On and auto: the base sprite, `_SELECTED` when on, the pressed variants while
        // pressed. Auto is lit while the album playing keeps its own setting.
        drawToggleButton(skin, base: "EQ_ON_BUTTON", on: state.on, pressed: state.pressed == .on,
                         at: onButton, in: &canvas)
        drawToggleButton(skin, base: "EQ_AUTO_BUTTON", on: state.auto,
                         pressed: state.pressed == .auto, at: autoButton, in: &canvas)

        // 4. Presets: the base sprite, `_SELECTED` while pressed.
        draw(skin, state.pressed == .presets ? "EQ_PRESETS_BUTTON_SELECTED" : "EQ_PRESETS_BUTTON",
             at: presetsButton, in: &canvas)

        // 5. The graph: its background, then the preamp line, then the curve.
        draw(skin, "EQ_GRAPH_BACKGROUND", at: graph, in: &canvas)
        let preamp = clampedUnit(state.preamp)
        draw(skin, "EQ_PREAMP_LINE",
             at: ClassicRect(x: graph.x, y: graph.y + Int(((1 - preamp) * 18).rounded()),
                             width: graph.width, height: 1),
             in: &canvas)
        drawCurve(skin, curve(state.bands), in: &canvas)

        // 6. The preamp and each band: the slider background frame, then the thumb.
        drawSlider(skin, value: preamp, at: preampSlider,
                   dragging: state.dragging == .preamp, in: &canvas)
        for band in 0..<10 {
            let value = band < state.bands.count ? clampedUnit(state.bands[band]) : 0.5
            drawSlider(skin, value: value, at: bandSlider(band),
                       dragging: state.dragging == .band(band), in: &canvas)
        }
    }

    /// The shade form, in the order of the spec.
    private static func composeShade(_ skin: ClassicSkin, _ state: ClassicEqualiserState,
                                     in canvas: inout ClassicCanvas) {
        // The background: the whole 275 × 14 strip.
        draw(skin, state.focused ? "EQ_SHADE_BACKGROUND_SELECTED" : "EQ_SHADE_BACKGROUND",
             at: titleBar, in: &canvas)
        // The buttons: close (`_ACTIVE` while pressed) and shade (the restore button).
        draw(skin, state.pressed == .close ? "EQ_SHADE_CLOSE_BUTTON_ACTIVE" : "EQ_SHADE_CLOSE_BUTTON",
             at: closeButton, in: &canvas)
        if state.pressed == .shade {
            // Shaded, the button restores: the reference shows the minimise picture pressed.
            draw(skin, "EQ_MINIMIZE_BUTTON_ACTIVE", at: shadeButton, in: &canvas)
        }
        // The volume thumb: left, centre or right by the volume.
        let volume = clampedUnit(state.volume)
        let volumeName: String
        if volume < 1.0 / 3.0 {
            volumeName = "EQ_SHADE_VOLUME_SLIDER_LEFT"
        } else if volume < 2.0 / 3.0 {
            volumeName = "EQ_SHADE_VOLUME_SLIDER_CENTER"
        } else {
            volumeName = "EQ_SHADE_VOLUME_SLIDER_RIGHT"
        }
        let volumeX = shadeVolumeSlider.x + Int((volume * 94).rounded())
        draw(skin, volumeName,
             at: ClassicRect(x: volumeX, y: shadeVolumeSlider.y, width: 3, height: 7),
             in: &canvas)
        // The balance thumb: left, centre or right by the balance.
        let balance = min(1, max(-1, state.balance))
        let balanceName: String
        if balance < -1.0 / 3.0 {
            balanceName = "EQ_SHADE_BALANCE_SLIDER_LEFT"
        } else if balance <= 1.0 / 3.0 {
            balanceName = "EQ_SHADE_BALANCE_SLIDER_CENTER"
        } else {
            balanceName = "EQ_SHADE_BALANCE_SLIDER_RIGHT"
        }
        let balanceX = shadeBalanceSlider.x + Int((((balance + 1) / 2) * 40).rounded())
        draw(skin, balanceName,
             at: ClassicRect(x: balanceX, y: shadeBalanceSlider.y, width: 3, height: 7),
             in: &canvas)
    }

    // MARK: Drawing helpers (private)

    /// A value taken into 0…1 (a NaN keeps 0.5, the neutral gain).
    private static func clampedUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0.5 }
        return min(1, max(0, value))
    }

    /// The value a vertical slider takes at a point y: the bottom row of the track is 0, the top
    /// row 1, over the 62-pixel span between them (the thumb's travel, 51, sits centred in the
    /// 63-tall track: row 38 is the thumb's top at value 1, row 89 its top at value 0). Clamped,
    /// with a snap to 0.5 within ±0.04 so the middle is easy to hit.
    private static func verticalValue(_ y: Int, in rect: ClassicRect) -> Double {
        let bottom = rect.y + rect.height - 1
        let value = Double(bottom - y) / Double(rect.height - 1)
        let clamped = min(1, max(0, value))
        return abs(clamped - 0.5) <= 0.04 ? 0.5 : clamped
    }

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

    /// "Draw S at R": the sprite's pixels copied to the destination top-left of R, clipped to the
    /// canvas and to R's width and height; alpha copied as it is, no blending. A sprite smaller
    /// than R leaves the rest as it was. Recorded as one `copy` of the sprite's rectangle, cut to
    /// R, in its sheet.
    private static func draw(_ skin: ClassicSkin, _ spriteName: String, at destination: ClassicRect,
                             in canvas: inout ClassicCanvas) {
        guard let sprite = spriteIn(skin, spriteName),
              let sheet = skin.sheets[sprite.sheet] else { return }
        // Clipped to the destination's width and height.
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

    /// A rectangle of a sheet (a slider background frame) drawn at a destination, clipped to the
    /// sheet, to the canvas and to the destination; nothing when the frame lies outside the sheet.
    /// Recorded as one `copy` of the patch that was drawn, at the destination it was drawn to.
    private static func drawSheetPatch(_ skin: ClassicSkin, _ sheetName: ClassicSheet,
                                       _ source: ClassicRect, at destination: ClassicRect,
                                       in canvas: inout ClassicCanvas) {
        guard let sheet = skin.sheets[sheetName] else { return }
        // Clip the source to the sheet; an empty patch is skipped (a short sheet loses the
        // frames that do not fit).
        let x0 = max(source.x, 0)
        let y0 = max(source.y, 0)
        let x1 = min(source.x + source.width, sheet.width)
        let y1 = min(source.y + source.height, sheet.height)
        guard x1 > x0, y1 > y0 else { return }
        let patch = ClassicRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        let drawnX = destination.x + (patch.x - source.x)
        let drawnY = destination.y + (patch.y - source.y)
        canvas.blit(sheet, source: patch, destinationX: drawnX, destinationY: drawnY)
        canvas.record(.copy(sheet: sheetName, source: patch, x: drawnX, y: drawnY))
    }

    /// A toggle button (on, auto): the base sprite, `_SELECTED` when on, and the `_DEPRESSED` /
    /// `_SELECTED_DEPRESSED` variants while pressed.
    private static func drawToggleButton(_ skin: ClassicSkin, base: String, on: Bool,
                                         pressed: Bool, at destination: ClassicRect,
                                         in canvas: inout ClassicCanvas) {
        let name: String
        if pressed {
            name = on ? base + "_SELECTED_DEPRESSED" : base + "_DEPRESSED"
        } else {
            name = on ? base + "_SELECTED" : base
        }
        draw(skin, name, at: destination, in: &canvas)
    }

    /// One vertical slider (preamp or a band): the background frame of its value, cut from the
    /// EQMAIN sheet, then the thumb at (sliderX + 1, thumbY(value)), selected while dragged.
    private static func drawSlider(_ skin: ClassicSkin, value: Double, at rect: ClassicRect,
                                   dragging: Bool, in canvas: inout ClassicCanvas) {
        let frame = sliderFrame(value)
        drawSheetPatch(skin, .eqmain,
                       ClassicRect(x: 13 + (frame % 14) * 15, y: 164 + (frame / 14) * 65,
                                   width: 14, height: 63),
                       at: rect, in: &canvas)
        draw(skin, dragging ? "EQ_SLIDER_THUMB_SELECTED" : "EQ_SLIDER_THUMB",
             at: ClassicRect(x: rect.x + 1, y: thumbY(value), width: 11, height: 11),
             in: &canvas)
    }

    /// The curve over the graph: for x in 0…108, a vertical run of pixels from min(y, lastY) to
    /// max(y, lastY) (lastY starts at heights[0]), at graph x = 86 + 2 + x, graph y = 17 + row,
    /// each pixel taking the colour of row `row` of the 1 × 19 sprite EQ_GRAPH_LINE_COLORS (the
    /// colour (0, 255, 0) when that sprite is missing). Clipped to the graph rectangle.
    ///
    /// Recorded as one `points` operation whose bounds are the graph rectangle, the colours read
    /// from the 1× sheet here (A7): at a density the squares take those colours, never the ones of
    /// a sheet at c.
    private static func drawCurve(_ skin: ClassicSkin, _ heights: [Int],
                                  in canvas: inout ClassicCanvas) {
        let lineColors = skin.bitmap(for: "EQ_GRAPH_LINE_COLORS")
        var lastY = heights[0]
        // Empty, and never allocated, while the canvas does not record.
        var recorded = [ClassicDrawPoint]()
        for x in 0..<heights.count {
            let y = heights[x]
            let low = min(y, lastY)
            let high = max(y, lastY)
            for row in low...high {
                let destinationX = graph.x + 2 + x
                let destinationY = graph.y + row
                // Clip to the graph rectangle.
                guard destinationX >= graph.x, destinationY >= graph.y,
                      destinationX < graph.x + graph.width,
                      destinationY < graph.y + graph.height else { continue }
                var color: (red: UInt8, green: UInt8, blue: UInt8)
                if let lineColors, let pixel = lineColors.pixel(x: 0, y: row) {
                    color = (pixel.red, pixel.green, pixel.blue)
                } else {
                    color = (0, 255, 0)
                }
                let colour = ClassicRGBA(red: color.red, green: color.green, blue: color.blue,
                                         alpha: 255)
                canvas.writePixel(x: destinationX, y: destinationY, colour: colour)
                if canvas.recording {
                    recorded.append(ClassicDrawPoint(x: destinationX, y: destinationY,
                                                     colour: colour))
                }
            }
            lastY = y
        }
        canvas.record(.points(bounds: graph, recorded))
    }

    /// The ten spline points (12 × i, (1 − bands[i]) × 18), band values taken at their clamp.
    private static func splinePoints(_ bands: [Double]) -> [(x: Double, y: Double)] {
        var points = [(x: Double, y: Double)]()
        points.reserveCapacity(min(bands.count, 10))
        for (index, band) in bands.prefix(10).enumerated() {
            let value = min(1, max(0, band))
            points.append((x: Double(12 * index), y: (1 - value) * 18))
        }
        return points
    }

    /// The second derivatives M_0…M_{n−1} of the natural cubic spline through the points:
    /// M_0 = M_{n−1} = 0, the inner ones from the tridiagonal system
    /// h_{i−1} M_{i−1} + 2(h_{i−1} + h_i) M_i + h_i M_{i+1} = 6((y_{i+1} − y_i)/h_i − (y_i − y_{i−1})/h_{i−1}),
    /// solved with the Thomas algorithm. Fewer than two points: nothing to solve.
    private static func naturalSplineSecondDerivatives(_ points: [(x: Double, y: Double)]) -> [Double] {
        let n = points.count
        guard n >= 2 else { return [] }
        var h = [Double](repeating: 0, count: n - 1)
        for i in 0 ..< n - 1 {
            h[i] = points[i + 1].x - points[i].x
        }
        var a = [Double](repeating: 0, count: n)
        var b = [Double](repeating: 0, count: n)
        var c = [Double](repeating: 0, count: n)
        var d = [Double](repeating: 0, count: n)
        b[0] = 1                       // M_0 = 0
        d[0] = 0
        b[n - 1] = 1                   // M_{n−1} = 0
        d[n - 1] = 0
        for i in 1 ..< n - 1 {
            let previousSlope = (points[i].y - points[i - 1].y) / h[i - 1]
            let nextSlope = (points[i + 1].y - points[i].y) / h[i]
            a[i] = h[i - 1]
            b[i] = 2 * (h[i - 1] + h[i])
            c[i] = h[i]
            d[i] = 6 * (nextSlope - previousSlope)
        }
        // The Thomas algorithm.
        var cp = [Double](repeating: 0, count: n)
        var dp = [Double](repeating: 0, count: n)
        cp[0] = 0
        dp[0] = 0
        for i in 1 ..< n {
            let m = b[i] - a[i] * cp[i - 1]
            cp[i] = c[i] / m
            dp[i] = (d[i] - a[i] * dp[i - 1]) / m
        }
        var secondDerivatives = [Double](repeating: 0, count: n)
        secondDerivatives[n - 1] = dp[n - 1]
        for i in stride(from: n - 1, through: 1, by: -1) {
            secondDerivatives[i - 1] = dp[i - 1] - cp[i - 1] * secondDerivatives[i]
        }
        return secondDerivatives
    }

    /// The spline's value at x: the cubic through the two points around x, built from the second
    /// derivatives. Outside the first and last points the end polynomial is used (the curve is
    /// evaluated at 0…108, the points at 0…108, so this never happens here).
    private static func evaluateSpline(_ points: [(x: Double, y: Double)],
                                       secondDerivatives: [Double], at x: Double) -> Double {
        let n = points.count
        guard n >= 2 else { return points.first?.y ?? 0 }
        // The segment holding x (clamped to the first and last).
        var i = 0
        while i < n - 2, x >= points[i + 1].x {
            i += 1
        }
        let h = points[i + 1].x - points[i].x
        let a = (points[i + 1].x - x) / h
        let b = (x - points[i].x) / h
        return a * points[i].y + b * points[i + 1].y
            + ((a * a * a - a) * secondDerivatives[i] + (b * b * b - b) * secondDerivatives[i + 1])
                * (h * h / 6)
    }

}