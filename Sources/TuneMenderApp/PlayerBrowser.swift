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

/// The workshop's navigation and selection, independent of the booth's source and keyboard.
@MainActor
final class PlayerBrowser: ObservableObject {
    static let tabs: [BrowserCatalog.Source] = [.albums, .artists, .genres, .playlists, .all]
    @Published var tab = BrowserCatalog.Source.albums {
        didSet {
            guard tab != oldValue else { return }
            picked = nil
            opened = nil
            selection = PlayerSelection()
            reload()
        }
    }
    @Published var search = "" { didSet { if search != oldValue { resetResults() } } }
    @Published private(set) var opened: String?
    @Published private(set) var picked: String?
    @Published var selection = PlayerSelection<String>()
    private(set) var groups: [BrowserCatalog.Group] = []
    private(set) var albums: [LibraryAlbum] = []
    private(set) var albumIDs: [String] = []
    private(set) var rows: [BrowserCatalog.Row] = []
    private(set) var rowIDs: [String] = []
    private(set) var truncated = false
    private(set) var missingTracks = 0
    private var observing: AnyCancellable?
    private weak var model: AppModel?
    private var catalog: BrowserCatalog? { model?.browserLibrary.catalog }
    private var words: [Substring] = []
    var album: LibraryAlbum? { opened.flatMap { catalog?.byAlbum[$0] } }
    var groupName: String? { groups.first { $0.id == picked }?.name }
    var showsGroups: Bool { [.artists, .genres, .playlists].contains(tab) && words.isEmpty && opened == nil }
    var showsGrid: Bool { [.albums, .artists, .genres].contains(tab) && opened == nil && words.isEmpty }
    var showsAlbum: Bool { album != nil && words.isEmpty }
    var showsPlaylist: Bool { tab == .playlists && words.isEmpty && picked != nil }
    var displayedIDs: [String] { showsGrid ? albumIDs : rowIDs }

    func attach(_ model: AppModel) {
        guard self.model !== model else { return }
        self.model = model
        observing = model.browserLibrary.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    private func reload() {
        guard let catalog else { return }
        groups = [.artists, .genres, .playlists].contains(tab) ? catalog.groups(in: tab) : []
        if let picked, !groups.contains(where: { $0.id == picked }) { self.picked = nil; opened = nil }
        if picked == nil, let first = groups.first { picked = first.id }
        if let opened {
            let belongs = picked == nil ? catalog.byAlbum[opened] != nil :
                catalog.albums(in: tab, group: picked, orderedByTitle: false).contains { $0.id == opened }
            if !belongs { self.opened = nil }
        }
        refresh()
    }

    func pick(_ id: String) {
        guard id != picked else { return }
        picked = id
        opened = nil
        resetResults()
    }

    private func resetResults() {
        selection = PlayerSelection()
        refresh()
    }

    private func refresh() {
        guard let catalog else { return }
        words = BrowserCatalog.plain(search).split(separator: " ")
        truncated = false
        missingTracks = 0
        albums = []
        rows = []
        if showsGrid {
            if tab == .albums || picked != nil { albums = catalog.albums(in: tab, group: picked, orderedByTitle: true) }
        } else if showsAlbum { rows = album?.tracks.map(BrowserCatalog.Row.init) ?? [] }
        else if tab == .playlists && words.isEmpty { (rows, missingTracks) = catalog.playlistRows(picked) }
        else {
            let found = catalog.matching(catalog.tracks, words: words, limit: BrowserCatalog.rowLimit + 1)
            truncated = found.count > BrowserCatalog.rowLimit
            rows = found.prefix(BrowserCatalog.rowLimit).map(BrowserCatalog.Row.init)
        }
        albumIDs = albums.map(\.id)
        rowIDs = rows.map(\.id)
        selection.retain(Set(displayedIDs))
    }

    func open(_ id: String?) {
        opened = id
        resetResults()
    }

    func selectedTracks() -> [LibraryTrack] {
        if showsGrid { return albums.filter { selection.ids.contains($0.id) }.flatMap(\.tracks) }
        return rows.filter { selection.ids.contains($0.id) }.map(\.track)
    }

    func provider(for id: String) -> NSItemProvider {
        // The sidebar uses its own drag state for transfers and edits to saved playlists.
        model?.library.dragging = []
        model?.draggingAlbums = []
        let ids = selection.ids.contains(id) ? selection.ids : [id]
        if showsGrid {
            return NSItemProvider(object: albumIDs.filter(ids.contains).joined(separator: "\n") as NSString)
        }
        return BrowserDrag.tracks(rows.filter { ids.contains($0.id) }.map { $0.track.path })
    }

    func receive(_ payloads: [String], at place: QueueDrop.Place, into player: Player) {
        model?.library.dragging = []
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
        guard let catalog else { return [] }
        if let paths = BrowserDrag.paths(payload) { return paths.compactMap { catalog.byPath[$0] } }
        return payload.components(separatedBy: "\n").flatMap { catalog.byAlbum[$0]?.tracks ?? [] }
    }
}
