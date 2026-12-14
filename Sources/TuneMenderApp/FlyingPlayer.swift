import SwiftUI
import AppKit
import TuneMenderCore

// MARK: - The detached player

/// Three borderless panels. Both modules follow the reader as child windows even
/// when one is attached to an edge of the other.
@MainActor
final class FlyingPlayerController {
    unowned let visual: Visual
    unowned let model: AppModel
    private var player: Player { model.player }
    private var library: LibraryStore { model.library }
    private var booth: Booth { model.booth }

    lazy var modules = FlyingModules(self)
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
        guard visual.loadedClassic != nil else { return nativeQueueSize }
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
        static let nativeSize = "flyingNativeQueueSize"
        static let equaliser = "flyingEqualiserFrame"
    }

    /// The state of a module being dragged by its title bar.
    private struct ModuleDrag {
        let module: DockWindow
        var startMouse = NSPoint.zero
        var startFrame = NSRect.zero
        var docked = false
        /// The magnet works again only once the module has left the zone where it was stuck.
        var armed = true
        // While crossing a magnet, the pointer can still be up to 40 pt from alignment.
        // Finishing that approach is not a new take-off. Keep the original free trajectory.
        var alignedMouse: NSPoint?

        func takesOff(at mouse: NSPoint) -> Bool {
            let aligned = alignedMouse ?? startMouse
            func travel(_ value: CGFloat, from start: CGFloat, towards end: CGFloat) -> CGFloat {
                value - min(max(start, end), max(min(start, end), value))
            }
            let dx = travel(mouse.x, from: startMouse.x, towards: aligned.x)
            let dy = travel(mouse.y, from: startMouse.y, towards: aligned.y)
            return dx * dx + dy * dy >= 14 * 14
        }
    }

    private var observers: [NSObjectProtocol] = []
    /// The main window has its own observers: in solo it is hidden, not closed, and the reader
    /// must not go away with it.
    private var mainObservers: [NSObjectProtocol] = []
    private weak var watchedMain: NSWindow?
    private var queueObservers: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    private var drag: ModuleDrag?
    private var nativeQueueSize = NSSize(width: 470, height: 270)
    private var sizing: DockSizing {
        DockSizing(reader: readerSize, equaliser: equaliserSize, queue: queueSize, nativeQueue: visual.loadedClassic == nil)
    }

    /// Where the queue was when it was last shown: kept apart from whether it shows, and from one launch to the next.
    private var lastVisiblePlace: Visual.FlyingQueue = Visual.FlyingQueue(rawValue: UserDefaults.standard.string(forKey: "flyingQueueLast") ?? "") ?? .docked {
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
        updateWindows()
        modules.restore()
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

    func configure(_ window: FlyingPanel, identifier: String, takesKeys: Bool) {
        launchTrace("module \(identifier)")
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
        layoutGroup()
    }

    /// The Classic equaliser's form changed (the strip): the module takes its other picture and
    /// its other size, the reader and the queue staying as they are.
    func equaliserPresentationChanged() {
        setClassicContent(equaliser, equaliserContent(classicPresentation(fresh: false)),
                          stats: classicStats.equaliser)
        equaliser.minSize = equaliserSize
        equaliser.maxSize = equaliserSize
        layoutGroup()
    }

    /// The Classic playlist's form changed (the strip): the queue takes its other picture and
    /// size, the reader and the equaliser staying as they are.
    func playlistPresentationChanged() {
        setClassicContent(queue, queueContent(classicPresentation(fresh: false)), stats: classicStats.queue)
        layoutGroup()
    }

    private var noticePanel: NSPanel?

    func syncNotice() {
        guard !closing, visual.solo, visual.loadedClassic != nil,
              let text = model.toasts.last(where: { $0.keepsSolo })?.title else {
            if let panel = noticePanel {
                reader.removeChildWindow(panel)
                panel.orderOut(nil)
                noticePanel = nil
            }
            return
        }
        let panel = noticePanel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
        // A service can deliver a notice while the Finder stays in front.
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = reader.collectionBehavior
        panel.appearance = reader.appearance
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = reader.level
        let width = min(max(reader.frame.width, 240), 420)
        let view = NSHostingView(rootView: Text(verbatim: text).font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(10).frame(width: width).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9)))
        panel.contentView = view
        let height = view.fittingSize.height
        let area = (reader.screen ?? NSScreen.main)?.visibleFrame ?? reader.frame
        let below = reader.frame.minY - height - 4
        let y = below >= area.minY ? below : reader.frame.maxY + 4
        let x = min(max(reader.frame.midX - width / 2, area.minX), area.maxX - width)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        if noticePanel == nil {
            noticePanel = panel
            reader.addChildWindow(panel, ordered: .above)
        }
    }

    var reportPanel: NSPanel?

    func applyTopLevel() {
        let level: NSWindow.Level = visual.flyingOnTop ? .floating : .normal
        reader.level = level
        queue.level = level
        equaliser.level = level
        skinPicker?.level = level
        reportPanel?.level = level
        noticePanel?.level = level
        modules.setLevel(level)
    }

    func close() {
        guard !closing else { return }
        closing = true
        modules.close()
        syncNotice()
        reportPanel?.close()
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
        detach(queue)
        detach(equaliser)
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

    // MARK: Chosen places

    enum Place {
        case hidden, free, dock(Dock)
    }

    func toggleQueue() {
        if visual.flyingQueue == .hidden { showQueue() } else { hideQueue() }
    }

    func toggleEqualiser() {
        if visual.flyingEqualiser == .hidden { showEqualiser() } else { hideEqualiser() }
    }

    func showQueue() {
        guard visual.flyingQueue == .hidden else { return }
        placeQueue(lastVisiblePlace == .free ? .free : .dock(visual.queueDock))
    }

    func showEqualiser() {
        guard visual.flyingEqualiser == .hidden else { return }
        placeEqualiser(lastVisibleEqualiserPlace == .free ? .free : .dock(visual.equaliserDock))
    }

    func hideQueue() { placeQueue(.hidden) }
    func hideEqualiser() { placeEqualiser(.hidden) }

    func placeQueue(_ target: Place) { place(.queue, at: target) }
    func placeEqualiser(_ target: Place) { place(.equaliser, at: target) }

    private func place(_ module: DockWindow, at place: Place) {
        let old = module == .queue ? visual.flyingQueue : visual.flyingEqualiser
        let docks = visual.chosenDocks
        switch place {
        case .hidden:
            guard old != .hidden else { return }
            if drag?.module == module { drag = nil }
            if module == .queue { lastVisiblePlace = old }
            else { lastVisibleEqualiserPlace = old }
            saveFrames()
            choose(FlyingDock.leaving(module, in: docks), module: module, state: .hidden)
        case .free:
            choose(FlyingDock.leaving(module, in: docks), module: module, state: .free)
        case .dock(let target):
            choose(FlyingDock.docking(module, at: target, in: docks), module: module, state: .docked)
        }
        updateWindows()
    }

    private func choose(_ docks: FlyingDock.Docks, module: DockWindow, state: Visual.FlyingQueue) {
        assert(FlyingDock.order(docks) != nil && Set(docks.values).count == docks.count)
        if let dock = docks[.queue], visual.queueDock != dock { visual.queueDock = dock }
        if let dock = docks[.equaliser], visual.equaliserDock != dock { visual.equaliserDock = dock }
        if module == .queue { visual.flyingQueue = state }
        else { visual.flyingEqualiser = state }
        assert(visual.chosenDocks == docks)
    }

    func resetLayout() {
        var free = Set<DockWindow>()
        if visual.flyingEqualiser == .free { free.insert(.equaliser) }
        if visual.flyingQueue == .free { free.insert(.queue) }
        let docks = FlyingDock.reset(visual.chosenDocks, free: free)
        if let dock = docks[.queue] { visual.queueDock = dock; visual.flyingQueue = .docked }
        if let dock = docks[.equaliser] { visual.equaliserDock = dock; visual.flyingEqualiser = .docked }
        reader.setFrame(defaultReaderFrame(), display: true)
        updateWindows()
        saveFrames()
    }

    private func detach(_ window: NSWindow) {
        if window.parent === reader { reader.removeChildWindow(window) }
    }

    private func hide(_ window: NSWindow) {
        detach(window)
        if window.isKeyWindow {
            if visual.solo { reader.makeKey() } else { mainWindow?.makeKey() }
        }
        window.orderOut(nil)
    }

    private func updateWindows() {
        if visual.flyingQueue == .hidden {
            hide(queue)
            keyboard.focused = false
            keyboard.acceptsKeys = false
            stopQueueObservers()
            keyboard.stopMouseMonitor()
        } else if !queue.isVisible {
            queue.orderFrontRegardless()
            keyboard.acceptsKeys = true
            startQueueObservers()
            keyboard.startMouseMonitor()
        }
        if visual.flyingEqualiser == .hidden { hide(equaliser) }
        else if !equaliser.isVisible { equaliser.orderFrontRegardless() }
        layoutGroup()
    }

    private func sizeLimits(for dock: Dock?, width: CGFloat) {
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
        if dock?.side.sharesWidth == true {
            queue.minSize = NSSize(width: width, height: 120)
            queue.maxSize = NSSize(width: width, height: 10000)
        } else {
            queue.minSize = NSSize(width: 260, height: dock == nil ? 120 : 180)
            queue.maxSize = NSSize(width: 10000, height: 10000)
        }
    }

    // MARK: Dragging either module by its title bar

    func queueDragBegan(at mouse: NSPoint = NSEvent.mouseLocation) { begin(.queue, at: mouse) }
    func queueDragged(to mouse: NSPoint = NSEvent.mouseLocation) { move(.queue, to: mouse) }
    func queueDragEnded() { end(.queue) }
    func equaliserDragBegan(at mouse: NSPoint = NSEvent.mouseLocation) { begin(.equaliser, at: mouse) }
    func equaliserDragged(to mouse: NSPoint = NSEvent.mouseLocation) { move(.equaliser, to: mouse) }
    func equaliserDragEnded() { end(.equaliser) }

    private func begin(_ module: DockWindow, at mouse: NSPoint) {
        let place = module == .queue ? visual.flyingQueue : visual.flyingEqualiser
        guard !isBlocked, place != .hidden else { return }
        let window = module == .queue ? queue : equaliser
        let docked = visual.effectiveDocks[module] != nil
        drag = ModuleDrag(module: module, startMouse: mouse, startFrame: window.frame, docked: docked, armed: !docked)
    }

    private func move(_ module: DockWindow, to mouse: NSPoint) {
        guard var gesture = drag, gesture.module == module, !isBlocked else { return }
        let dx = mouse.x - gesture.startMouse.x
        let dy = mouse.y - gesture.startMouse.y
        let window = module == .queue ? queue : equaliser
        let proposed = gesture.startFrame.offsetBy(dx: dx, dy: dy)
        if gesture.docked {
            guard gesture.takesOff(at: mouse) else { return }
            place(module, at: .free)
            // Preserve the top-left at take-off even if the native queue regains its own size.
            window.setFrameTopLeftPoint(NSPoint(x: proposed.minX, y: proposed.maxY))
            drag = ModuleDrag(module: module, startMouse: mouse, startFrame: window.frame, docked: false, armed: false)
            return
        }

        // Test what is on screen, then apply the arrival to the choices, never to the fallback.
        var seen = sizing
        if visual.effectiveDocks[.queue] != nil { seen.queue = queue.frame.size }
        let target = FlyingDock.magnet(moving: module, proposed: proposed, reader: reader.frame,
                                       sizing: seen, docks: visual.effectiveDocks)
        if let target, gesture.armed {
            let anchor = target.dock.to == .reader ? reader : target.dock.to == .queue ? queue : equaliser
            let ideal = FlyingDock.frame(size: proposed.size, side: target.dock.side, anchor: anchor.frame)
            let aligned = NSPoint(x: mouse.x + ideal.minX - proposed.minX, y: mouse.y + ideal.maxY - proposed.maxY)
            place(module, at: .dock(target.dock))
            // The chosen arrival survives the end of the gesture even when the screen
            // immediately forces this module to float. A fresh drag starts from what is visible.
            drag = ModuleDrag(module: module, startMouse: mouse, startFrame: proposed,
                              docked: true, armed: false, alignedMouse: aligned)
            return
        }
        if target == nil { gesture.armed = true }
        if visual.chosenDocks[module] != nil {
            // A temporarily floating module has now deliberately been dragged free.
            place(module, at: .free)
        }
        window.setFrameTopLeftPoint(NSPoint(x: proposed.minX, y: proposed.maxY))
        drag = gesture
    }

    private func end(_ module: DockWindow) {
        guard drag?.module == module else { return }
        drag = nil
        layoutGroup()
        saveFrames()
    }

    // MARK: The reader, and the places

    /// The reader is moved by its drawn title bar: once the drag is over, the equaliser then the
    /// queue keep their edge.
    private func readerMoved() {
        layoutGroup()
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
        // A constrained width or a temporary height cut is not a user resize.
        let dock = visual.effectiveDocks[.queue]
        if dock?.side.sharesWidth != true, queue.frame.width != displayedQueueSize?.width {
            nativeQueueSize.width = queue.frame.width
        }
        if queue.frame.height != displayedQueueSize?.height { nativeQueueSize.height = queue.frame.height }
        UserDefaults.standard.set(NSStringFromSize(nativeQueueSize), forKey: Defaults.nativeSize)
        layoutGroup()
        saveFrames()
    }

    /// The corner changed the kept steps. Recompute the whole chain before redrawing.
    func playlistResized() {
        guard visual.loadedClassic != nil else { return }
        layoutGroup()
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
        layoutGroup()
        saveFrames()
    }

    private var readerGroup: NSRect {
        var bounds = reader.frame
        if visual.effectiveDocks[.equaliser] != nil { bounds = bounds.union(equaliser.frame) }
        if visual.effectiveDocks[.queue] != nil { bounds = bounds.union(queue.frame) }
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

    #if DEBUG
    var debugVisibleFrame: CGRect? { didSet { screensChanged() } }
    #endif

    /// A single pass for every presentation, resize and screen change. The group is moved
    /// as a unit. The effective docks and any temporary size limits are never persisted.
    private func layoutGroup() {
        guard !closing, let screen = reader.screen ?? NSScreen.main else { return }
        var area = screen.visibleFrame
        #if DEBUG
        if let debugVisibleFrame { area = debugVisibleFrame }
        #endif
        var sizes = sizing
        var pinReader = false
        let result = FlyingDock.effective(visual.chosenDocks, reader: reader.frame, sizing: sizes,
                                          area: area, pinReader: &pinReader)
        if let height = result.queueHeight { sizes.queue.height = height }
        guard let frames = FlyingDock.layout(reader: reader.frame, sizing: sizes, docks: result.docks) else { return }
        if visual.effectiveDocks != result.docks { visual.effectiveDocks = result.docks }
        if frames[.queue] == nil { detach(queue) }
        if frames[.equaliser] == nil { detach(equaliser) }

        let bounds = frames.values.reduce(reader.frame) { $0.union($1) }
        let dx: CGFloat, dy: CGFloat
        if pinReader {
            dx = area.minX - reader.frame.minX
            dy = area.maxY - reader.frame.maxY
        } else {
            dx = max(area.minX - bounds.minX, min(0, area.maxX - bounds.maxX))
            dy = max(area.minY - bounds.minY, min(0, area.maxY - bounds.maxY))
        }
        let oldOrigin = reader.frame.origin
        if dx != 0 || dy != 0 { reader.setFrameOrigin(CGPoint(x: oldOrigin.x + dx, y: oldOrigin.y + dy)) }
        let offset = CGPoint(x: reader.frame.minX - oldOrigin.x, y: reader.frame.minY - oldOrigin.y)
        sizeLimits(for: result.docks[.queue], width: frames[.queue]?.width ?? sizes.queue.width)
        for module in [DockWindow.queue, .equaliser] {
            let window = module == .queue ? queue : equaliser
            let place = module == .queue ? visual.flyingQueue : visual.flyingEqualiser
            guard place != .hidden else { continue }
            if let frame = frames[module] {
                let target = frame.offsetBy(dx: offset.x, dy: offset.y)
                if window.frame != target { window.setFrame(target, display: true) }
                if window.parent !== reader { reader.addChildWindow(window, ordered: .above) }
            } else {
                let size = sizes.size(of: module, dock: nil, anchorSize: .zero)
                var frame = NSRect(origin: NSPoint(x: window.frame.minX, y: window.frame.maxY - size.height), size: size)
                if drag?.module != module {
                    let visible = result.floating.contains(module) ? area : (window.screen ?? screen).visibleFrame
                    if sizes.nativeQueue && module == .queue {
                        frame.size.width = min(frame.width, max(260, visible.width))
                        frame.size.height = min(frame.height, max(120, visible.height))
                    }
                    // A Classic window can be larger than the screen. Keep its title in reach
                    // without changing the step count or the bitmap's dimensions.
                    frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
                    frame.origin.y = min(visible.maxY - frame.height, max(frame.minY, visible.minY))
                    if pinReader && result.floating.contains(module) {
                        let group = bounds.offsetBy(dx: offset.x, dy: offset.y)
                        frame = FlyingDock.clearing(frame, of: group, in: visible)
                    }
                }
                if frame != window.frame { window.setFrame(frame, display: true) }
            }
        }
        if sizes.nativeQueue { displayedQueueSize = queue.frame.size }
        modules.layout()
        syncNotice()
    }

    private var displayedQueueSize: CGSize?

    // MARK: Frames

    private func restoreFrames() {
        var readerFrame = Self.frame(forKey: Defaults.reader) ?? defaultReaderFrame()
        readerFrame.size = readerSize
        reader.setFrame(readerFrame, display: false)
        var equaliserFrame = Self.frame(forKey: Defaults.equaliser) ?? defaultEqualiserFrame()
        equaliserFrame.size = equaliserSize
        equaliser.setFrame(equaliserFrame, display: false)
        let saved = Self.frame(forKey: Defaults.queue)
        if let text = UserDefaults.standard.string(forKey: Defaults.nativeSize) {
            let size = NSSizeFromString(text)
            if size.width >= 260 && size.height >= 120 { nativeQueueSize = size }
        } else if let saved {
            nativeQueueSize = saved.size
        } else if visual.flyingQueue == .free || !visual.queueDock.side.sharesWidth {
            nativeQueueSize = NSSize(width: 340, height: visual.flyingQueue == .free ? 270 : 180)
        }
        // Keep the user's own size separate from both the free frame and the Classic steps.
        UserDefaults.standard.set(NSStringFromSize(nativeQueueSize), forKey: Defaults.nativeSize)
        var frame = saved ?? NSRect(x: reader.frame.minX + 40, y: reader.frame.minY - queueSize.height - 40,
                                    width: queueSize.width, height: queueSize.height)
        let top = frame.maxY
        frame.size = queueSize
        frame.origin.y = top - frame.height
        queue.setFrame(frame, display: false)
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
        guard visual.flyingQueue == .free else { return }
        UserDefaults.standard.set(NSStringFromRect(queue.frame), forKey: Defaults.queue)
    }

    private func saveEqualiserFrame() {
        guard visual.flyingEqualiser == .free else { return }
        UserDefaults.standard.set(NSStringFromRect(equaliser.frame), forKey: Defaults.equaliser)
    }

    // MARK: Watching

    private func watchWindows() {
        observe(NSApplication.didChangeScreenParametersNotification, object: nil) { [weak self] in self?.screensChanged() }
        observe(NSWindow.didChangeScreenNotification, object: reader) { [weak self] in self?.screensChanged() }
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

private final class OnTopMenuItem: NSMenuItem {
    weak var visual: Visual?
    @MainActor @objc func toggleLevel() { visual?.flyingOnTop.toggle() }
}

extension Visual {
    func onTopItem() -> NSMenuItem {
        let item = OnTopMenuItem(title: L("Keep above other windows"), action: #selector(OnTopMenuItem.toggleLevel), keyEquivalent: "")
        item.visual = self
        item.target = item
        item.state = flyingOnTop ? .on : .off
        return item
    }

    /// The detached player is up: its reader, its queue and its equaliser are made, with the state remembered.
    func openFlyingPlayer(model: AppModel) {
        guard flyingPlayer == nil else { flyingPlayer?.applyTopLevel(); return }
        flyingPlayer = FlyingPlayerController(visual: self, model: model)
    }

    /// The floating player follows the two reasons to have it: detached, or alone. In solo its
    /// reader takes the keyboard; out of it, the keys go back to the window.
    func syncFlyingPlayer() {
        guard let current = AppModel.current, current.launch != .undecided else { return }
        if solo || playerDetached {
            if flyingPlayer == nil { openFlyingPlayer(model: current) }
        } else {
            closeFlyingPlayer()
        }
        flyingPlayer?.reader.takesKeys = solo
        if solo, let controller = flyingPlayer {
            NSApp.activate(ignoringOtherApps: true)
            controller.reader.makeKey()
        }
        flyingPlayer?.applyTopLevel()
        flyingPlayer?.syncNotice()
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
private func flyingShape(_ edges: Set<DockSide>) -> UnevenRoundedRectangle {
    func radius(_ a: DockSide, _ b: DockSide) -> CGFloat {
        edges.contains(a) || edges.contains(b) ? 0 : 10
    }
    let corners = RectangleCornerRadii(topLeading: radius(.above, .left),
                                       bottomLeading: radius(.below, .left),
                                       bottomTrailing: radius(.below, .right),
                                       topTrailing: radius(.above, .right))
    return UnevenRoundedRectangle(cornerRadii: corners, style: .continuous)
}

/// Only the anchor draws a divider. Its neighbour already has square corners.
private struct FlyingDividers: ViewModifier {
    let anchor: DockWindow
    let docks: FlyingDock.Docks

    func body(content: Content) -> some View {
        let edges = Set(docks.values.filter { $0.to == anchor }.map(\.side))
        content
            .overlay(alignment: .top) { if edges.contains(.above) { FlyingEdge(horizontal: true) } }
            .overlay(alignment: .bottom) { if edges.contains(.below) { FlyingEdge(horizontal: true) } }
            .overlay(alignment: .leading) { if edges.contains(.left) { FlyingEdge(horizontal: false) } }
            .overlay(alignment: .trailing) { if edges.contains(.right) { FlyingEdge(horizontal: false) } }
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
        .modifier(FlyingDividers(anchor: .reader, docks: visual.effectiveDocks))
    }

    private var shape: UnevenRoundedRectangle { flyingShape(visual.sharedEdges[.reader] ?? []) }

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
                .disabled(player.current == nil || controller.isBlocked)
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
        .background(FlyingWindowDrag(visual: visual, canDrag: { !controller.isBlocked }))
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
                    Text(warning.title).font(.system(size: 12)).foregroundStyle(warning.kind == .warning ? Color.orange : Color.primary)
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
        return model.toasts.last { $0.kind == .warning || $0.keepsSolo }
    }

    /// The booth has the sound: the track of the player is not what is heard, and the module says so.
    private var onAir: some View {
        VStack(spacing: 12) {
            Text(L("Mixing — on air")).font(.system(size: 15, weight: .semibold))
            // Alone, a warning is still read over the mixing booth.
            if let warning = soloWarning {
                Text(warning.title).font(.system(size: 12)).foregroundStyle(warning.kind == .warning ? Color.orange : Color.primary)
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
        .modifier(FlyingDividers(anchor: .queue, docks: visual.effectiveDocks))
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
        flyingShape(visual.sharedEdges[.queue] ?? [])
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
            bookmark: {
                let selected = keyboard.selection.ids
                Bookmarks.shared.add(selected.contains(id) ? zip(player.lineup.ids, player.queue).compactMap { selected.contains($0.0) ? $0.1 : nil } : [track])
            },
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
        .modifier(FlyingDividers(anchor: .equaliser, docks: visual.effectiveDocks))
        .disabled(model.blocksPlayback)
        .focusEffectDisabled()
    }

    private var shape: UnevenRoundedRectangle { flyingShape(visual.sharedEdges[.equaliser] ?? []) }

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
    let visual: Visual
    let canDrag: () -> Bool

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.visual = visual
        view.canDrag = canDrag
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.canDrag = canDrag
    }

    final class DragView: NSView {
        var canDrag: () -> Bool = { true }

        weak var visual: Visual?

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let visual else { return nil }
            let menu = NSMenu()
            menu.addItem(visual.onTopItem())
            return menu
        }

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
