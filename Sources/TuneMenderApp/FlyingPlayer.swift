import SwiftUI
import AppKit
import TuneMenderCore

// MARK: - The detached player

/// The player, its listening queue and its equaliser in floating modules: the reader above, the
/// queue below, at its right, or free, and the equaliser docked under the reader or free. All are
/// borderless panels whose title bar is the only place that moves them. A stuck module works with
/// a magnet and becomes the reader's child window.
@MainActor
final class FlyingPlayerController {
    unowned let visual: Visual
    unowned let model: AppModel
    private var player: Player { model.player }
    private var library: LibraryStore { model.library }
    private var booth: Booth { model.booth }

    var skinPicker: ClassicPickerPanel?
    let reader: FlyingPanel
    let queue: FlyingPanel
    let equaliser: FlyingPanel
    let keyboard = QueueKeyboard()

    /// The size of the native equaliser module, the same docked and free. Its height follows its
    /// content.
    static let nativeEqualiserSize = NSSize(width: 470, height: 312)

    /// The size of the reader: the Classic window at its drawn scale when a skin is in use — 14
    /// pixels of height when it is shaded — else the native reader.
    var readerSize: NSSize { Self.readerSize(for: visual, drawn: classicDrawnScale()) }

    private static func readerSize(for visual: Visual, drawn: CGFloat) -> NSSize {
        guard visual.loadedClassic != nil else { return NSSize(width: 470, height: 180) }
        let window = ClassicMainWindow.size
        let height = visual.classicShaded ? ClassicMainShade.size.height : window.height
        return NSSize(width: CGFloat(window.width) * drawn, height: CGFloat(height) * drawn)
    }

    /// The size of the equaliser module: the Classic window at its drawn scale — 14 pixels of
    /// height when it is shaded — when a skin is in use, else the native module's own.
    var equaliserSize: NSSize { Self.equaliserSize(for: visual, drawn: classicDrawnScale()) }

    private static func equaliserSize(for visual: Visual, drawn: CGFloat) -> NSSize {
        guard visual.loadedClassic != nil else { return nativeEqualiserSize }
        let window = ClassicEqualiserWindow.size
        let height = visual.classicEqualiserShaded ? ClassicEqualiserWindow.shadeHeight : window.height
        return NSSize(width: CGFloat(window.width) * drawn, height: CGFloat(height) * drawn)
    }

    /// The size of the queue module: the Classic playlist's when a skin is read (its kept steps,
    /// 14 pixels high when shaded), else the native queue's own.
    var queueSize: NSSize {
        guard visual.loadedClassic != nil else { return queue.frame.size }
        let scale = classicDrawnScale()
        let size = ClassicPlaylistDefaults.size
        let height = visual.classicPlaylistShaded ? ClassicPlaylistWindow.shadeHeight : size.height
        return NSSize(width: CGFloat(size.width) * scale, height: CGFloat(height) * scale)
    }

    /// The scale the Classic windows are actually drawn at: the chosen scale, never less than one
    /// screen pixel per skin pixel, so that 0.5× is one pixel of the screen per pixel of the skin on
    /// a Retina screen. The reader's screen decides; `init` has no reader yet and takes the main
    /// screen's, the same value the reader would give once it is placed.
    func classicDrawnScale() -> CGFloat {
        Self.drawnScale(visual, backing: reader.screen?.backingScaleFactor
                                     ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    private static func drawnScale(_ visual: Visual, backing: CGFloat) -> CGFloat {
        max(CGFloat(visual.classicScale), 1 / backing)
    }

    /// The composed density the debug commands force (B4: `classic.density:<c>|auto`, 1 to 8),
    /// nil for the automatic choice. The budget still lowers it, and HD off or a skin without HD
    /// pictures still gives 1.
    var classicForcedDensity: Int?

    /// Measurement only (`classic.freeze`, B4): the Classic clocks stopped and the ticker at its
    /// first step. Kept here, not by a view, so a main window made again while it holds (a size
    /// change) starts frozen too.
    var classicFrozen = false {
        didSet {
            guard classicFrozen != oldValue else { return }
            (reader.contentView as? ClassicMainView)?.classicFreezeChanged()
        }
    }

    /// Whether the HD pictures are shown as tiles of 32-by-32 skin pixels (the rule of B2) or as
    /// one whole picture in a single layer (`classic.tiles:0`, B4). The surfaces read it at every
    /// update; the debug commands of step 6 write it, and the three windows are drawn again in
    /// the new mode at once, whatever their state.
    var classicTiles: Bool = true {
        didSet {
            guard classicTiles != oldValue else { return }
            (reader.contentView as? ClassicMainView)?.classicRedraw()
            (equaliser.contentView as? ClassicEqualiserView)?.classicRedraw()
            (queue.contentView as? ClassicPlaylistView)?.classicRedraw()
        }
    }

    /// The counters of `classic.perf` (B4), one per window and not per view: a view made again
    /// during a measurement (a skin, size or form change) counts in the same place as the one it
    /// replaces, which hands over what its renderers counted (`setClassicContent`), and the
    /// measurement keeps no view alive.
    let classicStats = (reader: ClassicHDStats(), equaliser: ClassicHDStats(), queue: ClassicHDStats())

    /// What the renderers of a window's Classic view counted until now (B4), zero when the
    /// window shows no Classic view.
    static func classicLiveCounters(_ view: NSView?) -> ClassicHDStats.RendererCounters {
        switch view {
        case let main as ClassicMainView: return main.hdLiveCounters
        case let equaliser as ClassicEqualiserView: return equaliser.hdLiveCounters
        case let playlist as ClassicPlaylistView: return playlist.hdLiveCounters
        default: return ClassicHDStats.RendererCounters()
        }
    }

    /// A window takes a new content view; while a measurement runs, what the old view's renderers
    /// counted stays in the window's counters. They are read once the old view is out of the
    /// window: what it did as it left (a menu renderer let go) is in them, and a view out of its
    /// window draws nothing more (`classicDetached`), so nothing is counted twice.
    private func setClassicContent(_ window: NSWindow, _ view: NSView?, stats: ClassicHDStats) {
        let old = window.contentView
        window.contentView = view
        stats.absorb(Self.classicLiveCounters(old))
    }

    /// The skin and density the three views were last made or published with (B2), so a density
    /// change knows whether the skin to show changed. Nil when no Classic view is up.
    private var classicShown: (skin: ClassicSkin, density: ClassicHDDensity)?

    /// The drawn scale the Classic main window was last made at (B2): a backing change presents
    /// the windows again only when it changed their size in points, which is to say the drawn
    /// scale. Only the main window writes it: a partial rebuild of the equaliser or the playlist
    /// never hides a change the main window has not taken yet.
    private var classicShownScale: CGFloat = 1

    /// The queue panel's delegate, held here: the window keeps it weakly.
    private let queueResizeGuard = ClassicQueueResizeGuard()

    /// The density asked right now (B2): the reader's screen backing, read like `classicDrawnScale`,
    /// the chosen scale, whether HD is on, the playlist's composed area (its 14-pixel strip when
    /// shaded), and the debug override. Without a Classic skin the neutral density: one pixel per
    /// skin pixel.
    func classicDensity() -> ClassicHDDensity {
        let backing = reader.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let size = ClassicPlaylistDefaults.size
        let area = visual.classicPlaylistShaded
            ? ClassicPlaylistWindow.shadeHeight * size.width
            : size.width * size.height
        guard let skin = visual.loadedClassic else { return .one }
        return skin.hdDensity(scale: visual.classicScale, backing: Double(backing),
                              enabled: visual.classicHD, playlistArea: area,
                              forced: classicForcedDensity)
    }

    /// A prepared skin is published (B1, B2): the three existing views get their new skin and
    /// density, invalidate their composition caches and redraw, without being replaced, without a
    /// size or position changing, and without any interaction state touched (scroll, open menu,
    /// drag, press, focus, ticker position). The three windows follow the reader's screen (088):
    /// one skin and one density for the three.
    ///
    /// The density is the one asked last, not asked again: a result published during a playlist
    /// resize must not start a preparation for a size the drag only passes through (B2).
    func classicPicturesChanged() {
        // One publication of the HD state, once the three views have the skin (B1).
        visual.holdingClassicHDState {
            let density = visual.classicHDWantedNow
            guard visual.loadedClassic != nil, let skin = visual.classicSkin(for: density) else {
                classicShown = nil
                return
            }
            if let view = reader.contentView as? ClassicMainView {
                view.classicSkinChanged(to: skin, density: density)
            }
            if let view = equaliser.contentView as? ClassicEqualiserView {
                view.classicSkinChanged(to: skin, density: density)
            }
            if let view = queue.contentView as? ClassicPlaylistView {
                view.classicSkinChanged(to: skin, density: density)
            }
            classicShown = (skin: skin, density: density)
        }
    }

    /// The density is asked again (B2): after the reader is first installed, when `classicHD`
    /// changes, after a playlist resize ends (the playlist alone falls back to density 1 at once
    /// when it crosses its threshold during the drag; the preparation waits for the end), after
    /// shade/unshade, and on a backing change. It updates `classicHDState`, asks the preparation,
    /// and gives the views their new skin when the skin to show changed.
    func classicDensityChanged() {
        guard visual.loadedClassic != nil else { return }
        // One publication of the HD state, once the views have the skin to show (B1).
        visual.holdingClassicHDState {
            let density = classicDensity()
            // One ask: it records the density, starts or keeps the preparation and gives the
            // skin.
            guard let skin = visual.classicSkin(for: density) else { classicShown = nil; return }
            // The skin to show changed: the density the views' skin carries, against the
            // composed density asked. A prepared skin and the loaded one carry different
            // densities, and two published results for the same request are the same skin (B1
            // keeps one per generation and composed density); the density value alone does not
            // tell them apart.
            if let shown = classicShown, shown.skin.density == skin.density,
               shown.density.composed == density.composed {
                return
            }
            classicPicturesChanged()
        }
    }

    /// The next value up or down in `ClassicScale.values` for the ⌘+ and ⌘− keys; at an end of the
    /// list the scale stays. Anything that is not one of the eight first snaps to the nearest half
    /// step, the way `Visual.classicScale` does.
    private static func neighbourScale(of scale: Double, up: Bool) -> Double {
        let values = ClassicScale.values
        let snapped = min(4, max(0.5, (scale * 2).rounded() / 2))
        guard let index = values.firstIndex(of: snapped) else {
            return up ? min(4, snapped + 0.5) : max(0.5, snapped - 0.5)
        }
        let next = up ? index + 1 : index - 1
        guard values.indices.contains(next) else { return snapped }
        return values[next]
    }

    private enum Defaults {
        static let reader = "flyingPlayerFrame"
        static let queue = "flyingQueueFrame"
        static let equaliser = "flyingEqualiserFrame"
    }

    /// The state of a module being dragged by its title bar.
    private struct ModuleDrag {
        var dragging = false
        var startMouse = NSPoint.zero
        var startFrame = NSRect.zero
        var docked = false
        /// The magnet works again only once the module has left the zone where it was stuck.
        var armed = true
    }

    private var observers: [NSObjectProtocol] = []
    /// The main window has its own observers: in solo it is hidden, not closed, and the reader
    /// must not go away with it.
    private var mainObservers: [NSObjectProtocol] = []
    private weak var watchedMain: NSWindow?
    private var queueObservers: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    /// The child relation is added and removed once, as the magnet arms and lets go.
    private var queueIsChild = false
    private var equaliserIsChild = false
    private var queueDrag = ModuleDrag()
    private var equaliserDrag = ModuleDrag()
    /// Where the queue was when it was last shown: kept apart from whether it shows, and from one launch to the next.
    private var lastVisiblePlace: Visual.FlyingQueue = Visual.FlyingQueue(rawValue: UserDefaults.standard.string(forKey: "flyingQueueLast") ?? "") ?? .below {
        didSet { UserDefaults.standard.set(lastVisiblePlace.rawValue, forKey: "flyingQueueLast") }
    }
    /// Where the equaliser was when it was last shown: kept apart from whether it shows.
    private var lastVisibleEqualiserPlace: Visual.FlyingEqualiser = Visual.FlyingEqualiser(rawValue: UserDefaults.standard.string(forKey: "flyingEqualiserLast") ?? "") ?? .docked {
        didSet { UserDefaults.standard.set(lastVisibleEqualiserPlace.rawValue, forKey: "flyingEqualiserLast") }
    }
    private var closing = false

    /// A job that writes or deletes blocks everything, the flying modules and their keys included.
    var isBlocked: Bool { model.blocksPlayback }

    init(visual: Visual, model: AppModel) {
        self.visual = visual
        self.model = model
        let drawn = Self.drawnScale(visual, backing: NSScreen.main?.backingScaleFactor ?? 2)
        let size = FlyingPlayerController.readerSize(for: visual, drawn: drawn)
        let equaliserFrame = Self.equaliserSize(for: visual, drawn: drawn)
        reader = FlyingPanel(contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        queue = FlyingPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 270),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        equaliser = FlyingPanel(contentRect: NSRect(x: 0, y: 0, width: equaliserFrame.width,
                                                    height: equaliserFrame.height),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        configure(reader, identifier: "flying-reader", takesKeys: false)
        configure(queue, identifier: "flying-queue", takesKeys: true)
        queueResizeGuard.controller = self
        queue.delegate = queueResizeGuard
        configure(equaliser, identifier: "flying-equaliser", takesKeys: true)
        reader.minSize = size
        reader.maxSize = size
        equaliser.minSize = equaliserFrame
        equaliser.maxSize = equaliserFrame
        restoreFrames()
        installContent()
        watchWindows()
        watchKeys()
        applyTopLevel()
        reader.orderFrontRegardless()
        applyEqualiserState()
        applyQueueState(resize: true)
        keepGroupOnScreen()
        // The reader came back on a screen of another backing scale than the main screen's: the
        // Classic windows are made again at the scale drawn there. On the same scale the views are
        // made as they are, and the density is still asked again (B2: the reader is installed).
        if visual.loadedClassic != nil, classicDrawnScale() != drawn {
            presentationChanged()
        } else if visual.loadedClassic != nil {
            classicDensityChanged()
        }
    }

    // MARK: Lifecycle

    private func configure(_ window: FlyingPanel, identifier: String, takesKeys: Bool) {
        window.takesKeys = takesKeys
        window.identifier = NSUserInterfaceItemIdentifier(identifier)
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.level = visual.flyingOnTop ? .floating : .normal
    }

    private func installContent() {
        // One publication of the HD state, once the three windows are made (B1).
        visual.holdingClassicHDState {
            let presentation = classicPresentation(fresh: true)
            setClassicContent(reader, readerContent(presentation), stats: classicStats.reader)
            setClassicContent(queue, queueContent(presentation), stats: classicStats.queue)
            setClassicContent(equaliser, equaliserContent(presentation), stats: classicStats.equaliser)
        }
    }

    /// The skin and the density the three Classic windows show together (B2), or nil when no skin
    /// is loaded. `fresh` asks for them again, for a presentation that makes the three windows;
    /// otherwise a window made on its own (a shade toggled) takes the ones the other two show, and
    /// `classicDensityChanged()` then moves all three at once if the density has to change.
    private func classicPresentation(fresh: Bool) -> (skin: ClassicSkin, density: ClassicHDDensity)? {
        guard visual.loadedClassic != nil else {
            classicShown = nil
            return nil
        }
        if !fresh, let shown = classicShown { return shown }
        let density = classicDensity()
        guard let skin = visual.classicSkin(for: density) else {
            classicShown = nil
            return nil
        }
        classicShown = (skin: skin, density: density)
        return classicShown
    }

    /// The equaliser's picture: the skin's equaliser window when one is read, the native panel
    /// otherwise. The Classic view is made with the density asked now (B2).
    private func equaliserContent(_ presentation: (skin: ClassicSkin, density: ClassicHDDensity)?) -> NSView {
        if let presentation {
            let scale = classicDrawnScale()
            let view = ClassicEqualiserView(player: player, visual: visual, controller: self,
                                            skin: presentation.skin, density: presentation.density,
                                            scale: scale)
            view.autoresizingMask = [.width, .height]
            return view
        }
        let equaliserRoot = FlyingEqualiserView(controller: self)
            .environmentObject(model)
            .environmentObject(player)
            .environmentObject(player.playhead)
            .environmentObject(visual)
            .environmentObject(model.library)
            .environmentObject(model.booth)
            .environment(\.colorScheme, .dark)
            .tint(Color.brand)
            .buttonStyle(.pill)
            // No ring around the button that has the keyboard, here as in the main window.
            .focusEffectDisabled()
        let equaliserHost = FlyingHostingView(rootView: equaliserRoot)
        equaliserHost.autoresizingMask = [.width, .height]
        return equaliserHost
    }

    /// The queue's picture: the skin's playlist when one is read, the native queue otherwise. The
    /// Classic view is made with the density asked now (B2).
    private func queueContent(_ presentation: (skin: ClassicSkin, density: ClassicHDDensity)?) -> NSView {
        if let presentation {
            let scale = classicDrawnScale()
            let view = ClassicPlaylistView(player: player, visual: visual, controller: self,
                                           skin: presentation.skin, density: presentation.density,
                                           scale: scale)
            view.autoresizingMask = [.width, .height]
            return view
        }
        let queueRoot = FlyingQueueView(controller: self, keyboard: keyboard)
            .environmentObject(model)
            .environmentObject(player)
            .environmentObject(player.playhead)
            .environmentObject(visual)
            .environmentObject(model.library)
            .environmentObject(model.booth)
            .environment(\.colorScheme, .dark)
            .tint(Color.brand)
            .buttonStyle(.pill)
            // No ring around the button that has the keyboard, here as in the main window.
            .focusEffectDisabled()
        let queueHost = FlyingHostingView(rootView: queueRoot)
        queueHost.autoresizingMask = [.width, .height]
        return queueHost
    }

    /// The reader's picture: the Classic window when a skin is read, the native reader otherwise.
    /// The Classic view is made with the density asked now (B2).
    private func readerContent(_ presentation: (skin: ClassicSkin, density: ClassicHDDensity)?) -> NSView {
        if let presentation {
            let scale = classicDrawnScale()
            let view = ClassicMainView(player: player, visual: visual, controller: self,
                                       skin: presentation.skin, density: presentation.density,
                                       scale: scale)
            view.autoresizingMask = [.width, .height]
            classicShownScale = scale
            return view
        }
        let readerRoot = FlyingPlayerView(controller: self)
            .environmentObject(model)
            .environmentObject(player)
            .environmentObject(player.playhead)
            .environmentObject(visual)
            .environmentObject(model.library)
            .environmentObject(model.booth)
            .environment(\.colorScheme, .dark)
            .tint(Color.brand)
            .buttonStyle(.pill)
            // No ring around the button that has the keyboard, here as in the main window.
            .focusEffectDisabled()
        let host = FlyingHostingView(rootView: readerRoot)
        host.autoresizingMask = [.width, .height]
        return host
    }

    /// The skin chosen, or its scale, changed: the reader takes the other picture and the other
    /// size, its top-left corner staying where it was; the modules go back where they dock.
    func presentationChanged() {
        let size = readerSize
        let topLeft = NSPoint(x: reader.frame.minX, y: reader.frame.maxY)
        reader.minSize = size
        reader.maxSize = size
        // One publication of the HD state, once the three windows are made (B1).
        visual.holdingClassicHDState {
            let presentation = classicPresentation(fresh: true)
            setClassicContent(reader, readerContent(presentation), stats: classicStats.reader)
            setClassicContent(queue, queueContent(presentation), stats: classicStats.queue)
            setClassicContent(equaliser, equaliserContent(presentation), stats: classicStats.equaliser)
        }
        equaliser.minSize = equaliserSize
        equaliser.maxSize = equaliserSize
        reader.setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height,
                               width: size.width, height: size.height), display: true)
        applyQueueState(resize: true)
        applyEqualiserState()
        keepGroupOnScreen()
    }

    /// The Classic equaliser's form changed (the strip): the module takes its other picture and
    /// its other size, the reader and the queue staying as they are.
    func equaliserPresentationChanged() {
        setClassicContent(equaliser, equaliserContent(classicPresentation(fresh: false)),
                          stats: classicStats.equaliser)
        equaliser.minSize = equaliserSize
        equaliser.maxSize = equaliserSize
        applyEqualiserState()
        keepGroupOnScreen()
    }

    /// The Classic playlist's form changed (the strip): the queue takes its other picture and
    /// size, the reader and the equaliser staying as they are.
    func playlistPresentationChanged() {
        setClassicContent(queue, queueContent(classicPresentation(fresh: false)), stats: classicStats.queue)
        applyQueueState(resize: true)
        keepGroupOnScreen()
    }

    func applyTopLevel() {
        let level: NSWindow.Level = visual.flyingOnTop ? .floating : .normal
        reader.level = level
        queue.level = level
        equaliser.level = level
        skinPicker?.level = level
    }

    func close() {
        guard !closing else { return }
        closing = true
        skinPicker?.close()
        stopQueueObservers()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        mainObservers.forEach { NotificationCenter.default.removeObserver($0) }
        mainObservers.removeAll()
        watchedMain = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        keyboard.stopMouseMonitor()
        keyboard.model = nil
        keyboard.player = nil
        keyboard.window = nil
        detachQueue()
        detachEqualiser()
        saveFrames()
        equaliser.orderOut(nil)
        queue.orderOut(nil)
        reader.orderOut(nil)
        setClassicContent(equaliser, nil, stats: classicStats.equaliser)
        setClassicContent(queue, nil, stats: classicStats.queue)
        setClassicContent(reader, nil, stats: classicStats.reader)
        equaliser.close()
        queue.close()
        reader.close()
    }

    // MARK: The queue module

    func toggleQueue() {
        if visual.flyingQueue == .hidden { showQueue() } else { hideQueue() }
    }

    func showQueue() {
        guard visual.flyingQueue == .hidden else { return }
        visual.flyingQueue = lastVisiblePlace
        applyQueueState(resize: true)
    }

    func hideQueue() {
        guard visual.flyingQueue != .hidden else { return }
        lastVisiblePlace = visual.flyingQueue
        visual.flyingQueue = .hidden
        applyQueueState(resize: false)
    }

    private func applyQueueState(resize: Bool) {
        let place = visual.flyingQueue
        sizeLimits(for: place)
        switch place {
        case .hidden:
            hideQueueWindow()
        case .below, .right:
            showQueueWindow()
            snapQueue(to: place, resize: resize)
            // Shown again beside a reader that went to the edge of the screen: both stay in reach.
            keepGroupOnScreen()
        case .free:
            showQueueWindow()
            detachQueue()
            if visual.loadedClassic != nil {
                // The playlist keeps its whole steps: the resize corner is the only hand on it.
                let size = queueSize
                let frame = queue.frame
                let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
                queue.setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height,
                                      width: size.width, height: size.height), display: true)
            } else {
                var frame = queue.frame
                frame.size.width = max(frame.width, 260)
                frame.size.height = max(frame.height, 120)
                queue.setFrame(frame, display: true)
            }
            keepWindowOnScreen(queue)
        }
    }

    private func showQueueWindow() {
        queue.orderFrontRegardless()
        keyboard.acceptsKeys = true
        startQueueObservers()
        keyboard.startMouseMonitor()
    }

    // MARK: The equaliser module

    func toggleEqualiser() {
        if visual.flyingEqualiser == .hidden { showEqualiser() } else { hideEqualiser() }
    }

    func showEqualiser() {
        guard visual.flyingEqualiser == .hidden else { return }
        visual.flyingEqualiser = lastVisibleEqualiserPlace
        applyEqualiserState()
    }

    func hideEqualiser() {
        guard visual.flyingEqualiser != .hidden else { return }
        lastVisibleEqualiserPlace = visual.flyingEqualiser
        visual.flyingEqualiser = .hidden
        applyEqualiserState()
    }

    /// Puts the equaliser where asked: the title button, the keys and the recipe use it.
    func placeEqualiser(_ place: Visual.FlyingEqualiser) {
        if place == .hidden {
            hideEqualiser()
        } else {
            visual.flyingEqualiser = place
            applyEqualiserState()
        }
    }

    /// Puts the queue where asked, for the recipe and the checks.
    func placeQueue(_ place: Visual.FlyingQueue) {
        if place == .hidden {
            hideQueue()
        } else {
            visual.flyingQueue = place
            applyQueueState(resize: true)
        }
    }

    /// Puts the detached player back where it starts: a free equaliser docks under the reader, a
    /// free queue goes below it, and the reader takes its default frame with its size kept. The
    /// modules that are hidden stay hidden, and the frames are kept as always.
    func resetLayout() {
        if visual.flyingEqualiser == .free { visual.flyingEqualiser = .docked }
        if visual.flyingQueue == .free { visual.flyingQueue = .below }
        reader.setFrame(defaultReaderFrame(), display: true)
        // The same calls as after a change of placement, in their usual order: the docked equaliser
        // follows the reader, then the queue snaps under (or beside) it, then the group stays on screen.
        applyEqualiserState()
        applyQueueState(resize: true)
        keepGroupOnScreen()
        saveFrames()
    }

    private func applyEqualiserState() {
        switch visual.flyingEqualiser {
        case .hidden:
            hideEqualiserWindow()
        case .docked:
            showEqualiserWindow()
        case .free:
            showEqualiserWindow()
            detachEqualiser()
            var frame = equaliser.frame
            frame.size = equaliserSize
            equaliser.setFrame(frame, display: true)
            keepWindowOnScreen(equaliser)
        }
        keepGroupOnScreen()
    }

    private func showEqualiserWindow() {
        equaliser.orderFrontRegardless()
    }

    /// Hidden, the module keeps its last frame for when it comes back.
    private func hideEqualiserWindow() {
        detachEqualiser()
        if equaliser.isKeyWindow {
            if visual.solo { reader.makeKey() } else { mainWindow?.makeKey() }
        }
        equaliser.orderOut(nil)
        saveEqualiserFrame()
    }

    private func snapEqualiser() {
        var frame = equaliser.frame
        frame.size = equaliserSize
        frame.origin.x = reader.frame.minX
        frame.origin.y = reader.frame.minY - frame.height
        if frame != equaliser.frame { equaliser.setFrame(frame, display: true) }
        attachEqualiser()
    }

    private func attachEqualiser() {
        guard !equaliserIsChild else { return }
        reader.addChildWindow(equaliser, ordered: .above)
        equaliserIsChild = true
    }

    private func detachEqualiser() {
        guard equaliserIsChild else { return }
        reader.removeChildWindow(equaliser)
        equaliserIsChild = false
    }

    // MARK: Dragging the equaliser, and its magnet

    func equaliserDragBegan() {
        guard !isBlocked, visual.flyingEqualiser != .hidden else { return }
        equaliserDrag.dragging = true
        equaliserDrag.startMouse = NSEvent.mouseLocation
        equaliserDrag.startFrame = equaliser.frame
        equaliserDrag.docked = visual.flyingEqualiser == .docked && equaliserIsChild
        equaliserDrag.armed = !equaliserDrag.docked
    }

    func equaliserDragged() {
        guard equaliserDrag.dragging, !isBlocked else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - equaliserDrag.startMouse.x
        let dy = mouse.y - equaliserDrag.startMouse.y
        if equaliserDrag.docked {
            // Stuck, the equaliser takes 14 points of take-off before it lets go.
            guard dx * dx + dy * dy >= 14 * 14 else { return }
            detachEqualiser()
            if visual.flyingEqualiser != .free { visual.flyingEqualiser = .free }
            equaliser.setFrame(equaliserDrag.startFrame.offsetBy(dx: dx, dy: dy), display: true)
            equaliserDrag.docked = false
            equaliserDrag.armed = false
            equaliserDrag.startMouse = mouse
            equaliserDrag.startFrame = equaliser.frame
            // The queue below goes back under the reader.
            if visual.flyingQueue == .below { snapQueue(to: .below, resize: false) }
            return
        }
        let proposed = NSRect(x: equaliserDrag.startFrame.origin.x + dx, y: equaliserDrag.startFrame.origin.y + dy,
                              width: equaliserSize.width, height: equaliserSize.height)
        let target = equaliserMagnetTarget(for: proposed)
        if let target, equaliserDrag.armed {
            if visual.flyingEqualiser != target { visual.flyingEqualiser = target }
            keepGroupOnScreen()
            equaliserDrag.docked = true
            equaliserDrag.armed = false
            equaliserDrag.startMouse = mouse
            equaliserDrag.startFrame = equaliser.frame
            return
        }
        // Out of the zone, the magnet arms again; inside it, it waits until the module leaves.
        if target == nil { equaliserDrag.armed = true }
        equaliser.setFrame(proposed, display: true)
        if visual.flyingEqualiser != .free { visual.flyingEqualiser = .free }
    }

    func equaliserDragEnded() {
        guard equaliserDrag.dragging else { return }
        equaliserDrag.dragging = false
        if visual.flyingEqualiser == .free {
            keepWindowOnScreen(equaliser)
        }
        keepGroupOnScreen()
        saveFrames()
    }

    /// Docked when the top of the equaliser comes near the bottom of the reader, with their left
    /// edges close.
    private func equaliserMagnetTarget(for frame: NSRect) -> Visual.FlyingEqualiser? {
        let readerFrame = reader.frame
        if abs(frame.minX - readerFrame.minX) <= 40, abs(frame.maxY - readerFrame.minY) <= 14 { return .docked }
        return nil
    }

    /// Hidden, the module keeps its last frame for when it comes back, but nothing is observed.
    private func hideQueueWindow() {
        detachQueue()
        // The keys go back where the player is alone, or to the window.
        if queue.isKeyWindow {
            if visual.solo { reader.makeKey() } else { mainWindow?.makeKey() }
        }
        queue.orderOut(nil)
        keyboard.focused = false
        keyboard.acceptsKeys = false
        stopQueueObservers()
        keyboard.stopMouseMonitor()
        saveQueueFrame()
    }

    private func sizeLimits(for place: Visual.FlyingQueue) {
        // A Classic playlist is resized in whole 25 × 29 steps, from the smallest frame (275 × 116,
        // or its 14-point strip) up; the native queue keeps the limits it always had.
        // The composed area cap of tasks/084 B2 (16 777 216 skin pixels) is not a per-axis limit
        // (neither axis alone reaches it), so it lives in `ClassicPlaylistDefaults.capped`: the
        // kept size stops there, and a frame grown past it comes back to the kept size at the end
        // of the resize (`playlistResized`).
        if visual.loadedClassic != nil {
            let scale = classicDrawnScale()
            let base = ClassicPlaylistSize(widthSteps: 0, heightSteps: 0)
            let height = visual.classicPlaylistShaded ? ClassicPlaylistWindow.shadeHeight : base.height
            queue.minSize = NSSize(width: CGFloat(base.width) * scale, height: CGFloat(height) * scale)
            queue.maxSize = NSSize(width: 10000, height: 10000)
            queue.resizeIncrements = NSSize(width: 25 * scale, height: 29 * scale)
            return
        }
        queue.resizeIncrements = NSSize(width: 1, height: 1)
        switch place {
        case .below:
            queue.minSize = NSSize(width: readerSize.width, height: 120)
            queue.maxSize = NSSize(width: readerSize.width, height: 10000)
        case .right:
            queue.minSize = NSSize(width: 260, height: 180)
            queue.maxSize = NSSize(width: 10000, height: 10000)
        case .free, .hidden:
            queue.minSize = NSSize(width: 260, height: 120)
            queue.maxSize = NSSize(width: 10000, height: 10000)
        }
    }

    /// Aligns the queue on its common edge with the reader, then makes it a child window once.
    private func snapQueue(to place: Visual.FlyingQueue, resize: Bool) {
        sizeLimits(for: place)
        var frame = queue.frame
        switch place {
        case .below:
            if visual.loadedClassic != nil {
                // The playlist's size is its kept steps; only the corner changes them.
                if resize { frame.size = queueSize }
            } else {
                frame.size.width = readerSize.width
                if resize { frame.size.height = max(120, frame.height) }
            }
            let anchor = queueAnchorFrame
            frame.origin.x = anchor.minX
            frame.origin.y = anchor.minY - frame.height
        case .right:
            if visual.loadedClassic != nil {
                if resize { frame.size = queueSize }
            } else if resize {
                frame.size.width = max(260, frame.width)
                frame.size.height = max(180, frame.height)
            }
            frame.origin.x = reader.frame.maxX
            frame.origin.y = reader.frame.maxY - frame.height
        case .hidden, .free:
            return
        }
        if frame != queue.frame { queue.setFrame(frame, display: true) }
        attachQueue()
    }

    private func attachQueue() {
        guard !queueIsChild else { return }
        reader.addChildWindow(queue, ordered: .above)
        queueIsChild = true
    }

    private func detachQueue() {
        guard queueIsChild else { return }
        reader.removeChildWindow(queue)
        queueIsChild = false
    }

    // MARK: Dragging the queue, and the magnet

    func queueDragBegan() {
        guard !isBlocked, visual.flyingQueue != .hidden else { return }
        queueDrag.dragging = true
        queueDrag.startMouse = NSEvent.mouseLocation
        queueDrag.startFrame = queue.frame
        queueDrag.docked = dockedPlace != nil && queueIsChild
        queueDrag.armed = !queueDrag.docked
    }

    func queueDragged() {
        guard queueDrag.dragging, !isBlocked else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - queueDrag.startMouse.x
        let dy = mouse.y - queueDrag.startMouse.y
        if queueDrag.docked {
            // Stuck, the queue takes 14 points of take-off before it lets go.
            guard dx * dx + dy * dy >= 14 * 14 else { return }
            detachQueue()
            if visual.flyingQueue != .free { visual.flyingQueue = .free }
            // Free, it is resized both ways at once.
            sizeLimits(for: .free)
            queue.setFrame(queueDrag.startFrame.offsetBy(dx: dx, dy: dy), display: true)
            queueDrag.docked = false
            queueDrag.armed = false
            queueDrag.startMouse = mouse
            queueDrag.startFrame = queue.frame
            return
        }
        let proposed = NSRect(x: queueDrag.startFrame.origin.x + dx, y: queueDrag.startFrame.origin.y + dy,
                              width: queueDrag.startFrame.width, height: queueDrag.startFrame.height)
        let target = magnetTarget(for: proposed)
        if let target, queueDrag.armed {
            sizeLimits(for: target)
            if visual.flyingQueue != target { visual.flyingQueue = target }
            snapQueue(to: target, resize: true)
            queueDrag.docked = true
            queueDrag.armed = false
            queueDrag.startMouse = mouse
            queueDrag.startFrame = queue.frame
            return
        }
        // Out of the zone, the magnet arms again; inside it, it waits until the queue leaves.
        if target == nil { queueDrag.armed = true }
        queue.setFrame(proposed, display: true)
        if visual.flyingQueue != .free { visual.flyingQueue = .free; sizeLimits(for: .free) }
    }

    func queueDragEnded() {
        guard queueDrag.dragging else { return }
        queueDrag.dragging = false
        if dockedPlace != nil, queueIsChild {
            keepGroupOnScreen()
        } else if visual.flyingQueue != .hidden {
            if visual.flyingQueue != .free { visual.flyingQueue = .free }
            keepWindowOnScreen(queue)
        }
        saveFrames()
    }

    /// Below when the top of the queue comes near the bottom of what it hangs under (the docked
    /// equaliser, else the reader) with their left edges close; right when its left edge comes near
    /// the right of the reader with their tops close.
    private func magnetTarget(for frame: NSRect) -> Visual.FlyingQueue? {
        let anchor = queueAnchorFrame
        if abs(frame.minX - anchor.minX) <= 40, abs(frame.maxY - anchor.minY) <= 14 { return .below }
        let readerFrame = reader.frame
        if abs(frame.minX - readerFrame.maxX) <= 14, abs(frame.maxY - readerFrame.maxY) <= 40 { return .right }
        return nil
    }

    /// What the queue sticks under when it is below: the docked equaliser, else the reader.
    private var queueAnchorFrame: NSRect {
        visual.flyingEqualiser == .docked ? equaliser.frame : reader.frame
    }

    private var dockedPlace: Visual.FlyingQueue? {
        switch visual.flyingQueue {
        case .below, .right: return visual.flyingQueue
        case .hidden, .free: return nil
        }
    }

    // MARK: The reader, and the places

    /// The reader is moved by its drawn title bar: once the drag is over, the equaliser then the
    /// queue keep their edge.
    private func readerMoved() {
        keepGroupOnScreen()
        saveFrames()
    }

    private func queueResized() {
        if visual.loadedClassic != nil {
            // A resize from an edge of the window, if the system allows one: the frame goes back to
            // whole steps, the kept size following it.
            if !visual.classicPlaylistShaded {
                let scale = classicDrawnScale()
                let width = Int((queue.frame.width / scale).rounded())
                let height = Int((queue.frame.height / scale).rounded())
                ClassicPlaylistDefaults.size = ClassicPlaylistDefaults.grown(
                    from: ClassicPlaylistDefaults.size,
                    towards: ClassicPlaylistSize.nearest(width: width, height: height))
            }
            playlistResized()
            // The system's live resize has ended: the density is asked again (B2).
            classicDensityChanged()
            return
        }
        if dockedPlace != nil { keepGroupOnScreen() }
        else if visual.flyingQueue == .free { keepWindowOnScreen(queue) }
        saveFrames()
    }

    /// The playlist's own resize corner moved: the panel takes the kept steps again, its top-left
    /// where it was, and stays under or beside the reader when it is docked.
    func playlistResized() {
        guard visual.loadedClassic != nil else { return }
        sizeLimits(for: visual.flyingQueue)
        let size = queueSize
        if let place = dockedPlace {
            var frame = queue.frame
            let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
            frame.size = size
            frame.origin = NSPoint(x: topLeft.x, y: topLeft.y - size.height)
            queue.setFrame(frame, display: true)
            snapQueue(to: place, resize: false)
            keepGroupOnScreen()
        } else if visual.flyingQueue == .free {
            let frame = queue.frame
            let topLeft = NSPoint(x: frame.minX, y: frame.maxY)
            queue.setFrame(NSRect(x: topLeft.x, y: topLeft.y - size.height,
                                  width: size.width, height: size.height), display: true)
            keepWindowOnScreen(queue)
        }
        saveQueueFrame()
        // The view composes its frame from the kept steps: it reads them again at once.
        (queue.contentView as? ClassicPlaylistView)?.playlistSizeChanged()
    }

    /// The size a system resize of the Classic playlist may take now (B2): the frame proposed when
    /// its composed area is within the cap, else the kept size grown towards it within the cap, so
    /// the frame stops at the cap while the resize happens and not only once it ends.
    func classicQueueSize(proposed: NSSize) -> NSSize {
        guard visual.loadedClassic != nil, !visual.classicPlaylistShaded else { return proposed }
        let proposed = queueSizeOnScreen(proposed)
        let scale = classicDrawnScale()
        let width = Int((proposed.width / scale).rounded())
        let height = Int((proposed.height / scale).rounded())
        guard width * height > ClassicPlaylistDefaults.maxComposedPixels else { return proposed }
        let size = ClassicPlaylistDefaults.grown(
            from: ClassicPlaylistDefaults.size,
            towards: ClassicPlaylistSize.nearest(width: width, height: height))
        return NSSize(width: CGFloat(size.width) * scale, height: CGFloat(size.height) * scale)
    }

    /// A system resize keeps the playlist on its screen while it happens: the edges that follow
    /// the pointer (the ones on its side of the frame's middle, both with Option) stop at the
    /// visible area's edges, by whole steps from the current size. Without this the frame hung past the bottom of the
    /// screen until the button was let go, and only then did the group jump back up. A frame that
    /// is already past an edge may shrink there, not grow.
    private func queueSizeOnScreen(_ proposed: NSSize) -> NSSize {
        guard queue.inLiveResize, let screen = queue.screen ?? NSScreen.main else { return proposed }
        let area = screen.visibleFrame
        let frame = queue.frame
        let pointer = NSEvent.mouseLocation
        let step = queue.resizeIncrements
        func fitted(_ value: CGFloat, current: CGFloat, limit: CGFloat, step: CGFloat) -> CGFloat {
            guard value > limit else { return value }
            guard current < limit else { return min(value, current) }
            let steps = ((limit - current) / max(1, step)).rounded(.down)
            return current + steps * max(1, step)
        }
        let widthLimit: CGFloat
        let heightLimit: CGFloat
        if NSEvent.modifierFlags.contains(.option) {
            // Option resizes around the centre: both edges move, so the room is twice the smaller
            // clearance of each axis.
            widthLimit = frame.width + 2 * max(0, min(frame.minX - area.minX, area.maxX - frame.maxX))
            heightLimit = frame.height + 2 * max(0, min(frame.minY - area.minY, area.maxY - frame.maxY))
        } else {
            widthLimit = pointer.x >= frame.midX ? area.maxX - frame.minX : frame.maxX - area.minX
            heightLimit = pointer.y <= frame.midY ? frame.maxY - area.minY : area.maxY - frame.minY
        }
        return NSSize(width: fitted(proposed.width, current: frame.width, limit: widthLimit, step: step.width),
                      height: fitted(proposed.height, current: frame.height, limit: heightLimit, step: step.height))
    }

    /// A system resize of the Classic playlist is happening: the composed size follows the frame
    /// by whole steps within the cap, so the picture and the choice between HD and 1x follow it
    /// at once (B2); the density is asked again only when it ends (`queueResized`).
    func classicQueueLiveResized() {
        guard queue.inLiveResize, visual.loadedClassic != nil,
              !visual.classicPlaylistShaded else { return }
        let scale = classicDrawnScale()
        let width = Int((queue.frame.width / scale).rounded())
        let height = Int((queue.frame.height / scale).rounded())
        let size = ClassicPlaylistDefaults.grown(
            from: ClassicPlaylistDefaults.size,
            towards: ClassicPlaylistSize.nearest(width: width, height: height))
        guard size != ClassicPlaylistDefaults.size else { return }
        ClassicPlaylistDefaults.size = size
        (queue.contentView as? ClassicPlaylistView)?.playlistSizeChanged()
    }

    /// The playlist's corner was let go: the density is asked again with the new composed area
    /// (B2). During the drag only the playlist itself falls back to density 1 when it crosses its
    /// threshold; the preparation waits for this.
    func playlistResizeEnded() {
        classicDensityChanged()
    }

    private func screensChanged() {
        keepGroupOnScreen()
        if visual.flyingQueue == .free { keepWindowOnScreen(queue) }
        if visual.flyingEqualiser == .free { keepWindowOnScreen(equaliser) }
        saveFrames()
    }

    private var readerGroup: NSRect {
        var bounds = reader.frame
        if visual.flyingEqualiser == .docked { bounds = bounds.union(equaliser.frame) }
        if visual.flyingQueue == .below || visual.flyingQueue == .right { bounds = bounds.union(queue.frame) }
        return bounds
    }

    func showSkinPicker() {
        guard !skinControlsDisabled, !closing else { return }
        if let skinPicker { skinPicker.makeKeyAndOrderFront(nil); return }
        let panel = ClassicPickerPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                                       styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.owner = self
        configurePicker(panel)
        let host = NSHostingView(rootView: ClassicSkinPicker(controller: self, visual: visual, model: model)
            .tint(Color.brand))
        host.sizingOptions = []
        panel.contentView = host
        panel.minSize = NSSize(width: 360, height: 320)
        if let saved = Self.frame(forKey: "classicSkinPickerFrame"),
           NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved) }) {
            panel.setFrame(saved, display: false)
        } else if let screen = reader.screen ?? NSScreen.main {
            let group = readerGroup
            let area = screen.visibleFrame
            let right = area.maxX - group.maxX >= group.minX - area.minX
            var frame = panel.frame
            frame.origin.x = right ? group.maxX + 8 : group.minX - frame.width - 8
            frame.origin.x = max(area.minX, min(frame.minX, area.maxX - frame.width))
            frame.origin.y = max(area.minY, group.maxY - frame.height)
            panel.setFrame(panel.constrainFrameRect(frame, to: screen), display: false)
        }
        skinPicker = panel
        visual.classicPickerOpen = true
        panel.makeKeyAndOrderFront(nil)
    }

    private func configurePicker(_ panel: ClassicPickerPanel) {
        panel.identifier = NSUserInterfaceItemIdentifier("classic-skin-picker")
        panel.title = L("Skin")
        panel.level = reader.level
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = reader.appearance
        panel.collectionBehavior = reader.collectionBehavior
    }

    /// Both title bars stay entirely on a screen, the modules attached to the reader if they are stuck.
    private func keepGroupOnScreen() {
        guard let screen = reader.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        // Too narrow a screen for the reader and the smallest queue side by side: the queue goes below.
        if visual.flyingQueue == .right, area.width < reader.frame.width + 260 {
            visual.flyingQueue = .below
            applyQueueState(resize: true)
            return
        }
        // The docked equaliser follows the reader before the queue.
        if visual.flyingEqualiser == .docked { snapEqualiser() }
        // A queue too large for this screen is cut to what is left beside or under the modules: moving the
        // group could not make it fit, and would push the reader out.
        if let place = dockedPlace {
            var cut = queue.frame
            if place == .right {
                cut.size.width = min(cut.width, max(260, area.width - reader.frame.width))
                cut.size.height = min(cut.height, area.height)
            } else {
                let above = reader.frame.height + (visual.flyingEqualiser == .docked ? equaliser.frame.height : 0)
                cut.size.height = min(cut.height, max(120, area.height - above))
            }
            if cut.size != queue.frame.size { queue.setFrame(cut, display: true) }
            snapQueue(to: place, resize: false)
        }
        let bounds = readerGroup
        var dx: CGFloat = 0, dy: CGFloat = 0
        if bounds.width > area.width { dx = area.minX - reader.frame.minX }
        else if bounds.minX < area.minX { dx = area.minX - bounds.minX }
        else if bounds.maxX > area.maxX { dx = area.maxX - bounds.maxX }
        // Even the smallest queue may overhang. Keep the reader's title bar at the top.
        if bounds.height > area.height { dy = area.maxY - reader.frame.maxY }
        else if bounds.minY < area.minY { dy = area.minY - bounds.minY }
        else if bounds.maxY > area.maxY { dy = area.maxY - bounds.maxY }
        guard dx != 0 || dy != 0 else { return }
        reader.setFrame(reader.frame.offsetBy(dx: dx, dy: dy), display: true)
        if visual.flyingEqualiser == .docked { snapEqualiser() }
        if let place = dockedPlace { snapQueue(to: place, resize: false) }
    }

    private func keepWindowOnScreen(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        var frame = window.frame
        if frame.width > area.width { frame.size.width = area.width }
        if frame.height > area.height { frame.size.height = area.height }
        if frame.minX < area.minX { frame.origin.x = area.minX }
        if frame.maxX > area.maxX { frame.origin.x = area.maxX - frame.width }
        if frame.minY < area.minY { frame.origin.y = area.minY }
        if frame.maxY > area.maxY { frame.origin.y = area.maxY - frame.height }
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    // MARK: Frames

    private func restoreFrames() {
        var readerFrame = Self.frame(forKey: Defaults.reader) ?? defaultReaderFrame()
        readerFrame.size = readerSize
        reader.setFrame(readerFrame, display: false)
        var equaliserFrame = Self.frame(forKey: Defaults.equaliser) ?? defaultEqualiserFrame()
        equaliserFrame.size = equaliserSize
        equaliser.setFrame(equaliserFrame, display: false)
        var queueFrame = Self.frame(forKey: Defaults.queue) ?? defaultQueueFrame()
        if visual.loadedClassic != nil {
            // The playlist's whole steps win over a frame kept by the native queue.
            let size = queueSize
            queueFrame.size = size
            queueFrame.origin.y = queueFrame.maxY - size.height
        }
        queue.setFrame(queueFrame, display: false)
    }

    private static func frame(forKey key: String) -> NSRect? {
        guard let text = UserDefaults.standard.string(forKey: key) else { return nil }
        let rect = NSRectFromString(text)
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    var mainHasSheet: Bool { mainWindow?.attachedSheet != nil }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    private func defaultReaderFrame() -> NSRect {
        let main = mainWindow
        let area = main?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let base = main?.frame ?? area
        let size = readerSize
        let x = min(max(base.midX - size.width / 2, area.minX + 24), area.maxX - size.width - 24)
        let y = min(max(base.minY + 48, area.minY + 24), area.maxY - size.height - 24)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func defaultQueueFrame() -> NSRect {
        if visual.loadedClassic != nil {
            let size = queueSize
            switch visual.flyingQueue {
            case .right:
                return NSRect(x: reader.frame.maxX, y: reader.frame.maxY - size.height,
                              width: size.width, height: size.height)
            case .free:
                return NSRect(x: reader.frame.minX + 40, y: reader.frame.minY - size.height - 40,
                              width: size.width, height: size.height)
            case .below, .hidden:
                let anchor = queueAnchorFrame
                return NSRect(x: anchor.minX, y: anchor.minY - size.height,
                              width: size.width, height: size.height)
            }
        }
        switch visual.flyingQueue {
        case .right:
            return NSRect(x: reader.frame.maxX, y: reader.frame.maxY - 180, width: 340, height: 180)
        case .free:
            return NSRect(x: reader.frame.minX + 40, y: reader.frame.minY - 310, width: 340, height: 270)
        case .below, .hidden:
            let anchor = queueAnchorFrame
            return NSRect(x: anchor.minX, y: anchor.minY - 270, width: readerSize.width, height: 270)
        }
    }

    private func defaultEqualiserFrame() -> NSRect {
        let size = equaliserSize
        return NSRect(x: reader.frame.minX, y: reader.frame.minY - size.height,
                      width: size.width, height: size.height)
    }

    private func saveFrames() {
        UserDefaults.standard.set(NSStringFromRect(reader.frame), forKey: Defaults.reader)
        saveQueueFrame()
        saveEqualiserFrame()
    }

    private func saveQueueFrame() {
        UserDefaults.standard.set(NSStringFromRect(queue.frame), forKey: Defaults.queue)
    }

    private func saveEqualiserFrame() {
        UserDefaults.standard.set(NSStringFromRect(equaliser.frame), forKey: Defaults.equaliser)
    }

    // MARK: Watching

    private func watchWindows() {
        observe(NSApplication.didChangeScreenParametersNotification, object: nil) { [weak self] in self?.screensChanged() }
        // The window server finishes the drag after performDrag returns.
        observe(NSWindow.didMoveNotification, object: reader) { [weak self] in self?.readerMoved() }
        // The equaliser too, docked and free, so that its frame is kept after any move.
        observe(NSWindow.didMoveNotification, object: equaliser) { [weak self] in self?.saveFrames() }
        // The reader moved to a screen of another backing scale, or its own scale changed: a Classic
        // window drawn at 0.5× is one pixel of the screen per pixel of the skin, so its size follows.
        // B2: `presentationChanged()` only when the windows' size in points changes (the drawn
        // scale changed); otherwise the density is asked again.
        observe(NSWindow.didChangeBackingPropertiesNotification, object: reader) { [weak self] in
            guard let self, self.visual.loadedClassic != nil else { return }
            let drawn = self.classicDrawnScale()
            if drawn != self.classicShownScale {
                self.presentationChanged()
            } else {
                self.classicDensityChanged()
            }
        }
        watchMainWindow()
    }

    /// Watches the main window for its closing and its sheets. Apart from the screens and the reader,
    /// because in solo that window is hidden, not closed; called again whenever it arrives.
    func watchMainWindow() {
        guard let main = mainWindow else { return }
        // Read again each time: a sheet may have come while no window was watched.
        visual.mainHasSheet = main.attachedSheet != nil
        guard watchedMain !== main else { return }
        mainObservers.forEach { NotificationCenter.default.removeObserver($0) }
        mainObservers.removeAll()
        watchedMain = main
        mainObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: main, queue: .main) { [weak self] _ in
            // Alone, the player does not leave with a window nobody sees: the system closes and shows it
            // again on its own when a file is opened.
            Task { @MainActor in if self?.visual.solo == false { self?.visual.closeFlyingPlayer() } }
        })
        mainObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: main, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.visual.mainHasSheet = true }
        })
        mainObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: main, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.visual.mainHasSheet = main.attachedSheet != nil }
        })
    }

    private func startQueueObservers() {
        guard queueObservers.isEmpty else { return }
        queueObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: queue, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.queueResized() }
        })
        queueObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: queue, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.keyboard.focused = true }
        })
        queueObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: queue, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.keyboard.focused = false }
        })
    }

    private func stopQueueObservers() {
        queueObservers.forEach { NotificationCenter.default.removeObserver($0) }
        queueObservers.removeAll()
    }

    private func observe(_ name: Notification.Name, object: Any?, _ run: @escaping @MainActor () -> Void) {
        let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
            Task { @MainActor in run() }
        }
        observers.append(token)
    }

    private func watchKeys() {
        keyboard.scope = .flying
        keyboard.model = model
        keyboard.player = player
        keyboard.window = queue
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { () -> NSEvent? in
                self.handleKey(event) ? nil : event
            }
        }
    }

    /// L and ⌘L show or hide the queue, E the equaliser, while the detached player has the keys;
    /// the rest goes to the queue when it has the focus. The name of a preset keeps every key.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = event.window, window === reader || window === queue || window === equaliser else { return false }
        // A blocking job stops the flying modules; the rest of the application keeps its keys.
        if isBlocked { return false }
        // The name of a preset is being typed: space, L, E and the arrows belong to the field.
        if visual.presetNaming { return false }
        // The Classic playlist's own menu is open: the arrows, Return, Space and Escape are its
        // own, whether the keyboard focus setting is on or not, and the other plain keys do
        // nothing behind it (Delete would remove the rows it covers). A shortcut closes it first.
        if let view = window.contentView as? ClassicPlaylistView, view.menuIsOpen {
            if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                _ = view.handleMenuKey(event)
                return true
            }
            view.closeMenuForShortcut()
        }
        // Keyboard focus in the Classic windows: while the setting is on, Tab, the arrows, Space,
        // Return and Escape belong to the view of the window that has the keys. With ⌘, ⌥ or ⌃
        // held they keep their usual meaning.
        if visual.classicFocusRing,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let view = window.contentView as? ClassicKeyboardFocus,
           view.handleFocusKey(event) { return true }
        // The size of a Classic window: ⌘+ and ⌘− step through the eight half-step values, ⌘0 (key
        // codes 29 and 82, whatever the layout) back to 1×. Only ⌘: ⌃ and ⌥ leave the key alone.
        if visual.loadedClassic != nil, event.modifierFlags.contains(.command),
           event.modifierFlags.intersection([.control, .option]).isEmpty {
            if event.keyCode == 29 || event.keyCode == 82 {      // 0, and 0 of the keypad
                visual.classicScale = 1
                return true
            }
            switch event.charactersIgnoringModifiers {
            case "+", "=":
                visual.classicScale = Self.neighbourScale(of: visual.classicScale, up: true)
                return true
            case "-":
                visual.classicScale = Self.neighbourScale(of: visual.classicScale, up: false)
                return true
            default:
                break
            }
        }
        let typed = event.charactersIgnoringModifiers?.lowercased()
        if window.attachedSheet == nil, !(window.firstResponder is NSText) {
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if typed == "l", flags.isEmpty || flags == .command {
                if !event.isARepeat { toggleQueue() }
                return true
            }
            if typed == "e", flags.isEmpty {
                if !event.isARepeat { toggleEqualiser() }
                return true
            }
        }
        return keyboard.handle(event)
    }
}

extension Visual {
    /// The detached player is up: its reader, its queue and its equaliser are made, with the state remembered.
    func openFlyingPlayer(model: AppModel) {
        guard flyingPlayer == nil else { flyingPlayer?.applyTopLevel(); return }
        flyingPlayer = FlyingPlayerController(visual: self, model: model)
    }

    /// The floating player follows the two reasons to have it: detached, or alone. In solo its
    /// reader takes the keyboard; out of it, the keys go back to the window.
    func syncFlyingPlayer() {
        if solo || playerDetached {
            if flyingPlayer == nil, let model = AppModel.current { openFlyingPlayer(model: model) }
        } else {
            closeFlyingPlayer()
        }
        flyingPlayer?.reader.takesKeys = solo
        if solo, let controller = flyingPlayer {
            NSApp.activate(ignoringOtherApps: true)
            controller.reader.makeKey()
        }
        flyingPlayer?.applyTopLevel()
    }

    /// Puts the three modules away, without changing whether the player is detached.
    func closeFlyingPlayer() {
        // The reader is gone: the running request is cancelled and the prepared pictures released
        // (B1). A later launch asks again for its own generation.
        classicHDRelease()
        flyingPlayer?.close()
        flyingPlayer = nil
    }

    /// L or ⌘L, from the main window or from the queue module itself.
    func toggleFlyingQueue() {
        flyingPlayer?.toggleQueue()
    }
}

// MARK: - The panels

/// The queue panel's delegate: it keeps a system resize of the Classic playlist within the
/// composed area cap, and the composed size following the frame while it happens (B2).
@MainActor
final class ClassicQueueResizeGuard: NSObject, NSWindowDelegate {
    weak var controller: FlyingPlayerController?

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        controller?.classicQueueSize(proposed: frameSize) ?? frameSize
    }

    func windowDidResize(_ notification: Notification) {
        controller?.classicQueueLiveResized()
    }
}

/// A borderless panel of the detached player. The queue module may always become key, when it is
/// clicked; the reader only in solo, where it is the only window of the application.
final class FlyingPanel: NSPanel {
    var takesKeys = false

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if takesKeys, event.type == .leftMouseDown { makeKey() }
        super.sendEvent(event)
    }
}

/// A first click still reaches the title bar buttons of the reader, key or not.
final class FlyingHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Corners and edges

/// The modules round their outer corners only: the edges they share are square, with one line.
enum FlyingCorners {
    private static let radius: CGFloat = 10

    static func reader(queue: Visual.FlyingQueue, equaliser: Visual.FlyingEqualiser) -> RectangleCornerRadii {
        let below = queue == .below || equaliser == .docked
        let right = queue == .right
        return RectangleCornerRadii(topLeading: radius,
                                    bottomLeading: below ? 0 : radius,
                                    bottomTrailing: below || right ? 0 : radius,
                                    topTrailing: right ? 0 : radius)
    }

    static func equaliser(docked: Bool, queueBelow: Bool) -> RectangleCornerRadii {
        guard docked else {
            return RectangleCornerRadii(topLeading: radius, bottomLeading: radius,
                                        bottomTrailing: radius, topTrailing: radius)
        }
        // Its top is shared with the reader; its top right stays square.
        return RectangleCornerRadii(topLeading: 0,
                                    bottomLeading: queueBelow ? 0 : radius,
                                    bottomTrailing: queueBelow ? 0 : radius,
                                    topTrailing: 0)
    }

    static func queue(_ place: Visual.FlyingQueue) -> RectangleCornerRadii {
        switch place {
        case .hidden, .free:
            return RectangleCornerRadii(topLeading: radius, bottomLeading: radius,
                                        bottomTrailing: radius, topTrailing: radius)
        case .below:
            return RectangleCornerRadii(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0)
        case .right:
            return RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: radius, topTrailing: radius)
        }
    }
}

private struct FlyingBackdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.075, blue: 0.085)
            Rectangle().fill(.ultraThinMaterial).opacity(0.18)
        }
    }
}

/// The single line on the edge shared with the other module.
private struct FlyingEdge: View {
    let horizontal: Bool

    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.10))
            .frame(width: horizontal ? nil : 1, height: horizontal ? 1 : nil)
            .allowsHitTesting(false)
    }
}

// MARK: - Reader

/// The reader of the detached player: cover, track, scrubber and the compact transport.
struct FlyingPlayerView: View {
    let controller: FlyingPlayerController
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var visual: Visual
    @EnvironmentObject private var booth: Booth
    @State private var sceneMenu = false
    @State private var lyricsMenu = false
    @State private var sleepMenu = false

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            // Alone, the cross and “Open TuneMender” stay live during a blocking job: what they
            // do is not the player's business.
            Group {
                if booth.onAir { onAir } else { trackBody }
            }
            .disabled(controller.isBlocked)
        }
        .frame(width: 470, height: 180)
        .background(FlyingBackdrop())
        .background(ClassicDropBackground(controller: controller))
        .clipShape(shape)
        .overlay(alignment: .bottom) {
            if visual.flyingQueue == .below || visual.flyingEqualiser == .docked { FlyingEdge(horizontal: true) }
        }
        .overlay(alignment: .trailing) {
            if visual.flyingQueue == .right { FlyingEdge(horizontal: false) }
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: FlyingCorners.reader(queue: visual.flyingQueue, equaliser: visual.flyingEqualiser),
                               style: .continuous)
    }

    private var titleBar: some View {
        ZStack {
            Text(L("Player")).textCase(.uppercase)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
                // Beside the cross: the buttons on the right now take the middle of the bar.
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 44)
            HStack(spacing: 2) {
                // The cross never quits: it attaches the player while the window is there, and puts
                // the reader away without showing anything when the window is hidden.
                FlyingTitleButton(icon: "xmark",
                                  help: visual.solo ? L("Close the player") : L("Attach to the window")) {
                    if visual.solo { model.closePlayerAlone() } else { visual.playerDetached = false }
                }
                .disabled(controller.isBlocked && !visual.solo)
                Spacer(minLength: 0)
                // The sleep timer, lit while one runs; what is left of it is read in the window.
                FlyingTitleButton(icon: "moon.zzz", help: L("Sleep timer"),
                                  tint: player.sleep != nil || player.stopsAfterTrack ? .brand : .secondary) {
                    sleepMenu = true
                }
                .popover(isPresented: $sleepMenu, arrowEdge: .bottom) { Group {
                    SleepMenu(shown: $sleepMenu)
                        .environmentObject(player)
                }.focusEffectDisabled() }
                #if DEBUG
                // For screen captures while developing: TUNEMENDER_SHOW=sleep.menu opens the popover.
                .onAppear {
                    if ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"]?.contains("sleep.menu") == true {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sleepMenu = true }
                    }
                }
                #endif
                // The words of the track, in the same panel as in the bar and the large player.
                FlyingTitleButton(icon: "quote.bubble",
                                  help: player.lyrics == nil ? L("No lyrics in this file") : L("Lyrics"),
                                  tint: lyricsMenu ? .brand : .secondary) {
                    lyricsMenu = true
                }
                // Greyed when the track has no words, and during a blocking job, as in the window.
                .disabled(player.lyrics == nil || controller.isBlocked)
                .popover(isPresented: $lyricsMenu, arrowEdge: .bottom) { Group {
                    LyricsPanel()
                        .environmentObject(player)
                        .environmentObject(player.playhead)
                }.focusEffectDisabled() }
                .onChange(of: player.current?.id) { _, _ in if lyricsMenu { lyricsMenu = false } }
                FlyingTitleButton(icon: "paintpalette", help: controller.skinControlsDisabled ? L("A job is running") : L("Skin"),
                                  tint: visual.classicPickerOpen ? .brand : .secondary) {
                    if let picker = controller.skinPicker { picker.close() }
                    else { controller.showSkinPicker() }
                }
                .disabled(controller.skinControlsDisabled)
                // The same menu as the button of the bar: the only way to it once the player floats.
                FlyingTitleButton(icon: "sparkles.tv", help: L("Visualization"), tint: sceneMenu ? .brand : .secondary) { sceneMenu = true }
                    // During a job nothing opens over its card, as from the bar and from the keys.
                    .disabled(model.isBusy || controller.isBlocked)
                    .popover(isPresented: $sceneMenu, arrowEdge: .bottom) { Group {
                        SceneMenu(model: model, visual: visual, player: player, booth: booth, shown: $sceneMenu)
                    }.focusEffectDisabled() }
                FlyingTitleButton(icon: "slider.vertical.3",
                                  help: visual.flyingEqualiser == .hidden ? L("Show the equaliser") : L("Hide the equaliser"),
                                  tint: visual.flyingEqualiser == .hidden ? .secondary : .brand) {
                    controller.toggleEqualiser()
                }
                .disabled(controller.isBlocked)
                FlyingTitleButton(icon: "list.bullet",
                                  help: visual.flyingQueue == .hidden ? L("Expand the queue") : L("Collapse the queue"),
                                  tint: visual.flyingQueue == .hidden ? .secondary : .brand) {
                    controller.toggleQueue()
                }
                .disabled(controller.isBlocked)
                // TuneMender's window, lit while it is open, as the equaliser and the queue are: a
                // click hides it, and while it is hidden brings it back.
                FlyingTitleButton(icon: "macwindow",
                                  help: visual.solo ? L("Open TuneMender") : L("Hide the window of TuneMender"),
                                  tint: visual.solo ? .secondary : .brand) {
                    if visual.solo { model.leaveSolo() } else { model.enterSolo() }
                }
                .disabled(!visual.solo && (!model.canEnterSolo || controller.isBlocked))
                // Attaching is always there as well: with the window hidden, it brings it back first.
                FlyingTitleButton(icon: "arrow.down.to.line", help: L("Attach to the window")) {
                    if visual.solo { model.leaveSolo() }
                    visual.playerDetached = false
                }
                .disabled(controller.isBlocked)
            }
            .padding(.horizontal, 6)
        }
        // Half a point lower: the buttons sit as far from the top as from the cover, which starts a
        // point under the bar.
        .padding(.top, 1)
        .frame(height: 28)
        .background(FlyingWindowDrag(canDrag: { !controller.isBlocked }))
        // The module does not take the keyboard: without this the pointer keeps the shape the window under it gave it.
        .onContinuousHover { phase in if case .active = phase, NSCursor.current != .arrow { NSCursor.arrow.set() } }
    }

    private var trackBody: some View {
        HStack(spacing: 0) {
            cover
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    // The lists are not in the environment of this module: the player hands its own.
                    FavoriteButton(playlists: model.playlists, track: player.current, side: 26)
                    FlyingClock()
                }
                if let warning = soloWarning {
                    // Alone, the notices of the application are read nowhere else: the last one takes
                    // the place of the artist and the album.
                    Text(warning.title).font(.system(size: 12)).foregroundStyle(.orange)
                        .lineLimit(1).truncationMode(.tail)
                        .help([warning.title, warning.message].filter { !$0.isEmpty }.joined(separator: "\n"))
                } else {
                    // The artist and the album have the whole line: the format is read on the cover.
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(subtitle)
                }
                OutlineScrubber(outline: visual.outline ?? Visual.flat, height: 34)
                    .help(L("← and →: 5 seconds back or forward"))
                    .contextMenu { Button(player.loopHelp) { player.markLoop() } }
                    .disabled(player.current == nil)
                HStack(spacing: 2) {
                    Transport(compact: true)
                    Spacer(minLength: 4)
                    PlayerVolume(sliderWidth: 56, buttonSide: 34)
                }
                .disabled(player.current == nil)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 152)
    }

    private var cover: some View {
        let image = player.coverShown(model.thumbnails)
        return Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                CoverPlaceholder()
            }
        }
        .frame(width: 150, height: 150)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            // The format of the file, in a word; the bit rate with it under the pointer.
            if let track = player.current {
                let short = TrackFacts.text(track, rate: player.playingRate, speed: player.shaping.speed, short: true)
                if !short.isEmpty {
                    Text(short)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(6)
                        .frame(maxWidth: 150, alignment: .leading)
                        .help(TrackFacts.text(track, rate: player.playingRate, speed: player.shaping.speed))
                }
            }
        }
        .frame(width: 150, height: 152)
    }

    private var title: String {
        guard let track = player.current else { return L("No track") }
        return track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
    }

    private var subtitle: String {
        guard let track = player.current else { return "" }
        return [track.artist, player.albumName].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// In solo, the last warning is the only thing the application has to say that can be read.
    private var soloWarning: Toast? {
        guard visual.solo else { return nil }
        return model.toasts.last { $0.kind == .warning }
    }

    /// The booth has the sound: the track of the player is not what is heard, and the module says so.
    private var onAir: some View {
        VStack(spacing: 12) {
            Text(L("Mixing — on air")).font(.system(size: 15, weight: .semibold))
            // Alone, a warning is still read over the mixing booth.
            if let warning = soloWarning {
                Text(warning.title).font(.system(size: 12)).foregroundStyle(.orange)
                    .lineLimit(1).truncationMode(.tail)
                    .help([warning.title, warning.message].filter { !$0.isEmpty }.joined(separator: "\n"))
                    .padding(.horizontal, 16)
            }
            Button { booth.decks.forEach { $0.pause() } } label: {
                Label(L("Stop"), systemImage: "stop.fill")
            }
            .buttonStyle(.pill)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(height: 152)
    }
}

private struct FlyingClock: View {
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var playhead: Playhead

    var body: some View {
        Text(Player.clock(playhead.position) + " / " + (player.current?.retro?.isEstimated == true ? "~" : "") + Player.clock(playhead.duration))
            .help(player.current?.retro?.durationHelp ?? "")
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1).fixedSize()
    }
}

// MARK: - Queue module

/// The queue of the detached player: the rows of the column, made compact, and the same gestures.
struct FlyingQueueView: View {
    let controller: FlyingPlayerController
    @ObservedObject var keyboard: QueueKeyboard
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var visual: Visual

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            rule
            GeometryReader { box in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(player.lineup.ids.enumerated()), id: \.element) { index, id in
                                row(index: index, id: id).id(id)
                            }
                            ZStack {
                                Color.clear
                                if player.queue.isEmpty {
                                    EmptyState(symbol: "music.note.list", title: L("Nothing to listen to"),
                                               message: L("Drag tracks or albums here, or double-click a track."))
                                }
                            }
                            .frame(minHeight: max(30, box.size.height - CGFloat(player.queue.count) * 30))
                            .contentShape(Rectangle())
                            .overlay(alignment: .top) { insertionLine(.end) }
                            .onDrop(of: [.text], delegate: drop(at: .end))
                        }
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: keyboard.selection.cursor) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            rule
            footer
        }
        .background(FlyingBackdrop())
        .clipShape(shape)
        .overlay {
            if keyboard.focused {
                shape.strokeBorder(Color.brand.opacity(0.35), lineWidth: 1)
                    .padding(2).allowsHitTesting(false)
            }
        }
        .onChange(of: player.lineup.ids, initial: true) { old, ids in keyboard.reconcile(old: old, ids: ids) }
        .disabled(controller.isBlocked)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: FlyingCorners.queue(visual.flyingQueue), style: .continuous)
    }

    private var titleBar: some View {
        ZStack {
            Text(L("Listening queue")).textCase(.uppercase)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
            HStack(spacing: 2) {
                FlyingTitleButton(icon: "xmark", help: L("Collapse the queue")) { controller.hideQueue() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 28)
        .background(FlyingModuleDrag(canDrag: { !controller.isBlocked },
                                     began: { controller.queueDragBegan() },
                                     dragged: { controller.queueDragged() },
                                     ended: { controller.queueDragEnded() }))
        // After the drag view, as on the reader: put before it, the hover kept the mouse from reaching it.
        .onContinuousHover { phase in if case .active = phase, NSCursor.current != .arrow { NSCursor.arrow.set() } }
    }

    private var rule: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
    }

    private func row(index: Int, id: UUID) -> some View {
        let track = player.queue[index]
        return QueueRow(
            playlists: model.playlists,
            track: track, index: index, current: id == player.lineup.currentID, isPlaying: player.isPlaying,
            image: nil,
            selected: keyboard.selection.ids.contains(id),
            insertion: keyboard.target == .before(id),
            select: {
                keyboard.focused = true
                keyboard.selection.choose(id, in: player.lineup.ids, modifiers: NSEvent.modifierFlags)
            },
            activate: { player.jump(to: index) },
            remove: { player.remove(at: index, byHand: true) },
            drag: {
                library.dragging = []
                model.draggingAlbums = []
                let ids = keyboard.selection.ids.contains(id) ? player.lineup.ids.filter(keyboard.selection.ids.contains) : [id]
                return NSItemProvider(object: ("occurrences:" + ids.map(\.uuidString).joined(separator: "\n")) as NSString)
            },
            drop: drop(at: .before(id)),
            compact: true)
    }

    @ViewBuilder private func insertionLine(_ place: QueueDrop.Place) -> some View {
        if keyboard.target == place { Rectangle().fill(Color.brand).frame(height: 2).allowsHitTesting(false) }
    }

    private func drop(at place: QueueDrop.Place) -> QueueDrop {
        QueueDrop(place: place, marker: $keyboard.target, ids: player.lineup.ids, middle: 15) { payloads, place in
            // Checked again when the drag is delivered: a job may have started meanwhile.
            guard !(model.isBusy && model.progress?.keepsPlaying != true) else { return }
            PlayerBrowser.receive(payloads, at: place, into: player, model: model)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    count
                    Spacer(minLength: 8)
                    QueueShuffleButton(labels: true, compact: true)
                    saveButton
                }
                HStack(spacing: 10) {
                    count
                    Spacer(minLength: 8)
                    QueueShuffleButton(labels: false, compact: true)
                    saveIconButton
                }
            }
        }
        .controlSize(.regular)
        .padding(8)
    }

    private var count: some View {
        Text(counted(player.queue.count, "track", "tracks"))
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    }

    /// Looked at again as the button is pressed: a sheet may have come since the view was drawn.
    private func save() {
        // In solo there is no window to ask the name of the playlist in.
        guard !model.isBusy, model.confirmation == nil, !controller.mainHasSheet, !visual.solo else { return }
        model.playlists.saveQueue(player.queue)
    }

    private var saveButton: some View {
        Button(L("Save as playlist…")) { save() }
            // Nothing is asked over a question the main window is still waiting on, nor in solo.
            .disabled(player.queue.isEmpty || model.isBusy || model.confirmation != nil || visual.mainHasSheet || visual.solo)
    }

    private var saveIconButton: some View {
        Button { save() } label: { Image(systemName: "music.note.list") }
            .help(L("Save as playlist…")).accessibilityLabel(L("Save as playlist…"))
            // Nothing is asked over a question the main window is still waiting on, nor in solo.
            .disabled(player.queue.isEmpty || model.isBusy || model.confirmation != nil || visual.mainHasSheet || visual.solo)
    }
}

// MARK: - Equaliser module

/// The equaliser of the detached player: the panel of the window, in a module of its own.
struct FlyingEqualiserView: View {
    let controller: FlyingPlayerController
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var visual: Visual

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            EqualiserPanel(player: player, graphHeight: 150, showsNote: false, showsTabs: false)
                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 12)
            Spacer(minLength: 0)
        }
        .frame(width: FlyingPlayerController.nativeEqualiserSize.width,
               height: FlyingPlayerController.nativeEqualiserSize.height)
        .background(FlyingBackdrop())
        .clipShape(shape)
        .overlay(alignment: .bottom) {
            if visual.flyingEqualiser == .docked, visual.flyingQueue == .below { FlyingEdge(horizontal: true) }
        }
        .disabled(model.blocksPlayback)
        .focusEffectDisabled()
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: FlyingCorners.equaliser(docked: visual.flyingEqualiser == .docked,
                                                                    queueBelow: visual.flyingQueue == .below),
                               style: .continuous)
    }

    /// The two sides of the panel are its title: the bar is dragged by the room around them.
    private var titleBar: some View {
        ZStack {
            EqualiserTabs()
            HStack(spacing: 2) {
                FlyingTitleButton(icon: "xmark", help: L("Hide the equaliser")) { controller.hideEqualiser() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 44)
        .background(FlyingModuleDrag(canDrag: { !controller.isBlocked },
                                     began: { controller.equaliserDragBegan() },
                                     dragged: { controller.equaliserDragged() },
                                     ended: { controller.equaliserDragEnded() }))
        // After the drag view, as on the reader: put before it, the hover kept the mouse from reaching it.
        .onContinuousHover { phase in if case .active = phase, NSCursor.current != .arrow { NSCursor.arrow.set() } }
    }
}

// MARK: - Title bars

private struct FlyingTitleButton: View {
    let icon: String
    let help: String
    /// The width of the button; the same for every title bar button.
    var side: CGFloat = 28
    var tint: Color = .secondary
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                // Under the pointer a grey button comes forward; a lit one keeps its colour.
                .foregroundStyle(over && enabled && tint == .secondary ? Color.primary : tint.opacity(enabled ? 1 : 0.3))
                .frame(width: side, height: 24)
                .background { if over, enabled { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.12)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The title bar of the reader moves the window; nothing else does.
private struct FlyingWindowDrag: NSViewRepresentable {
    let canDrag: () -> Bool

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.canDrag = canDrag
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.canDrag = canDrag
    }

    final class DragView: NSView {
        var canDrag: () -> Bool = { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard canDrag(), let target = window else { return }
            target.performDrag(with: event)
        }
    }
}

/// The title bar of a module follows the mouse itself, so that the magnet can act during the drag.
private struct FlyingModuleDrag: NSViewRepresentable {
    let canDrag: () -> Bool
    let began: () -> Void
    let dragged: () -> Void
    let ended: () -> Void

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.canDrag = canDrag
        view.began = began
        view.dragged = dragged
        view.ended = ended
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.canDrag = canDrag
        view.began = began
        view.dragged = dragged
        view.ended = ended
    }

    final class DragView: NSView {
        var canDrag: () -> Bool = { true }
        var began: () -> Void = {}
        var dragged: () -> Void = {}
        var ended: () -> Void = {}

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard canDrag() else { return }
            began()
        }

        override func mouseDragged(with event: NSEvent) {
            guard canDrag() else { return }
            dragged()
        }

        override func mouseUp(with event: NSEvent) {
            ended()
        }
    }
}
