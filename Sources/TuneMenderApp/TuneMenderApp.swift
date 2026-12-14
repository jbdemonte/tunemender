import SwiftUI
import Combine
import OSLog
import AppKit
import UniformTypeIdentifiers
import TuneMenderCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var clicks: Any?
    /// The main window closing: the settings window leaves with it.
    private var mainClosing: Any?
    /// The settings window closed along with the main window to quit: shown again if quitting is called off.
    private weak var settingsClosedToQuit: NSWindow?
    /// The lots of files the Finder hands over, kept in order: one is developed at a time.
    private var pending: [OpenRequest] = []
    private var services: MusicServices?
    private var expanding = false
    /// Before the launch is decided the lots wait here: the first one tells whether TuneMender opens alone.
    private var launching = true
    private var welcome: WelcomeWindow?


    @MainActor
    func applicationWillFinishLaunching(_ notification: Notification) {
        let provider = MusicServices { [weak self] in self?.enqueue($0) }
        services = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()
        OpenJournal.log("provider installed")
        #if DEBUG
        provider.inject(at: "afterProvider")
        #endif
    }

    /// A click outside the text being typed ends the typing: a search field kept the keyboard
    /// after a click on an album, and the keys of the player went to it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let window = event.window, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
               !editor.bounds.contains(editor.convert(event.locationInWindow, from: nil)) {
                window.makeFirstResponder(nil)
            }
            return event
        }
        // Closing the main window quits the application (unless the player is alone or kept going):
        // the settings window goes too, or it would keep the application open on its own.
        mainClosing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true,
                      let model = AppModel.current, !model.player.visual.solo, !model.keepsRunningWithoutWindow,
                      let settings = SettingsView.window, settings.isVisible else { return }
                settings.close()
                // Brought back if the quitting this was for is called off.
                self?.settingsClosedToQuit = settings
            }
        }
        // AppKit has handed over the files of the launch already: they are waiting in `pending`.
        MainActor.assumeIsolated { beginLaunch() }
    }

    @MainActor
    private func beginLaunch() {
        OpenJournal.log("beginLaunch")
        #if DEBUG
        if let list = ProcessInfo.processInfo.environment["TUNEMENDER_OPEN_FILES"], !list.isEmpty {
            enqueue(OpenRequest(list.split(separator: ":").map { URL(fileURLWithPath: String($0)) }))
        }
        #endif
        let model = AppModel.shared
        #if TM_SPARKLE
        AppUpdates.shared.start(model)
        #endif
        #if DEBUG
        model.restoreChanged = { [weak self] in self?.services?.inject(at: $0) }
        #endif
        if decideFromFiles() { return }
        if let choice = model.launchWindow {
            finishLaunch(choice)
            return
        }
        model.welcoming = true
        let question = WelcomeWindow(onTop: model.player.visual.flyingOnTop) { [weak self] answer, onTop in
            guard let self, self.welcome != nil else { return }
            if let answer {
                model.launchWindow = answer
                model.player.visual.flyingOnTop = onTop
            }
            self.finishLaunch(answer ?? .main)
        }
        welcome = question
        OpenJournal.log("welcome")
        question.present()
    }

    @MainActor
    private func dismissWelcome() {
        welcome?.dismiss()
        welcome = nil
        AppModel.shared.welcoming = false
    }

    @MainActor
    private func finishLaunch(_ choice: LaunchWindow) {
        launching = false
        dismissWelcome()
        AppModel.shared.start(choice == .main ? .main : .miniPlayer)
        expandNext()
    }

    @MainActor
    private func decideFromFiles() -> Bool {
        guard let index = pending.firstIndex(where: \.decidesLaunch) else { return false }
        launching = false
        dismissWelcome()
        expanding = true
        let music = pending[index].music
        Task { @MainActor in
            let batch = await Task.detached(priority: .userInitiated) { await OpenedBatch.expand(music) }.value
            // No request can leave pending while expanding. Keep the deciding lot in its own place.
            pending[index].prepared = batch
            AppModel.shared.start(batch.tracks.isEmpty ? .main : .files)
            expanding = false
            expandNext()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { enqueue(OpenRequest(urls)) }
    }

    @MainActor
    private func enqueue(_ request: OpenRequest) {
        launchTrace("pending \(request.urls.map(\.lastPathComponent))")
        OpenJournal.log("request \(request.origin) \(request.intent) \(request.urls.map(\.path)) bundle=\(Bundle.main.bundlePath) id=\(Bundle.main.bundleIdentifier ?? "-")")
        pending.append(request)
        if welcome != nil { _ = decideFromFiles() }
        else if !launching { expandNext() }
    }

    @MainActor
    private func expandNext() {
        guard !expanding, !pending.isEmpty else { return }
        expanding = true
        let model = AppModel.shared
        Task { @MainActor in
            while !pending.isEmpty {
                let request = pending.removeFirst()
                let source = "\(request.origin) \(request.intent)"
                if request.urls.isEmpty {
                    model.openNotice(L("Nothing TuneMender can open was selected."))
                    continue
                }
                if !request.music.isEmpty {
                    var batch: OpenedBatch
                    if let prepared = request.prepared {
                        batch = prepared
                    } else {
                        let music = request.music
                        batch = await Task.detached(priority: .userInitiated) { await OpenedBatch.expand(music) }.value
                        await model.waitForSession()
                    }
                    batch.includesImports = request.music.count != request.urls.count
                    OpenJournal.log("receive \(source) \(request.music.map(\.path))")
                    model.receive(batch, startsPlaying: request.intent == .play, fromFinder: true)
                    OpenJournal.state(model.player)
                    if request.origin == .openDocuments { NSApp.activate(ignoringOtherApps: true) }
                }
                if !request.classic.isEmpty {
                    OpenJournal.log("wsz \(source) \(request.classic.map(\.path))")
                    for skin in request.classic { launchTrace("wsz \(skin.lastPathComponent)") }
                    model.player.visual.importClassicSkins(request.classic, mode: .offer)
                }
                if !request.scenes.isEmpty {
                    OpenJournal.log("tmviz \(source) \(request.scenes.map(\.path))")
                    _ = model.player.visual.offer(request.scenes)
                }
                for skin in request.skins {
                    OpenJournal.log("tmskin \(source) \(skin.path)")
                    model.openSkin(skin)
                }
            }
            expanding = false
        }
    }

    /// Clicking the Dock icon brings the window back, alone or after the reader was put away.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            guard let model = AppModel.current else { return true }
            if let welcome { welcome.bringForward(); return false }
            guard model.launch != .undecided else { return false }
            // The cross of the reader may have left the window out of sight, or the player may be
            // alone: the click brings the window back with the player attached. A window of
            // another kind does not count.
            let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
            if model.player.visual.solo || !flag || main?.isVisible != true {
                model.showMainWindow()
                return false
            }
            return true
        }
    }

    /// The menu of the icon in the Dock: what is playing, and the transport, without opening the window.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        MainActor.assumeIsolated { dockMenu() }
    }

    /// Built at each call, as the system asks for it: what the player shows at that instant.
    @MainActor
    private func dockMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let model = AppModel.current else { return menu }
        let player = model.player
        // The same guards as the media keys: nothing without a track, during a blocking job, or
        // while the booth is on air.
        let ready = dockReady
        if let track = player.current {
            let title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
            let item = NSMenuItem(title: track.artist.isEmpty ? title : "\(title) — \(track.artist)",
                                  action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        let play = NSMenuItem(title: player.isPlaying ? L("Pause") : L("Play"),
                              action: #selector(togglePlayback(_:)), keyEquivalent: "")
        play.target = self
        play.isEnabled = ready
        menu.addItem(play)
        let next = NSMenuItem(title: L("Next track"), action: #selector(nextTrack(_:)), keyEquivalent: "")
        next.target = self
        next.isEnabled = ready && player.hasNext
        menu.addItem(next)
        let previous = NSMenuItem(title: L("Previous track"), action: #selector(previousTrack(_:)), keyEquivalent: "")
        previous.target = self
        previous.isEnabled = ready
        menu.addItem(previous)
        let stopAfter = NSMenuItem(title: L("Stop after this track"), action: #selector(stopAfterTrack(_:)), keyEquivalent: "")
        stopAfter.target = self
        stopAfter.state = player.stopsAfterTrack ? .on : .off
        stopAfter.isEnabled = ready
        menu.addItem(stopAfter)
        // The way back to the window when the player floats alone, or when the reader was put away.
        menu.addItem(.separator())
        let open = NSMenuItem(title: L("Open TuneMender"), action: #selector(openMainWindow(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        return menu
    }

    /// The Open TuneMender line of the Dock menu: the window comes back, the player attached.
    @objc private func openMainWindow(_ sender: Any?) {
        MainActor.assumeIsolated {
            if let welcome { welcome.bringForward() }
            else { AppModel.current?.showMainWindow() }
        }
    }

    /// Looked at again when a line is chosen: the menu may have stayed open while things changed.
    @MainActor
    private var dockReady: Bool {
        guard let model = AppModel.current else { return false }
        return model.player.current != nil && !(model.isBusy && model.progress?.keepsPlaying != true) && !model.booth.onAir
    }

    /// The Play or Pause line of the Dock menu.
    @objc private func togglePlayback(_ sender: Any?) {
        MainActor.assumeIsolated { if dockReady { AppModel.current?.player.toggle() } }
    }

    /// The Next track line of the Dock menu.
    @objc private func nextTrack(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard dockReady, let player = AppModel.current?.player, player.hasNext else { return }
            player.next()
        }
    }

    /// The Previous track line of the Dock menu.
    @objc private func previousTrack(_ sender: Any?) {
        MainActor.assumeIsolated { if dockReady { AppModel.current?.player.previous() } }
    }

    /// The Stop after this track line of the Dock menu: checked while the flag is raised.
    @objc private func stopAfterTrack(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard dockReady, let player = AppModel.current?.player else { return }
            player.stopsAfterTrack.toggle()
        }
    }

    /// Alone, or put away while the window is hidden, the player is the application: closing
    /// every window does not quit it. Nor does hiding the application (⌘H): AppKit asks this
    /// question then too, when no window is left on screen.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated {
            if sender.isHidden { return false }
            guard let model = AppModel.current else { return true }
            return model.launch != .undecided && !(model.player.visual.solo || model.keepsRunningWithoutWindow)
        }
    }

    /// The flying player closes with the app, without changing the state it is remembered by.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            welcome?.dismiss()
            GlobalControls.shared.shutdown()
            WebRemote.shared.stop()
            AppModel.current?.player.visual.external.shutdown()
            AppModel.current?.player.visual.closeFlyingPlayer()
            AppModel.current?.player.piped.clear()
            // The cover attached to the last notification goes with the application.
            AppModel.current?.trackAnnouncer.cleanUp()
            // The application is leaving: the place and the listening are kept now, before nothing else can.
            AppModel.current?.player.saveSessionNow()
            AppModel.current?.playlists.saveListeningNow()
        }
    }

    /// Quitting stops the job at hand: asked first, since files are being written.
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A mix being recorded is closed first: a file left open would not play.
        AppModel.current?.booth.stopRecording()
        guard let model = AppModel.current, model.isBusy || model.transfer.isActive else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("A job is running")
        alert.informativeText = L("Quitting now interrupts it. What is already done is kept; the rest will have to be run again.")
        alert.addButton(withTitle: L("Keep working"))
        alert.addButton(withTitle: L("Quit anyway"))
        alert.alertStyle = .warning
        guard alert.runModal() == .alertSecondButtonReturn else {
            // The window may have been closed to quit: bring it back, unless the player is alone, and
            // the settings closed with it.
            if !model.player.visual.solo {
                for window in sender.windows where window.identifier?.rawValue.hasPrefix("main") == true { window.makeKeyAndOrderFront(nil) }
            }
            settingsClosedToQuit?.makeKeyAndOrderFront(nil)
            settingsClosedToQuit = nil
            return .terminateCancel
        }
        // The file being written is finished first: the app leaves when the job has stopped.
        guard model.isBusy || model.transfer.isActive else { return .terminateNow }
        model.quitsWhenIdle = true
        model.cancel()
        model.cancelTransfer()
        return .terminateLater
    }
}

/// The Window menu's commands of the detached player: the one that leaves the main window out of
/// sight and the player alone, and the one that puts the player back in place.
struct FlyingPlayerCommands: View {
    @ObservedObject var model: AppModel
    @ObservedObject var visual: Visual
    // canEnterSolo also reads whether the booth is open.
    @ObservedObject var booth: Booth

    var body: some View {
        FlyingModulesMenu(visual: visual)
        Button(L("Hide the window of TuneMender")) { model.enterSolo() }
            .disabled(!visual.playerDetached || !model.canEnterSolo)
        Button(L("Put the mini player back in place")) { visual.flyingPlayer?.resetLayout() }
            .disabled(visual.flyingPlayer == nil)
    }
}

@main
struct TuneMenderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    /// The player shown beside the clock of the menu bar.
    @AppStorage("menuBarPlayer") private var menuBarPlayer = false

    init() {
        // Lets the window come to the front when the binary is run outside its bundle.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("TuneMender", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.player)
                .environmentObject(model.player.playhead)
                .environmentObject(model.player.visual)
                .environmentObject(model.transfer.meter)
                .environmentObject(model.library)
                .environmentObject(model.transfer)
                .environmentObject(model.playlists)
                .environmentObject(model.booth)
                .frame(minWidth: 1000, minHeight: 640)
                .tint(Color.brand)
        }
        // The page goes up to the top of the window: no bar over it. The traffic lights and the
        // button that folds the sidebar stay where they are, over it.
        .windowStyle(.hiddenTitleBar)
        // A file opened from the Finder goes to the delegate, and to the player: it is not a reason to
        // show this window, which the player alone keeps out of sight.
        .handlesExternalEvents(matching: [])
        .commands {
            // One window, no documents: nothing to create, save or print.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .printItem) {}
            CommandGroup(replacing: .importExport) {
                PlaylistCommands(model: model, playlists: model.playlists)
            }
            CommandGroup(replacing: .undoRedo) {
                UndoCommands(undo: model.undo)
            }
            CommandMenu(L("Bookmarks")) { BookmarkMenu(player: model.player).disabled(model.launch == .undecided) }
            CommandGroup(replacing: .help) {}
            CommandGroup(after: .windowArrangement) {
                FlyingPlayerCommands(model: model, visual: model.player.visual, booth: model.booth)
            }
            CommandGroup(replacing: .appInfo) {
                Button(L("About TuneMender")) { AboutCredits.show() }
                #if TM_SPARKLE
                UpdateCommands()
                #endif
            }
        }
        // The player beside the clock, when the setting asks for it: the same objects as the
        // detached player, so that its controls are those of the window.
        MenuBarExtra(isInserted: $menuBarPlayer) {
            MenuBarPlayerView()
                .environmentObject(model)
                .environmentObject(model.player)
                .environmentObject(model.player.playhead)
                .environmentObject(model.player.visual)
                .environmentObject(model.library)
                .environmentObject(model.booth)
        } label: {
            MenuBarLabel(player: model.player)
        }
        .menuBarExtraStyle(.window)
        Settings { SettingsView().environmentObject(model).environmentObject(model.player.visual) }
            .windowResizability(.contentSize)
    }
}

/// What the About window says under the name: the slogan, then who made it.
enum AboutCredits {
    @MainActor static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.applicationName: "TuneMender", .credits: text])
    }

    static var text: NSAttributedString {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.paragraphSpacing = 6
        func line(_ string: String, _ font: NSFont, _ colour: NSColor) -> NSAttributedString {
            NSAttributedString(string: string + "\n", attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: centred])
        }
        let text = NSMutableAttributedString()
        text.append(line(L("Play it. Mix it. Watch it. Take it anywhere."), .systemFont(ofSize: 12), .secondaryLabelColor))
        text.append(line(" ", .systemFont(ofSize: 4), .clear))
        text.append(line("Jean-Baptiste DEMONTE", .boldSystemFont(ofSize: 13), .labelColor))
        // The project as a concert: one person holds the baton, the agents play.
        text.append(line(L("Conductor"), .systemFont(ofSize: 12, weight: .medium), NSColor(Color.brand)))
        text.append(line(L("AI agents played every note: none without a score, few on the first take."),
                         .systemFont(ofSize: 11), .secondaryLabelColor))
        // Classic skins name the player they were made for: said, with the trademark of its owner.
        text.append(line(" ", .systemFont(ofSize: 4), .clear))
        text.append(line(L("Classic skins: TuneMender reads the skins made for Winamp. Winamp is a trademark of its owner; TuneMender is an independent project, neither affiliated with nor endorsed by it."),
                         .systemFont(ofSize: 10), .tertiaryLabelColor))
        return text
    }
}

/// Dims what it covers and shows the running job.
struct BusyOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea(edges: [.top, .horizontal])
            ProgressCard()
        }
    }
}

/// The panel of a job, over what it freezes. Once the job is over nothing of it may take a click: a panel
/// taken away while its cover was fading stayed over the window, unseen, and every click went to it.
struct BusyLayer: View {
    let shown: Bool

    var body: some View {
        ZStack { if shown { BusyOverlay().transition(.identity) } }
            .allowsHitTesting(shown)
    }
}

/// Notices stacked in the bottom right corner, the newest at the bottom.
struct ToastStack: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    @EnvironmentObject var booth: Booth

    /// What the bar at the bottom of the window occupies, so that no notice is laid over it.
    private var bottomBar: CGFloat {
        if booth.onAir, !booth.shown { return 164 }
        // The detached player has left the window: nothing is laid over nothing.
        if visual.playerDetached { return 0 }
        if player.current != nil, !visual.expanded || model.isBusy { return 164 }
        return 0
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(model.toasts) { toast in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: toast.kind == .warning ? "exclamationmark.triangle.fill" : toast.kind == .info ? "info.circle.fill" : "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(toast.kind == .warning ? Color.orange : toast.kind == .info ? Color.brand : Color.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.title).font(.callout.weight(.semibold)).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                        if !toast.message.isEmpty { Text(toast.message).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
                        if let action = toast.action, !toast.actionTitle.isEmpty {
                            Button(toast.actionTitle) {
                                model.dismiss(toast)
                                action()
                            }
                            .buttonStyle(.pill)
                            .padding(.top, 4)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .modifier(FloatingCard())
                .contentShape(Rectangle())
                .onTapGesture { model.dismiss(toast) }
                .help(L("Click to close"))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            // Running tasks stay at the bottom; notices pile up above them.
            CoverSearchCard()
            TransferCard()
        }
        // Beside the queue, not over its last rows and its buttons.
        .padding(.trailing, 18 + (visual.expanded ? 0 : visual.queueWidth))
        // Above the bar of the player or of the booth when either is shown.
        .padding(.bottom, 18 + bottomBar)
        .animation(.spring(duration: 0.3), value: model.toasts)
    }
}

/// A field of a row of tracks: under the pointer it shows that it can be typed in.
struct EditableCell: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content.padding(.horizontal, 5).padding(.vertical, 3)
            .background(Color.primary.opacity(shown ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            // The text stays where the head of its column is.
            .padding(.horizontal, -5)
    }
}

/// The page of the drive while albums are sent to it: shown, but nothing in it answers.
struct DriveLock<Content: View>: View {
    @EnvironmentObject var transfer: TransferQueue
    @EnvironmentObject var model: AppModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            if transfer.isActive {
                Notice(symbol: "lock.fill", text: L("Sending in progress: the drive is locked until it ends."),
                       actionTitle: L("Stop")) { model.stopTransfer() }
                    .padding(.horizontal, 24).padding(.top, 12)
            }
            content()
                .disabled(transfer.isActive)
                .opacity(transfer.isActive ? 0.5 : 1)
        }
        .animation(.easeOut(duration: 0.2), value: transfer.isActive)
    }
}

enum Drops {
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff", "bmp"]

    /// Resolves the file URLs of a drop, then calls back on the main thread.
    static func urls(from providers: [NSItemProvider], preserveOrder: Bool = false, completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls = [URL?](repeating: nil, count: providers.count)
        for (index, provider) in providers.enumerated() where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let direct = item as? URL { url = direct }
                if let url { lock.lock(); urls[index] = url; lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let files = urls.compactMap { $0 }
            let sorted = preserveOrder ? files : files.sorted { $0.path < $1.path }
            Task { @MainActor in completion(sorted) }
        }
    }

    static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }

    /// What a drop zone accepts: files from the Finder, and images, links or page fragments dragged from a browser.
    static let types: [UTType] = [.fileURL, .image, .url, .text, .html]

    /// True when the drop carries no file, only an image or a link (a drag from a web page).
    static func isWebImage(_ providers: [NSItemProvider]) -> Bool {
        // A browser drag can claim a file URL that is in fact a web address: the pasteboard tells.
        let dragged = snapshot()
        if dragged.files.isEmpty, !dragged.links.isEmpty || dragged.image != nil { return true }
        return !providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    }

    static func isDecodable(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 0 && CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    private static func data(_ provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in continuation.resume(returning: data) }
        }
    }

    private static func item(_ provider: NSItemProvider, _ type: String) async -> NSSecureCoding? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in continuation.resume(returning: item) }
        }
    }

    private static func url(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL { return url }
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        if let text = item as? String { return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// Web addresses a page fragment points to: the pictures first, then a bare address.
    static func links(inText text: String) -> [URL] {
        var found: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"<img[^>]*?\ssrc\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                if let group = Range(match.range(at: 1), in: text) {
                    found.append(String(text[group]).replacingOccurrences(of: "&amp;", with: "&"))
                }
            }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace) { found.append(trimmed) }
        return found.compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    private static func download(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("TuneMender/0.1", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Image bytes of a drop, trying in turn: an image file, the web address of the picture
    /// (full size, where the dragged image data is often a preview), then the image data itself.
    /// What the system drag pasteboard holds, read while the drop is still in progress.
    /// Browsers put the picture's address there even when the item provider only exposes a file promise.
    struct Snapshot {
        var links: [URL] = []
        var files: [URL] = []
        var image: Data?
        var types: [String] = []
    }

    static func snapshot() -> Snapshot {
        let board = NSPasteboard(name: .drag)
        var result = Snapshot()
        for item in board.pasteboardItems ?? [] {
            result.types += item.types.map(\.rawValue)
            for type in [NSPasteboard.PasteboardType.fileURL, .URL] {
                guard let text = item.string(forType: type), let url = URL(string: text) else { continue }
                if url.isFileURL { result.files.append(url) } else { result.links += links(inText: url.absoluteString) }
            }
            for type in [NSPasteboard.PasteboardType.html, .string] {
                if let text = item.string(forType: type) { result.links += links(inText: text) }
            }
            if result.image == nil {
                for type in [NSPasteboard.PasteboardType("public.jpeg"), .png, .tiff] {
                    if let data = item.data(forType: type), isDecodable(data) { result.image = data; break }
                }
            }
        }
        return result
    }

    private static let logger = Logger(subsystem: "TuneMender", category: "drop")

    static func imageData(from providers: [NSItemProvider], snapshot: Snapshot) async -> Data? {
        let offered = providers.map { $0.registeredTypeIdentifiers.joined(separator: ",") }.joined(separator: " | ")
        logger.log("drop providers: \(offered, privacy: .public) ; pasteboard: \(snapshot.types.joined(separator: ","), privacy: .public) ; links: \(snapshot.links.count) files: \(snapshot.files.count) image: \(snapshot.image != nil)")
        for file in snapshot.files {
            if let data = try? Data(contentsOf: file), isDecodable(data) { return data }
        }
        var links: [URL] = snapshot.links
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = url(from: await item(provider, UTType.fileURL.identifier)), url.isFileURL,
               let data = try? Data(contentsOf: url), isDecodable(data) {
                return data
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = url(from: await item(provider, UTType.url.identifier)), !url.isFileURL {
                links += Drops.links(inText: url.absoluteString)
            }
            for type in [UTType.html, UTType.utf8PlainText, UTType.plainText] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                if let data = await data(provider, type.identifier),
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) {
                    links += Drops.links(inText: text)
                }
            }
        }
        var seen: Set<URL> = []
        for link in links where seen.insert(link).inserted {
            if let data = await download(link), isDecodable(data) { return data }
        }
        for provider in providers {
            for type in provider.registeredTypeIdentifiers where UTType(type)?.conforms(to: .image) == true {
                if let data = await data(provider, type), isDecodable(data) { return data }
            }
        }
        if let image = snapshot.image { return image }
        logger.log("drop: no image found among \(links.count) link(s)")
        return nil
    }

    /// Must be called from the drop handler itself, while the drag pasteboard still holds the drop.
    static func imageData(from providers: [NSItemProvider], completion: @escaping @MainActor (Data?) -> Void) {
        let snapshot = snapshot()
        Task {
            let data = await imageData(from: providers, snapshot: snapshot)
            await MainActor.run { completion(data) }
        }
    }
}

extension Severity {
    var color: Color {
        switch self {
        case .blocking: return .red
        case .warning: return .orange
        case .info: return .gray
        case .ok: return .green
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var visual: Visual
    @EnvironmentObject var playlists: Playlists
    @EnvironmentObject var booth: Booth
    @Environment(\.openSettings) private var openSettings
    @State private var dropTargeted = false

    var body: some View {
        content
        // The window stays out of sight until the launch is decided, and goes away when it is solo.
        .background(MainWindowGate(model: model))
        // No blue ring around the button that has the keyboard.
        .focusEffectDisabled()
        // The flying player follows the two reasons to have it: detached, or alone.
        .onAppear { visual.syncFlyingPlayer() }
        .onChange(of: visual.playerDetached) { _, _ in visual.syncFlyingPlayer() }
        .onChange(of: visual.solo) { _, _ in visual.syncFlyingPlayer() }
        .onChange(of: visual.flyingOnTop) { _, _ in visual.flyingPlayer?.applyTopLevel() }
        #if DEBUG
        // For screen captures while developing: TUNEMENDER_SHOW=settings:car opens that section,
        // TUNEMENDER_OPEN=<folder> opens that folder.
        .task {
            let environment = ProcessInfo.processInfo.environment
            if let folder = environment["TUNEMENDER_OPEN"] { model.open(URL(fileURLWithPath: folder)) }
            // TUNEMENDER_SNAP=<file.png> draws the window into that file after TUNEMENDER_SNAP_AFTER seconds (7) and
            // quits: a look at a page that needs no screen, so it works while the display sleeps.
            if let path = environment["TUNEMENDER_SNAP"] {
                // TUNEMENDER_SIZE=1500x900 gives the window that size first: some parts fold in a small one.
                let size = (environment["TUNEMENDER_SIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
                if size.count == 2, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                    window.setContentSize(NSSize(width: size[0], height: size[1]))
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64((Double(environment["TUNEMENDER_SNAP_AFTER"] ?? "") ?? 7) * 1_000_000_000))
                    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
                       let view = window.contentView?.superview ?? window.contentView,
                       let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: image)
                        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                    exit(0)
                }
            }
            if let wanted = environment["TUNEMENDER_SHOW"], wanted.hasPrefix("settings:") {
                UserDefaults.standard.set(String(wanted.dropFirst(9)), forKey: SettingsPane.key)
                openSettings()
            }
            if environment["TUNEMENDER_SHOW"] == "about" { AboutCredits.show() }
            if environment["TUNEMENDER_SHOW"] == "detail" {
                // Opens the second album of the folder once it is read.
                for _ in 0..<40 where model.albums.isEmpty || model.isBusy { try? await Task.sleep(nanoseconds: 250_000_000) }
                model.selection = model.visibleAlbums.dropFirst().first?.id
            }
            if let wanted = environment["TUNEMENDER_SHOW"], wanted.hasPrefix("fixall") {
                // Asks to fix everything once the folder is read; "fixall!" also confirms.
                for _ in 0..<40 where model.albums.isEmpty || model.isBusy { try? await Task.sleep(nanoseconds: 250_000_000) }
                model.fixAll()
                if wanted.hasSuffix("!"), let asked = model.confirmation { model.confirm(asked, typed: nil) }
            }
            // Files handed over as if they had been dropped on the window, to check what a drop shows.
            if let dropped = environment["TUNEMENDER_OFFER"] {
                // TUNEMENDER_OFFER_AFTER=<seconds> hands them over once the window is settled, as a real drop does.
                let files = dropped.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
                if let late = environment["TUNEMENDER_OFFER_AFTER"].flatMap({ UInt64($0) }) {
                    Task { try? await Task.sleep(nanoseconds: late * 1_000_000_000); _ = model.player.visual.offer(files) }
                } else { _ = model.player.visual.offer(files) }
            }
            if let wanted = environment["TUNEMENDER_SHOW"], wanted.hasPrefix("stage") || wanted.hasPrefix("large") || wanted.hasPrefix("panel") {
                // "stage:<scene>" plays the first album and shows that scene over the window (not in full
                // screen); "stage+" opens the choice of scenes; "large" opens the large player.
                for _ in 0..<60 where model.library.albums.isEmpty && model.albums.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                if let album = model.library.albums.first { model.player.play(in: album, cover: model.library.image(album.coverHash)) }
                else if let album = model.visibleAlbums.first { model.player.play(in: album) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                model.player.seek(to: 40)
                let parts = wanted.split(separator: ":")
                if parts.count > 1 { model.player.visual.sceneID = String(parts[1]) }
                // "panel" opens a panel beside the window, "panel+" a second one in full screen.
                if wanted.hasPrefix("panel") {
                    model.player.visual.newPanel()
                    if wanted.hasPrefix("panel+") { model.player.visual.newPanel(); if let id = model.player.visual.panels.last?.id { model.player.visual.setFull(id, true) } }
                }
                else if wanted.hasPrefix("large") { model.player.visual.expanded = true }
                else { model.player.visual.setStage(true, windowed: true) }
                if wanted.hasPrefix("stage+") { model.player.visual.picker = true }
            }
            if let wanted = environment["TUNEMENDER_SHOW"], wanted.hasPrefix("booth") {
                // "booth" opens the mixing booth with a list on each deck, both playing; "booth:<skin>" in that skin.
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if model.library.albums.isEmpty { model.library.refresh() }
                for _ in 0..<160 where model.library.albums.count < 3 { try? await Task.sleep(nanoseconds: 250_000_000) }
                let parts = wanted.split(separator: ":")
                if parts.count > 1 { model.booth.skinID = String(parts[1]) }
                let albums = model.library.albums.sorted { $0.title < $1.title }
                // TUNEMENDER_BOOTH_MODE=advanced|simple, _SHARE=0.3 for the part of the height under the decks, _LOWER=0 to hide it, _WINDOW=1280x800, _EMPTY for bare decks, _FX for an effect and a filter set.
                if let mode = environment["TUNEMENDER_BOOTH_MODE"] { model.booth.simple = mode != "advanced" }
                model.booth.lowerShare = environment["TUNEMENDER_BOOTH_SHARE"].flatMap(Double.init)
                if let lower = environment["TUNEMENDER_BOOTH_LOWER"] { model.booth.libraryShown = lower != "0"; model.booth.libraryForced = false }
                if let size = environment["TUNEMENDER_BOOTH_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
                   let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                    window.setFrame(NSRect(x: 40, y: 60, width: size[0], height: size[1]), display: true)
                }
                model.booth.shown = true
                if environment["TUNEMENDER_BOOTH_EMPTY"] != nil { return }
                if let first = albums.dropFirst().first { model.booth.decks[0].add(first.tracks) }
                // _REAL puts the first album, real music in the test collection, on deck B.
                let real = environment["TUNEMENDER_BOOTH_REAL"] != nil
                if let second = real ? albums.first : albums.dropFirst(2).first ?? albums.first { model.booth.decks[1].add(second.tracks) }
                if environment["TUNEMENDER_BOOTH_FX"] != nil { model.booth.decks[0].filter = -0.4; model.booth.decks[0].low = 0; model.booth.effects[0].on = true }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                model.booth.decks[0].seek(to: 21); model.booth.decks[1].seek(to: real ? 75 : 9.4)
                // _FROZEN leaves both decks loaded and stopped at a fixed place, with marks, a filter, an effect and
                // the key lock lit: a picture that is the same at every launch, to compare skins pixel by pixel.
                if environment["TUNEMENDER_BOOTH_FROZEN"] != nil {
                    model.booth.decks[0].marks[0] = 22.4; model.booth.decks[0].marks[2] = 24.8; model.booth.decks[1].marks[1] = 80
                    model.booth.decks[0].filter = -0.4; model.booth.decks[1].keylock = true; model.booth.effects[0].on = true
                    return
                }
                model.booth.decks[0].play()
                if environment["TUNEMENDER_BOOTH_B"] != nil { model.booth.decks[1].play() }
                model.booth.decks[0].marks[0] = 22.4; model.booth.decks[0].marks[2] = 24.8
                if environment["TUNEMENDER_BOOTH_CD"] != nil { model.booth.decks[1].vinyl = false }
                if environment["TUNEMENDER_BOOTH_HIDE"] != nil { model.booth.shown = false }
                if environment["TUNEMENDER_BOOTH_AUTO"] != nil { model.booth.decks[0].seek(to: 52); model.booth.auto = true }
                if environment["TUNEMENDER_BOOTH_HINT"] != nil {
                    HintCenter.shared.shown = (HintText(title: L("Cue: the starting point"), what: L("The place the track starts from. Stopped elsewhere, a press sets it here. Stopped on it, the track plays for as long as you hold. While it plays, a press goes back to it and stops."),
                                                        how: L("It is how a track is made ready: find its first beat, press Cue, and Play will start it right there."), key: BoothKeys.name(.cueA, in: model.booth.keymap)), CGRect(x: 150, y: 520, width: 64, height: 48))
                }
                if environment["TUNEMENDER_BOOTH_PHASE"] != nil {
                    // The same track on both decks, Sync lit on B, and B pushed 40 ms away three times: what is left of the gap is told.
                    let booth = model.booth, a = booth.decks[0], b = booth.decks[1]
                    if let first = albums.dropFirst().first { b.put(first.tracks, option: true) }
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    a.seek(to: 5); b.seek(to: 5); a.play(); b.play()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    // Checked with the correction on, whatever was chosen in the settings, and put back as it was.
                    let chosen = booth.follows
                    booth.follows = true
                    b.sync()
                    var held = true
                    for round in 1...6 {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                        b.seek(to: b.status.position - 0.040)
                        try? await Task.sleep(nanoseconds: 8_000_000_000)
                        // Nothing to measure is a failure too: a track that ended or a tempo that was not found proves nothing.
                        guard let gap = b.follow.gap else { print("BOOTH PHASE \(round): nothing to measure"); held = false; continue }
                        if abs(gap) > 0.008 || b.syncState != .locked { held = false }
                        print(String(format: "BOOTH PHASE %d: %.1f ms left, state %@", round, gap * 1000, "\(b.syncState)"))
                    }
                    booth.follows = chosen
                    print(held ? "BOOTH PHASE: held through 6 pushes of 40 ms" : "BOOTH PHASE FAILED")
                    fflush(stdout)
                    if !held { exit(1) }
                }
                if environment["TUNEMENDER_BOOTH_CHECK"] != nil {
                    // What is shown must never change what is heard: every way of showing the booth is gone through, and the sound settings compared.
                    let booth = model.booth
                    booth.decks[0].gain = 1.3; booth.decks[0].filter = -0.4; booth.decks[1].low = 0.2; booth.decks[1].keylock = true; booth.mix.crossfader = 0.3; booth.effects[1].on = true
                    let sound = { @MainActor () -> String in "\(booth.engine.settings(0))|\(booth.engine.settings(1))|\(booth.engine.settings)|\(booth.effects)" }
                    let before = sound()
                    var same = true
                    for simple in [true, false] {
                        for scale in [0.85, 1, 1.25, 1.5] {
                            booth.simple = simple; booth.lowerShare = scale / 3; booth.libraryShown.toggle(); booth.listShown[0].toggle(); booth.hints.toggle(); booth.span = scale * 8
                            try? await Task.sleep(nanoseconds: 150_000_000)
                            if sound() != before { same = false }
                        }
                    }
                    print(same ? "BOOTH CHECK: sound settings unchanged through \(8) displays" : "BOOTH CHECK FAILED: the display changed the sound")
                    print("BOOTH DROPOUTS: \(booth.audio.dropouts)")
                    fflush(stdout)
                    // Told to whoever runs the check, not only to whoever reads it.
                    if !same { exit(1) }
                }
            }
            #if DEBUG
            if let script = environment["TUNEMENDER_DO"] { await DebugScript.run(script, model: model) }
            #endif
            if environment["TUNEMENDER_ACTIONS"] != nil {
                // How long the things one does take, on whatever collection is there: a track started, the next
                // one asked, a place sought, a track put on a deck. TUNEMENDER_PANELS as below.
                let visual = model.player.visual, booth = model.booth, player = model.player
                for _ in 0..<240 where model.library.albums.count < 3 { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                // A number given starts further in the collection: files the system has not read yet.
                let shift = environment["TUNEMENDER_ACTIONS"].flatMap(Int.init) ?? 0
                let all = model.library.albums.filter { $0.tracks.count >= 4 }
                let albums = Array(all.dropFirst(shift % max(1, all.count)) + all.prefix(shift % max(1, all.count)))
                print("ACTIONS albums \(model.library.albums.count), tracks \(model.library.tracks.count)")
                @MainActor func wait(_ what: String, limit: Double = 30, until done: @MainActor () -> Bool) async -> Double {
                    let began = CACurrentMediaTime()
                    while !done(), CACurrentMediaTime() - began < limit { try? await Task.sleep(nanoseconds: 2_000_000) }
                    let took = (CACurrentMediaTime() - began) * 1000
                    print(String(format: "ACTIONS @%.0f %@: %.0f ms", CACurrentMediaTime() * 1000, what, took)); fflush(stdout)
                    return took
                }
                do {
                    // What naming the file of every track costs, as it was done (the disk asked) and as it is now.
                    let some = Array(model.library.tracks.prefix(2000))
                    var began = CACurrentMediaTime()
                    var count = some.reduce(0) { $0 + URL(fileURLWithPath: $1.path).path.count }
                    let asking = (CACurrentMediaTime() - began) * 1000
                    began = CACurrentMediaTime()
                    count += some.reduce(0) { $0 + $1.url.path.count }
                    print(String(format: "ACTIONS naming 2000 tracks: %.0f ms asking the disk, %.1f ms without (%d)", asking, (CACurrentMediaTime() - began) * 1000, count))
                }
                Measure.shared.start()
                for round in 0..<2 {
                    let screens = visual.screenNames
                    if round == 1 {
                        for (index, letter) in (environment["TUNEMENDER_PANELS"] ?? "ff").enumerated() where !screens.isEmpty {
                            visual.newPanel(onScreen: screens[index % screens.count].id, full: letter == "f")
                            try? await Task.sleep(nanoseconds: 600_000_000)
                        }
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                    let tag = round == 0 ? "no panel" : "\(visual.panels.count) panels"
                    Measure.shared.reset()
                    for pick in 0..<4 where !albums.isEmpty {
                        let album = albums[(pick * 97 + round * 31) % albums.count]
                        let megabytes = Double(album.tracks[0].size) / 1e6
                        player.play(in: album, cover: nil)
                        _ = await wait(String(format: "[%@] player: album started (%.0f MB %@)", tag, megabytes, (album.tracks[0].path as NSString).pathExtension)) { player.isPlaying && player.currentTime > 0.02 }
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        let before = player.current?.url
                        player.next()
                        _ = await wait("[\(tag)] player: next track at once") { player.current?.url != before && player.isPlaying && player.currentTime > 0.02 }
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        let again = player.current?.url
                        player.next()
                        _ = await wait("[\(tag)] player: next track after 2.5 s") { player.current?.url != again && player.isPlaying && player.currentTime > 0.02 }
                        player.seek(to: 60)
                        _ = await wait("[\(tag)] player: seek") { abs(player.currentTime - 60) < 2 }
                    }
                    print("ACTIONS [\(tag)] player " + Measure.shared.report(over: 1)); Measure.shared.reset()
                    booth.shown = true
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    for pick in 0..<4 where !albums.isEmpty {
                        let album = albums[(pick * 53 + 11 + round * 17) % albums.count], deck = booth.decks[pick % 2]
                        deck.put([album.tracks[1]], option: true)
                        _ = await wait(String(format: "[%@] booth: track playable on %@ (%.0f MB %@)", tag, deck.letter, Double(album.tracks[1].size) / 1e6, (album.tracks[1].path as NSString).pathExtension)) { deck.status.loaded }
                        deck.play()
                        _ = await wait("[\(tag)] booth: play heard") { deck.status.position > 0.02 }
                        _ = await wait("[\(tag)] booth: whole track read", limit: 90) { !deck.loading }
                        deck.seek(to: 90)
                        _ = await wait("[\(tag)] booth: seek") { abs(deck.status.position - 90) < 2 }
                    }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    let timing = booth.audio.takeTiming()
                    print("ACTIONS [\(tag)] booth " + Measure.shared.report(over: 1))
                    print(String(format: "ACTIONS [%@] booth sound: computing max %.3f ms of %.2f, call late by up to %.2f ms at @%.0f, %.0f calls late by more than 3 ms of %.0f, over budget %d", tag, timing.longest, timing.budget, timing.lateness, timing.lateAt, timing.lateCalls, timing.calls, booth.audio.dropouts))
                    booth.decks.forEach { $0.pause() }
                    booth.shown = false
                }
                fflush(stdout)
                exit(0)
            }
            if environment["TUNEMENDER_CHURN"] != nil {
                // Going about the collection as one does, a track playing: how long each move keeps the window busy.
                let store = model.library, player = model.player
                // The collection shown, as after a click on it in the sidebar.
                if store.activeID == nil { store.activeID = store.connected.first?.id }
                for _ in 0..<240 where store.albums.count < 3 { try? await Task.sleep(nanoseconds: 250_000_000) }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                let albums = store.albums.filter { $0.tracks.count >= 4 }
                if let first = albums.first { player.play(in: first, cover: nil) }
                for (index, letter) in (environment["TUNEMENDER_PANELS"] ?? "").enumerated() where !player.visual.screenNames.isEmpty {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    player.visual.newPanel(onScreen: player.visual.screenNames[index % player.visual.screenNames.count].id, full: letter == "f")
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                Measure.shared.start()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                @MainActor func move(_ what: String, _ act: @MainActor () -> Void) async {
                    Measure.shared.reset()
                    let began = CACurrentMediaTime()
                    act()
                    let inside = (CACurrentMediaTime() - began) * 1000
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    print(String(format: "CHURN %@: %.0f ms in the call — ", what, inside) + Measure.shared.report(over: 1.2)); fflush(stdout)
                }
                await move("nothing, a track playing") {}
                await move("artists") { store.mode = LibraryMode.allCases[1] }
                await move("genres") { store.mode = LibraryMode.allCases[2] }
                await move("years") { store.mode = LibraryMode.allCases[3] }
                await move("folders") { store.mode = LibraryMode.allCases[4] }
                await move("composers") { store.mode = LibraryMode.allCases[5] }
                await move("albums") { store.mode = LibraryMode.allCases[0] }
                await move("search for 'a'") { store.search = "a" }
                await move("search for 'love'") { store.search = "love" }
                // Typed as one types: a letter at a time, each one drawing the results again.
                print("CHURN \(store.albums.count) albums, \(store.albums.reduce(0) { $0 + $1.tracks.count }) tracks")
                let typed = environment["TUNEMENDER_TYPED"] ?? "david guetta"
                for end in typed.indices {
                    await move("typed '\(typed[...end])'") { store.search = String(typed[...end]) }
                }
                // The results left alone, then scrolled as a wheel does: what they cost while nothing is typed.
                @MainActor func scroll(_ what: String) async {
                    func views(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(views) }
                    let all = NSApp.windows.compactMap(\.contentView).flatMap(views)
                    guard let pane = all.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return }
                    Measure.shared.reset()
                    for step in 0..<150 {
                        let far = max(0, (pane.documentView?.frame.height ?? 0) - pane.contentView.bounds.height)
                        let y = min(far, CGFloat(step < 75 ? step : 150 - step) * 30)
                        pane.contentView.scroll(to: NSPoint(x: 0, y: y))
                        pane.reflectScrolledClipView(pane.contentView)
                        try? await Task.sleep(nanoseconds: 16_000_000)
                    }
                    print("CHURN \(what): " + Measure.shared.report(over: 2.4)); fflush(stdout)
                }
                // The same with the events of a real wheel, the pointer said to be over the results (it is
                // not moved): what hovering and the scrolling of AppKit add.
                @MainActor func wheel(_ what: String) async {
                    func views(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(views) }
                    let all = NSApp.windows.compactMap(\.contentView).flatMap(views)
                    guard let pane = all.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                          let window = pane.window, let screen = NSScreen.screens.first else { return }
                    let inWindow = pane.convert(NSPoint(x: pane.bounds.midX, y: pane.bounds.midY), to: nil)
                    let onScreen = window.convertPoint(toScreen: inWindow)
                    let place = CGPoint(x: onScreen.x, y: screen.frame.maxY - onScreen.y)
                    let from = pane.contentView.bounds.origin.y
                    if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: place, mouseButton: .left) {
                        move.postToPid(getpid())
                    }
                    Measure.shared.reset()
                    for step in 0..<200 {
                        if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step < 100 ? -24 : 24, wheel2: 0, wheel3: 0) {
                            event.location = place
                            event.postToPid(getpid())
                        }
                        try? await Task.sleep(nanoseconds: 12_000_000)
                    }
                    print("CHURN \(what) (moved \(Int(pane.contentView.bounds.origin.y - from)), \(Int(from))): " + Measure.shared.report(over: 2.4)); fflush(stdout)
                }
                if let held = environment["TUNEMENDER_HELD"] {
                    await move("search '\(held)'") { store.search = held }
                    await move("search held") {}
                    await move("search held") {}
                    await scroll("results scrolled")
                    await scroll("results scrolled again")
                    await wheel("results wheeled")
                    await wheel("results wheeled again")
                    await move("search emptied") { store.search = "" }
                    await scroll("grid scrolled")
                    await scroll("grid scrolled again")
                    exit(0)
                }
                await move("search emptied") { store.search = "" }
                await move("an album opened") { store.openAlbum = albums.dropFirst(5).first?.id }
                await move("back to the grid") { store.openAlbum = nil }
                await move("the queue unfolded") { player.visual.queueShown = true }
                await move("shuffle of the whole collection") { player.play(tracks: store.albums.flatMap(\.tracks), id: "shuffle", name: "all", cover: nil, shuffled: true, mixed: true) }
                await move("next track in the shuffle") { player.next() }
                await move("the queue folded with 18 000 tracks queued") { player.visual.queueShown = false }
                await move("the booth opened") { model.booth.open() }
                await move("the booth closed") { model.booth.shown = false }
                exit(0)
            }
            if let seconds = environment["TUNEMENDER_MEASURE"].flatMap(Double.init) {
                // What the sound thread, the main thread and the scenes measure of themselves, told after so many
                // seconds. TUNEMENDER_PANELS: a letter a panel, "w" in a window, "f" filling a screen, each on the
                // next screen; TUNEMENDER_SCENE names the scene; TUNEMENDER_KEYLOCK locks the key of both decks.
                let visual = model.player.visual, booth = model.booth
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let scene = environment["TUNEMENDER_SCENE"] { visual.sceneID = scene }
                if environment["TUNEMENDER_KEYLOCK"] != nil { booth.decks.forEach { $0.keylock = true } }
                // TUNEMENDER_PHONES_NAME (with TUNEMENDER_BOOTH_PHONES): the headphones on the output whose name holds
                // this, and deck B sent there.
                if let name = environment["TUNEMENDER_PHONES_NAME"], let device = booth.devices.first(where: { $0.outputs > 0 && $0.name.contains(name) }) {
                    booth.phonesDevice = device.uid; booth.decks[1].pfl = true
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    print("MEASURE headphones on \(device.name), on \(booth.phonesOn), running \(booth.audio.phonesRunning)")
                }
                let screens = visual.screenNames
                for (index, letter) in (environment["TUNEMENDER_PANELS"] ?? "").enumerated() where !screens.isEmpty {
                    visual.newPanel(onScreen: screens[index % screens.count].id, full: letter == "f")
                    try? await Task.sleep(nanoseconds: 600_000_000)
                }
                Measure.shared.start()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                var base = mach_timebase_info_data_t(); mach_timebase_info(&base)
                let toMilliseconds = Double(base.numer) / Double(base.denom) / 1e6
                Measure.shared.reset(); _ = booth.audio.takeTiming(); _ = booth.engine.takeWaits()
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
                let over = booth.audio.dropouts
                let timing = booth.audio.takeTiming(), waits = booth.engine.takeWaits()
                print("MEASURE " + Measure.shared.report(over: seconds))
                print(String(format: "MEASURE sound: %.0f calls of %.2f ms, computing mean %.3f max %.3f ms, call late by up to %.2f ms, lock waited max %.3f total %.2f ms, panels %d, scene %@, screens %d",
                             timing.calls, timing.budget, timing.calls > 0 ? timing.total / timing.calls : 0, timing.longest, timing.lateness,
                             Double(waits.most) * toMilliseconds, Double(waits.total) * toMilliseconds, visual.panels.count, visual.sceneID, screens.count))
                if timing.listens > 0 {
                    print(String(format: "MEASURE headphones: %.0f calls, sound waiting for them %.0f ms on average (least %.0f, most %.0f), ran dry %.0f times, threw sound away %.0f times",
                                 timing.listens, timing.waitingTotal / timing.listens / 48, timing.waitingLeast / 48, timing.waitingMost / 48, timing.dry, timing.thrown))
                }
                print("MEASURE over budget: \(over) — playing: player \(model.player.isPlaying), decks \(booth.decks.map(\.playing))")
                fflush(stdout)
                exit(0)
            }
            // The two lists the app keeps itself, as they are in the data folder.
            if environment["TUNEMENDER_SHOW"] == "favorites" { model.playlists.open = Listening.favoritesID }
            if environment["TUNEMENDER_SHOW"] == "history" { model.playlists.open = Listening.historyID }
            if let place = environment["TUNEMENDER_PLAY"].flatMap(Int.init) {
                // With one of the two above: plays the list shown from that line, once the files are known.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if let list = model.playlists.playlist(model.playlists.open), list.entries.indices.contains(place) {
                    model.playlists.play(list, from: list.entries[place])
                }
            }
            if environment["TUNEMENDER_SHOW"] == "playlist" {
                // Makes a playlist of the whole collection, shows it and plays it.
                for _ in 0..<60 where model.library.albums.count < 2 { try? await Task.sleep(nanoseconds: 250_000_000) }
                if model.playlists.all.isEmpty { model.playlists.create(with: model.library.albums.flatMap(\.tracks), named: "Saturday night") }
                model.playlists.open = model.playlists.all.first?.id
                if let list = model.playlists.all.first { model.playlists.play(list, from: list.entries.dropFirst(2).first) }
            }
            if let wanted = environment["TUNEMENDER_SHOW"], wanted.hasPrefix("page:") {
                // "page:album", "page:artist", "page:artists", "page:genres", "page:player": that page of the collection,
                // with something playing and a playlist in the column so that every part of the window has content.
                for _ in 0..<60 where model.library.albums.count < 2 { try? await Task.sleep(nanoseconds: 250_000_000) }
                if model.playlists.all.isEmpty {
                    model.playlists.create(with: model.library.albums.flatMap(\.tracks), named: "Saturday night")
                    model.playlists.create(with: Array(model.library.albums.flatMap(\.tracks).prefix(3)), named: "Road trip")
                    model.playlists.open = nil
                }
                if let album = model.library.albums.first { model.player.play(in: album, cover: model.library.image(album.coverHash)) }
                switch wanted.dropFirst(5) {
                case "album": model.library.openAlbum = model.library.albums.first?.id
                case "artist": model.library.openArtist = model.library.artists.first?.id
                case "artists": model.library.mode = .artists
                case "genres": model.library.mode = .genres
                case "years": model.library.mode = .years
                case "folders": model.library.mode = .folders
                case "composers": model.library.mode = .composers
                case "player": model.player.visual.queueShown = true
                default: break
                }
            }
            if environment["TUNEMENDER_SHOW"] == "play" {
                // Starts the first album with a cover once the folder is read.
                for _ in 0..<40 where model.albums.isEmpty || model.isBusy { try? await Task.sleep(nanoseconds: 250_000_000) }
                if let album = model.visibleAlbums.first(where: { model.thumbnails[$0.folder] != nil }) {
                    model.player.play(album.tracks.dropFirst().first, in: album)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    model.player.seek(to: 47)
                }
            }
        }
        #endif
    }

    private var content: some View {
        Group {
            if model.source == nil, library.connected.isEmpty, model.player.current == nil { WelcomeView() } else {
                VStack(spacing: 0) {
                    // A job that only reads leaves the player bar free: pause, next, previous still work.
                    // What lies under the panel is frozen; the panel itself and the player bar are not.
                    splitView
                }
                // The booth takes the whole window; what it plays goes on when it is left.
                .overlay { if booth.shown { BoothView().transition(.opacity) } }
                .animation(.easeInOut(duration: 0.2), value: booth.shown)
                // A scene in full screen covers everything, the sidebar and the bar of the player included.
                .overlay { if visual.stage { VisualStage().transition(.opacity) } }
                .animation(.easeInOut(duration: 0.25), value: visual.stage)
            }
        }
            .buttonStyle(.pill)
            .overlay { dropHighlight }
            .onDrop(of: Drops.types, isTargeted: $dropTargeted, perform: handleDrop)
            .modifier(SheetsModifier())
            // Going to an album or an artist leaves the page of a playlist.
            .onChange(of: library.openAlbum) { _, album in if album != nil { playlists.open = nil } }
            .onChange(of: library.openArtist) { _, artist in if artist != nil { playlists.open = nil } }
    }

    /// The two columns, and below them the bar of the player or of the booth, across the whole window.
    private var splitView: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView().navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
                    .disabled(model.isBusy)
            } detail: {
                GeometryReader { area in
                    HStack(spacing: 0) {
                        // The page gives way: a wide header never pushes the queue out of the window.
                        page
                            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                            .disabled(model.isBusy)
                            .overlay { BusyLayer(shown: model.progress?.keepsPlaying == true) }
                        if showsQueueColumn {
                            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
                            QueueColumn(forcedCollapsed: area.size.width < 900)
                                .layoutPriority(1)
                                // A job that leaves the music playing keeps the queue usable; a job
                                // that writes or deletes blocks it.
                                .disabled(model.isBusy && model.progress?.keepsPlaying != true)
                        }
                    }
                }
            }
            bottomBar
        }
        .animation(.spring(duration: 0.38, bounce: 0.12), value: showsPlayerBar)
        .animation(.spring(duration: 0.38, bounce: 0.12), value: showsBoothBar)
    }

    /// The bar shows while a track is loaded, unless the large player has the page. During a job it
    /// comes back, as the page under the panel is frozen.
    private var showsPlayerBar: Bool {
        // Detached, the player leaves the window: the bar goes down and the page takes its height.
        if visual.playerDetached { return false }
        return !booth.onAir && player.current != nil && (!visual.expanded || model.isBusy)
    }

    private var showsBoothBar: Bool { booth.onAir && !booth.shown }

    @ViewBuilder private var bottomBar: some View {
        if showsPlayerBar {
            PlayerBar()
                .transition(.move(edge: .bottom))
                .disabled(model.progress?.keepsPlaying == false)
        } else if showsBoothBar {
            BoothBar()
                .transition(.move(edge: .bottom))
                .disabled(model.progress?.keepsPlaying == false)
        }
    }

    /// The queue is at the right of every page, but not of the welcome screen (either path that
    /// shows it), and not under the large player.
    private var showsQueueColumn: Bool {
        // The detached player carries the queue in its own module.
        if visual.playerDetached { return false }
        if visual.expanded { return false }
        if model.source == nil, library.connected.isEmpty { return false }
        if model.source == nil, library.active == nil, playlists.playlist(playlists.open) == nil { return false }
        return true
    }

    /// The page chosen in the left column.
    @ViewBuilder private var page: some View {
        Group {
            if visual.expanded, model.player.current != nil {
                NowPlayingView()
            } else if let list = playlists.playlist(playlists.open) {
                PlaylistPage(list: list).id(list.id)
            } else if let active = library.active {
                if let album = library.albums.first(where: { $0.id == library.openAlbum }) {
                    LibraryAlbumPage(album: album).id(album.id)
                } else if let artist = library.artists.first(where: { $0.id == library.openArtist }) {
                    LibraryArtistPage(artist: artist).id(artist.id)
                } else if library.mode == .genres, library.search.isEmpty, let genre = library.genreFilter {
                    LibraryGenrePage(genre: genre).id(genre)
                } else if library.mode == .years, library.search.isEmpty, let decade = library.decadeFilter,
                          library.decades.contains(where: { $0.decade == decade.decadeValue }) {
                    LibraryDecadePage(choice: decade).id(decade.id)
                } else if library.mode == .folders, library.search.isEmpty, let path = library.folderFilter,
                          LibraryFolders.folder(at: path, in: library.folderTrees) != nil {
                    LibraryFolderPage(path: path).id(path)
                } else if library.mode == .composers, library.search.isEmpty, let composer = library.composerFilter,
                          library.composers.contains(where: { $0.id == composer }) {
                    LibraryComposerPage(composer: composer).id(composer)
                } else {
                    LibraryBrowser(library: active)
                }
            } else if model.source == nil {
                WelcomeView()
            } else if let album = model.selectedAlbum {
                DriveLock { AlbumDetailView(album: album).id(album.id) }
            } else {
                DriveLock { LibraryView() }
            }
        }
    }

    @ViewBuilder
    private var dropHighlight: some View {
        if dropTargeted {
            RoundedRectangle(cornerRadius: 12).strokeBorder(Color.brand, lineWidth: 4)
                .background(Color.brand.opacity(0.08)).padding(6).allowsHitTesting(false)
        }
    }

    /// A skin dropped on the window goes into the folder of the skins, as Import would put it there.
    private func takeSkins(_ urls: [URL]) -> Bool {
        let mine = urls.filter { $0.pathExtension.lowercased() == SkinFile.fileExtension }
        guard !mine.isEmpty else { return false }
        for url in mine { model.openSkin(url) }
        return true
    }

    /// Images go to the selected album as its cover; anything else is an import.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        // Library albums are dropped on the card of the left column, nowhere else.
        // Files come from the Finder: whatever an album drag given up earlier left behind is forgotten.
        let fromFinder = providers.contains { $0.hasItemConformingToTypeIdentifier("public.file-url") }
        if !library.dragging.isEmpty { library.dragging = []; if !fromFinder { return false } }
        if !model.draggingAlbums.isEmpty { model.draggingAlbums = []; if !fromFinder { return false } }
        // Occurrences moved inside the queue: not music to import, and nothing to say.
        if NSPasteboard(name: .drag).string(forType: .string)?.hasPrefix("occurrences:") == true { return false }
        // Tracks carried from a page and let go on the window itself: not music to import, and nothing to say.
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(TracksDrag.mark) }) { return false }
        // While a library is shown, what is dropped belongs to no album of the card.
        if library.active != nil {
            Drops.urls(from: providers) { urls in
                if takeSkins(urls) { return }
                if visual.offer(urls) { return }
                var isDirectory: ObjCBool = false
                let folders = urls.filter { FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) && isDirectory.boolValue }
                if folders.isEmpty { model.message = L("To add music to the drive, show the drive first.") }
                else { library.add(folders) }
            }
            return true
        }
        if Drops.isWebImage(providers) {
            // The album open when the picture was dropped, in the opening it was dropped in.
            let album = model.selectedAlbum, asked = model.answerTicket
            Drops.imageData(from: providers) { data in
                guard let data else { model.message = L("Cannot get this picture."); return }
                if let album { model.setChosenCover(data, for: album, asked: asked) }
                else { model.message = L("Open an album to give it this picture.") }
            }
            return true
        }
        // The album open, in the opening, when the files were dropped: what they are read for is theirs.
        let dropped = (album: model.selectedAlbum, opening: model.opening, source: model.source, asked: model.answerTicket)
        Drops.urls(from: providers) { urls in
            guard !urls.isEmpty else { return }
            if takeSkins(urls) { return }
            if visual.offer(urls) { return }
            // Another drive opened since the drop, or the one open then gone: what was dropped for it is
            // neither given to another nor opened in its place.
            guard model.opening == dropped.opening, model.source == dropped.source else { return }
            if model.source == nil {
                // Nothing open yet: a dropped folder is the music to work on.
                var isDirectory: ObjCBool = false
                if urls.count == 1, FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDirectory), isDirectory.boolValue {
                    model.open(urls[0])
                } else {
                    model.message = L("Drop a music folder, or open a drive first.")
                }
                return
            }
            if urls.allSatisfy(Drops.isImage) {
                if let album = dropped.album, let data = try? Data(contentsOf: urls[0]) {
                    model.setChosenCover(data, for: album, asked: dropped.asked)
                } else {
                    model.message = L("Open an album to give it this picture.")
                }
            } else {
                model.importFiles(urls)
            }
        }
        return true
    }
}

/// Keeps the main window out of sight until the launch is decided, and puts it away when the
/// player is alone. No launch may show the window for an instant before the decision.
struct MainWindowGate: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> GateView {
        let view = GateView()
        view.model = model
        view.launch = model.launch
        view.watchLaunch()
        return view
    }

    func updateNSView(_ view: GateView, context: Context) {
        view.model = model
        view.apply()
    }

    @MainActor
    final class GateView: NSView {
        weak var model: AppModel?
        var launch = AppModel.Launch.undecided
        private weak var watched: NSWindow?
        private var occlusion: NSObjectProtocol?
        private var key: NSObjectProtocol?
        #if DEBUG
        private var traces: [NSKeyValueObservation] = []
        #endif
        private var watching: AnyCancellable?

        /// The launch is applied as soon as it is decided, not at the next drawing.
        func watchLaunch() {
            guard watching == nil, let model = model else { return }
            watching = model.$launch.sink { [weak self] launch in
                self?.launch = launch
                self?.apply()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch(window)
            apply()
        }

        private func watch(_ window: NSWindow?) {
            guard window !== watched else { return }
            if let occlusion { NotificationCenter.default.removeObserver(occlusion); self.occlusion = nil }
            if let key { NotificationCenter.default.removeObserver(key); self.key = nil }
            watched = window
            guard let window else { return }
            #if DEBUG
            traces = [
                window.observe(\.alphaValue, options: .new) { win, _ in launchTrace("main alpha \(win.alphaValue)") },
                window.observe(\.ignoresMouseEvents, options: .new) { win, _ in launchTrace("main ignoresMouseEvents \(win.ignoresMouseEvents)") }
            ]
            #endif
            // The detached player has a window to watch now: its closing and its sheets.
            model?.player.visual.flyingPlayer?.watchMainWindow()
            // Any other way of showing the window (the Window menu) leaves the player alone.
            occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.shown() }
            }
            // An invisible window tells nothing of what hides it: becoming key is how it says it was shown.
            key = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.shown() }
            }
        }

        /// Undecided, the window is there but invisible and untouchable; alone, it is put away.
        func apply() {
            guard let window = watched ?? self.window else { return }
            switch launch {
            case .undecided:
                window.alphaValue = 0
                window.ignoresMouseEvents = true
            case .solo:
                window.alphaValue = 0
                window.ignoresMouseEvents = true
                window.orderOut(nil)
            case .normal:
                window.alphaValue = 1
                window.ignoresMouseEvents = false
            }
        }

        private func shown() {
            if model?.welcoming == true, watched?.isKeyWindow == true {
                NSApp.windows.first { $0.identifier?.rawValue == "welcome" }?.makeKeyAndOrderFront(nil)
                return
            }
            guard let model = model, model.player.visual.solo,
                  let window = watched ?? self.window, window.isVisible else { return }
            model.leaveSolo()
        }
    }
}

/// What the single sheet of the window shows.
enum ActiveSheet: Identifiable {
    case confirmation(Confirmation)
    case report(ReportSheet)
    case search(Album)
    case librarySearch(LibraryAlbum)
    case places(UUID)
    case tagSearch(Album)
    case compress
    case scenes(UUID)
    case profileQuestion(ProfileQuestion)

    var id: String {
        switch self {
        case .confirmation(let confirmation): return "confirmation-\(confirmation.id)"
        case .report(let report): return "report-\(report.id)"
        case .search(let album): return "search-\(album.folder.path)"
        case .librarySearch(let album): return "library-search-\(album.id)"
        case .places(let id): return "places-\(id)"
        case .tagSearch(let album): return "tags-\(album.folder.path)"
        case .compress: return "compress"
        case .scenes(let id): return "scenes-\(id)"
        case .profileQuestion(let question): return "profile-\(question.id)"
        }
    }
}

/// One sheet at a time (a confirmation, then a report), and progress as an overlay:
/// chaining several sheets on one view loses the later ones.
struct SheetsModifier: ViewModifier {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var visual: Visual

    private var active: ActiveSheet? {
        if model.progress != nil { return nil }
        if let confirmation = model.confirmation { return .confirmation(confirmation) }
        if let report = model.report { return .report(report) }
        if let album = model.searchAlbum { return .search(album) }
        if let album = model.librarySearchAlbum { return .librarySearch(album) }
        if let id = model.editedCollection { return .places(id) }
        if let album = model.tagSearchAlbum { return .tagSearch(album) }
        if model.showCompress { return .compress }
        if let question = model.profileQuestion { return .profileQuestion(question) }
        if let dropped = visual.incoming { return .scenes(dropped.id) }
        return nil
    }

    private func dismiss() {
        guard model.progress == nil else { return }
        if let asked = model.confirmation { model.confirmation = nil; asked.cancelAction?() }
        else if model.report != nil { model.report = nil }
        else if model.searchAlbum != nil { model.searchAlbum = nil }
        else if model.librarySearchAlbum != nil { model.librarySearchAlbum = nil }
        else if model.editedCollection != nil { model.editedCollection = nil }
        else if model.tagSearchAlbum != nil { model.tagSearchAlbum = nil }
        else if model.showCompress { model.showCompress = false }
        else if model.profileQuestion != nil { model.profileQuestion = nil }
        else { visual.dropIncoming() }
    }

    func body(content: Content) -> some View {
        let sheet = Binding<ActiveSheet?>(get: { active }, set: { if $0 == nil { dismiss() } })
        return content
            .overlay(alignment: .bottomTrailing) { ToastStack() }
            // A job that writes or deletes covers the whole window, player included.
            .overlay { BusyLayer(shown: model.progress?.keepsPlaying == false) }
            .sheet(item: sheet, onDismiss: { visual.offerDismissed() }) { item in
                Group {
                    switch item {
                    case .confirmation(let confirmation): ConfirmationView(confirmation: confirmation)
                    case .report(let report): ReportView(report: report)
                    case .search(let album):
                        CoverSearchView(title: album.displayName, artistName: album.displayArtist,
                                        pick: { [asked = model.answerTicket] in model.setChosenCover($0, for: album, asked: asked) },
                                        // Late, it closes only its own search: never one opened since.
                                        close: { [asked = model.answerTicket] in
                                            if model.still(asked, for: album.folder), model.searchAlbum?.folder == album.folder { model.searchAlbum = nil }
                                        })
                    case .librarySearch(let album):
                        // Typed by hand when the automatic search found nothing: the words can be changed.
                        CoverSearchView(title: album.title, artistName: album.artist, searchesAtOnce: true,
                                        pick: { model.library.setOnlineCover($0, for: album) }, close: { model.librarySearchAlbum = nil })
                    case .places(let id): CollectionPlacesView(libraryID: id)
                    case .tagSearch(let album): TagSearchView(album: album)
                    case .compress: CompressView()
                    case .scenes(let id): SceneImportView().onAppear { visual.offerPresented(id) }
                    case .profileQuestion(let question):
                        ProfileQuestionView(question: question) { model.profileQuestion = nil }
                    }
                }
                .buttonStyle(.pill)
                // No blue ring in the sheets either.
                .focusEffectDisabled()
            }
            .onReceive(model.player.$error) { error in
                if let error { model.message = error; model.player.error = nil }
            }
    }
}

/// How full a volume is: a bar and a sentence.
struct SpaceGauge: View {
    let url: URL
    var compact = false

    var body: some View {
        if let space = AppModel.space(at: url) {
            let used = Double(space.total - space.free) / Double(space.total)
            VStack(alignment: .leading, spacing: 4) {
                Bar(value: used, tint: used > 0.9 ? .red : used > 0.75 ? .orange : Color.brand, height: compact ? 5 : 6)
                Text(L("%1$@ free of %2$@", "\(AppModel.size(space.free))", "\(AppModel.size(space.total))"))
                    .font(compact ? .caption2 : .caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Shown while nothing is open. Two steps say what the application works with: the drive it changes,
/// and the collection it only reads.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore

    private func step<Content: View>(_ number: Int, _ title: String, _ text: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)").font(.headline).foregroundStyle(.white)
                .frame(width: 28, height: 28).background(Color.brand.gradient, in: Circle())
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                // The application's own icon; the bare binary run while developing has none.
                if let logo = Bundle.main.image(forResource: "icon-512") {
                    Image(nsImage: logo).resizable().interpolation(.high).frame(width: 112, height: 112)
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 5)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 40, weight: .semibold)).foregroundStyle(Color.brand)
                        .frame(width: 88, height: 88).background(Color.brand.opacity(0.14), in: Circle())
                }
                VStack(spacing: 6) {
                    Text("TuneMender").font(.system(size: 28, weight: .bold))
                    Text(L("Play it. Mix it. Watch it. Take it anywhere.")).font(.title3.weight(.medium)).foregroundStyle(Color.brand)
                    Text(L("Your music on your Mac: listen to it, mix it on two decks, watch it move, and take it with you on a card or a stick."))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
                }
                VStack(spacing: 10) {
                    step(1, L("Your music"), L("The folders where your music is, on the Mac or on a network volume. It is only read, never modified.")) {
                        Button { library.chooseNew() } label: { Label(L("Add music…"), systemImage: "music.note.house") }
                    }
                    step(2, L("A drive — optional"), L("An SD card, a USB stick or a portable player to take albums with you: copied as they are, or prepared for what will play them.")) {
                        if model.volumes.isEmpty {
                            Label(L("Insert an SD card or a USB drive: it opens by itself."), systemImage: "arrow.down.to.line")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(model.volumes) { volume in
                            Button { model.open(volume: volume) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: volume.kind.icon).font(.title2).foregroundStyle(Color.brand).frame(width: 30)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(volume.name).font(.headline) + Text("  " + volume.kind.label).font(.caption).foregroundColor(.secondary)
                                        SpaceGauge(url: volume.url)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .padding(10)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { model.chooseFolder() } label: { Label(L("Open Folder…"), systemImage: "folder") }
                    }
                }
                .frame(width: 560)
                Text(L("or drop a music folder on this window")).font(.callout).foregroundStyle(.tertiary)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var transfer: TransferQueue
    @EnvironmentObject var meter: TransferMeter
    @EnvironmentObject var playlists: Playlists
    @EnvironmentObject var booth: Booth
    @Environment(\.openSettings) private var openSettings
    @State private var cardTargeted = false
    /// The drive of the left column albums are being dragged over.
    @State private var dropVolume: URL?
    /// The drive whose profile popover is open.
    @State private var profileMenu: URL?

    private func isOpen(_ url: URL) -> Bool { model.openVolume?.url == url }

    /// What the tile of a drive says under its name: what it is, and the music folder when it is not the whole drive.
    private func detail(_ volume: VolumeInfo) -> String {
        if transfer.isActive, let place = transfer.currentRoute?.destination, model.destination(on: volume.url)?.id == place.id {
            return L("Sending… %1$@ of %2$@", "\(meter.filesDone)", "\(meter.filesTotal)")
        }
        if isOpen(volume.url), !model.musicFolderOfOpenDrive.isEmpty { return volume.kind.label + " · " + model.musicFolderOfOpenDrive }
        return (volume.format.isEmpty ? volume.kind.label : volume.kind.label + " · " + volume.format) + (volume.isUsualForCars ? "" : " ⚠︎")
    }

    /// The profile a media is prepared with, after what its tile already said about it.
    private func profileLine(_ url: URL) -> String { model.profile(for: url).name }
    @State private var profileHover: URL?
    /// The profile is said by the button under the name: the line keeps what the drive is doing.
    private func mediaLine(_ detail: String, _ url: URL) -> String { detail }

    /// Library albums dropped on the card are sent to it.
    private func receive(_ providers: [NSItemProvider]) -> Bool {
        return library.receiveDrag(providers, to: model.destinations.first { $0.isOpen })
    }

    /// Dropped on a drive, open or not: albums of the collection are sent to it, albums of the open drive
    /// are copied to it.
    private func receive(_ providers: [NSItemProvider], on volume: URL) -> Bool {
        guard let place = model.destination(on: volume) else { return false }
        let albums = model.draggingAlbums
        let fresh = Date().timeIntervalSince(model.draggingAlbumsSince) < 120
        model.draggingAlbums = []
        if !library.dragging.isEmpty { return library.receiveDrag(providers, to: place) }
        guard !albums.isEmpty, fresh, !place.isOpen,
              !providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else { return false }
        model.copy(model.albums.filter { albums.contains($0.folder) }, to: place)
        return true
    }

    private func libraryCard(_ item: LibraryInfo) -> some View {
        let active = library.activeID == item.id && playlists.open == nil
        let connected = library.isConnected(item)
        let places = library.sources(of: item).count
        let facts = [library.bytes(item).map(AppModel.size), counted(places, "location", "locations")].compactMap { $0 }
        // From the large player too, a click on the collection goes back to its albums.
        return Button { library.activeID = item.id; library.openAlbum = nil; playlists.open = nil; model.player.visual.expanded = false } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SideIcon(name: connected ? "music.note.house.fill" : "wifi.slash", active: active, tint: connected ? Color.collection : .gray)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.headline).lineLimit(1)
                        Text(connected ? (library.albumCount(item).map { counted($0, "album", "albums") } ?? " ") : L("not connected"))
                            .font(.caption).foregroundStyle(connected ? Color.secondary : .orange).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    // Room for the gear laid over the tile, on the line of the name.
                    Color.clear.frame(width: 26, height: 1)
                }
                // Its own line, as wide as the tile: the weight of the music and where it is.
                Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .modifier(SideTile(active: active, tint: .collection))
        }
        .buttonStyle(.plain)
        .help(library.sources(of: item).map { $0.label + (library.root($0) == nil ? L(" — not connected") : "") }.joined(separator: "\n"))
        // Its locations, its name, adding and removing: as the eject button of a drive.
        .overlay(alignment: .topTrailing) {
            RoundIconButton(icon: "ellipsis", help: L("Edit the collection")) { model.editedCollection = item.id }
                .padding(.top, 17).padding(.trailing, 12)
        }
        .contextMenu {
            Button(L("Refresh")) { library.activeID = item.id; library.refresh() }
            Button(L("Edit the collection")) { model.editedCollection = item.id }
            Button(L("Add a location…")) { library.addFolders(to: item.id) }
            Divider()
            ForEach(library.sources(of: item)) { place in placeMenu(place) }
            Divider()
            Button(L("Remove “%@” from TuneMender", "\(item.name)"), role: .destructive) {
                model.confirmation = Confirmation(
                    title: L("Remove “%@” from TuneMender", "\(item.name)"),
                    summary: library.sources(of: item).map(\.label).joined(separator: ", "), lines: [],
                    warning: nil, confirmLabel: L("Remove"), symbol: "minus.circle.fill", note: L("Nothing is deleted on its medium.")) { library.remove(item.id) }
            }
        }
    }

    /// What can be done with one place: shown in the menu of its collection and in the list of absent ones.
    private func placeMenu(_ place: MusicSource) -> some View {
        let root = library.root(place)
        return Menu(place.label + (root == nil ? L(" — not connected") : "")) {
            if let root {
                Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([root]) }
            } else if place.remount != nil {
                Button(L("Connect")) { library.connect(place) }
            }
            Button(L("Remove this location"), role: .destructive) {
                model.confirmation = Confirmation(
                    title: L("Remove this location"), summary: place.label, lines: [],
                    warning: nil, confirmLabel: L("Remove this location"), symbol: "minus.circle.fill", note: L("Nothing is deleted on its medium.")) { library.removeSource(place.id) }
            }
        }
    }

    /// Places whose medium is away: not shown as music, only named here so that they can be brought back or removed.
    @ViewBuilder private var absentLine: some View {
        let absent = library.absentSources
        let waiting = library.waitingFolders
        if !absent.isEmpty || !waiting.isEmpty {
            PopMenu(items: absent.map { place in
                PopItem(title: place.label, icon: "wifi.slash") {
                    // Its collection opens: the location is changed or removed there.
                    model.editedCollection = library.libraries.first { $0.sources.contains(place.id) }?.id
                }
            } + waiting.map { folder in
                PopItem(title: L("%@ — waiting for its volume", "\((folder as NSString).lastPathComponent)"), icon: "clock") {}
            }) {
                Label(counted(absent.count + waiting.count, "location not connected", "locations not connected"), systemImage: "wifi.slash")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help(L("Their medium is not there. What is known of them is kept: their albums come back as soon as it is mounted."))
        }
    }

    private func title(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).kerning(0.6).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4)
    }

    /// A card or the open folder: icon in a coloured square, name, how full it is, and a button to eject a card.
    private func sourceCard(name: String, detail: String, icon: String, url: URL, active: Bool,
                            eject: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SideIcon(name: icon, active: active, tint: .brand)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.headline).lineLimit(1)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    // Room for the eject button when there is one, laid over the tile.
                    if eject != nil { Color.clear.frame(width: 28, height: 1) }
                }
                // Room for the button of the profile, laid over the tile where this line is.
                Color.clear.frame(height: 26).frame(maxWidth: .infinity)
                    .anchorPreference(key: ProfileSlot.self, value: .bounds) { $0 }
                SpaceGauge(url: url, compact: true)
            }
            .modifier(SideTile(active: active, tint: .brand))
        }
        .buttonStyle(.plain)
        .overlayPreferenceValue(ProfileSlot.self) { slot in
            GeometryReader { box in
                if let slot {
                    let place = box[slot]
                    Button { profileMenu = url } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "gearshape.fill").font(.caption)
                            Text(profileLine(url)).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .frame(width: place.width, height: place.height)
                        .background(Color.primary.opacity(profileHover == url ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { profileHover = $0 ? url : (profileHover == url ? nil : profileHover) }
                    .help(L("How music is prepared for this drive"))
                    .popover(isPresented: Binding(get: { profileMenu == url }, set: { if !$0 { profileMenu = nil } }), arrowEdge: .bottom) {
                        DriveProfileChooser(url: url, title: L("For this drive"),
                                            subtitle: L("Choose what will play it, or copy the music as it is.")) {
                            profileMenu = nil
                        }
                        .focusEffectDisabled()
                    }
                    .position(x: place.midX, y: place.midY)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let eject {
                RoundIconButton(icon: "eject.fill", help: L("Eject “%@”", "\(name)"), action: eject)
                    .padding(.top, 16).padding(.trailing, 10)
            }
        }
    }

    private func stat(_ value: String, _ label: String, _ icon: String, tint: Color = Color.brand) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.callout.weight(.semibold)).foregroundStyle(tint)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    if let logo = Bundle.main.image(forResource: "icon-512") {
                        Image(nsImage: logo).resizable().interpolation(.high).frame(width: 30, height: 30)
                    }
                    Text("Tune").font(.title3.weight(.heavy)) + Text("Mender").font(.title3.weight(.heavy)).foregroundColor(.brand)
                    Spacer(minLength: 0)
                    RoundIconButton(icon: "gearshape.fill", help: L("Settings")) { openSettings() }
                }
                .padding(.horizontal, 2).padding(.bottom, 6)
                if model.missesConverter {
                    Button {
                        UserDefaults.standard.set(SettingsPane.general.rawValue, forKey: SettingsPane.key)
                        openSettings()
                    } label: {
                        Label(L("ffmpeg not found: nothing can be converted to MP3."), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(Converter.installHint)
                }
                // The collection first: it is where the music comes from; the drive is where it goes.
                title(library.unified ? L("Collection") : L("Collections"))
                ForEach(library.connected) { item in libraryCard(item) }
                absentLine
                ServerSection()
                // With a collection, adding is in its editing window: it is rarely done.
                if library.libraries.isEmpty || !library.unified {
                PopMenu(items: library.mountedVolumes.map { volume in
                    PopItem(title: volume.lastPathComponent, icon: model.volumes.contains { $0.url == volume } ? "sdcard" : "externaldrive.connected.to.line.below") {
                        library.add([volume])
                    }
                } + [PopItem(title: L("Choose one or more folders…"), icon: "folder", dividerBefore: !library.mountedVolumes.isEmpty) { library.chooseNew() }]) {
                    Label(library.unified && !library.libraries.isEmpty ? L("Add a location…") : L("Add a music folder…"), systemImage: "plus.circle").font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help(L("Your music collection, on the Mac or on a network volume. It is only read."))
                }

                // What is listened to here, then where it comes from.
                title(L("Listen")).padding(.top, 8)

                if !library.connected.isEmpty {
                    // The mixing booth: two decks and a mixer over the whole window.
                    Button { booth.open() } label: {
                        HStack(spacing: 10) {
                            SideIcon(name: "dial.medium.fill", active: booth.onAir, tint: .brand)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L("Mixing")).font(.headline).lineLimit(1)
                                Text(booth.onAir ? L("on air") : L("two decks and a mixer")).font(.caption).foregroundStyle(booth.onAir ? Color.brand : .secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        // Lit when it sounds, by its picture and its words: framed like a page chosen it would look
                        // like one that cannot be left.
                        .modifier(SideTile(active: false, tint: .brand))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                    .help(L("The mixing booth (M)"))
                }

                if !library.connected.isEmpty {
                    title(L("Playlists")).padding(.top, 8)
                    SidebarPlaylists()
                }

                title(L("Drive")).padding(.top, 8)
                if model.volumes.isEmpty {
                    Label(L("No drive connected"), systemImage: "sdcard").font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                ForEach(model.volumes) { volume in
                    sourceCard(name: volume.name, detail: mediaLine(dropVolume == volume.url ? L("Drop to send")
                                   : detail(volume), volume.url),
                               icon: volume.kind.icon,
                               url: volume.url, active: isOpen(volume.url) && library.activeID == nil && playlists.open == nil,
                               eject: { model.eject(volume.url) }) {
                        let shown = isOpen(volume.url) && library.activeID == nil && playlists.open == nil
                        model.player.visual.expanded = false
                        library.activeID = nil
                        playlists.open = nil
                        if shown { model.selection = nil } else if !isOpen(volume.url) { model.open(volume: volume) }
                    }
                    .help(volume.technical)
                    .contextMenu {
                        if isOpen(volume.url) { Button(L("Refresh")) { library.activeID = nil; model.refreshDrive() } }
                        Button(L("Choose the music folder…")) { model.chooseMusicFolder(on: volume) }
                        Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([volume.url]) }
                    }
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.green, lineWidth: dropVolume == volume.url ? 3 : 0) }
                    .onDrop(of: [.text], isTargeted: Binding(get: { dropVolume == volume.url }, set: { over in
                        if over { dropVolume = model.destination(on: volume.url) == nil ? nil : volume.url } else if dropVolume == volume.url { dropVolume = nil }
                    })) { providers in receive(providers, on: volume.url) }
                }
                if let source = model.source, !model.sourceIsVolume {
                    sourceCard(name: source.lastPathComponent,
                               detail: mediaLine(transfer.isActive ? L("Sending… %1$@ of %2$@", "\(meter.filesDone)", "\(meter.filesTotal)")
                                                 : (cardTargeted ? L("Drop to send") : L("Folder")), source),
                               icon: "folder.fill",
                               url: source, active: library.activeID == nil) {
                        if library.activeID == nil { model.selection = nil }
                        model.player.visual.expanded = false
                        library.activeID = nil
                        playlists.open = nil
                    }
                        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.green, lineWidth: cardTargeted ? 3 : 0) }
                        .onDrop(of: [.text], isTargeted: $cardTargeted) { providers in receive(providers) }
                        .help(source.path)
                }
                Button { model.chooseFolder() } label: {
                    Label(L("Open Folder…"), systemImage: "folder.badge.plus").font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)

                if !model.albums.isEmpty, library.activeID == nil {
                    title(L("Music")).padding(.top, 8)
                    HStack(spacing: 8) {
                        stat("\(model.albums.count)", model.albums.count > 1 ? L("albums") : L("album"), "square.stack.fill")
                        stat("\(model.trackCount)", model.trackCount > 1 ? L("tracks") : L("track"), "music.note")
                    }
                    HStack(spacing: 8) {
                        stat(AppModel.size(model.musicBytes), L("of music"), "internaldrive.fill")
                        Button {
                            model.selection = nil
                            model.showAll = model.toFixCount == 0
                        } label: {
                            if model.toFixCount > 0 {
                                stat("\(model.toFixCount)", L("to fix"), "exclamationmark.triangle.fill", tint: .orange)
                            } else {
                                stat(L("OK"), L("everything is ready"), "checkmark.circle.fill", tint: .green)
                            }
                        }
                        .buttonStyle(.plain)
                        .help(L("Show the albums to fix"))
                    }
                }
            }
            .padding(12)
        }
    }
}

/// The rounded tile of the sidebar: lights up under the pointer, tinted and outlined when it is the one shown.
struct SideTile: ViewModifier {
    let active: Bool
    let tint: Color
    /// A line rather than a tile: 44 points high around a 32-point picture.
    var compact = false
    @State private var hovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .padding(.horizontal, 12)
            .padding(.vertical, compact ? 6 : 12)
            .background {
                if active {
                    shape.fill(LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    shape.fill(Color.primary.opacity(hovered ? 0.09 : 0.05))
                }
            }
            .overlay { shape.strokeBorder(tint.opacity(active ? 0.5 : 0), lineWidth: 1) }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// The icon of a sidebar tile: filled and glowing when shown, a tinted outline of itself otherwise.
struct SideIcon: View {
    let name: String
    let active: Bool
    let tint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Image(systemName: name).font(.system(size: 16, weight: .semibold)).foregroundStyle(active ? Color.white : tint)
            .frame(width: 36, height: 36)
            .background { if active { shape.fill(tint.gradient) } else { shape.fill(tint.opacity(0.16)) } }
            .shadow(color: active ? tint.opacity(0.5) : .clear, radius: 6, y: 2)
    }
}

/// A small round button holding one icon.
struct RoundIconButton: View {
    let icon: String
    let help: String
    /// A large enough target for the pointer: 28 points at least on the tiles.
    var side: CGFloat = 26
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: side > 26 ? 12 : 11, weight: .bold)).foregroundStyle(hovered ? Color.primary : .secondary)
                .frame(width: side, height: side)
                .background(Color.primary.opacity(hovered ? 0.16 : 0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}

struct CoverThumbnail: View {
    let image: CGImage?
    let side: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                CoverPlaceholder()
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side > 60 ? 10 : 5, style: .continuous))
    }
}

/// The whole card: every album as a cover, or as a row.
struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @State private var profileShown = false

    /// What is done less often to the whole drive, behind one button.
    private var moreItems: [PopItem] {
        var items: [PopItem] = [PopItem(title: L("Refresh"), icon: "arrow.clockwise") { model.refreshDrive() }]
        if !model.albums.isEmpty {
            items.append(PopItem(title: L("Free up space"), icon: "arrow.down.right.and.arrow.up.left") { model.showCompress = true })
        }
        if model.activeProfile.removesJunk {
            items.append(PopItem(title: L("Clean up"), icon: "sparkles") { model.clean() })
        }
        if model.sourceIsVolume {
            items.append(PopItem(title: L("Eject"), icon: "eject", dividerBefore: true) { model.eject() })
        }
        return items
    }

    /// The head of the drive, on two lines. What it is and what is done to it: its name, then fixing
    /// (only when there is something to fix), adding, and the rest in a menu. Then what is looked at:
    /// the states as tabs, the search, the order and the view.
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(model.source?.lastPathComponent ?? "").font(.system(size: 28, weight: .bold)).lineLimit(1)
                    Text(counted(model.visibleAlbums.count, "album", "albums") + " · " + AppModel.size(model.musicBytes))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 12)
                if !model.activeProfile.isPlainCopy, model.toFixCount > 0 {
                    Button { model.fixAll() } label: { Label(L("Fix all"), systemImage: "wand.and.stars") }
                        .buttonStyle(.pill(.primary))
                }
                Button { model.chooseImport() } label: { Label(L("Add"), systemImage: "plus") }
                    .buttonStyle(.pill)
                    .help(L("Add music folders or files to the drive (or drop them on the window)"))
                PopMenu(items: moreItems) { Label(L("More"), systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
                    .buttonStyle(.pill)
                    .help(L("Free up space") + (model.activeProfile.removesJunk ? ", " + L("Clean up") : "") + (model.sourceIsVolume ? ", " + L("Eject") : ""))
            }
            HStack(alignment: .center, spacing: 26) {
                FilterTab(title: L("All"), count: model.albums.count, selected: model.showAll) { model.showAll = true }
                FilterTab(title: L("To fix"), count: model.toFixCount, tint: .orange, selected: !model.showAll) { model.showAll = false }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    SearchField(text: $model.searchText, prompt: L("Filter by album, artist or folder"))
                        .frame(maxWidth: 280)
                    PopMenu(items: AlbumSort.allCases.map { sort in
                        PopItem(title: sort.label, icon: sort.icon, checked: model.sort == sort) { model.sort = sort }
                    }) { MenuChip(title: "", icon: "arrow.up.arrow.down", bare: true) }
                    .buttonStyle(.plain)
                    .help(L("Sort: %@", "\(model.sort.label)"))
                    // Both views shown, the one in use raised: a lone button showing the other one said nothing.
                    SegmentSwitch(items: [(L("Show as grid"), "square.grid.2x2"), (L("Show as list"), "list.bullet")],
                                  selected: model.gridView ? 0 : 1, iconOnly: true) { model.gridView = $0 == 0 }
                }
                .padding(.bottom, 8)
            }
            .overlay(alignment: .bottom) { Divider() }
            if model.activeProfile.isPlainCopy, let source = model.source {
                HStack(spacing: 10) {
                    Text(L("Plain copy: the music is copied as it is."))
                        .font(.callout).foregroundStyle(.secondary)
                    Button(L("Choose a profile…")) { profileShown = true }
                        .buttonStyle(.pill)
                        .popover(isPresented: $profileShown, arrowEdge: .bottom) {
                            DriveProfileChooser(url: source, title: L("For this drive"),
                                                subtitle: L("Choose what will play it, or copy the music as it is.")) {
                                profileShown = false
                            }
                            .focusEffectDisabled()
                        }
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
    }

    @ViewBuilder
    private func menu(for album: Album) -> some View {
        Button(L("Open")) { model.selection = album.id }
        Button(L("Play")) { player.play(in: album) }
        ForEach(model.destinations.filter { !$0.isOpen }) { place in
            Button(L("Copy to “%@”", "\(place.label)")) { model.copy([album], to: place) }
        }
        Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([album.folder]) }
        Divider()
        Button(L("Delete from the drive…"), role: .destructive) { model.delete(album) }
    }

    /// Says where music is added, and does it on click.
    private var addTile: some View {
        Button { model.chooseImport() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 30, weight: .medium))
                            Text(L("Drop a folder\nor click")).font(.caption).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6])))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Add an album")).font(.callout.weight(.medium))
                    Text(" ").font(.caption)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var grid: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 20)], spacing: 22) {
                ForEach(model.visibleAlbums) { album in
                    AlbumTile(album: album)
                        .overlay(alignment: .top) {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brand, lineWidth: model.pointedAlbum == album.id ? 3 : 0) }
                                .allowsHitTesting(false)
                        }
                        .onTapGesture { model.selection = album.id }
                        // Dropped on another drive of the left column, the album is copied there.
                        .onDrag {
                            model.draggingAlbums = [album.folder]
                            return NSItemProvider(object: album.displayName as NSString)
                        }
                        .contextMenu { menu(for: album) }
                }
                if model.searchText.isEmpty, model.showAll { addTile }
            }
            .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            .scrollTargetLayout()
        }
        // Back from a library or from an album: the grid is where it was left.
        .scrollPosition(id: Binding(get: { model.gridScroll }, set: { model.gridScroll = $0 }), anchor: .top)
        .onChange(of: model.pointedAlbum) { _, id in
            if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .onAppear {
            if let id = model.pointedAlbum { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
        }
        }
    }

    private var rows: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.visibleAlbums) { album in
                    AlbumRow(album: album)
                        .onTapGesture { model.selection = album.id }
                        // Dropped on another drive of the left column, the album is copied there.
                        .onDrag {
                            model.draggingAlbums = [album.folder]
                            return NSItemProvider(object: album.displayName as NSString)
                        }
                        .contextMenu { menu(for: album) }
                }
                if model.searchText.isEmpty, model.showAll {
                    Button { model.chooseImport() } label: {
                        Label(L("Add an album — drop a folder on the window, or click"), systemImage: "plus.circle.fill")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 20)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group { if model.gridView { grid } else { rows } }
                .overlay {
                    // With no filter, an empty card shows only the "add" tile.
                    if model.visibleAlbums.isEmpty, !model.isBusy, !(model.showAll && model.searchText.isEmpty) {
                        if model.albums.isEmpty {
                            EmptyState(symbol: "sdcard", title: L("No album found."),
                                       message: L("Drop a music folder on the window, or add one."),
                                       actionTitle: L("Add")) { model.chooseImport() }
                        } else if !model.searchText.isEmpty {
                            EmptyState(symbol: "magnifyingglass", title: L("No album matches."),
                                       actionTitle: L("Clear the search")) { model.searchText = "" }
                        } else {
                            EmptyState(symbol: "checkmark.circle", title: L("Nothing to fix."),
                                       actionTitle: L("See all albums")) { model.showAll = true }
                        }
                    }
                }
        }
    }
}

/// One album of the grid: its cover, then its name and artist.
struct AlbumTile: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = model.thumbnails[album.folder] {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        CoverPlaceholder()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if !model.activeProfile.isPlainCopy, album.severity >= .warning {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption)
                            .foregroundStyle(.white).padding(5)
                            .background(album.severity.color, in: Circle()).padding(7)
                            .help(album.diagnostics.map(\.message).joined(separator: "\n"))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hovered {
                        CoverButton(symbol: "trash.fill") { model.delete(album) }
                        .padding(8)
                        .help(L("Delete from the drive… (a confirmation is asked)"))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    let playing = player.albumFolder == album.folder
                    if hovered || playing {
                        CoverButton(symbol: playing && player.isPlaying ? "pause.fill" : "play.fill", tint: Color.brand, side: 38) {
                            if playing { player.toggle() } else { player.play(in: album) }
                        }
                        .padding(8)
                    }
                }
                .shadow(color: .black.opacity(hovered ? 0.5 : 0.3), radius: hovered ? 12 : 5, y: hovered ? 6 : 2)
                .scaleEffect(hovered ? 1.025 : 1)
                .animation(.easeOut(duration: 0.15), value: hovered)
            VStack(alignment: .leading, spacing: 1) {
                Text(album.displayName).font(.callout.weight(.medium)).lineLimit(1)
                Text([album.displayArtist, album.year].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? " "
                     : [album.displayArtist, album.year].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .help(model.relativePath(album))
    }
}

/// One album of the list view.
struct AlbumRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            CoverThumbnail(image: model.thumbnails[album.folder], side: 44)
                // As on a tile: the album plays from where the pointer is.
                .overlay {
                    let playing = player.albumFolder == album.folder
                    if hovered, album.tracks.contains(where: Player.canPlay) {
                        CoverButton(symbol: playing && player.isPlaying ? "pause.fill" : "play.fill", tint: Color.brand, side: 30) {
                            if playing { player.toggle() } else { player.play(in: album) }
                        }
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(album.displayName).fontWeight(.medium).lineLimit(1)
                Text(album.displayArtist.isEmpty ? L("Unknown artist") : album.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if player.albumFolder == album.folder {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(Color.brand)
            }
            Group {
                Text(album.year).frame(width: 50, alignment: .trailing)
                Text(counted(album.tracks.count, "track", "tracks")).frame(width: 80, alignment: .trailing)
                Text(AppModel.size(AppModel.bytes(album))).frame(width: 80, alignment: .trailing)
            }
            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            Group {
                if model.activeProfile.isPlainCopy {
                    Color.clear
                } else if album.severity >= .warning {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(album.severity.color)
                        .help(album.diagnostics.map(\.message).joined(separator: "\n"))
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green.opacity(0.7))
                }
            }
            .frame(width: 24)
            // Always there, shown under the pointer: the row does not move.
            CoverButton(symbol: "trash.fill", side: 26) { model.delete(album) }
                .help(L("Delete from the drive… (a confirmation is asked)"))
                .opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

/// Editable copy of an album's text tags.
struct TagDraft {
    struct Row: Identifiable {
        var id: URL { url }
        let url: URL
        let editable: Bool
        var number: String
        var title: String
        var artist: String
    }
    var album: String
    var albumArtist: String
    var year: String
    var rows: [Row]

    /// With `suggest`, tracks without a title or artist get a proposal: the title from the file name,
    /// the artist when all the other tracks share one. Nothing is written until the user saves.
    init(_ album: Album, suggest: Bool = false) {
        self.init(stored: album)
        guard suggest else { return }
        let artists = Set(album.tracks.map(\.artist).filter { !$0.isEmpty })
        let common = artists.count == 1 ? artists.first! : ""
        for index in rows.indices where rows[index].editable {
            if rows[index].artist.isEmpty { rows[index].artist = common }
            if rows[index].title.isEmpty {
                rows[index].title = TitleGuess.title(fileName: rows[index].url.lastPathComponent, artist: rows[index].artist)
            }
        }
    }

    private init(stored album: Album) {
        self.album = album.displayName == album.folder.lastPathComponent && album.tracks.allSatisfy({ $0.album.isEmpty }) ? "" : album.displayName
        albumArtist = album.tracks.map(\.albumArtist).first { !$0.isEmpty } ?? ""
        year = album.year
        rows = album.tracks.map { Row(url: $0.url, editable: $0.kind.isWritable, number: $0.trackNumber, title: $0.title, artist: $0.artist) }
    }

    /// Copies an official release into the table; nothing is written until the user saves.
    mutating func apply(_ details: ReleaseDetails, to source: Album) {
        if !details.title.isEmpty { album = details.title }
        if !details.artist.isEmpty { albumArtist = details.artist }
        if !details.year.isEmpty { year = details.year }
        let matches = details.match(source.tracks)
        for index in rows.indices where rows[index].editable {
            guard let track = matches[rows[index].url] else { continue }
            if !track.title.isEmpty { rows[index].title = track.title }
            if !track.artist.isEmpty { rows[index].artist = track.artist }
            rows[index].number = String(track.position)
        }
    }

    /// The artist all the tracks share, if there is one.
    var commonArtist: String? {
        let artists = Set(rows.map(\.artist).filter { !$0.isEmpty })
        return artists.count == 1 ? artists.first : nil
    }

    /// Only the fields the user changed become part of the edit.
    func edit(from original: TagDraft) -> AlbumEdit {
        var edit = AlbumEdit()
        if album != original.album { edit.album = album }
        if albumArtist != original.albumArtist { edit.albumArtist = albumArtist }
        if year != original.year { edit.year = year }
        for (row, old) in zip(rows, original.rows) {
            var change = AlbumEdit.TrackEdit()
            if row.number != old.number { change.trackNumber = row.number }
            if row.title != old.title { change.title = row.title }
            if row.artist != old.artist { change.artist = row.artist }
            if change.trackNumber != nil || change.title != nil || change.artist != nil { edit.tracks[row.url] = change }
        }
        return edit
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    let album: Album
    @State private var draft: TagDraft
    @State private var coverTargeted = false

    init(album: Album) {
        self.album = album
        _draft = State(initialValue: TagDraft(album, suggest: true))
    }

    /// True when the table differs from what is on the card (typed by the user or proposed).
    private var hasUnsavedTags: Bool {
        let edit = draft.edit(from: TagDraft(album))
        return edit.album != nil || edit.albumArtist != nil || edit.year != nil || !edit.tracks.isEmpty
    }

    private var chosen: Data? { model.chosenCovers[album.folder] }

    /// "14 pistes · 52 min · FLAC · 312 Mo"
    private var facts: String {
        let minutes = album.tracks.reduce(0) { $0 + $1.lengthMilliseconds } / 60_000
        let duration = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : L("%@ min", "\(minutes)")
        let formats = Set(album.tracks.map { $0.url.pathExtension.uppercased() }).sorted().joined(separator: " + ")
        let bytes = album.tracks.reduce(Int64(0)) { $0 + $1.fileSize }
        return [counted(album.tracks.count, "track", "tracks"), duration, formats, AppModel.size(bytes)].joined(separator: " · ")
    }

    private var coverCaption: String {
        if let chosen {
            let info = model.chosenPreview(chosen, for: album.folder).info
            return L("New picture %1$@×%2$@, not saved yet", "\(info.width)", "\(info.height)")
        }
        guard let picture = album.mainPicture else { return L("No cover") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(picture.byteCount), countStyle: .file)
        return "\(picture.info.width)×\(picture.info.height) · \(picture.info.formatLabel) · \(size)"
    }

    private var fixable: Bool {
        [DiagnosticCode.coverTooLarge, .coverTooHeavy, .coverPartial, .needsConversion, .coverDamaged, .coverInconsistent, .sameTitle]
            .contains(where: album.has)
    }

    private var cover: some View {
        VStack(spacing: 6) {
            CoverThumbnail(image: chosen.flatMap { model.chosenPreview($0, for: album.folder).image } ?? model.thumbnails[album.folder], side: 230)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                .overlay {
                    if coverTargeted || album.mainPicture == nil && chosen == nil {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(coverTargeted ? Color.brand : Color.secondary.opacity(0.4),
                                          style: StrokeStyle(lineWidth: coverTargeted ? 3 : 1, dash: coverTargeted ? [] : [5]))
                    }
                }
                // Dropped on another drive of the left column, the album is copied there.
                .onDrag {
                    model.draggingAlbums = [album.folder]
                    return NSItemProvider(object: album.displayName as NSString)
                }
                .onDrop(of: Drops.types, isTargeted: $coverTargeted) { providers in
                    // Occurrences moved inside the queue: not a picture, and nothing to say.
                    if NSPasteboard(name: .drag).string(forType: .string)?.hasPrefix("occurrences:") == true { return false }
                    // The album itself, let go where it was taken: not a picture.
                    if !model.draggingAlbums.isEmpty, !providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) {
                        model.draggingAlbums = []
                        return false
                    }
                    let asked = model.answerTicket
                    Drops.imageData(from: providers) { data in
                        if let data {
                            model.setChosenCover(data, for: album, asked: asked)
                        } else {
                            model.message = L("Cannot get this picture. Drop an image file or a picture from a web page.")
                        }
                    }
                    return true
                }
                .help(L("Drop a picture here to change the cover"))
        }
    }

    /// With every label when there is room, icons only otherwise.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actions(compact: false)
            actions(compact: true)
        }
    }

    @ViewBuilder
    private func actions(compact: Bool) -> some View {
        if compact { actionRow(compact: true).labelStyle(.iconOnly) } else { actionRow(compact: false) }
    }

    private func actionRow(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                if player.albumFolder == album.folder { player.toggle() } else { player.play(in: album) }
            } label: {
                if player.albumFolder == album.folder {
                    Label(player.isPlaying ? L("Pause") : L("Resume"), systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                } else {
                    Label(L("Play"), systemImage: "play.fill")
                }
            }
                .buttonStyle(.pill(chosen == nil && !fixable ? .primary : .secondary))
                .disabled(!album.tracks.contains(where: Player.canPlay))
            if chosen != nil {
                Button(L("Save this cover")) { model.fix(album) }.buttonStyle(.pill(.primary))
                Button(L("Cancel")) { model.chosenCovers[album.folder] = nil }
            } else if fixable || album.severity != .ok {
                Button { model.fix(album) } label: { Label(L("Fix"), systemImage: "wand.and.stars") }
                    .buttonStyle(.pill(fixable ? .primary : .secondary))
            }
            PopMenu(items: [
                PopItem(title: L("Search for a cover online…"), icon: "globe") { model.searchAlbum = album },
                PopItem(title: L("Choose a picture on the Mac…"), icon: "photo.on.rectangle") { model.chooseCover(for: album) },
            ]) { Label(L("Cover"), systemImage: "photo") }
            .help(L("Change the cover"))
            PopMenu(items: model.destinations.filter { !$0.isOpen }.map { place in
                PopItem(title: L("Copy to “%@”", "\(place.label)"), icon: place.icon) { model.copy([album], to: place) }
            } + [
                PopItem(title: L("Show in Finder"), icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([album.folder]) },
                PopItem(title: L("Delete from the drive…"), icon: "trash", destructive: true, dividerBefore: true) { model.delete(album) },
            ]) { Label(L("More"), systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
            .help(L("Other actions"))
        }
        .controlSize(.large)
        .fixedSize()
    }

    /// Blurred cover behind the top of the page, fading into the window.
    private var backdrop: some View {
        ZStack {
            if let image = chosen.flatMap({ model.chosenPreview($0, for: album.folder).image }) ?? model.thumbnails[album.folder] {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity).frame(height: 420).blur(radius: 70).opacity(0.55).clipped()
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(height: 420)
        .allowsHitTesting(false)
    }

    private var navigation: some View {
        let list = model.visibleAlbums
        let index = list.firstIndex { $0.id == album.id }
        return HStack(spacing: 8) {
            BackLink(title: L("Albums")) { model.selection = nil }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if let index {
                StepControl(position: L("Album %1$@ of %2$@", "\(index + 1)", "\(list.count)"),
                            previous: index > 0 ? { model.step(-1) } : nil,
                            next: index + 1 < list.count ? { model.step(1) } : nil,
                            previousHelp: index > 0 ? L("Previous album: %@", "\(list[index - 1].displayName)") : L("First album"),
                            nextHelp: index + 1 < list.count ? L("Next album: %@", "\(list[index + 1].displayName)") : L("Last album"))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 28) {
            cover
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    if album.diagnostics.isEmpty {
                        Label(L("Ready for the car"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    ForEach(album.diagnostics) { diagnostic in
                        Label { Text(diagnostic.message) } icon: {
                            Image(systemName: diagnostic.severity == .info ? "info.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(diagnostic.severity.color)
                        }
                    }
                    ForEach(album.unreadable, id: \.self) { url in
                        Label(L("Unreadable file, left untouched: %@", "\(url.lastPathComponent)"), systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    if album.has(.needsConversion), model.converter == nil {
                        Text(Converter.installHint).foregroundStyle(.secondary)
                    }
                    if album.has(.missingTags) {
                        Text(L("Missing titles and artists are suggested below, from the file names. Check them, then “Save”."))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let proposed = model.distinctTitle(for: album) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Some cars play albums of the same title as one, tracks mixed. “Fix” writes this album name on the drive; you can change it. Your collection is not changed."))
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            TextField(proposed, text: Binding(get: { model.chosenTitles[album.folder] ?? proposed },
                                                              set: { model.chosenTitles[album.folder] = $0 }))
                                .textFieldStyle(.field).frame(maxWidth: 420)
                        }
                        .padding(.vertical, 2)
                    }
                    if chosen != nil {
                        Text(L("The new picture will be shrunk to %@ px and written into every track, after confirmation.", "\(Cover.maxSide)"))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.callout.weight(.medium))
                Text(album.displayName).font(.system(size: 38, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                if !album.displayArtist.isEmpty {
                    Text(album.displayArtist).font(.title2).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(facts + (album.mainPicture == nil && chosen == nil ? "" : L(" · cover ") + coverCaption.prefix(1).lowercased() + coverCaption.dropFirst()))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Text(model.relativePath(album)).font(.caption).foregroundStyle(.tertiary).textSelection(.enabled).lineLimit(1)
                actions.padding(.top, 12)
            }
            Spacer(minLength: 0)
        }
    }

    private func field(_ label: String, _ prompt: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(prompt, text: text).textFieldStyle(.field)
        }
    }

    private var albumFields: some View {
        HStack(alignment: .bottom, spacing: 12) {
            field(L("Album"), L("Album"), $draft.album)
            field(L("Album artist"), L("Empty on the drive"), $draft.albumArtist)
            if draft.albumArtist.isEmpty, let artist = draft.commonArtist {
                Button(L("Set “%@”", "\(artist)")) { draft.albumArtist = artist }.fixedSize()
            }
            field(L("Year"), L("Year"), $draft.year).frame(width: 80)
        }
    }

    private var trackList: some View {
        let tracks = Dictionary(uniqueKeysWithValues: album.tracks.map { ($0.url, $0) })
        return VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("").frame(width: 30)
                Text(L("No.")).frame(width: 36, alignment: .leading)
                Text(L("Title")).frame(maxWidth: .infinity, alignment: .leading)
                Text(L("Artist")).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "clock").frame(width: 50, alignment: .trailing)
            }
            .font(.caption.weight(.semibold)).textCase(.uppercase).kerning(0.5).foregroundStyle(.tertiary)
            .padding(.horizontal, 12).padding(.bottom, 6)
            Divider().padding(.bottom, 4)
            ForEach($draft.rows) { $row in
                if let track = tracks[row.url] { TrackRow(row: $row, track: track, album: album) }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                navigation
                header
                albumFields
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("Tracks")).font(.title3.weight(.semibold))
                        Spacer()
                        Button(L("Complete from MusicBrainz…")) { model.tagSearchAlbum = album }.controlSize(.regular)
                    }
                    trackList
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) { backdrop }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasUnsavedTags {
                HStack(spacing: 10) {
                    Image(systemName: "pencil.circle.fill").foregroundStyle(Color.brand)
                    Text(L("Unsaved changes")).font(.callout.weight(.medium))
                    Spacer()
                    Button(L("Revert")) { draft = TagDraft(album) }
                    Button(L("Save")) { model.saveTags(draft.edit(from: TagDraft(album)), for: album) }
                        .keyboardShortcut("s")
                        .buttonStyle(.pill(.primary))
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .onChange(of: album.tracks.map { [$0.url.path, $0.title, $0.artist, $0.album, $0.albumArtist, $0.trackNumber, $0.year] }) {
            draft = TagDraft(album, suggest: true)     // The album was re-read after a write.
        }
        .onChange(of: model.tagProposals[album.folder]) { _, details in
            guard let details else { return }
            draft.apply(details, to: album)
            model.tagProposals[album.folder] = nil
        }
    }
}

/// One track of the album page: play on the left, then its editable number, title and artist.
struct TrackRow: View {
    @EnvironmentObject var player: Player
    @Binding var row: TagDraft.Row
    let track: Track
    let album: Album
    @State private var hovered = false

    var body: some View {
        let current = player.isCurrent(track)
        let playable = Player.canPlay(track)
        HStack(spacing: 10) {
            Button {
                if current { player.toggle() } else { player.play(track, in: album) }
            } label: {
                Group {
                    if current && player.isPlaying && !hovered {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true).foregroundStyle(Color.brand)
                    } else {
                        Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(current ? Color.brand : hovered ? Color.primary : Color.primary.opacity(0.25))
                    }
                }
                .frame(width: 30, height: 30)
                .background(hovered && playable ? Color.primary.opacity(0.1) : .clear, in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!playable)
            .help(playable ? L("Listen to %@", "\(row.url.lastPathComponent)") : L("Ogg and Opus need ffmpeg to be played."))
            Group {
                TextField(L("No."), text: $row.number).frame(width: 36).foregroundStyle(.secondary).monospacedDigit().modifier(EditableCell(shown: hovered && row.editable))
                TextField(row.url.lastPathComponent, text: $row.title).font(.body.weight(.medium))
                    .foregroundStyle(current ? Color.brand : .primary).modifier(EditableCell(shown: hovered && row.editable))
                TextField(L("Artist"), text: $row.artist).foregroundStyle(.secondary).modifier(EditableCell(shown: hovered && row.editable))
            }
            .textFieldStyle(.plain)
            .disabled(!row.editable)
            Text(Player.clock(Double(track.lengthMilliseconds) / 1000))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(current ? Color.brand.opacity(0.13) : hovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovered = $0 }
        .help(row.url.lastPathComponent)
    }
}

/// Where the button of a drive's profile goes in its tile.
private struct ProfileSlot: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
