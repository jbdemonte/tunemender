import AppKit
import Combine
import SwiftUI
import TuneMenderCore

// MARK: - The scale

/// The scales a Classic window is drawn at: one skin pixel for one point at 1×, up to 4×.
enum ClassicScale {
    static let range = 1...4

    /// "2×": the same in every language.
    static func title(_ scale: Int) -> String { "\(scale)×" }
}

// MARK: - The Classic main window

/// The reader of the detached player when a Classic skin is chosen: the 275 × 116 window of the
/// skin, drawn as one picture at an integer scale. No SwiftUI inside: the picture is composed in
/// Core, the mouse and the keyboard of the window are routed here, and every part is in the
/// accessibility tree as an element of its own.
@MainActor
final class ClassicMainView: NSView {
    /// One skin pixel and the width of the window in pixels.
    private static let width = 275, height = 116

    private unowned let player: Player
    private unowned let visual: Visual
    private unowned let controller: FlyingPlayerController
    private let skin: ClassicSkin
    private let scale: Int

    private var tickerStep = 0
    private var pressed: ClassicMainControl?
    private var dragging: (control: ClassicMainControl, value: Double)?
    /// The button held at `mouseDown`, so that it comes back while the pointer is over it again.
    private var heldButton: ClassicMainControl?
    /// The track the position slider started on: a drag dropped on another track seeks nowhere.
    private var dragTrack: URL?
    /// Stop was pressed: the window stays stopped until the music starts again.
    private var stoppedByHand = false
    private var lastState: ClassicMainState?
    private var timer: Timer?
    private var windowObservers: [NSObjectProtocol] = []
    private var subscriptions: Set<AnyCancellable> = []
    private var accessibilityItems: [(control: ClassicMainControl, element: ClassicAccessibilityItem)] = []
    private var reportPanel: NSPanel?

    init(player: Player, visual: Visual, controller: FlyingPlayerController,
         skin: ClassicSkin, scale: Int) {
        self.player = player
        self.visual = visual
        self.controller = controller
        self.skin = skin
        let scale = min(4, max(1, scale))
        self.scale = scale
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(ClassicMainView.width * scale),
                                 height: CGFloat(ClassicMainView.height * scale)))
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
        timer?.invalidate()
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: The view

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The backing layer may be made only once the view has a window.
        layer?.magnificationFilter = .nearest
        layer?.minificationFilter = .nearest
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
            updateTimer()
        }
    }

    // MARK: The picture

    /// Reads the player, composes the window again when anything of what it shows has changed, and
    /// keeps the accessibility tree in step with it.
    private func refresh() {
        let state = currentState()
        updateAccessibility(state)
        // The music may have started or stopped since the window was last looked at.
        updateTimer()
        guard state != lastState else { return }
        lastState = state
        layer?.contents = Self.image(from: ClassicMainWindow.compose(skin, state))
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
        state.ticker = tickerText()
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
    /// square of points. The pixels' alpha is 255 except in rare skins; premultiplied is accepted.
    /// Shared with the playlist window, which composes its frame the same way.
    static func image(from bitmap: ClassicBitmap) -> CGImage? {
        let width = bitmap.width, height = bitmap.height
        guard width > 0, height > 0, bitmap.pixels.count == 4 * width * height,
              let provider = CGDataProvider(data: Data(bitmap.pixels) as CFData) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue).union(.byteOrder32Big)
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
    /// a long ticker scrolls, and a playing window keeps its time in step.
    private func updateTimer() {
        guard window?.occlusionState.contains(.visible) == true else { stopTimer(); return }
        if currentTransport() != .stopped || tickerText().count >= 31 { startTimer() } else { stopTimer() }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.22, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.tickerStep += 1
                self.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: The mouse

    /// The event in skin pixels: the window is flipped, so y grows downwards as the skin's does.
    private func windowPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        Self.skinPoint(event, in: self, scale: scale)
    }

    /// The same conversion for any Classic view drawn at an integer scale.
    static func skinPoint(_ event: NSEvent, in view: NSView, scale: Int) -> (x: Int, y: Int) {
        let point = view.convert(event.locationInWindow, from: nil)
        return (Int((point.x / CGFloat(scale)).rounded(.down)),
                Int((point.y / CGFloat(scale)).rounded(.down)))
    }

    override func mouseDown(with event: NSEvent) {
        let point = windowPoint(event)
        guard let control = ClassicMainWindow.control(at: point.x, point.y), control != .titleBar else {
            window?.performDrag(with: event)
            return
        }
        switch control {
        case .position:
            // The position is only known once the duration is.
            guard player.playhead.duration > 0,
                  let value = ClassicMainWindow.sliderValue(control, x: point.x) else { return }
            dragTrack = player.current?.id
            dragging = (control: control, value: value)
        case .volume, .balance:
            guard let value = ClassicMainWindow.sliderValue(control, x: point.x) else { return }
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
            guard let value = ClassicMainWindow.sliderValue(dragging.control, x: point.x) else { return }
            self.dragging = (control: dragging.control, value: value)
            if dragging.control == .volume || dragging.control == .balance { applyLive(dragging.control, value) }
            refresh()
            return
        }
        guard let heldButton else { return }
        let over = ClassicMainWindow.control(at: point.x, point.y) == heldButton ? heldButton : nil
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
        if let pressed, let control = ClassicMainWindow.control(at: point.x, point.y), control == pressed {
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
        case .shade, .ticker, .titleBar, .volume, .balance, .position:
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
    static func openFiles(controller: FlyingPlayerController, prompt: String) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        guard !urls.isEmpty else { return }
        let model = controller.model
        Task {
            let batch = await OpenedBatch.expand(urls)
            model.receive(batch)
        }
    }

    // MARK: The options menu

    /// Right-click anywhere, or the "O" of the title bar: the window's own menu.
    private func showOptionsMenu() {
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

        let size = NSMenuItem(title: L("Size"), action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        sizes.autoenablesItems = false
        for value in ClassicScale.range {
            let item = NSMenuItem(title: ClassicScale.title(value), action: #selector(menuSetScale(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = visual.classicScale == value ? .on : .off
            sizes.addItem(item)
        }
        size.submenu = sizes
        menu.addItem(size)
        menu.addItem(.separator())

        let report = NSMenuItem(title: L("Skin report…"), action: #selector(menuReport), keyEquivalent: "")
        report.target = self
        menu.addItem(report)
        let native = NSMenuItem(title: L("Use the TuneMender player"), action: #selector(menuUseNative), keyEquivalent: "")
        native.target = self
        menu.addItem(native)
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

    @objc private func menuSetScale(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Int else { return }
        visual.classicScale = value
    }

    @objc private func menuReport() {
        showReport()
    }

    @objc private func menuUseNative() {
        visual.classicSkin = ""
    }

    /// The settings window, on the page of the visualisations. There is no SwiftUI environment
    /// action in an AppKit view, and macOS 14 ignores `showSettingsWindow:` sent by an app: the
    /// application menu's own Settings item (⌘,) is pressed instead.
    @objc private func menuOpenSettings() {
        UserDefaults.standard.set(SettingsPane.visual.rawValue, forKey: SettingsPane.key)
        NSApp.activate(ignoringOtherApps: true)
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command })
        else { return }
        appMenu.performActionForItem(at: index)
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
        panel.contentView = NSHostingView(rootView: ClassicSkinReportSheet(name: skinName, report: skin.report, close: close))
        panel.center()
        reportPanel?.close()
        panel.makeKeyAndOrderFront(nil)
        reportPanel = panel
    }

    /// The name the list of skins shows, else the identifier without its extension.
    private var skinName: String {
        if let item = visual.classicStore.items().first(where: { $0.id == visual.classicSkin }) {
            return item.name
        }
        return (visual.classicSkin as NSString).deletingPathExtension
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
            // The window shade comes in the lot C2: until then it is there and unavailable.
            if control == .shade { element.setAccessibilityEnabled(false) }
            items.append((control, element))
            elements.append(element)
        }
        accessibilityItems = items
        setAccessibilityChildren(elements)
    }

    private func updateAccessibility(_ state: ClassicMainState) {
        let side = CGFloat(scale)
        for (control, element) in accessibilityItems {
            let rect = ClassicMainWindow.frame(of: control)
            let inView = NSRect(x: CGFloat(rect.x) * side, y: CGFloat(rect.y) * side,
                                width: CGFloat(rect.width) * side, height: CGFloat(rect.height) * side)
            let inWindow = convert(inView, to: nil)
            element.setAccessibilityFrame(window.map { $0.convertToScreen(inWindow) } ?? inWindow)
            element.setAccessibilityValue(value(for: control, state: state))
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
            return state.ticker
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

    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        press()
        return true
    }
}

// MARK: - The report

/// What a skin holds, in words and one line per file, shown in Settings and from the window's own
/// menu. Copy puts the same text on the pasteboard: no path and no music is in it.
struct ClassicSkinReportSheet: View {
    let name: String
    let report: ClassicSkinReport
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name).font(.headline).lineLimit(1)
            Text(Self.statusText(report.status)).font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(report.lines.enumerated()), id: \.offset) { _, line in
                        Text(Self.lineText(line))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(8)
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Spacer()
                Button(L("Copy")) { copy() }
                Button(L("Close")) { close() }
            }
        }
        .padding(20)
        .frame(width: 540, height: 460)
        .focusEffectDisabled()
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        _ = pasteboard.clearContents()
        _ = pasteboard.setString(Self.text(for: report), forType: .string)
    }

    /// The overall verdict in the words of the catalogue.
    static func statusText(_ status: ClassicSkinReport.Status) -> String {
        switch status {
        case .compatible: return L("Compatible")
        case .compatibleWithFallback: return L("Compatible, with stand-ins for missing pictures")
        case .partial: return L("Partial: the main window picture is missing")
        }
    }

    /// "MAIN.BMP — provided", with the detail when there is one.
    static func lineText(_ line: ClassicSkinReport.Line) -> String {
        var parts = [line.resource, line.status.rawValue]
        if !line.detail.isEmpty { parts.append(line.detail) }
        return parts.joined(separator: " — ")
    }

    static func text(for report: ClassicSkinReport) -> String {
        ([statusText(report.status)] + report.lines.map(lineText)).joined(separator: "\n")
    }
}
