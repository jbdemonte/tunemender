import Combine
import SwiftUI
import TuneMenderCore

/// What the music under the decks shows: where it looks, what is typed, how it is sorted, and the
/// track the keyboard is on.
@MainActor
final class BoothLibrary: ObservableObject {
    enum Source: String, CaseIterable {
        case all, albums, artists, genres, playlists, played

        var title: String {
            switch self {
            case .all: return L("Everything")
            case .albums: return L("Albums")
            case .artists: return L("Artists")
            case .genres: return L("Genres")
            case .playlists: return L("Playlists")
            case .played: return L("Already played")
            }
        }

        var symbol: String {
            switch self {
            case .all: return "music.note.house"
            case .albums: return "square.stack"
            case .artists: return "person.2"
            case .genres: return "guitars"
            case .playlists: return "music.note.list"
            case .played: return "clock.arrow.circlepath"
            }
        }
    }

    enum Column: String { case title, artist, album, tempo, length }

    struct Group: Identifiable, Equatable {
        let id: String
        let name: String
        var detail = ""
    }

    @Published var source = Source.all { didSet { picked = nil } }
    /// The album, artist, genre or playlist opened.
    @Published var picked: String?
    @Published var search = ""
    @Published var sort: Column?
    @Published var ascending = true
    /// The track the keyboard is on.
    @Published var chosen: String?
    /// Several rows taken together, with Command or Shift: dragged as one, in the order of the table.
    @Published var marked: Set<String> = []
    /// The deck whose button, on the chosen row, holds the keyboard.
    @Published var padFocus: Int?
    /// Counts the requests to type in the search field.
    @Published var focus = 0
    /// Counts the times the keyboard leaves the search field for the table.
    @Published var blur = 0
    /// The request to type that the field has answered.
    var answered = 0
    /// The search field has the keyboard.
    var searching = false
    /// The table is on screen.
    var visible = false

    /// No more rows than this are listed: beyond it, typing a few letters is the way.
    static let most = 1500
    private weak var model: AppModel?
    private var memoKey = ""
    private var folded: (revision: Int, text: [String: String]) = (-1, [:])
    private var memo: [LibraryTrack] = []

    /// Grows whenever the collection or the playlists change: the rows are worked out again.
    @Published private var revision = 0
    private var watching: [AnyCancellable] = []

    func attach(_ model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        objectWillChange.send()
        watching = [model.library.$tracks.sink { [weak self] _ in self?.revision += 1 },
                    model.library.$albums.sink { [weak self] _ in self?.revision += 1 },
                    model.playlists.objectWillChange.sink { [weak self] _ in self?.revision += 1 }]
    }

    static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// What the source chosen is made of: its albums, its artists, its genres or the playlists.
    var groups: [Group] {
        guard let model else { return [] }
        switch source {
        case .all, .played: return []
        case .albums: return model.library.albums.map { Group(id: $0.id, name: $0.title, detail: $0.artist) }
        case .artists: return model.library.artists.map { Group(id: $0.id, name: $0.name, detail: "") }
        case .genres:
            let present = Set(model.library.albums.map(\.genre))
            return (Genres.families + [Genres.none]).filter(present.contains).map { Group(id: $0, name: $0) }
        case .playlists: return model.playlists.all.map { Group(id: $0.id.uuidString, name: $0.name, detail: counted($0.entries.count, "track", "tracks")) }
        }
    }

    /// The tracks of what is opened, before any search.
    private func pool(_ booth: Booth) -> [LibraryTrack] {
        guard let model else { return [] }
        let library = model.library
        switch source {
        case .all: return library.tracks
        case .played:
            let byPath = Dictionary(library.tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            return booth.played.reversed().compactMap { byPath[$0] ?? booth.playedTracks[$0] }
        case .albums:
            guard let picked else { return library.albums.flatMap(\.tracks) }
            return library.albums.first { $0.id == picked }?.tracks ?? []
        case .artists:
            guard let picked, let artist = library.artists.first(where: { $0.id == picked }) else { return library.tracks }
            let theirs = Set(artist.albums), guest = Set(artist.appearsOn)
            return library.albums.flatMap { album in
                theirs.contains(album.id) ? album.tracks : guest.contains(album.id) ? album.tracks.filter { LibraryBrowse.artistKey(LibraryGrouper.primaryArtist($0.artist)) == artist.id } : []
            }
        case .genres:
            guard let picked else { return library.tracks }
            return library.albums.filter { $0.genre == picked }.flatMap(\.tracks)
        case .playlists:
            guard let picked, let list = model.playlists.all.first(where: { $0.id.uuidString == picked }) else { return [] }
            return model.playlists.tracks(of: list)
        }
    }

    /// The rows of the table: what is opened, narrowed by the words typed, in the order asked for.
    func rows(_ booth: Booth) -> [LibraryTrack] {
        guard let model else { return [] }
        let key = "\(source.rawValue)|\(picked ?? "")|\(search)|\(sort?.rawValue ?? "")|\(ascending)|\(revision)|\(source == .played ? booth.played.count : 0)|\(sort == .tempo ? booth.analysis.map { -1 - $0.done / 25 } ?? BeatCache.revision : 0)"
        if key == memoKey { return memo }
        // A track listed twice (played twice, or twice in a playlist) shows once: a row is its track.
        var seen = Set<String>()
        let words = BoothLibrary.plain(search).split(separator: " ")
        if folded.revision != revision { folded = (revision, [:]) }
        var found: [LibraryTrack] = []
        for track in pool(booth) where seen.insert(track.path).inserted {
            if !words.isEmpty {
                // The text a track is looked up by is worked out once, not at every letter typed.
                let text = folded.text[track.path] ?? {
                    let made = BoothLibrary.plain(track.title + " " + track.artist + " " + track.album + " " + track.fileName)
                    folded.text[track.path] = made
                    return made
                }()
                guard words.allSatisfy({ text.contains($0) }) else { continue }
            }
            found.append(track)
            // In the order of the collection, the table is full: no need to look further.
            if sort == nil, found.count >= BoothLibrary.most { break }
        }
        if let sort {
            func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
            switch sort {
            case .title: found.sort { order($0.title.isEmpty ? $0.fileName : $0.title, $1.title.isEmpty ? $1.fileName : $1.title) }
            case .artist: found.sort { order($0.artist, $1.artist) }
            case .album: found.sort { order($0.album, $1.album) }
            case .length: found.sort { $0.duration < $1.duration }
            case .tempo:
                // Tracks whose tempo is not known yet go last, whichever way the others are sorted.
                let tempos = Dictionary(found.map { ($0.path, BeatCache.grid(for: BeatCache.key($0))?.bpm ?? 0) }, uniquingKeysWith: { first, _ in first })
                let known = found.filter { tempos[$0.path] ?? 0 > 0 }.sorted { (tempos[$0.path] ?? 0) < (tempos[$1.path] ?? 0) }
                found = (ascending ? known : known.reversed()) + found.filter { tempos[$0.path] ?? 0 == 0 }
            }
            if !ascending, sort != .tempo { found.reverse() }
        }
        if found.count > BoothLibrary.most { found = Array(found.prefix(BoothLibrary.most)) }
        memoKey = key
        memo = found
        return found
    }

    func press(_ column: Column) {
        if sort == column { if ascending { ascending = false } else { sort = nil; ascending = true } } else { sort = column; ascending = true }
    }

    // MARK: From the keyboard

    private var shown: [LibraryTrack] { memo }

    func step(_ by: Int) {
        guard !shown.isEmpty else { return }
        let at = chosen.flatMap { id in shown.firstIndex { $0.id == id } }
        chosen = shown[min(shown.count - 1, max(0, (at ?? (by > 0 ? -1 : shown.count)) + by))].id
        marked = []
    }

    /// A click on a row: alone it chooses it; with Command it adds or removes it; with Shift it takes all from the one chosen.
    func click(_ id: String) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if marked.isEmpty, let chosen { marked.insert(chosen) }
            if marked.contains(id) {
                marked.remove(id)
                // The keyboard stays on a row that is still taken.
                chosen = shown.first { marked.contains($0.id) }?.id
            } else { marked.insert(id); chosen = id }
        } else if flags.contains(.shift), let chosen, let from = shown.firstIndex(where: { $0.id == chosen }), let to = shown.firstIndex(where: { $0.id == id }) {
            marked = Set(shown[min(from, to)...max(from, to)].map(\.id))
        } else {
            marked = []; chosen = id
        }
    }

    /// What a drag started on this row carries: every row taken with it, in the order shown, or the row alone.
    func carried(_ track: LibraryTrack) -> NSItemProvider {
        let tracks = marked.count > 1 && marked.contains(track.id) ? shown.filter { marked.contains($0.id) } : [track]
        // A list in JSON: a path may hold any character, a line break included.
        let paths = (try? JSONEncoder().encode(tracks.map(\.path))).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        return NSItemProvider(object: "tracks:" + paths as NSString)
    }

    private var track: LibraryTrack? { chosen.flatMap { id in shown.first { $0.id == id } } }

    /// Puts the track chosen on a deck.
    func send(_ deck: Int, _ booth: Booth) {
        guard let track else { return }
        booth.decks[deck].put([track])
    }

    /// Adds the track chosen to what plays next.
    func queue(_ booth: Booth) {
        guard let track else { return }
        let deck = BoothLibrary.free(booth)
        if deck.add([track]) { model?.toast(L("Added to the list of deck %@", deck.letter), track.title) }
    }

    /// A double click: onto the deck that is free; with both decks playing nothing is replaced, the track waits its turn.
    func take(_ track: LibraryTrack, _ booth: Booth) {
        chosen = track.id
        if booth.decks.allSatisfy(\.playing) { queue(booth) } else { BoothLibrary.free(booth).put([track]) }
    }

    /// The deck a new track goes to: the one the room does not hear.
    static func free(_ booth: Booth) -> BoothDeck {
        // An empty deck first: a track made ready on the other one is not thrown away.
        if let empty = booth.decks.first(where: { !$0.playing && $0.track == nil }) { return empty }
        if let idle = booth.decks.first(where: { !$0.playing }) { return idle }
        // Both play: the one that ends first is the one that will need something next.
        // A deck in a loop, or played backwards, is not on its way to its end.
        func left(_ deck: BoothDeck) -> Double {
            if deck.loop != nil || deck.reverse { return .infinity }
            let status = deck.status
            return (status.duration - status.position) / max(0.2, deck.tempo)
        }
        return left(booth.decks[0]) <= left(booth.decks[1]) ? booth.decks[0] : booth.decks[1]
    }

    // MARK: Dragged

    static func carry(_ track: LibraryTrack) -> NSItemProvider { NSItemProvider(object: "track:\(track.path)" as NSString) }

    /// Reads what was dropped: tracks of the music, by their path.
    func dropped(_ providers: [NSItemProvider], row: (@MainActor (Int, Int) -> Void)? = nil, then: @escaping @MainActor ([LibraryTrack]) -> Void) {
        // Everything dropped is gathered, then handed over once and in order: the first on the deck, the rest behind it.
        let group = DispatchGroup(), lock = NSLock()
        var paths = [[String]](repeating: [], count: providers.count)
        for (place, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: NSString.self) { text, _ in
                defer { group.leave() }
                guard let text = text as? String else { return }
                if text.hasPrefix("deck:") {
                    let parts = text.dropFirst(5).split(separator: ":").compactMap { Int($0) }
                    if parts.count == 2 { Task { @MainActor in row?(parts[0], parts[1]) } }
                    return
                }
                if text.hasPrefix("tracks:"), let data = String(text.dropFirst(7)).data(using: .utf8), let several = try? JSONDecoder().decode([String].self, from: data) {
                    lock.withLock { paths[place] = several }
                    return
                }
                guard text.hasPrefix("track:") else { return }
                lock.withLock { paths[place] = [String(text.dropFirst(6))] }
            }
        }
        group.notify(queue: .main) {
            let wanted = lock.withLock { paths.flatMap { $0 } }
            // A row moved within a list carries no track: nothing to look up.
            guard !wanted.isEmpty else { return }
            Task { @MainActor in
                let byPath = Dictionary(self.model?.library.tracks.map { ($0.path, $0) } ?? [], uniquingKeysWith: { first, _ in first })
                // What was played from elsewhere than this collection is known to the booth.
                let tracks = wanted.compactMap { byPath[$0] ?? self.model?.booth.playedTracks[$0] }
                if !tracks.isEmpty { then(tracks) }
            }
        }
    }
}

// MARK: - The table

/// Lets Tab stop on a button of the chosen row only: a thousand rows are not a thousand stops.
private struct PadFocus: ViewModifier {
    let on: Bool, number: Int
    var focus: FocusState<Int?>.Binding

    func body(content: Content) -> some View {
        if on { content.focusable().focused(focus, equals: number) } else { content }
    }
}

/// The music to pick from: where to look on the left, the tracks in a table, each one click away from a deck.
struct BoothLibraryView: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var booth: Booth
    @EnvironmentObject private var library: BoothLibrary
    @EnvironmentObject private var store: LibraryStore
    @State private var hovered: String?
    @Environment(\.boothNarrow) private var narrow
    @State private var groupSearch = ""
    /// What the decks hold and whether they play, in a word: the table is drawn again when it changes, not at every tick.
    @State private var decksNow = ""
    @FocusState private var padFocus: Int?
    /// The width the table really has, in points of the booth: the title is kept, what matters less goes first.
    @State private var tableWidth: CGFloat = 900
    private var showArtist: Bool { tableWidth >= 430 }
    private var showAlbum: Bool { !narrow && tableWidth >= 620 }
    private var showState: Bool { tableWidth >= 380 }
    private var showLength: Bool { tableWidth >= 330 }
    private var showTempo: Bool { tableWidth >= 290 }
    @FocusState private var typing: Bool

    var body: some View {
        let rows = library.rows(booth)
        let _ = decksNow
        HStack(spacing: 6 * k) {
            sources
            if library.source != .all, library.source != .played { groups }
            VStack(spacing: 4 * k) {
                bar(rows)
                header
                table(rows)
            }
            .background { GeometryReader { box in Color.clear.onAppear { tableWidth = box.size.width / k }.onChange(of: box.size.width) { _, now in tableWidth = now / k } } }
        }
        .onChange(of: library.source) { _, _ in groupSearch = "" }
        .onChange(of: padFocus) { _, now in library.padFocus = now }
        .onReceive(booth.decks[0].objectWillChange.merge(with: booth.decks[1].objectWillChange)) { _ in
            DispatchQueue.main.async {
                let now = booth.decks.map { "\($0.track?.path ?? "")|\($0.playing)|\($0.list.count)|\($0.index ?? -1)|\($0.grid?.bpm ?? 0)" }.joined(separator: "/")
                if now != decksNow { decksNow = now }
            }
        }
        .modifier(BoothPlate(padding: 7 * k))
    }

    // MARK: Where to look

    private var sources: some View {
        ScrollView {
            VStack(spacing: 3 * k) {
                ForEach(BoothLibrary.Source.allCases, id: \.self) { source in
                    Pad(label: source.title, symbol: source.symbol, tint: skin.accent, lit: library.source == source, height: 30, fontSize: 12) { library.source = source }
                }
            }
            .padding(1)
        }
        .frame(width: (narrow ? 112 : 150) * k)
        .hint(L("Where to look"), L("The whole collection, or one album, one artist, one genre or one playlist at a time. “Already played” lists what the decks have played since the app was opened."))
    }

    private var groups: some View {
        let all = library.groups
        let words = BoothLibrary.plain(groupSearch)
        let shown = words.isEmpty ? all : all.filter { BoothLibrary.plain($0.name + " " + $0.detail).contains(words) }
        return VStack(spacing: 3 * k) {
            if all.count > 12 || !groupSearch.isEmpty {
                TextField("", text: $groupSearch, prompt: Text(L("Filter")).foregroundColor(skin.dim)).textFieldStyle(.plain).font(.system(size: 12 * k, design: skin.design))
                    .padding(.horizontal, 7).frame(height: 28 * k).background(skin.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(shown) { group in
                        let on = library.picked == group.id
                        VStack(alignment: .leading, spacing: 0) {
                            Text(group.name.isEmpty ? "—" : group.name).font(.system(size: 12 * k, weight: on ? .bold : .medium, design: skin.design)).lineLimit(1)
                            if !group.detail.isEmpty { Text(group.detail).font(.system(size: 11 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30 * k, alignment: .leading)
                        .padding(.horizontal, 6)
                        .foregroundStyle(on ? skin.accent : skin.text)
                        .background(on ? skin.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                        .onTapGesture { library.picked = on ? nil : group.id }
                    }
                }
                .padding(3)
            }
            .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
            .overlay {
                if all.isEmpty { Text(library.source == .playlists ? L("No playlist yet") : L("Nothing here yet.")).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.dim).padding(8) }
            }
        }
        .frame(width: (narrow ? 150 : 200) * k)
    }

    // MARK: Search and whole lists

    private func bar(_ rows: [LibraryTrack]) -> some View {
        HStack(spacing: 6 * k) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(skin.dim)
                TextField("", text: $library.search, prompt: Text(L("Title, artist or album")).foregroundColor(skin.dim)).textFieldStyle(.plain).focused($typing)
                    .onExitCommand { library.search = ""; typing = false }
                if !library.search.isEmpty {
                    Button { library.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(skin.dim).frame(width: 28, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain)
                }
            }
            .font(.system(size: 13 * k, design: skin.design))
            .padding(.horizontal, 9).frame(height: 30 * k)
            .background(skin.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(skin.accent.opacity(typing ? 0.8 : 0), lineWidth: 1.5) }
            .frame(maxWidth: 420 * k)
            .onChange(of: library.focus) { _, new in library.answered = new; typing = true }
            .onChange(of: typing) { _, now in library.searching = now }
            .onChange(of: library.blur) { _, _ in typing = false }
            .onAppear { if library.answered != library.focus { library.answered = library.focus; DispatchQueue.main.async { typing = true } } }
            .onDisappear { library.searching = false }
            .hint(L("Search"), L("Type a few letters of a title, an artist or an album: the table keeps what matches, in what is opened on the left."), how: L("↑ and ↓ walk through the tracks; ⇧← and ⇧→ put the one chosen on A or B; ↩ adds it to what plays next."), key: "⌘F")
            Text(rows.count >= BoothLibrary.most ? L("the first %@ tracks", "\(BoothLibrary.most)") : counted(rows.count, "track", "tracks")).font(.system(size: 11 * k, design: skin.design)).foregroundStyle(skin.dim).fixedSize()
            Spacer(minLength: 0)
            if let analysis = booth.analysis {
                ProgressView(value: Double(analysis.done), total: Double(max(1, analysis.total))).tint(skin.accent).frame(width: 90 * k)
                Text("\(analysis.done) / \(analysis.total)").font(.system(size: 11 * k, design: .monospaced)).foregroundStyle(skin.dim).fixedSize()
                Pad(label: L("Stop"), tint: skin.text, width: 70, height: 28) { booth.stopAnalysis() }
            } else if tableWidth < 620 {
                // Too narrow for three buttons beside the search: they go into a menu.
                Menu {
                    Button(L("Find the tempos")) { booth.analyse(rows) }
                    if library.picked != nil || library.source == .played || !library.search.isEmpty {
                        ForEach(booth.decks, id: \.number) { deck in Button(L("All to %@", deck.letter)) { deck.add(rows) } }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15 * k, weight: .semibold)).foregroundStyle(skin.text) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 34 * k, height: 28 * k)
                .disabled(rows.isEmpty)
            } else {
                Pad(label: L("Find the tempos"), symbol: "metronome", tint: skin.accent, width: 170, height: 28) { booth.analyse(rows) }
                    .disabled(rows.isEmpty)
                    .hint(L("Find the tempos"), L("Reads the tracks listed here, 500 at most, to find their tempo ahead of time: the BPM column fills in, and the table can be sorted by tempo."),
                          how: L("It works in the background and can be stopped. Without it, a tempo is found when its track is put on a deck."))
            }
            if tableWidth >= 620, library.picked != nil || library.source == .played || !library.search.isEmpty {
                ForEach(booth.decks, id: \.number) { deck in
                    Pad(label: L("All to %@", deck.letter), tint: skin.tint(deck.number), width: 96, height: 28) { deck.add(rows) }
                        .disabled(rows.isEmpty)
                        .hint(L("All to %@", deck.letter), L("Adds every track listed here to the list of deck %@, in this order. Nothing that plays is changed.", deck.letter))
                }
            }
        }
    }

    // MARK: Columns

    private let tempoWidth: CGFloat = 54, lengthWidth: CGFloat = 50, stateWidth: CGFloat = 86
    /// With room to spare, the two buttons of the chosen row say where they send the track.
    private var named: Bool { tableWidth >= 620 }
    private var sendWidth: CGFloat { named ? 116 : 64 }

    private func heading(_ title: String, _ column: BoothLibrary.Column, width: CGFloat? = nil, trailing: Bool = false) -> some View {
        HStack(spacing: 3) {
            if trailing { Spacer(minLength: 0) }
            Text(title)
            if library.sort == column { Image(systemName: library.ascending ? "chevron.up" : "chevron.down").font(.system(size: 8 * k, weight: .black)) }
            if !trailing { Spacer(minLength: 0) }
        }
        .font(.system(size: 11 * k, weight: .bold, design: skin.design))
        .foregroundStyle(library.sort == column ? skin.accent : skin.dim)
        .frame(width: width.map { $0 * k }).frame(maxWidth: width == nil ? .infinity : nil).frame(height: 28 * k)
        .contentShape(Rectangle())
        .onTapGesture { library.press(column) }
    }

    private var header: some View {
        HStack(spacing: 8 * k) {
            Color.clear.frame(width: 26 * k, height: 1)
            heading(L("Title"), .title)
            if showArtist { heading(L("Artist"), .artist) }
            if showAlbum { heading(L("Album"), .album) }
            if showTempo { heading("BPM", .tempo, width: tempoWidth, trailing: true) }
            if showLength { heading(L("Length"), .length, width: lengthWidth, trailing: true) }
            Color.clear.frame(width: ((showState ? stateWidth + 8 : 0) + sendWidth) * k, height: 1)
        }
        .padding(.horizontal, 6 * k)
        .hint(L("Sorting"), L("Click the name of a column to sort the table by it; again for the other way round; a third time to come back to the order of the collection."))
    }

    private func table(_ rows: [LibraryTrack]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(rows) { track in row(track) }
                }
                .padding(3)
            }
            .onChange(of: library.chosen) { _, new in if let new { proxy.scrollTo(new) } }
        }
        .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
        .overlay {
            if rows.isEmpty {
                Text(store.tracks.isEmpty ? L("The collection is empty: add a music folder first.")
                     : library.source == .played ? L("Nothing has been played yet.")
                     : library.source == .playlists && library.picked == nil ? L("Choose a playlist on the left.")
                     : library.search.isEmpty ? L("Nothing here yet.") : L("Nothing matches “%@”.", library.search))
                    .font(.system(size: 13 * k, design: skin.design)).foregroundStyle(skin.dim).padding(12)
            }
        }
    }

    /// Where a track stands in the booth, in a word.
    private func state(_ track: LibraryTrack) -> (String, Color)? {
        for deck in booth.decks where deck.track?.path == track.path { return (deck.playing ? L("plays on %@", deck.letter) : L("on deck %@", deck.letter), skin.tint(deck.number)) }
        for deck in booth.decks where deck.list.contains(where: { $0.path == track.path }) { return (L("list %@", deck.letter), skin.tint(deck.number)) }
        if booth.played.contains(track.path) { return (L("played"), skin.dim) }
        return nil
    }

    private func row(_ track: LibraryTrack) -> some View {
        let on = library.chosen == track.id
        let pointed = hovered == track.id
        return HStack(spacing: 8 * k) {
            CoverThumbnail(image: store.image(track.coverHash.isEmpty ? track.folderCoverHash : track.coverHash), side: 26 * k)
            Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 13 * k, weight: .semibold, design: skin.design)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if showArtist { Text(track.artist).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            if showAlbum { Text(track.album).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            if showTempo { Group {
                if let grid = BeatCache.grid(for: BeatCache.key(track)) { Text(String(format: "%.0f", grid.bpm)).foregroundStyle(skin.text) } else { Text("—").foregroundStyle(skin.dim) }
            }
            .font(.system(size: 12 * k, weight: .semibold, design: .monospaced)).frame(width: tempoWidth * k, alignment: .trailing) }
            if showLength { Text(Player.clock(Double(track.duration) / 1000)).font(.system(size: 12 * k, design: .monospaced)).foregroundStyle(skin.dim).frame(width: lengthWidth * k, alignment: .trailing) }
            if showState { Group {
                if let state = state(track) { Pill(text: state.0, tint: state.1) } else { Color.clear }
            }
            .frame(width: stateWidth * k, height: 20 * k, alignment: .trailing) }
            // Their room is kept on every row, so that nothing moves when they show.
            HStack(spacing: 4 * k) {
                ForEach(booth.decks, id: \.number) { deck in
                    Pad(label: named && on ? L("On %@", deck.letter) : deck.letter, tint: skin.tint(deck.number), width: named && on ? 56 : 30, height: 28, fontSize: named && on ? 12 : 13) { library.chosen = track.id; deck.put([track]) }
                        .accessibilityLabel(L("Put on deck %@", deck.letter))
                        // Tab reaches the two buttons of the chosen row; Return or the space bar presses the one that holds the keyboard.
                        .modifier(PadFocus(on: on, number: deck.number, focus: $padFocus))
                        .overlay { if on, padFocus == deck.number { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(skin.text, lineWidth: 2) } }
                }
            }
            .frame(width: sendWidth * k, alignment: .trailing)
            .opacity(pointed || on ? 1 : 0)
        }
        .padding(.horizontal, 6 * k)
        .frame(height: 34 * k)
        .background(on || library.marked.contains(track.id) ? skin.accent.opacity(0.2) : pointed ? skin.text.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? track.id : (hovered == track.id ? nil : hovered) }
        // The first click chooses at once: told apart from a double click by waiting, it would lag by as long as
        // the system gives a double click to come.
        .onTapGesture { library.click(track.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { library.take(track, booth) })
        .onDrag { library.carried(track) }
        .contextMenu {
            ForEach(booth.decks, id: \.number) { deck in
                Button(L("Put on deck %@", deck.letter)) { deck.put([track]) }
                Button(L("Add to the list of deck %@", deck.letter)) { deck.add([track]) }
            }
        }
        .id(track.id)
    }
}

// MARK: - What plays next on a deck

/// The list of a deck, in a column on its side of the music; folded, it leaves its room to the table.
struct DeckList: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothNarrow) private var narrow
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var booth: Booth
    @EnvironmentObject private var library: BoothLibrary
    @ObservedObject var deck: BoothDeck
    @State private var hovered: Int?
    @State private var carried: Int?
    @State private var over: Int?
    @State private var targeted = false

    var body: some View {
        let tint = skin.tint(deck.number)
        let shown = booth.listShown[deck.number]
        Group {
            if shown { open(tint) } else { folded(tint) }
        }
        .modifier(BoothPlate(padding: 7 * k))
        .overlay { if targeted { RoundedRectangle(cornerRadius: skin.corner, style: .continuous).strokeBorder(tint, lineWidth: 3) } }
        .onDrop(of: [.text], isTargeted: $targeted) { providers in
            library.dropped(providers) { tracks in deck.add(tracks) }
            return true
        }
    }

    private func folded(_ tint: Color) -> some View {
        VStack(spacing: 6 * k) {
            Pad(symbol: deck.number == 0 ? "chevron.right" : "chevron.left", tint: tint, width: 30, height: 30) { booth.listShown[deck.number] = true }
            Text(deck.letter).font(.system(size: 14 * k, weight: .black, design: skin.design)).foregroundStyle(tint)
            Text("\(max(0, deck.list.count - (deck.index.map { $0 + 1 } ?? 0)))").font(.system(size: 12 * k, weight: .bold, design: .monospaced)).foregroundStyle(skin.dim)
            Spacer(minLength: 0)
        }
        .frame(width: 30 * k)
        .hint(L("Up next on %@", deck.letter), L("The tracks waiting for deck %@. Click to unfold the list; drop a track here to add it.", deck.letter))
    }

    private func open(_ tint: Color) -> some View {
        VStack(spacing: 4 * k) {
            HStack(spacing: 4 * k) {
                Text(L("Up next on %@", deck.letter)).font(.system(size: 13 * k, weight: .heavy, design: skin.design)).foregroundStyle(tint).lineLimit(1)
                Spacer(minLength: 0)
                Pad(symbol: "arrow.right.to.line", tint: tint, lit: deck.continues, width: 30, height: 28) { deck.continues.toggle() }
                    .hint(L("Carry on"), deck.continues ? L("Lit: at the end of a track, the next one of this list starts by itself on this deck.") : L("Off: at the end of a track, this deck stops."))
                Menu {
                    ForEach(model.playlists.all) { list in
                        Button(list.name) { deck.add(model.playlists.tracks(of: list)) }
                    }
                    if model.playlists.all.isEmpty { Text(L("No playlist yet")) }
                    Divider()
                    Button(L("Empty the list"), role: .destructive) { deck.clearList() }.disabled(deck.list.isEmpty)
                } label: { Image(systemName: "text.badge.plus").font(.system(size: 13 * k, weight: .bold)).frame(width: 30 * k, height: 28 * k).contentShape(Rectangle()) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .hint(L("Add a playlist"), L("Adds a whole playlist to this list, or empties the list."))
                Pad(symbol: deck.number == 0 ? "chevron.left" : "chevron.right", tint: skin.text, width: 30, height: 28) { booth.listShown[deck.number] = false }
                    .hint(L("Fold the list"), L("Folds this list away to leave its room to the music."))
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(deck.list.enumerated()), id: \.offset) { offset, track in row(offset, track, tint).id("\(offset)|\(track.path)") }
                }
                .padding(3)
            }
            .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
            .overlay {
                if deck.list.isEmpty {
                    Text(L("Drop tracks here, or press ↩ on one: they will play on deck %@ one after the other.", deck.letter)).font(.system(size: 12 * k, design: skin.design))
                        .foregroundStyle(skin.dim).multilineTextAlignment(.center).padding(10)
                }
            }
        }
        .frame(width: (narrow ? 168 : 230) * k)
    }

    private func row(_ offset: Int, _ track: LibraryTrack, _ tint: Color) -> some View {
        let current = deck.index == offset
        return HStack(spacing: 6 * k) {
            Group {
                if current { Image(systemName: deck.playing ? "speaker.wave.2.fill" : "record.circle").foregroundStyle(tint) } else { Text("\(offset + 1)").foregroundStyle(skin.dim) }
            }
            .font(.system(size: 11 * k, weight: .semibold, design: .monospaced)).frame(width: 22 * k)
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 12 * k, weight: current ? .bold : .medium, design: skin.design))
                    .foregroundStyle(current ? tint : skin.text).lineLimit(1)
                Text(track.artist).font(.system(size: 11 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1)
            }
            Spacer(minLength: 2)
            if hovered == offset {
                Button { deck.remove(at: offset) } label: { Image(systemName: "xmark").font(.system(size: 10 * k, weight: .black)).frame(width: 28 * k, height: 28 * k).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(skin.dim).accessibilityLabel(L("Remove from the list"))
            } else if let grid = BeatCache.grid(for: BeatCache.key(track)) {
                Text(String(format: "%.0f", grid.bpm)).font(.system(size: 11 * k, weight: .semibold, design: .monospaced)).foregroundStyle(skin.dim)
            }
        }
        .padding(.horizontal, 5 * k)
        .frame(height: 34 * k)
        .background(current ? tint.opacity(0.16) : hovered == offset ? skin.text.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(alignment: .top) { if over == offset, carried != offset { Capsule().fill(tint).frame(height: 2).offset(y: -1) } }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? offset : (hovered == offset ? nil : hovered) }
        .onTapGesture(count: 2) { deck.load(at: offset) }
        .onDrag { carried = offset; return NSItemProvider(object: "deck:\(deck.number):\(offset)" as NSString) }
        .onDrop(of: [.text], isTargeted: Binding(get: { over == offset }, set: { over = $0 ? offset : (over == offset ? nil : over) })) { providers in
            // What is dropped says what it is: a row of this list to move, or a track of the music to add.
            library.dropped(providers, row: { from, index in
                if from == deck.number, deck.list.indices.contains(index) { deck.move(from: index, to: offset) }
                carried = nil
            }, then: { tracks in carried = nil; deck.add(tracks) })
            return true
        }
    }
}
