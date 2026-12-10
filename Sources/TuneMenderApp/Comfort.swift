import SwiftUI
import AppKit
import Combine
import UserNotifications
import TuneMenderCore

// MARK: - The player in the menu bar

/// The icon of the menu bar player: the note alone, full while the music plays.
struct MenuBarLabel: View {
    @ObservedObject var player: Player

    var body: some View {
        Image(systemName: "music.note")
            .symbolVariant(player.isPlaying ? .fill : .none)
    }
}

/// The player in the menu bar, 300 points wide: what plays, the transport and the volume, then
/// the way back to the window.
struct MenuBarPlayerView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player

    /// A job that writes or deletes blocks the player; one that only reads leaves it alone.
    private var blocked: Bool { model.isBusy && model.progress?.keepsPlaying != true }

    private func title(_ track: Track) -> String {
        track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
    }

    private func subtitle(_ track: Track) -> String {
        let album = player.albumName.isEmpty ? track.album : player.albumName
        return [track.artist, album].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// The window comes back: out of solo, or simply in front of the other applications.
    private func openWindow() {
        guard let model = AppModel.current else { return }
        if model.player.visual.solo {
            model.leaveSolo()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
        }
    }

    private var position: Binding<Double> {
        Binding(get: { player.position }, set: { player.position = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let track = player.current {
                HStack(spacing: 10) {
                    CoverThumbnail(image: player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }, side: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(track)).font(.headline).lineLimit(1)
                        Text(subtitle(track)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                // The plain bar of the menu: dragged, it moves in the track as the one of the window.
                Slider(value: position, in: 0...max(player.duration, 0.2)) { editing in
                    player.isScrubbing = editing
                    if !editing { player.seek(to: player.position) }
                }
                .controlSize(.regular)
                .disabled(blocked)
                HStack(spacing: 10) {
                    PlayerButton(icon: "backward.fill", size: 12, side: 32, help: L("Previous track")) { player.previous() }
                    PlayerButton(icon: player.isPlaying ? "pause.fill" : "play.fill", size: 13, side: 32,
                                 tint: .brand, help: player.isPlaying ? L("Pause") : L("Play")) { player.toggle() }
                    PlayerButton(icon: "forward.fill", size: 12, side: 32, help: L("Next track")) { player.next() }
                        .disabled(!player.hasNext)
                    Spacer(minLength: 8)
                    PlayerVolume(sliderWidth: 84, buttonSide: 32)
                }
                .disabled(blocked)
            } else {
                Text(L("No track")).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            Button { openWindow() } label: {
                Text(L("Open TuneMender"))
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { NSApp.terminate(nil) } label: {
                Text(L("Quit TuneMender"))
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 300)
        // No ring around the button that has the keyboard, here as in the window.
        .focusEffectDisabled()
    }
}

// MARK: - The cover on the Dock icon

/// Puts the cover of the track being played on the Dock icon, as a square with the application's
/// icon in its corner; without a track or a cover, the usual icon comes back. It follows the track
/// being played, not the play and pause.
@MainActor
final class DockCover {
    private let player: Player
    private var subscriptions = Set<AnyCancellable>()
    private var lastID: UUID?

    init(player: Player) {
        self.player = player
        player.$lineup
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
        player.$cover
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
        refresh(force: true)
    }

    private func schedule() {
        Task { @MainActor in self.refresh() }
    }

    /// The setting changed, or the track did: the Dock icon is made again.
    func refresh(force: Bool = false) {
        let id = player.lineup.currentID
        guard force || id != lastID else { return }
        lastID = id
        guard UserDefaults.standard.bool(forKey: "dockCover"), player.current != nil,
              let cover = player.cover ?? player.albumFolder.flatMap({ AppModel.current?.thumbnails[$0] }) else {
            NSApp.dockTile.contentView = nil
            NSApp.dockTile.display()
            return
        }
        let size = NSApp.dockTile.size
        let side = max(max(size.width, size.height), 64)
        NSApp.dockTile.contentView = CoverTileView(frame: NSRect(x: 0, y: 0, width: side, height: side), cover: cover)
        NSApp.dockTile.display()
    }
}

/// The square of the Dock tile: the cover, cut square, and the icon of the application over its
/// bottom right corner.
private final class CoverTileView: NSView {
    private let cover: CGImage

    init(frame: NSRect, cover: CGImage) {
        self.cover = cover
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { return nil }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let square = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        NSBezierPath(roundedRect: square, xRadius: side * 0.22, yRadius: side * 0.22).addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        // The cover fills the square without being stretched.
        let image = NSImage(cgImage: cover, size: NSSize(width: CGFloat(cover.width), height: CGFloat(cover.height)))
        let scale = max(square.width / image.size.width, square.height / image.size.height)
        let drawn = NSRect(x: square.midX - image.size.width * scale / 2,
                           y: square.midY - image.size.height * scale / 2,
                           width: image.size.width * scale,
                           height: image.size.height * scale)
        image.draw(in: drawn)
        if let icon = NSApp.applicationIconImage {
            let small = side * 0.28
            let gap = side * 0.035
            icon.draw(in: NSRect(x: square.maxX - small - gap, y: square.minY + gap, width: small, height: small))
        }
    }
}

// MARK: - The notification of each new track

/// Says each new track with a notification: its title, the artist and the album, and its cover.
/// Nothing while TuneMender is the active application, nor at a resume after a pause.
@MainActor
final class TrackAnnouncer {
    private let player: Player
    private var subscriptions = Set<AnyCancellable>()
    private var lastID: UUID?
    private var pending: Task<Void, Never>?
    private static let identifier = "tuneMender.track"

    private static var coverFile: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tuneMender-notification-cover.png")
    }

    /// The notification centre needs a bundle: the bare binary run while developing has none.
    private static var available: Bool { Bundle.main.bundleIdentifier != nil }

    init(player: Player) {
        self.player = player
        lastID = player.lineup.currentID
        player.$lineup
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
        player.$isPlaying
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
    }

    /// Asks the system for the right to show notifications; false when it is refused, or impossible.
    static func requestAuthorization(_ completion: @escaping @MainActor (Bool) -> Void) {
        guard available else { completion(false); return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            Task { @MainActor in completion(granted) }
        }
    }

    /// A track may still be loading: the notification waits for it to sound.
    private func schedule() {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            while !Task.isCancelled, self.player.isLoading {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else { return }
            self.announce()
        }
    }

    private func announce() {
        let id = player.lineup.currentID
        guard id != lastID else { return }
        lastID = id
        guard id != nil, UserDefaults.standard.bool(forKey: "trackNotifications"),
              player.isPlaying, !NSApp.isActive, let track = player.current else { return }
        post(track)
    }

    private func post(_ track: Track) {
        guard Self.available else { return }
        let center = UNUserNotificationCenter.current()
        // One at a time: the one of the track before this one goes, with its cover.
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
        Self.removeCoverFile()
        let content = UNMutableNotificationContent()
        content.title = track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title
        let album = player.albumName.isEmpty ? track.album : player.albumName
        content.body = [track.artist, album].filter { !$0.isEmpty }.joined(separator: " — ")
        content.sound = nil
        let cover = player.cover ?? player.albumFolder.flatMap { AppModel.current?.thumbnails[$0] }
        if let cover,
           let data = NSBitmapImageRep(cgImage: cover).representation(using: .png, properties: [:]) {
            try? data.write(to: Self.coverFile)
            if let attachment = try? UNNotificationAttachment(identifier: "cover", url: Self.coverFile, options: nil) {
                content.attachments = [attachment]
            }
        }
        center.add(UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil))
    }

    /// The cover attached to the last notification goes with the next one, and with the application.
    private static func removeCoverFile() {
        try? FileManager.default.removeItem(at: coverFile)
    }

    func cleanUp() {
        pending?.cancel()
        Self.removeCoverFile()
    }
}
