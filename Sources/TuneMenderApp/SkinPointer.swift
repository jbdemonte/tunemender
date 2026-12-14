import AppKit
import TuneMenderCore

/// A separate tracking owner keeps the playlist's mouse-move handler intact.
/// The only clock is a one-shot timer for the next visible animated cursor frame.
@MainActor
final class SkinPointer: NSObject {
    weak var view: NSView?
    weak var controller: FlyingPlayerController?
    private var timer: Timer?
    private var active: String?
    private var index = 0

    @objc func mouseEntered(with event: NSEvent) { update() }
    @objc func cursorUpdate(with event: NSEvent) { update(refresh: true) }
    @objc func mouseMoved(with event: NSEvent) { update() }
    @objc func mouseExited(with event: NSEvent) { stop() }

    func stop() {
        if active != nil { NSCursor.arrow.set() }
        active = nil
        timer?.invalidate()
        timer = nil
    }

    private func update(refresh: Bool = false, advance: Bool = false) {
        guard let view, let window = view.window, window.isVisible,
              window.occlusionState.contains(.visible), !view.isHiddenOrHasHiddenAncestor,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber,
              let controller, !controller.isBlocked, let skin = controller.visual.loadedClassic else { stop(); return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let scale = controller.classicDrawnScale()
        guard view.visibleRect.contains(point), view.hitTest(view.convert(point, to: view.superview)) != nil,
              let base = Self.name(view, Int(point.x / scale), Int(point.y / scale), controller.visual),
              let cursor = skin.cursors[base + ".ANI"] ?? skin.cursors[base + ".CUR"] else { stop(); return }
        if active != base { index = 0; active = base }
        else if advance { index = (index + 1) % cursor.frames.count }
        else if !refresh { return }
        let frame = cursor.frames[index]
        guard let image = ClassicMainView.image(from: frame.image) else { stop(); return }
        NSCursor(image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                 hotSpot: NSPoint(x: frame.x, y: frame.y)).set()
        timer?.invalidate()
        if cursor.frames.count > 1 {
            let next = Timer(timeInterval: frame.seconds, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.update(advance: true) }
            }
            timer = next
            RunLoop.main.add(next, forMode: .common)
        }
    }

    private static func name(_ view: NSView, _ x: Int, _ y: Int, _ visual: Visual) -> String? {
        if view is ClassicMainView {
            let control = visual.classicShaded ? ClassicMainShade.control(at: x, y) : ClassicMainWindow.control(at: x, y)
            switch control {
            case .close: return "CLOSE"
            case .minimise: return "MIN"
            case .shade: return "WINBUT"
            case .titleBar: return "TITLEBAR"
            case .position: return "POSBAR"
            case .volume, .balance: return "VOLBAL"
            case .options: return "MAINMENU"
            case .ticker: return "SONGNAME"
            case .time: return "TIME"
            case .previous, .play, .pause, .stop, .next, .eject: return "CBUTTONS"
            default: return nil
            }
        }
        if view is ClassicEqualiserView {
            switch ClassicEqualiserWindow.control(at: x, y, shaded: visual.classicEqualiserShaded) {
            case .titleBar: return "EQTITLE"
            case .preamp, .band: return "EQSLID"
            case .close: return "EQCLOSE"
            case .shadeVolume, .shadeBalance: return "VOLBAL"
            case .on, .auto, .presets: return "EQBUT"
            default: return nil
            }
        }
        if let playlist = view as? ClassicPlaylistView {
            switch playlist.cursorControl(x: x, y: y) {
            case .titleBar: return "PTITLE"
            case .close: return "PCLOSE"
            case .scrollBar: return "PWS"
            case .resize: return "PSIZE"
            case .rows: return "PWIN"
            default: return nil
            }
        }
        return nil
    }
}
