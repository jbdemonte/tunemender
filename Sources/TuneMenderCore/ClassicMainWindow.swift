import Foundation

// The main window of a Classic ("webamp") skin: 275 × 116 pixels, laid out, composed in Core and
// mapped to controls. Everything here is pure and deterministic: the app only scales the picture
// (nearest neighbour) and routes clicks.
//
// The rectangles come from the reference's layout sheet
// (tasks/classic-ref/packages_webamp_css_main-window.css, MIT).

// MARK: - Controls

/// The clickable parts of the main window.
public enum ClassicMainControl: String, CaseIterable, Sendable {
    case options, minimise, shade, close, time, ticker, volume, balance, equaliser, playlist,
         position, previous, play, pause, stop, next, eject, shuffle, repeating, titleBar
}

// MARK: - State

/// What the player shows at a moment. `dragging` makes the struct non-Equatable by synthesis:
/// `==` is written by hand.
public struct ClassicMainState: Equatable, Sendable {
    public enum Transport: Sendable { case playing, paused, stopped }
    public var transport: Transport = .stopped
    public var focused = true                 // the window has the focus (selected title bar)
    public var elapsed: Double = 0            // seconds
    public var duration: Double? = nil        // nil = unknown
    public var showsRemaining = false
    public var volume: Double = 1             // 0…1
    public var balance: Double = 0            // −1 (left)…1 (right)
    public var shuffle = false
    public var repeating = false
    public var equaliserShown = false
    public var playlistShown = false
    public var kbps: Int? = nil
    public var khz: Int? = nil
    public var channels: Int? = nil           // 1 mono, 2 or more stereo, nil unknown
    public var ticker = ""                    // the full text, any characters
    public var tickerStep = 0                 // advanced by the app every 220 ms while scrolling
    public var pressed: ClassicMainControl? = nil   // the control under a held mouse button
    /// While a slider is dragged, the value shown (0…1 for position and volume, −1…1 for balance).
    public var dragging: (control: ClassicMainControl, value: Double)? = nil
    public init() {}

    public static func == (lhs: ClassicMainState, rhs: ClassicMainState) -> Bool {
        switch (lhs.transport, rhs.transport) {
        case (.playing, .playing), (.paused, .paused), (.stopped, .stopped):
            break
        default:
            return false
        }
        return lhs.focused == rhs.focused
            && lhs.elapsed == rhs.elapsed
            && lhs.duration == rhs.duration
            && lhs.showsRemaining == rhs.showsRemaining
            && lhs.volume == rhs.volume
            && lhs.balance == rhs.balance
            && lhs.shuffle == rhs.shuffle
            && lhs.repeating == rhs.repeating
            && lhs.equaliserShown == rhs.equaliserShown
            && lhs.playlistShown == rhs.playlistShown
            && lhs.kbps == rhs.kbps
            && lhs.khz == rhs.khz
            && lhs.channels == rhs.channels
            && lhs.ticker == rhs.ticker
            && lhs.tickerStep == rhs.tickerStep
            && lhs.pressed == rhs.pressed
            && lhs.dragging?.control == rhs.dragging?.control
            && lhs.dragging?.value == rhs.dragging?.value
    }
}

// MARK: - The window

public enum ClassicMainWindow {
    public static let size = (width: 275, height: 116)

    // MARK: Layout (destination rectangles, pixels from the top-left of the window)

    /// Background: the whole window.
    static let background = ClassicRect(x: 0, y: 0, width: 275, height: 116)
    /// Title bar: the top 14 pixels.
    static let titleBar = ClassicRect(x: 0, y: 0, width: 275, height: 14)
    /// Options button (the "O" of the clutter bar is elsewhere, in the clutter bar itself).
    static let optionsButton = ClassicRect(x: 6, y: 3, width: 9, height: 9)
    /// Minimise button.
    static let minimiseButton = ClassicRect(x: 244, y: 3, width: 9, height: 9)
    /// Shade button.
    static let shadeButton = ClassicRect(x: 254, y: 3, width: 9, height: 9)
    /// Close button.
    static let closeButton = ClassicRect(x: 264, y: 3, width: 9, height: 9)
    /// The clutter bar (the O A I D V buttons), left of the indicator.
    static let clutterBar = ClassicRect(x: 10, y: 22, width: 8, height: 43)
    /// The play/pause/stopped indicator.
    static let indicator = ClassicRect(x: 26, y: 28, width: 9, height: 9)
    /// The "not working" indicator, drawn over the left of the indicator while playing.
    static let workIndicator = ClassicRect(x: 24, y: 28, width: 3, height: 9)
    /// The time (click area).
    static let time = ClassicRect(x: 39, y: 26, width: 59, height: 13)
    /// The minus sign, NUMBERS (5 × 1): at the left of the minutes, one pixel down.
    static let minusSignNumbers = ClassicRect(x: 38, y: 32, width: 5, height: 1)
    /// The minus sign, NUMS_EX (9 × 13): the whole digit cell, at the left of the minutes.
    static let minusSignNumsEx = ClassicRect(x: 38, y: 26, width: 9, height: 13)
    /// Minute tens / minute units / second tens / second units.
    static let minuteTens = ClassicRect(x: 48, y: 26, width: 9, height: 13)
    static let minuteUnits = ClassicRect(x: 60, y: 26, width: 9, height: 13)
    static let secondTens = ClassicRect(x: 78, y: 26, width: 9, height: 13)
    static let secondUnits = ClassicRect(x: 90, y: 26, width: 9, height: 13)
    /// The visualiser, left empty in this lot.
    static let visualiser = ClassicRect(x: 24, y: 43, width: 76, height: 16)
    /// The ticker (song title).
    static let ticker = ClassicRect(x: 111, y: 27, width: 154, height: 6)
    /// kbps, right-aligned in its rectangle.
    static let kbps = ClassicRect(x: 111, y: 43, width: 15, height: 6)
    /// kHz, right-aligned in its rectangle.
    static let khz = ClassicRect(x: 156, y: 43, width: 10, height: 6)
    /// The mono label.
    static let mono = ClassicRect(x: 212, y: 41, width: 27, height: 12)
    /// The stereo label.
    static let stereo = ClassicRect(x: 239, y: 41, width: 29, height: 12)
    /// The volume slider.
    static let volume = ClassicRect(x: 107, y: 57, width: 68, height: 13)
    /// The balance slider.
    static let balance = ClassicRect(x: 177, y: 57, width: 38, height: 13)
    /// The equaliser button.
    static let equaliser = ClassicRect(x: 219, y: 58, width: 23, height: 12)
    /// The playlist button.
    static let playlist = ClassicRect(x: 242, y: 58, width: 23, height: 12)
    /// The position slider.
    static let position = ClassicRect(x: 16, y: 72, width: 248, height: 10)
    /// Previous / play / pause / stop / next.
    static let previous = ClassicRect(x: 16, y: 88, width: 23, height: 18)
    static let play = ClassicRect(x: 39, y: 88, width: 23, height: 18)
    static let pause = ClassicRect(x: 62, y: 88, width: 23, height: 18)
    static let stop = ClassicRect(x: 85, y: 88, width: 23, height: 18)
    static let next = ClassicRect(x: 108, y: 88, width: 22, height: 18)
    /// The eject button.
    static let eject = ClassicRect(x: 136, y: 89, width: 22, height: 16)
    /// The shuffle button.
    static let shuffle = ClassicRect(x: 164, y: 89, width: 47, height: 15)
    /// The repeat button.
    static let repeating = ClassicRect(x: 210, y: 89, width: 28, height: 15)

    /// The destination rectangle of a control (the click area).
    public static func frame(of control: ClassicMainControl) -> ClassicRect {
        switch control {
        case .options: return optionsButton
        case .minimise: return minimiseButton
        case .shade: return shadeButton
        case .close: return closeButton
        case .time: return time
        case .ticker: return ticker
        case .volume: return volume
        case .balance: return balance
        case .equaliser: return equaliser
        case .playlist: return playlist
        case .position: return position
        case .previous: return previous
        case .play: return play
        case .pause: return pause
        case .stop: return stop
        case .next: return next
        case .eject: return eject
        case .shuffle: return shuffle
        case .repeating: return repeating
        case .titleBar: return titleBar
        }
    }

    /// The control under a point of the window, or nil. Order of priority: buttons and sliders
    /// first, then `titleBar` for y < 14, else nil.
    public static func control(at x: Int, _ y: Int) -> ClassicMainControl? {
        // The buttons and sliders, in the order the spec lists them. The rectangles do not
        // overlap, so the order only matters for the points they share corners with (none).
        let candidates: [(ClassicMainControl, ClassicRect)] = [
            (.options, optionsButton), (.minimise, minimiseButton), (.shade, shadeButton),
            (.close, closeButton), (.time, time), (.ticker, ticker), (.volume, volume),
            (.balance, balance), (.equaliser, equaliser), (.playlist, playlist),
            (.position, position), (.previous, previous), (.play, play), (.pause, pause),
            (.stop, stop), (.next, next), (.eject, eject), (.shuffle, shuffle),
            (.repeating, repeating),
        ]
        for (control, rect) in candidates where contains(rect, x: x, y: y) {
            return control
        }
        if y >= 0, y < titleBar.height, x >= 0, x < titleBar.width { return .titleBar }
        return nil
    }

    /// The value a slider takes for a point x of the window (clamped), for dragging: position and
    /// volume 0…1, balance −1…1 (with a snap to 0 within ±0.08).
    public static func sliderValue(_ control: ClassicMainControl, x: Int) -> Double? {
        let rect: ClassicRect
        switch control {
        case .position, .volume:
            rect = frame(of: control)
            let value = Double(x - rect.x) / Double(rect.width)
            return min(1, max(0, value))
        case .balance:
            rect = frame(of: control)
            let value = Double(x - rect.x) / Double(rect.width) * 2 - 1
            let clamped = min(1, max(-1, value))
            return abs(clamped) <= 0.08 ? 0 : clamped
        default:
            return nil
        }
    }

    // MARK: The pure pieces

    /// The frame of the volume background: 0…27 = Int((v × 27).rounded()), clamped.
    public static func volumeFrame(_ volume: Double) -> Int {
        guard volume.isFinite else { return 0 }
        return min(27, max(0, Int((volume * 27).rounded())))
    }

    /// The frame of the balance background: 0…27 = Int((|b| × 27).rounded(.down)), clamped.
    public static func balanceFrame(_ balance: Double) -> Int {
        guard balance.isFinite else { return 0 }
        return min(27, max(0, Int((abs(balance) * 27).rounded(.down))))
    }

    /// The x of the volume thumb: 107 + Int((v × 51).rounded()).
    public static func volumeThumbX(_ volume: Double) -> Int {
        107 + Int((volume * 51).rounded())
    }

    /// The x of the balance thumb: 177 + Int(((b + 1) / 2 × 24).rounded()).
    public static func balanceThumbX(_ balance: Double) -> Int {
        177 + Int((((balance + 1) / 2) * 24).rounded())
    }

    /// The x of the position thumb: 16 + Int((f × 219).rounded()).
    public static func positionThumbX(_ fraction: Double) -> Int {
        16 + Int((fraction * 219).rounded())
    }

    /// The four digits shown for a number of seconds: minutes modulo 100 when the time passes
    /// 99:59 (the accessible text keeps the real time). Negative or NaN = 0.
    public static func digits(_ seconds: Double) -> [Int] {
        guard seconds.isFinite, seconds > 0 else { return [0, 0, 0, 0] }
        let total = Int(seconds) % 6000           // modulo 100 minutes: the display wraps
        return [total / 600, (total / 60) % 10, (total % 60) / 10, total % 10]
    }

    /// The text shown in the ticker for this step: 31 characters. The input is folded first
    /// (`ClassicGlyphs.fold`), and the scroll arithmetic runs on the folded text: "É" takes the
    /// place of "e" in the window and in the loop. Text shorter than 31 characters is padded with
    /// spaces and never moves; longer text loops as text + "  ***  " + text, one character per
    /// step.
    public static func tickerWindow(_ text: String, step: Int) -> [Character] {
        let characters = Array(ClassicGlyphs.fold(text))
        guard characters.count > 31 else {
            var window = characters
            while window.count < 31 { window.append(" ") }
            return window
        }
        // The loop: text + separator + text, taken 31 characters at a time.
        let separator: [Character] = [" ", " ", "*", "*", "*", " ", " "]
        var loop = [Character]()
        loop.reserveCapacity(characters.count * 2 + separator.count)
        loop += characters
        loop += separator
        loop += characters
        var window = [Character]()
        window.reserveCapacity(31)
        // One turn is the text and the separator: the separator scrolls past before the text
        // comes back, with no jump.
        let period = characters.count + separator.count
        let start = ((step % period) + period) % period
        for index in 0 ..< 31 {
            window.append(loop[start + index])
        }
        return window
    }

    // MARK: Composing

    /// The whole window as one picture: one array of 275 × 116 × 4 bytes, written into once,
    /// no per-pixel objects. "Draw S at R" takes `skin.bitmap(for: S)` and copies its pixels to
    /// the destination top-left of R, clipped to the window and to R; a missing sprite (or one
    /// that does not fit the sheet) is skipped silently.
    public static func compose(_ skin: ClassicSkin, _ state: ClassicMainState) -> ClassicBitmap {
        var canvas = ClassicCanvas(width: size.width, height: size.height, opaque: true)
        draw(skin, state, in: &canvas)
        return canvas.bitmap()
    }

    /// The same window as a record (A7): the operations that drew it, in order, and the 1× picture
    /// they produced — `compose`'s bytes, every line of drawing shared with it. Only this one
    /// records; `compose` asks the canvas for nothing and appends no operation.
    public static func drawing(_ skin: ClassicSkin, _ state: ClassicMainState) -> ClassicDrawing {
        var canvas = ClassicCanvas(width: size.width, height: size.height, opaque: true,
                                   recording: true)
        draw(skin, state, in: &canvas)
        return ClassicDrawing(width: size.width, height: size.height, ops: canvas.ops,
                              bitmap: canvas.bitmap())
    }

    /// The window, drawn into `canvas` — the whole of `compose`'s body, recording or not as the
    /// canvas asks.
    private static func draw(_ skin: ClassicSkin, _ state: ClassicMainState,
                             in canvas: inout ClassicCanvas) {
        // The picture, filled with opaque black: (0, 0, 0, 255) per pixel. Recorded first, so a
        // replay of any part of the window starts from the window's own background.
        canvas.record(.fill(ClassicRect(x: 0, y: 0, width: size.width, height: size.height),
                            .opaqueBlack))

        // 1. The background.
        draw(skin, "MAIN_WINDOW_BACKGROUND", at: background, into: &canvas)

        // 2. The title bar, then the depressed window buttons.
        draw(skin, state.focused ? "MAIN_TITLE_BAR_SELECTED" : "MAIN_TITLE_BAR", at: titleBar,
             into: &canvas)
        if let pressed = state.pressed {
            switch pressed {
            case .options:
                draw(skin, "MAIN_OPTIONS_BUTTON_DEPRESSED", at: optionsButton, into: &canvas)
            case .minimise:
                draw(skin, "MAIN_MINIMIZE_BUTTON_DEPRESSED", at: minimiseButton, into: &canvas)
            case .shade:
                draw(skin, "MAIN_SHADE_BUTTON_DEPRESSED", at: shadeButton, into: &canvas)
            case .close:
                draw(skin, "MAIN_CLOSE_BUTTON_DEPRESSED", at: closeButton, into: &canvas)
            default:
                break
            }
        }

        // 3. The clutter bar.
        draw(skin, "MAIN_CLUTTER_BAR_BACKGROUND", at: clutterBar, into: &canvas)

        // 4. The indicator, and the "not working" indicator over its left while playing.
        let indicatorSprite: String
        switch state.transport {
        case .playing: indicatorSprite = "MAIN_PLAYING_INDICATOR"
        case .paused: indicatorSprite = "MAIN_PAUSED_INDICATOR"
        case .stopped: indicatorSprite = "MAIN_STOPPED_INDICATOR"
        }
        draw(skin, indicatorSprite, at: indicator, into: &canvas)
        if state.transport == .playing {
            draw(skin, "MAIN_NOT_WORKING_INDICATOR", at: workIndicator, into: &canvas)
        }

        // 5. The time, except when stopped.
        if state.transport != .stopped {
            let hasExtendedDigits = skin.sheets[.numsEx] != nil
            let shown: Double
            if state.showsRemaining, let duration = state.duration {
                shown = max(0, duration - state.elapsed)
            } else {
                shown = state.elapsed
            }
            // While paused the digits blink slowly, driven by the ticker step.
            let visible: Bool
            if state.transport == .paused {
                visible = (state.tickerStep / 4) % 2 == 0
            } else {
                visible = true
            }
            if visible {
                // The digits come from the _EX sprites when the skin has the NUMS_EX sheet,
                // else from the NUMBERS ones.
                let digitNames: [String]
                if hasExtendedDigits {
                    digitNames = ["DIGIT_0_EX", "DIGIT_1_EX", "DIGIT_2_EX", "DIGIT_3_EX",
                                  "DIGIT_4_EX", "DIGIT_5_EX", "DIGIT_6_EX", "DIGIT_7_EX",
                                  "DIGIT_8_EX", "DIGIT_9_EX"]
                } else {
                    digitNames = ["DIGIT_0", "DIGIT_1", "DIGIT_2", "DIGIT_3",
                                  "DIGIT_4", "DIGIT_5", "DIGIT_6", "DIGIT_7",
                                  "DIGIT_8", "DIGIT_9"]
                }
                let shownDigits = digits(shown)
                let places = [minuteTens, minuteUnits, secondTens, secondUnits]
                for (index, rect) in places.enumerated() {
                    draw(skin, digitNames[shownDigits[index]], at: rect, into: &canvas)
                }
                let minus: String
                if state.showsRemaining {
                    minus = hasExtendedDigits ? "MINUS_SIGN_EX" : "MINUS_SIGN"
                } else {
                    minus = hasExtendedDigits ? "NO_MINUS_SIGN_EX" : "NO_MINUS_SIGN"
                }
                draw(skin, minus, at: hasExtendedDigits ? minusSignNumsEx : minusSignNumbers,
                     into: &canvas)
            }
        }

        // 6. The ticker: 31 glyphs of 5 × 6 from TEXT.BMP, clipped to 154 pixels — the last
        // glyph may be cut, 31 × 5 being one pixel more than the rectangle.
        let glyphs = tickerWindow(state.ticker, step: state.tickerStep)
        for (index, character) in glyphs.enumerated() {
            let x = ticker.x + ClassicGlyphs.width * index
            let width = min(ClassicGlyphs.width, ticker.x + ticker.width - x)
            guard width > 0 else { break }
            let source = ClassicGlyphs.source(for: character) ?? ClassicGlyphs.source(for: " ")
            guard let source else { continue }               // no glyph at all: nothing to draw
            let rect = ClassicRect(x: x, y: ticker.y, width: width, height: ClassicGlyphs.height)
            drawGlyph(skin, source, at: rect, into: &canvas)
        }

        // 7. kbps and kHz, only when not stopped and when known: right-aligned numbers.
        if state.transport != .stopped {
            if let kbpsValue = state.kbps {
                drawNumber(skin, String(kbpsValue % 1000), in: kbps, into: &canvas)
            }
            if let khzValue = state.khz {
                drawNumber(skin, String(khzValue % 100), in: khz, into: &canvas)
            }
        }

        // 8. Mono / stereo.
        let monoSprite: String
        let stereoSprite: String
        if state.transport != .stopped, let channels = state.channels {
            if channels == 1 {
                monoSprite = "MAIN_MONO_SELECTED"
                stereoSprite = "MAIN_STEREO"
            } else {
                monoSprite = "MAIN_MONO"
                stereoSprite = "MAIN_STEREO_SELECTED"
            }
        } else {
            monoSprite = "MAIN_MONO"
            stereoSprite = "MAIN_STEREO"
        }
        draw(skin, monoSprite, at: mono, into: &canvas)
        draw(skin, stereoSprite, at: stereo, into: &canvas)

        // 9. Volume: the frame of the background column, then the thumb.
        let draggingVolume = state.dragging?.control == .volume
        let shownVolume = draggingVolume ? (state.dragging?.value ?? state.volume) : state.volume
        let volumeValue = min(1, max(0, shownVolume))
        drawSheetPatch(skin, .volume,
                       ClassicRect(x: 0, y: volumeFrame(volumeValue) * 15, width: 68, height: 13),
                       at: ClassicRect(x: volume.x, y: volume.y, width: 68, height: 13),
                       into: &canvas)
        draw(skin, draggingVolume ? "MAIN_VOLUME_THUMB_SELECTED" : "MAIN_VOLUME_THUMB",
             at: ClassicRect(x: volumeThumbX(volumeValue), y: 58, width: 14, height: 11),
             into: &canvas)

        // 10. Balance: the same, from the balance column.
        let draggingBalance = state.dragging?.control == .balance
        let shownBalance = draggingBalance ? (state.dragging?.value ?? state.balance) : state.balance
        let balanceValue = min(1, max(-1, shownBalance))
        drawSheetPatch(skin, .balance,
                       ClassicRect(x: 9, y: balanceFrame(balanceValue) * 15, width: 38, height: 13),
                       at: ClassicRect(x: balance.x, y: balance.y, width: 38, height: 13),
                       into: &canvas)
        draw(skin, draggingBalance ? "MAIN_BALANCE_THUMB_ACTIVE" : "MAIN_BALANCE_THUMB",
             at: ClassicRect(x: balanceThumbX(balanceValue), y: 58, width: 14, height: 11),
             into: &canvas)

        // 11. The equaliser and playlist buttons.
        drawToggleButton(skin, base: "MAIN_EQ_BUTTON", shown: state.equaliserShown,
                         pressed: state.pressed == .equaliser, at: equaliser, into: &canvas)
        drawToggleButton(skin, base: "MAIN_PLAYLIST_BUTTON", shown: state.playlistShown,
                         pressed: state.pressed == .playlist, at: playlist, into: &canvas)

        // 12. The position slider.
        draw(skin, "MAIN_POSITION_SLIDER_BACKGROUND", at: position, into: &canvas)
        let draggingPosition = state.dragging?.control == .position
        var fraction: Double? = nil
        if draggingPosition {
            fraction = min(1, max(0, state.dragging?.value ?? 0))
        } else if state.transport != .stopped, let duration = state.duration, duration > 0 {
            fraction = min(1, max(0, state.elapsed / duration))
        }
        if let fraction {
            let thumbSprite = draggingPosition ? "MAIN_POSITION_SLIDER_THUMB_SELECTED"
                                               : "MAIN_POSITION_SLIDER_THUMB"
            draw(skin, thumbSprite,
                 at: ClassicRect(x: positionThumbX(fraction), y: position.y, width: 29, height: 10),
                 into: &canvas)
        }

        // 13. The transport buttons, each replaced by its _ACTIVE sprite while pressed.
        drawTransport(skin, base: "MAIN_PREVIOUS_BUTTON", active: "MAIN_PREVIOUS_BUTTON_ACTIVE",
                      pressed: state.pressed == .previous, at: previous, into: &canvas)
        drawTransport(skin, base: "MAIN_PLAY_BUTTON", active: "MAIN_PLAY_BUTTON_ACTIVE",
                      pressed: state.pressed == .play, at: play, into: &canvas)
        drawTransport(skin, base: "MAIN_PAUSE_BUTTON", active: "MAIN_PAUSE_BUTTON_ACTIVE",
                      pressed: state.pressed == .pause, at: pause, into: &canvas)
        drawTransport(skin, base: "MAIN_STOP_BUTTON", active: "MAIN_STOP_BUTTON_ACTIVE",
                      pressed: state.pressed == .stop, at: stop, into: &canvas)
        drawTransport(skin, base: "MAIN_NEXT_BUTTON", active: "MAIN_NEXT_BUTTON_ACTIVE",
                      pressed: state.pressed == .next, at: next, into: &canvas)
        drawTransport(skin, base: "MAIN_EJECT_BUTTON", active: "MAIN_EJECT_BUTTON_ACTIVE",
                      pressed: state.pressed == .eject, at: eject, into: &canvas)

        // 14. Shuffle and repeat.
        drawShuffleRepeat(skin, base: "MAIN_SHUFFLE_BUTTON", on: state.shuffle,
                          pressed: state.pressed == .shuffle, at: shuffle, into: &canvas)
        drawShuffleRepeat(skin, base: "MAIN_REPEAT_BUTTON", on: state.repeating,
                          pressed: state.pressed == .repeating, at: repeating, into: &canvas)
    }

    // MARK: Drawing helpers (private)

    /// Whether a point is inside a rectangle.
    private static func contains(_ rect: ClassicRect, x: Int, y: Int) -> Bool {
        x >= rect.x && y >= rect.y && x < rect.x + rect.width && y < rect.y + rect.height
    }

    /// The sprite S, looked up the way `skin.bitmap(for:)` does it — the catalogue, the sheet and
    /// whether the sprite fits it — so the sheet and the source rectangle are at hand to record
    /// (A7). Blitting the sheet at that rectangle gives the same bytes as blitting the cut sprite.
    private static func spriteIn(_ skin: ClassicSkin, _ name: String) -> ClassicSprite? {
        guard let sprite = ClassicSpriteCatalog.sprite(name),
              let sheet = skin.sheets[sprite.sheet],
              ClassicSpriteCatalog.fits(sprite, sheetWidth: sheet.width,
                                        sheetHeight: sheet.height) else { return nil }
        return sprite
    }

    /// "Draw S at R": the sprite's pixels copied to the destination top-left of R, clipped to the
    /// window and to R's width and height; alpha copied as it is, no blending. A sprite smaller
    /// than R leaves the rest as it was. Recorded as one `copy` of the sprite's rectangle, cut to
    /// R, in its sheet.
    private static func draw(_ skin: ClassicSkin, _ spriteName: String, at destination: ClassicRect,
                             into canvas: inout ClassicCanvas) {
        guard let sprite = spriteIn(skin, spriteName),
              let sheet = skin.sheets[sprite.sheet] else { return }
        // Clipped to the destination's width and height: the source patch of the sprite, cut to
        // the rectangle (the MAIN_NEXT_BUTTON sprite is one pixel wider than its rectangle).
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

    /// A glyph of TEXT.BMP drawn from the sheet itself (the catalogue has no per-character
    /// sprites), clipped to the destination's width and height and to the window. Recorded as one
    /// `copy` of the glyph's cell, cut to the destination, in TEXT.
    private static func drawGlyph(_ skin: ClassicSkin, _ source: ClassicRect,
                                  at destination: ClassicRect, into canvas: inout ClassicCanvas) {
        guard let sheet = skin.sheets[.text] else { return }
        let width = min(source.width, destination.width)
        let height = min(source.height, destination.height)
        guard width > 0, height > 0 else { return }
        let patch = ClassicRect(x: source.x, y: source.y, width: width, height: height)
        // A glyph that does not lie entirely in the sheet is skipped, as `cropped` skipped it: a
        // short TEXT.BMP loses the cells below it.
        guard patch.x >= 0, patch.y >= 0,
              patch.x + patch.width <= sheet.width,
              patch.y + patch.height <= sheet.height else { return }
        canvas.blit(sheet, source: patch,
                    destinationX: destination.x, destinationY: destination.y)
        canvas.record(.copy(sheet: .text, source: patch, x: destination.x, y: destination.y))
    }

    /// A rectangle of a sheet (a slider background frame) drawn at a destination, clipped to the
    /// sheet, to the window and to the destination; nothing when the frame lies outside the sheet.
    /// Recorded as one `copy` of the patch that was drawn, at the destination it was drawn to.
    private static func drawSheetPatch(_ skin: ClassicSkin, _ sheetName: ClassicSheet,
                                       _ source: ClassicRect, at destination: ClassicRect,
                                       into canvas: inout ClassicCanvas) {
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

    /// One number of glyphs, right-aligned in its rectangle: each character 5 × 6 from TEXT.BMP,
    /// the last one at the right edge of the rectangle.
    private static func drawNumber(_ skin: ClassicSkin, _ text: String, in rect: ClassicRect,
                                   into canvas: inout ClassicCanvas) {
        let characters = Array(text)
        guard !characters.isEmpty else { return }
        let start = rect.x + rect.width - ClassicGlyphs.width * characters.count
        for (index, character) in characters.enumerated() {
            guard let source = ClassicGlyphs.source(for: character) else { continue }
            drawGlyph(skin, source,
                      at: ClassicRect(x: start + ClassicGlyphs.width * index,
                                      y: rect.y, width: ClassicGlyphs.width,
                                      height: ClassicGlyphs.height),
                      into: &canvas)
        }
    }

    // MARK: Button variants (private)

    /// A toggle button (equaliser, playlist): the base sprite, `_SELECTED` when shown, and the
    /// `_DEPRESSED` / `_DEPRESSED_SELECTED` variants while pressed.
    private static func drawToggleButton(_ skin: ClassicSkin, base: String, shown: Bool,
                                         pressed: Bool, at destination: ClassicRect,
                                         into canvas: inout ClassicCanvas) {
        let name: String
        if pressed {
            name = shown ? base + "_DEPRESSED_SELECTED" : base + "_DEPRESSED"
        } else {
            name = shown ? base + "_SELECTED" : base
        }
        draw(skin, name, at: destination, into: &canvas)
    }

    /// A transport button: the base sprite, or its `_ACTIVE` sprite while pressed.
    private static func drawTransport(_ skin: ClassicSkin, base: String, active: String,
                                      pressed: Bool, at destination: ClassicRect,
                                      into canvas: inout ClassicCanvas) {
        draw(skin, pressed ? active : base, at: destination, into: &canvas)
    }

    /// Shuffle or repeat: the base sprite, `_SELECTED` when on, and the pressed variants.
    private static func drawShuffleRepeat(_ skin: ClassicSkin, base: String, on: Bool,
                                          pressed: Bool, at destination: ClassicRect,
                                          into canvas: inout ClassicCanvas) {
        let name: String
        if pressed {
            name = on ? base + "_SELECTED_DEPRESSED" : base + "_DEPRESSED"
        } else {
            name = on ? base + "_SELECTED" : base
        }
        draw(skin, name, at: destination, into: &canvas)
    }
}