import AppKit
import SwiftUI
import TuneMenderCore

private extension FlyingDock.Module {
    var title: String {
        switch self {
        case .artwork: L("Cover")
        case .lyrics: L("Lyrics")
        case .sleepTimer: L("Sleep timer")
        case .studio: L("Studio")
        case .enhancer: L("Enhancer")
        }
    }

    var preferred: CGSize {
        switch self {
        case .artwork: CGSize(width: 320, height: 350)
        case .lyrics: CGSize(width: 380, height: 490)
        case .sleepTimer: CGSize(width: 350, height: 290)
        case .studio: CGSize(width: 560, height: 420)
        case .enhancer: CGSize(width: 420, height: 410)
        }
    }

    var minimum: CGSize {
        switch self {
        case .artwork: CGSize(width: 140, height: 150)
        case .lyrics: CGSize(width: 285, height: 255)
        case .sleepTimer: CGSize(width: 312, height: 255)
        case .studio: CGSize(width: 330, height: 250)
        case .enhancer: CGSize(width: 330, height: 280)
        }
    }
}

struct FlyingModulesMenu: View {
    @ObservedObject var visual: Visual

    var body: some View {
        ForEach(FlyingDock.Module.allCases, id: \.self) { module in
            Toggle(module.title, isOn: Binding(get: {
                visual.flyingPlayer?.modules.shows(module) == true
            }, set: { show in
                if show && visual.flyingPlayer == nil {
                    visual.playerDetached = true
                    visual.syncFlyingPlayer()
                }
                visual.flyingPlayer?.modules.show(module, show)
            }))
        }
    }
}

/// Extra windows have their own preferences. The three original windows are roots,
/// so older installations can retain their queue and equaliser choices unchanged.
@MainActor
final class FlyingModules: NSObject, NSWindowDelegate {
    typealias Module = FlyingDock.Module
    private static let key = "flyingAdditionalModules"
    private unowned let controller: FlyingPlayerController
    private var panels = [String: FlyingPanel]()
    private var places = [String: FlyingDock.Placement]()
    private var fullscreen = Set<String>()
    private var dragging: String?
    private var offset = CGPoint.zero
    private var scale: CGFloat { controller.visual.loadedClassic == nil ? 1 : controller.classicDrawnScale() }
    private var anchors: [String: FlyingPanel] {
        var roots = ["reader": controller.reader]
        if controller.visual.flyingEqualiser != .hidden { roots["equaliser"] = controller.equaliser }
        if controller.visual.flyingQueue != .hidden { roots["queue"] = controller.queue }
        return roots
    }

    init(_ controller: FlyingPlayerController) {
        self.controller = controller
        super.init()
    }

    func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode([String: FlyingDock.Placement].self, from: data) else { return }
        places = saved.filter { Module(rawValue: $0.key) != nil && !$0.value.frame.isEmpty && $0.value.scale > 0 }
        for module in Module.allCases where places[module.rawValue]?.visible == true { open(module) }
        layout()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(places) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    func shows(_ module: Module) -> Bool { panels[module.rawValue] != nil }

    func show(_ module: Module, _ show: Bool) {
        guard show != shows(module) else { return }
        let key = module.rawValue
        if show {
            if places[key] == nil {
                let reader = controller.reader.frame
                let proposal = FlyingDock.frame(size: module.preferred, side: .right, anchor: reader)
                var placement = FlyingDock.snap(key, proposed: proposal, anchors: frames, places: places, distance: .infinity)
                placement.scale = scale
                places[key] = placement
            }
            places[key]?.visible = true
            open(module)
        } else {
            places[key]?.visible = false
            dispose(key)
            if controller.visual.solo { controller.reader.makeKey() }
        }
        layout()
        save()
        controller.visual.objectWillChange.send()
    }

    private func open(_ module: Module) {
        let key = module.rawValue
        guard let placement = places[key] else { return }
        let window = FlyingPanel(contentRect: placement.frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        controller.configure(window, identifier: "flying-" + key, takesKeys: true)
        if module == .studio { window.collectionBehavior = [.fullScreenPrimary] }
        window.delegate = self
        window.title = module.title
        let model = controller.model
        let view = FlyingModuleView(module: module, close: { [weak self] in self?.show(module, false) },
                                    drag: { [weak self] event in self?.drag(key, event) })
            .environmentObject(model).environmentObject(controller.visual)
            .environmentObject(model.player).environmentObject(model.player.playhead)
            .environmentObject(model.booth).preferredColorScheme(.dark)
        let host = FlyingHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        panels[key] = window
        window.orderFrontRegardless()
    }

    private func dispose(_ key: String) {
        guard let panel = panels.removeValue(forKey: key) else { return }
        panel.delegate = nil
        if dragging == key { dragging = nil }
        fullscreen.remove(key)
        panel.parent?.removeChildWindow(panel)
        for child in panel.childWindows ?? [] { panel.removeChildWindow(child) }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    func close() {
        for key in Array(panels.keys) { dispose(key) }
    }

    func setLevel(_ level: NSWindow.Level) {
        for (key, panel) in panels where !fullscreen.contains(key) { panel.level = level }
    }

    private var frames: [String: CGRect] {
        anchors.merging(panels) { first, _ in first }.filter { !fullscreen.contains($0.key) }.mapValues(\.frame)
    }

    func layout() {
        guard dragging == nil, !panels.isEmpty else { return }
        var pending = places.filter { panels[$0.key] != nil && !fullscreen.contains($0.key) }
        for (key, place) in pending {
            guard let module = Module(rawValue: key) else { continue }
            panels[key]?.minSize = module.minimum
            pending[key]?.frame.size = place.size(at: scale, minimum: module.minimum)
        }
        let layout = FlyingDock.modules(anchors: anchors.mapValues(\.frame), places: pending,
                                        screens: NSScreen.screens.map(\.visibleFrame))
        let all = anchors.merging(panels) { first, _ in first }
        for (key, panel) in panels where panel.parent !== layout.parents[key].flatMap({ all[$0] }) {
            panel.parent?.removeChildWindow(panel)
        }
        // Move all roots first. AppKit also moves a parent's existing children.
        for key in pending.keys.sorted(by: { depth($0, layout) < depth($1, layout) }) {
            guard let panel = panels[key], let frame = layout.frames[key] else { continue }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if let parent = layout.parents[key].flatMap({ all[$0] }), panel.parent !== parent {
                parent.addChildWindow(panel, ordered: .above)
            }
        }
    }

    private func depth(_ key: String, _ layout: FlyingDock.ModuleLayout) -> Int {
        var key = key, count = 0
        while let parent = layout.parents[key] { key = parent; count += 1 }
        return count
    }

    private func drag(_ key: String, _ event: NSEvent) {
        guard let panel = panels[key], !fullscreen.contains(key) else { return }
        let mouse = NSEvent.mouseLocation
        if event.type == .leftMouseDown {
            offset = CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
            return
        }
        if event.type == .leftMouseDragged {
            if dragging != key {
                dragging = key
                panel.parent?.removeChildWindow(panel)
            }
            panel.setFrameOrigin(CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
            return
        }
        guard dragging == key else { return }
        dragging = nil
        var choice = FlyingDock.snap(key, proposed: panel.frame, anchors: frames, places: places)
        choice.scale = scale
        places[key] = choice
        save()
        layout()
    }

    private func name(_ notification: Notification) -> String? {
        guard let window = notification.object as? NSWindow else { return nil }
        return panels.first { $0.value === window }?.key
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let key = name(notification), let panel = panels[key], !fullscreen.contains(key) else { return }
        places[key]?.frame = panel.frame
        places[key]?.scale = scale
        layout()
        save()
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        guard let key = name(notification) else { return }
        fullscreen.insert(key)
        panels[key]?.level = .normal
        layout()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let key = name(notification) else { return }
        fullscreen.remove(key)
        setLevel(controller.reader.level)
        layout()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let name = panels.first(where: { $0.value === sender })?.key, let module = Module(rawValue: name) {
            show(module, false)
        }
        return false
    }
}

private struct ModuleDrag: NSViewRepresentable {
    let drag: (NSEvent) -> Void
    final class Grip: NSView {
        var drag: ((NSEvent) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { drag?(event) }
        override func mouseDragged(with event: NSEvent) { drag?(event) }
        override func mouseUp(with event: NSEvent) { drag?(event) }
    }
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) { view.drag = drag }
}

private struct FlyingModuleView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var visual: Visual
    @EnvironmentObject private var player: Player
    let module: FlyingDock.Module
    let close: () -> Void
    let drag: (NSEvent) -> Void

    private var border: CGImage? {
        guard let frames = visual.loadedClassic?.frames else { return nil }
        let preferred = module == .studio ? frames["AVS"] : frames["GEN"]
        return (preferred ?? frames["GEN"] ?? frames["AVS"]).flatMap(ClassicMainView.image(from:))
    }

    var body: some View {
        let frame = border
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(module.title).font(.headline).padding(.leading, 12).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .overlay { ModuleDrag(drag: drag) }
                CoverButton(symbol: "xmark", tint: .white, side: 28, action: close).help(L("Close"))
            }.frame(height: 30).background(frame == nil ? Color.white.opacity(0.08) : Color.black.opacity(0.3))
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, frame == nil ? 0 : 11)
                .padding(.bottom, frame == nil ? 0 : 14)
                .disabled(model.blocksPlayback)
        }
        .background {
            if let frame {
                Image(decorative: frame, scale: 1)
                    .resizable(capInsets: EdgeInsets(top: 20, leading: 11, bottom: 14, trailing: 11))
                    .interpolation(.none)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(Rectangle().stroke(Color.white.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
    }

    @ViewBuilder private var content: some View {
        switch module {
        case .artwork:
            if let image = player.coverShown(model.thumbnails) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Label(L("No cover"), systemImage: "music.note")
            }
        case .lyrics: LyricsPanel(module: true)
        case .sleepTimer: FlyingTimer()
        case .enhancer: FlyingEnhancer()
        case .studio: VisualStudio(visual: visual, close: close)
        }
    }
}

private struct FlyingTimer: View {
    @EnvironmentObject private var player: Player
    @State private var action: SleepTimer.Action = .fade
    @State private var custom = "30"
    private var minutes: Int? { Int(custom).flatMap { (1...1440).contains($0) ? $0 : nil } }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(player.sleep?.label(at: context.date) ?? (player.stopsAfterTrack ? L("At the end of this track") : "—"))
                        .font(.title2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }
                HStack {
                    ForEach([15, 30, 45, 60, 90], id: \.self) { value in
                        Button("\(value)") { custom = String(value) }
                    }
                    Text(L("Minutes")).font(.caption)
                }
                HStack {
                    TextField(L("Minutes"), text: $custom).frame(width: 58)
                    Picker(L("Sleep timer"), selection: $action) {
                        Text(L("Fade to pause")).tag(SleepTimer.Action.fade)
                        Text(L("Pause")).tag(SleepTimer.Action.pause)
                        Text(L("Stop")).tag(SleepTimer.Action.stop)
                    }.labelsHidden()
                }
                Button(player.sleep == nil ? L("Start the timer") : L("Change the timer")) {
                    if let minutes { player.setSleep(.minutes(minutes), action: action) }
                }.buttonStyle(.borderedProminent).disabled(minutes == nil)
                Button(L("At the end of this track")) { player.setSleep(.endOfTrack) }
                Button(L("Cancel the timer")) { player.setSleep(nil) }
                    .disabled(player.sleep == nil && !player.stopsAfterTrack)
            }.padding()
        }
        .onChange(of: player.sleep, initial: true) { _, value in
            if let value, case .minutes(let minutes) = value.choice {
                custom = String(minutes)
                action = value.action
            }
        }
    }
}
