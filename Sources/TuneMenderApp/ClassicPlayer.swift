import AppKit
import Combine
import SwiftUI
import TuneMenderCore

// MARK: - The scale

/// The scales a Classic window is drawn at, in half steps from 0.5× to 4×: one skin pixel for one
/// point at 1×, half a skin pixel for one point at 0.5× (a skin pixel then covers a whole pixel of
/// a Retina screen). 1× is the default: the size the skin was drawn for.
enum ClassicScale {
    /// The eight values the gauge and the Size menu offer. `Visual.classicScale` snaps anything
    /// else to the nearest of them.
    static let values: [Double] = [0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4]

    /// "0.5×", "1×", "1,5×": the user's decimal separator, at most one decimal.
    static func title(_ scale: Double) -> String {
        let number = NumberFormatter()
        number.numberStyle = .decimal
        number.maximumFractionDigits = 1
        number.minimumFractionDigits = 0
        let text = number.string(from: NSNumber(value: scale)) ?? "\(scale)"
        return text + "\u{00d7}"
    }
}

// MARK: - The shape of a window

/// The shape of a Classic panel: the mask of its pixels, and the values the panel had before it
/// became transparent. The skin gives a region for a window form or it gives none; with a region the
/// panel is transparent, has no shadow, and the clicks that fall outside its pixels go to the
/// windows behind. Without one nothing changes, and the panel is given back what it had.
///
/// Shared by the reader and the equaliser: each keeps its own, so that the two panels of the flying
/// player can be shaped or plain at the same time.
@MainActor
final class ClassicShapeKeeper {
    private var mask: [Bool]?
    private var width = 0
    private var height = 0
    private weak var panel: NSWindow?
    /// What the panel was before the shape: given back when the shape goes away.
    private var before: (opaque: Bool, colour: NSColor?, shadow: Bool)?

    /// The shape to keep, for a panel of `width` × `height` skin pixels. A nil mask means the skin
    /// gives no region for the form shown, and the panel goes back to what it was.
    func update(_ mask: [Bool]?, width: Int, height: Int, in panel: NSWindow?) {
        if panel !== self.panel {
            // Another panel: the one before is given back, and this one is taken as it is.
            restore()
            self.panel = panel
        }
        self.mask = mask
        self.width = width
        self.height = height
        guard let panel, mask != nil else {
            restore()
            return
        }
        if before == nil { before = (panel.isOpaque, panel.backgroundColor, panel.hasShadow) }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
    }

    /// Gives the panel back the values it had before the shape.
    func restore() {
        guard let before, let panel else { return }
        panel.isOpaque = before.opaque
        panel.backgroundColor = before.colour
        panel.hasShadow = before.shadow
        self.before = nil
    }

    /// Whether a point of the window in skin pixels is on a pixel of the window. Without a mask
    /// every point is inside, and the view takes every click as it did before.
    func inside(x: Int, y: Int) -> Bool {
        guard let mask else { return true }
        guard x >= 0, y >= 0, x < width, y < height else { return false }
        return mask[y * width + x]
    }
}

// MARK: - Keyboard focus

/// A Classic window whose controls the keyboard reaches: the controller hands key events here while
/// the focus setting is on, and the view says whether it used the event. Shared by the reader, the
/// equaliser and the playlist window.
@MainActor
protocol ClassicKeyboardFocus: AnyObject {
    /// Handles a key of a window that has the keyboard: Tab and Shift-Tab move between the
    /// focusable controls, Space and Return press a focused button, the arrows step a focused
    /// slider, Escape clears the focus. True when the event was used; false lets it go on as before.
    func handleFocusKey(_ event: NSEvent) -> Bool
}

// MARK: - The Classic main window

/// The reader of the detached player when a Classic skin is chosen: the 275 × 116 window of the
/// skin, drawn as one picture at its scale (half steps from 0.5× to 4×). No SwiftUI inside: the picture is composed in
/// Core, the mouse and the keyboard of the window are routed here, and every part is in the
/// accessibility tree as an element of its own.
///
/// The skin and its composed density arrive at init and may change while the window is open
/// (`classicSkinChanged(to:density:)`, tasks/084 B1-B2): the composition caches go, the interaction
/// state does not. Above density 1 the window draws through its `ClassicHDSurface`: recorded
/// drawings, tiles of 32-by-32 skin pixels, the visualiser in its own patch layer; at density 1 the
/// picture path of before stays, byte for byte.
@MainActor
final class ClassicMainView: ClassicSkinDropView, ClassicKeyboardFocus {
    /// One skin pixel and the width of the window in pixels.
    private static let width = 275, height = 116
    /// Where the visualiser mode is kept, and the rate of the one timer of the window.
    private static let visKey = "playerClassicVis"
    private static let visTick = DispatchTimeInterval.microseconds(33_333)
    /// How long the ticker waits between two steps, however often the timer runs.
    private static let tickerEvery = 0.22
    /// How many samples the oscilloscope draws: the first of the 1024 read.
    private static let visTrace = 576
    /// The rectangle the system-font ticker is written in, in skin pixels: a little taller than the
    /// glyph row (111, 27, 154, 6) so that the font of the Mac fits at 7 × scale points.
    private static let tickerTextRect = ClassicRect(x: 111, y: 25, width: 154, height: 10)

    private unowned let player: Player
    private unowned let visual: Visual
    private unowned let controller: FlyingPlayerController
    /// The skin drawn, and the composed density it was asked for (tasks/084 A6): both may change
    /// while the window is open, through `classicSkinChanged(to:density:)`.
    private var skin: ClassicSkin
    private var hdDensity: ClassicHDDensity
    /// The scale actually drawn: at least one screen pixel per skin pixel (see
    /// `FlyingPlayerController.classicDrawnScale()`), so 0.5× stays sharp on a Retina screen.
    private let scale: CGFloat

    private var tickerStep = 0
    /// Whether the clock runs at the visualiser's 30 Hz, or at the ticker's step only.
    private var clockFast = false
    private var pressed: ClassicMainControl?
    private var dragging: (control: ClassicMainControl, value: Double)?
    /// The button held at `mouseDown`, so that it comes back while the pointer is over it again.
    private var heldButton: ClassicMainControl?
    /// The track the position slider started on: a drag dropped on another track seeks nowhere.
    private var dragTrack: URL?
    /// Stop was pressed: the window stays stopped until the music starts again.
    private var stoppedByHand = false
    private var lastState: ClassicMainState?
    /// The place of the focused control in `focusableControls`, when the focus setting is on.
    /// Kept over the redraws, cleared when the form changes (the shade).
    private var focusIndex: Int?
    /// The form shown at the last refresh, to know when the focus has to go.
    private var lastShaded = false
    /// The title in the font of the Mac, over the bitmap: nil until the layer is first needed.
    private var tickerLayer: CATextLayer?

    /// One timer at 30 Hz: the frames of the visualiser, and the ticker's step every 0.22 s. It runs
    /// only while the window is seen and something of it moves.
    private var clock: DispatchSourceTimer?
    /// When the ticker last stepped, and when the visualiser last looked at what is being heard.
    private var lastStep = Date()
    private var lastVis = Date()
    /// What the visualiser shows, from `UserDefaults`: the spectrum, the oscilloscope, or nothing.
    private var visMode: ClassicVisualiserMode = .spectrum
    /// The analysis of what is being heard: 19 bands through the smoother, and the samples the
    /// oscilloscope draws. Empty while the music does not play, so the background shows.
    private let spectrum = Spectrum(size: 1024)
    private var smoother = Spectrum.Smoother(count: ClassicVisualiser.wideBars)
    private var visBands: [Float] = []
    private var visPeaks: [Float] = []
    private var visSamples: [Float] = []
    /// The window as it was composed, without the visualiser: one picture per state change, and per
    /// frame of the visualiser only the 76 × 16 picture is drawn on a copy of it. Only at density 1;
    /// above it, `keptDrawing` takes its place.
    private var kept: ClassicBitmap?
    /// The window as recorded for the renderer, above density 1 (tasks/084 B2): one per state
    /// change in the whole form, one per frame in the shade, whose small visualiser is part of the
    /// drawing.
    private var keptDrawing: ClassicDrawing?
    /// The shape of the window, when the skin gives a region for the form shown.
    private let shape = ClassicShapeKeeper()
    private var region: (mode: ClassicRegionMode, mask: [Bool]?)?
    /// The counters `classic.perf` reads (B4), the HD surface of this window, and the visualiser's
    /// patch layer above density 1. All three are made on the first refresh that needs them.
    /// The counters of `classic.perf` (B4): those of the window, kept by the controller, so a
    /// view made again during a measurement goes on counting in the same place.
    private let hdStats: ClassicHDStats
    /// Out of its window after having been in one (a view replaced, the player closed): it draws
    /// nothing more, so it does no work and counts nothing once its window took its counters.
    private var classicDetached = false
    private var hd: ClassicHDSurface?
    private var visPatch: ClassicHDVisualiserPatch?
    /// The HD side of the layer was left with a picture at the last refresh: it goes when the
    /// window draws at density 1 again.
    private var hadHDContents = false

    /// The layer's filters for the density shown: at density 1 the picture is the layer's
    /// contents and stays sharp; above it the tiles carry the picture and the layer's own
    /// contents go, with the tiles' minification filter (B2).
    private func applyFilters() {
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = skin.density > 1 ? .linear : .nearest
    }

    private var windowObservers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var accessibilityItems: [(control: ClassicMainControl, element: ClassicAccessibilityItem)] = []


    init(player: Player, visual: Visual, controller: FlyingPlayerController,
         skin: ClassicSkin, density: ClassicHDDensity, scale: CGFloat) {
        self.player = player
        self.visual = visual
        self.controller = controller
        self.hdStats = controller.classicStats.reader
        self.skin = skin
        self.hdDensity = density
        self.scale = scale
        // Shaded, the reader is the 275 × 14 strip of its skin.
        let height = visual.classicShaded ? ClassicMainShade.size.height : ClassicMainView.height
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(ClassicMainView.width) * scale,
                                 height: CGFloat(height) * scale))
        receiveSkins(controller)
        visMode = ClassicVisualiserMode(rawValue: UserDefaults.standard.string(forKey: Self.visKey) ?? "") ?? .spectrum
        // The bars of the classic visualiser fall slower than the app's own, and hold their peaks a
        // little longer: 2.2 and 0.6 per second, as the reference draws them.
        smoother.fall = 2.2
        smoother.peakFall = 0.6
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layerContentsPlacement = .scaleProportionallyToFit
        layerContentsRedrawPolicy = .never
        focusRingType = .none
        buildAccessibility()
        observePlayer()
    }

    required init?(coder: NSCoder) { return nil }

    deinit {
        clock?.cancel()
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// A new skin, or new pictures of the same skin (tasks/084 B2): the composition caches go, so
    /// the next refresh composes with the new skin, and the region cache goes with it because the
    /// mask comes from the skin. Above density 1 the HD surface is reset too: the renderer goes with
    /// its counters folded into the stats, the tiles and the patch go, and the next refresh rebuilds
    /// everything at the new density. Everything the user is doing stays: the ticker's place, the
    /// press, the drag, the held button, the focus, the visualiser's mode and analysis. The view
    /// itself is not replaced.
    func classicSkinChanged(to skin: ClassicSkin, density: ClassicHDDensity) {
        // One change of the layers, without animation (B2).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.skin = skin
        self.hdDensity = density
        kept = nil
        keptDrawing = nil
        lastState = nil
        region = nil
        hadHDContents = false
        layer?.contents = nil
        applyFilters()
        hd?.reset()
        visPatch?.remove()
        refresh()
    }

    /// Everything drawn again, as after a state change: when the HD picture changes how it is
    /// shown (`classic.tiles`, B4).
    func classicRedraw() {
        lastState = nil
        refresh()
    }

    /// `classic.freeze` (B4) changed: frozen, the ticker goes back to its first step (the time is
    /// shown, the title at its start) and the clocks stop, so two runs give the same picture;
    /// thawed, they run again as the state asks.
    func classicFreezeChanged() {
        if controller.classicFrozen { tickerStep = 0 }
        updateTimer()
        refresh()
    }

    /// The counters of `classic.perf` (B4), and those of the renderer alive now.
    var hdPerfStats: ClassicHDStats { hdStats }
    var hdLiveCounters: ClassicHDStats.RendererCounters {
        hd.map { ClassicHDStats.RendererCounters($0.renderer) } ?? ClassicHDStats.RendererCounters()
    }

    /// The HD surface of this window, made on first use (tasks/084 B2). It owns the renderer and
    /// the tiles; the view feeds it the recorded drawing of the state.
    private var surface: ClassicHDSurface {
        if let hd { return hd }
        let made = ClassicHDSurface(view: self, controller: controller, stats: hdStats)
        hd = made
        return made
    }

    /// The visualiser's patch layer of the whole form, made with the surface.
    private var patch: ClassicHDVisualiserPatch {
        if let visPatch { return visPatch }
        let made = ClassicHDVisualiserPatch(surface: surface, stats: hdStats)
        visPatch = made
        return made
    }

    // MARK: The view

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The clicks that fall on a pixel the shape lets through reach the windows behind. The point
    /// comes in the view's own coordinates: flipped, y grows downwards as the skin's does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let found = super.hitTest(point) else { return nil }
        guard found === self else { return found }
        // `point` is in the superview's coordinates: into the view's own, flipped as the skin's.
        let local = convert(point, from: superview)
        let side = CGFloat(scale)
        let x = Int((local.x / side).rounded(.down))
        let y = Int((local.y / side).rounded(.down))
        return shape.inside(x: x, y: y) ? self : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        classicDetached = window == nil
        // The backing layer may be made only once the view has a window. Above density 1 the
        // tiles carry the picture and the layer's own contents go, so the minification filter is
        // the tiles' one; at density 1 the picture is the layer's contents, sharp as before.
        applyFilters()
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
        if let window {
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification,
                                              NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification,
                                              NSWindow.didBecomeMainNotification,
                                              NSWindow.didResignMainNotification]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.updateTimer()
                        self.refresh()
                    }
                }
            }
            updateTimer()
            refresh()
        } else {
            // The view is out of the panel: the panel goes back to what it was, so that the
            // playlist or the native player takes over an opaque, shadowed window.
            shape.restore()
            updateTimer()
        }
    }

    // MARK: The picture

    /// Reads the player, composes the window again when anything of what it shows has changed, draws
    /// the visualiser over it, and keeps the accessibility tree in step with it. The call and the
    /// state change are counted for `classic.perf` (B4).
    private func refresh() {
        guard !classicDetached else { return }
        let began = hdStats.refreshBegan()
        defer { hdStats.refreshEnded(began) }
        let state = currentState()
        let shaded = visual.classicShaded
        // The form changed (shade or unshade): the controls are not the same, and the focus goes.
        let formChanged = shaded != lastShaded
        if formChanged {
            lastShaded = shaded
            focusIndex = nil
        }
        updateAccessibility(state)
        // The music may have started or stopped since the window was last looked at.
        updateTimer()
        updateShape()
        let changed = state != lastState
        if changed {
            lastState = state
            hdStats.countedStateChange()
        }
        if !player.isPlaying {
            // Nothing is being heard: the last frame shows the background and the dots, and the
            // bars and the trace are gone — before anything is composed or recorded with them.
            visBands = []
            visPeaks = []
            visSamples = []
        }
        if skin.density > 1 {
            if shaded {
                // The shade's small visualiser is part of its drawing: the drawing is recorded
                // every frame, and only the visualiser's rectangle goes dirty (B2).
                let small = visMode == .off ? nil
                    : ClassicVisualiser.renderSmall(skin.visualizer, mode: visMode, bands: visBands,
                                                   samples: visSamples)
                keptDrawing = ClassicMainShade.drawing(skin, state, small: small)
                hdStats.countedDrawing()
            } else if changed || formChanged {
                // Above density 1 the whole form is recorded for the renderer, one recording per
                // state change, and again when the window comes out of the shade (the state does
                // not carry the form); the visualiser goes in its own patch layer (B2).
                keptDrawing = ClassicMainWindow.drawing(skin, state)
                hdStats.countedDrawing()
            }
        } else if changed || formChanged {
            // The window without its visualiser: kept, so that a frame of the visualiser draws the
            // 76 × 16 picture on a copy of it and composes nothing else. The shade form composes
            // its own picture every time: it is 275 × 14, and its small visualiser is part of it.
            kept = shaded ? nil : ClassicMainWindow.compose(skin, state)
        }
        // Above density 1, and when coming back from it, the layers change without animation
        // (B2); at density 1 the path of before stays as it was.
        let transitional = skin.density > 1 || hadHDContents
        if transitional {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        draw(state: state, shaded: shaded)
        if transitional { CATransaction.commit() }
    }

    /// The picture on the layer: the window kept from the last state change, the visualiser drawn on
    /// a copy of it, and the pixels the skin's region leaves out taken away.
    private func draw(state: ClassicMainState, shaded: Bool) {
        if skin.density > 1 {
            drawHD(state: state, shaded: shaded)
            updateTickerLayer()
            return
        }
        var bitmap: ClassicBitmap
        if shaded {
            let small = visMode == .off ? nil
                : ClassicVisualiser.renderSmall(skin.visualizer, mode: visMode, bands: visBands,
                                               samples: visSamples)
            bitmap = ClassicMainShade.compose(skin, state, small: small)
        } else {
            guard let kept else { return }
            bitmap = kept
            if visMode != .off {
                let picture = ClassicVisualiser.render(skin.visualizer, mode: visMode, bands: visBands,
                                                       peaks: visPeaks, samples: visSamples)
                bitmap = ClassicVisualiser.place(picture, on: bitmap, x: ClassicVisualiser.origin.x,
                                                 y: ClassicVisualiser.origin.y)
            }
        }
        // The pixels the skin's region leaves out are gone from the picture as well as from the
        // clicks, so the shape of the window is the shape of its pixels.
        if let mask = region?.mask { bitmap = ClassicShape.apply(mask, to: bitmap) }
        // The focus ring: the setting on, the window has the keyboard and a control is focused —
        // a dotted outline around that control, over the composed picture.
        if let rect = focusRect(shaded: shaded) { bitmap = ClassicFocus.outline(bitmap, rect) }
        layer?.contents = Self.image(from: bitmap)
        hdStats.countedBytesToLayers(4 * bitmap.width * bitmap.height)
        // Back at density 1: the HD side of the layer goes (the tiles would cover the picture),
        // and with them the visualiser's patch.
        if hadHDContents {
            hadHDContents = false
            hd?.reset()
            visPatch?.remove()
        }
        updateTickerLayer()
    }

    /// The rectangle of the focused control in the form shown, in skin pixels: the focus setting on,
    /// the window has the keys and a control is focused. Shared by the two drawing paths.
    private func focusRect(shaded: Bool) -> ClassicRect? {
        guard visual.classicFocusRing, Self.hasKeys(window),
              let index = focusIndex, focusableControls.indices.contains(index) else { return nil }
        return shaded ? ClassicMainShade.frame(of: focusableControls[index])
                      : ClassicMainWindow.frame(of: focusableControls[index])
    }

    /// The HD drawing of the window (tasks/084 B2): the recorded drawing goes to the surface with
    /// the mask and the focus, and the surface renews the tiles that changed. In the whole form the
    /// visualiser is a patch layer of its own, redone when its picture, the mask, the focus or the
    /// background under it moved; in the shade it is part of the drawing and needs no patch.
    private func drawHD(state: ClassicMainState, shaded: Bool) {
        guard let drawing = keptDrawing else {
            // Nothing recorded for this state: the shade always records, the whole form records on
            // every state change, so this only happens before the first refresh after a skin went
            // in without a state change. Nothing is drawn, as the 1x path does when it has no kept
            // picture.
            visPatch?.remove()
            return
        }
        let c = skin.density
        let identity = visual.classicHDState.generation * 16 + c
        let mask = region?.mask
        let focus = focusRect(shaded: shaded)
        let rendered = surface.update(drawing: drawing, skin: skin, identity: identity,
                                      scale: scale, mask: mask, focus: focus)
        // The 1x picture of the layer goes: the tiles are above an empty layer's contents.
        hadHDContents = true
        if layer?.contents != nil { layer?.contents = nil }
        if shaded {
            visPatch?.remove()
            return
        }
        if visMode == .off {
            visPatch?.remove()
            return
        }
        let picture = ClassicVisualiser.render(skin.visualizer, mode: visMode, bands: visBands,
                                               peaks: visPeaks, samples: visSamples)
        patch.update(picture: picture, scale: scale, c: c, mask: mask,
                     maskSize: (ClassicMainView.width, ClassicMainView.height),
                     focus: focus,
                     backgroundMoved: rendered.full
                         || ClassicHDVisualiserPatch.backgroundMoved(rendered.dirty))
    }

    // MARK: The title in the font of the Mac

    /// Whether the title is written with the font of the Mac instead of the skin's: the setting
    /// is on, or the skin's font cannot write the text. Shaded, the window has no title at all.
    private func systemFontWrites(_ text: String, shaded: Bool) -> Bool {
        !text.isEmpty && !shaded && (visual.classicSystemFont || !ClassicGlyphs.covers(text))
    }

    /// The title as a `CATextLayer` over the bitmap: shown when `systemFontWrites` says so, and
    /// then the state's ticker is empty and the skin's cells stay blank. No scrolling — the layer
    /// truncates at its end — and no implicit animation anywhere.
    private func updateTickerLayer() {
        let text = tickerText()
        let shaded = visual.classicShaded
        guard systemFontWrites(text, shaded: shaded), let layer else {
            tickerLayer?.isHidden = true
            return
        }
        let ticker: CATextLayer
        if let made = tickerLayer {
            ticker = made
        } else {
            let made = CATextLayer()
            made.isGeometryFlipped = true       // the view is flipped: y grows downwards, as the skin's
            made.isWrapped = false
            made.truncationMode = .end
            made.actions = ["string": NSNull(), "font": NSNull(), "fontSize": NSNull(),
                            "foregroundColor": NSNull(), "contents": NSNull(), "contentsScale": NSNull(),
                            "bounds": NSNull(), "position": NSNull(), "opacity": NSNull(),
                            "hidden": NSNull(), "isHidden": NSNull()]
            layer.addSublayer(made)
            tickerLayer = made
            ticker = made
        }
        let side = CGFloat(scale)
        let rect = Self.tickerTextRect
        ticker.frame = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                              width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
        let size = CGFloat(7 * scale)
        let font = NSFont.systemFont(ofSize: size)
        ticker.font = CTFontCreateWithName(font.fontName as CFString, size, nil)
        ticker.fontSize = size
        let ink = ClassicGlyphs.colours(skin)?.ink ?? skin.playlist.normal
        ticker.foregroundColor = NSColor(srgbRed: CGFloat(ink.red) / 255, green: CGFloat(ink.green) / 255,
                                         blue: CGFloat(ink.blue) / 255, alpha: 1).cgColor
        ticker.contentsScale = window?.backingScaleFactor ?? 1
        ticker.string = text
        ticker.isHidden = false
    }

    /// What the visualiser draws from what is being heard: the 1024 samples played in the last
    /// second, in mono, 19 bands through the smoother, and the first 576 samples for the
    /// oscilloscope. When there is nothing to read the bands keep falling.
    private func takeVis(now: Date) {
        let elapsed = Float(max(0, min(0.5, now.timeIntervalSince(lastVis))))
        lastVis = now
        var bands: [Float] = []
        var samples: [Float] = []
        if let heard = visual.analyser.window(at: player.analysisPosition, count: spectrum.size) {
            // Mono: the mean of the two channels, as the classic visualiser draws one trace.
            let count = min(heard.left.count, heard.right.count)
            var mono = [Float](repeating: 0, count: count)
            for index in 0..<count { mono[index] = (heard.left[index] + heard.right[index]) / 2 }
            bands = spectrum.bands(mono, sampleRate: heard.rate, count: ClassicVisualiser.wideBars)
            samples = Array(mono.prefix(Self.visTrace))
        }
        smoother.update(bands, elapsed: elapsed)
        visBands = smoother.values
        visPeaks = smoother.peaks
        visSamples = samples
    }

    /// The region the skin gives for the form shown, read once per form: while there is one the
    /// window is transparent and shadowless and the clicks outside it go through.
    private func updateShape() {
        let mode: ClassicRegionMode = visual.classicShaded ? .windowShade : .normal
        if let region, region.mode == mode {
            shape.update(region.mask, width: ClassicMainView.width,
                         height: visual.classicShaded ? ClassicMainShade.size.height : ClassicMainView.height,
                         in: window)
            return
        }
        let mask = ClassicShape.mask(skin, mode)
        region = (mode: mode, mask: mask)
        shape.update(mask, width: ClassicMainView.width,
                     height: visual.classicShaded ? ClassicMainShade.size.height : ClassicMainView.height,
                     in: window)
    }

    /// The rectangle the visualiser takes in the form shown, in skin pixels: the 76 × 16 of the
    /// window, the 38 × 5 of its strip. A click there changes what the visualiser shows.
    private var visRect: (x: Int, y: Int, width: Int, height: Int) {
        if visual.classicShaded {
            let small = ClassicVisualiser.smallSize
            return (79, 5, small.width, small.height)
        }
        return (ClassicVisualiser.origin.x, ClassicVisualiser.origin.y,
                ClassicVisualiser.size.width, ClassicVisualiser.size.height)
    }

    /// The next thing the visualiser shows: the spectrum, the oscilloscope, then nothing.
    private func cycleVis() {
        let all = ClassicVisualiserMode.allCases
        let next = all[(all.firstIndex(of: visMode).map { $0 + 1 } ?? 0) % all.count]
        visMode = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.visKey)
        refresh()
    }

    private func currentState() -> ClassicMainState {
        var state = ClassicMainState()
        state.transport = currentTransport()
        state.focused = window?.isKeyWindow == true || window?.isMainWindow == true
        state.elapsed = player.playhead.position
        state.duration = player.playhead.duration > 0 ? player.playhead.duration : nil
        state.showsRemaining = UserDefaults.standard.bool(forKey: "playerClassicRemaining")
        state.volume = Double(player.volume)
        state.balance = player.shaping.balance
        state.shuffle = player.shuffles
        state.repeating = player.again != .off
        state.equaliserShown = visual.flyingEqualiser != .hidden
        state.playlistShown = visual.flyingQueue != .hidden
        if let track = player.current, track.bitrate > 0 { state.kbps = track.bitrate }
        if player.playingRate > 0 { state.khz = Int((Double(player.playingRate) / 1000).rounded()) }
        state.channels = nil
        let ticker = tickerText()
        // The font of the Mac writes the title when it takes over: the bitmap keeps its blank cells.
        state.ticker = systemFontWrites(ticker, shaded: visual.classicShaded) ? "" : ticker
        state.tickerStep = tickerStep
        state.pressed = pressed
        state.dragging = dragging
        return state
    }

    /// Playing, stopped, or paused. Stop by hand stays until the music starts again.
    private func currentTransport() -> ClassicMainState.Transport {
        if player.isPlaying {
            stoppedByHand = false
            return .playing
        }
        if player.current == nil || stoppedByHand { return .stopped }
        return .paused
    }

    /// "3. Artist - Title", the title from the file name when the tag has none.
    private func tickerText() -> String {
        guard let track = player.current else { return "" }
        let title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
        return "\(player.index + 1). \(track.artist) - \(title)"
    }

    /// The composed RGBA bytes as a picture, shown with no interpolation: one skin pixel is a
    /// square of points. Straight alpha, as the HD pictures: the skin's region sets the alpha of
    /// the pixels it leaves out to 0 and keeps their colour, which must not show through.
    /// Shared with the playlist window, which composes its frame the same way.
    nonisolated static func image(from bitmap: ClassicBitmap) -> CGImage? {
        let width = bitmap.width, height = bitmap.height
        guard width > 0, height > 0, bitmap.pixels.count == 4 * width * height,
              let provider = CGDataProvider(data: Data(bitmap.pixels) as CFData) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue).union(.byteOrder32Big)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: 4 * width, space: space, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: The clock

    /// The player, its playhead and the visualisations: their changes redraw the window. The values
    /// are read on the next turn of the main loop, once the change has been made.
    private func observePlayer() {
        let soon: () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        player.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        player.playhead.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        visual.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
    }

    /// One timer, only while the window is seen and something of it moves: the paused digits blink,
    /// a long ticker scrolls, a playing window keeps its time in step, and the visualiser draws its
    /// 30 frames a second while the music plays. One timer does all of it: the ticker steps every
    /// 0.22 s, counted from the time that has gone by.
    private func updateTimer() {
        // `classic.freeze` (B4) holds every clock of the window, kept by the controller.
        guard seen, !controller.classicFrozen else { stopClock(); return }
        let transport = currentTransport()
        // The digits blink while the music is paused and a long ticker scrolls; the visualiser draws
        // while the music plays and the mode is not off. While the music plays and neither of those
        // holds, the player's own quarter-second tick is enough and no clock of this view runs. A
        // title in the font of the Mac does not scroll, so it never keeps the clock running.
        let ticker = tickerText()
        let scrolls = ticker.count >= 31 && !systemFontWrites(ticker, shaded: visual.classicShaded)
        let moving = transport == .paused || scrolls
        let watching = player.isPlaying && visMode != .off
        // The visualiser needs its 30 frames a second; the blink and the ticker need only a step
        // every 0.22 s, and then the clock wakes the app no more often than that.
        if watching {
            startClock(fast: true)
        } else if moving {
            startClock(fast: false)
        } else {
            stopClock()
        }
    }

    private func startClock(fast: Bool) {
        if clock != nil, clockFast == fast { return }
        stopClock()
        clockFast = fast
        let now = Date()
        lastStep = now
        lastVis = now
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let every: DispatchTimeInterval = fast ? Self.visTick : .milliseconds(Int(Self.tickerEvery * 1000))
        timer.schedule(deadline: .now() + every, repeating: every,
                       leeway: fast ? .milliseconds(2) : .milliseconds(20))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hdStats.countedWake()
                let now = Date()
                // The slow clock fires every 0.22 s give or take its leeway: a step a hair early
                // still counts, or the ticker would move every other tick.
                let slack = self.clockFast ? 0 : 0.03
                let due = now.timeIntervalSince(self.lastStep) >= Self.tickerEvery - slack
                if due {
                    self.lastStep = now
                    self.tickerStep += 1
                }
                // The visualiser only while the music plays and the window is seen.
                let watching = self.player.isPlaying && self.visMode != .off
                    && self.seen
                if watching { self.takeVis(now: now) }
                // Between two steps of the ticker, with nothing to draw, the frame is skipped.
                if due || watching { self.refresh() }
            }
        }
        timer.resume()
        clock = timer
    }

    /// For the debug script only: the window counts as seen while the screen is locked, so that a
    /// run without a screen can check what the timer draws.
    static var assumeSeen = false
    /// For the debug script only: every Classic window counts as having the keys, so that a run
    /// without a screen can check the focus outline.
    static var assumeKey = false
    /// Whether a Classic window has the keys, for the focus outline.
    static func hasKeys(_ window: NSWindow?) -> Bool { assumeKey || window?.isKeyWindow == true }

    /// The window is on screen and not hidden behind others: only then does anything of it move.
    private var seen: Bool {
        Self.assumeSeen || window?.occlusionState.contains(.visible) == true
    }

    private func stopClock() {
        clock?.cancel()
        clock = nil
    }

    // MARK: The mouse

    /// The event in skin pixels: the window is flipped, so y grows downwards as the skin's does.
    private func windowPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        Self.skinPoint(event, in: self, scale: scale)
    }

    /// The same conversion for any Classic view drawn at any scale (half steps from 0.5× to 4×).
    static func skinPoint(_ event: NSEvent, in view: NSView, scale: CGFloat) -> (x: Int, y: Int) {
        let point = view.convert(event.locationInWindow, from: nil)
        return (Int((point.x / scale).rounded(.down)),
                Int((point.y / scale).rounded(.down)))
    }

    /// The control under a point of the window in skin pixels, for the form shown.
    private func control(at point: (x: Int, y: Int)) -> ClassicMainControl? {
        if visual.classicShaded { return ClassicMainShade.control(at: point.x, point.y) }
        return ClassicMainWindow.control(at: point.x, point.y)
    }

    /// The value of a slider under a point, for the form shown. The position slider of the strip is
    /// 17 wide and its thumb 3, so the thumb travels 14 pixels: the fraction is the one the strip's
    /// own thumb is drawn at.
    private func sliderValue(_ control: ClassicMainControl, x: Int) -> Double? {
        if visual.classicShaded, control == .position {
            guard let rect = ClassicMainShade.frame(of: .position) else { return nil }
            let travel = max(1, rect.width - 3)
            return min(1, max(0, Double(x - rect.x) / Double(travel)))
        }
        return ClassicMainWindow.sliderValue(control, x: x)
    }

    override func mouseDown(with event: NSEvent) {
        let point = windowPoint(event)
        // The visualiser is not a control of the window: a click there changes what it shows, and
        // does not move the window.
        let vis = visRect
        if point.x >= vis.x, point.x < vis.x + vis.width, point.y >= vis.y, point.y < vis.y + vis.height {
            cycleVis()
            return
        }
        let control = self.control(at: point)
        guard let control, control != .titleBar else {
            // A double click on the title bar shades the window and leaves it where it is.
            if event.clickCount == 2 { visual.classicShaded.toggle() } else { window?.performDrag(with: event) }
            return
        }
        switch control {
        case .position:
            // The position is only known once the duration is.
            guard player.playhead.duration > 0, let value = sliderValue(control, x: point.x) else { return }
            dragTrack = player.current?.id
            dragging = (control: control, value: value)
        case .volume, .balance:
            guard let value = sliderValue(control, x: point.x) else { return }
            dragging = (control: control, value: value)
            applyLive(control, value)
        case .ticker:
            return
        default:
            pressed = control
            heldButton = control
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = windowPoint(event)
        if let dragging {
            guard let value = sliderValue(dragging.control, x: point.x) else { return }
            self.dragging = (control: dragging.control, value: value)
            if dragging.control == .volume || dragging.control == .balance { applyLive(dragging.control, value) }
            refresh()
            return
        }
        guard let heldButton else { return }
        let over = self.control(at: point) == heldButton ? heldButton : nil
        if over != pressed {
            pressed = over
            refresh()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = windowPoint(event)
        if let dragging {
            if dragging.control == .position, player.current?.id == dragTrack,
               player.playhead.duration > 0 {
                player.seek(to: dragging.value * player.playhead.duration)
            }
            self.dragging = nil
            dragTrack = nil
            refresh()
        }
        if let pressed, let control = self.control(at: point), control == pressed {
            self.pressed = nil
            heldButton = nil
            refresh()
            act(pressed)
            return
        }
        if pressed != nil {
            pressed = nil
            refresh()
        }
        heldButton = nil
    }

    /// Volume and balance are heard as they are dragged; the position only shows where it would go.
    private func applyLive(_ control: ClassicMainControl, _ value: Double) {
        switch control {
        case .volume:
            player.volume = Float(min(1, max(0, value)))
        case .balance:
            var shaped = player.shaping
            shaped.balance = value
            player.setShaping(shaped)
        default:
            break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        showOptionsMenu()
    }

    // MARK: The keyboard focus

    /// The controls the keyboard reaches in the form shown, in the order of the accessibility
    /// list: those with a frame in this form, and so enabled. The title bar was left out of the
    /// list when it was built; the shade has no room for most of the controls, and they drop out.
    private var focusableControls: [ClassicMainControl] {
        let shaded = visual.classicShaded
        return accessibilityItems.map { $0.control }.filter { control in
            let rect = shaded ? ClassicMainShade.frame(of: control)
                              : ClassicMainWindow.frame(of: control)
            return rect != nil
        }
    }

    func handleFocusKey(_ event: NSEvent) -> Bool {
        let controls = focusableControls
        guard !controls.isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 48:                                        // Tab: the next control, wrapping; from
            let current = focusIndex.flatMap { controls.indices.contains($0) ? $0 : nil }
            if let current {                            // nothing, the first (Shift-Tab: the last).
                focusIndex = shift ? (current - 1 + controls.count) % controls.count
                                   : (current + 1) % controls.count
            } else {
                focusIndex = shift ? controls.count - 1 : 0
            }
            refresh()
            return true
        case 53:                                        // Escape: the focus goes.
            guard focusIndex != nil else { return false }
            focusIndex = nil
            refresh()
            return true
        case 36, 76, 49:                                // Return, Enter, Space: press a focused button.
            // A key held down presses once: its repeats are taken and do nothing.
            if event.isARepeat { return focusIndex != nil }
            guard let index = focusIndex, controls.indices.contains(index),
                  Self.role(for: controls[index]) == .button else { return false }
            act(controls[index])
            return true
        case 123, 125, 124, 126:                        // the arrows: step a focused slider.
            guard let index = focusIndex, controls.indices.contains(index),
                  Self.role(for: controls[index]) == .slider else { return false }
            keyboardStep(controls[index], down: event.keyCode == 123 || event.keyCode == 125)
            return true
        default:
            return false
        }
    }

    /// One step of a slider from the keyboard: volume 0.05 and balance 0.1 through the same path
    /// as a drag, position 5 seconds and only while the length of the track is known.
    private func keyboardStep(_ control: ClassicMainControl, down: Bool) {
        let step = down ? -1.0 : 1.0
        switch control {
        case .volume:
            applyLive(.volume, min(1, max(0, Double(player.volume) + 0.05 * step)))
        case .balance:
            applyLive(.balance, min(1, max(-1, player.shaping.balance + 0.1 * step)))
        case .position:
            let duration = player.playhead.duration
            guard duration > 0 else { return }
            let target = min(max(0, player.playhead.position + 5 * step), duration)
            player.seek(to: target)
        default:
            break
        }
        refresh()
    }

    // MARK: The actions

    private func act(_ control: ClassicMainControl) {
        switch control {
        case .previous: player.previous()
        case .next: player.next()
        case .play:
            if !player.isPlaying, player.current != nil { player.toggle() }
        case .pause:
            if player.isPlaying { player.toggle() }
        case .stop:
            if player.isPlaying { player.toggle() }
            player.seek(to: 0)
            stoppedByHand = true
        case .eject: openFiles()
        case .shuffle: player.shuffles.toggle()
        case .repeating: player.again = player.again == .off ? .all : .off
        case .equaliser: controller.toggleEqualiser()
        case .playlist: controller.toggleQueue()
        case .time: toggleRemaining()
        case .close, .minimise: closeReader()
        case .options: showOptionsMenu()
        case .shade:
            // The window is shaded to its strip, or back to the whole window; the controller takes
            // the new size and the modules docked to it follow.
            visual.classicShaded.toggle()
        case .ticker, .titleBar, .volume, .balance, .position:
            break
        }
    }

    private func toggleRemaining() {
        let defaults = UserDefaults.standard
        defaults.set(!defaults.bool(forKey: "playerClassicRemaining"), forKey: "playerClassicRemaining")
        refresh()
    }

    /// The cross of the native reader, word for word.
    private func closeReader() {
        if visual.solo { controller.model.closePlayerAlone() } else { visual.playerDetached = false }
    }

    /// Eject: the files and folders chosen join the queue and the first of them plays.
    private func openFiles() {
        Self.openFiles(controller: controller, prompt: L("Play"))
    }

    /// The files and folders chosen join the end of the queue as dropped files do; the first of
    /// them starts. Shared with the playlist window's "Add files…".
    /// A folder chosen here stands for the music inside it (`OpenedBatch.withFolderContents`),
    /// walked away from the main thread. `foldersOnly`: the playlist's "Add a folder" item.
    /// `startsPlaying`: Eject plays what it opens; the playlist's Add items only add to the end of
    /// the queue, the music going on.
    static func openFiles(controller: FlyingPlayerController, prompt: String, foldersOnly: Bool = false,
                          startsPlaying: Bool = true) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !foldersOnly
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }
        let model = controller.model
        Task {
            let files = await Task.detached { OpenedBatch.withFolderContents(urls) }.value
            let batch = await OpenedBatch.expand(files)
            model.receive(batch, startsPlaying: startsPlaying)
        }
    }

    // MARK: The options menu

    /// Right-click anywhere, or the "O" of the title bar: the window's own menu.
    func showOptionsMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for again in [PlayOrder.Again.off, .all, .one] {
            let title: String
            switch again {
            case .off: title = L("Repeat: off")
            case .all: title = L("Repeat: the whole queue")
            case .one: title = L("Repeat: this track")
            }
            let item = NSMenuItem(title: title, action: #selector(menuRepeat(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = again.rawValue
            item.state = player.again == again ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let remaining = NSMenuItem(title: L("Time remaining"), action: #selector(menuTimeRemaining), keyEquivalent: "")
        remaining.target = self
        remaining.state = UserDefaults.standard.bool(forKey: "playerClassicRemaining") ? .on : .off
        menu.addItem(remaining)

        // The word the app already uses for what it draws of the music: the same menu, in the skin.
        let vis = NSMenuItem(title: L("Visualization"), action: nil, keyEquivalent: "")
        let visMenu = NSMenu()
        visMenu.autoenablesItems = false
        for mode in ClassicVisualiserMode.allCases {
            let item = NSMenuItem(title: Self.visTitle(mode), action: #selector(menuVis(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = visMode == mode ? .on : .off
            visMenu.addItem(item)
        }
        vis.submenu = visMenu
        menu.addItem(vis)

        let size = NSMenuItem(title: L("Size"), action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        sizes.autoenablesItems = false
        for value in ClassicScale.values {
            let item = NSMenuItem(title: ClassicScale.title(value), action: #selector(menuSetScale(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = visual.classicScale == value ? .on : .off
            sizes.addItem(item)
        }
        size.submenu = sizes
        menu.addItem(size)
        let reset = NSMenuItem(title: L("Put the mini player back in place"),
                               action: #selector(menuResetLayout), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.addItem(visual.onTopItem())
        menu.addItem(.separator())

        let report = NSMenuItem(title: L("Skin report…"), action: #selector(menuReport), keyEquivalent: "")
        report.target = self
        menu.addItem(report)
        let skins = NSMenuItem(title: L("Skin"), action: nil, keyEquivalent: "")
        skins.submenu = skinMenu()
        skins.isEnabled = !controller.skinControlsDisabled
        if !skins.isEnabled { skins.toolTip = L("A job is running") }
        menu.addItem(skins)
        let settings = NSMenuItem(title: L("Classic skins settings…"), action: #selector(menuOpenSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)

        _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func menuRepeat(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let again = PlayOrder.Again(rawValue: raw) else { return }
        player.again = again
        refresh()
    }

    @objc private func menuTimeRemaining() {
        toggleRemaining()
    }

    /// "Spectrum", "Waveform", "Off": the three things the visualiser of a Classic window shows.
    private static func visTitle(_ mode: ClassicVisualiserMode) -> String {
        switch mode {
        case .spectrum: return L("Spectrum")
        case .oscilloscope: return L("Waveform")
        case .off: return L("Off")
        }
    }

    @objc private func menuVis(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = ClassicVisualiserMode(rawValue: raw) else { return }
        visMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.visKey)
        refresh()
    }

    @objc private func menuSetScale(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        visual.classicScale = value
    }

    @objc private func menuResetLayout() {
        controller.resetLayout()
    }

    @objc private func menuReport() {
        showReport()
    }

    private func skinMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for tile in visual.skinTiles {
            let item = menu.addItem(withTitle: tile.name, action: #selector(menuChoose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tile.id
            item.state = tile.id == visual.classicSkin ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Choose a skin…"), action: #selector(menuPicker), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Add a skin…"), action: #selector(menuAddSkin), keyEquivalent: "").target = self
        let current = visual.classicItems.first { $0.id == visual.classicSkin }
        for (title, action) in [(L("Rename the skin…"), #selector(menuRenameSkin(_:))),
                                (L("Remove the skin…"), #selector(menuRemoveSkin(_:)))] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = current
            item.isEnabled = current != nil && !visual.classicImporting
        }
        return menu
    }

    @objc private func menuChoose(_ sender: NSMenuItem) {
        guard !controller.skinControlsDisabled, let id = sender.representedObject as? String else { return }
        visual.useClassicSkin(id)
    }

    @objc private func menuPicker() { controller.showSkinPicker() }

    @objc private func menuAddSkin() {
        if !controller.skinControlsDisabled { visual.chooseClassicSkins(mode: .useNow) }
    }

    @objc private func menuRemoveSkin(_ sender: NSMenuItem) {
        guard !controller.skinControlsDisabled, let item = sender.representedObject as? ClassicSkinStore.Item else { return }
        visual.confirmSkinRemoval(item)
    }

    @objc private func menuRenameSkin(_ sender: NSMenuItem) {
        guard !controller.skinControlsDisabled, let item = sender.representedObject as? ClassicSkinStore.Item else { return }
        let alert = NSAlert()
        alert.messageText = L("Rename the skin…")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = item.name
        field.placeholderString = L("Name of the skin")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        while alert.runModal() == .alertFirstButtonReturn {
            guard let problem = visual.renameClassicSkin(item.id, to: field.stringValue) else { break }
            alert.informativeText = problem
        }
    }

    /// The settings window, on the page of the visualisations, the way `Visual` opens them after an
    /// import (macOS 14 ignores `showSettingsWindow:` sent by an app, so the Settings item of the
    /// application menu, ⌘,, is pressed instead).
    @objc private func menuOpenSettings() {
        visual.openClassicSettings()
    }

    /// The skin's report, opened as the menu opens it, for the debug script.
    func debugShowReport() {
        showReport()
    }

    /// The report of the skin in a window of its own: a borderless panel takes a sheet poorly, and
    /// the reader may float above the other applications.
    private func showReport() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 460),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = L("Skin report")
        panel.isReleasedWhenClosed = false
        panel.level = window?.level ?? .normal
        let close: () -> Void = { [weak panel] in panel?.close() }
        // The identifier the JSON report carries: the skin the window draws with (the one loaded,
        // not a choice still being read), unless it is the built-in one, which the store knows
        // nothing about.
        let skinID = shownSkinID
        // The "In use now" section, for this skin and only when it is the one in use; it follows
        // a preparation that ends while the report stays open.
        // The live "In use now" is made here, so the sheet never holds Visual, even in the
        // closure that makes its state.
        let live = ClassicLiveInUse(visual: visual, skinID: skinID)
        panel.contentView = NSHostingView(rootView: ClassicLiveReportSheet(name: skinName, report: skin.report,
                                                                          skinID: skinID, live: live,
                                                                          close: close))
        panel.center()
        controller.reportPanel?.close()
        panel.makeKeyAndOrderFront(nil)
        controller.reportPanel = panel
    }

    /// The skin the window draws with, as the store knows it: the one loaded, nil for the
    /// built-in skin and the native player. While another choice is being read, the window still
    /// shows the loaded one, and so does its report.
    var shownSkinID: String? {
        guard let id = visual.loadedClassicID, id != Visual.builtInClassicID else { return nil }
        return id
    }

    /// The name the list of skins shows for the skin drawn, else its identifier without its
    /// extension.
    private var skinName: String {
        let id = visual.loadedClassicID ?? visual.classicSkin
        if let item = visual.classicItems.first(where: { $0.id == id }) {
            return item.name
        }
        return (id as NSString).deletingPathExtension
    }

    // MARK: Accessibility

    /// The window is a group of elements, one per control, each pressable as the mouse would be.
    private func buildAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Player"))
        var items: [(control: ClassicMainControl, element: ClassicAccessibilityItem)] = []
        var elements: [NSAccessibilityElement] = []
        for control in ClassicMainControl.allCases where control != .titleBar {
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(ClassicMainView.role(for: control))
            element.setAccessibilityLabel(ClassicMainView.label(for: control))
            element.setAccessibilityParent(self)
            element.press = { [weak self] in
                MainActor.assumeIsolated { self?.act(control) }
            }
            items.append((control, element))
            elements.append(element)
        }
        accessibilityItems = items
        setAccessibilityChildren(elements)
    }

    private func updateAccessibility(_ state: ClassicMainState) {
        let side = CGFloat(scale)
        for (control, element) in accessibilityItems {
            // The strip has no room for most of the controls: their elements are there and
            // unavailable, as in the playlist window.
            let rect = visual.classicShaded ? ClassicMainShade.frame(of: control)
                                            : ClassicMainWindow.frame(of: control)
            guard let rect else {
                element.setAccessibilityFrame(.zero)
                element.setAccessibilityEnabled(false)
                continue
            }
            let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
            let inWindow = convert(inView, to: nil)
            element.setAccessibilityFrame(window.map { $0.convertToScreen(inWindow) } ?? inWindow)
            element.setAccessibilityValue(value(for: control, state: state))
            element.setAccessibilityEnabled(true)
        }
    }

    /// What each control says of itself: a word, a time, a percentage, or the whole ticker.
    private func value(for control: ClassicMainControl, state: ClassicMainState) -> Any? {
        switch control {
        case .time:
            if state.showsRemaining, let duration = state.duration {
                return "-" + Player.clock(max(0, duration - state.elapsed))
            }
            return Player.clock(max(0, state.elapsed))
        case .position:
            return Player.clock(max(0, state.elapsed))
        case .volume:
            return percent(state.volume)
        case .balance:
            return percent(state.balance)
        case .ticker:
            // The whole title, even when the font of the Mac writes it and the bitmap is blank.
            return state.ticker.isEmpty ? tickerText() : state.ticker
        case .shuffle:
            return state.shuffle ? L("On") : L("Off")
        case .repeating:
            return state.repeating ? L("On") : L("Off")
        default:
            return nil
        }
    }

    private func percent(_ value: Double) -> String {
        "\(Int((min(1, max(-1, value)) * 100).rounded()))%"
    }

    private static func role(for control: ClassicMainControl) -> NSAccessibility.Role {
        switch control {
        case .position, .volume, .balance: return .slider
        default: return .button
        }
    }

    private static func label(for control: ClassicMainControl) -> String {
        switch control {
        case .previous: return L("Previous")
        case .play: return L("Play")
        case .pause: return L("Pause")
        case .stop: return L("Stop")
        case .next: return L("Next")
        case .eject: return L("Open files")
        case .shuffle: return L("Shuffle")
        case .repeating: return L("Repeat")
        case .equaliser: return L("Equaliser")
        case .playlist: return L("Playlist")
        case .time: return L("Time")
        case .ticker: return L("Track")
        case .volume: return L("Volume")
        case .balance: return L("Balance")
        case .position: return L("Position")
        case .options: return L("Options")
        case .minimise: return L("Minimise")
        case .shade: return L("Window shade")
        case .close: return L("Close")
        case .titleBar: return L("Player")
        }
    }
}

/// An element of a Classic window that presses as the mouse does: the same action, on the same
/// control. Shared with the playlist window.
final class ClassicAccessibilityItem: NSAccessibilityElement {
    var press: (() -> Void)?
    /// Asked before pressing, when set: false refuses the press, and VoiceOver hears it refused.
    var canPress: (() -> Bool)?

    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        if let canPress, !canPress() { return false }
        press()
        return true
    }
}

// MARK: - The report

/// What a skin holds, in words and one line per file, shown in Settings and from the window's own
/// menu. Copy puts the same text on the pasteboard and Save as JSON writes the report of the
/// catalogue: no path and no music is in either. Set after an import, `onUse` turns the sheet into
/// the choice — "Use this skin" and "Not now" — instead of the three buttons below.
/// The reader menu's report of the skin drawn (B3): its "In use now" section follows the HD state
/// while the report stays open, a preparation ending in the meantime included.
private struct ClassicLiveReportSheet: View {
    let name: String
    let report: ClassicSkinReport
    let skinID: String?
    @ObservedObject var live: ClassicLiveInUse
    let close: () -> Void

    var body: some View {
        ClassicSkinReportSheet(name: name, report: report, skinID: skinID, inUse: live.inUse, close: close)
    }
}

/// The "In use now" of one skin, read again at each change of the HD state. It holds `Visual`
/// weakly: the reader keeps its report panel, and `Visual` keeps the reader.
@MainActor
private final class ClassicLiveInUse: ObservableObject {
    @Published private(set) var inUse: ClassicHDInUse?
    private var watch: AnyCancellable?

    init(visual: Visual, skinID: String?) {
        inUse = ClassicSkinReportSheet.inUse(visual, skinID: skinID)
        // The publisher speaks before the state changes: read it on the next turn.
        watch = visual.$classicHDState.receive(on: DispatchQueue.main).sink { [weak self, weak visual] _ in
            MainActor.assumeIsolated {
                guard let self, let visual else { return }
                self.inUse = ClassicSkinReportSheet.inUse(visual, skinID: skinID)
            }
        }
    }
}

struct ClassicSkinReportSheet: View {
    let name: String
    let report: ClassicSkinReport
    /// The identifier of the skin in the store, when it has one: the JSON report carries it.
    /// The built-in skin has none.
    var skinID: String? = nil
    /// What the HD preparation made of the skin in use now (B3), when the sheet is about the skin
    /// the windows draw with: the "In use now" section, and the JSON's "in_use" object. Nil for the
    /// built-in skin, for import offers, and for any other skin.
    var inUse: ClassicHDInUse? = nil
    /// The "Use this skin" button of the choice after an import, when the sheet offers the skin.
    var onUse: (() -> Void)? = nil
    var close: () -> Void = {}
    /// Why the last "Save as JSON…" failed, in red under the report.
    @State private var writeProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline).lineLimit(1)
            Text(Self.statusText(report.status)).font(.callout).foregroundStyle(.secondary)
            if report.status != .compatible {
                Text(L("Pictures the skin lacks are taken from the built-in skin."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(report.lines.enumerated()), id: \.offset) { _, line in
                        Text(Self.lineText(line))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    // The skin in use now (B3): under the report's lines, a heading and one line
                    // per choice, each failure under its sheet.
                    if let inUse = inUse, !inUse.choices.isEmpty {
                        Text(L("In use now"))
                            .font(.headline)
                            .padding(.top, 6)
                        ForEach(Array(Self.inUseChoiceLines(inUse).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(8)
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            if let writeProblem {
                Text(writeProblem)
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                if let onUse {
                    Button(L("Not now")) { close() }
                        .keyboardShortcut(.cancelAction)
                    Button(L("Use this skin")) { onUse() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.pill(.primary))
                } else {
                    Button(L("Copy the report")) { copy() }
                    Button(L("Save as JSON…")) { saveJSON() }
                    Button(L("Close")) { close() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.pill(.primary))
                }
            }
            // The buttons of the app, also when the report opens from a Classic window.
            .buttonStyle(.pill)
        }
        .padding(20)
        .frame(width: 540, height: 460)
        .focusEffectDisabled()
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        _ = pasteboard.clearContents()
        // The report's text, then — for the skin in use — the "In use now" heading and its lines.
        var text = Self.text(for: report)
        if let inUse = inUse, !inUse.choices.isEmpty {
            text += "\n" + L("In use now")
            for line in Self.inUseChoiceLines(inUse) {
                text += "\n" + line
            }
        }
        _ = pasteboard.setString(text, forType: .string)
    }

    /// The report as the catalogue writes it, into a file the reader chooses; a write that fails
    /// says why, in the sheet, in red.
    private func saveJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name) \u{2013} report.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = report.json(id: skinID, inUse: inUse)
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try data.write(to: url, options: .atomic)
                DispatchQueue.main.async { writeProblem = nil }
            } catch {
                let text = L("The report could not be written: %@", error.localizedDescription)
                DispatchQueue.main.async { writeProblem = text }
            }
        }
    }

    /// The overall verdict in the words of the catalogue.
    static func statusText(_ status: ClassicSkinReport.Status) -> String {
        switch status {
        case .compatible: return L("Compatible")
        case .compatibleWithFallback: return L("Compatible, with stand-ins for missing pictures")
        case .partial: return L("Partial: the main window picture is missing")
        }
    }

    /// "MAIN.BMP — provided", with the reason when there is one, in the reader's language.
    static func lineText(_ line: ClassicSkinReport.Line) -> String { line.shownText }

    static func text(for report: ClassicSkinReport) -> String {
        report.text(statusWords: statusText(report.status))
    }

    /// What the HD preparation made of the skin in use now (B3), for the report sheet: nil unless
    /// `skinID` is the skin the windows draw with — the one loaded, and the one the state
    /// describes. The built-in skin, an import offer and any other skin get nil.
    static func inUse(_ visual: Visual, skinID: String?) -> ClassicHDInUse? {
        guard let skinID = skinID,
              skinID == visual.classicHDState.skinID,
              skinID == visual.loadedClassicID
        else { return nil }
        let state = visual.classicHDState
        return ClassicHDInUse(asked: state.wanted.asked, wanted: state.wanted.composed,
                              composed: state.shown, budgetLimited: state.wanted.budgetLimited,
                              choices: state.choices)
    }

    /// One line per choice — the sheet's file name, then what it got — and one line per failure
    /// under its sheet (B3). The failures are report lines of their own: "hd/4x/x.png —
    /// unreadable — reason", in the reader's language.
    static func inUseChoiceLines(_ inUse: ClassicHDInUse) -> [String] {
        var lines: [String] = []
        for choice in inUse.choices {
            let name = choice.sheet.fileName
            if let used = choice.used {
                lines.append(name + " \u{2014} "
                             + L("drawn at %1$@× from %2$@", "\(used.density)", used.path))
            } else {
                lines.append(name + " \u{2014} " + L("original picture"))
            }
            for failure in choice.failures {
                lines.append(ClassicSkinReport.Line(resource: failure.path, status: .invalid,
                                                    detail: failure.detail,
                                                    shownDetail: failure.shownDetail).shownText)
            }
        }
        return lines
    }
}
