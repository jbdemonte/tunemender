import AppKit
import Combine
import Foundation
import TuneMenderCore

// MARK: - The kept size

/// The size of the Classic playlist window as the user left it: whole 25 × 29 steps in the
/// defaults, "w,h". The controller reads it for the panel's frame, the resize corner writes it.
enum ClassicPlaylistDefaults {
    static let sizeKey = "playerClassicPlaylistSize"

    /// The largest steps kept. A 10 000-point window at 1× needs fewer than 400 of them; the cap
    /// keeps a damaged preference from asking for a picture of absurd size.
    private static let maxSteps = 400

    /// The composed area cap of tasks/084 B2: the playlist's composed width by height, in skin
    /// pixels. At 400 steps each way the frame is 10 275 by 11 716, about 459 MiB composed at
    /// density 1; the cap stops the resizing there and brings a saved size beyond it back down
    /// when read. This is the one deliberate change for skins without HD. The three windows
    /// follow the reader's screen (088), so the cap is about skin pixels, never about points.
    static let maxComposedPixels = 16_777_216

    /// A size clamped to the steps and then to the composed area cap: while the area is over, the
    /// longer side gives up a step, so a size saved before the cap came back comes down towards
    /// its shape instead of being thrown away. The arithmetic stays inside Int: at `maxSteps` the
    /// product is 10 275 by 11 716, and the smallest size (275 by 116) is far under the cap, so
    /// the loop ends.
    static func capped(_ size: ClassicPlaylistSize) -> ClassicPlaylistSize {
        var width = min(max(0, size.widthSteps), maxSteps)
        var height = min(max(0, size.heightSteps), maxSteps)
        while (275 + 25 * width) * (116 + 29 * height) > maxComposedPixels {
            if 275 + 25 * width >= 116 + 29 * height {
                width -= 1
            } else {
                height -= 1
            }
        }
        return ClassicPlaylistSize(widthSteps: width, heightSteps: height)
    }

    /// Whether a size's composed area is within the cap.
    static func fits(widthSteps: Int, heightSteps: Int) -> Bool {
        (275 + 25 * widthSteps) * (116 + 29 * heightSteps) <= maxComposedPixels
    }

    /// The size a resize gives when it heads from `current` towards `wanted` (both clamped to the
    /// steps): `wanted` when it is within the cap; else every side that shrinks takes its wanted
    /// steps first (shrinking always fits), then the width, then the height, grow towards theirs
    /// only while the area stays within the cap. The resize stops at the cap on the side that
    /// would cross it and the other side keeps following the pointer: the frame never changes its
    /// shape on its own, as `capped` may do for a size read from the preferences.
    static func grown(from current: ClassicPlaylistSize,
                      towards wanted: ClassicPlaylistSize) -> ClassicPlaylistSize {
        let targetWidth = min(max(0, wanted.widthSteps), maxSteps)
        let targetHeight = min(max(0, wanted.heightSteps), maxSteps)
        if fits(widthSteps: targetWidth, heightSteps: targetHeight) {
            return ClassicPlaylistSize(widthSteps: targetWidth, heightSteps: targetHeight)
        }
        let start = capped(current)
        var width = min(start.widthSteps, targetWidth)
        var height = min(start.heightSteps, targetHeight)
        while width < targetWidth, fits(widthSteps: width + 1, heightSteps: height) { width += 1 }
        while height < targetHeight, fits(widthSteps: width, heightSteps: height + 1) { height += 1 }
        return ClassicPlaylistSize(widthSteps: width, heightSteps: height)
    }

    static var size: ClassicPlaylistSize {
        get {
            guard let text = UserDefaults.standard.string(forKey: sizeKey) else {
                return ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
            }
            let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 2, let width = Int(String(parts[0])),
                  let height = Int(String(parts[1])) else {
                return ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
            }
            // A saved size beyond the composed area cap is reduced when read (tasks/084 B2).
            return capped(ClassicPlaylistSize(widthSteps: width, heightSteps: height))
        }
        set {
            // A resize stops at the cap: what is kept is the capped size (tasks/084 B2).
            let size = capped(newValue)
            UserDefaults.standard.set("\(size.widthSteps),\(size.heightSteps)", forKey: sizeKey)
        }
    }
}

// MARK: - The Classic playlist

/// The queue of the detached player when a Classic skin is chosen: the 275 + 25 × w by
/// 116 + 29 × h playlist frame of the skin, drawn at its scale (half steps from 0.5× to 4×), with the queue's rows in
/// its PLEDIT colours. The frame is composed in Core and set as the view's layer contents; the
/// rows are drawn over it by a sublayer with AppKit text. The mouse, the menus and the keyboard
/// work as the native queue's.
///
/// The skin and its composed density arrive at init and may change while the window is open
/// (`classicSkinChanged(to:density:)`, tasks/084 B1-B2): the composition caches go, the interaction
/// state does not. Above density 1 the frame draws through its `ClassicHDSurface`: recorded
/// drawings, tiles of 32-by-32 skin pixels, the focus in place, while the composed area stays
/// under the playlist's pixel cap; over it, and at density 1, the picture path of before stays,
/// byte for byte. The open menu draws through a renderer of its own, in one picture.
@MainActor
final class ClassicPlaylistView: ClassicSkinDropView, ClassicKeyboardFocus {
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

    /// The rows, drawn over the frame picture. It takes no clicks: they go to the view.
    private let rowsView = ClassicPlaylistRowsView()
    /// The playlist's own menu, over the rows: it shows the composed picture of the open menu and
    /// takes no clicks either, the view owning the mouse.
    private let menuView = ClassicPlaylistMenuView()

    /// What a press drags, from the point where it started.
    private enum Drag {
        case none
        case titleBar
        case scrollBar
        case resize(start: NSPoint, size: ClassicPlaylistSize, side: DockSide?)
        case rows(start: (x: Int, y: Int))
    }

    private var drag = Drag.none
    /// The button held down and redrawn as pressed, and the one the press started on.
    private var pressed: ClassicPlaylistControl?
    private var pressOrigin: ClassicPlaylistControl?
    /// The scroll bar's fraction, 0…1, and the rows it starts the list at.
    private var scroll: Double = 0
    /// The last frame state composed, and the last queue and cursor seen.
    private var lastState: ClassicPlaylistState?
    private var lastIDs: [UUID] = []
    private var lastCursor: UUID?
    /// A row drag in progress, and where its insertion line is.
    private var draggingRows = false
    private var dropRow: Int?
    /// The place of the focused control in `focusableControls(_:)`, when the focus setting is on.
    /// Kept over the redraws, cleared when the form changes (the shade).
    private var focusIndex: Int?
    /// The form shown at the last refresh, to know when the focus has to go.
    private var lastShaded = false
    /// The focus drawn at the last refresh: nil when no outline was drawn.
    private var lastFocus: Int?

    private var windowObservers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var controlItems: [(control: ClassicPlaylistControl, element: ClassicAccessibilityItem)] = []
    private var rowItems: [ClassicAccessibilityItem] = []

    /// The playlist's own menu open over the rows, and the item under the pointer in it.
    private struct OpenMenu {
        var menu: ClassicPlaylistMenu
        var highlighted: ClassicPlaylistMenuItem?
    }
    private var open: OpenMenu?
    /// When the press that opened the menu started, and whether the pointer has left the bottom
    /// item since: a release over an item runs it only after that, or after a pause of 0.4 s.
    private var menuPress: TimeInterval = 0
    private var leftButton = false
    /// The tracking area following the pointer while a menu is open: it highlights the item under
    /// the pointer, and the view's mouse handlers own the clicks.
    private var menuTracking: NSTrackingArea?
    /// The picture last composed for the menu view, to know when it has to be composed again.
    private var lastMenuDraw: (menu: ClassicPlaylistMenu, highlighted: ClassicPlaylistMenuItem?)?
    /// The counters `classic.perf` reads (B4), the HD surface of the frame, and the renderer of
    /// the menu's picture, which is its own: the menu shows in one layer whatever `classic.tiles`
    /// says of the frame. All made on first use.
    /// The counters of `classic.perf` (B4): those of the window, kept by the controller, so a
    /// view made again during a measurement goes on counting in the same place.
    private let hdStats: ClassicHDStats
    /// Out of its window after having been in one (a view replaced, the player closed): it draws
    /// nothing more, so it does no work and counts nothing once its window took its counters.
    private var classicDetached = false
    private var hd: ClassicHDSurface?
    private var menuRenderer = ClassicHDRenderer()
    /// The menu's renderer drew since it was made: it holds a buffer, released when the menu
    /// closes, the frame falls back to density 1 or the skin changes.
    private var menuRendererUsed = false
    /// The HD side of the layer was left with a picture at the last refresh: it goes when the
    /// window draws at density 1 again, or when the composed area crosses the playlist's cap.
    private var hadHDContents = false
    /// Whether the frame was drawn in HD at the last refresh: the menu follows the same choice
    /// (B2: frame, focus and menu fall back to density 1 together over the pixel cap).
    private(set) var frameInHD = false

    /// The filters of the frame's layer and of the menu's for what the frame shows (B2): drawn in
    /// HD, the tiles' minification filter; at density 1 or over the pixel cap, the picture is the
    /// layer's contents and stays sharp. Set again whenever that choice changes.
    private func applyFilters() {
        let minification: CALayerContentsFilter = frameInHD ? .linear : .nearest
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = minification
        menuView.layer?.magnificationFilter = .nearest
        menuView.layer?.minificationFilter = minification
    }

    /// The menu's renderer goes with its buffer, its counters kept for `classic.perf`.
    private func releaseMenuRenderer() {
        guard menuRendererUsed else { return }
        hdStats.absorb(menuRenderer)
        menuRenderer = ClassicHDRenderer()
        menuRendererUsed = false
    }

    /// The HD surface of the frame, made on first use (tasks/084 B2). The rows view and the menu
    /// view are subviews: their layers stay above the tiles the surface inserts at the bottom.
    private var surface: ClassicHDSurface {
        if let hd { return hd }
        let made = ClassicHDSurface(view: self, controller: controller, stats: hdStats)
        hd = made
        return made
    }

    /// Whether the frame draws in HD at the density c (tasks/084 B2): the composed area (the
    /// 14-pixel strip when shaded) times c squared stays under the playlist's pixel cap. Over it,
    /// the 1x picture path draws, with the skin it has.
    private func hdFits(_ state: ClassicPlaylistState, c: Int) -> Bool {
        let height = state.shaded ? ClassicPlaylistWindow.shadeHeight : state.size.height
        return state.size.width * height * c * c <= ClassicHDDensity.playlistPixelCap
    }

    /// The elements of the open menu's items, while it is open, and the menu they were made for.
    private var menuItems: [ClassicAccessibilityItem] = []
    private var menuItemsMenu: ClassicPlaylistMenu?
    /// Counts the openings of a menu: an element of an earlier opening, kept by VoiceOver, runs
    /// nothing, even once the same menu is open again.
    private var menuOpening = 0
    private var menuItemsOpening = -1

    init(player: Player, visual: Visual, controller: FlyingPlayerController,
         skin: ClassicSkin, density: ClassicHDDensity, scale: CGFloat) {
        self.player = player
        self.visual = visual
        self.controller = controller
        self.hdStats = controller.classicStats.queue
        self.skin = skin
        self.hdDensity = density
        self.scale = scale
        let size = ClassicPlaylistDefaults.size
        let height = visual.classicPlaylistShaded ? ClassicPlaylistWindow.shadeHeight : size.height
        super.init(frame: NSRect(x: 0, y: 0,
                                 width: CGFloat(size.width) * scale,
                                 height: CGFloat(height) * scale))
        receiveSkins(controller)
        wantsLayer = true
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
        layer?.masksToBounds = true
        layerContentsPlacement = .scaleProportionallyToFit
        layerContentsRedrawPolicy = .never
        focusRingType = .none
        rowsView.frame = bounds
        rowsView.autoresizingMask = [.width, .height]
        rowsView.playlist = self
        addSubview(rowsView)
        // The menu goes over the rows, so it is added after them.
        menuView.wantsLayer = true
        menuView.layer?.magnificationFilter = .nearest
        menuView.layer?.minificationFilter = .nearest
        menuView.layerContentsRedrawPolicy = .never
        menuView.isHidden = true
        addSubview(menuView)
        buildAccessibility()
        observe()
        refresh()
    }

    required init?(coder: NSCoder) { return nil }

    deinit {
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// A new skin, or new pictures of the same skin (tasks/084 B2): the composition caches go, the
    /// frame state, the focus drawn, and the menu's picture, which is composed from the skin, so
    /// the next refresh composes them again. Above density 1 the HD surface and the menu renderer
    /// are reset too: the renderers go with their counters folded into the stats, the tiles go,
    /// and the next refresh rebuilds everything at the new density. Everything the user is doing
    /// stays: the scroll, the open menu and its highlighted item, the drags, the press, the focus,
    /// the rows seen. The view itself is not replaced, and the size is not touched.
    func classicSkinChanged(to skin: ClassicSkin, density: ClassicHDDensity) {
        // One change of the layers, without animation (B2).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        self.skin = skin
        self.hdDensity = density
        lastState = nil
        lastFocus = nil
        lastMenuDraw = nil
        hadHDContents = false
        layer?.contents = nil
        hd?.reset()
        releaseMenuRenderer()
        refresh()
    }

    /// Everything drawn again, as after a state change: when the HD picture changes how it is
    /// shown (`classic.tiles`, B4).
    func classicRedraw() {
        lastState = nil
        lastMenuDraw = nil
        refresh()
    }

    /// The counters of `classic.perf` (B4), and those of the renderers alive now: the frame's
    /// and the menu's.
    var hdPerfStats: ClassicHDStats { hdStats }
    var hdLiveCounters: ClassicHDStats.RendererCounters {
        let frame = hd.map { ClassicHDStats.RendererCounters($0.renderer) }
            ?? ClassicHDStats.RendererCounters()
        return frame + ClassicHDStats.RendererCounters(menuRenderer)
    }

    // MARK: The view

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        rowsView.frame = bounds
        rowsView.needsDisplay = true
        updateMenuView()
        updateAccessibility(currentState())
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
                                              NSWindow.didResignMainNotification,
                                              NSWindow.didMoveNotification]
            windowObservers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.refresh() }
                }
            }
            // The open menu closes when the window loses the keys.
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.menuLostKeys() }
                })
            // The layer may have been made again with the window: compose its picture once more.
            lastState = nil
        } else {
            // Out of the window: the open menu closes now, its renderer let go before the window
            // takes this view's counters, so no late task can let it go a second time.
            dismissMenu()
        }
        refresh()
    }

    // MARK: The state

    private var currentSize: ClassicPlaylistSize { ClassicPlaylistDefaults.size }

    private var visibleRows: Int { ClassicPlaylistWindow.visibleRows(currentSize) }

    private var maxScrollRow: Int { max(0, player.queue.count - visibleRows) }

    /// The first queue row drawn: the scroll fraction in whole rows, clamped.
    private var scrollRow: Int {
        let rows = maxScrollRow
        guard rows > 0 else { return 0 }
        let fraction = scroll.isFinite ? min(1, max(0, scroll)) : 0
        return min(rows, max(0, Int((fraction * Double(rows)).rounded())))
    }

    func cursorControl(x: Int, y: Int) -> ClassicPlaylistControl? {
        ClassicPlaylistWindow.control(at: x, y, currentState())
    }

    private func currentState() -> ClassicPlaylistState {
        var state = ClassicPlaylistState()
        state.size = currentSize
        state.focused = window?.isKeyWindow == true || window?.isMainWindow == true
        state.shaded = visual.classicPlaylistShaded
        state.scroll = scroll
        state.pressed = pressed
        // The shaded form's strip shows the current track as its row does ("3. Artist - Title"),
        // and its length as "m:ss". With no current track both stay empty, and Core draws
        // nothing. Only the shaded form reads them.
        if let track = player.current {
            state.stripTitle = rowText(index: player.index, track: track)
            let milliseconds = track.lengthMilliseconds
            state.stripTime = milliseconds > 0 ? Player.clock(Double(milliseconds) / 1000) : ""
        }
        return state
    }

    /// Reads the player and the keyboard, composes the frame again only when its state changed,
    /// redraws the rows, and keeps the accessibility tree in step. The call and the state change
    /// are counted for `classic.perf` (B4).
    private func refresh() {
        guard !classicDetached else { return }
        let began = hdStats.refreshBegan()
        defer { hdStats.refreshEnded(began) }
        let ids = player.lineup.ids
        if ids != lastIDs {
            controller.keyboard.reconcile(old: lastIDs, ids: ids)
            lastIDs = ids
        }
        let cursor = controller.keyboard.selection.cursor
        if cursor != lastCursor {
            lastCursor = cursor
            scroll(toCursor: cursor)
        }
        clampScroll()
        let state = currentState()
        // The form changed (shade or unshade): the controls are not the same, and the focus goes.
        if state.shaded != lastShaded {
            lastShaded = state.shaded
            focusIndex = nil
        }
        // The outline is drawn only while the setting is on and the panel has the keyboard: a
        // change of either composes again, even when the state did not move.
        let focus = visual.classicFocusRing && ClassicMainView.hasKeys(window) ? focusIndex : nil
        let stateChanged = state != lastState
        // In HD, and when coming back from it, the layers change without animation (B2), the
        // frame's and the menu's together; at density 1 the path of before stays as it was.
        let transitional = skin.density > 1 || hadHDContents || menuRendererUsed
        if transitional {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        defer { if transitional { CATransaction.commit() } }
        if stateChanged || focus != lastFocus {
            if stateChanged { hdStats.countedStateChange() }
            lastState = state
            lastFocus = focus
            // The focus ring's rectangle, in skin pixels: the composed picture gets the dotted
            // outline of the control the keyboard is on.
            var focusRect: ClassicRect?
            if let focus, let controls = focusableControls(state), controls.indices.contains(focus) {
                focusRect = ClassicPlaylistWindow.frame(of: controls[focus], state)
            }
            let c = skin.density
            let inHD = c > 1 && hdFits(state, c: c)
            if inHD != frameInHD {
                // The choice changed: the filters follow it, and an open menu is drawn again
                // with it.
                frameInHD = inHD
                lastMenuDraw = nil
                applyFilters()
            }
            if inHD {
                // Above density 1 and under the playlist's pixel cap: the frame is recorded for
                // the renderer and the surface renews the tiles that changed, the focus in place
                // over them (B2). A resize that crosses the cap leaves this branch, and the 1x
                // path below takes the tiles away at once.
                let drawing = ClassicPlaylistWindow.drawing(skin, state)
                hdStats.countedDrawing()
                let identity = visual.classicHDState.generation * 16 + c
                surface.update(drawing: drawing, skin: skin, identity: identity, scale: scale,
                               mask: nil, focus: focusRect)
                hadHDContents = true
                if layer?.contents != nil { layer?.contents = nil }
            } else {
                var bitmap = ClassicPlaylistWindow.compose(skin, state)
                if let rect = focusRect { bitmap = ClassicFocus.outline(bitmap, rect) }
                layer?.contents = ClassicMainView.image(from: bitmap)
                hdStats.countedBytesToLayers(4 * bitmap.width * bitmap.height)
                // At density 1, or over the cap: the picture is the layer's contents again, and
                // the HD side goes, or the tiles would cover it.
                if hadHDContents {
                    // The renderer goes with its buffer: the frame costs what it cost before
                    // (tasks/084 A6).
                    hadHDContents = false
                    hd?.reset()
                    releaseMenuRenderer()
                }
            }
        }
        rowsView.frame = bounds
        rowsView.needsDisplay = true
        updateMenuView()
        updateAccessibility(state)
    }

    // MARK: The playlist's own menus

    /// The menu under a button opens over the rows: the bottom item lit, as the pointer's would
    /// be. `at` is the press point in skin pixels when a press opened it: the item under the
    /// point is the highlighted one (the bottom item, which lies over the button), and a release
    /// over an item then waits for the pointer to have left the bottom item, or for a pause of
    /// 0.4 s, before running it — otherwise the menu stays open (click mode).
    private func openMenu(_ menu: ClassicPlaylistMenu, at point: (x: Int, y: Int)? = nil,
                          time: TimeInterval = 0) {
        guard open == nil, !controller.isBlocked, visual.loadedClassic != nil,
              !visual.classicPlaylistShaded else { return }
        let state = currentState()
        dismissMenu()
        var opened = OpenMenu(menu: menu, highlighted: menu.items.last)
        if let point {
            menuPress = time
            leftButton = false
            // The bottom item lies over the button: the press highlights it, unless the pointer
            // is elsewhere in the menu already (the shade, a rebuilt frame).
            opened.highlighted = ClassicPlaylistWindow.menuItem(at: point.x, point.y, in: menu,
                                                                state) ?? menu.items.last
        }
        open = opened
        menuOpening += 1
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        menuTracking = area
        updateMenuView()
        updateAccessibility(currentState())
    }

    /// The menu closes: the tracking area goes, the state goes, the picture hides. No refresh —
    /// the callers that need one do it.
    private func dismissMenu() {
        guard open != nil else { return }
        if let menuTracking { removeTrackingArea(menuTracking) }
        menuTracking = nil
        open = nil
        menuPress = 0
        leftButton = false
        lastMenuDraw = nil
        menuView.isHidden = true
        if menuRendererUsed {
            // The HD picture goes with its renderer; the next menu is composed again (B2). A
            // menu drawn at density 1 keeps its picture, as before.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            menuView.layer?.contents = nil
            CATransaction.commit()
            releaseMenuRenderer()
        }
    }

    private func closeMenu() {
        dismissMenu()
        refresh()
    }

    /// The window lost the keys: the open menu goes with them.
    private func menuLostKeys() {
        guard !classicDetached else { return }
        closeMenu()
    }

    /// The menu picture over the rows, when one is open: its frame in points at the drawn scale,
    /// the composed picture of the menu and its highlighted item, and nothing else. The shaded
    /// form has no menu, and neither has a window without a skin: the open menu closes then.
    private func updateMenuView() {
        // In HD the menu's layer moves and changes without animation (B2), also when the layout
        // moves it; at density 1 the path of before stays as it was.
        let transitional = skin.density > 1 || menuRendererUsed
        if transitional {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        defer { if transitional { CATransaction.commit() } }
        guard let open else {
            menuView.isHidden = true
            releaseMenuRenderer()
            return
        }
        guard visual.loadedClassic != nil else { dismissMenu(); return }
        let state = currentState()
        guard let rect = ClassicPlaylistWindow.menuFrame(open.menu, state) else { dismissMenu(); return }
        menuView.frame = NSRect(x: CGFloat(rect.x) * scale, y: CGFloat(rect.y) * scale,
                                width: CGFloat(rect.width) * scale,
                                height: CGFloat(rect.height) * scale)
        if lastMenuDraw?.menu != open.menu || lastMenuDraw?.highlighted != open.highlighted {
            lastMenuDraw = (open.menu, open.highlighted)
            composeMenuPicture(open.menu, highlighted: open.highlighted)
        }
        menuView.isHidden = false
    }

    /// The menu's picture in the menu view's layer: at density 1 the composed picture, as before;
    /// above it the recorded drawing through the menu's own renderer, in one picture (B2): the
    /// menu shows whole whatever `classic.tiles` says of the frame. The renderer is reset with the
    /// skin, so its first render of a menu is whole.
    private func composeMenuPicture(_ menu: ClassicPlaylistMenu,
                                    highlighted: ClassicPlaylistMenuItem?) {
        let c = skin.density
        guard c > 1, frameInHD else {
            let bitmap = ClassicPlaylistWindow.composeMenu(skin, menu, highlighted: highlighted)
            menuView.layer?.contents = ClassicMainView.image(from: bitmap)
            hdStats.countedBytesToLayers(4 * bitmap.width * bitmap.height)
            // A later HD picture starts whole: the 1x one replaced what the renderer last gave.
            releaseMenuRenderer()
            return
        }
        menuRendererUsed = true
        let drawing = ClassicPlaylistWindow.menuDrawing(skin, menu, highlighted: highlighted)
        hdStats.countedDrawing()
        let identity = visual.classicHDState.generation * 16 + c
        let rendered = menuRenderer.render(drawing, skin: skin, identity: identity)
        hdStats.countedRender(rendered, width: drawing.width, height: drawing.height, c: c)
        guard rendered.full || rendered.changed else { return }
        let rect = ClassicRect(x: 0, y: 0, width: drawing.width, height: drawing.height)
        guard let rows = menuRenderer.rowsSize(rect) else { return }
        var data = Data(count: 4 * rows.width * rows.height)
        let wrote = data.withUnsafeMutableBytes { bytes -> Bool in
            menuRenderer.rows(rect, into: bytes) != nil
        }
        guard wrote else { return }
        hdStats.countedBytesToLayers(4 * rows.width * rows.height)
        hdStats.countedPictures(1)
        if let layer = menuView.layer {
            layer.contents = ClassicHDSurface.contents(data, width: rows.width, height: rows.height,
                                                       for: layer)
        }
    }

    /// The pointer moved while a menu is open: the item under it is the highlighted one, and
    /// leaving the bottom item marks the press as a drag, as the mouse-up rule asks.
    private func menuMoved(_ event: NSEvent) {
        guard let open else { return }
        let point = windowPoint(event)
        let item = ClassicPlaylistWindow.menuItem(at: point.x, point.y, in: open.menu,
                                                  currentState())
        guard item != open.highlighted else { return }
        self.open?.highlighted = item
        if item != open.menu.items.last { leftButton = true }
        updateMenuView()
        updateAccessibility(currentState())
    }

    /// A click while a menu is open: an item runs it, anywhere else only closes it.
    private func menuClicked(at point: (x: Int, y: Int)) {
        guard let open else { return }
        guard let item = ClassicPlaylistWindow.menuItem(at: point.x, point.y, in: open.menu,
                                                        currentState()) else {
            closeMenu()
            return
        }
        runMenu(item)
    }

    /// A release over a menu item runs it — but only once the pointer has left the bottom item at
    /// least once, or more than 0.4 s passed since the press that opened the menu; then a release
    /// off the items closes the menu. A quick click leaves it open, in click mode.
    private func menuReleased(at point: (x: Int, y: Int), time: TimeInterval) {
        guard let open else { return }
        // Measured on the events' own clock, the press's and the release's.
        let held = time - menuPress
        let item = ClassicPlaylistWindow.menuItem(at: point.x, point.y, in: open.menu, currentState())
        // A release away from the bottom item is a drag, even when no move came in between.
        if item != open.menu.items.last { leftButton = true }
        // A quick click on the button: the menu stays open, in click mode.
        guard leftButton || held > 0.4 else { return }
        // After a drag or a long press, a release off the items closes it, as the reference's does.
        guard let item else {
            closeMenu()
            return
        }
        runMenu(item)
    }

    /// Whether an item can run now. Saving and importing a playlist may ask a question in the main
    /// window: not over a question or a sheet it is still waiting on, nor during a job, nor in solo
    /// where that window is hidden — the native queue's own rule; saving needs a queue. "Add an
    /// address" never runs.
    private func available(_ item: ClassicPlaylistMenuItem) -> Bool {
        // A blocking job stops the whole window: nothing runs, and VoiceOver hears it refused.
        guard !controller.isBlocked else { return false }
        let model = controller.model
        switch item {
        case .addURL:
            return false
        case .saveList, .loadList:
            if item == .saveList, player.queue.isEmpty { return false }
            return !model.isBusy && model.confirmation == nil && !controller.mainHasSheet && !visual.solo
        default:
            return true
        }
    }

    /// The item runs: the menu closes before it does, so an item that opens a panel finds no menu
    /// behind it.
    private func runMenu(_ item: ClassicPlaylistMenuItem) {
        guard !controller.isBlocked else { closeMenu(); return }
        dismissMenu()
        refresh()
        switch item {
        case .addURL:
            // The address the reference asks for has no place here: the item says so.
            break
        case .addDirectory:
            ClassicMainView.openFiles(controller: controller, prompt: L("Add"), foldersOnly: true,
                                      startsPlaying: false)
        case .addFile:
            menuAddFiles()
        case .removeMisc:
            removeDuplicates()
        case .removeAll:
            player.clearRest()
        case .crop:
            menuCrop()
        case .removeSelected:
            menuRemoveSelected()
        case .invertSelection:
            menuInvert()
        case .selectZero:
            menuSelectNone()
        case .selectAll:
            menuSelectAll()
        case .sortList:
            showSortMenu()
        case .fileInfo:
            showInFinder()
        case .miscOptions:
            visual.openClassicSettings()
        case .newList:
            player.clearRest()
        case .saveList:
            guard available(item) else { return }
            controller.model.playlists.saveQueue(player.queue)
        case .loadList:
            guard available(item) else { return }
            controller.model.playlists.importList()
        }
    }

    // MARK: The keyboard focus

    /// The controls the keyboard reaches in the form shown, in the order of the accessibility
    /// list: those with a frame in this form. The five menu buttons take the focus and open their
    /// menu; the title bar and the rows are not in the list at all.
    private func focusableControls(_ state: ClassicPlaylistState) -> [ClassicPlaylistControl]? {
        let controls = controlItems.map { $0.control }.filter { control in
            ClassicPlaylistWindow.frame(of: control, state) != nil
        }
        return controls.isEmpty ? nil : controls
    }

    func handleFocusKey(_ event: NSEvent) -> Bool {
        // A menu is open: it takes the arrows, Return, Space and Escape before anything else.
        if open != nil {
            return menuFocusKey(event)
        }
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
            // A key held down presses once: its repeats would open a menu and run its item.
            if event.isARepeat { return focusIndex != nil }
            guard let index = focusIndex, controls.indices.contains(index),
                  controls[index] != .scrollBar else { return false }
            // The five buttons of the menu open their menu in click mode, the bottom item lit.
            if let menu = ClassicPlaylistMenu(control: controls[index]) {
                openMenu(menu)
                return true
            }
            act(controls[index])
            return true
        case 123, 125, 124, 126:                        // the arrows: the scroll bar steps a row.
            guard let index = focusIndex, controls.indices.contains(index),
                  controls[index] == .scrollBar else { return false }
            guard !controller.isBlocked else { return false }
            setScrollRow(scrollRow + (event.keyCode == 123 || event.keyCode == 125 ? -1 : 1))
            refresh()
            return true
        default:
            return false
        }
    }

    /// Whether one of the playlist's own menus is open: its keys come first, focus ring or not.
    var menuIsOpen: Bool { open != nil }

    /// A shortcut (⌘, ⌃ or ⌥) closes the open menu, then works as usual.
    func closeMenuForShortcut() { closeMenu() }

    /// The keys while the playlist's menu is open, called by the controller whatever the focus
    /// setting: the arrows, Return, Space and Escape.
    func handleMenuKey(_ event: NSEvent) -> Bool { menuFocusKey(event) }

    /// The keys while the playlist's menu is open: the arrows move the highlight, Return or Space
    /// runs the highlighted item, Escape closes. Anything else is left to the window.
    private func menuFocusKey(_ event: NSEvent) -> Bool {
        guard let open else { return false }
        switch event.keyCode {
        case 53:                                        // Escape: the menu closes.
            closeMenu()
            return true
        case 125, 126:                                  // the arrows: the highlight steps.
            guard !controller.isBlocked else { return false }
            let items = open.menu.items
            guard !items.isEmpty else { return false }
            let step = event.keyCode == 126 ? -1 : 1
            if let current = open.highlighted.flatMap({ items.firstIndex(of: $0) }) {
                self.open?.highlighted = items[(current + step + items.count) % items.count]
            } else {
                self.open?.highlighted = step > 0 ? items.first : items.last
            }
            updateMenuView()
            updateAccessibility(currentState())
            return true
        case 36, 76, 49:                                // Return, Enter, Space: run the item.
            // Held down, or nothing lit (the pointer left the items): the key does nothing.
            guard !event.isARepeat, !controller.isBlocked, let item = open.highlighted else { return true }
            runMenu(item)
            return true
        default:
            return false
        }
    }

    /// The panel took another size (its corner, or an edge): compose the frame again.
    func playlistSizeChanged() {
        refresh()
    }

    private func clampScroll() {
        guard scroll.isFinite else { scroll = 0; return }
        scroll = min(1, max(0, scroll))
        if maxScrollRow == 0 { scroll = 0 }
    }

    /// The keyboard moved the selection: the chosen row stays in view, as in the native queue.
    private func scroll(toCursor cursor: UUID?) {
        guard let cursor, let index = player.lineup.ids.firstIndex(of: cursor) else { return }
        let shown = visibleRows
        guard shown > 0 else { return }
        let top = scrollRow
        if index < top {
            setScrollRow(index)
        } else if index >= top + shown {
            setScrollRow(index - shown + 1)
        }
    }

    private func setScrollRow(_ row: Int) {
        let rows = maxScrollRow
        guard rows > 0 else { scroll = 0; return }
        scroll = Double(min(rows, max(0, row))) / Double(rows)
    }

    // MARK: The mouse

    /// The event in skin pixels: the view is flipped, so y grows downwards as the skin's does.
    private func windowPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        ClassicMainView.skinPoint(event, in: self, scale: scale)
    }

    override func mouseDown(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        let point = windowPoint(event)
        // A menu is open: a click on one of its items runs it, anywhere else only closes it.
        if open != nil {
            menuClicked(at: point)
            return
        }
        let state = currentState()
        guard let control = ClassicPlaylistWindow.control(at: point.x, point.y, state) else { return }
        switch control {
        case .titleBar:
            // The native queue's own path, so that the magnet and the docking keep working.
            controller.queueDragBegan()
            drag = .titleBar
        case .close, .shade:
            pressed = control
            pressOrigin = control
            refresh()
        case .scrollBar:
            pressed = .scrollBar
            drag = .scrollBar
            scroll = ClassicPlaylistWindow.scrollValue(y: point.y, state.size)
            refresh()
        case .resize:
            // Only the full form has a corner; the strip's button does nothing.
            guard !state.shaded else { return }
            guard let window else { return }
            drag = .resize(start: window.convertPoint(toScreen: event.locationInWindow), size: state.size,
                           side: visual.effectiveDocks[.queue]?.side)
        case .rows:
            guard let row = rowIndex(at: point, size: state.size) else { return }
            controller.keyboard.focused = true
            controller.keyboard.selection.choose(player.lineup.ids[row], in: player.lineup.ids,
                                                 modifiers: event.modifierFlags)
            if event.clickCount >= 2 {
                player.jump(to: row)
            } else {
                drag = .rows(start: point)
            }
            refresh()
        case .add, .remove, .select, .misc, .list:
            // The button's own menu opens over the rows, the press point highlighting the item
            // under it — the bottom one, which lies over the button.
            guard let menu = ClassicPlaylistMenu(control: control) else { break }
            openMenu(menu, at: point, time: event.timestamp)
        case .previous, .play, .pause, .stop, .next, .eject:
            pressed = control
            pressOrigin = control
            refresh()
        }
    }

    /// The pointer moves over the view with no button down: while a menu is open (its tracking
    /// area is the only one here), the item under the pointer is the highlighted one.
    override func mouseMoved(with event: NSEvent) {
        guard open != nil else { return }
        menuMoved(event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !controller.isBlocked else { return }
        // A menu is open: the pointer highlights the item under it.
        if open != nil {
            menuMoved(event)
            return
        }
        let point = windowPoint(event)
        switch drag {
        case .titleBar:
            controller.queueDragged()
        case .scrollBar:
            scroll = ClassicPlaylistWindow.scrollValue(y: point.y, currentSize)
            refresh()
        case .resize(let start, let startSize, let side):
            // The panel itself may move during layout. Use a fixed screen origin and
            // never pull a corner away from its glued right or bottom edge.
            guard let window else { return }
            let mouse = window.convertPoint(toScreen: event.locationInWindow)
            let dx = side == .left ? 0 : Int(((mouse.x - start.x) / scale).rounded())
            let dy = side == .above ? 0 : Int(((start.y - mouse.y) / scale).rounded())
            let size = ClassicPlaylistDefaults.grown(
                from: ClassicPlaylistDefaults.size,
                towards: ClassicPlaylistSize.nearest(width: startSize.width + dx, height: startSize.height + dy))
            if size != ClassicPlaylistDefaults.size {
                ClassicPlaylistDefaults.size = size
                controller.playlistResized()
                refresh()
            }
        case .rows(let start):
            let dx = point.x - start.x, dy = point.y - start.y
            if !draggingRows, dx * dx + dy * dy >= 9 { draggingRows = true }
            if draggingRows {
                dropRow = dropTarget(at: point)
                rowsView.needsDisplay = true
            }
        case .none:
            // A pressed button comes back while the pointer is over it, as in the main window.
            if let origin = pressOrigin {
                let over = ClassicPlaylistWindow.control(at: point.x, point.y, currentState())
                let next = over == origin ? origin : nil
                if next != pressed {
                    pressed = next
                    refresh()
                }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = windowPoint(event)
        // A menu is open: a release over an item runs it once the pointer has left the bottom
        // item, or after a pause; anywhere else the menu stays open, in click mode.
        if open != nil {
            menuReleased(at: point, time: event.timestamp)
            return
        }
        let state = currentState()
        let started = drag
        drag = .none
        switch started {
        case .titleBar:
            controller.queueDragEnded()
        case .scrollBar:
            pressed = nil
            refresh()
        case .resize:
            // The resize is over: the density is asked again with the new area (tasks/084 B2).
            controller.playlistResizeEnded()
        case .rows:
            if draggingRows, let destination = dropRow {
                let selection = controller.keyboard.selection.ids
                let offsets = IndexSet(player.lineup.ids.indices.filter {
                    selection.contains(player.lineup.ids[$0])
                })
                if !offsets.isEmpty { player.move(offsets, to: destination, byHand: true) }
            }
            draggingRows = false
            dropRow = nil
            rowsView.needsDisplay = true
        case .none:
            break
        }
        if let origin = pressOrigin {
            pressOrigin = nil
            pressed = nil
            refresh()
            if let control = ClassicPlaylistWindow.control(at: point.x, point.y, state), control == origin {
                act(origin)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard !controller.isBlocked, !visual.classicPlaylistShaded else { return }
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        let line = CGFloat(ClassicPlaylistWindow.rowHeight) * scale
        let lines = max(1, Int((Double(abs(delta)) / Double(line)).rounded(.up)))
        setScrollRow(scrollRow + (delta > 0 ? -lines : lines))
        refresh()
    }

    /// The queue row under a point of the rows area, when there is one.
    private func rowIndex(at point: (x: Int, y: Int), size: ClassicPlaylistSize) -> Int? {
        let area = ClassicPlaylistWindow.rowsArea(size)
        guard point.x >= area.x, point.x < area.x + area.width,
              point.y >= area.y, point.y < area.y + area.height,
              ClassicPlaylistWindow.rowHeight > 0 else { return nil }
        let index = scrollRow + (point.y - area.y) / ClassicPlaylistWindow.rowHeight
        return player.queue.indices.contains(index) ? index : nil
    }

    /// Where a dragged row would be put: before the row under the pointer, or after it once the
    /// pointer is past its middle. The result is a position in the queue as it is now.
    private func dropTarget(at point: (x: Int, y: Int)) -> Int {
        let area = ClassicPlaylistWindow.rowsArea(currentSize)
        guard area.height > 0, ClassicPlaylistWindow.rowHeight > 0 else { return scrollRow }
        let y = min(max(point.y, area.y), area.y + area.height - 1)
        let slot = (y - area.y) / ClassicPlaylistWindow.rowHeight
        let inRow = (y - area.y) % ClassicPlaylistWindow.rowHeight
        let after = inRow >= ClassicPlaylistWindow.rowHeight / 2
        return min(player.queue.count, max(0, scrollRow + slot + (after ? 1 : 0)))
    }

    // MARK: The actions

    private func act(_ control: ClassicPlaylistControl) {
        guard !controller.isBlocked else { return }
        switch control {
        case .previous: player.previous()
        case .next: player.next()
        case .play: if !player.isPlaying, player.current != nil { player.toggle() }
        case .pause: if player.isPlaying { player.toggle() }
        case .stop:
            if player.isPlaying { player.toggle() }
            player.seek(to: 0)
        case .eject:
            ClassicMainView.openFiles(controller: controller, prompt: L("Play"))
        case .close:
            controller.hideQueue()
        case .shade:
            visual.classicPlaylistShaded.toggle()
        case .add, .remove, .select, .misc, .list:
            // The five menu buttons open their menu; `act` is not their path.
            break
        case .scrollBar, .resize, .rows, .titleBar:
            break
        }
    }

    // MARK: The menus

    /// The Sort item's own menu, the one macOS still shows: it pops at the item's frame, and each
    /// of its lines computes the new order of the queue and arranges it at once.
    private func showSortMenu() {
        guard let rect = ClassicPlaylistWindow.itemFrame(.sortList, in: .misc, currentState())
        else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: L("Sort by title"), action: #selector(menuSortByTitle),
                               keyEquivalent: "")
        title.target = self
        menu.addItem(title)
        let artist = NSMenuItem(title: L("Sort by artist"), action: #selector(menuSortByArtist),
                                keyEquivalent: "")
        artist.target = self
        menu.addItem(artist)
        let file = NSMenuItem(title: L("Sort by file name"), action: #selector(menuSortByFileName),
                              keyEquivalent: "")
        file.target = self
        menu.addItem(file)
        let reverse = NSMenuItem(title: L("Reverse the list"), action: #selector(menuReverseList),
                                 keyEquivalent: "")
        reverse.target = self
        menu.addItem(reverse)
        let shuffle = NSMenuItem(title: L("Shuffle the list"), action: #selector(menuShuffleList),
                                 keyEquivalent: "")
        shuffle.target = self
        menu.addItem(shuffle)
        popUp(menu, at: rect)
    }

    /// The menu under a frame of the window: its screen point from that frame.
    private func popUp(_ menu: NSMenu, at rect: ClassicRect) {
        let side = CGFloat(scale)
        let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                            width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
        let inWindow = convert(inView, to: nil)
        let point = window?.convertToScreen(inWindow).origin ?? inWindow.origin
        _ = menu.popUp(positioning: nil, at: point, in: nil)
    }

    /// The title a row shows: the tag's, or the file name without its extension when it has none.
    private func titleOf(_ track: Track) -> String {
        track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
    }

    /// The queue put in the order `order` gives, marked as edited by the user.
    private func arrange(_ order: [Int]) {
        player.arrange(order, byHand: true)
    }

    @objc private func menuSortByTitle() {
        let queue = player.queue
        let order = queue.indices.sorted { lhs, rhs in
            let a = titleOf(queue[lhs]), b = titleOf(queue[rhs])
            let compared = a.localizedStandardCompare(b)
            return compared == .orderedSame ? lhs < rhs : compared == .orderedAscending
        }
        arrange(order)
    }

    @objc private func menuSortByArtist() {
        let queue = player.queue
        let order = queue.indices.sorted { lhs, rhs in
            let a = queue[lhs], b = queue[rhs]
            let byArtist = a.artist.localizedStandardCompare(b.artist)
            if byArtist != .orderedSame { return byArtist == .orderedAscending }
            let byTitle = titleOf(a).localizedStandardCompare(titleOf(b))
            return byTitle == .orderedSame ? lhs < rhs : byTitle == .orderedAscending
        }
        arrange(order)
    }

    @objc private func menuSortByFileName() {
        let queue = player.queue
        let order = queue.indices.sorted { lhs, rhs in
            let a = queue[lhs].url.lastPathComponent, b = queue[rhs].url.lastPathComponent
            let compared = a.localizedStandardCompare(b)
            return compared == .orderedSame ? lhs < rhs : compared == .orderedAscending
        }
        arrange(order)
    }

    @objc private func menuReverseList() {
        arrange(Array(player.queue.indices.reversed()))
    }

    @objc private func menuShuffleList() {
        arrange(Array(player.queue.indices.shuffled()))
    }

    @objc private func menuAddFiles() {
        ClassicMainView.openFiles(controller: controller, prompt: L("Add"), startsPlaying: false)
    }

    @objc private func menuRemoveSelected() {
        let selection = controller.keyboard.selection.ids
        let offsets = IndexSet(player.lineup.ids.indices.filter {
            selection.contains(player.lineup.ids[$0])
        })
        guard !offsets.isEmpty else { return }
        player.remove(offsets, byHand: true)
    }

    @objc private func menuCrop() {
        let selection = controller.keyboard.selection.ids
        // Nothing selected: cropping to nothing would empty the queue.
        guard !selection.isEmpty else { return }
        let offsets = IndexSet(player.lineup.ids.indices.filter {
            !selection.contains(player.lineup.ids[$0])
        })
        guard !offsets.isEmpty else { return }
        player.remove(offsets, byHand: true)
    }

    /// "Remove the duplicates": of the occurrences of the same track, the first is kept and the
    /// others removed — but the occurrence playing is always kept, and then it is the one kept for
    /// its track. A track is a file, or one track inside it (a CUE sheet, a retro file): its
    /// `trackKey`, so the ten tracks of one FLAC cut by a sheet are not duplicates. Nothing happens
    /// when the queue holds no duplicate.
    private func removeDuplicates() {
        let ids = player.lineup.ids
        let queue = player.queue
        guard ids.count == queue.count else { return }
        let current = player.lineup.currentID
        let currentKey = ids.firstIndex(where: { $0 == current }).map { queue[$0].trackKey }
        var kept = Set<String>()
        var removed = IndexSet()
        for (offset, track) in queue.enumerated() {
            let key = track.trackKey
            if ids[offset] == current {
                kept.insert(key)
                continue
            }
            if key == currentKey || kept.contains(key) {
                removed.insert(offset)
            } else {
                kept.insert(key)
            }
        }
        guard !removed.isEmpty else { return }
        player.remove(removed, byHand: true)
    }

    /// "Show in Finder": the first selected track of the queue, or the current one when nothing
    /// is selected — only when the file is on disk.
    private func showInFinder() {
        let ids = player.lineup.ids
        let selection = controller.keyboard.selection.ids
        let track: Track?
        if let index = ids.firstIndex(where: { selection.contains($0) }),
           player.queue.indices.contains(index) {
            track = player.queue[index]
        } else {
            track = player.current
        }
        guard let track else { return }
        let url = track.url
        guard url.isFileURL else { return }
        if track.kind == .mp3 { player.fileInfo(track); return }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func menuSelectAll() {
        controller.keyboard.focused = true
        controller.keyboard.selection.selectAll(player.lineup.ids, cursor: player.lineup.currentID)
        refresh()
    }

    @objc private func menuSelectNone() {
        controller.keyboard.selection = PlayerSelection<UUID>()
        refresh()
    }

    @objc private func menuInvert() {
        var inverted = PlayerSelection<UUID>()
        let current = controller.keyboard.selection.cursor
        inverted.ids = Set(player.lineup.ids).subtracting(controller.keyboard.selection.ids)
        inverted.cursor = current.flatMap { inverted.ids.contains($0) ? $0 : nil }
            ?? player.lineup.ids.first(where: { inverted.ids.contains($0) })
        controller.keyboard.selection = inverted
        refresh()
    }

    // MARK: The rows

    /// "3. Artist - Title", the title from the file name when the tag has none; a track without
    /// an artist keeps its number and its title.
    private func rowText(index: Int, track: Track) -> String {
        let title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
        if track.artist.isEmpty { return "\(index + 1). \(title)" }
        return "\(index + 1). \(track.artist) - \(title)"
    }

    private func color(_ value: ClassicColor) -> NSColor {
        NSColor(srgbRed: CGFloat(value.red) / 255, green: CGFloat(value.green) / 255,
                blue: CGFloat(value.blue) / 255, alpha: 1)
    }

    private func font(for style: ClassicPlaylistStyle) -> NSFont {
        let size = CGFloat(9) * scale
        if let font = NSFont(name: style.font ?? "Arial", size: size) { return font }
        return NSFont.systemFont(ofSize: 8.5 * CGFloat(scale))
    }

    private func lineHeight(_ font: NSFont) -> CGFloat {
        max(font.ascender - font.descender + font.leading, font.pointSize)
    }

    private func attributes(font: NSFont, color: NSColor,
                            truncating: Bool) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if truncating {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            paragraph.alignment = .left
            attributes[.paragraphStyle] = paragraph
        }
        return attributes
    }

    /// Draws the rows area over the frame picture: its background, the selected rows, then each
    /// row's number, artist and title clipped in the middle before the duration on the right.
    fileprivate func drawRows() {
        guard !visual.classicPlaylistShaded else { return }
        let size = currentSize
        let area = ClassicPlaylistWindow.rowsArea(size)
        let side = CGFloat(scale)
        let areaRect = NSRect(x: CGFloat(area.x) * side, y: CGFloat(area.y) * side,
                              width: CGFloat(area.width) * side, height: CGFloat(area.height) * side)
        guard areaRect.width > 0, areaRect.height > 0 else { return }
        let style = skin.playlist
        // The background takes the whole middle of the frame, the 3-pixel margin above and below
        // the rows included, as in the reference.
        color(style.normalBackground).setFill()
        NSBezierPath(rect: areaRect.insetBy(dx: 0, dy: -3 * side)).fill()

        let shown = ClassicPlaylistWindow.visibleRows(size)
        guard shown > 0, ClassicPlaylistWindow.rowHeight > 0 else { return }
        let rowHeight = CGFloat(ClassicPlaylistWindow.rowHeight) * side
        let top = scrollRow
        let selection = controller.keyboard.selection.ids
        let current = player.lineup.currentID
        let rowFont = font(for: style)
        let height = lineHeight(rowFont)
        let inset = CGFloat(2) * side
        let gap = CGFloat(3) * side

        for slot in 0 ..< shown {
            let index = top + slot
            guard player.queue.indices.contains(index), player.lineup.ids.indices.contains(index) else { break }
            let track = player.queue[index]
            // An occurrence of the queue, not the file: the same file may sit there twice.
            let occurrence = player.lineup.ids[index]
            let rowRect = NSRect(x: areaRect.minX, y: areaRect.minY + CGFloat(slot) * rowHeight,
                                 width: areaRect.width, height: rowHeight)
            if selection.contains(occurrence) {
                color(style.selectedBackground).setFill()
                NSBezierPath(rect: rowRect).fill()
            }
            let ink = color(occurrence == current ? style.current : style.normal)
            let y = rowRect.minY + max(0, (rowHeight - height) / 2)

            // The duration is read first: the text never draws over it. A length not known yet
            // shows nothing rather than a false 0:00.
            let duration = track.lengthMilliseconds > 0
                ? Player.clock(Double(track.lengthMilliseconds) / 1000) : ""
            let durationAttributes = attributes(font: rowFont, color: ink, truncating: false)
            let durationSize = (duration as NSString).size(withAttributes: durationAttributes)
            let durationRect = NSRect(x: rowRect.maxX - inset - durationSize.width, y: y,
                                      width: durationSize.width, height: height)
            (duration as NSString).draw(in: durationRect, withAttributes: durationAttributes)

            let leftWidth = max(0, durationRect.minX - gap - (rowRect.minX + inset))
            guard leftWidth > 0 else { continue }
            let text = rowText(index: index, track: track)
            let textAttributes = attributes(font: rowFont, color: ink, truncating: true)
            (text as NSString).draw(with: NSRect(x: rowRect.minX + inset, y: y,
                                                 width: leftWidth, height: height),
                                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: textAttributes, context: nil)
        }

        // Where the dragged rows would land.
        if draggingRows, let dropRow {
            let line = areaRect.minY + CGFloat(dropRow - top) * rowHeight
            let y = min(max(line, areaRect.minY), areaRect.maxY)
            color(style.current).setFill()
            NSBezierPath(rect: NSRect(x: areaRect.minX, y: y - 1,
                                      width: areaRect.width, height: 2)).fill()
        }
    }

    // MARK: The clock of the view

    private func observe() {
        let soon: () -> Void = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
        player.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        visual.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        controller.keyboard.objectWillChange.sink { _ in soon() }.store(in: &subscriptions)
        // A job or a question of the main window makes Save and Import unavailable in an open menu.
        controller.model.$confirmation.sink { _ in soon() }.store(in: &subscriptions)
        controller.model.$progress.sink { _ in soon() }.store(in: &subscriptions)
    }

    // MARK: Accessibility

    /// The view is a list: one element per visible row, and the frame's buttons as in the main
    /// window. The five menu buttons open their menu when pressed; while one is open, its items
    /// are buttons among the children (`updateMenuAccessibility(_:)`).
    private func buildAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(L("Listening queue"))
        let controls: [ClassicPlaylistControl] = [.close, .shade, .scrollBar, .resize,
                                                  .add, .remove, .select, .misc, .list,
                                                  .previous, .play, .pause, .stop, .next, .eject]
        var items: [(control: ClassicPlaylistControl, element: ClassicAccessibilityItem)] = []
        for control in controls {
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(control == .scrollBar ? NSAccessibility.Role.slider
                                                               : NSAccessibility.Role.button)
            element.setAccessibilityLabel(Self.label(for: control))
            element.setAccessibilityParent(self)
            if let menu = ClassicPlaylistMenu(control: control) {
                // The button's press opens its menu in click mode.
                element.press = { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.openMenu(menu)
                    }
                }
            } else if Self.pressable(control) {
                element.press = { [weak self] in
                    MainActor.assumeIsolated { self?.act(control) }
                }
            }
            items.append((control, element))
        }
        controlItems = items
        setAccessibilityChildren(items.map { $0.element })
    }

    private func updateAccessibility(_ state: ClassicPlaylistState) {
        let side = CGFloat(scale)
        for (control, element) in controlItems {
            guard let rect = ClassicPlaylistWindow.frame(of: control, state) else {
                element.setAccessibilityFrame(.zero)
                element.setAccessibilityEnabled(false)
                continue
            }
            let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
            element.setAccessibilityFrame(screenFrame(inView))
            if control == .scrollBar {
                element.setAccessibilityValue("\(Int((min(1, max(0, scroll)) * 100).rounded()))%")
            }
            element.setAccessibilityEnabled(true)
        }
        updateRowAccessibility(state)
        updateMenuAccessibility(state)
        setAccessibilityChildren(controlItems.map { $0.element } + rowItems + menuItems)
    }

    private func updateRowAccessibility(_ state: ClassicPlaylistState) {
        guard !state.shaded else {
            rowItems = []
            return
        }
        let size = state.size
        let shown = ClassicPlaylistWindow.visibleRows(size)
        let area = ClassicPlaylistWindow.rowsArea(size)
        let side = CGFloat(scale)
        let rowHeight = CGFloat(ClassicPlaylistWindow.rowHeight) * side
        let top = scrollRow
        var items: [ClassicAccessibilityItem] = []
        for slot in 0 ..< max(0, shown) {
            let index = top + slot
            guard player.queue.indices.contains(index), player.lineup.ids.indices.contains(index) else {
                break
            }
            let track = player.queue[index]
            let occurrence = player.lineup.ids[index]
            let element = ClassicAccessibilityItem()
            element.setAccessibilityRole(NSAccessibility.Role.row)
            element.setAccessibilityLabel(rowText(index: index, track: track))
            if occurrence == player.lineup.currentID { element.setAccessibilityValue(L("Current")) }
            element.setAccessibilityParent(self)
            let inView = NSRect(x: CGFloat(area.x) * side,
                                y: CGFloat(area.y) * side + CGFloat(slot) * rowHeight,
                                width: CGFloat(area.width) * side, height: rowHeight)
            element.setAccessibilityFrame(screenFrame(inView))
            element.press = { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let index = self.player.lineup.ids.firstIndex(of: occurrence) else {
                        return
                    }
                    self.player.jump(to: index)
                }
            }
            items.append(element)
        }
        rowItems = items
    }

    /// The items of the open menu, as accessibility buttons: made once when the menu opens, so
    /// that VoiceOver keeps its place while the window refreshes, then only framed again. Pressing
    /// one runs it; "Add an address" has nothing to run, and is disabled.
    private func updateMenuAccessibility(_ state: ClassicPlaylistState) {
        guard let open, !state.shaded else {
            menuItems = []
            menuItemsMenu = nil
            return
        }
        if menuItemsMenu != open.menu || menuItemsOpening != menuOpening
            || menuItems.count != open.menu.items.count {
            menuItemsMenu = open.menu
            menuItemsOpening = menuOpening
            menuItems = open.menu.items.map { item in
                let element = ClassicAccessibilityItem()
                element.setAccessibilityRole(NSAccessibility.Role.button)
                element.setAccessibilityLabel(Self.label(for: item))
                element.setAccessibilityParent(self)
                if item == .addURL {
                    element.setAccessibilityValue(L("Not available"))
                } else {
                    let opening = menuOpening
                    // An element kept by VoiceOver after its menu closed runs nothing, and says so.
                    element.canPress = { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self else { return false }
                            return self.open != nil && self.menuOpening == opening && self.available(item)
                        }
                    }
                    element.press = { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.open != nil, self.menuOpening == opening,
                                  self.available(item) else { return }
                            self.runMenu(item)
                        }
                    }
                }
                return element
            }
        }
        let side = CGFloat(scale)
        for (item, element) in zip(open.menu.items, menuItems) {
            if let rect = ClassicPlaylistWindow.itemFrame(item, in: open.menu, state) {
                let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                    width: CGFloat(rect.width) * side,
                                    height: CGFloat(rect.height) * side)
                element.setAccessibilityFrame(screenFrame(inView))
                element.setAccessibilityEnabled(available(item))
            } else {
                element.setAccessibilityFrame(.zero)
                element.setAccessibilityEnabled(false)
            }
        }
    }

    private func screenFrame(_ rect: NSRect) -> NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(rect, to: nil))
    }

    private static func label(for control: ClassicPlaylistControl) -> String {
        switch control {
        case .close: return L("Close")
        case .shade: return L("Window shade")
        case .scrollBar: return L("Scroll bar")
        case .resize: return L("Resize")
        case .add: return L("Add files…")
        case .remove: return L("Remove")
        case .select: return L("Select")
        case .misc: return L("Misc")
        case .list: return L("List")
        case .previous: return L("Previous")
        case .play: return L("Play")
        case .pause: return L("Pause")
        case .stop: return L("Stop")
        case .next: return L("Next")
        case .eject: return L("Open files")
        case .titleBar, .rows: return L("Listening queue")
        }
    }

    /// The label of a menu item, as it is read while the menu is open.
    private static func label(for item: ClassicPlaylistMenuItem) -> String {
        switch item {
        case .addURL: return L("Add an address")
        case .addDirectory: return L("Add a folder…")
        case .addFile: return L("Add files…")
        case .removeMisc: return L("Remove the duplicates")
        case .removeAll: return L("Remove all")
        case .crop: return L("Crop")
        case .removeSelected: return L("Remove selected")
        case .invertSelection: return L("Invert selection")
        case .selectZero: return L("Select none")
        case .selectAll: return L("Select all")
        case .sortList: return L("Sort the list")
        case .fileInfo: return L("File Info")
        case .miscOptions: return L("Classic skins settings…")
        case .newList: return L("Clear the queue")
        case .saveList: return L("Save the queue as a playlist")
        case .loadList: return L("Import a playlist")
        }
    }

    private static func pressable(_ control: ClassicPlaylistControl) -> Bool {
        switch control {
        case .close, .shade, .add, .remove, .select, .misc, .list,
             .previous, .play, .pause, .stop, .next, .eject:
            return true
        case .scrollBar, .resize, .rows, .titleBar:
            return false
        }
    }

    // MARK: For the debug script

    /// The menu of a playlist button opens in click mode, for a screenless run to snapshot:
    /// `name` is "add", "remove", "select", "misc" or "list", `item` the raw value of one of its
    /// items to highlight. False when the playlist has no such button or menu, or is shaded.
    @discardableResult
    func debugOpenMenu(named name: String, item: String?) -> Bool {
        // The menu open before goes first, whatever the arguments, its elements with it.
        closeMenu()
        let menu: ClassicPlaylistMenu
        switch name {
        case "add": menu = .add
        case "remove": menu = .remove
        case "select": menu = .select
        case "misc": menu = .misc
        case "list": menu = .list
        default: return false
        }
        var chosen: ClassicPlaylistMenuItem?
        if let item {
            guard let found = ClassicPlaylistMenuItem(rawValue: item), menu.items.contains(found) else { return false }
            chosen = found
        }
        guard !controller.isBlocked, visual.loadedClassic != nil,
              !visual.classicPlaylistShaded else { return false }
        openMenu(menu)
        if let chosen {
            open?.highlighted = chosen
            updateMenuView()
            updateAccessibility(currentState())
        }
        return open != nil
    }

    /// The open menu closes, for the debug script.
    func debugCloseMenu() {
        closeMenu()
    }
}

/// The rows over the frame picture. It draws with AppKit text and lets every click through to
/// the playlist view, which owns the mouse.
@MainActor
private final class ClassicPlaylistRowsView: NSView {
    weak var playlist: ClassicPlaylistView?

    override var isFlipped: Bool { true }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        playlist?.drawRows()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The playlist's own menu over the rows: the composed picture of the open menu, enlarged with
/// nearest neighbour like the frame, and no clicks — the playlist view owns the mouse, as with
/// the rows.
@MainActor
private final class ClassicPlaylistMenuView: NSView {
    override var isFlipped: Bool { true }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
