import CoreGraphics
import Foundation

/// A floating window that shows nothing but a scene: where it is, and what it shows.
public struct ScenePanel: Codable, Identifiable, Equatable {
    /// What a panel shows: the scene of the player, one of its own, or scenes it changes by itself.
    public enum Mode: String, Codable { case follow, fixed, own }

    public var id: UUID
    /// Where it is as a window, in the coordinates of the screens; kept while it is in full screen.
    public var frame: CGRect
    /// The screen it is on, by the identifier the system gives it.
    public var screen: String?
    public var full: Bool
    public var mode: Mode
    public var scene: String?
    /// Whether the title of a track shows for a moment when it starts.
    public var showsTrack: Bool

    public init(id: UUID = UUID(), frame: CGRect, screen: String?, full: Bool = false, mode: Mode = .follow, scene: String? = nil, showsTrack: Bool = false) {
        self.id = id; self.frame = frame; self.screen = screen; self.full = full
        self.mode = mode; self.scene = scene; self.showsTrack = showsTrack
    }

    /// The scene it draws; nil is that of the player.
    public var shownScene: String? { mode == .follow ? nil : scene }

    /// A screen that is plugged in: its identifier, its whole frame, and what the menu bar and the Dock leave of it.
    public struct Screen: Equatable {
        public let id: String
        public let frame: CGRect
        public let visible: CGRect
        public init(id: String, frame: CGRect, visible: CGRect) { self.id = id; self.frame = frame; self.visible = visible }
    }

    /// The panel as it can be shown on the screens there are, the main one first. On its own screen it
    /// is as it was. When that screen is gone it comes back as a window on the main one.
    public func placed(on screens: [Screen]) -> ScenePanel {
        guard let main = screens.first else { return self }
        var panel = self
        if let own = screens.first(where: { $0.id == screen }) {
            // A window that no longer touches its screen (a screen that changed size) is brought back onto it.
            if !frame.intersects(own.frame) { panel.frame = ScenePanel.centred(frame.size, in: own.visible) }
            return panel
        }
        panel.screen = main.id
        panel.full = false
        panel.frame = ScenePanel.centred(frame.size, in: main.visible)
        return panel
    }

    private static func centred(_ size: CGSize, in area: CGRect) -> CGRect {
        let width = min(max(size.width, 240), area.width), height = min(max(size.height, 135), area.height)
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    /// The scene a panel that changes by itself goes to: another than its own, and one that no other
    /// panel shows as long as there is such a scene.
    public static func pick<G: RandomNumberGenerator>(among offered: [String], current: String?, elsewhere: Set<String>, using generator: inout G) -> String? {
        let others = offered.filter { $0 != current }
        return others.filter { !elsewhere.contains($0) }.randomElement(using: &generator) ?? others.randomElement(using: &generator)
    }
}
