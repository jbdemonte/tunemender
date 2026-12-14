import AppKit
import SwiftUI
import TuneMenderCore

/// The window of a panel: without a border, floating, and never taking the keyboard from the main
/// window, except while a scene is searched for in it.
final class PanelWindow: NSPanel {
    var wantsKey = false
    override var canBecomeKey: Bool { wantsKey }
    override var canBecomeMain: Bool { false }
}

/// An item of a menu that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool = false, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

// MARK: Panels: floating windows that show a scene, to put on another screen

extension Visual {
    private static let panelsKey = "visualPanels"

    private static func identifier(of screen: NSScreen?) -> String? {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// The screens plugged in, the main one first.
    private static func screens() -> [ScenePanel.Screen] {
        let main = NSScreen.screens.first
        return NSScreen.screens.sorted { a, _ in a == main }.compactMap { screen in
            identifier(of: screen).map { ScenePanel.Screen(id: $0, frame: screen.frame, visible: screen.visibleFrame) }
        }
    }

    private static func screen(_ id: String?) -> NSScreen? { NSScreen.screens.first { identifier(of: $0) == id } }

    private var savedPanels: [ScenePanel] {
        (UserDefaults.standard.data(forKey: Visual.panelsKey)).flatMap { try? JSONDecoder().decode([ScenePanel].self, from: $0) } ?? []
    }

    private func savePanels() {
        UserDefaults.standard.set(try? JSONEncoder().encode(panels), forKey: Visual.panelsKey)
    }

    /// Whether there are panels to bring back.
    var hasSavedPanels: Bool { !savedPanels.isEmpty }

    /// A new panel beside the main window, showing the scene of the player.
    func newPanel() {
        guard sounding else { return }
        let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        let area = main?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 640, height: 360), shift = CGFloat(panels.count % 6) * 28
        let frame = CGRect(x: min(area.maxX - size.width - 24, (main?.frame.maxX ?? area.midX) - size.width - 24) - shift,
                           y: max(area.minY + 24, (main?.frame.minY ?? area.minY) + 96) + shift, width: size.width, height: size.height)
        open(ScenePanel(frame: frame, screen: Visual.identifier(of: main?.screen ?? NSScreen.main), mode: .follow))
        savePanels()
    }

    /// The screens plugged in, with the names the system gives them, the main one first.
    var screenNames: [(id: String, name: String)] {
        let main = NSScreen.screens.first
        return NSScreen.screens.sorted { a, _ in a == main }.compactMap { screen in Visual.identifier(of: screen).map { ($0, screen.localizedName) } }
    }

    /// A new panel on a screen named, filling it when asked: opened from the booth, without going to that screen.
    func newPanel(onScreen id: String, full: Bool) {
        guard sounding, let screen = Visual.screen(id) else { return }
        let area = screen.visibleFrame, size = CGSize(width: min(960, area.width * 0.6), height: min(540, area.height * 0.6))
        let frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        let native = external.engine == .native
        open(ScenePanel(frame: frame, screen: id, full: full, mode: native ? .fixed : .follow, scene: native ? scene(nil)?.id : nil))
        savePanels()
    }

    private func open(_ wanted: ScenePanel) {
        guard let player else { return }
        let panel = wanted.placed(on: Visual.screens())
        let window = PanelWindow(contentRect: panel.frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.hasShadow = true
        window.minSize = CGSize(width: 240, height: 135)
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.contentView = NSHostingView(rootView: PanelContent(id: panel.id).environmentObject(self).environmentObject(player).focusEffectDisabled())
        panelWindows[panel.id] = window
        panels.append(panel)
        let id = panel.id
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            panelWatches[id, default: []].append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.panelMoved(id) }
            })
        }
        if screensWatch == nil {
            screensWatch = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.screensChanged() }
            }
        }
        lay(panel, in: window)
        window.orderFrontRegardless()
        watch(true)
        panelCycled[id] = Date()
        keepAwake()
    }

    /// Gives the window the place and the level of its panel: its own frame and floating, or the
    /// whole of its screen, over the menu bar and the Dock. This is not the full screen of the
    /// system, which would make a desktop of its own and take the keyboard.
    private func lay(_ panel: ScenePanel, in window: PanelWindow) {
        if panel.full, let screen = Visual.screen(panel.screen) ?? window.screen ?? NSScreen.main {
            window.level = .mainMenu + 1
            window.hasShadow = false
            window.setFrame(screen.frame, display: true, animate: false)
        } else {
            window.level = .floating
            window.hasShadow = true
            window.setFrame(panel.frame, display: true, animate: false)
        }
    }

    private func change(_ id: UUID, _ body: (inout ScenePanel) -> Void) {
        guard let index = panels.firstIndex(where: { $0.id == id }) else { return }
        body(&panels[index])
        savePanels()
    }

    /// The window was moved or resized by hand: its place is remembered.
    func panelMoved(_ id: UUID) {
        guard let window = panelWindows[id], let panel = panels.first(where: { $0.id == id }), !panel.full else { return }
        change(id) { $0.frame = window.frame; $0.screen = Visual.identifier(of: window.screen) ?? $0.screen }
    }

    /// A screen came or went: a panel whose screen is gone comes back as a window on the main one.
    private func screensChanged() {
        let screens = Visual.screens()
        for panel in panels {
            let placed = panel.placed(on: screens)
            guard placed != panel, let window = panelWindows[panel.id] else {
                if panel.full, let window = panelWindows[panel.id] { lay(panel, in: window) }
                continue
            }
            change(panel.id) { $0 = placed }
            lay(placed, in: window)
        }
        keepAwake()
    }

    func setFull(_ id: UUID, _ full: Bool) {
        guard let window = panelWindows[id] else { return }
        change(id) { panel in
            // It goes full on the screen it is on now, wherever it was dragged.
            if full { panel.frame = window.frame; panel.screen = Visual.identifier(of: window.screen) ?? panel.screen }
            panel.full = full
        }
        if let panel = panels.first(where: { $0.id == id }) { lay(panel, in: window) }
        keepAwake()
    }

    /// `forget` drops it from what ⇧F brings back; closing them all at once keeps them.
    func closePanel(_ id: UUID, forget: Bool = true) {
        if panelPicker == id { showPanelPicker(nil) }
        panelWatches.removeValue(forKey: id)?.forEach { NotificationCenter.default.removeObserver($0) }
        panelCycled[id] = nil
        if let window = panelWindows.removeValue(forKey: id) {
            window.contentView = nil
            window.close()
            watch(false)
        }
        panels.removeAll { $0.id == id }
        if forget { savePanels() }
        keepAwake()
    }

    func closePanels() {
        for panel in panels { closePanel(panel.id, forget: false) }
    }

    /// ⇧F: closes the panels, or brings them back as they were; with none to bring back, opens one.
    func togglePanels() {
        if !panels.isEmpty { closePanels(); return }
        guard sounding else { return }
        let saved = savedPanels
        if saved.isEmpty { newPanel() } else { saved.forEach { open($0) } }
    }

    // MARK: What a panel shows

    func followsExternal(_ panel: ScenePanel) -> Bool {
        panel.mode == .follow && external.engine != .native
    }

    /// An external follower has no selected tile in the native-only panel picker.
    func nativeSceneID(for panel: ScenePanel) -> String? {
        followsExternal(panel) ? nil : scene(panel.shownScene)?.id
    }

    func panelTitle(_ panel: ScenePanel) -> String {
        panel.mode == .follow ? currentTitle : scene(panel.shownScene)?.name ?? ""
    }

    func setMode(_ id: UUID, _ mode: ScenePanel.Mode) {
        change(id) { panel in
            panel.mode = mode
            if mode != .follow, !scenes.contains(where: { $0.id == panel.scene && refused[$0.id] == nil }) {
                panel.scene = scene(nil)?.id
            }
        }
        panelCycled[id] = Date()
    }

    /// A scene chosen in a panel is its own from then on.
    func choose(_ scene: String, for id: UUID) {
        change(id) { panel in
            panel.scene = scene
            if panel.mode == .follow { panel.mode = .fixed }
        }
        panelCycled[id] = Date()
    }

    /// The next or the previous scene, in the panel alone unless it follows the player.
    func stepPanel(_ id: UUID, _ direction: Int) {
        guard let panel = panels.first(where: { $0.id == id }) else { return }
        if panel.mode == .follow { step(direction); return }
        let list = offered
        guard list.count > 1 else { return }
        let index = list.firstIndex { $0.id == panel.scene } ?? 0
        change(id) { $0.scene = list[(index + direction + list.count) % list.count].id }
        panelCycled[id] = Date()
    }

    /// Sends a panel that changes by itself to another scene, one that no other panel shows.
    private func cyclePanel(_ id: UUID) {
        guard let panel = panels.first(where: { $0.id == id }), panel.mode == .own else { return }
        let elsewhere = Set(panels.filter { $0.id != id }.compactMap { nativeSceneID(for: $0) })
        var generator = SystemRandomNumberGenerator()
        if let next = ScenePanel.pick(among: offered.map(\.id), current: panel.scene, elsewhere: elsewhere, using: &generator) {
            change(id) { $0.scene = next }
        }
        panelCycled[id] = Date()
    }

    /// Whether a panel follows the scene of the player: scenes then follow one another for it too.
    var panelFollows: Bool { panels.contains { $0.mode == .follow } }

    /// Called at each start of a track.
    func panelsTrackStarted() {
        guard cycle == .track else { return }
        for panel in panels where panel.mode == .own { cyclePanel(panel.id) }
    }

    /// Called now and then while scenes are drawn.
    func panelsTick(playing: Bool) {
        if playing, let interval = cycle.interval {
            for panel in panels where panel.mode == .own && Date().timeIntervalSince(panelCycled[panel.id] ?? .distantPast) >= interval { cyclePanel(panel.id) }
        }
        keepAwake()
    }

    /// The screens stay lit while a panel fills one and the music plays.
    private func keepAwake() {
        let wanted = panels.contains { $0.full } && (player?.isPlaying == true || live?.onAir == true)
        if wanted, panelAwake == nil {
            panelAwake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Visualisation")
        } else if !wanted, let token = panelAwake {
            ProcessInfo.processInfo.endActivity(token)
            panelAwake = nil
        }
    }

    // MARK: Keys, menu, choice of the scene

    /// The panel in full screen under the pointer, if any: Escape brings it back to a window.
    func leaveFullUnderPointer() -> Bool {
        let pointer = NSEvent.mouseLocation
        guard let panel = panels.first(where: { $0.full && panelWindows[$0.id]?.frame.contains(pointer) == true }) else { return false }
        setFull(panel.id, false)
        return true
    }

    /// Opens the choice of scenes in a panel, or closes it. While it is open the panel takes the
    /// keyboard, for the search; then the main window has it back.
    func showPanelPicker(_ id: UUID?) {
        if let id, dark.contains(id) { return }
        if let old = panelPicker, let window = panelWindows[old] {
            window.wantsKey = false
            if window.isKeyWindow {
                // Alone, the keys go back to the floating player; the main window is not there.
                if solo { flyingPlayer?.reader.makeKey() }
                else { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKey() }
            }
        }
        panelPicker = id
        if let id, let window = panelWindows[id] {
            window.wantsKey = true
            NSApp.activate(ignoringOtherApps: true)
            window.makeKey()
        }
    }

    func panelMenu(_ id: UUID) -> NSMenu {
        let menu = NSMenu()
        guard let panel = panels.first(where: { $0.id == id }) else { return menu }
        menu.addItem(ActionItem(L("Like the player"), on: panel.mode == .follow) { [weak self] in self?.setMode(id, panel.mode == .follow ? .fixed : .follow) })
        menu.addItem(ActionItem(L("Change visualization by itself"), on: panel.mode == .own) { [weak self] in self?.setMode(id, panel.mode == .own ? .fixed : .own) })
        menu.addItem(ActionItem(L("Choose the visualization…")) { [weak self] in self?.showPanelPicker(id) })
        menu.addItem(.separator())
        menu.addItem(ActionItem(L("Show the track"), on: panel.showsTrack) { [weak self] in self?.change(id) { $0.showsTrack.toggle() } })
        menu.addItem(.separator())
        menu.addItem(ActionItem(panel.full ? L("Leave full screen") : L("Full screen")) { [weak self] in self?.setFull(id, !panel.full) })
        menu.addItem(ActionItem(L("Close")) { [weak self] in self?.closePanel(id) })
        return menu
    }
}

/// What lies under the bar of a panel: it moves the window when dragged, puts it in full screen on
/// two clicks, opens the menu on a right click, and says when the pointer moves over it.
private struct PanelSurface: NSViewRepresentable {
    let full: Bool
    let moved: () -> Void
    let twice: () -> Void
    let menu: () -> NSMenu

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        view.full = full; view.moved = moved; view.twice = twice; view.options = menu
    }

    final class Surface: NSView {
        var full = false
        var moved: () -> Void = {}
        var twice: () -> Void = {}
        var options: () -> NSMenu = { NSMenu() }
        private var area: NSTrackingArea?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let new = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(new)
            area = new
        }
        override func mouseMoved(with event: NSEvent) { moved() }
        override func mouseEntered(with event: NSEvent) { moved() }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { twice() } else if !full { window?.performDrag(with: event) }
        }
        override func rightMouseDown(with event: NSEvent) { NSMenu.popUpContextMenu(options(), with: event, for: self) }
    }
}

/// A part of a borderless window that moves it when dragged.
struct WindowMover: NSViewRepresentable {
    func makeNSView(context: Context) -> Mover { Mover() }
    func updateNSView(_ view: Mover, context: Context) {}

    final class Mover: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

/// The corner of a borderless window that resizes it, its top left corner staying where it is.
/// `ended` is called when the button is let go.
struct WindowGrip: View {
    let ended: () -> Void

    var body: some View {
        ZStack {
            Handle(ended: ended)
            // Three short diagonal strokes, as the corner of a window that grows.
            Path { path in
                for inset in [4.0, 9.0, 14.0] {
                    path.move(to: CGPoint(x: 20, y: inset)); path.addLine(to: CGPoint(x: inset, y: 20))
                }
            }
            .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .allowsHitTesting(false)
        }
        .frame(width: 24, height: 24)
        .help(L("Drag to resize"))
    }

    private struct Handle: NSViewRepresentable {
        let ended: () -> Void
        func makeNSView(context: Context) -> Grip { Grip() }
        func updateNSView(_ view: Grip, context: Context) { view.ended = ended }
    }

    final class Grip: NSView {
        var ended: () -> Void = {}
        private var start: (mouse: NSPoint, frame: NSRect)?

        private static var cursor: NSCursor {
            if #available(macOS 15, *) { return .frameResize(position: .bottomRight, directions: .all) }
            return .crosshair
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: Grip.cursor) }
        override func mouseDown(with event: NSEvent) {
            if let window { start = (window.convertPoint(toScreen: event.locationInWindow), window.frame) }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let window, let start else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            let width = max(window.minSize.width, start.frame.width + pointer.x - start.mouse.x)
            let height = max(window.minSize.height, start.frame.height - (pointer.y - start.mouse.y))
            window.setFrame(CGRect(x: start.frame.minX, y: start.frame.maxY - height, width: width, height: height), display: true)
        }
        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            ended()
        }
    }
}

/// The inside of a panel: the scene, and over it a small bar that comes when the pointer moves.
struct PanelContent: View {
    let id: UUID
    @EnvironmentObject var visual: Visual
    @EnvironmentObject var player: Player
    @State private var stirred = 0
    @State private var shown = false
    @State private var wordsTicket = 0
    @State private var words = false

    private var panel: ScenePanel? { visual.panels.first { $0.id == id } }

    var body: some View {
        let picking = visual.panelPicker == id
        let dark = visual.dark.contains(id)
        let selected = panel.flatMap { visual.nativeSceneID(for: $0) }
        ZStack {
            Color.black
            // One scene gives way to the next through a fade when asked, at a cut otherwise.
            if let panel {
                PlayingScene(panel: panel, covered: picking || dark)
            }
            // Sent to black from the booth: the screen shows nothing until it is brought back.
            Color.black.opacity(dark ? 1 : 0).allowsHitTesting(false)
            PanelSurface(full: panel?.full == true, moved: { stirred += 1 },
                         twice: { visual.setFull(id, panel?.full != true) }, menu: { visual.panelMenu(id) })
            if panel?.showsTrack == true, words, !picking, !dark, let track = player.current {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title).font(.title.weight(.bold))
                    if !track.artist.isEmpty { Text(track.artist).font(.title3).opacity(0.8) }
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 6)
                .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .allowsHitTesting(false).transition(.opacity)
            }
            if picking && !dark {
                // The window still moves by the header and grows by its corner: larger, it shows more of them.
                ScenePicker(current: selected,
                            pick: { visual.choose($0, for: id); visual.showPanelPicker(nil) },
                            close: { visual.showPanelPicker(nil) },
                            movesWindow: panel?.full != true)
                // The grip is drawn last, in the window's own corner, above the picker: always within reach.
                if panel?.full != true {
                    WindowGrip { visual.panelMoved(id) }.padding(4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            } else if !dark {
                bar.opacity(shown ? 1 : 0).allowsHitTesting(shown)
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 14)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: visual.fades ? 0.9 : 0), value: selected)
        .animation(.easeInOut(duration: 0.6), value: visual.dark)
        .animation(.easeInOut(duration: 0.3), value: shown)
        .animation(.easeInOut(duration: 0.4), value: words)
        .animation(.easeInOut(duration: 0.2), value: picking)
        .onChange(of: dark) { _, black in
            if black && picking { visual.showPanelPicker(nil) }
        }
        .task(id: stirred) {
            // While the booth drives the screens, a pointer that crosses one shows nothing on it:
            // its menu (right click) and a double click still work.
            guard stirred > 0, visual.live?.onAir != true else { return }
            shown = true
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            shown = false
            if !picking, visual.panelWindows[id]?.frame.contains(NSEvent.mouseLocation) == true { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        .onChange(of: player.index) { _, _ in wordsTicket += 1 }
        .task(id: wordsTicket) {
            guard wordsTicket > 0 else { return }
            words = true
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            words = false
        }
    }

    private var bar: some View {
        let title = panel.map { visual.panelTitle($0) } ?? ""
        return HStack(spacing: 8) {
            CoverButton(symbol: "chevron.left", side: 28) { visual.stepPanel(id, -1) }.help(L("Previous visualization"))
            CoverButton(symbol: "chevron.right", side: 28) { visual.stepPanel(id, 1) }.help(L("Next visualization"))
            Button { visual.showPanelPicker(id) } label: {
                Label(title, systemImage: panel?.mode == .follow ? "link" : (panel?.mode == .own ? "shuffle" : "square.grid.2x2.fill"))
                    .font(.callout.weight(.medium)).lineLimit(1)
                    .foregroundStyle(.white)
                    // One width for every name: the buttons beside it stay where they are from scene to scene.
                    .frame(maxWidth: 130, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(title + " · " + L("Choose the visualization"))
            CoverButton(symbol: "ellipsis", side: 28) {
                guard let window = visual.panelWindows[id], let view = window.contentView else { return }
                visual.panelMenu(id).popUp(positioning: nil, at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: view)
            }.help(L("Options of the panel"))
            CoverButton(symbol: panel?.full == true ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", side: 28) {
                visual.setFull(id, panel?.full != true)
            }.help(panel?.full == true ? L("Leave full screen") : L("Full screen"))
            CoverButton(symbol: "xmark", side: 28) { visual.closePanel(id) }.help(L("Close"))
        }
        .environment(\.colorScheme, .dark)
    }
}
