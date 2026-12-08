import SwiftUI
import Combine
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
}

/// The collection index and folded search text change independently of clicks and playback ticks.
@MainActor
final class PlayerBrowser: ObservableObject {
    enum Tab { case albums, all }
    @Published var tab: Tab = .albums { didSet { if tab != oldValue { opened = nil; resetResults() } } }
    @Published var search = "" { didSet { if search != oldValue { resetResults() } } }
    @Published private(set) var opened: String?
    @Published var selection = PlayerSelection<String>()
    private(set) var albums: [LibraryAlbum] = []
    private(set) var albumIDs: [String] = []
    private(set) var rows: [LibraryTrack] = []
    private(set) var rowIDs: [String] = []
    private(set) var truncated = false
    private var albumIndex: [String: LibraryAlbum] = [:]
    private var tracks: [LibraryTrack] = []
    private var byPath: [String: LibraryTrack] = [:]
    private var folded: [String: String] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private weak var store: LibraryStore?
    var album: LibraryAlbum? { opened.flatMap { albumIndex[$0] } }
    var showsGrid: Bool { tab == .albums && opened == nil && words.isEmpty }
    var showsAlbum: Bool { album != nil && words.isEmpty }
    var displayedIDs: [String] { showsGrid ? albumIDs : rowIDs }
    private var words: [Substring] = []

    func attach(_ store: LibraryStore) {
        guard self.store !== store else { return }
        self.store = store
        subscriptions.removeAll()
        store.$albums.sink { [weak self] albums in
            guard let self else { return }
            self.albums = albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            self.albumIDs = self.albums.map(\.id)
            self.albumIndex = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
            if let opened = self.opened, self.albumIndex[opened] == nil { self.opened = nil }
            self.refresh()
        }.store(in: &subscriptions)
        store.$tracks.sink { [weak self] tracks in
            guard let self else { return }
            self.byPath = Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            self.tracks = tracks.filter { seen.insert($0.path).inserted }
            self.folded.removeAll()
            self.refresh()
        }.store(in: &subscriptions)
    }

    private func resetResults() {
        selection = PlayerSelection()
        refresh()
    }

    private func refresh() {
        words = BoothLibrary.plain(search).split(separator: " ")
        truncated = false
        if showsGrid { rows = [] }
        else if showsAlbum { rows = album?.tracks ?? [] }
        else {
            rows = []
            for track in tracks {
                if !words.isEmpty {
                    let text = folded[track.path] ?? BoothLibrary.plain([track.title, track.artist, track.album, track.fileName].joined(separator: " "))
                    folded[track.path] = text
                    guard words.allSatisfy({ text.contains($0) }) else { continue }
                }
                if rows.count == 1500 { truncated = true; break }
                rows.append(track)
            }
        }
        rowIDs = rows.map(\.path)
        selection.retain(Set(displayedIDs))
    }

    func open(_ id: String?) {
        opened = id
        resetResults()
    }

    /// The visible order defines the drag, regardless of the order in which the user selected items.
    func carried(_ id: String) -> [String] {
        selection.ids.contains(id) ? displayedIDs.filter(selection.ids.contains) : [id]
    }

    func selectedTracks() -> [LibraryTrack] {
        let ids = displayedIDs.filter(selection.ids.contains)
        return showsGrid ? albumTracks(ids) : ids.compactMap { byPath[$0] }
    }

    private func albumTracks(_ ids: [String]) -> [LibraryTrack] {
        ids.flatMap { albumIndex[$0]?.tracks ?? [] }
    }

    func provider(for id: String) -> NSItemProvider {
        let ids = carried(id)
        // The sidebar uses its own drag state for transfers and edits to saved playlists.
        store?.dragging = []
        store?.model?.draggingAlbums = []
        if showsGrid {
            return NSItemProvider(object: ids.joined(separator: "\n") as NSString)
        }
        let data = try! JSONEncoder().encode(ids)
        return NSItemProvider(object: ("tracks:" + String(decoding: data, as: UTF8.self)) as NSString)
    }

    func receive(_ payloads: [String], at place: QueueDrop.Place, into player: Player) {
        store?.dragging = []
        let position: Int
        if case .before(let id) = place {
            guard let anchor = player.lineup.ids.firstIndex(of: id) else { return }
            position = anchor
        } else { position = player.queue.count }
        if payloads.count == 1, let text = payloads.first, text.hasPrefix("occurrences:") {
            guard place != .header else { return }
            let ids = Set(text.dropFirst(12).split(separator: "\n").compactMap { UUID(uuidString: String($0)) })
            let offsets = IndexSet(player.lineup.ids.indices.filter { ids.contains(player.lineup.ids[$0]) })
            player.move(offsets, to: position)
        } else {
            let tracks = payloads.flatMap(resolve)
            if place == .header { player.playNow(tracks) } else { player.insert(tracks, at: position) }
        }
    }

    func resolve(_ payload: String) -> [LibraryTrack] {
        if payload.hasPrefix("tracks:") {
            guard let paths = try? JSONDecoder().decode([String].self, from: Data(payload.dropFirst(7).utf8)) else { return [] }
            return paths.compactMap { byPath[$0] }
        }
        if payload.hasPrefix("track:") { return byPath[String(payload.dropFirst(6))].map { [$0] } ?? [] }
        return albumTracks(payload.components(separatedBy: "\n"))
    }
}
