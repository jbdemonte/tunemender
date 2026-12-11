import Combine
import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

/// What the music under the decks shows: where it looks, what is typed, how it is sorted, and the
/// track the keyboard is on.
@MainActor
final class BoothLibrary: ObservableObject {
    enum Column: String { case title, artist, album, key, tempo, length }

    @Published var source = BrowserCatalog.Source.all { didSet { picked = nil } }
    /// The album, artist, genre or playlist opened.
    @Published var picked: String?
    /// The evening shown in “Already played”; nil is the last one.
    @Published var sessionID: UUID?
    /// The list prepared before the evening, kept from one launch to the next.
    @Published var prepared = false
    @Published var preparedIDs: [String] = {
        guard (UserDefaults.standard.object(forKey: "boothKeepLists") as? Bool) ?? true else { return [] }
        return UserDefaults.standard.stringArray(forKey: "boothPrepared") ?? []
    }() {
        didSet {
            guard (UserDefaults.standard.object(forKey: "boothKeepLists") as? Bool) ?? true else { return }
            UserDefaults.standard.set(preparedIDs, forKey: "boothPrepared")
        }
    }
    /// The deck whose tempo the table keeps within 6 %, and whether only compatible keys are kept.
    @Published var nearDeck: Int?
    @Published var compatibleKeys = false
    var goesWellNext: Bool { nearDeck != nil && compatibleKeys }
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

    private weak var model: AppModel?
    private var memoKey = ""
    private var memo: [LibraryTrack] = []
    @Published private var revision = 0
    private var watching: AnyCancellable?

    func attach(_ model: AppModel) {
        guard self.model !== model else { return }
        self.model = model
        watching = model.browserLibrary.changed.sink { [weak self] in self?.revision += 1 }
        revision += 1
    }

    var groups: [BrowserCatalog.Group] { model?.browserLibrary.catalog.groups(in: source) ?? [] }

    /// The rows of the table: what is opened, narrowed by the words typed, in the order asked for.
    func rows(_ booth: Booth) -> [LibraryTrack] {
        guard let model else { return [] }
        let referenceBPM = nearDeck.flatMap { booth.decks.indices.contains($0) ? booth.decks[$0].bpm ?? 0 : 0 } ?? 0
        let key = "\(source.rawValue)|\(picked ?? "")|\(search)|\(sort?.rawValue ?? "")|\(ascending)|\(revision)|\(source == .played ? booth.historyRevision : 0)|\(sessionID?.uuidString ?? "")|\(sort == .tempo ? booth.analysis.map { -1 - $0.done / 25 } ?? 0 : 0)|\(BeatCache.revision)|\(nearDeck ?? -1)|\(compatibleKeys)|\(referenceBPM)|\(booth.keyReference?.effectiveKey?.camelot ?? "")|\(prepared)|\(preparedIDs.joined(separator: ","))"
        if key == memoKey { return memo }
        let catalog = model.browserLibrary.catalog
        var pool: [LibraryTrack]
        if prepared {
            pool = preparedIDs.compactMap { catalog.byPath[$0] }
        } else if source == .played {
            // The evening chosen, else the last; one line per track, in the order it was last heard.
            var seen = Set<String>()
            pool = (booth.history.evening(sessionID)?.plays ?? []).reversed().compactMap { play in
                guard seen.insert(play.path).inserted else { return nil }
                return catalog.byPath[play.path] ?? booth.playedTracks[play.path]
            }
            // A track played before the room ever heard it has no evening: what this launch played still shows.
            if pool.isEmpty { pool = booth.played.reversed().compactMap { catalog.byPath[$0] ?? booth.playedTracks[$0] } }
        } else {
            pool = catalog.tracks(in: source, group: picked)
        }
        let words = BrowserCatalog.plain(search).split(separator: " ")
        var found = catalog.matching(pool, words: words, limit: sort == nil && nearDeck == nil && !compatibleKeys ? BrowserCatalog.rowLimit : nil)
        // Within 6 % of the tempo of a deck, and keys that mix with the one the room hears.
        if let deck = nearDeck.flatMap({ booth.decks.indices.contains($0) ? booth.decks[$0] : nil }), let bpm = deck.bpm {
            found = found.filter { track in
                guard let tempo = BeatCache.grid(for: BeatCache.key(track))?.bpm else { return false }
                return abs(tempo / bpm - 1) <= 0.06
            }
        }
        if compatibleKeys { found = found.filter { booth.compatible($0) == true } }
        if goesWellNext, sort == nil {
            // Compatible keys first, then the closest tempo.
            let bpm = nearDeck.flatMap { booth.decks.indices.contains($0) ? booth.decks[$0].bpm : nil }
            func gap(_ track: LibraryTrack) -> Double {
                guard let bpm, let tempo = BeatCache.grid(for: BeatCache.key(track))?.bpm else { return .infinity }
                return abs(tempo - bpm)
            }
            found.sort { first, second in
                let a = booth.compatible(first) == true, b = booth.compatible(second) == true
                if a != b { return a }
                return gap(first) < gap(second)
            }
        }
        if let sort {
            func order(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
            switch sort {
            case .title: found.sort { order($0.title.isEmpty ? $0.fileName : $0.title, $1.title.isEmpty ? $1.fileName : $1.title) }
            case .artist: found.sort { order($0.artist, $1.artist) }
            case .album: found.sort { order($0.album, $1.album) }
            case .length: found.sort { $0.duration < $1.duration }
            case .key:
                // Tracks whose key is not known yet go last, whichever way the others are sorted.
                var keys: [String: MusicalKey] = [:]
                for track in found { if let key = BeatCache.file(for: track)?.key?.key { keys[track.path] = key } }
                let known = found.filter { keys[$0.path] != nil }.sorted { (keys[$0.path]?.order ?? 0) < (keys[$1.path]?.order ?? 0) }
                found = (ascending ? known : known.reversed()) + found.filter { keys[$0.path] == nil }
            case .tempo:
                // Tracks whose tempo is not known yet go last, whichever way the others are sorted.
                let tempos = Dictionary(found.map { ($0.path, BeatCache.grid(for: BeatCache.key($0))?.bpm ?? 0) }, uniquingKeysWith: { first, _ in first })
                let known = found.filter { tempos[$0.path] ?? 0 > 0 }.sorted { (tempos[$0.path] ?? 0) < (tempos[$1.path] ?? 0) }
                found = (ascending ? known : known.reversed()) + found.filter { tempos[$0.path] ?? 0 == 0 }
            }
            if !ascending, sort != .tempo, sort != .key { found.reverse() }
        }
        if found.count > BrowserCatalog.rowLimit { found = Array(found.prefix(BrowserCatalog.rowLimit)) }
        memoKey = key
        memo = found
        return found
    }

    func press(_ column: Column) {
        if sort == column { if ascending { ascending = false } else { sort = nil; ascending = true } } else { sort = column; ascending = true }
    }

    /// The note or the colour of a track changed: the table is drawn again.
    func edited() { revision += 1 }

    // MARK: The Prepared list

    func addPrepared(_ tracks: [LibraryTrack]) {
        var ids = preparedIDs
        for track in tracks where !ids.contains(track.id) { ids.append(track.id) }
        preparedIDs = ids
        prepared = true
    }

    func removePrepared(_ track: LibraryTrack) {
        preparedIDs.removeAll { $0 == track.id }
    }

    func removePrepared(at index: Int) {
        guard preparedIDs.indices.contains(index) else { return }
        preparedIDs.remove(at: index)
    }

    func movePrepared(from source: Int, to destination: Int) {
        guard preparedIDs.indices.contains(source) else { return }
        let order = PlayOrder.moved(Array(preparedIDs.indices), from: source, to: min(max(0, destination), preparedIDs.count - 1))
        preparedIDs = order.map { preparedIDs[$0] }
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
        return BrowserDrag.tracks(tracks.map(\.id))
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

    func dropped(_ providers: [NSItemProvider], row: (@MainActor (Int, Int) -> Void)? = nil, then: @escaping @MainActor ([LibraryTrack]) -> Void) {
        BrowserDrag.read(providers) { [weak self] texts in
            guard let model = self?.model else { return }
            var tracks: [LibraryTrack] = []
            for text in texts {
                if text.hasPrefix("deck:") {
                    let parts = text.dropFirst(5).split(separator: ":")
                    if parts.count == 2, let deck = Int(parts[0]), let index = Int(parts[1]) { row?(deck, index) }
                } else if let paths = BrowserDrag.paths(text) {
                    tracks += paths.compactMap { model.browserLibrary.catalog.byPath[$0] ?? model.booth.playedTracks[$0] }
                }
            }
            if !tracks.isEmpty { then(tracks) }
        }
    }
}

private extension BrowserCatalog.Source {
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
    /// The track whose note is being typed, and what is typed.
    @State private var noteTrack: LibraryTrack?
    @State private var noteText = ""
    private var showArtist: Bool { tableWidth >= 430 }
    private var showAlbum: Bool { !narrow && tableWidth >= 620 }
    private var showNote: Bool { !narrow && tableWidth >= 760 }
    private var showState: Bool { tableWidth >= 380 }
    private var showLength: Bool { tableWidth >= 330 }
    private var showKey: Bool { tableWidth >= 620 }
    private var showTempo: Bool { tableWidth >= 290 }
    private let noteWidth: CGFloat = 112, keyWidth: CGFloat = 58

    /// The style of the list, resolved when the skin was loaded: nothing is computed per row.
    private var listLook: BoothLibraryLook { skin.libraryLook }
    private var titleInk: Color { skin.colour(listLook.text ?? .token("@text"), deck: nil) }
    private var secondaryInk: Color { skin.colour(listLook.secondaryText ?? .token("@dim"), deck: nil) }
    /// Today's BPM column is not dim: absent `secondary_text` keeps the skin's text colour there.
    private var numberInk: Color {
        listLook.secondaryText.map { skin.colour($0, deck: nil) } ?? skin.text
    }
    private func selectionInk(_ selected: Bool) -> Color? {
        guard selected, let paint = listLook.selectionText else { return nil }
        return skin.colour(paint, deck: nil)
    }
    /// One background shape per row: the selection, the pointer, the alternate rows and the fill.
    private func rowBackground(_ selected: Bool, pointed: Bool, offset: Int) -> AnyShapeStyle? {
        if selected {
            if let fill = listLook.selectionFill { return skin.style(fill, deck: nil) }
            return AnyShapeStyle(skin.accent.opacity(0.2))
        }
        if pointed { return AnyShapeStyle(skin.text.opacity(0.07)) }
        if offset % 2 == 1, let paint = listLook.rowAlternate {
            return AnyShapeStyle(skin.colour(paint, deck: nil))
        }
        if let paint = listLook.rowFill { return AnyShapeStyle(skin.colour(paint, deck: nil)) }
        return nil
    }
    @ViewBuilder
    private func separator(_ offset: Int) -> some View {
        if listLook.separator == .line, offset >= 0 {
            Rectangle().fill(skin.colour(listLook.separatorColor, deck: nil)).frame(height: 1)
                .allowsHitTesting(false)
        }
    }
    @FocusState private var typing: Bool

    var body: some View {
        let rows = library.rows(booth)
        let _ = decksNow
        HStack(spacing: 6 * k) {
            sources
            if !library.prepared, library.source != .all, library.source != .played { groups }
            VStack(spacing: 4 * k) {
                bar(rows)
                if library.source == .played { eveningBar(booth) }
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
                Pad(label: L("Prepared"), symbol: "tray.full", tint: skin.accent, lit: library.prepared, role: .navigation, height: 30, fontSize: 12) { library.prepared.toggle() }
                    .hint(L("Prepared"), L("The tracks made ready before the evening, in the order you want them. Drop tracks here to add them; the list is kept for the next launch."))
                    .onDrop(of: [.text], isTargeted: nil) { providers in
                        library.dropped(providers) { tracks in library.addPrepared(tracks) }
                        return true
                    }
                ForEach(BrowserCatalog.Source.allCases, id: \.self) { source in
                    Pad(label: source.title, symbol: source.symbol, tint: skin.accent, lit: !library.prepared && library.source == source, role: .navigation, height: 30, fontSize: 12) {
                        library.prepared = false
                        library.source = source
                    }
                }
            }
            .padding(1)
        }
        .frame(width: (narrow ? 112 : 150) * k)
        .hint(L("Where to look"), L("The whole collection, or one album, one artist, one genre or one playlist at a time. “Already played” lists what the decks have played since the app was opened."))
    }

    private var groups: some View {
        let all = library.groups
        let words = BrowserCatalog.plain(groupSearch)
        let shown = words.isEmpty ? all : all.filter { BrowserCatalog.plain($0.name + " " + $0.detail).contains(words) }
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
            Text(rows.count >= BrowserCatalog.rowLimit ? L("the first %@ tracks", "\(BrowserCatalog.rowLimit)") : counted(rows.count, "track", "tracks")).font(.system(size: 11 * k, design: skin.design)).foregroundStyle(skin.dim).fixedSize()
            Spacer(minLength: 0)
            filterMenu(booth)
            if let analysis = booth.analysis {
                ProgressView(value: Double(analysis.done), total: Double(max(1, analysis.total))).tint(skin.accent).frame(width: 90 * k)
                Text("\(analysis.done) / \(analysis.total)").font(.system(size: 11 * k, design: .monospaced)).foregroundStyle(skin.dim).fixedSize()
                Pad(label: L("Stop"), tint: skin.text, width: 70, height: 28) { booth.stopAnalysis() }
            } else if tableWidth < 620 {
                // Too narrow for three buttons beside the search: they go into a menu.
                Menu {
                    Button(L("Find tempos and keys")) { booth.analyse(rows) }
                    if library.picked != nil || library.source == .played || !library.search.isEmpty {
                        ForEach(booth.decks, id: \.number) { deck in Button(L("All to %@", deck.letter)) { deck.add(rows) } }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15 * k, weight: .semibold)).foregroundStyle(skin.text) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 34 * k, height: 28 * k)
                .disabled(rows.isEmpty)
            } else {
                Pad(label: L("Find tempos and keys"), symbol: "metronome", tint: skin.accent, width: 190, height: 28) { booth.analyse(rows) }
                    .disabled(rows.isEmpty)
                    .hint(L("Find tempos and keys"), L("Reads the tracks listed here, 500 at most, to find their tempo and key ahead of time: the BPM and Key columns fill in, and the table can be sorted by them."),
                          how: L("It works in the background and can be stopped. Without it, a tempo and a key are found when the track is put on a deck."))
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

    /// The filter of the table: the tempo of a deck, compatible keys, or both as “Goes well next”.
    private func filterMenu(_ booth: Booth) -> some View {
        Menu {
            ForEach(booth.decks, id: \.number) { deck in
                Button(L("Within 6 % of deck %@", deck.letter)) { library.nearDeck = library.nearDeck == deck.number ? nil : deck.number }
            }
            Divider()
            Button(L("Compatible key")) { library.compatibleKeys.toggle() }
            Button(library.goesWellNext ? L("Stop going well next") : L("Goes well next")) {
                if library.goesWellNext {
                    library.nearDeck = nil; library.compatibleKeys = false
                } else {
                    library.compatibleKeys = true
                    library.nearDeck = booth.outgoing?.number ?? 0
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle").font(.system(size: 12 * k, weight: .semibold))
                Text(filterLabel(booth)).font(.system(size: 11 * k, weight: .semibold, design: skin.design)).lineLimit(1)
            }
            .foregroundStyle(library.nearDeck != nil || library.compatibleKeys ? skin.accent : skin.text)
            .padding(.horizontal, 7).frame(height: 28 * k)
            .background(skin.well, in: RoundedRectangle(cornerRadius: 6 * k, style: .continuous))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .focusEffectDisabled()
        .hint(L("Goes well next"), L("Keeps the tracks within 6 % of the tempo of a deck and in keys that mix with the one the room hears. Both together are “Goes well next”: compatible keys first, then the closest tempo. Tracks already played are dimmed."),
              how: L("The tempo and the key of a track are found when it reaches a deck, or with “Find tempos and keys”."))
    }

    private func filterLabel(_ booth: Booth) -> String {
        if library.goesWellNext { return L("Goes well next") }
        if let number = library.nearDeck, booth.decks.indices.contains(number) { return L("±6 % of %@", booth.decks[number].letter) }
        if library.compatibleKeys { return L("Compatible key") }
        return L("Mix filter")
    }

    // MARK: The evenings of the booth

    /// The evening chosen in “Already played”, its date, and what can be done with it.
    private func eveningBar(_ booth: Booth) -> some View {
        let evening = booth.history.evening(library.sessionID)
        return HStack(spacing: 6 * k) {
            if let evening {
                Picker("", selection: Binding(get: { library.sessionID ?? booth.history.sessions.last?.id },
                                             set: { library.sessionID = $0 })) {
                    ForEach(booth.history.sessions.reversed()) { session in
                        Text(eveningName(session)).tag(Optional(session.id))
                    }
                }
                .labelsHidden()
                .frame(width: 190 * k)
                .hint(L("Evening"), L("What the room heard, evening after evening. An evening ends after more than two hours of silence; the last sixty are kept."))
                Spacer(minLength: 0)
                Pad(label: L("Save as a playlist"), symbol: "music.note.list", tint: skin.accent, height: 28, fontSize: 11) { saveEvening(evening, booth) }
                    .hint(L("Save as a playlist"), L("Makes a playlist of the tracks of this evening, in the order they were played. Only tracks of the collection go into it."))
                Pad(label: L("Export the track list…"), symbol: "square.and.arrow.up", tint: skin.accent, height: 28, fontSize: 11) { exportEvening(evening) }
                    .hint(L("Export the track list…"), L("Writes a text file of the evening, one line per track, and a cue sheet when the evening was recorded."))
            } else {
                Text(L("Nothing has been played yet.")).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.dim)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 30 * k)
    }

    private func eveningName(_ session: BoothSession) -> String {
        session.start.formatted(date: .abbreviated, time: .shortened)
    }

    private func saveEvening(_ evening: BoothSession, _ booth: Booth) {
        let tracks = evening.plays.compactMap { model.browserLibrary.catalog.byPath[$0.path] ?? booth.playedTracks[$0.path] }
        guard !tracks.isEmpty else { model.message = L("Only tracks of the collection go into a playlist."); return }
        model.playlists.create(with: tracks, named: L("Evening %@", eveningName(evening)))
    }

    private func exportEvening(_ evening: BoothSession) {
        let panel = NSSavePanel()
        let stamp = evening.start.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        panel.nameFieldStringValue = "Track list \(stamp).txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try BoothExport.text(evening).write(to: url, atomically: true, encoding: .utf8)
            let cue = BoothExport.cue(evening)
            if !cue.isEmpty { try cue.write(to: url.deletingPathExtension().appendingPathExtension("cue"), atomically: true, encoding: .utf8) }
        } catch {
            model.message = L("The track list cannot be written: %@", error.localizedDescription)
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
        .foregroundStyle(skin.libraryLook.headerText.map { skin.colour($0, deck: nil) }
                         ?? (library.sort == column ? skin.accent : skin.dim))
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
            if showNote {
                Text(L("Note")).font(.system(size: 11 * k, weight: .bold, design: skin.design))
                    .foregroundStyle(skin.libraryLook.headerText.map { skin.colour($0, deck: nil) } ?? skin.dim)
                    .frame(width: noteWidth * k, alignment: .leading)
                    .hint(L("Note"), L("A word about the track, and its colour, set by right-clicking it. They stay in the booth and are never written in the music."))
            }
            if showTempo { heading("BPM", .tempo, width: tempoWidth, trailing: true) }
            if showKey { heading(L("Key"), .key, width: keyWidth) }
            if showLength { heading(L("Length"), .length, width: lengthWidth, trailing: true) }
            Color.clear.frame(width: ((showState ? stateWidth + 8 : 0) + sendWidth) * k, height: 1)
        }
        .padding(.horizontal, 6 * k)
        .background {
            if let paint = skin.libraryLook.headerFill {
                RoundedRectangle(cornerRadius: skin.libraryLook.rowCorner, style: .continuous)
                    .fill(skin.colour(paint, deck: nil))
            }
        }
        .hint(L("Sorting"), L("Click the name of a column to sort the table by it; again for the other way round; a third time to come back to the order of the collection."))
    }

    private func table(_ rows: [LibraryTrack]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { offset, track in row(track, at: offset) }
                }
                .padding(3)
            }
            .onChange(of: library.chosen) { _, new in if let new { proxy.scrollTo(new) } }
        }
        .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
        .overlay {
            if rows.isEmpty {
                Text(library.prepared ? L("Drop tracks here to get them ready for the evening.")
                     : store.tracks.isEmpty ? L("The collection is empty: add a music folder first.")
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
        if booth.played.contains(track.path) || booth.historyPlayed.contains(track.path) { return (L("played"), skin.dim) }
        return nil
    }

    private func row(_ track: LibraryTrack, at offset: Int) -> some View {
        let on = library.chosen == track.id
        let pointed = hovered == track.id
        // A format ffmpeg decodes is played when ffmpeg is there; without it the row is greyed and says why.
        let playable = !OpenedFiles.isPiped(track.url) || PlayQueue.canDecode(track.url)
        let already = booth.played.contains(track.path) || booth.historyPlayed.contains(track.path)
        return HStack(spacing: 8 * k) {
            CoverThumbnail(image: store.image(track.coverHash.isEmpty ? track.folderCoverHash : track.coverHash), side: 26 * k)
            Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 13 * k, weight: .semibold, design: skin.design)).foregroundStyle(selectionInk(on) ?? titleInk).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if showArtist { Text(track.artist).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(selectionInk(on) ?? secondaryInk).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            if showAlbum { Text(track.album).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(selectionInk(on) ?? secondaryInk).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            if showNote { noteCell(track) }
            if showTempo { Group {
                if let grid = BeatCache.grid(for: BeatCache.key(track)) { Text(String(format: "%.0f", grid.bpm)).foregroundStyle(selectionInk(on) ?? numberInk) } else { Text("—").foregroundStyle(selectionInk(on) ?? secondaryInk) }
            }
            .font(.system(size: 12 * k, weight: .semibold, design: .monospaced)).frame(width: tempoWidth * k, alignment: .trailing) }
            if showKey { keyCell(track) }
            if showLength { Text(Player.clock(Double(track.duration) / 1000)).font(.system(size: 12 * k, design: .monospaced)).foregroundStyle(selectionInk(on) ?? secondaryInk).frame(width: lengthWidth * k, alignment: .trailing) }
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
            .disabled(!playable)
        }
        .padding(.horizontal, 6 * k)
        .frame(height: 34 * k * listLook.rowHeight)
        .opacity(playable ? (library.goesWellNext && already ? 0.5 : 1) : 0.5)
        .help(playable ? track.path : L("This track needs an ffmpeg build that can decode its format."))
        .background {
            if let fill = rowBackground(on || library.marked.contains(track.id), pointed: pointed, offset: offset) {
                RoundedRectangle(cornerRadius: listLook.rowCorner, style: .continuous).fill(fill)
            }
        }
        .overlay(alignment: .bottom) { separator(offset) }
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
            Divider()
            Button(L("Note…")) { noteText = BeatCache.file(for: track)?.note ?? ""; noteTrack = track }
            Menu(L("Colour")) {
                Button(L("None")) { setColour(track, 0) }
                ForEach(1...6, id: \.self) { value in Button(colourName(value)) { setColour(track, value) } }
            }
            Divider()
            if library.prepared {
                let place = library.preparedIDs.firstIndex(of: track.id) ?? offset
                Button(L("Move up")) { library.movePrepared(from: place, to: place - 1) }.disabled(place == 0)
                Button(L("Move down")) { library.movePrepared(from: place, to: place + 1) }.disabled(place + 1 >= library.preparedIDs.count)
                Button(L("Remove from Prepared")) { library.removePrepared(at: place) }
            } else {
                Button(L("Add to Prepared")) { library.addPrepared([track]) }
            }
        }
        .popover(isPresented: Binding(get: { noteTrack?.id == track.id }, set: { if !$0 { noteTrack = nil } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Note")).font(.headline)
                TextField("", text: $noteText, prompt: Text(L("A word about this track")))
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: noteText) { _, now in if now.count > 80 { noteText = String(now.prefix(80)) } }
                    .onSubmit { saveNote(track) }
                HStack {
                    Text("\(noteText.count) / 80").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Cancel")) { noteTrack = nil }.buttonStyle(.plain)
                    Button(L("Done")) { saveNote(track) }.buttonStyle(.plain)
                }
            }
            .padding(12)
            .frame(width: 300)
            .focusEffectDisabled()
        }
        .id(track.id)
    }

    /// The key, full when it mixes with the key of the room and outlined when it does not.
    private func keyCell(_ track: LibraryTrack) -> some View {
        let key = BeatCache.file(for: track)?.key?.key
        let compatible = booth.compatible(track)
        return Group {
            if let key {
                Text(booth.keyText(key))
                    .font(.system(size: 11 * k, weight: .bold, design: .monospaced))
                    .foregroundStyle(compatible == true ? skin.screen : skin.text)
                    .padding(.horizontal, 5 * k).padding(.vertical, 1 * k)
                    .background {
                        if compatible == true { Capsule().fill(skin.accent) }
                        else { Capsule().strokeBorder(skin.dim.opacity(0.6), lineWidth: 1) }
                    }
            } else {
                Text("—").font(.system(size: 11 * k, design: .monospaced)).foregroundStyle(skin.dim)
            }
        }
        .frame(width: keyWidth * k)
        .hint(L("Key"), L("The key of the track. Full, it mixes with the key of the deck the room hears; outlined, it does not. Click the name of the column to sort by it."))
    }

    /// A track's colour, as a dot, and the note beside it; a narrow column of its own.
    private func noteCell(_ track: LibraryTrack) -> some View {
        let sheet = BeatCache.file(for: track)
        return HStack(spacing: 4 * k) {
            if let colour = sheet?.colour, (1...6).contains(colour) {
                Circle().fill(Platter.trackColours[colour - 1]).frame(width: 8 * k, height: 8 * k)
            }
            Text(sheet?.note ?? "").font(.system(size: 11 * k, design: skin.design)).foregroundStyle(secondaryInk).lineLimit(1)
        }
        .frame(width: noteWidth * k, alignment: .leading)
    }

    private func colourName(_ value: Int) -> String {
        switch value {
        case 1: return L("Red")
        case 2: return L("Orange")
        case 3: return L("Yellow")
        case 4: return L("Green")
        case 5: return L("Blue")
        default: return L("Violet")
        }
    }

    private func setColour(_ track: LibraryTrack, _ colour: Int) {
        BeatCache.update(track) { $0.colour = colour }
        library.edited()
    }

    private func saveNote(_ track: LibraryTrack) {
        let text = noteText
        BeatCache.update(track) { $0.note = text }
        noteTrack = nil
        library.edited()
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
            Pad(symbol: deck.number == 0 ? "chevron.right" : "chevron.left", tint: tint, role: .navigation, width: 30, height: 30) { booth.listShown[deck.number] = true }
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
                Text(L("Up next on %@", deck.letter)).font(.system(size: 13 * k, weight: .heavy, design: skin.design))
                    .foregroundStyle(skin.libraryLook.headerText.map { skin.colour($0, deck: nil) } ?? tint).lineLimit(1)
                Spacer(minLength: 0)
                Pad(symbol: "arrow.right.to.line", tint: tint, lit: deck.continues, role: .toggle, width: 30, height: 28) { deck.continues.toggle() }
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
                Pad(symbol: deck.number == 0 ? "chevron.left" : "chevron.right", tint: skin.text, role: .navigation, width: 30, height: 28) { booth.listShown[deck.number] = false }
                    .hint(L("Fold the list"), L("Folds this list away to leave its room to the music."))
            }
            .background {
                if let paint = skin.libraryLook.headerFill {
                    RoundedRectangle(cornerRadius: skin.libraryLook.rowCorner, style: .continuous)
                        .fill(skin.colour(paint, deck: nil))
                }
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
        let look = skin.libraryLook
        // Today's queue draws the current title in the deck's tint and the rest of the row dim;
        // `selection_text` replaces both, and its absence keeps today's drawing.
        let selectedTitleInk = current ? look.selectionText.map { skin.colour($0, deck: nil) } ?? tint : nil
        let selectedSecondaryInk = current ? look.selectionText.map { skin.colour($0, deck: nil) } : nil
        let titleInk = selectedTitleInk ?? skin.colour(look.text ?? .token("@text"), deck: nil)
        let secondaryInk = selectedSecondaryInk ?? skin.colour(look.secondaryText ?? .token("@dim"), deck: nil)
        let background: AnyShapeStyle? = {
            if current {
                if let fill = look.selectionFill { return skin.style(fill, deck: nil) }
                return AnyShapeStyle(tint.opacity(0.16))
            }
            if hovered == offset { return AnyShapeStyle(skin.text.opacity(0.07)) }
            if offset % 2 == 1, let paint = look.rowAlternate {
                return AnyShapeStyle(skin.colour(paint, deck: nil))
            }
            if let paint = look.rowFill { return AnyShapeStyle(skin.colour(paint, deck: nil)) }
            return nil
        }()
        return HStack(spacing: 6 * k) {
            Group {
                if current { Image(systemName: deck.playing ? "speaker.wave.2.fill" : "record.circle").foregroundStyle(selectedSecondaryInk ?? tint) } else { Text("\(offset + 1)").foregroundStyle(secondaryInk) }
            }
            .font(.system(size: 11 * k, weight: .semibold, design: .monospaced)).frame(width: 22 * k)
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 12 * k, weight: current ? .bold : .medium, design: skin.design))
                    .foregroundStyle(titleInk).lineLimit(1)
                Text(track.artist).font(.system(size: 11 * k, design: skin.design)).foregroundStyle(secondaryInk).lineLimit(1)
            }
            Spacer(minLength: 2)
            if hovered == offset {
                Button { deck.remove(at: offset) } label: { Image(systemName: "xmark").font(.system(size: 10 * k, weight: .black)).frame(width: 28 * k, height: 28 * k).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(secondaryInk).accessibilityLabel(L("Remove from the list"))
            } else if let grid = BeatCache.grid(for: BeatCache.key(track)) {
                Text(String(format: "%.0f", grid.bpm)).font(.system(size: 11 * k, weight: .semibold, design: .monospaced)).foregroundStyle(secondaryInk)
            }
        }
        .padding(.horizontal, 5 * k)
        .frame(height: 34 * k * look.rowHeight)
        .background {
            if let background {
                RoundedRectangle(cornerRadius: look.rowCorner, style: .continuous).fill(background)
            }
        }
        .overlay(alignment: .top) { if over == offset, carried != offset { Capsule().fill(tint).frame(height: 2).offset(y: -1) } }
        .overlay(alignment: .bottom) {
            if look.separator == .line {
                Rectangle().fill(skin.colour(look.separatorColor, deck: nil)).frame(height: 1)
                    .allowsHitTesting(false)
            }
        }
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
