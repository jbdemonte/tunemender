import SwiftUI
import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers
import TuneMenderCore

/// What reading a playlist file to import gave: its entries, a file too heavy, or why it could not be read.
private enum PlaylistImport: Sendable {
    case listing(OpenedFiles.Listing)
    case tooLarge
    case failed(String)

    static func read(_ file: URL) -> PlaylistImport {
        do {
            let data = try Data(contentsOf: file)
            guard data.count <= 8 * 1024 * 1024 else { return .tooLarge }
            return .listing(OpenedFiles.entries(ofPlaylist: OpenedFiles.text(ofPlaylist: data), at: file))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// The playlists of the user and the one shown. They name tracks of the collection; the files are never touched.
@MainActor
final class Playlists: ObservableObject {
    @Published private(set) var store: PlaylistStore { didSet { forgetFound() } }
    /// The favorites and the history, kept apart from the playlists of the user.
    @Published private(set) var listening: Listening { didSet { forgetFound() } }
    /// The playlist whose page is shown.
    @Published var open: UUID?
    /// The playlist whose name is being typed.
    @Published var naming: UUID?
    /// The entries of the favorites and of the history that are not in the collection but whose file is
    /// there: their line plays as the others.
    @Published private(set) var outside: Set<String> = [] { didSet { forgetFound() } }
    weak var library: LibraryStore?
    weak var model: AppModel?

    private static var file: URL { LibraryIndex.supportDirectory.appendingPathComponent("playlists.json") }
    private static var listeningFile: URL { LibraryIndex.supportDirectory.appendingPathComponent("listening.json") }
    private var watching: AnyCancellable?
    /// The tracks and the albums of the collection by the path of their files, built when first asked.
    private var byPath: [String: LibraryTrack]?
    private var albumOf: [String: Int]?
    /// What the search by title, artist, album and length found for an entry, a miss kept too: the
    /// search over the whole collection is made once per entry and per state of the collection.
    private var resolved: [UUID: LibraryTrack?] = [:]
    /// The tracks and the covers of each list, kept until a list, the collection or the files outside it
    /// change: the head of a page asks for them at each drawing, and a list may hold thousands of entries.
    private var foundTracks: [UUID: [LibraryTrack]] = [:]
    private var foundCovers: [UUID: [String]] = [:]
    private func forgetFound() { foundTracks = [:]; foundCovers = [:] }
    /// The check of the files outside the collection, waiting for the collection to settle.
    private var outsidePending: Task<Void, Never>?
    /// Writes of the listening file: off the main thread, at most once a second.
    private let listeningIO = DispatchQueue(label: "TuneMender.listening", qos: .utility)
    private var listeningPending: Task<Void, Never>?
    private var listeningLastWrite = Date.distantPast
    private var listeningDirty = false

    init() {
        store = PlaylistStore.load(from: Playlists.file)
        listening = Listening.load(from: Playlists.listeningFile)
    }

    func attach(_ library: LibraryStore) {
        self.library = library
        // Only what the lists are made of: the collection also says it changes at each letter typed
        // in its search field, and forgetting everything then made typing crawl.
        let changes = [library.$tracks.map { _ in () }.eraseToAnyPublisher(), library.$albums.map { _ in () }.eraseToAnyPublisher(),
                       library.$overrides.map { _ in () }.eraseToAnyPublisher(), library.$volumes.map { _ in () }.eraseToAnyPublisher()]
        watching = Publishers.MergeMany(changes).sink { [weak self] _ in
            self?.byPath = nil
            self?.albumOf = nil
            self?.resolved = [:]
            self?.forgetFound()
            self?.refreshOutside()
        }
        refreshOutside()
    }

    var all: [Playlist] { store.playlists }

    /// A playlist of the user, or one of the two lists the app keeps itself.
    func playlist(_ id: UUID?) -> Playlist? {
        guard let id else { return nil }
        if id == Listening.favoritesID { return listening.favoritesList(named: L("Favorites")) }
        if id == Listening.historyID { return listening.historyList(named: L("History")) }
        return store.playlists.first { $0.id == id }
    }

    func isBuiltIn(_ id: UUID) -> Bool { id == Listening.favoritesID || id == Listening.historyID }

    private func change(_ name: String, _ body: (inout PlaylistStore) -> Void) {
        let before = store
        body(&store)
        let after = store
        guard after != before else { return }
        write(after)
        model?.undo.did(name, in: .playlists,
                        back: { [weak self] in self?.put(before) },
                        again: { [weak self] in self?.put(after) })
    }

    /// Puts a store back and writes it; a page whose playlist is gone closes.
    private func put(_ target: PlaylistStore) {
        store = target
        write(target)
        if let shown = open, playlist(shown) == nil { open = nil }
        if let named = naming, playlist(named) == nil { naming = nil }
    }

    private func write(_ target: PlaylistStore) {
        do { try target.save(to: Playlists.file) } catch { model?.message = error.localizedDescription }
    }

    // MARK: Favorites and history

    /// The setting that keeps what is listened to; on by default.
    static var keepsHistory: Bool { UserDefaults.standard.object(forKey: "keepsHistory") as? Bool ?? true }

    func isFavorite(path: String) -> Bool { listening.isFavorite(path) }

    func toggleFavorite(_ track: LibraryTrack) { toggleFavorite(PlaylistEntry(track)) }

    /// A track of the player, wherever its file comes from.
    func toggleFavorite(_ track: Track) {
        guard track.url.isFileURL, !track.isVideo else { return }
        // The player plays it, so the file is there: the line is playable before the check of the files.
        if index()[track.trackKey] == nil { outside.insert(track.url.path) }
        toggleFavorite(PlaylistEntry(path: track.url.path, title: track.title, artist: track.artist,
                                     album: track.album, duration: track.lengthMilliseconds, retro: track.retro, cue: track.cue))
    }

    private func toggleFavorite(_ entry: PlaylistEntry) {
        updateListening { $0.toggleFavorite(entry) }
    }

    /// One listen of a track of the player. Nothing is kept when the setting is off.
    func played(_ track: Track) {
        // These entries are later reconstructed as local music for the booth
        // and drive. Session entries and bookmarks preserve other source types.
        guard track.url.isFileURL, !track.isVideo else { return }
        guard Playlists.keepsHistory else { return }
        // The player plays it, so the file is there: the line is playable before the check of the files.
        if index()[track.trackKey] == nil { outside.insert(track.url.path) }
        let entry = PlaylistEntry(path: track.url.path, title: track.title, artist: track.artist,
                                  album: track.album, duration: track.lengthMilliseconds, retro: track.retro, cue: track.cue)
        updateListening { $0.played(entry, at: Date()) }
    }

    func clearHistory() { updateListening { $0.clearHistory() } }

    /// Asks before forgetting every listen, as deleting a playlist asks before it goes.
    func askClearHistory() {
        guard !listening.history.isEmpty else { return }
        model?.confirmation = Confirmation(
            title: L("Clear the listening history?"), summary: counted(listening.history.count, "track", "tracks"),
            lines: [], warning: nil, confirmLabel: L("Clear"), symbol: "clock.arrow.circlepath", destructive: true) { [weak self] in
                self?.clearHistory()
            }
    }

    private func updateListening(_ body: (inout Listening) -> Void) {
        var updated = listening
        body(&updated)
        guard updated != listening else { return }
        listening = updated
        listeningDidChange()
        refreshOutside()
    }

    /// One write a second at most, off the main thread: a burst of hearts costs one file write.
    private func listeningDidChange() {
        listeningDirty = true
        guard listeningPending == nil else { return }
        let delay = max(0, 1 - Date().timeIntervalSince(listeningLastWrite))
        listeningPending = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard let self, !Task.isCancelled else { return }
            self.listeningPending = nil
            self.writeListening()
        }
    }

    private func writeListening() {
        guard listeningDirty else { return }
        listeningDirty = false
        listeningLastWrite = Date()
        let snapshot = listening
        let file = Playlists.listeningFile
        listeningIO.async { _ = try? snapshot.save(to: file) }
    }

    /// Writes at once, synchronously: the application is leaving. A write asked for but not yet made
    /// is waited for even when nothing is new.
    func saveListeningNow() {
        listeningPending?.cancel()
        listeningPending = nil
        guard listeningDirty else {
            listeningIO.sync {}
            return
        }
        listeningDirty = false
        listeningLastWrite = Date()
        let snapshot = listening
        let file = Playlists.listeningFile
        listeningIO.sync { _ = try? snapshot.save(to: file) }
    }

    // MARK: The collection behind the names

    private func index() -> [String: LibraryTrack] {
        if let byPath { return byPath }
        let built = Dictionary((library?.tracks ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        byPath = built
        return built
    }

    /// Finds, of the favorites and of the history, what is not in the collection and whose file is there.
    /// The calls come together, as the collection publishes its changes in bursts: one call cancels the
    /// one waiting, and nothing is checked before half a second. The disk is asked off the main thread.
    func refreshOutside() {
        outsidePending?.cancel()
        outsidePending = nil
        guard !listening.favorites.isEmpty || !listening.history.isEmpty else {
            if !outside.isEmpty { outside = [] }
            return
        }
        outsidePending = Task { @MainActor [weak self] in
            // The collection says it is about to change, not that it has: its tracks are read after the wait.
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, !Task.isCancelled else { return }
            let collection = self.index()
            var missing: Set<String> = []
            for entry in self.listening.favorites where collection[entry.trackKey] == nil { missing.insert(entry.path) }
            for play in self.listening.history where collection[play.entry.trackKey] == nil { missing.insert(play.entry.path) }
            let wanted = missing
            let present = wanted.isEmpty ? [] : await Task.detached(priority: .utility) {
                Set(wanted.filter { FileManager.default.fileExists(atPath: $0) })
            }.value
            guard !Task.isCancelled else { return }
            self.outsidePending = nil
            if self.outside != present { self.outside = present }
        }
    }

    /// The album a file of the collection belongs to.
    func album(ofPath path: String) -> LibraryAlbum? {
        guard let library else { return nil }
        if albumOf == nil {
            var built: [String: Int] = [:]
            for (offset, album) in library.albums.enumerated() { for track in album.tracks { built[track.path] = offset } }
            albumOf = built
        }
        return albumOf?[path].flatMap { library.albums.indices.contains($0) ? library.albums[$0] : nil }
    }

    /// The track an entry stands for: one of the collection, else the file outside the collection that
    /// is there, else the one the collection found under another name. Nil when there is none.
    func track(_ entry: PlaylistEntry) -> LibraryTrack? {
        let collection = index()
        if let there = collection[entry.trackKey] { return there }
        if outside.contains(entry.path) {
            return LibraryTrack(path: entry.path, title: entry.title, artist: entry.artist,
                                album: entry.album, duration: entry.duration, retro: entry.retro, cue: entry.cue)
        }
        // A miss is remembered too: the search over the whole collection is not made again at each drawing.
        if let found = resolved[entry.id] { return found }
        let found = PlaylistStore.resolve(entry, byPath: collection, all: library?.tracks ?? [])
        resolved[entry.id] = .some(found)
        return found
    }

    func tracks(of list: Playlist) -> [LibraryTrack] {
        if let known = foundTracks[list.id] { return known }
        let found = list.entries.compactMap(track)
        foundTracks[list.id] = found
        return found
    }

    // MARK: M3U

    /// Asks where to save, then writes the file. Only the tracks found are written.
    func export(_ list: Playlist) {
        guard let model, !model.isBusy, model.confirmation == nil else { return }
        let found = tracks(of: list)
        guard !found.isEmpty else { model.message = L("No track of this list can be exported."); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = list.name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-") + ".m3u8"
        panel.allowedContentTypes = [UTType(filenameExtension: "m3u8")].compactMap { $0 }
        panel.canCreateDirectories = true
        panel.title = L("Export the playlist")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(list, to: url)
    }

    /// The heart of the export, without the panel: writes the tracks found to `url`, off the main thread.
    func export(_ list: Playlist, to url: URL) {
        guard let model else { return }
        let items = tracks(of: list).map { track in
            M3U.Item(path: track.path, title: track.title, artist: track.artist,
                     seconds: Int((Double(track.playbackMilliseconds) / 1000).rounded()),
                     index: track.cue?.index ?? track.retro?.index)
        }
        let text = M3U.text(items, savedIn: url.deletingLastPathComponent())
        // The disk is asked behind the window: a slow drive must not freeze the list.
        Task.detached(priority: .userInitiated) {
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run { model.toast(L("Playlist exported"), counted(items.count, "track", "tracks")) }
            } catch {
                await MainActor.run { model.message = error.localizedDescription }
            }
        }
    }

    /// Asks for a playlist file (M3U, M3U8, PLS, XSPF, WPL or ASX), then makes a playlist of it.
    func importList() {
        guard let model, !model.isBusy, model.confirmation == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ["m3u", "m3u8", "pls", "xspf", "wpl", "asx"].compactMap { UTType(filenameExtension: $0) }
        panel.title = L("Import a playlist")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importList(from: url)
    }

    /// The heart of the import, without the panel: reads `file` off the main thread, then keeps the
    /// tracks of the collection it names, in order.
    func importList(from file: URL) {
        guard let model, !model.isBusy, model.confirmation == nil else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            let read = PlaylistImport.read(file)
            await MainActor.run {
                guard let self else { return }
                switch read {
                case .tooLarge:
                    self.model?.message = L("This playlist is too large (at most 8 MB).")
                case .failed(let why):
                    self.model?.message = why
                case .listing(let listing):
                    self.addImported(listing, named: file.deletingPathExtension().lastPathComponent)
                }
            }
        }
    }

    /// The tracks of an imported list that the collection holds: exact paths first, then the same
    /// path once Unicode is normalized. A path the collection does not know is left out.
    private func addImported(_ listing: OpenedFiles.Listing, named name: String) {
        guard let model else { return }
        let paths = listing.tracks.map { $0.standardizedFileURL.path }
        let collection = index()
        var found: [LibraryTrack] = []
        // Built only when a path is not found as it is: most imports need no second table.
        var byFile: [String: [LibraryTrack]]?
        var missing = 0
        for path in paths {
            if let track = collection[path] { found.append(track); continue }
            if byFile == nil {
                byFile = Dictionary(grouping: library?.tracks ?? []) { $0.path.precomposedStringWithCanonicalMapping }
            }
            if let group = byFile?[path.precomposedStringWithCanonicalMapping] {
                found += group.sorted { ($0.cue?.index ?? $0.retro?.index ?? 0) < ($1.cue?.index ?? $1.retro?.index ?? 0) }
            } else { missing += 1 }
        }
        guard !found.isEmpty else {
            model.message = L("None of the tracks of this file are in the collection.")
            return
        }
        create(with: found, named: name)
        guard let id = open, let made = playlist(id) else { return }
        var message = counted(found.count, "track", "tracks")
        if missing > 0 { message += " · " + L("%@ not in the collection", "\(missing)") }
        if listing.ignored > 0 { message += " · " + L("%@ links ignored", "\(listing.ignored)") }
        model.toast(made.name, message)
    }

    /// The track of an entry as the player takes it. A file outside the collection is told by its
    /// extension, as one opened from the Finder: the formats the collection does not keep play too.
    func playerTrack(_ entry: PlaylistEntry) -> Track? {
        guard let found = track(entry) else { return nil }
        if found.retro != nil || found.cue != nil || index()[found.id] != nil { return found.asTrack }
        guard let placeholder = OpenedFiles.placeholder(found.url) else { return nil }
        return OpenedFiles.enriched(placeholder, title: entry.title, artist: entry.artist, album: entry.album,
                                    lengthMilliseconds: entry.duration, fileSize: nil)
    }

    // MARK: What the menus do

    /// Keep occurrences (including duplicates) that belong to the collection, in queue order.
    func saveQueue(_ queue: [Track]) {
        let collection = index()
        let tracks = queue.compactMap { collection[$0.trackKey] }
        guard !tracks.isEmpty else { model?.message = L("Only tracks of the collection go into a playlist."); return }
        let missing = queue.count - tracks.count
        if missing == 0 { create(with: tracks); return }
        model?.confirmation = Confirmation(title: L("Save the queue as a playlist"),
            summary: L("Outside the collection and omitted from the playlist: %@", counted(missing, "track", "tracks")),
            lines: [], warning: nil, confirmLabel: L("Save"), symbol: "music.note.list") { [weak self] in self?.create(with: tracks) }
    }

    func create(with tracks: [LibraryTrack] = [], named name: String? = nil) {
        // A playlist of the user names tracks of the collection: one outside it would be shown as lost.
        let collection = index()
        let kept = tracks.filter { collection[$0.id] != nil }
        guard tracks.isEmpty || !kept.isEmpty else {
            model?.message = L("Only tracks of the collection go into a playlist.")
            return
        }
        var made: Playlist?
        change(L("New playlist")) { made = $0.add(named: name ?? L("New playlist"), entries: kept.map(PlaylistEntry.init)) }
        open = made?.id
        naming = name == nil ? made?.id : nil
        model?.player.visual.expanded = false
    }

    /// `announce` is for a drop, which says what it did in its own words.
    func add(_ tracks: [LibraryTrack], to id: UUID, announce: Bool = true) {
        guard !tracks.isEmpty, let list = playlist(id) else { return }
        if id == Listening.historyID { return }
        if id == Listening.favoritesID {
            // Only what is not there yet, in the order given; the first stays at the top.
            var added = 0
            updateListening { updated in
                for track in tracks.reversed() where !updated.isFavorite(track.id) {
                    updated.toggleFavorite(PlaylistEntry(track))
                    added += 1
                }
            }
            guard added > 0 else { return }
            if announce { model?.toast(L("%1$@ added to “%2$@”", counted(added, "track", "tracks"), list.name)) }
            return
        }
        // A playlist of the user names tracks of the collection: one outside it would be shown as lost.
        let collection = index()
        let kept = tracks.filter { collection[$0.id] != nil }
        guard !kept.isEmpty else {
            model?.message = L("Only tracks of the collection go into a playlist.")
            return
        }
        change(L("Add to a playlist")) { $0.append(kept.map(PlaylistEntry.init), to: id) }
        if announce { model?.toast(L("%1$@ added to “%2$@”", counted(kept.count, "track", "tracks"), list.name)) }
    }

    func rename(_ id: UUID, to name: String) {
        guard !isBuiltIn(id) else { return }
        change(L("Rename")) { $0.rename(id, to: name) }
    }

    func duplicate(_ id: UUID) {
        guard !isBuiltIn(id) else { return }
        var made: Playlist?
        change(L("Duplicate")) { made = $0.duplicate(id) }
        open = made?.id
    }

    func remove(_ entry: UUID, from id: UUID) {
        if id == Listening.favoritesID {
            guard let rank = listening.favorites.firstIndex(where: { $0.id == entry }) else { return }
            let favorite = listening.favorites[rank]
            updateListening { $0.removeFavorite(path: favorite.trackKey) }
            model?.undo.did(L("Remove from favorites"), in: .listening,
                            back: { [weak self] in self?.updateListening { $0.insertFavorite(favorite, at: rank) } },
                            again: { [weak self] in self?.updateListening { $0.removeFavorite(path: favorite.trackKey) } })
            return
        }
        if id == Listening.historyID {
            guard let rank = listening.history.firstIndex(where: { $0.entry.id == entry }) else { return }
            let play = listening.history[rank]
            updateListening { $0.removePlay(id: entry) }
            model?.undo.did(L("Remove from the history"), in: .listening,
                            back: { [weak self] in self?.updateListening { $0.insertPlay(play, at: rank) } },
                            again: { [weak self] in self?.updateListening { $0.removePlay(id: entry) } })
            return
        }
        change(L("Remove from the playlist")) { $0.removeEntries([entry], from: id) }
    }

    func move(in id: UUID, from source: Int, to destination: Int) {
        // The favorites keep the order they were added in; the history has no order to change.
        guard !isBuiltIn(id) else { return }
        change(L("Reorder the playlist")) { $0.move(in: id, from: source, to: destination) }
    }

    func delete(_ id: UUID) {
        guard !isBuiltIn(id), let list = playlist(id) else { return }
        model?.confirmation = Confirmation(
            title: L("Delete the playlist “%@”?", list.name), summary: counted(list.entries.count, "track", "tracks"), lines: [],
            warning: nil, confirmLabel: L("Delete"), symbol: "trash.fill", note: L("The music files are not touched.")) { [weak self] in
                self?.change(L("Delete the playlist")) { $0.remove(id) }
                if self?.open == id { self?.open = nil }
            }
    }

    func play(_ list: Playlist, from entry: PlaylistEntry? = nil, shuffled: Bool = false) {
        guard let player = model?.player else { return }
        let found = list.entries.compactMap(playerTrack)
        let first = entry.flatMap(track)?.playbackID
        player.play(first, queue: found, id: "playlist:" + list.id.uuidString, name: list.name, cover: nil, shuffled: shuffled, mixed: true)
    }

    /// Sends the whole albums the playlist takes tracks from: the drive sorts music by album.
    func send(_ list: Playlist, to place: TransferDestination?) {
        let ids = tracks(of: list).compactMap { album(ofPath: $0.path)?.id }
        var seen = Set<String>()
        library?.send(ids.filter { seen.insert($0).inserted }, to: place)
    }

    /// The covers of the first albums of a list, for its picture.
    func covers(of list: Playlist) -> [String] {
        if let known = foundCovers[list.id] { return known }
        var seen = Set<String>(), result: [String] = []
        for entry in list.entries {
            guard let track = track(entry), let hash = album(ofPath: track.path)?.coverHash, !hash.isEmpty, seen.insert(hash).inserted else { continue }
            result.append(hash)
            if result.count == 4 { break }
        }
        foundCovers[list.id] = result
        return result
    }
}

/// The File menu's playlist commands: a view of their own, so that a page opening or a job starting
/// greys them out at once.
struct PlaylistCommands: View {
    @ObservedObject var model: AppModel
    @ObservedObject var playlists: Playlists

    var body: some View {
        Button(L("Import a playlist…")) { playlists.importList() }
            .disabled(model.isBusy)
        Button(L("Export the playlist…")) {
            guard let list = playlists.playlist(playlists.open) else { return }
            playlists.export(list)
        }
        .disabled(model.isBusy || playlists.open == nil)
    }
}

extension LibraryStore {
    /// The tracks of the collection a drop inside the app stands for, in the order carried.
    /// `texts` is what BrowserDrag.read gives. Albums come from `dragging` (set by AlbumsDrag and AlbumCarry),
    /// tracks from a "tracks:" text. Paths the collection does not know are left out.
    @MainActor func carried(_ texts: [String]) -> [LibraryTrack] {
        defer { dragging = [] }
        let byPath = Dictionary(albums.flatMap(\.tracks).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let byID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var tracks: [LibraryTrack] = []
        for text in texts {
            if let paths = BrowserDrag.paths(text) { tracks += paths.compactMap { byPath[$0] }; continue }
            // Albums are told by what is dropped, not by what was last dragged: a drag given up earlier must not
            // come back with the next drop, and albums carried from the Player page say only their identifiers.
            // What the collection itself carries is known whole, whatever its identifiers hold, and an album gone
            // meanwhile takes only itself away; anything else must be nothing but identifiers of albums.
            let lines = text.split(separator: "\n").map(String.init)
            let ids = !dragging.isEmpty && text == dragging.joined(separator: "\n") ? dragging : byID[text] != nil ? [text] : lines.allSatisfy({ byID[$0] != nil }) ? lines : []
            guard !ids.isEmpty else { continue }
            var seen = Set<String>()
            for id in ids where seen.insert(id).inserted { tracks += byID[id]?.tracks ?? [] }
        }
        return tracks
    }
}

/// "Play next", "Add to the queue", and the playlists: what is done with tracks beside playing them now.
struct AddToMenu: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playlists: Playlists
    /// Asked when the menu is used: gathering the tracks of an artist is not free.
    let tracks: () -> [LibraryTrack]

    var body: some View {
        Button(L("Play next")) { player.playNext(tracks()) }
        Button(L("Add to the queue")) { player.enqueue(tracks()) }
        Menu(L("Add to a deck of the booth")) {
            Button(L("Deck %@", "A")) { AppModel.current?.booth.decks[0].add(tracks()) }
            Button(L("Deck %@", "B")) { AppModel.current?.booth.decks[1].add(tracks()) }
        }
        Menu(L("Add to a playlist")) {
            Button(L("New playlist…")) { playlists.create(with: tracks()) }
            if !playlists.all.isEmpty { Divider() }
            ForEach(playlists.all) { list in Button(list.name) { playlists.add(tracks(), to: list.id) } }
        }
    }
}

/// The same, as a button of a page head.
struct AddToButton: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playlists: Playlists
    let tracks: () -> [LibraryTrack]
    var disabled = false

    var body: some View {
        PopMenu(items: [
            PopItem(title: L("Play next"), icon: "text.line.first.and.arrowtriangle.forward") { player.playNext(tracks()) },
            PopItem(title: L("Add to the queue"), icon: "text.append") { player.enqueue(tracks()) },
            PopItem(title: L("Add to deck %@ of the booth", "A"), icon: "a.circle", dividerBefore: true) { AppModel.current?.booth.decks[0].add(tracks()) },
            PopItem(title: L("Add to deck %@ of the booth", "B"), icon: "b.circle") { AppModel.current?.booth.decks[1].add(tracks()) },
            PopItem(title: L("New playlist…"), icon: "plus", dividerBefore: true) { playlists.create(with: tracks()) },
        ] + playlists.all.map { list in
            PopItem(title: list.name, icon: "music.note.list") { playlists.add(tracks(), to: list.id) }
        }) { Label(L("Add to…"), systemImage: "text.badge.plus").labelStyle(.iconOnly).frame(height: 18) }
            .disabled(disabled)
            .help(L("Play next, add to the queue or to a playlist"))
    }
}

/// The heart of a track: filled, in the brand colour, when the track is a favorite. In the window it
/// finds the lists in its environment; the detached player, which has none, hands it its own.
struct FavoriteButton: View {
    /// The track the heart stands for; nil greys the heart, as in the player when nothing is loaded.
    private let entry: PlaylistEntry?
    /// The track of the player, when the heart knows it: its file plays, so its line can play at once.
    private let playing: Track?
    /// The square around the heart.
    private let side: CGFloat
    /// The lists handed by a view that has none in its environment: the detached player.
    private let given: Playlists?

    private init(entry: PlaylistEntry?, playing: Track?, side: CGFloat, given: Playlists?) {
        self.entry = entry
        self.playing = playing
        self.side = side
        self.given = given
    }

    /// The lists of the environment, where there are some.
    init(entry: PlaylistEntry?, side: CGFloat = 28) {
        self.init(entry: entry, playing: nil, side: side, given: nil)
    }

    init(track: Track?, side: CGFloat = 28) {
        self.init(entry: track.map {
            PlaylistEntry(path: $0.url.path, title: $0.title, artist: $0.artist, album: $0.album, duration: $0.lengthMilliseconds,
                          retro: $0.retro, cue: $0.cue)
        }, playing: track, side: side, given: nil)
    }

    init(track: LibraryTrack, side: CGFloat = 28) {
        self.init(entry: PlaylistEntry(track), playing: nil, side: side, given: nil)
    }

    /// The detached player has no lists in its environment: it gives its own.
    init(playlists: Playlists, entry: PlaylistEntry?, side: CGFloat = 28) {
        self.init(entry: entry, playing: nil, side: side, given: playlists)
    }

    init(playlists: Playlists, track: Track?, side: CGFloat = 28) {
        self.init(entry: track.map {
            PlaylistEntry(path: $0.url.path, title: $0.title, artist: $0.artist, album: $0.album, duration: $0.lengthMilliseconds,
                          retro: $0.retro, cue: $0.cue)
        }, playing: track, side: side, given: playlists)
    }

    init(playlists: Playlists, track: LibraryTrack, side: CGFloat = 28) {
        self.init(entry: PlaylistEntry(track), playing: nil, side: side, given: playlists)
    }

    var body: some View {
        if playing?.serverItem != nil || playing?.isVideo == true {
            EmptyView()
        } else if let given {
            FavoriteHeart(playlists: given, entry: entry, playing: playing, side: side)
        } else {
            FavoriteHeartInEnvironment(entry: entry, playing: playing, side: side)
        }
    }
}

/// The heart where the lists are the ones of the environment: the window and its pages.
private struct FavoriteHeartInEnvironment: View {
    @EnvironmentObject private var playlists: Playlists
    let entry: PlaylistEntry?
    let playing: Track?
    let side: CGFloat

    var body: some View { FavoriteHeart(playlists: playlists, entry: entry, playing: playing, side: side) }
}

/// The heart itself: it observes the lists it is given, so that it changes wherever it is shown.
private struct FavoriteHeart: View {
    @ObservedObject var playlists: Playlists
    let entry: PlaylistEntry?
    /// The track of the player, when the heart knows it: what it does goes through the player's method,
    /// which says at once that the file is there.
    let playing: Track?
    var side: CGFloat = 28
    @State private var hovered = false

    private var favorite: Bool {
        // By its path as it is: making a URL of it asks the disk, a network share at times, once
        // per heart drawn.
        entry.map { playlists.isFavorite(path: $0.trackKey) } ?? false
    }
    private var help: String { favorite ? L("Remove from favorites") : L("Add to favorites") }

    init(playlists: Playlists, entry: PlaylistEntry?, playing: Track?, side: CGFloat = 28) {
        self.playlists = playlists
        self.entry = entry
        self.playing = playing
        self.side = side
    }

    var body: some View {
        Button {
            if let playing { playlists.toggleFavorite(playing); return }
            guard let entry else { return }
            playlists.toggleFavorite(LibraryTrack(path: entry.path, title: entry.title, artist: entry.artist,
                                                  album: entry.album, duration: entry.duration, retro: entry.retro, cue: entry.cue))
        } label: {
            Image(systemName: favorite ? "heart.fill" : "heart")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(favorite ? Color.brand : Color.secondary)
                .frame(width: side, height: side)
                .background(Color.primary.opacity(hovered && entry != nil ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(entry == nil)
        .opacity(entry == nil ? 0.35 : 1)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The playlists in the left column: a click opens one, albums dropped on one are added to it.
struct SidebarPlaylists: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var playlists: Playlists
    @State private var target: UUID?
    @State private var overNew = false

    @MainActor private func dropped(on id: UUID?, texts: [String]) -> Bool {
        let tracks = library.carried(texts)
        guard !tracks.isEmpty else { return false }
        let announcement = L("%@ added", counted(tracks.count, "track", "tracks"))
        if let id {
            guard let list = playlists.playlist(id) else { return false }
            playlists.add(tracks, to: id, announce: false)
            model.toast(list.name, announcement)
        } else {
            playlists.create(with: tracks)
            if let made = playlists.all.last { model.toast(made.name, announcement) }
        }
        return true
    }

    /// A tile of the two lists the app keeps itself: the same shape as a playlist, with its own menu.
    @ViewBuilder
    private func builtInTile(_ list: Playlist, symbol: String, tint: Color, help: String, takesDrops: Bool) -> some View {
        let active = playlists.open == list.id && !model.player.visual.expanded
        let tile = Button {
            playlists.open = list.id
            model.player.visual.expanded = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.callout).foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(list.name).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(counted(list.entries.count, "track", "tracks")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SideTile(active: active, tint: .brand, compact: true))
        }
        .buttonStyle(.plain)
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.brand, lineWidth: target == list.id ? 2 : 0) }
        .contextMenu {
            Button(L("Play")) { playlists.play(list) }.disabled(list.entries.isEmpty)
            Button(L("Export as M3U…")) { playlists.export(list) }.disabled(list.entries.isEmpty)
            if list.id == Listening.historyID {
                Divider()
                Button(L("Clear history…"), role: .destructive) { playlists.askClearHistory() }
                    .disabled(list.entries.isEmpty)
            }
        }
        .help(help)
        .accessibilityLabel(help)

        if takesDrops {
            tile.onDrop(of: [.text], isTargeted: Binding(get: { target == list.id }, set: { target = $0 ? list.id : (target == list.id ? nil : target) })) { providers in
                BrowserDrag.read(providers) { texts in _ = dropped(on: list.id, texts: texts) }
                return true
            }
        } else {
            tile
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            if let favorites = playlists.playlist(Listening.favoritesID) {
                builtInTile(favorites, symbol: "heart.fill", tint: .brand,
                            help: L("The tracks you marked with a heart."), takesDrops: true)
            }
            if let history = playlists.playlist(Listening.historyID) {
                builtInTile(history, symbol: "clock.arrow.circlepath", tint: .secondary,
                            help: L("What you listened to, most recent first."), takesDrops: false)
            }
            ForEach(playlists.all) { list in
                let active = playlists.open == list.id && !model.player.visual.expanded
                let covers = playlists.covers(of: list)
                Button {
                    playlists.open = list.id
                    model.player.visual.expanded = false
                } label: {
                    HStack(spacing: 10) {
                        // The same picture as the page of the playlist; a plain list when it has none.
                        if covers.isEmpty {
                            Image(systemName: "music.note.list").font(.callout).foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            CoverMosaic(hashes: covers, symbol: "music.note.list", radius: 8)
                                .frame(width: 32, height: 32)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(list.name).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(counted(list.entries.count, "track", "tracks")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(SideTile(active: active, tint: .brand, compact: true))
                }
                .buttonStyle(.plain)
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.brand, lineWidth: target == list.id ? 2 : 0) }
                .onDrop(of: [.text], isTargeted: Binding(get: { target == list.id }, set: { target = $0 ? list.id : (target == list.id ? nil : target) })) { providers in
                    BrowserDrag.read(providers) { texts in _ = dropped(on: list.id, texts: texts) }
                    return true
                }
                .contextMenu {
                    Button(L("Play")) { playlists.play(list) }.disabled(list.entries.isEmpty)
                    Button(L("Rename")) { playlists.open = list.id; playlists.naming = list.id }
                    Button(L("Duplicate")) { playlists.duplicate(list.id) }
                    Button(L("Export as M3U…")) { playlists.export(list) }.disabled(list.entries.isEmpty)
                    Divider()
                    Button(L("Delete…"), role: .destructive) { playlists.delete(list.id) }
                }
            }
            Button { playlists.create() } label: {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3]))
                        .frame(width: 32, height: 32)
                        .overlay { Image(systemName: "plus").font(.callout).foregroundStyle(.secondary) }
                    Text(L("New playlist")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SideTile(active: false, tint: .brand, compact: true))
            }
            .buttonStyle(.plain)
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.brand, lineWidth: overNew ? 2 : 0) }
            .onDrop(of: [.text], isTargeted: $overNew) { providers in
                BrowserDrag.read(providers) { texts in _ = dropped(on: nil, texts: texts) }
                return true
            }
            .contextMenu {
                Button(L("Import a playlist…")) { playlists.importList() }
            }
            .help(L("A list of tracks of the collection, played in the order you choose. Albums can be dropped here.")
                  + " " + L("Right-click to import an M3U file."))
        }
    }
}

/// The page of a playlist: its picture, what it holds, and its tracks, to play, reorder and take out.
struct PlaylistPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    @EnvironmentObject var playlists: Playlists
    let list: Playlist
    @State private var name = ""
    @FocusState private var typing: Bool
    @State private var hovered: UUID?
    @State private var carried: UUID?
    @State private var over: UUID?

    private var playing: Bool { player.libraryAlbumID == "playlist:" + list.id.uuidString }
    private var isBuiltIn: Bool { playlists.isBuiltIn(list.id) }
    private var isHistory: Bool { list.id == Listening.historyID }
    private var isFavorites: Bool { list.id == Listening.favoritesID }
    /// The symbol of the list itself, for the head when it has no cover.
    private var listSymbol: String {
        if isHistory { return "clock.arrow.circlepath" }
        if isFavorites { return "heart.fill" }
        return "music.note.list"
    }

    private static let relativeDates: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        return formatter
    }()

    private func listened(_ date: Date) -> String {
        Self.relativeDates.localizedString(for: date, relativeTo: Date())
    }

    /// What the remove button of a row says: a playlist, the favorites and the history are not alike.
    private var removeHelp: String {
        if isHistory { return L("Remove from the history") }
        if isFavorites { return L("Remove from favorites") }
        return L("Remove from the playlist")
    }

    private func commitName() {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wanted.isEmpty, wanted != list.name { playlists.rename(list.id, to: wanted) }
        playlists.naming = nil
    }

    /// Beside the queue the page can be narrow: a smaller cover first, so that every button stays in reach.
    private var head: some View {
        ViewThatFits(in: .horizontal) {
            head(cover: 200, spacing: 28)
            head(cover: 120, spacing: 18)
            head(cover: 0, spacing: 0)
        }
    }

    private func head(cover: CGFloat, spacing: CGFloat) -> some View {
        let found = playlists.tracks(of: list)
        let missing = list.entries.count - found.count
        return HStack(alignment: .bottom, spacing: spacing) {
            if cover > 0 {
                CoverMosaic(hashes: playlists.covers(of: list), symbol: listSymbol, radius: 12).frame(width: cover, height: cover)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Playlist").uppercased()).font(.caption.weight(.semibold)).kerning(0.8).foregroundStyle(.secondary)
                if !isBuiltIn, playlists.naming == list.id {
                    TextField(L("Name of the playlist"), text: $name)
                        .textFieldStyle(.plain).font(.system(size: 34, weight: .bold))
                        .focused($typing)
                        .onSubmit(commitName)
                        .onExitCommand { playlists.naming = nil }
                        .onAppear { name = list.name; typing = true }
                        .onChange(of: typing) { _, focused in if !focused { commitName() } }
                } else if isBuiltIn {
                    // The two lists keep their name: simple text, never a field.
                    Text(list.name).font(.system(size: 34, weight: .bold)).lineLimit(2)
                } else {
                    Text(list.name).font(.system(size: 34, weight: .bold)).lineLimit(2)
                        .onTapGesture(count: 2) { playlists.naming = list.id }
                        .help(L("Double-click to rename"))
                }
                Text([counted(list.entries.count, "track", "tracks"), Player.clock(Double(list.duration) / 1000)]
                        .joined(separator: " · ") + (missing > 0 ? " · " + L("%@ not found", "\(missing)") : ""))
                    .font(.title3).foregroundStyle(.secondary).monospacedDigit()
                HStack(spacing: 10) {
                    Button {
                        if playing { player.toggle() } else { playlists.play(list) }
                    } label: {
                        if playing { Label(player.isPlaying ? L("Pause") : L("Resume"), systemImage: player.isPlaying ? "pause.fill" : "play.fill") }
                        else { Label(L("Play all"), systemImage: "play.fill") }
                    }
                    Button { playlists.play(list, shuffled: true) } label: { Label(L("Shuffle"), systemImage: "shuffle") }
                        .buttonStyle(.pill(.secondary))
                    SendButton(help: L("Copy to the drive the whole albums these tracks come from")) { playlists.send(list, to: $0) }
                    AddToButton(tracks: { playlists.tracks(of: list) })
                    if isHistory {
                        Button(role: .destructive) { playlists.askClearHistory() } label: {
                            // The icon alone, as the menu of a playlist beside it: the row of buttons keeps its width.
                            Label(L("Clear history…"), systemImage: "trash").labelStyle(.iconOnly).frame(height: 18)
                        }
                        .accessibilityLabel(L("Clear history…"))
                        .buttonStyle(.pill(.secondary))
                        .disabled(list.entries.isEmpty)
                        .help(L("Clear history…") + "\n" + L("Forget every listen in the History list."))
                    } else if !isBuiltIn {
                        PopMenu(items: [
                            PopItem(title: L("Rename"), icon: "pencil") { playlists.naming = list.id },
                            PopItem(title: L("Duplicate"), icon: "plus.square.on.square") { playlists.duplicate(list.id) },
                            PopItem(title: L("Export as M3U…"), icon: "square.and.arrow.up") { playlists.export(list) },
                            PopItem(title: L("Delete…"), icon: "trash", destructive: true, dividerBefore: true) { playlists.delete(list.id) },
                        ]) { Label(L("More"), systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
                    }
                }
                .controlSize(.large)
                .fixedSize()
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 20)
    }

    private func row(_ offset: Int, _ entry: PlaylistEntry) -> some View {
        let track = playlists.track(entry)
        let playable = playlists.playerTrack(entry).map(Player.canPlay) ?? false
        let current = playing && track.map { player.isCurrent($0.playbackID) } == true
        let album = track.flatMap { playlists.album(ofPath: $0.path) }
        let listenedAt: Date? = isHistory ? playlists.listening.history.first(where: { $0.entry.id == entry.id })?.date : nil
        let favorite = playlists.isFavorite(path: entry.trackKey)
        let base = HStack(spacing: 12) {
            Button {
                if current { player.toggle() } else { playlists.play(list, from: entry) }
            } label: {
                Group {
                    if current && player.isPlaying && hovered != entry.id {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true).foregroundStyle(Color.brand)
                    } else if hovered == entry.id && playable {
                        Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill")
                    } else {
                        Text("\(offset + 1)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, height: 30).contentShape(Circle())
            }
            .buttonStyle(.plain).disabled(!playable)
            LibraryCover(hash: album?.coverHash ?? "", radius: 5).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.map { $0.title.isEmpty ? entry.shownTitle : $0.title } ?? entry.shownTitle).font(.body.weight(.medium))
                    .foregroundStyle(current ? Color.brand : .primary).lineLimit(1)
                // In the history, when the listen happened follows the artist: the row keeps its two lines.
                Text([track?.artist ?? entry.artist, listenedAt.map(listened) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(track == nil ? L("not found") : (album?.title ?? entry.album))
                .foregroundStyle(track == nil ? Color.orange : .secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            // In the favorites themselves every track is one: the remove button says enough there.
            if !isFavorites {
                FavoriteButton(entry: entry, side: 26)
                    .opacity(hovered == entry.id || favorite ? 1 : 0)
                    .allowsHitTesting(hovered == entry.id || favorite)
            }
            RoundIconButton(icon: "xmark", help: removeHelp) { playlists.remove(entry.id, from: list.id) }
                .opacity(hovered == entry.id ? 1 : 0)
            Text(Player.trackClock(track?.playbackMilliseconds ?? entry.playbackMilliseconds, retro: entry.retro)).help(entry.retro?.durationHelp ?? "").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(height: 48)
        .background(current ? Color.brand.opacity(0.13) : hovered == entry.id ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .opacity(playable ? 1 : 0.55)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? entry.id : (hovered == entry.id ? nil : hovered) }
        return reorderable(base, entry: entry, offset: offset)
            // Where a row being dragged would land: a line above this one.
            .overlay(alignment: .top) { if over == entry.id, carried != entry.id { Capsule().fill(Color.brand).frame(height: 3).offset(y: -2) } }
            .contextMenu {
                if !isFavorites {
                    Button(favorite ? L("Remove from favorites") : L("Add to favorites")) {
                        playlists.toggleFavorite(track ?? LibraryTrack(path: entry.path, title: entry.title,
                                                                      artist: entry.artist, album: entry.album,
                                                                      duration: entry.duration, retro: entry.retro, cue: entry.cue))
                    }
                }
                if let track {
                    Button(L("Play")) { playlists.play(list, from: entry) }.disabled(!playable)
                    AddToMenu(tracks: { [track] })
                    if let album { Button(L("Show the album")) { playlists.open = nil; store.openAlbum = album.id } }
                    Divider()
                }
                Button(removeHelp, role: .destructive) { playlists.remove(entry.id, from: list.id) }
            }
    }

    /// Only a playlist of the user is reordered by dragging: the favorites and the history do not move.
    @ViewBuilder
    private func reorderable<Content: View>(_ content: Content, entry: PlaylistEntry, offset: Int) -> some View {
        if isBuiltIn {
            content
        } else {
            content
                .onDrag { carried = entry.id; return NSItemProvider(object: entry.id.uuidString as NSString) }
                .onDrop(of: [.text], isTargeted: Binding(get: { over == entry.id }, set: { over = $0 ? entry.id : (over == entry.id ? nil : over) })) { _ in
                    // What is let go here must be the row taken here: a row of the queue, or a row taken a while ago and let go
                    // elsewhere, moves nothing.
                    guard let carried, NSPasteboard(name: .drag).string(forType: .string) == carried.uuidString,
                          let source = list.entries.firstIndex(where: { $0.id == carried }) else { self.carried = nil; return false }
                    playlists.move(in: list.id, from: source, to: offset)
                    self.carried = nil
                    return true
                }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                head
                if list.entries.isEmpty {
                    if isBuiltIn {
                        VStack(spacing: 12) {
                            Image(systemName: listSymbol).font(.system(size: 40)).foregroundStyle(.secondary)
                            Text(isHistory ? L("The tracks you listen to will be listed here.")
                                           : L("Mark a track with the heart, in the player or on its line, to find it here."))
                                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                .frame(maxWidth: 360)
                        }
                        .frame(maxWidth: .infinity).padding(40)
                    } else {
                        EmptyState(symbol: "music.note.list", title: L("This playlist is empty."),
                                   message: L("Drop albums on its name in the left column, or use “Add to a playlist” in the menu of an album or of a track."))
                            .padding(.top, 40)
                    }
                }
                LazyVStack(spacing: 1) {
                    ForEach(Array(list.entries.enumerated()), id: \.element.id) { offset, entry in row(offset, entry) }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
        .background {
            // The same wash as an album page, from the first cover of the list.
            if let hash = playlists.covers(of: list).first, let image = store.image(hash) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .blur(radius: 90).opacity(0.22).frame(height: 420).frame(maxHeight: .infinity, alignment: .top).clipped().allowsHitTesting(false)
            }
        }
    }
}
