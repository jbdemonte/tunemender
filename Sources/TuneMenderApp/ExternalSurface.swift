import SwiftUI
import TuneMenderCore

/// No per-frame SwiftUI state. All visible surfaces receive the same CGImage.
struct ExternalSurface: NSViewRepresentable {
    let external: ExternalVisual
    let thumbnail: Bool
    var covered = false

    func makeNSView(context: Context) -> VisualScreen {
        VisualScreen(external: external, thumbnail: thumbnail, covered: covered)
    }

    func updateNSView(_ view: VisualScreen, context: Context) {
        view.covered = covered
    }

    static func dismantleNSView(_ view: VisualScreen, coordinator: ()) { view.detach() }
}

@MainActor
final class VisualScreen: NSView {
    weak var external: ExternalVisual?
    let thumbnail: Bool
    var covered: Bool { didSet { if oldValue != covered { changed() } } }
    private var observers = [NSObjectProtocol]()

    init(external: ExternalVisual, thumbnail: Bool, covered: Bool) {
        self.external = external
        self.thumbnail = thumbnail
        self.covered = covered
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
        if !thumbnail { layer?.backgroundColor = NSColor.black.cgColor }
        external.attach(self)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var active: Bool {
        guard !covered, let window, window.isVisible, !window.isMiniaturized,
              window.occlusionState.contains(.visible), !NSApp.isHidden,
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return false }
        return true
    }

    func display(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let filter: CALayerContentsFilter = external?.engine == .avs ? .nearest : .linear
        layer?.contentsGravity = external?.engine == .goom ? .resizeAspect : .resizeAspectFill
        layer?.magnificationFilter = filter
        layer?.minificationFilter = filter
        layer?.contents = image
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        if let window {
            let notices: [(Notification.Name, AnyObject)] = [
                (NSWindow.didChangeOcclusionStateNotification, window),
                (NSWindow.didChangeBackingPropertiesNotification, window),
                (NSWindow.didMiniaturizeNotification, window), (NSWindow.didDeminiaturizeNotification, window),
                (NSWindow.didEndLiveResizeNotification, window), (NSApplication.didHideNotification, NSApp),
                (NSApplication.didUnhideNotification, NSApp)
            ]
            for (name, object) in notices {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.changed() }
                })
            }
        }
        changed()
    }

    override func viewDidHide() { super.viewDidHide(); changed() }
    override func viewDidUnhide() { super.viewDidUnhide(); changed() }
    override func layout() { super.layout(); changed() }
    private func changed() { external?.scheduleUpdate() }

    private func removeObservers() {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
    }

    func detach() {
        removeObservers()
        external?.detach(self)
        external = nil
    }
}
