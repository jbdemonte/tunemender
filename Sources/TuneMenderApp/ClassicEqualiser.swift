import AppKit
import Combine
import Foundation
import TuneMenderCore

// MARK: - The Classic equaliser window

/// The equaliser of the detached player when a Classic skin is chosen: the 275 × 116 window of the
/// skin at its scale (half steps from 0.5× to 4×), its 275 × 14 strip when it is shaded. The picture is composed in Core
/// and set as the view's layer contents; the mouse and the accessibility tree are routed here.
///
/// There is one equaliser: the ten sliders of the window drive the ten bands the player already
/// has, through `player.setHeardEqualiser`, exactly as the native panel's do. No second setting and
/// no change to the sound engine.
///
/// The skin and its composed density arrive at init and may change while the window is open
/// (`classicSkinChanged(to:density:)`, tasks/084 B1-B2): the composition caches go, the interaction
/// state does not. Above density 1 the window draws through its `ClassicHDSurface`: recorded
/// drawings, tiles of 32-by-32 skin pixels, the mask and the focus in place; at density 1 the
/// picture path of before stays, byte for byte.
@MainActor
final class ClassicEqualiserView: ClassicSkinDropView, ClassicKeyboardFocus {
    /// One skin pixel and the width of the window in pixels.
    private static let width = 275

    private unowned let player: Player
    private unowned let visual: Visual
    private unowned let controller: FlyingPlayerController
    /// The skin drawn, and the composed density it was asked for (tasks/084 A6): both may change
    /// while the window is open, through `classicSkinChanged(to:density:)`.
    private var skin: ClassicSkin
    private var hdDensity: ClassicHDDensity
    /// The scale actually drawn (see `FlyingPlayerController.classicDrawnScale()`): at least one
    /// screen pixel per skin pixel, in half steps from 0.5× to 4×.
    private let scale: CGFloat

    /// The shape of the panel's pixels, when the skin gives a region for the form shown.
    private let shape = ClassicShapeKeeper()
    /// The region read for the form shown, and the form it was read for.
    private var region: (mode: ClassicRegionMode, mask: [Bool]?)?
    /// The button held down and redrawn as pressed, and the one the press started on.
    private var pressed: ClassicEqualiserControl?
    private var pressOrigin: ClassicEqualiserControl?
    /// The slider being dragged and the value it took.
    private var dragging: (control: ClassicEqualiserControl, value: Double)?
    /// The title bar is moving the module through the controller.
    private var draggingTitle = false
    /// The last state composed.
    private var lastState: ClassicEqualiserState?
    /// The place of the focused control in `focusableControls(_:)`, when the focus setting is on.
    /// Kept over the redraws, cleared when the form changes (the shade).
    private var focusIndex: Int?
    /// Whether Auto was in the keyboard's list at the last refresh (only with an album playing).
    private var lastAutoReached: Bool?
    /// The form shown at the last refresh, to know when the focus has to go.
    private var lastShaded = false
    /// The focus drawn at the last refresh: nil when no outline was drawn.
    private var lastFocus: Int?
    /// The counters `classic.perf` reads (B4), and the HD surface of this window, made on the
    /// first refresh above density 1. One surface serves both forms: the shade is the same window,
    /// 275 by 14.
    /// The counters of `classic.perf` (B4): those of the window, kept by the controller, so a
    /// view made again during a measurement goes on counting in the same place.
    private let hdStats: ClassicHDStats
    /// Out of its window after having been in one (a view replaced, the player closed): it draws
    /// nothing more, so it does no work and counts nothing once its window took its counters.
    private var classicDetached = false
    private var hd: ClassicHDSurface?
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

    /// The HD surface of this window, made on first use (tasks/084 B2).
    private var surface: ClassicHDSurface {
        if let hd { return hd }
        let made = ClassicHDSurface(view: self, controller: controller, stats: hdStats)
        hd = made
        return made
    }

    private var windowObservers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var controlItems: [(control: ClassicEqualiserControl, element: ClassicAccessibilityItem)] = []

    init(player: Player, visual: Visual, controller: FlyingPlayerController,
         skin: ClassicSkin, density: ClassicHDDensity, scale: CGFloat) {
        self.player = player
        self.visual = visual
        self.controller = controller
        self.hdStats = controller.classicStats.equaliser
        self.skin = skin
        self.hdDensity = density
        self.scale = scale
        let height = visual.classicEqualiserShaded ? ClassicEqualiserWindow.shadeHeight
                                                   : ClassicEqualiserWindow.size.height
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(Self.width) * scale,
                                 height: CGFloat(height) * scale))
        receiveSkins(controller)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layerContentsPlacement = .scaleProportionallyToFit
        layerContentsRedrawPolicy = .never
        focusRingType = .none
        buildAccessibility()
        observe()
        refresh()
    }

    required init?(coder: NSCoder) { return nil }

    deinit {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// A new skin, or new pictures of the same skin (tasks/084 B2): the composition caches go, so
    /// the next refresh composes with the new skin, and the region cache goes with it because the
    /// mask comes from the skin. Above density 1 the HD surface is reset too: the renderer goes
    /// with its counters folded into the stats, the tiles go, and the next refresh rebuilds
    /// everything at the new density. Everything the user is doing stays: the press, the drag of a
    /// slider or of the title bar, the focus. The view itself is not replaced.
    func classicSkinChanged(to skin: ClassicSkin, density: ClassicHDDensity) {
        // One change of the layers, without animation (B2).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.skin = skin
        self.hdDensity = density
        lastState = nil
        lastFocus = nil
        region = nil
        hadHDContents = false
        layer?.contents = nil
        applyFilters()
        hd?.reset()
        refresh()
    }

    /// Everything drawn again, as after a state change: when the HD picture changes how it is
    /// shown (`classic.tiles`, B4).
    func classicRedraw() {
        lastState = nil
        refresh()
    }

    /// The counters of `classic.perf` (B4), and those of the renderer alive now.
    var hdPerfStats: ClassicHDStats { hdStats }
    var hdLiveCounters: ClassicHDStats.RendererCounters {
        hd.map { ClassicHDStats.RendererCounters($0.renderer) } ?? ClassicHDStats.RendererCounters()
    }

    /// The height of the window in skin pixels: 14 in the shaded form, else the whole window.
    private var windowHeight: Int {
        visual.classicEqualiserShaded ? ClassicEqualiserWindow.shadeHeight
                                      : ClassicEqualiserWindow.size.height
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
        // The backing layer may be made only once the view has a window; the filters follow the
        // density shown (B2).
        applyFilters()
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
        if let window {
            let names: [Notification.Name] = [NSWindow.didBecomeKeyNotification,
                                              NSWindow.didResignKeyNotification,
                                              NSWindow.didBecomeMainNotification,
                                              NSWindow.didResignMainNotification]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
        } else {
            // The view is out of the panel: the panel goes back to what it was, so that the native
            // player or another skin takes over an opaque, shadowed window.
            shape.restore()
        }
        refresh()
    }

    // MARK: The picture

    private func currentState() -> ClassicEqualiserState {
        var state = ClassicEqualiserState()
        let heard = player.heardEqualiser
        state.focused = window?.isKeyWindow == true || window?.isMainWindow == true
        state.shaded = visual.classicEqualiserShaded
        state.on = heard.enabled
        // The Auto button is lit while the album playing keeps its own setting.
        state.auto = player.albumSettingActive
        state.preamp = Self.unit(heard.preamp)
        state.bands = heard.gains.map { Self.unit($0) }
        state.volume = Double(player.volume)
        state.balance = player.shaping.balance
        state.pressed = pressed
        state.dragging = dragging?.control
        return state
    }

    /// A gain in decibels as the 0…1 value a slider takes: −12 dB is 0, +12 dB is 1, 0 dB is 0.5.
    private static func unit(_ decibels: Double) -> Double {
        guard decibels.isFinite else { return 0.5 }
        return min(1, max(0, (decibels / Equaliser.range + 1) / 2))
    }

    /// The gain a slider value stands for, in decibels, rounded to a tenth of a decibel.
    private static func decibels(_ value: Double) -> Double {
        let gain = (min(1, max(0, value)) * 2 - 1) * Equaliser.range
        return (gain * 10).rounded() / 10
    }

    /// Reads the player, composes the window again when its state changed, keeps the shape of the
    /// panel in step, and keeps the accessibility tree in step with it. The call and the state
    /// change are counted for `classic.perf` (B4).
    private func refresh() {
        guard !classicDetached else { return }
        let began = hdStats.refreshBegan()
        defer { hdStats.refreshEnded(began) }
        let state = currentState()
        // The form changed (shade or unshade): the controls are not the same, and the focus goes.
        if state.shaded != lastShaded {
            lastShaded = state.shaded
            focusIndex = nil
        }
        // Auto came or went with the album: the list of focused controls changed under the index.
        let autoReached = player.currentAlbumKey != nil
        if autoReached != lastAutoReached {
            lastAutoReached = autoReached
            focusIndex = nil
            lastFocus = nil
            lastState = nil
        }
        updateAccessibility(state)
        updateShape()
        // The outline is drawn only while the setting is on and the panel has the keyboard: a
        // change of either redraws, even when the state did not move.
        let focus = visual.classicFocusRing && ClassicMainView.hasKeys(window) ? focusIndex : nil
        let stateChanged = state != lastState
        guard stateChanged || focus != lastFocus else { return }
        if stateChanged { hdStats.countedStateChange() }
        lastState = state
        lastFocus = focus
        // The focus ring's rectangle, in skin pixels: the composed picture, over the region mask,
        // gets the dotted outline of the control the keyboard is on.
        var focusRect: ClassicRect?
        if let focus, let controls = focusableControls(state), controls.indices.contains(focus) {
            focusRect = ClassicEqualiserWindow.frame(of: controls[focus], shaded: state.shaded)
        }
        // Above density 1, and when coming back from it, the layers change without animation
        // (B2); at density 1 the path of before stays as it was.
        let transitional = skin.density > 1 || hadHDContents
        if transitional {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        defer { if transitional { CATransaction.commit() } }
        if skin.density > 1 {
            // Above density 1 the window is recorded for the renderer and the surface renews the
            // tiles that changed, the mask and the focus in place over them (B2).
            let drawing = ClassicEqualiserWindow.drawing(skin, state)
            hdStats.countedDrawing()
            let c = skin.density
            let identity = visual.classicHDState.generation * 16 + c
            surface.update(drawing: drawing, skin: skin, identity: identity, scale: scale,
                           mask: region?.mask, focus: focusRect)
            hadHDContents = true
            if layer?.contents != nil { layer?.contents = nil }
            return
        }
        var bitmap = ClassicEqualiserWindow.compose(skin, state)
        // The pixels the skin's region leaves out are gone from the picture as well as from the
        // clicks, so the shape of the window is the shape of its pixels.
        if let mask = region?.mask { bitmap = ClassicShape.apply(mask, to: bitmap) }
        if let rect = focusRect { bitmap = ClassicFocus.outline(bitmap, rect) }
        layer?.contents = ClassicMainView.image(from: bitmap)
        hdStats.countedBytesToLayers(4 * bitmap.width * bitmap.height)
        // Back at density 1: the HD side of the layer goes (the tiles would cover the picture).
        if hadHDContents {
            hadHDContents = false
            hd?.reset()
        }
    }

    // MARK: The keyboard focus

    /// The controls the keyboard reaches in the form shown, in the order of the accessibility
    /// list: those with a frame in this form. The title bar is not in the list at all.
    private func focusableControls(_ state: ClassicEqualiserState) -> [ClassicEqualiserControl]? {
        // Auto keeps the setting of the album playing: with no album, it is not reached.
        let controls = controlItems.map { $0.control }.filter { control in
            ClassicEqualiserWindow.frame(of: control, shaded: state.shaded) != nil
                && (control != .auto || player.currentAlbumKey != nil)
        }
        return controls.isEmpty ? nil : controls
    }

    func handleFocusKey(_ event: NSEvent) -> Bool {
        let state = currentState()
        guard let controls = focusableControls(state) else { return false }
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

    /// One step of a slider from the keyboard: a band or the preamp by a decibel through the same
    /// `change` path as a drag, the strip's volume by 0.05 and its balance by 0.1.
    private func keyboardStep(_ control: ClassicEqualiserControl, down: Bool) {
        let step = down ? -1.0 : 1.0
        let heard = player.heardEqualiser
        switch control {
        case .preamp:
            let gain = heard.preamp + step
            change { equaliser in equaliser.setPreamp(gain) }
        case .band(let band):
            guard heard.gains.indices.contains(band) else { return }
            let gain = heard.gains[band] + step
            change { equaliser in equaliser.set(gain, band: band) }
        case .shadeVolume:
            applyLive(.shadeVolume, min(1, max(0, Double(player.volume) + 0.05 * step)))
        case .shadeBalance:
            applyLive(.shadeBalance, min(1, max(-1, player.shaping.balance + 0.1 * step)))
        default:
            return
        }
        refresh()
    }

    /// The player, its settings and the visualisations: their changes redraw the window. The values
    /// are read on the next turn of the main loop, once the change has been made.
    private func observe() {
        let soon: () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        player.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        visual.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
    }

    /// The region the skin gives for the form shown, read once per form: while there is one the
    /// panel is transparent and shadowless and the clicks outside it go through.
    private func updateShape() {
        let mode: ClassicRegionMode = visual.classicEqualiserShaded ? .equalizerShade : .equalizer
        if let region, region.mode == mode {
            shape.update(region.mask, width: Self.width, height: windowHeight, in: window)
            return
        }
        let mask = ClassicShape.mask(skin, mode)
        region = (mode: mode, mask: mask)
        shape.update(mask, width: Self.width, height: windowHeight, in: window)
    }

    // MARK: The mouse

    /// The event in skin pixels: the view is flipped, so y grows downwards as the skin's does.
    private func skinPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        ClassicMainView.skinPoint(event, in: self, scale: scale)
    }

    override func mouseDown(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        let point = skinPoint(event)
        guard let control = ClassicEqualiserWindow.control(at: point.x, point.y,
                                                           shaded: visual.classicEqualiserShaded) else { return }
        switch control {
        case .titleBar:
            // A double click shades the window, or gives it back, where it stands.
            if event.clickCount == 2 {
                visual.classicEqualiserShaded.toggle()
                return
            }
            // The native equaliser's own path, so that the magnet and the docking keep working.
            controller.equaliserDragBegan()
            draggingTitle = true
        case .preamp:
            startDrag(.preamp, at: point)
        case .band(let band):
            startDrag(.band(band), at: point)
        case .shadeVolume:
            startDrag(.shadeVolume, at: point)
        case .shadeBalance:
            startDrag(.shadeBalance, at: point)
        case .auto where player.currentAlbumKey == nil:
            break                     // no album playing: nothing to keep, the button stays up
        default:
            pressed = control
            pressOrigin = control
        }
        refresh()
    }

    private func startDrag(_ control: ClassicEqualiserControl, at point: (x: Int, y: Int)) {
        guard let value = ClassicEqualiserWindow.sliderValue(control, x: point.x, y: point.y) else { return }
        dragging = (control: control, value: value)
        applyLive(control, value)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        let point = skinPoint(event)
        if draggingTitle {
            controller.equaliserDragged()
            return
        }
        if let dragging {
            guard let value = ClassicEqualiserWindow.sliderValue(dragging.control, x: point.x, y: point.y) else { return }
            self.dragging = (control: dragging.control, value: value)
            applyLive(dragging.control, value)
            refresh()
            return
        }
        guard let origin = pressOrigin else { return }
        // A pressed button comes back while the pointer is over it, as in the main window.
        let over = ClassicEqualiserWindow.control(at: point.x, point.y, shaded: visual.classicEqualiserShaded)
        let next: ClassicEqualiserControl? = over == origin ? origin : nil
        if next != pressed {
            pressed = next
            refresh()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = skinPoint(event)
        let startedTitle = draggingTitle
        draggingTitle = false
        if startedTitle { controller.equaliserDragEnded() }
        dragging = nil
        guard let origin = pressOrigin else { return }
        pressOrigin = nil
        pressed = nil
        refresh()
        let control = ClassicEqualiserWindow.control(at: point.x, point.y, shaded: visual.classicEqualiserShaded)
        if control == origin { act(origin) }
    }

    /// Volume and balance of the strip are heard as they are dragged; a band or the preamp is heard
    /// at once too.
    private func applyLive(_ control: ClassicEqualiserControl, _ value: Double) {
        switch control {
        case .preamp:
            let gain = Self.decibels(value)
            change { equaliser in equaliser.setPreamp(gain) }
        case .band(let band):
            let gain = Self.decibels(value)
            change { equaliser in equaliser.set(gain, band: band) }
        case .shadeVolume:
            player.volume = Float(min(1, max(0, value)))
        case .shadeBalance:
            var shaped = player.shaping
            shaped.balance = min(1, max(-1, value))
            player.setShaping(shaped)
        default:
            break
        }
    }

    /// A copy of the setting being heard, changed by `change`, and turned on: a hand on a slider
    /// wants to hear it, as it does in the native panel.
    private func change(_ edit: (inout Equaliser) -> Void) {
        guard !controller.isBlocked else { return }
        var changed = player.heardEqualiser
        edit(&changed)
        changed.enabled = true
        player.setHeardEqualiser(changed)
    }

    // MARK: The actions

    private func act(_ control: ClassicEqualiserControl) {
        guard !controller.isBlocked else { return }
        switch control {
        case .close:
            controller.hideEqualiser()
        case .shade:
            visual.classicEqualiserShaded.toggle()
        case .on:
            var changed = player.heardEqualiser
            changed.enabled.toggle()
            player.setHeardEqualiser(changed)
        case .presets:
            showPresets()
        case .auto:
            // The setting the album keeps, toggled. `setAlbumSetting` does nothing without a
            // current album, which is the Auto button's own guard.
            player.setAlbumSetting(!player.albumSettingActive)
        case .titleBar, .preamp, .band(_), .shadeVolume, .shadeBalance:
            break
        }
    }

    /// The presets at the button: the twelve of origin under their names, the listener's own, and
    /// the flat reset. Choosing one turns the equaliser on, as the native popover does.
    private func showPresets() {
        let heard = player.heardEqualiser
        let shaded = visual.classicEqualiserShaded
        let menu = NSMenu()
        menu.autoenablesItems = false
        for preset in Equaliser.Preset.allCases {
            let item = NSMenuItem(title: preset.title, action: #selector(menuPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = heard.preset == preset ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let saved = player.equaliserPresets.all
        if !saved.isEmpty {
            let mine = heard.preset == nil ? player.equaliserPresets.matching(heard.gains).first : nil
            for preset in saved {
                let item = NSMenuItem(title: preset.name, action: #selector(menuSaved(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.id
                item.state = mine?.id == preset.id ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let reset = NSMenuItem(title: L("Reset"), action: #selector(menuReset), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        // The setting of the album being played, as the native panel offers it.
        if player.currentAlbumKey != nil {
            menu.addItem(.separator())
            let album = NSMenuItem(title: L("Keep this setting for this album"),
                                   action: #selector(menuAlbum), keyEquivalent: "")
            album.target = self
            album.state = player.albumSettingActive ? .on : .off
            menu.addItem(album)
        }
        // The menu comes up under the button it was pressed on.
        let side = CGFloat(scale)
        var at = NSPoint(x: 0, y: 0)
        if let button = ClassicEqualiserWindow.frame(of: .presets, shaded: shaded) {
            at = NSPoint(x: CGFloat(button.x) * side,
                         y: CGFloat(button.y + button.height) * side)
        }
        _ = menu.popUp(positioning: nil, at: at, in: self)
    }

    @objc private func menuPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = Equaliser.Preset(rawValue: raw) else { return }
        choose(preset.gains)
    }

    @objc private func menuSaved(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        guard let preset = player.equaliserPresets.all.first(where: { $0.id == id }) else { return }
        choose(preset.gains)
    }

    @objc private func menuReset() {
        // Flat, and the preamp back to no gain at all; on or off as it was, as the native panel's
        // reset leaves it.
        var changed = player.heardEqualiser
        changed.gains = Array(repeating: 0, count: Equaliser.frequencies.count)
        changed.setPreamp(0)
        player.setHeardEqualiser(changed)
    }

    @objc private func menuAlbum() {
        player.setAlbumSetting(!player.albumSettingActive)
    }

    private func choose(_ gains: [Double]) {
        var changed = player.heardEqualiser
        changed.gains = gains
        // A preset is chosen to be heard: the equaliser turns itself on.
        changed.enabled = true
        player.setHeardEqualiser(changed)
    }

    // MARK: Accessibility

    /// One element per control of the window, each pressing as the mouse would. The elements of the
    /// other form are there and unavailable, as `ClassicPlaylistView` does for what it has no room for.
    private func buildAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Equaliser"))
        var controls: [ClassicEqualiserControl] = [.shade, .close, .on, .auto, .presets, .preamp]
        for band in 0..<Equaliser.frequencies.count { controls.append(.band(band)) }
        controls.append(contentsOf: [.shadeVolume, .shadeBalance])
        var items: [(control: ClassicEqualiserControl, element: ClassicAccessibilityItem)] = []
        var elements: [NSAccessibilityElement] = []
        for control in controls {
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(Self.role(for: control))
            element.setAccessibilityLabel(Self.label(for: control))
            element.setAccessibilityParent(self)
            element.press = { [weak self] in
                MainActor.assumeIsolated { self?.act(control) }
            }
            items.append((control, element))
            elements.append(element)
        }
        controlItems = items
        setAccessibilityChildren(elements)
    }

    private func updateAccessibility(_ state: ClassicEqualiserState) {
        let side = CGFloat(scale)
        for (control, element) in controlItems {
            guard let rect = ClassicEqualiserWindow.frame(of: control, shaded: state.shaded) else {
                element.setAccessibilityFrame(.zero)
                element.setAccessibilityEnabled(false)
                continue
            }
            let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
            let inWindow = convert(inView, to: nil)
            element.setAccessibilityFrame(window.map { $0.convertToScreen(inWindow) } ?? inWindow)
            element.setAccessibilityValue(value(for: control, state: state))
            // Auto toggles the setting the album playing keeps: available only with a current album.
            element.setAccessibilityEnabled(control != .auto || player.currentAlbumKey != nil)
        }
    }

    /// What a control says of itself: a gain in decibels for a slider, the frequency it works on as
    /// its label, On or Off for the buttons — Auto says whether the album keeps the setting, as a
    /// checkbox does.
    private func value(for control: ClassicEqualiserControl, state: ClassicEqualiserState) -> Any? {
        switch control {
        case .preamp:
            return Self.gain(state.preamp)
        case .band(let band):
            guard state.bands.indices.contains(band) else { return nil }
            return Self.gain(state.bands[band])
        case .on:
            return state.on ? L("On") : L("Off")
        case .auto:
            return state.auto ? L("On") : L("Off")
        default:
            return nil
        }
    }

    /// "+3.5 dB", "0.0 dB", "−3.5 dB": the gain a slider value stands for.
    private static func gain(_ value: Double) -> String {
        let decibels = (min(1, max(0, value.isFinite ? value : 0.5)) * 2 - 1) * Equaliser.range
        let rounded = (decibels * 10).rounded() / 10
        let text = String(format: "%+.1f", rounded)
        return text + " dB"
    }

    private static func role(for control: ClassicEqualiserControl) -> NSAccessibility.Role {
        switch control {
        case .preamp, .band(_), .shadeVolume, .shadeBalance:
            return .slider
        default:
            return .button
        }
    }

    private static func label(for control: ClassicEqualiserControl) -> String {
        switch control {
        case .shade: return L("Window shade")
        case .close: return L("Close")
        case .on: return L("On")
        case .auto: return L("Keep this setting for this album")
        case .presets: return L("Presets")
        case .preamp: return L("Preamp")
        case .band(let band): return frequency(band)
        case .shadeVolume: return L("Volume")
        case .shadeBalance: return L("Balance")
        case .titleBar: return L("Equaliser")
        }
    }

    /// "31 Hz" … "16 kHz": the centre of a band, as the listener reads it.
    private static func frequency(_ band: Int) -> String {
        // There is one element per band of the equaliser, so the guard never fails; a band outside
        // the list would be a bug, and 0 Hz says so.
        let hertz = Equaliser.frequencies.indices.contains(band) ? Equaliser.frequencies[band] : 0
        if hertz < 1000 { return "\(Int(hertz)) Hz" }
        let kilo = hertz / 1000
        let text = kilo == kilo.rounded() ? String(Int(kilo)) : String(format: "%.1f", kilo)
        return text + " kHz"
    }
}