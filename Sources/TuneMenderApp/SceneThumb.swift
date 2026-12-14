import SwiftUI
import AppKit
import TuneMenderCore

/// The setting that lets the scene play in the bar of the player.
enum ScenePreviewSetting {
    static let key = "animateScenePreview"
}

/// The scene as a small picture of the bar: drawn live at 15 frames a second, paused as soon as it
/// would cost without being seen, and five fixed bars when it cannot be drawn at all.
struct SceneThumb: View {
    var width: CGFloat
    var height: CGFloat
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var visual: Visual
    @EnvironmentObject private var booth: Booth
    @AppStorage(ScenePreviewSetting.key) private var animates = true
    /// The host window is on screen, not reduced, and the application is not hidden.
    @State private var onScreen = true
    /// The surface in place has put a first picture on screen.
    @State private var ran = false

    /// The scene that would be drawn, nil when there is none or when the graphics card refused it.
    private var scene: SceneFile? {
        guard let scene = visual.scene(nil), visual.refused[scene.id] == nil else { return nil }
        return scene
    }

    /// Off, without a scene or without Metal, the picture is five bars and no surface is made.
    private var draws: Bool {
        visual.external.engine == .native && animates && scene != nil && visual.graphics.device != nil
    }

    /// Nothing moves unless it is heard and seen, and unless the scene is not already shown large.
    private var paused: Bool {
        if !player.isPlaying && !booth.onAir { return true }
        if visual.expanded || visual.stage { return true }
        if booth.shown { return true }
        return !onScreen
    }

    var body: some View {
        Group {
            // A scene held before it ever drew would be a black square: the bars stand in until it has run once.
            if visual.external.engine != .native {
                EngineThumbnail()
            } else if draws, ran || !paused {
                // The bars stay over the surface until its first picture is there.
                ZStack {
                    SceneView(scene: nil, framesPerSecond: 15, small: true, paused: paused, firstFrame: { ran = true })
                    if !ran { SceneBars() }
                }
            } else {
                SceneBars()
            }
        }
        // A surface made anew has drawn nothing: it says itself when its first picture is on screen.
        .onChange(of: draws) { _, on in if !on { ran = false } }
        .frame(width: width, height: height)
        .clipped()
        .background(HostWindowProbe { onScreen = $0 })
        // The whole button is the target: the view of the scene must not swallow the click.
        .allowsHitTesting(false)
    }
}

/// Five fixed bars in the colours of the brand: the picture shown when no scene can be drawn.
struct SceneBars: View {
    private static let heights: [CGFloat] = [0.34, 0.62, 1, 0.58, 0.30]
    private static let opacities: [Double] = [0.35, 0.55, 0.85, 0.55, 0.35]

    var body: some View {
        GeometryReader { box in
            HStack(alignment: .center, spacing: max(1, box.size.width * 0.06)) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule()
                        .fill(Color.brand.opacity(Self.opacities[index]))
                        .frame(height: max(1, box.size.height * Self.heights[index]))
                }
            }
            .padding(.horizontal, max(1, box.size.width * 0.08))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        }
        .clipped()
    }
}

/// The fixed drawings of the menu: a scene in the window of the application, on a screen, or in a
/// small floating window. Never a scene drawn by the graphics card.
struct SceneSketch: View {
    enum Kind { case window, screen, floating }
    let kind: Kind

    @ViewBuilder var body: some View {
        switch kind {
        case .window: appWindow
        case .screen: screen
        case .floating: floating
        }
    }

    private var appWindow: some View {
        ZStack {
            Color.black
            HStack(spacing: 0) {
                Rectangle().fill(Color.white.opacity(0.14)).frame(width: 13)
                SceneBars()
            }
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
        }
        .frame(width: 64, height: 40)
    }

    private var screen: some View {
        VStack(spacing: 2) {
            SceneBars()
                .frame(width: 56, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                }
            RoundedRectangle(cornerRadius: 0.5).fill(Color.white.opacity(0.35)).frame(width: 4, height: 2)
            RoundedRectangle(cornerRadius: 0.75).fill(Color.white.opacity(0.35)).frame(width: 18, height: 1.5)
        }
        .frame(width: 64, height: 40)
    }

    private var floating: some View {
        ZStack {
            Color.black
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Color.black.opacity(0.6)).frame(width: 2, height: 2)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 8)
                .background(Color.white.opacity(0.85))
                SceneBars()
            }
            .frame(width: 56, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.white.opacity(0.8), lineWidth: 1)
                .frame(width: 56, height: 40)
        }
        .frame(width: 64, height: 40)
    }
}

/// The menu of the single button of the visualisations: words, fixed drawings, and the panels.
struct SceneMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var visual: Visual
    /// Watched too: what the lines can do depends on what plays, and the scene reads it without telling.
    @ObservedObject var player: Player
    @ObservedObject var booth: Booth
    @Binding var shown: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Each line does something or is greyed: the page of the scene needs a track, the others a sound.
            // Alone, there is no window to show a scene in or over.
            row(.window, L("Visualization in this window"), L("in place of the page · key V"), enabled: player.current != nil && !booth.shown && !visual.solo) {
                visual.setStage(false)
                visual.expanded = true
            }
            row(.screen, L("Visualization in full screen"), L("on the screen of this window"), enabled: visual.sounding && !visual.solo) {
                visual.setStage(true)
            }
            row(.floating, L("New visualization window"), L("free, to put on another screen"), enabled: visual.sounding) {
                visual.newPanel()
            }
            if !visual.panels.isEmpty {
                closeRow(visual.panels.count == 1 ? L("Close the visualization window") : L("Close the visualization windows (%@)", String(visual.panels.count))) {
                    visual.closePanels()
                }
            } else if visual.hasSavedPanels {
                closeRow(L("Reopen the visualization windows"), enabled: visual.sounding) {
                    visual.togglePanels()
                }
            }
        }
        .frame(width: 350)
        .padding(.vertical, 6)
        // A job that starts while the menu is open closes it: nothing opens over its card.
        .onChange(of: model.isBusy) { _, busy in if busy { shown = false } }
    }

    private func row(_ kind: SceneSketch.Kind, _ title: String, _ subtitle: String, enabled: Bool,
                     action: @escaping () -> Void) -> some View {
        Button {
            action()
            shown = false
        } label: {
            HStack(spacing: 12) {
                SceneSketch(kind: kind)
                    .frame(width: 64, height: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 350, height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private func closeRow(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            action()
            shown = false
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, height: 40)
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 350, height: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// Watches the window that hosts the thumb: a picture nobody sees does not animate.
struct HostWindowProbe: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.changed = changed
        view.report()
    }

    final class ProbeView: NSView {
        var changed: ((Bool) -> Void)?
        private weak var watched: NSWindow?
        private var observers: [NSObjectProtocol] = []
        private var reported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch(window)
            report()
        }

        private func watch(_ window: NSWindow?) {
            guard window !== watched else { return }
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            watched = window
            guard let window else { return }
            let center = NotificationCenter.default
            let names: [(Notification.Name, Any?)] = [
                (NSWindow.didChangeOcclusionStateNotification, window),
                (NSWindow.didMiniaturizeNotification, window),
                (NSWindow.didDeminiaturizeNotification, window),
                (NSApplication.didHideNotification, nil),
                (NSApplication.didUnhideNotification, nil),
            ]
            for (name, object) in names {
                observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.report() }
                })
            }
        }

        /// A window not yet made is not held back: the first notification tells where it is.
        func report() {
            let visible: Bool
            if let window = watched ?? window {
                visible = window.occlusionState.contains(.visible) && !window.isMiniaturized && !NSApp.isHidden
            } else {
                visible = true
            }
            guard visible != reported else { return }
            reported = visible
            // Told after the update that may have asked for it: the state of the view changes.
            Task { @MainActor [weak self] in self?.changed?(visible) }
        }
    }
}
