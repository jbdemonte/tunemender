import SwiftUI
import AppKit
import TuneMenderCore

// MARK: - The detached player

/// The player and its listening queue in two floating modules: the reader above, the queue below,
/// at its right, or free. Both are borderless panels whose title bar is the only place that moves
/// them. A module of the queue sticks to the reader with a magnet and becomes its child window.
@MainActor
final class FlyingPlayerController {
    unowned let visual: Visual
    unowned let model: AppModel
    private var player: Player { model.player }
    private var library: LibraryStore { model.library }
    private var booth: Booth { model.booth }

    let reader: FlyingPanel
    let queue: FlyingPanel
    let keyboard = QueueKeyboard()

    private enum Defaults {
        static let reader = "flyingPlayerFrame"
        static let queue = "flyingQueueFrame"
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
    private var draggingQueue = false
    private var dragStartMouse = NSPoint.zero
    private var dragStartFrame = NSRect.zero
    private var dragDocked = false
    /// The magnet works again only once the queue has left the zone where it was stuck.
    private var magnetArmed = true
    /// Where the queue was when it was last shown: kept apart from whether it shows, and from one launch to the next.
    private var lastVisiblePlace: Visual.FlyingQueue = Visual.FlyingQueue(rawValue: UserDefaults.standard.string(forKey: "flyingQueueLast") ?? "") ?? .below {
        didSet { UserDefaults.standard.set(lastVisiblePlace.rawValue, forKey: "flyingQueueLast") }
    }
    private var closing = false

    /// A job that writes or deletes blocks everything, the flying modules and their keys included.
    var isBlocked: Bool { model.isBusy && model.progress?.keepsPlaying != true }

    init(visual: Visual, model: AppModel) {
        self.visual = visual
        self.model = model
        reader = FlyingPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 180),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        queue = FlyingPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 270),
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        configure(reader, identifier: "flying-reader", takesKeys: false)
        configure(queue, identifier: "flying-queue", takesKeys: true)
        reader.minSize = NSSize(width: 470, height: 180)
        reader.maxSize = reader.minSize
        restoreFrames()
        installContent()
        watchWindows()
        watchKeys()
        applyTopLevel()
        reader.orderFrontRegardless()
        applyQueueState(resize: true)
        keepGroupOnScreen()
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
        let readerHost = FlyingHostingView(rootView: readerRoot)
        readerHost.autoresizingMask = [.width, .height]
        reader.contentView = readerHost
        let queueHost = FlyingHostingView(rootView: queueRoot)
        queueHost.autoresizingMask = [.width, .height]
        queue.contentView = queueHost
    }

    func applyTopLevel() {
        let level: NSWindow.Level = visual.flyingOnTop ? .floating : .normal
        reader.level = level
        queue.level = level
    }

    func close() {
        guard !closing else { return }
        closing = true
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
        saveFrames()
        queue.orderOut(nil)
        reader.orderOut(nil)
        queue.contentView = nil
        reader.contentView = nil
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
            var frame = queue.frame
            frame.size.width = max(frame.width, 260)
            frame.size.height = max(frame.height, 120)
            queue.setFrame(frame, display: true)
            keepWindowOnScreen(queue)
        }
    }

    private func showQueueWindow() {
        queue.orderFrontRegardless()
        keyboard.acceptsKeys = true
        startQueueObservers()
        keyboard.startMouseMonitor()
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
        switch place {
        case .below:
            queue.minSize = NSSize(width: 470, height: 120)
            queue.maxSize = NSSize(width: 470, height: 10000)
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
            frame.size.width = 470
            if resize { frame.size.height = max(120, frame.height) }
            frame.origin.x = reader.frame.minX
            frame.origin.y = reader.frame.minY - frame.height
        case .right:
            if resize {
                frame.size.width = max(260, frame.width)
                frame.size.height = max(180, frame.height)
            }
            frame.origin.x = reader.frame.maxX
            frame.origin.y = reader.frame.maxY - frame.height
        case .hidden, .free:
            return
        }
        queue.setFrame(frame, display: true)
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
        draggingQueue = true
        dragStartMouse = NSEvent.mouseLocation
        dragStartFrame = queue.frame
        dragDocked = dockedPlace != nil && queueIsChild
        magnetArmed = !dragDocked
    }

    func queueDragged() {
        guard draggingQueue, !isBlocked else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - dragStartMouse.x
        let dy = mouse.y - dragStartMouse.y
        if dragDocked {
            // Stuck, the queue takes 14 points of take-off before it lets go.
            guard dx * dx + dy * dy >= 14 * 14 else { return }
            detachQueue()
            if visual.flyingQueue != .free { visual.flyingQueue = .free }
            // Free, it is resized both ways at once.
            sizeLimits(for: .free)
            queue.setFrame(dragStartFrame.offsetBy(dx: dx, dy: dy), display: true)
            dragDocked = false
            magnetArmed = false
            dragStartMouse = mouse
            dragStartFrame = queue.frame
            return
        }
        let proposed = NSRect(x: dragStartFrame.origin.x + dx, y: dragStartFrame.origin.y + dy,
                              width: dragStartFrame.width, height: dragStartFrame.height)
        let target = magnetTarget(for: proposed)
        if let target, magnetArmed {
            sizeLimits(for: target)
            if visual.flyingQueue != target { visual.flyingQueue = target }
            snapQueue(to: target, resize: true)
            dragDocked = true
            magnetArmed = false
            dragStartMouse = mouse
            dragStartFrame = queue.frame
            return
        }
        // Out of the zone, the magnet arms again; inside it, it waits until the queue leaves.
        if target == nil { magnetArmed = true }
        queue.setFrame(proposed, display: true)
        if visual.flyingQueue != .free { visual.flyingQueue = .free; sizeLimits(for: .free) }
    }

    func queueDragEnded() {
        guard draggingQueue else { return }
        draggingQueue = false
        if let place = dockedPlace, queueIsChild {
            snapQueue(to: place, resize: false)
        } else if visual.flyingQueue != .hidden {
            if visual.flyingQueue != .free { visual.flyingQueue = .free }
            keepWindowOnScreen(queue)
        }
        saveFrames()
    }

    /// Below when the top of the queue comes near the bottom of the reader with their left edges
    /// close; right when its left edge comes near the right of the reader with their tops close.
    private func magnetTarget(for frame: NSRect) -> Visual.FlyingQueue? {
        let readerFrame = reader.frame
        if abs(frame.minX - readerFrame.minX) <= 40, abs(frame.maxY - readerFrame.minY) <= 14 { return .below }
        if abs(frame.minX - readerFrame.maxX) <= 14, abs(frame.maxY - readerFrame.maxY) <= 40 { return .right }
        return nil
    }

    private var dockedPlace: Visual.FlyingQueue? {
        switch visual.flyingQueue {
        case .below, .right: return visual.flyingQueue
        case .hidden, .free: return nil
        }
    }

    // MARK: The reader, and the places

    /// The reader is moved by its drawn title bar: once the drag is over, the queue keeps its edge.
    func readerMoved() {
        if let place = dockedPlace { snapQueue(to: place, resize: false) }
        saveFrames()
    }

    private func queueResized() {
        if let place = dockedPlace { snapQueue(to: place, resize: false) }
        else if visual.flyingQueue == .free { keepWindowOnScreen(queue) }
        saveFrames()
    }

    private func screensChanged() {
        keepGroupOnScreen()
        if visual.flyingQueue == .free { keepWindowOnScreen(queue) }
        saveFrames()
    }

    /// Both title bars stay entirely on a screen, the queue attached to the reader if it is stuck.
    private func keepGroupOnScreen() {
        guard let screen = reader.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        // Too narrow a screen for the reader and the smallest queue side by side: the queue goes below.
        if visual.flyingQueue == .right, area.width < reader.frame.width + 260 {
            visual.flyingQueue = .below
            applyQueueState(resize: true)
            return
        }
        // A queue too large for this screen is cut to what is left beside or under the reader: moving the pair
        // could not make it fit, and would push the reader out.
        if queueIsChild || queue.isVisible {
            var cut = queue.frame
            if visual.flyingQueue == .right {
                cut.size.width = min(cut.width, max(260, area.width - reader.frame.width))
                cut.size.height = min(cut.height, area.height)
            } else if visual.flyingQueue == .below {
                cut.size.height = min(cut.height, max(120, area.height - reader.frame.height))
            }
            if cut.size != queue.frame.size, let place = dockedPlace {
                queue.setFrame(cut, display: true)
                snapQueue(to: place, resize: false)
            }
        }
        var bounds = reader.frame
        if visual.flyingQueue == .below || visual.flyingQueue == .right { bounds = bounds.union(queue.frame) }
        var dx: CGFloat = 0, dy: CGFloat = 0
        if bounds.minX < area.minX { dx = area.minX - bounds.minX }
        else if bounds.maxX > area.maxX { dx = area.maxX - bounds.maxX }
        if bounds.minY < area.minY { dy = area.minY - bounds.minY }
        else if bounds.maxY > area.maxY { dy = area.maxY - bounds.maxY }
        guard dx != 0 || dy != 0 else { return }
        reader.setFrame(reader.frame.offsetBy(dx: dx, dy: dy), display: true)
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
        readerFrame.size = NSSize(width: 470, height: 180)
        reader.setFrame(readerFrame, display: false)
        queue.setFrame(Self.frame(forKey: Defaults.queue) ?? defaultQueueFrame(), display: false)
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
        let size = NSSize(width: 470, height: 180)
        let x = min(max(base.midX - size.width / 2, area.minX + 24), area.maxX - size.width - 24)
        let y = min(max(base.minY + 48, area.minY + 24), area.maxY - size.height - 24)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func defaultQueueFrame() -> NSRect {
        switch visual.flyingQueue {
        case .right:
            return NSRect(x: reader.frame.maxX, y: reader.frame.maxY - 180, width: 340, height: 180)
        case .free:
            return NSRect(x: reader.frame.minX + 40, y: reader.frame.minY - 310, width: 340, height: 270)
        case .below, .hidden:
            return NSRect(x: reader.frame.minX, y: reader.frame.minY - 270, width: 470, height: 270)
        }
    }

    private func saveFrames() {
        UserDefaults.standard.set(NSStringFromRect(reader.frame), forKey: Defaults.reader)
        saveQueueFrame()
    }

    private func saveQueueFrame() {
        UserDefaults.standard.set(NSStringFromRect(queue.frame), forKey: Defaults.queue)
    }

    // MARK: Watching

    private func watchWindows() {
        observe(NSApplication.didChangeScreenParametersNotification, object: nil) { [weak self] in self?.screensChanged() }
        // The system moves the reader after the drag was asked for: where it lands is written when it lands.
        observe(NSWindow.didMoveNotification, object: reader) { [weak self] in self?.saveFrames() }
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

    /// L and ⌘L show or hide the queue while the detached player has the keys; the rest goes to
    /// the queue when it has the focus.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = event.window, window === reader || window === queue else { return false }
        // A blocking job stops the flying modules; the rest of the application keeps its keys.
        if isBlocked { return false }
        if window.attachedSheet == nil, !(window.firstResponder is NSText),
           event.charactersIgnoringModifiers?.lowercased() == "l" {
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags.isEmpty || flags == .command {
                if !event.isARepeat { toggleQueue() }
                return true
            }
        }
        return keyboard.handle(event)
    }
}

extension Visual {
    /// The detached player is up: its reader and its queue are made, with the state remembered.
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

    /// Puts the two modules away, without changing whether the player is detached.
    func closeFlyingPlayer() {
        flyingPlayer?.close()
        flyingPlayer = nil
    }

    /// L or ⌘L, from the main window or from the queue module itself.
    func toggleFlyingQueue() {
        flyingPlayer?.toggleQueue()
    }
}

// MARK: - The panels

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

/// The two modules round their outer corners only: the edge they share is square, with one line.
enum FlyingCorners {
    static func radii(for place: Visual.FlyingQueue, reader: Bool) -> RectangleCornerRadii {
        let radius: CGFloat = 10
        switch place {
        case .hidden, .free:
            return RectangleCornerRadii(topLeading: radius, bottomLeading: radius,
                                        bottomTrailing: radius, topTrailing: radius)
        case .below:
            return reader
                ? RectangleCornerRadii(topLeading: radius, bottomLeading: 0, bottomTrailing: 0, topTrailing: radius)
                : RectangleCornerRadii(topLeading: 0, bottomLeading: radius, bottomTrailing: radius, topTrailing: 0)
        case .right:
            return reader
                ? RectangleCornerRadii(topLeading: radius, bottomLeading: radius, bottomTrailing: 0, topTrailing: 0)
                : RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: radius, topTrailing: radius)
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

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            // Alone, “Quit TuneMender” and “Open TuneMender” stay live during a blocking job:
            // what they do is not the player's business.
            Group {
                if booth.onAir { onAir } else { trackBody }
            }
            .disabled(controller.isBlocked)
        }
        .frame(width: 470, height: 180)
        .background(FlyingBackdrop())
        .clipShape(shape)
        .overlay(alignment: .bottom) {
            if visual.flyingQueue == .below { FlyingEdge(horizontal: true) }
        }
        .overlay(alignment: .trailing) {
            if visual.flyingQueue == .right { FlyingEdge(horizontal: false) }
        }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: FlyingCorners.radii(for: visual.flyingQueue, reader: true), style: .continuous)
    }

    private var titleBar: some View {
        ZStack {
            Text(L("Player")).textCase(.uppercase)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .allowsHitTesting(false)
            HStack(spacing: 2) {
                if visual.solo {
                    // Alone, the player has no window to go back to: it quits the application.
                    // A blocking job does not stop it.
                    FlyingTitleButton(icon: "xmark", help: L("Quit TuneMender")) { NSApp.terminate(nil) }
                } else {
                    FlyingTitleButton(icon: "xmark", help: L("Attach to the window")) { visual.playerDetached = false }
                        .disabled(controller.isBlocked)
                }
                Spacer(minLength: 0)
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
                .onChange(of: player.current?.url) { _, _ in if lyricsMenu { lyricsMenu = false } }
                // The same menu as the button of the bar: the only way to it once the player floats.
                FlyingTitleButton(icon: "sparkles.tv", help: L("Visualization")) { sceneMenu = true }
                    // During a job nothing opens over its card, as from the bar and from the keys.
                    .disabled(model.isBusy || controller.isBlocked)
                    .popover(isPresented: $sceneMenu, arrowEdge: .bottom) { Group {
                        SceneMenu(model: model, visual: visual, player: player, booth: booth, shown: $sceneMenu)
                    }.focusEffectDisabled() }
                FlyingTitleButton(icon: "list.bullet",
                                  help: visual.flyingQueue == .hidden ? L("Expand the queue") : L("Collapse the queue")) {
                    controller.toggleQueue()
                }
                .disabled(controller.isBlocked)
                if visual.solo {
                    // The only way to the window; the music goes on, the reader folds into its bar.
                    // A blocking job does not stop it.
                    FlyingTitleButton(icon: "macwindow", help: L("Open TuneMender"), side: 36, tint: .brand) {
                        model.leaveSolo()
                    }
                } else {
                    FlyingTitleButton(icon: "arrow.down.to.line", help: L("Attach to the window")) { visual.playerDetached = false }
                        .disabled(controller.isBlocked)
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 28)
        .background(FlyingWindowDrag(canDrag: { !controller.isBlocked }, ended: { controller.readerMoved() }))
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
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                OutlineScrubber(outline: visual.outline ?? Visual.flat, height: 34)
                    .help(L("← and →: 5 seconds back or forward"))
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
        let image = player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }
        return Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                CoverPlaceholder()
            }
        }
        .frame(width: 150, height: 150)
        .clipped()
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
    @EnvironmentObject private var playhead: Playhead

    var body: some View {
        Text(Player.clock(playhead.position) + " / " + Player.clock(playhead.duration))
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
        UnevenRoundedRectangle(cornerRadii: FlyingCorners.radii(for: visual.flyingQueue, reader: false), style: .continuous)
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
        .background(FlyingQueueDrag(canDrag: { !controller.isBlocked },
                                    began: { controller.queueDragBegan() },
                                    dragged: { controller.queueDragged() },
                                    ended: { controller.queueDragEnded() }))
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

// MARK: - Title bars

private struct FlyingTitleButton: View {
    let icon: String
    let help: String
    /// The width of the button; “Open TuneMender” is wider than the others.
    var side: CGFloat = 28
    var tint: Color = .secondary
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint.opacity(enabled ? 1 : 0.3))
                .frame(width: side, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The title bar of the reader moves the window; nothing else does.
private struct FlyingWindowDrag: NSViewRepresentable {
    let canDrag: () -> Bool
    let ended: () -> Void

    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.canDrag = canDrag
        view.ended = ended
        return view
    }

    func updateNSView(_ view: DragView, context: Context) {
        view.canDrag = canDrag
        view.ended = ended
    }

    final class DragView: NSView {
        var canDrag: () -> Bool = { true }
        var ended: () -> Void = {}

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard canDrag(), let target = window else { return }
            target.performDrag(with: event)
            ended()
        }
    }
}

/// The title bar of the queue follows the mouse itself, so that the magnet can act during the drag.
private struct FlyingQueueDrag: NSViewRepresentable {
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
