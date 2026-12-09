import SwiftUI
import Combine
import TuneMenderCore

/// The playlists of the user and the one shown. They name tracks of the collection; the files are never touched.
@MainActor
final class Playlists: ObservableObject {
    @Published private(set) var store: PlaylistStore
    /// The playlist whose page is shown.
    @Published var open: UUID?
    /// The playlist whose name is being typed.
    @Published var naming: UUID?
    weak var library: LibraryStore?
    weak var model: AppModel?

    private static var file: URL { LibraryIndex.supportDirectory.appendingPathComponent("playlists.json") }
    private var watching: AnyCancellable?
    /// The tracks and the albums of the collection by the path of their files, built when first asked.
    private var byPath: [String: LibraryTrack]?
    private var albumOf: [String: Int]?

    init() { store = PlaylistStore.load(from: Playlists.file) }

    func attach(_ library: LibraryStore) {
        self.library = library
        watching = library.objectWillChange.sink { [weak self] _ in self?.byPath = nil; self?.albumOf = nil }
    }

    var all: [Playlist] { store.playlists }
    func playlist(_ id: UUID?) -> Playlist? { id.flatMap { wanted in store.playlists.first { $0.id == wanted } } }

    private func change(_ body: (inout PlaylistStore) -> Void) {
        body(&store)
        do { try store.save(to: Playlists.file) } catch { model?.message = error.localizedDescription }
    }

    // MARK: The collection behind the names

    private func index() -> [String: LibraryTrack] {
        if let byPath { return byPath }
        let built = Dictionary((library?.tracks ?? []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        byPath = built
        return built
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

    /// The track an entry stands for, or nil when its file is nowhere in the collection.
    func track(_ entry: PlaylistEntry) -> LibraryTrack? {
        PlaylistStore.resolve(entry, byPath: index(), all: library?.tracks ?? [])
    }

    func tracks(of list: Playlist) -> [LibraryTrack] { list.entries.compactMap(track) }

    // MARK: What the menus do

    /// Keep occurrences (including duplicates) that belong to the collection, in queue order.
    func saveQueue(_ queue: [Track]) {
        let collection = index()
        let tracks = queue.compactMap { collection[$0.url.path] }
        guard !tracks.isEmpty else { model?.message = L("Only tracks of the collection go into a playlist."); return }
        let missing = queue.count - tracks.count
        if missing == 0 { create(with: tracks); return }
        model?.confirmation = Confirmation(title: L("Save the queue as a playlist"),
            summary: L("Outside the collection and omitted from the playlist: %@", counted(missing, "track", "tracks")),
            lines: [], warning: nil, confirmLabel: L("Save"), symbol: "music.note.list") { [weak self] in self?.create(with: tracks) }
    }

    func create(with tracks: [LibraryTrack] = [], named name: String? = nil) {
        var made: Playlist?
        change { made = $0.add(named: name ?? L("New playlist"), entries: tracks.map(PlaylistEntry.init)) }
        open = made?.id
        naming = name == nil ? made?.id : nil
        model?.player.visual.expanded = false
    }

    /// `announce` is for a drop, which says what it did in its own words.
    func add(_ tracks: [LibraryTrack], to id: UUID, announce: Bool = true) {
        guard !tracks.isEmpty, let list = playlist(id) else { return }
        change { $0.append(tracks.map(PlaylistEntry.init), to: id) }
        if announce { model?.toast(L("%1$@ added to “%2$@”", counted(tracks.count, "track", "tracks"), list.name)) }
    }

    func rename(_ id: UUID, to name: String) { change { $0.rename(id, to: name) } }
    func duplicate(_ id: UUID) { var made: Playlist?; change { made = $0.duplicate(id) }; open = made?.id }
    func remove(_ entry: UUID, from id: UUID) { change { $0.removeEntries([entry], from: id) } }
    func move(in id: UUID, from source: Int, to destination: Int) { change { $0.move(in: id, from: source, to: destination) } }

    func delete(_ id: UUID) {
        guard let list = playlist(id) else { return }
        model?.confirmation = Confirmation(
            title: L("Delete the playlist “%@”?", list.name), summary: counted(list.entries.count, "track", "tracks"), lines: [],
            warning: nil, confirmLabel: L("Delete"), symbol: "trash.fill", note: L("The music files are not touched.")) { [weak self] in
                self?.change { $0.remove(id) }
                if self?.open == id { self?.open = nil }
            }
    }

    func play(_ list: Playlist, from entry: PlaylistEntry? = nil, shuffled: Bool = false) {
        guard let player = model?.player else { return }
        let found = tracks(of: list)
        let first = entry.flatMap(track)?.url
        player.play(first, tracks: found, id: "playlist:" + list.id.uuidString, name: list.name, cover: nil, shuffled: shuffled, mixed: true)
    }

    /// Sends the whole albums the playlist takes tracks from: the drive sorts music by album.
    func send(_ list: Playlist, to place: TransferDestination?) {
        let ids = tracks(of: list).compactMap { album(ofPath: $0.path)?.id }
        var seen = Set<String>()
        library?.send(ids.filter { seen.insert($0).inserted }, to: place)
    }

    /// The covers of the first albums of a list, for its picture.
    func covers(of list: Playlist) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for entry in list.entries {
            guard let track = track(entry), let hash = album(ofPath: track.path)?.coverHash, !hash.isEmpty, seen.insert(hash).inserted else { continue }
            result.append(hash)
            if result.count == 4 { break }
        }
        return result
    }
}

extension LibraryStore {
    /// The tracks of the collection a drop inside the app stands for, in the order carried.
    /// `texts` is what BrowserDrag.read gives. Albums come from `dragging` (set by AlbumsDrag and AlbumCarry),
    /// tracks from a "tracks:" text. Paths the collection does not know are left out.
    @MainActor func carried(_ texts: [String]) -> [LibraryTrack] {
        defer { dragging = [] }
        let byPath = Dictionary(albums.flatMap(\.tracks).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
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

    var body: some View {
        VStack(spacing: 2) {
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
            .help(L("A list of tracks of the collection, played in the order you choose. Albums can be dropped here."))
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
                CoverMosaic(hashes: playlists.covers(of: list), symbol: "music.note.list", radius: 12).frame(width: cover, height: cover)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Playlist").uppercased()).font(.caption.weight(.semibold)).kerning(0.8).foregroundStyle(.secondary)
                if playlists.naming == list.id {
                    TextField(L("Name of the playlist"), text: $name)
                        .textFieldStyle(.plain).font(.system(size: 34, weight: .bold))
                        .focused($typing)
                        .onSubmit(commitName)
                        .onExitCommand { playlists.naming = nil }
                        .onAppear { name = list.name; typing = true }
                        .onChange(of: typing) { _, focused in if !focused { commitName() } }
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
                    PopMenu(items: [
                        PopItem(title: L("Rename"), icon: "pencil") { playlists.naming = list.id },
                        PopItem(title: L("Duplicate"), icon: "plus.square.on.square") { playlists.duplicate(list.id) },
                        PopItem(title: L("Delete…"), icon: "trash", destructive: true, dividerBefore: true) { playlists.delete(list.id) },
                    ]) { Label(L("More"), systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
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
        let playable = track.map { $0.kind != nil && ($0.kind != .ogg || PlayQueue.decodesOgg) } ?? false
        let current = playing && track.map { player.isCurrent($0.url) } == true
        let album = track.flatMap { playlists.album(ofPath: $0.path) }
        return HStack(spacing: 12) {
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
                Text(track?.artist ?? entry.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(track == nil ? L("not found") : (album?.title ?? entry.album))
                .foregroundStyle(track == nil ? Color.orange : .secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            RoundIconButton(icon: "xmark", help: L("Remove from the playlist")) { playlists.remove(entry.id, from: list.id) }
                .opacity(hovered == entry.id ? 1 : 0)
            Text(Player.clock(Double(track?.duration ?? entry.duration) / 1000)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(height: 48)
        .background(current ? Color.brand.opacity(0.13) : hovered == entry.id ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        // Where a row being dragged would land: a line above this one.
        .overlay(alignment: .top) { if over == entry.id, carried != entry.id { Capsule().fill(Color.brand).frame(height: 3).offset(y: -2) } }
        .opacity(track == nil ? 0.55 : 1)
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? entry.id : (hovered == entry.id ? nil : hovered) }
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
        .contextMenu {
            if let track {
                Button(L("Play")) { playlists.play(list, from: entry) }.disabled(!playable)
                AddToMenu(tracks: { [track] })
                if let album { Button(L("Show the album")) { playlists.open = nil; store.openAlbum = album.id } }
                Divider()
            }
            Button(L("Remove from the playlist"), role: .destructive) { playlists.remove(entry.id, from: list.id) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                head
                if list.entries.isEmpty {
                    EmptyState(symbol: "music.note.list", title: L("This playlist is empty."),
                               message: L("Drop albums on its name in the left column, or use “Add to a playlist” in the menu of an album or of a track."))
                        .padding(.top, 40)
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
