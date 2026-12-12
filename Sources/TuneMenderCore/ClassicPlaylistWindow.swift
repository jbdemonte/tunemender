import Foundation

// The playlist window of a Classic ("webamp") skin: a resizable frame, never a stretched bitmap —
// 275 + 25 × w pixels wide and 116 + 29 × h pixels high for whole steps w, h ≥ 0, and 14 pixels high
// when shaded. It is laid out, composed in Core and mapped to controls here, as in ClassicMainWindow
// and ClassicEqualiserWindow. Everything is pure and deterministic: the app only scales the picture
// (nearest neighbour) and routes clicks. The track rows (text) are drawn by the app with the
// PLEDIT.TXT colours (ClassicSkin.playlist), because text needs the system's fonts.
//
// The rectangles come from the reference's layout sheet
// (tasks/classic-ref/packages_webamp_css_playlist-window.css, MIT).

// MARK: - The size

/// The size of a playlist frame: 275 + 25 × widthSteps wide, 116 + 29 × heightSteps high. The frame
/// is tiled, so any of these steps is a valid size; the steps are capped at `maxSteps` so that the
// arithmetic of `width` and `height` cannot overflow.
public struct ClassicPlaylistSize: Equatable, Sendable {
    public var widthSteps: Int     // w ≥ 0
    public var heightSteps: Int    // h ≥ 0

    public var width: Int { 275 + 25 * widthSteps }
    public var height: Int { 116 + 29 * heightSteps }

    /// The steps never go above this: at the cap the frame is 25 000 275 × 29 000 116 pixels, and
    /// 25 × maxSteps + 275 stays well inside Int.
    private static let maxSteps = 1_000_000

    /// Negative steps become 0; steps above the cap become the cap.
    public init(widthSteps: Int, heightSteps: Int) {
        self.widthSteps = max(0, min(widthSteps, ClassicPlaylistSize.maxSteps))
        self.heightSteps = max(0, min(heightSteps, ClassicPlaylistSize.maxSteps))
    }

    /// The size whose frame is nearest to a wanted size in pixels: each step is the wanted size less
    /// the base, divided by the step, **rounded to the nearest whole step, halves up**, and clamped
    /// to ≥ 0. So 300 × 145 → 1 × 1 (exactly), 287 × 130 → 0 × 0 (12/25 and 14/29 are both under
    /// half a step), 301 × 146 → 1 × 1 (13/25 and 30/29 round to 1).
    public static func nearest(width wantedWidth: Int, height wantedHeight: Int) -> ClassicPlaylistSize {
        // The difference is taken as a Double (not as Int) so that a huge wanted size cannot trap,
        // and the result is clamped before the Int conversion.
        let widthWanted = (Double(wantedWidth) - 275) / 25
        let heightWanted = (Double(wantedHeight) - 116) / 29
        let widthSteps = min(max(0, widthWanted.rounded()), Double(maxSteps))
        let heightSteps = min(max(0, heightWanted.rounded()), Double(maxSteps))
        return ClassicPlaylistSize(widthSteps: Int(widthSteps), heightSteps: Int(heightSteps))
    }
}

// MARK: - Controls

/// The clickable parts of the playlist window. `rows` is the track list area (the app draws the
/// rows there); the six small transport buttons are click areas only, the corner sprite drawing them.
public enum ClassicPlaylistControl: Equatable, Hashable, Sendable {
    case titleBar, shade, close, scrollBar, resize
    case add, remove, select, misc, list
    case previous, play, pause, stop, next, eject      // the small transport buttons
    case rows                                          // the track list area
}

// MARK: - State

/// What the playlist window shows at a moment.
public struct ClassicPlaylistState: Equatable, Sendable {
    public var size = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
    public var focused = true
    public var shaded = false
    public var scroll: Double = 0                     // 0…1, the scroll bar handle
    public var pressed: ClassicPlaylistControl? = nil
    /// The title the shaded form's strip shows, folded before it is drawn ("N. title", filled in
    /// by the app); "" draws nothing.
    public var stripTitle = ""
    /// The time the shaded form's strip shows, right-aligned, folded before it is drawn ("m:ss",
    /// filled in by the app); "" draws nothing.
    public var stripTime = ""
    public init() {}
}

// MARK: - The window

public enum ClassicPlaylistWindow {
    /// The height of one track row (the app draws the rows).
    public static let rowHeight = 13
    /// The height of the shaded form.
    public static let shadeHeight = 14

    // MARK: Layout (destination rectangles, pixels from the top-left of the window)

    /// The top strip: 20 pixels high, the whole title bar area of the full form.
    private static let topHeight = 20
    /// The bottom strip: 38 pixels high.
    private static let bottomHeight = 38
    /// The height of the scroll bar handle.
    private static let handleHeight = 18
    /// The width of the title bar sprite.
    private static let titleWidth = 100

    /// The title bar's x: (W − 100) / 2, integer division, never negative.
    private static func titleX(_ width: Int) -> Int { max(0, (width - titleWidth) / 2) }

    /// The close button, at the right of the top strip.
    private static func closeButton(_ width: Int) -> ClassicRect {
        ClassicRect(x: width - 11, y: 3, width: 9, height: 9)
    }

    /// The shade button (the restore button while shaded).
    private static func shadeButton(_ width: Int) -> ClassicRect {
        ClassicRect(x: width - 21, y: 3, width: 9, height: 9)
    }

    /// The third button of the shaded form, at the left of the other two.
    private static func resizeButton(_ width: Int) -> ClassicRect {
        ClassicRect(x: width - 29, y: 3, width: 9, height: 9)
    }

    /// The resize corner of the full form, bottom right.
    private static func resizeCorner(_ width: Int, _ height: Int) -> ClassicRect {
        ClassicRect(x: width - 20, y: height - 20, width: 20, height: 20)
    }

    /// The scroll bar area: 8 wide under the right tile.
    private static func scrollArea(_ width: Int, _ height: Int) -> ClassicRect {
        ClassicRect(x: width - 15, y: topHeight, width: 8, height: height - topHeight - bottomHeight)
    }

    /// The scroll bar's travel: the area less the handle.
    private static func scrollTravel(_ height: Int) -> Double {
        Double(height - topHeight - bottomHeight - handleHeight)
    }

    /// The handle's y for a scroll fraction: 20 + Int((scroll × travel).rounded()), the fraction
    /// clamped to 0…1 (a NaN gives 0). The travel is clamped to ≥ 0, so a short frame keeps the
    /// handle at the top of the area.
    private static func scrollHandleTop(_ height: Int, _ scroll: Double) -> Int {
        let travel = max(0, scrollTravel(height))
        let fraction = scroll.isFinite ? min(1, max(0, scroll)) : 0
        // Clamp the Double before the Int conversion: a huge fraction would otherwise overflow.
        let offset = min(travel, max(0, (fraction * travel).rounded()))
        return topHeight + Int(offset)
    }

    /// One menu button: 22 × 18 at y H − 30.
    private static func menuButton(x: Int, width: Int, height: Int) -> ClassicRect {
        ClassicRect(x: x, y: height - 30, width: 22, height: 18)
    }

    /// One small transport button: 10 × 10 at y H − 16, x = W − 147 + 10 × index (previous 0,
    /// play 1, pause 2, stop 3, next 4, eject 5).
    private static func transportButton(index: Int, width: Int, height: Int) -> ClassicRect {
        ClassicRect(x: width - 147 + 10 * index, y: height - 16, width: 10, height: 10)
    }

    // MARK: Frames and hit testing

    /// The destination rectangle of a control, or nil when the control does not exist in that form:
    /// the full-form controls (the menu buttons, the transport buttons, the scroll bar, the rows,
    /// the resize corner) have no rectangle while shaded. The shade button is the restore button
    /// while shaded.
    public static func frame(of control: ClassicPlaylistControl,
                             _ state: ClassicPlaylistState) -> ClassicRect? {
        let width = state.size.width
        let height = state.shaded ? shadeHeight : state.size.height
        switch control {
        case .titleBar:
            // The top strip of the full form, the whole bar while shaded.
            return ClassicRect(x: 0, y: 0, width: width, height: height)
        case .close:
            return closeButton(width)
        case .shade:
            // The restore button of the shaded form, at the same place as the shade button.
            return shadeButton(width)
        case .resize:
            return state.shaded ? resizeButton(width) : resizeCorner(width, height)
        case .scrollBar:
            return state.shaded ? nil : scrollArea(width, height)
        case .rows:
            return state.shaded ? nil : rowsArea(state.size)
        case .add:
            return state.shaded ? nil : menuButton(x: 14, width: width, height: height)
        case .remove:
            return state.shaded ? nil : menuButton(x: 43, width: width, height: height)
        case .select:
            return state.shaded ? nil : menuButton(x: 72, width: width, height: height)
        case .misc:
            return state.shaded ? nil : menuButton(x: 101, width: width, height: height)
        case .list:
            return state.shaded ? nil : menuButton(x: width - 44, width: width, height: height)
        case .previous:
            return state.shaded ? nil : transportButton(index: 0, width: width, height: height)
        case .play:
            return state.shaded ? nil : transportButton(index: 1, width: width, height: height)
        case .pause:
            return state.shaded ? nil : transportButton(index: 2, width: width, height: height)
        case .stop:
            return state.shaded ? nil : transportButton(index: 3, width: width, height: height)
        case .next:
            return state.shaded ? nil : transportButton(index: 4, width: width, height: height)
        case .eject:
            return state.shaded ? nil : transportButton(index: 5, width: width, height: height)
        }
    }

    /// The control under a point of the window, or nil. Order of priority: the buttons first, then
    /// the scroll bar, the rows and the resize corner, then `titleBar` for the points no other
    /// control takes (the top 20 rows of the full form, the whole shaded bar), else nil.
    ///
    /// Every rectangle comes from `frame(of:_:)`, so the two forms agree: while shaded the three
    /// buttons of the bar are hit where they are drawn (the resize button at W − 31, 3, 9, 9) and
    /// the full-form controls have no rectangle, so a point below the 14-row bar is nothing.
    public static func control(at x: Int, _ y: Int, _ state: ClassicPlaylistState) -> ClassicPlaylistControl? {
        // The buttons' rectangles do not overlap each other, so the order only matters where an area
        // below overlaps a button (the title bar lies under the window buttons).
        let order: [ClassicPlaylistControl] = [
            .close, .shade, .add, .remove, .select, .misc, .list,
            .previous, .play, .pause, .stop, .next, .eject,
            .scrollBar, .rows, .resize,
        ]
        for control in order {
            if let rect = frame(of: control, state), contains(rect, x: x, y: y) { return control }
        }
        // The title bar: the top 20 rows of the full form, the whole 14-row bar while shaded.
        let barHeight = state.shaded ? shadeHeight : topHeight
        if x >= 0, y >= 0, y < barHeight, x < state.size.width { return .titleBar }
        return nil
    }

    // MARK: The rows (drawn by the app)

    /// The area where the app draws the rows: x 12 … width − 20, y 20 … height − 38, inset by 3
    /// pixels top and bottom.
    public static func rowsArea(_ size: ClassicPlaylistSize) -> ClassicRect {
        ClassicRect(x: 12, y: topHeight + 3,
                    width: max(0, size.width - 32),
                    height: max(0, size.height - topHeight - bottomHeight - 6))
    }

    /// How many whole rows fit in the rows area: floor(height / 13), 0 for an area too short.
    public static func visibleRows(_ size: ClassicPlaylistSize) -> Int {
        let height = rowsArea(size).height
        return height / rowHeight
    }

    /// The scroll fraction for a point y on the scroll bar: the handle's travel is the area's height
    /// less the handle (8 wide, 18 tall), so the fraction is (y − 20) / travel, clamped to 0…1 (a
    /// NaN gives 0, an area shorter than the handle 0).
    public static func scrollValue(y: Int, _ size: ClassicPlaylistSize) -> Double {
        let travel = max(0, scrollTravel(size.height))
        guard travel > 0 else { return 0 }
        let value = Double(y - topHeight) / travel
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    // MARK: Composing

    /// The whole frame as one picture: 275 + 25 × w pixels wide, 116 + 29 × h high (14 when shaded),
    /// one array of 4 bytes per pixel, written into once, no per-pixel objects.
    /// "Draw S at R" takes `skin.bitmap(for: S)` and copies its pixels to the destination top-left
    /// of R, clipped to the picture and to R; a missing sprite (or one that does not fit its sheet)
    /// is skipped silently, never scaled.
    ///
    /// The five menu buttons and the six small transport buttons are **not** drawn: the catalogue
    /// holds no sprite for them (only the popup menu items and the 3-pixel bars), and the reference
    /// draws them from the corner sprite. The close, shade and restore buttons draw their
    /// `_SELECTED` sprite while pressed only, the resting picture being part of the frame.
    public static func compose(_ skin: ClassicSkin, _ state: ClassicPlaylistState) -> ClassicBitmap {
        let width = state.size.width
        let height = state.shaded ? shadeHeight : state.size.height
        // The picture, filled with opaque black: (0, 0, 0, 255) per pixel.
        var pixels = [UInt8](repeating: 0, count: 4 * width * height)
        for index in 0 ..< width * height {
            pixels[4 * index + 3] = 255
        }
        var canvas = Canvas(width: width, height: height, pixels: pixels)
        if state.shaded {
            composeShade(skin, state, in: &canvas)
        } else {
            composeFull(skin, state, in: &canvas)
        }
        return ClassicBitmap(width: width, height: height, pixels: canvas.pixels)
    }

    /// The full form, in the order of the spec: the top strip, the middle, the bottom.
    private static func composeFull(_ skin: ClassicSkin, _ state: ClassicPlaylistState,
                                    in canvas: inout Canvas) {
        let width = canvas.width
        let height = canvas.height

        // 1. The top, 20 high: the corners, the centred title, the tiles between.
        let barX = titleX(width)
        let selected = state.focused
        draw(skin, selected ? "PLAYLIST_TOP_LEFT_SELECTED" : "PLAYLIST_TOP_LEFT_CORNER",
             at: ClassicRect(x: 0, y: 0, width: 25, height: topHeight), in: &canvas)
        draw(skin, selected ? "PLAYLIST_TITLE_BAR_SELECTED" : "PLAYLIST_TITLE_BAR",
             at: ClassicRect(x: barX, y: 0, width: titleWidth, height: topHeight), in: &canvas)
        draw(skin, selected ? "PLAYLIST_TOP_RIGHT_CORNER_SELECTED" : "PLAYLIST_TOP_RIGHT_CORNER",
             at: ClassicRect(x: width - 25, y: 0, width: 25, height: topHeight), in: &canvas)
        tile(skin, selected ? "PLAYLIST_TOP_TILE_SELECTED" : "PLAYLIST_TOP_TILE",
             from: 25, to: barX, at: 0, in: &canvas)
        tile(skin, selected ? "PLAYLIST_TOP_TILE_SELECTED" : "PLAYLIST_TOP_TILE",
             from: barX + titleWidth, to: width - 25, at: 0, in: &canvas)
        // The window buttons: the `_SELECTED` sprites while pressed.
        if state.pressed == .close {
            draw(skin, "PLAYLIST_CLOSE_SELECTED", at: closeButton(width), in: &canvas)
        }
        if state.pressed == .shade {
            draw(skin, "PLAYLIST_COLLAPSE_SELECTED", at: shadeButton(width), in: &canvas)
        }

        // 2. The middle, from y 20 to H − 38: the side tiles, then the scroll bar.
        let middleTop = topHeight
        let middleHeight = height - topHeight - bottomHeight
        tileVertically(skin, "PLAYLIST_LEFT_TILE", at: 0, from: middleTop, height: middleHeight,
                       in: &canvas)
        tileVertically(skin, "PLAYLIST_RIGHT_TILE", at: width - 20, from: middleTop,
                       height: middleHeight, in: &canvas)
        draw(skin, state.pressed == .scrollBar ? "PLAYLIST_SCROLL_HANDLE_SELECTED"
                                               : "PLAYLIST_SCROLL_HANDLE",
             at: ClassicRect(x: width - 15, y: scrollHandleTop(height, state.scroll),
                             width: 8, height: handleHeight), in: &canvas)

        // 3. The bottom, 38 high: the corners, the tiles between, the visualiser from w = 3.
        let bottomY = height - bottomHeight
        draw(skin, "PLAYLIST_BOTTOM_LEFT_CORNER",
             at: ClassicRect(x: 0, y: bottomY, width: 125, height: bottomHeight), in: &canvas)
        draw(skin, "PLAYLIST_BOTTOM_RIGHT_CORNER",
             at: ClassicRect(x: width - 150, y: bottomY, width: 150, height: bottomHeight), in: &canvas)
        tile(skin, "PLAYLIST_BOTTOM_TILE", from: 125, to: width - 150, at: bottomY, in: &canvas)
        if state.size.widthSteps >= 3 {
            draw(skin, "PLAYLIST_VISUALIZER_BACKGROUND",
                 at: ClassicRect(x: width - 225, y: bottomY, width: 75, height: bottomHeight),
                 in: &canvas)
        }
    }

    /// The shaded form: the three background pieces, the strip's text, the buttons, the resize
    /// button.
    private static func composeShade(_ skin: ClassicSkin, _ state: ClassicPlaylistState,
                                     in canvas: inout Canvas) {
        let width = canvas.width
        // The background: 25 at the left, 50 at the right, the 25-wide tile between.
        draw(skin, "PLAYLIST_SHADE_BACKGROUND_LEFT",
             at: ClassicRect(x: 0, y: 0, width: 25, height: shadeHeight), in: &canvas)
        draw(skin, state.focused ? "PLAYLIST_SHADE_BACKGROUND_RIGHT_SELECTED"
                                 : "PLAYLIST_SHADE_BACKGROUND_RIGHT",
             at: ClassicRect(x: width - 50, y: 0, width: 50, height: shadeHeight), in: &canvas)
        tile(skin, "PLAYLIST_SHADE_BACKGROUND", from: 25, to: width - 50, at: 0, in: &canvas)
        // The strip's text: the title at the left, the time right-aligned, after the tiles and
        // before the buttons. Empty strings draw nothing.
        drawStripTitle(skin, state, in: &canvas)
        drawStripTime(skin, state, in: &canvas)
        // The buttons: close, the restore button (the `_SELECTED` sprite while pressed), the resize
        // button.
        if state.pressed == .close {
            draw(skin, "PLAYLIST_CLOSE_SELECTED", at: closeButton(width), in: &canvas)
        }
        if state.pressed == .shade {
            draw(skin, "PLAYLIST_EXPAND_SELECTED", at: shadeButton(width), in: &canvas)
        }
    }

    // MARK: The strip's text (private)

    /// The strip's title: at x = 5, y = 4, at most (205 + 25 × widthSteps) / 5 characters — the
    /// reference's MIN_NAME_WIDTH (205), its WINDOW_RESIZE_SEGMENT_WIDTH (25) per width step and
    /// its CHARACTER_WIDTH (5). A longer title is cut to that count minus one and followed by
    /// "…". The text is folded first, as the main window's ticker is; "" draws nothing.
    private static func drawStripTitle(_ skin: ClassicSkin, _ state: ClassicPlaylistState,
                                       in canvas: inout Canvas) {
        let folded = ClassicGlyphs.fold(state.stripTitle)
        guard !folded.isEmpty else { return }
        let limit = (205 + 25 * state.size.widthSteps) / ClassicGlyphs.width
        let characters: [Character]
        if folded.count > limit {
            characters = Array(folded.prefix(limit - 1)) + ["…"]
        } else {
            characters = Array(folded)
        }
        drawStrip(skin, characters, firstX: 5, in: &canvas)
    }

    /// The strip's time: right-aligned so its last glyph ends at x = width − 30 (the reference's
    /// `right: 30px`), at y = 4. Folded first, as the title is; "" draws nothing.
    private static func drawStripTime(_ skin: ClassicSkin, _ state: ClassicPlaylistState,
                                      in canvas: inout Canvas) {
        let folded = ClassicGlyphs.fold(state.stripTime)
        guard !folded.isEmpty else { return }
        let characters = Array(folded)
        let firstX = canvas.width - 30 - ClassicGlyphs.width * characters.count
        drawStrip(skin, characters, firstX: firstX, in: &canvas)
    }

    /// The characters drawn left to right from `firstX` at y = 4, each in its 5 × 6 cell of
    /// TEXT.BMP; a character without a glyph draws the space glyph, as everywhere else. A glyph
    /// clipped by the canvas is drawn clipped; a missing TEXT sheet draws nothing.
    private static func drawStrip(_ skin: ClassicSkin, _ characters: [Character], firstX: Int,
                                  in canvas: inout Canvas) {
        guard let sheet = skin.sheets[.text] else { return }
        for (index, character) in characters.enumerated() {
            let source = ClassicGlyphs.source(for: character) ?? ClassicGlyphs.source(for: " ")
            guard let source else { continue }
            drawGlyph(sheet, source,
                      destinationX: firstX + ClassicGlyphs.width * index, destinationY: 4,
                      in: &canvas)
        }
    }

    /// One glyph cell of the TEXT sheet copied into the canvas; the sheet is expected to hold the
    /// cell (the callers pass cells of the glyph table).
    private static func drawGlyph(_ sheet: ClassicBitmap, _ source: ClassicRect,
                                  destinationX: Int, destinationY: Int, in canvas: inout Canvas) {
        guard let patch = sheet.cropped(source) else { return }
        blit(patch, into: &canvas,
             source: ClassicRect(x: 0, y: 0, width: patch.width, height: patch.height),
             destinationX: destinationX, destinationY: destinationY)
    }

    // MARK: Drawing helpers (private)

    /// The picture being composed: the pixels plus the canvas size the blit and the tiling clip to.
    private struct Canvas {
        var width: Int
        var height: Int
        var pixels: [UInt8]
    }

    /// Whether a point is inside a rectangle.
    private static func contains(_ rect: ClassicRect, x: Int, y: Int) -> Bool {
        x >= rect.x && y >= rect.y && x < rect.x + rect.width && y < rect.y + rect.height
    }

    /// "Draw S at R": the sprite's pixels copied to the destination top-left of R, clipped to the
    /// canvas and to R's width and height; alpha copied as it is, no blending. A sprite smaller
    /// than R leaves the rest as it was.
    private static func draw(_ skin: ClassicSkin, _ spriteName: String, at destination: ClassicRect,
                             in canvas: inout Canvas) {
        guard let sprite = skin.bitmap(for: spriteName) else { return }
        // Clipped to the destination's width and height.
        let width = min(sprite.width, destination.width)
        let height = min(sprite.height, destination.height)
        guard width > 0, height > 0 else { return }
        blit(sprite, into: &canvas,
             source: ClassicRect(x: 0, y: 0, width: width, height: height),
             destinationX: destination.x, destinationY: destination.y)
    }

    /// A horizontal strip of a tile: the sprite repeated from x = `from` up to (not including)
    /// x = `to` at the row `at`, each tile clipped to the gap (so the last one is a part of the
    /// sprite). `to` ≤ `from` draws nothing.
    private static func tile(_ skin: ClassicSkin, _ spriteName: String, from: Int, to: Int,
                             at y: Int, in canvas: inout Canvas) {
        guard let sprite = skin.bitmap(for: spriteName), sprite.width > 0, sprite.height > 0 else {
            return
        }
        var x = from
        while x < to {
            // The tile is clipped to the gap that is left of it.
            let width = min(sprite.width, to - x)
            blit(sprite, into: &canvas,
                 source: ClassicRect(x: 0, y: 0, width: width, height: sprite.height),
                 destinationX: x, destinationY: y)
            x += sprite.width
        }
    }

    /// A vertical strip of a tile: the sprite repeated from y = `from` down `height` pixels at the
    /// column `at`, the last tile clipped. `height` ≤ 0 draws nothing.
    private static func tileVertically(_ skin: ClassicSkin, _ spriteName: String, at x: Int,
                                       from y: Int, height: Int, in canvas: inout Canvas) {
        guard let sprite = skin.bitmap(for: spriteName), sprite.width > 0, sprite.height > 0,
              height > 0 else { return }
        let end = y + height
        var row = y
        while row < end {
            // The tile is clipped to the rows that are left of the strip.
            let tileHeight = min(sprite.height, end - row)
            blit(sprite, into: &canvas,
                 source: ClassicRect(x: 0, y: 0, width: sprite.width, height: tileHeight),
                 destinationX: x, destinationY: row)
            row += sprite.height
        }
    }

    // MARK: The blit (private)

    /// Copies the pixels of `source` of `sheet` into the canvas, at the destination top-left,
    /// clipped to the canvas and to the patch's size. Alpha is copied as it is; no blending.
    private static func blit(_ sheet: ClassicBitmap, into canvas: inout Canvas,
                             source: ClassicRect, destinationX: Int, destinationY: Int) {
        // Clip to the canvas.
        let left = max(destinationX, 0)
        let top = max(destinationY, 0)
        let right = min(destinationX + source.width, canvas.width)
        let bottom = min(destinationY + source.height, canvas.height)
        guard left < right, top < bottom else { return }
        // The part of the patch this clip takes: the canvas clip only shrinks the drawn area,
        // so the source stays inside the patch (which callers keep inside the sheet).
        let fromX = source.x + (left - destinationX)
        let fromY = source.y + (top - destinationY)
        let width = right - left
        let height = bottom - top
        guard fromX + width <= sheet.width, fromY + height <= sheet.height else { return }

        // Row by row: one slice copy, no per-pixel objects.
        for row in 0 ..< height {
            let sourceStart = 4 * ((fromY + row) * sheet.width + fromX)
            let sourceEnd = sourceStart + 4 * width
            let destinationStart = 4 * ((top + row) * canvas.width + left)
            let destinationEnd = destinationStart + 4 * width
            guard sourceEnd <= sheet.pixels.count, destinationEnd <= canvas.pixels.count else {
                return
            }
            canvas.pixels.replaceSubrange(destinationStart ..< destinationEnd,
                                          with: sheet.pixels[sourceStart ..< sourceEnd])
        }
    }
}