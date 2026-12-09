import AppKit
import Foundation
import TuneMenderCore

struct PlayerSelection<ID: Hashable> {
    var ids: Set<ID> = []
    var cursor: ID?
    private var anchor: ID?

    mutating func choose(_ id: ID, in order: [ID], modifiers: NSEvent.ModifierFlags = []) {
        if modifiers.contains(.shift), let anchor, let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) {
            ids = Set(order[min(a, b)...max(a, b)])
        } else if modifiers.contains(.command) {
            if !ids.insert(id).inserted { ids.remove(id) }
            anchor = id
        } else { ids = [id]; anchor = id }
        cursor = id
    }

    mutating func step(_ delta: Int, in order: [ID], extend: Bool) {
        guard !order.isEmpty else { return }
        let next = cursor.flatMap { order.firstIndex(of: $0) }.map { $0 + delta } ?? (delta > 0 ? 0 : order.count - 1)
        guard order.indices.contains(next) else { return }
        choose(order[next], in: order, modifiers: extend ? .shift : [])
    }

    mutating func retain(_ valid: Set<ID>) {
        ids.formIntersection(valid)
        if let cursor, !valid.contains(cursor) { self.cursor = nil }
        if let anchor, !valid.contains(anchor) { self.anchor = nil }
    }

    /// Everything the queue holds, with the current track as the cursor and anchor where it stands.
    mutating func selectAll(_ order: [ID], cursor wanted: ID? = nil) {
        ids = Set(order)
        cursor = wanted.flatMap { order.contains($0) ? $0 : nil } ?? order.first
        anchor = cursor
    }
}

/// What the listening queue keeps of the old workshop's navigation: the delivery of a drop.
/// The model is passed with the drop, since nothing attaches it to this view any more.
enum PlayerBrowser {
    @MainActor
    static func receive(_ payloads: [String], at place: QueueDrop.Place, into player: Player, model: AppModel) {
        let position: Int
        if case .before(let id) = place {
            // The anchor may have gone while the drag was being read: the drop is abandoned.
            guard let anchor = player.lineup.ids.firstIndex(of: id) else { return }
            position = anchor
        } else { position = player.queue.count }
        // What was taken from a drive is not for the queue, and must not be sent by a later drop on a drive.
        model.draggingAlbums = []
        if payloads.count == 1, let text = payloads.first, text.hasPrefix("occurrences:") {
            // Occurrences of the queue itself, duplicates included, moved as one.
            model.library.dragging = []
            let ids = Set(text.dropFirst(12).split(separator: "\n").compactMap { UUID(uuidString: String($0)) })
            let offsets = IndexSet(player.lineup.ids.indices.filter { ids.contains(player.lineup.ids[$0]) })
            guard !offsets.isEmpty else { return }
            player.move(offsets, to: position, byHand: true)
        } else {
            // Tracks and whole albums of the collection; anything else (a playlist entry, an album
            // of a drive) resolves to nothing and the drop has no effect. `carried` clears what was
            // dragged once it has read it.
            let tracks = model.library.carried(payloads)
            guard !tracks.isEmpty else { return }
            player.insert(tracks, at: position)
        }
    }
}
