import SwiftUI
import AppKit
import TuneMenderCore

/// A collection: a name and the places that hold its music. By default there is one, « Ma musique ».
struct LibraryInfo: Codable, Identifiable, Equatable {
    /// A folder of a library made before places existed, waiting for its volume to be converted.
    struct Pending: Codable, Equatable {
        var library: UUID
        var folder: String
    }

    var id = UUID()
    var name: String
    var sources: [UUID] = []
    var pending: [Pending] = []

    init(id: UUID = UUID(), name: String, sources: [UUID] = [], pending: [Pending] = []) {
        self.id = id; self.name = name; self.sources = sources; self.pending = pending
    }

    enum CodingKeys: String, CodingKey { case id, name, sources, pending, folders }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        sources = try values.decodeIfPresent([UUID].self, forKey: .sources) ?? []
        pending = try values.decodeIfPresent([Pending].self, forKey: .pending) ?? []
        // Written by the version that knew folders only.
        let folders = try values.decodeIfPresent([String].self, forKey: .folders) ?? []
        pending += folders.map { Pending(library: id, folder: $0) }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(sources, forKey: .sources)
        try values.encode(pending, forKey: .pending)
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, toCheck, compilations, notOnCard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return L("All")
        case .toCheck: return L("To check")
        case .compilations: return L("Compilations")
        case .notOnCard: return L("Not on the drive")
        }
    }
}

/// The decade opened in the "Years" view; `noYear` is the entry without a year.
enum LibraryYearFilter: Equatable, Identifiable {
    case decade(Int)
    case noYear

    var id: String { self.decadeValue.map { String($0) } ?? "none" }

    var decadeValue: Int? {
        if case .decade(let value) = self { return value }
        return nil
    }

    init(_ decade: Int?) {
        if let decade { self = .decade(decade) } else { self = .noYear }
    }
}

/// How the collection is browsed.
enum LibraryMode: String, CaseIterable, Identifiable {
    case albums, artists, genres, years, folders, composers
    var id: String { rawValue }
    var label: String {
        switch self {
        case .albums: return L("Albums")
        case .artists: return L("Artists")
        case .genres: return L("Genres")
        case .years: return L("Years")
        case .folders: return L("Folders")
        case .composers: return L("Composers")
        }
    }
    var icon: String {
        switch self {
        case .albums: return "square.grid.2x2"
        case .artists: return "person.2"
        case .genres: return "guitars"
        case .years: return "calendar"
        case .folders: return "folder"
        case .composers: return "music.quarternote.3"
        }
    }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case name, artist, year, size, recent, genre
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: return L("Album name")
        case .artist: return L("Artist")
        case .year: return L("Year, newest first")
        case .size: return L("Size, largest first")
        case .recent: return L("Recently added")
        case .genre: return L("Genre")
        }
    }
    var icon: String {
        switch self {
        case .name: return "textformat"
        case .artist: return "person"
        case .year: return "calendar"
        case .size: return "internaldrive"
        case .recent: return "clock"
        case .genre: return "guitars"
        }
    }
}

/// The libraries, the one on screen, and what the user selected in it. Reads the libraries, never writes in them.
@MainActor
final class LibraryStore: ObservableObject {
    weak var model: AppModel?

    @Published var libraries: [LibraryInfo] = [] { didSet { saveLibraries() } }
    /// The library on screen; nil shows the card.
    @Published var activeID: UUID? { didSet { if activeID != oldValue { activeChanged() } } }
    @Published private(set) var tracks: [LibraryTrack] = []
    @Published private(set) var albums: [LibraryAlbum] = [] { didSet { memo.removeAll() } }
    /// Lists and counts worked out from the albums, kept until what they come from changes: a page is
    /// drawn again far more often than its albums change.
    private var memo: [String: Any] = [:]
    private func remembered<T>(_ key: String, _ make: () -> T) -> T {
        if let known = memo[key] as? T { return known }
        if memo.count > 60 { memo.removeAll() }
        let value = make()
        memo[key] = value
        return value
    }
    /// Where each location is, asked of the disk once per change of volumes or locations, never while drawing.
    private var rootCache: [UUID: URL?] = [:]
    @Published private(set) var overrides = LibraryOverrides()
    /// Album whose page is open.
    @Published var openAlbum: String?
    @Published var selecting = false { didSet { if !selecting { selected = [] } } }
    @Published var selected: Set<String> = []
    @Published var filter = LibraryFilter.all
    @Published var search = ""
    @Published var sort = LibrarySort(rawValue: UserDefaults.standard.string(forKey: "librarySort") ?? "") ?? .artist {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "librarySort") }
    }
    /// Albums being dragged towards the card.
    var dragging: [String] = [] { didSet { draggingSince = Date() } }
    /// When the drag began: one given up long ago is not a drop to act on.
    private(set) var draggingSince = Date.distantPast

    @Published var mode = LibraryMode(rawValue: UserDefaults.standard.string(forKey: "libraryMode") ?? "") ?? .albums {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "libraryMode") }
    }
    @Published private(set) var artists: [LibraryArtist] = []
    /// The decades of the collection, the most recent first, then those without a year.
    @Published private(set) var decades: [LibraryDecade] = []
    /// The folders of each place of the collection.
    @Published private(set) var folderTrees: [LibraryFolders.Tree] = []
    /// Composers with at least one album, by name.
    @Published private(set) var composers: [LibraryComposer] = []
    private(set) var searchIndex = LibrarySearchIndex()
    /// Artist whose page is open.
    @Published var openArtist: String?
    /// Only the albums of this family of genres, and of this precise genre.
    @Published var genreFilter: String? { didSet { if genreFilter != oldValue { detailFilter = nil } } }
    @Published var detailFilter: String?
    /// Decade whose page is open, in the "Years" view.
    @Published var decadeFilter: LibraryYearFilter?
    /// Folder whose page is open, in the "Folders" view.
    @Published var folderFilter: String?
    /// Composer whose page is open, in the "Composers" view.
    @Published var composerFilter: String?
    /// Genres chosen by hand, by album.
    @Published private(set) var manualGenres = (UserDefaults.standard.dictionary(forKey: "libraryGenres") as? [String: String] ?? [:])
        .mapValues { $0.isEmpty ? $0 : Genres.shown($0) }
    /// Files indexed before genres were read: the next refresh reads them again.
    private(set) var needsGenres = false
    /// Album the grid must scroll to and point out for a moment.
    @Published var pointedAlbum: String?

    func album(_ id: String) -> LibraryAlbum? { albums.first { $0.id == id } }

    func setGenre(_ family: String?, for album: LibraryAlbum) {
        manualGenres[album.matchKey] = family
        // Saved by their English name, so that changing the language keeps them.
        UserDefaults.standard.set(manualGenres.mapValues { $0.isEmpty ? $0 : Genres.saved($0) }, forKey: "libraryGenres")
        regroup()
        model?.toast(L("Genre changed"), album.title)
    }

    /// From the player bar: the grid on the album being played; a second click opens its page.
    func showPlaying(_ url: URL) {
        let path = url.path
        guard let home = libraries.first(where: { library in roots(of: library).values.contains { path.hasPrefix($0.path + "/") } }) else { return }
        let wasShown = activeID == home.id
        if !wasShown { activeID = home.id }
        guard let album = albums.first(where: { album in album.tracks.contains { $0.path == path } }) else { return }
        let onGrid = wasShown && openAlbum == nil && openArtist == nil && search.isEmpty && mode == .albums
        if onGrid, pointedAlbum == album.id { pointedAlbum = nil; openAlbum = album.id; return }
        point(album)
    }

    /// The whole grid, on this album, framed for a moment.
    private func point(_ album: LibraryAlbum) {
        openAlbum = nil
        openArtist = nil
        search = ""
        mode = .albums
        filter = .all
        genreFilter = nil
        decadeFilter = nil
        folderFilter = nil
        composerFilter = nil
        sourceFilter = nil
        pointedAlbum = album.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self?.pointedAlbum == album.id { self?.pointedAlbum = nil }
        }
    }

    private var images: [String: CGImage] = [:]

    static let defaultName = L("My music")

    /// The places that hold music, all collections together.
    @Published private(set) var sources: [MusicSource] = [] { didSet { saveSources(); rootCache.removeAll(); memo.removeAll() } }
    @Published private(set) var volumes: [MountedVolume] = MountedVolume.current() { didSet { rootCache.removeAll(); memo.removeAll() } }
    /// One collection for everything (the default), or one per place.
    @Published private(set) var unified = UserDefaults.standard.object(forKey: "collectionUnified") as? Bool ?? true
    /// Only the albums of this place, when there are several.
    @Published var sourceFilter: UUID?
    /// Corrections by hand, as saved: paths start at the place, not at today's mount point.
    private var packedOverrides = LibraryOverrides()

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "libraries"), let saved = try? JSONDecoder().decode([LibraryInfo].self, from: data) { libraries = saved }
        if let data = defaults.data(forKey: "musicSources"), let saved = try? JSONDecoder().decode([MusicSource].self, from: data) { sources = saved }
        if let data = defaults.data(forKey: "libraryOverridesV2"), let saved = try? JSONDecoder().decode(LibraryOverrides.self, from: data) { packedOverrides = saved }
        convertOldLibraries()
        if unified { gather() }
    }

    private func saveLibraries() {
        if let data = try? JSONEncoder().encode(libraries) { UserDefaults.standard.set(data, forKey: "libraries") }
    }

    private func saveSources() {
        if let data = try? JSONEncoder().encode(sources) { UserDefaults.standard.set(data, forKey: "musicSources") }
    }

    var active: LibraryInfo? { libraries.first { $0.id == activeID } }

    // MARK: Places

    /// Where a place is right now, or nil if its medium is away.
    func root(_ source: MusicSource) -> URL? {
        if let known = rootCache[source.id] { return known }
        let url = source.root(in: volumes)
        rootCache.updateValue(url, forKey: source.id)
        return url
    }

    func sources(of library: LibraryInfo) -> [MusicSource] { library.sources.compactMap { id in sources.first { $0.id == id } } }

    /// The places of a collection that are there, with their roots.
    func roots(of library: LibraryInfo) -> [UUID: URL] {
        var roots: [UUID: URL] = [:]
        for source in sources(of: library) { if let url = root(source) { roots[source.id] = url } }
        return roots
    }

    /// The location, of any collection, that is this folder, holds it or lies inside it.
    func location(overlapping folder: URL, except: UUID? = nil) -> MusicSource? {
        // Asked of the disk each time: this guards the collection against being opened as a drive, and a
        // folder may have come back since the roots were last looked up.
        sources.first { source in source.id != except && (source.root(in: volumes).map { MusicSource.overlap($0, folder) } ?? false) }
    }

    private var allRoots: [UUID: URL] {
        var roots: [UUID: URL] = [:]
        for source in sources { if let url = root(source) { roots[source.id] = url } }
        return roots
    }

    /// A collection is shown while at least one of its places is there.
    func isConnected(_ library: LibraryInfo) -> Bool { !roots(of: library).isEmpty }

    /// Collections with a place that is there. The others are not shown; their index and settings are kept
    /// and they come back as soon as a medium is mounted.
    var connected: [LibraryInfo] { libraries.filter(isConnected) }
    var disconnected: [LibraryInfo] { libraries.filter { !isConnected($0) } }
    /// Places whose medium is away, and folders of old libraries still waiting for theirs.
    var absentSources: [MusicSource] { sources.filter { root($0) == nil } }
    var waitingFolders: [String] { libraries.flatMap { $0.pending.map(\.folder) } }

    /// Asks macOS to mount the share of a place again; it asks for the password itself if it needs one.
    func connect(_ source: MusicSource) {
        guard let address = source.remount, let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Libraries of the previous version become places as soon as their volume is there: the medium of a
    /// folder cannot be known before. Their index is converted without reading any file again.
    private func convertOldLibraries() {
        var converted = false
        for index in libraries.indices {
            for pending in libraries[index].pending {
                let folder = URL(fileURLWithPath: pending.folder)
                guard FileManager.default.fileExists(atPath: folder.path), var place = MusicSource.make(folder: folder, volumes: volumes) else { continue }
                if let same = sources.first(where: { $0.media == place.media && $0.subpath == place.subpath }) {
                    place = same
                } else {
                    SourceIndex.save(LibraryIndex.load(pending.library), id: place.id, root: folder)
                    sources.append(place)
                }
                if !libraries[index].sources.contains(place.id) { libraries[index].sources.append(place.id) }
                let key = "libraryOverrides-\(pending.library.uuidString)"
                if let data = UserDefaults.standard.data(forKey: key), let old = try? JSONDecoder().decode(LibraryOverrides.self, from: data) {
                    let packed = PortablePaths.pack(old, roots: [place.id: folder])
                    packedOverrides.merged.formUnion(packed.merged)
                    packedOverrides.split.formUnion(packed.split)
                    packedOverrides.joined += packed.joined.filter { !packedOverrides.joined.contains($0) }
                }
                libraries[index].pending.removeAll { $0 == pending }
                converted = true
                // The old index file is left where it is: a few megabytes, and a way back if anything went wrong.
            }
        }
        if converted { savePackedOverrides() }
    }

    private func savePackedOverrides() {
        if let data = try? JSONEncoder().encode(packedOverrides) { UserDefaults.standard.set(data, forKey: "libraryOverridesV2") }
    }

    /// One collection holding every place.
    private func gather() {
        guard libraries.count > 1 || (libraries.count == 1 && !UserDefaults.standard.bool(forKey: "collectionNamed")) else { return }
        UserDefaults.standard.set(true, forKey: "collectionNamed")
        var all = LibraryInfo(id: libraries[0].id, name: LibraryStore.defaultName)
        for library in libraries {
            all.sources += library.sources.filter { !all.sources.contains($0) }
            all.pending += library.pending
        }
        let shown = activeID != nil
        libraries = [all]
        if shown { loadedID = nil; activeID = all.id; activeChanged() }
    }

    /// Switches between one collection for everything and one per place. No file is read again.
    func setUnified(_ value: Bool) {
        guard value != unified else { return }
        unified = value
        UserDefaults.standard.set(value, forKey: "collectionUnified")
        let shown = activeID != nil
        activeID = nil
        loadedID = nil
        if value {
            gather()
        } else {
            let pending = libraries.flatMap(\.pending)
            var split = sources.map { LibraryInfo(name: $0.label, sources: [$0.id]) }
            if !pending.isEmpty { split.append(LibraryInfo(name: L("Waiting"), pending: pending)) }
            libraries = split
        }
        if shown { activeID = connected.first?.id }
    }

    /// A volume came or went.
    func volumesChanged() {
        volumes = MountedVolume.current()
        convertOldLibraries()
        if unified { gather() }
        guard let shown = active else { return }
        if !isConnected(shown) {
            if let model, model.player.libraryAlbumID != nil { model.player.stop() }
            stopCoverSearch()
            activeID = nil
            loadedID = nil
            model?.toast(L("“%@” disconnected", "\(shown.name)"), L("It will come back as it was when its medium is there."), kind: .info)
        } else if signature(shown) != loadedSignature {
            let before = albums.count
            reload()
            model?.toast(albums.count >= before ? L("Location connected") : L("Location disconnected"),
                         counted(abs(albums.count - before), "album", "albums") + (albums.count >= before ? L(" more.") : L(" fewer, kept for its return.")), kind: .info)
        }
    }

    func albumCount(_ library: LibraryInfo) -> Int? { library.id == activeID ? albums.count : stats[library.id.uuidString]?.first }

    /// Albums and kilobytes of each collection, as last read.
    @Published private(set) var stats = UserDefaults.standard.dictionary(forKey: "libraryStats") as? [String: [Int]] ?? [:]
    /// The weight of the music of a collection, as last read.
    func bytes(_ library: LibraryInfo) -> Int64? {
        guard let numbers = stats[library.id.uuidString], numbers.count > 1 else { return nil }
        return Int64(numbers[1]) * 1000
    }

    // MARK: Managing libraries

    /// Mounted volumes other than the startup disk: where a music share shows up once connected.
    /// The "Network" view of the open panel lists shares that cannot be picked there.
    var mountedVolumes: [URL] {
        let taken = Set(allRoots.values.map(\.standardizedFileURL.path))
        return volumes.map(\.url).filter { $0.path != "/" && !taken.contains($0.standardizedFileURL.path) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func chooseFolders() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        // Mounted shares are real folders here, unlike in the "Network" view.
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.message = L("Choose the folder or folders of your music.")
        panel.prompt = L("Add")
        return panel.runModal() == .OK ? panel.urls : []
    }

    func chooseNew() { add(chooseFolders()) }

    func addFolders(to id: UUID) { add(chooseFolders(), to: id) }

    /// Adds folders as places: to the given collection, else to the only one, else (separate collections) to a new one.
    func add(_ folders: [URL], to wanted: UUID? = nil, replacing: UUID? = nil) {
        // The read that follows is a job: not while another one runs.
        if let model, model.isBusy { model.message = L("A job is already running: wait for it to finish."); return }
        var isDirectory: ObjCBool = false
        var added: [MusicSource] = []
        for folder in folders where FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) && isDirectory.boolValue {
            guard let place = MusicSource.make(folder: folder, volumes: volumes) else { continue }
            if let same = sources.first(where: { $0.media == place.media && $0.subpath == place.subpath }) {
                // Already known: just show where it is.
                if let home = libraries.first(where: { $0.sources.contains(same.id) }) { activeID = home.id; openAlbum = nil }
                continue
            }
            // The drive at hand is fixed and converted in place: it is not part of the collection.
            if let drive = model?.source, MusicSource.overlap(drive, folder) {
                model?.message = L("“%@” is open as a drive: it cannot also be a location of the collection.", folder.lastPathComponent)
                continue
            }
            // A folder and one of its subfolders would show every track twice.
            if let other = location(overlapping: folder, except: replacing) {
                model?.message = L("“%1$@” and the location “%2$@” contain one another: only one of them can be a location.", folder.lastPathComponent, other.label)
                continue
            }
            sources.append(place)
            added.append(place)
        }
        guard !added.isEmpty else { return }
        let target: UUID
        if let wanted, let index = libraries.firstIndex(where: { $0.id == wanted }) {
            libraries[index].sources += added.map(\.id)
            target = wanted
        } else if unified, !libraries.isEmpty {
            libraries[0].sources += added.map(\.id)
            target = libraries[0].id
        } else {
            let library = LibraryInfo(name: unified ? LibraryStore.defaultName : added[0].label, sources: added.map(\.id))
            UserDefaults.standard.set(true, forKey: "collectionNamed")
            libraries.append(library)
            target = library.id
        }
        loadedID = nil
        if activeID == target { activeChanged() } else { activeID = target }
        refresh()
    }

    /// Forgets a place and its index. Nothing is deleted on its medium.
    func removeSource(_ id: UUID) {
        SourceIndex.remove(id)
        refreshed[id.uuidString] = nil
        UserDefaults.standard.set(refreshed, forKey: "libraryRefreshed")
        for index in libraries.indices { libraries[index].sources.removeAll { $0 == id } }
        sources.removeAll { $0.id == id }
        if sourceFilter == id { sourceFilter = nil }
        for library in libraries where library.sources.isEmpty && library.pending.isEmpty { remove(library.id) }
        if let shown = active { if isConnected(shown) { reload() } else { activeID = nil; loadedID = nil } }
    }

    /// Reads a place from another folder: the new one joins the collection, the old one is forgotten.
    func replaceSource(_ id: UUID, with folder: URL) {
        guard let home = libraries.first(where: { $0.sources.contains(id) }) else { return }
        let before = sources.count
        add([folder], to: home.id, replacing: id)
        if sources.count > before { removeSource(id) }
    }

    /// Asks for the folder that takes the place of this one.
    func chooseReplacement(for source: MusicSource) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.resolvesAliases = true
        panel.directoryURL = root(source)?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/Volumes")
        panel.message = L("Choose the folder that replaces “%@”.", source.label)
        panel.prompt = L("Replace")
        if panel.runModal() == .OK, let folder = panel.url { replaceSource(source.id, with: folder) }
    }

    func rename(_ id: UUID, to name: String) {
        guard let index = libraries.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        libraries[index].name = name.trimmingCharacters(in: .whitespaces)
    }

    /// Forgets the collection, its places and their indexes. Nothing is deleted on the media.
    func remove(_ id: UUID) {
        guard let library = libraries.first(where: { $0.id == id }) else { return }
        if activeID == id { activeID = nil }
        if loadedID == id {
            loadedID = nil
            tracks = []
            regroup(ready: [])
        }
        gridScroll[id] = nil
        for source in library.sources {
            SourceIndex.remove(source)
            sources.removeAll { $0.id == source }
        }
        for pending in library.pending { LibraryIndex.remove(pending.library) }
        libraries.removeAll { $0.id == id }
    }

    // MARK: Showing one

    /// The library whose albums are in memory. Going to the card and back keeps them, with the filter,
    /// the search and the place in the grid.
    private var loadedID: UUID?
    /// First album shown in the grid of each library: not published, scrolling must not redraw anything.
    var gridScroll: [UUID: String] = [:]

    /// Which places of the loaded collection were there, and where, when it was loaded.
    private var loadedSignature = ""

    private func signature(_ library: LibraryInfo) -> String {
        roots(of: library).map { "\($0.key.uuidString)=\($0.value.path)" }.sorted().joined(separator: "\n")
    }

    /// True while the collection is being read from its saved index, behind the window.
    @Published private(set) var loading = false
    private var loadTicket = 0

    /// Reads the first collection behind the window, as the app starts: several megabytes of index and
    /// thousands of tracks to group, which would freeze the window at the first click on the collection.
    func preload() {
        guard loadedID == nil, activeID == nil, let library = libraries.first, isConnected(library) else { return }
        loadedID = library.id
        loadedSignature = signature(library)
        overrides = PortablePaths.unpack(packedOverrides, roots: allRoots)
        let places = roots(of: library).sorted { $0.value.path < $1.value.path }
        let overrides = overrides, manual = manualGenres
        loadTicket += 1
        let ticket = loadTicket
        loading = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let tracks = places.flatMap { SourceIndex.load($0.key, root: $0.value) }
            var list = LibraryGrouper.albums(from: tracks, overrides: overrides)
            Genres.assign(&list, manual: manual)
            await self?.preloaded(library.id, ticket: ticket, tracks: tracks, albums: list, overrides: overrides, manual: manual)
        }
    }

    private func preloaded(_ id: UUID, ticket: Int, tracks: [LibraryTrack], albums: [LibraryAlbum], overrides: LibraryOverrides, manual: [String: String]) {
        // Read again meanwhile, or another collection shown: this reading is of no use.
        guard ticket == loadTicket else { return }
        loading = false
        guard loadedID == id else { return }
        self.tracks = tracks
        // Regrouped by the user meanwhile: grouped again with what holds now.
        regroup(ready: self.overrides == overrides && manualGenres == manual ? albums : nil)
    }

    private func activeChanged() {
        guard let library = active else { return }
        if library.id != loadedID {
            openAlbum = nil
            selecting = false
            search = ""
            filter = .all
            sourceFilter = nil
            reload()
        } else if signature(library) != loadedSignature {
            reload()
        }
    }

    /// Reads the saved indexes of the places that are there. No music file is opened.
    private func reload() {
        guard let library = active else { return }
        // Whatever is being read behind the window is replaced by this reading.
        loadTicket += 1
        loading = false
        loadedID = library.id
        loadedSignature = signature(library)
        overrides = PortablePaths.unpack(packedOverrides, roots: allRoots)
        tracks = roots(of: library).sorted { $0.value.path < $1.value.path }.flatMap { SourceIndex.load($0.key, root: $0.value) }
        regroup()
    }

    // MARK: Covers fetched online

    /// Where the search for missing covers stands, while it runs.
    struct CoverJob {
        var done = 0, total = 0, found = 0
        /// Album being searched, and the last cover that came back.
        var current = ""
        var lastHash = ""
        var lastTitle = ""
    }
    @Published private(set) var coverJob: CoverJob?
    @Published private(set) var onlineCovers: [String: String] = LibraryOnlineCovers.load() { didSet { memo.removeAll() } }
    private var coverTask: Task<Void, Never>?

    /// Albums with a title, no cover of their own and none fetched; `retry` includes those already searched in vain.
    func albumsWithoutCover(retry: Bool = false) -> [LibraryAlbum] {
        remembered("nocover-\(retry)") {
            albums.filter { $0.ownCoverHash.isEmpty && !$0.title.isEmpty && (retry ? (onlineCovers[$0.matchKey] ?? "").isEmpty : onlineCovers[$0.matchKey] == nil) }
        }
    }

    /// Asks before anything leaves the Mac, then searches in the background: the window stays usable.
    func fetchMissingCovers() {
        guard let model, coverJob == nil else { return }
        var missing = albumsWithoutCover()
        let retrying = missing.isEmpty
        if retrying { missing = albumsWithoutCover(retry: true) }
        guard !missing.isEmpty else { model.toast(L("All the albums of this collection have a cover."), "", kind: .info); return }
        let minutes = max(1, missing.count * 2 / 60)
        model.confirmation = Confirmation(
            title: L("Search for missing covers"),
            summary: counted(missing.count, "album without a cover", "albums without a cover")
                + (retrying ? L(" (already searched without success: trying again)") : "") + L(" · about %@ min, in the background.", "\(minutes)"),
            lines: [L("The title and artist of these albums are sent to musicbrainz.org to find the album; the picture comes from coverartarchive.org."),
                    L("The pictures are kept on this Mac. Nothing is written to the collection."),
                    L("Only clear matches are kept; a wrong cover can be removed from the album's “…” menu.")],
            warning: nil, confirmLabel: L("Search"), subjects: missing.map { model.subject($0) }, symbol: "globe") { [weak self] in self?.startCoverSearch(missing) }
    }

    private func startCoverSearch(_ list: [LibraryAlbum]) {
        guard let model else { return }
        let search = model.onlineSearch
        coverJob = CoverJob(total: list.count)
        coverTask = Task { [weak self] in
            var failure: String?
            var misses = 0, skipped = 0
            for album in list {
                // An album being sent goes first: wait until its search is over.
                while self?.model?.urgentSearch == true, !Task.isCancelled {
                    self?.coverJob?.current = L("Paused: sending comes first")
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
                if Task.isCancelled { break }
                let names = LibraryOnlineCovers.query(for: album)
                self?.coverJob?.current = [album.title, names.artist].filter { !$0.isEmpty }.joined(separator: " — ")
                do {
                    let picture = try await search.bestCover(album: names.album, artist: names.artist)
                    let hash = picture.flatMap { data in LibraryOnlineCovers.keep(data) } ?? ""
                    // The full picture is kept too: it goes into the copies sent to the card.
                    if let picture, !hash.isEmpty { SendCompletion.keepPicture(picture) }
                    guard let self, !Task.isCancelled else { break }
                    self.onlineCovers[album.matchKey] = hash
                    if !hash.isEmpty {
                        self.coverJob?.found += 1
                        self.coverJob?.lastHash = hash
                        self.coverJob?.lastTitle = album.title
                    }
                    self.coverJob?.done += 1
                    self.applyOnlineCovers()
                    if self.coverJob.map({ $0.done % 10 == 0 }) == true { LibraryOnlineCovers.save(self.onlineCovers) }
                    misses = 0
                } catch {
                    // One album fails: it stays to be searched and the next one is tried.
                    // Three in a row: the network or the service is down, stop there; what was found is kept.
                    if Task.isCancelled { break }
                    misses += 1
                    skipped += 1
                    self?.coverJob?.done += 1
                    if misses >= 3 { failure = error.localizedDescription; break }
                }
            }
            guard let self else { return }
            LibraryOnlineCovers.save(self.onlineCovers)
            let job = self.coverJob
            self.coverJob = nil
            self.coverTask = nil
            guard let job, let model = self.model else { return }
            if list.count == 1, failure == nil {
                if skipped > 0 { model.toast(L("Service busy"), L("MusicBrainz did not answer for “%@”. Try again in a moment.", "\(list[0].title)"), kind: .info) }
                else if job.found == 0 { model.toast(L("No cover found"), L("“%@”: nothing reliable enough online.", "\(list[0].title)"), kind: .info) }
                else { model.toast(L("Cover found"), L("“%@”", list[0].title)) }
                return
            }
            model.report = ReportSheet(
                title: failure == nil ? L("Covers searched") : L("Search interrupted"),
                message: counted(job.found, "cover found", "covers found") + L(" for ") + counted(job.done, "album searched", "albums searched")
                    + (job.done < job.total ? L(" of %@.", "\(job.total)") : "."),
                lines: (failure.map { [L("Error: %@", "\($0)"), L("Run the search again later: it will resume where it stopped.")] } ?? [])
                    + (failure == nil && skipped > 0 ? [counted(skipped, "album with no answer from the service", "albums with no answer from the service") + L(": run the search again to retry them.")] : []),
                kind: failure == nil ? .success : .warning)
        }
    }

    func stopCoverSearch() { coverTask?.cancel() }

    /// Forgets the cover fetched for an album; the batch search will not ask for it again.
    // MARK: What was found online for the albums sent to the card

    @Published private(set) var completions: [String: AlbumCompletion] = SendCompletion.load()

    /// What is known online for the album; a cover fetched for the grid counts when its full picture was kept.
    func completion(for album: LibraryAlbum) -> AlbumCompletion? {
        var known = completions[album.matchKey]
        if (known?.pictureHash ?? "").isEmpty, let hash = onlineCovers[album.matchKey], SendCompletion.hasPicture(hash) {
            known = known ?? AlbumCompletion()
            known?.pictureHash = hash
        }
        return known
    }

    /// What is worth asking online before sending: nothing if the album was already searched.
    func onlineNeeds(_ album: LibraryAlbum) -> SendCompletion.Needs {
        guard completions[album.matchKey] == nil, !album.title.isEmpty else { return .init() }
        var needs = SendCompletion.needs(album)
        if completion(for: album)?.pictureHash.isEmpty == false { needs.cover = false }
        return needs
    }

    /// Keeps the answer, and shows the cover in the collection too.
    func remember(_ found: AlbumCompletion, for album: LibraryAlbum) {
        completions[album.matchKey] = found
        SendCompletion.save(completions)
        if album.ownCoverHash.isEmpty, let picture = SendCompletion.picture(found.pictureHash), let hash = LibraryOnlineCovers.keep(picture) {
            onlineCovers[album.matchKey] = hash
            LibraryOnlineCovers.save(onlineCovers)
            applyOnlineCovers()
        }
    }

    /// Keeps a cover the user picked among what was found online, as if the search had found it.
    func setOnlineCover(_ data: Data, for album: LibraryAlbum) {
        guard let hash = LibraryOnlineCovers.keep(data), !hash.isEmpty else { model?.message = L("This image cannot be read."); return }
        SendCompletion.keepPicture(data)
        onlineCovers[album.matchKey] = hash
        LibraryOnlineCovers.save(onlineCovers)
        applyOnlineCovers()
        model?.toast(L("Cover saved"), album.title)
    }

    func removeOnlineCover(for album: LibraryAlbum) {
        if completions[album.matchKey] != nil {
            completions[album.matchKey]?.pictureHash = ""
            SendCompletion.save(completions)
        }
        onlineCovers[album.matchKey] = ""
        LibraryOnlineCovers.save(onlineCovers)
        applyOnlineCovers()
        model?.toast(L("Cover removed"), album.title)
    }

    /// Publish the complete set once so collection browsers reindex once per batch of covers.
    private func applyOnlineCovers(to regrouped: [LibraryAlbum]? = nil) {
        var list = regrouped ?? albums
        var changed = false
        for index in list.indices {
            let hash = list[index].ownCoverHash.isEmpty ? (onlineCovers[list[index].matchKey] ?? "") : ""
            if list[index].onlineCoverHash != hash {
                list[index].onlineCoverHash = hash
                changed = true
            }
        }
        if changed || regrouped != nil { albums = list }
    }

    /// The folders of the collection, from the paths its albums already have.
    private func foldersNow() -> [LibraryFolders.Tree] {
        guard let loadedID, let library = libraries.first(where: { $0.id == loadedID }) else { return [] }
        let places = roots(of: library)
        let list = sources(of: library).compactMap { source -> LibraryFolders.Source? in
            guard let root = places[source.id] else { return nil }
            return LibraryFolders.Source(id: source.id.uuidString, name: source.label, path: root.path)
        }
        return LibraryFolders.tree(albums: albums, sources: list)
    }

    /// `ready`: the albums already grouped from these tracks, behind the window.
    private func regroup(ready: [LibraryAlbum]? = nil) {
        var list = ready ?? LibraryGrouper.albums(from: tracks, overrides: overrides)
        if ready == nil { Genres.assign(&list, manual: manualGenres) }
        applyOnlineCovers(to: list)
        artists = LibraryBrowse.artists(from: albums)
        decades = LibraryBrowse.decades(from: albums)
        if let decadeFilter, !decades.contains(where: { $0.decade == decadeFilter.decadeValue }) { self.decadeFilter = nil }
        folderTrees = foldersNow()
        if let folderFilter, LibraryFolders.folder(at: folderFilter, in: folderTrees) == nil { self.folderFilter = nil }
        composers = LibraryBrowse.composers(from: albums)
        if let composerFilter, !composers.contains(where: { $0.id == composerFilter }) { self.composerFilter = nil }
        searchIndex = LibrarySearchIndex(albums: albums, artists: artists)
        needsGenres = tracks.contains { $0.genre == nil }
        // What the sidebar says of this collection, also while another one is shown.
        if let loadedID, !albums.isEmpty {
            stats[loadedID.uuidString] = [albums.count, Int(LibraryTrack.fileBytes(tracks) / 1000)]
            UserDefaults.standard.set(stats, forKey: "libraryStats")
        }
        if let openArtist, !artists.contains(where: { $0.id == openArtist }) { self.openArtist = nil }
        selected = selected.filter { id in albums.contains { $0.id == id } }
        if let openAlbum, !albums.contains(where: { $0.id == openAlbum }) { self.openAlbum = nil }
        showForCapture()
    }

    /// For screen captures while developing: `TUNEMENDER_SHOW=album:Discovery`, `artist:Daft`, `search:daft`
    /// opens that state once the collection is loaded. Does nothing without the variable.
    private var captureShown = false
    private func showForCapture() {
        #if DEBUG
        showForCaptureNow()
        #endif
    }

    private func showForCaptureNow() {
        guard !captureShown, !albums.isEmpty, let wanted = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] else { return }
        captureShown = true
        let parts = wanted.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        switch parts[0] {
        case "album":
            // After the launch has settled: adding the folder given on the command line goes back to the grid.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                openAlbum = albums.first { $0.title.localizedCaseInsensitiveContains(parts[1]) }?.id
            }
        case "artist": openArtist = artists.first { $0.name.localizedCaseInsensitiveContains(parts[1]) }?.id
        case "search": search = parts[1]
        case "genre": mode = .genres; genreFilter = parts[1]
        case "years": mode = .years; decadeFilter = LibraryYearFilter(Int(parts[1]))
        case "folder": mode = .folders; folderFilter = parts[1]
        case "composer": mode = .composers; composerFilter = parts[1]
        case "mode":
            switch parts[1] {
            case "albums": mode = .albums
            case "artists": mode = .artists
            case "genres": mode = .genres
            case "years": mode = .years
            case "folders": mode = .folders
            case "composers": mode = .composers
            default: mode = .genres
            }
        case "places": model?.editedCollection = active?.id
        case "listen":
            // "listen:Discovery": plays that album of the collection, the grid staying shown.
            if let album = albums.first(where: { $0.title.localizedCaseInsensitiveContains(parts[1]) }) {
                model?.player.play(in: album, cover: image(album.coverHash))
            }
        case "send":
            // "send:2": the first two albums are sent, then the others one second later, to see the queue.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self else { return }
                let first = Int(parts[1]) ?? 1
                self.send(self.albums.prefix(first).map(\.id))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self.send(self.albums.dropFirst(first).map(\.id))
            }
        case "sendto", "copyto":
            // "sendto:SD": the first album of the collection goes to that drive, open or not, and a second one to
            // the open drive. "copyto:SD": every album of the open drive is copied to that drive.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, let model = self.model, let place = model.destinations.first(where: { $0.label == parts[1] }) else { return }
                if parts[0] == "copyto" { model.copy(model.albums, to: place); return }
                self.send(self.albums.prefix(1).map(\.id), to: place)
                if let open = model.destinations.first(where: \.isOpen) { self.send(self.albums.dropFirst().prefix(1).map(\.id), to: open) }
            }
        case "point":
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if let self, let album = self.albums.first(where: { $0.title == parts[1] }) { self.point(album) }
            }
        default: break
        }
    }

    /// What a refresh walks: the whole collection, one of its locations, or one folder inside a location.
    enum RefreshScope: Equatable {
        case all
        case place(UUID)
        case folder(URL)
    }

    /// When each location was last walked to its end, in seconds since 1970.
    @Published private(set) var refreshed = UserDefaults.standard.dictionary(forKey: "libraryRefreshed") as? [String: Double] ?? [:]

    /// When the collection was last brought up to date: the oldest of its locations that are there.
    /// Nil while one of them has never been walked to its end.
    func lastRefresh(of library: LibraryInfo) -> Date? {
        let dates = roots(of: library).keys.map { refreshed[$0.uuidString] }
        guard !dates.isEmpty, !dates.contains(where: { $0 == nil }) else { return nil }
        return dates.compactMap { $0 }.min().map { Date(timeIntervalSince1970: $0) }
    }

    /// Asks for a folder inside the collection, and reads it again alone.
    func refreshFolder() {
        guard let model, let library = active else { return }
        let places = roots(of: library)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = places.values.sorted { $0.path < $1.path }.first
        panel.prompt = L("Refresh")
        panel.message = L("Choose a folder of “%@” to read again", "\(library.name)")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        // A location itself: the same as choosing it in the menu, and its date is then known.
        if let whole = places.first(where: { $0.value.standardizedFileURL.path == folder.standardizedFileURL.path }) {
            refresh(.place(whole.key))
            return
        }
        guard places.values.contains(where: { folder.path.hasPrefix(MusicSource.slashed($0.path)) }) else {
            model.message = L("“%1$@” is not in “%2$@”: add it as a location first.", folder.lastPathComponent, library.name)
            return
        }
        refresh(.folder(folder))
    }

    /// Reads every file once more, to find the tags an older index did not keep, such as the composers.
    /// True once every file of the collection shown has been read again by this version.
    var readEverythingAgain: Bool {
        guard let id = activeID else { return false }
        return UserDefaults.standard.bool(forKey: "libraryReadAgain-\(id)")
    }

    func readAgain() {
        if let id = activeID { UserDefaults.standard.set(true, forKey: "libraryReadAgain-\(id)") }
        objectWillChange.send()
        refresh(.all, again: true)
    }

    /// Walks the folders again; only new or changed files are read. `again`: every file is read,
    /// to find what an older index did not keep.
    func refresh(_ scope: RefreshScope = .all, again: Bool = false) {
        guard let model, let library = active else { return }
        // Asked of the disk again: a folder may have come back since the volumes last changed.
        rootCache.removeAll()
        guard isConnected(library) else {
            model.message = L("“%@” is not connected: mount the volume, then refresh.", "\(library.name)")
            return
        }
        let places = roots(of: library)
        let folders: [URL]
        switch scope {
        case .all: folders = places.values.sorted { $0.path < $1.path }
        case .place(let id): folders = places[id].map { [$0] } ?? []
        case .folder(let url): folders = [url]
        }
        guard !folders.isEmpty else { return }
        // What is outside the folders walked is left as it is known.
        let prefixes = folders.map { MusicSource.slashed($0.path) }
        let whole = scope == .all
        let known = again ? [] : (whole ? tracks : tracks.filter { track in prefixes.contains { track.path.hasPrefix($0) } })
        let shownBefore = tracks
        // A folder inside a location that is there: found empty, its music is gone for good.
        let trustsEmpty: Bool = { if case .folder = scope { return true } else { return false } }()
        let first = tracks.isEmpty
        let reading = first || again
        let name: String = {
            switch scope {
            case .all: return library.name
            case .place(let id): return sources.first { $0.id == id }?.label ?? library.name
            case .folder(let url): return url.lastPathComponent
            }
        }()
        model.reading.status = nil
        defer { model.progress?.library = LibraryIndex.Status(); model.progress?.libraryName = name }
        model.run(reading ? L("Reading “%@”…", "\(name)") : L("Refreshing “%@”…", "\(name)"), keepsPlaying: true, place: .collection, work: { _, flag in
            LibraryIndex.refresh(folders: folders, known: known, trustsEmpty: trustsEmpty, status: { status in
                Task { @MainActor in
                    // A late message must not bring back an earlier stage.
                    guard model.progress != nil, !(model.reading.status?.reading == true && !status.reading) else { return }
                    model.reading.status = status
                }
            }, shouldContinue: { !flag.isCancelled })
        }, completion: { [weak self] result in
            guard let self else { return }
            let before = Set(known.map(\.path)), after = Set(result.tracks.map(\.path))
            // What was read is kept whatever happened meanwhile: another collection shown, a location removed
            // or a volume gone. What lies outside the folders walked comes from what is known now.
            let isShown = self.activeID == library.id && self.loadedID == library.id
            let outside = (isShown ? self.tracks : shownBefore).filter { track in !prefixes.contains { track.path.hasPrefix($0) } }
            let all = outside + result.tracks
            let kept = places.filter { place in self.sources.contains { $0.id == place.key } }
            for (id, root) in kept { SourceIndex.save(all, id: id, root: root) }
            // A location walked to its end is up to date as of now; a folder alone says nothing of the rest.
            if !result.cancelled {
                let now = Date().timeIntervalSince1970
                let unreachable = Set(result.unreachable)
                for (id, root) in kept where !unreachable.contains(root.path) {
                    if whole || scope == .place(id) { self.refreshed[id.uuidString] = now }
                }
                UserDefaults.standard.set(self.refreshed, forKey: "libraryRefreshed")
            }
            guard isShown else { return }
            // From the indexes just saved, for the locations that are there now.
            self.reload()
            var lines: [String] = []
            if !result.unreachable.isEmpty {
                lines.append(L("Folder not accessible: ") + result.unreachable.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                             + L(". What was known of it is kept as is."))
            } else if result.cancelled { lines.append(L("Reading interrupted: “Refresh” will resume where it stopped.")) }
            let toCheck = self.albums.filter { !$0.isSure }.count
            if toCheck > 0 { lines.append(counted(toCheck, "album to check", "albums to check") + L(": see the “To check” filter.")) }
            let title = reading ? L("Collection read") : (whole ? L("Collection up to date") : L("“%@” up to date", "\(name)"))
            let message = counted(self.albums.count, "album", "albums") + ", " + counted(all.count, "track", "tracks")
                + (reading ? "." : " · " + counted(after.subtracting(before).count, "new file", "new files")
                   + ", " + counted(before.subtracting(after).count, "gone", "gone") + ".")
            // Nothing to read into: a notice is enough.
            if result.cancelled || !result.unreachable.isEmpty { model.report = ReportSheet(title: title, message: message, lines: lines, kind: .warning) }
            else { model.toast(title, message + (lines.isEmpty ? "" : " " + lines.joined(separator: " "))) }
        })
    }

    // MARK: What is shown

    enum CardState { case absent, partly, complete }

    /// Where each album of the collection stands on the open drive, by album id, counted as sending counts:
    /// in the folder it was given there, when it is still that folder; never in a folder given to another album
    /// (another edition does not count). Partly: cut short, to be sent again. Worked out once for every album,
    /// for the badges, the buttons and the "Not on the drive" tab alike.
    private var cardStates: [String: CardState] {
        remembered("cardStates-\(model?.albumsStamp ?? 0)-\(model?.topStamp ?? 0)") {
            guard let model, let source = model.source else { return [:] }
            let held = AppModel.held(model.albums, root: source)
            let recorded = SentFolders.recorded(folder: source, drive: model.sourceDrive)
            let top = model.sourceTop
            // Which album each folder was given to, worked out once: each album then looks only at the folders
            // that hold an album of its key.
            var owners: [String: String] = [:]
            for (key, mark) in recorded { owners[SentFolders.name(mark).lowercased()] = key }
            var states: [String: CardState] = [:]
            for album in albums {
                let own = recorded[album.id].flatMap { top?.folder(marked: $0) }
                let there = held.tracks(of: album.matchKey, own: own, isOthers: { (owners[$0].map { $0 != album.id } ?? false) || !(top?.isFolder($0) ?? true) })
                states[album.id] = there >= album.tracks.count ? .complete : (there > 0 ? .partly : .absent)
            }
            return states
        }
    }

    /// The albums of the collection that are on the open drive, in full or in part, by album id.
    var onCard: Set<String> {
        remembered("onCard-\(model?.albumsStamp ?? 0)-\(model?.topStamp ?? 0)") {
            Set(cardStates.filter { $0.value != .absent }.keys)
        }
    }

    func cardState(_ album: LibraryAlbum) -> CardState { cardStates[album.id] ?? .absent }

    /// What the lists depend on besides the albums: the filters and the drive.
    private var narrowingKey: String {
        "\(genreFilter ?? "")\u{1}\(detailFilter ?? "")\u{1}\(sourceFilter?.uuidString ?? "")\u{1}\(model?.albumsStamp ?? 0)-\(model?.topStamp ?? 0)"
    }

    /// How many albums a tab would show, within the genre, style and location chosen.
    func count(_ filter: LibraryFilter, onCard: Set<String>) -> Int {
        remembered("count-\(filter.rawValue)-\(narrowingKey)") { countNow(filter, onCard: onCard) }
    }

    private func countNow(_ filter: LibraryFilter, onCard: Set<String>) -> Int {
        let place = sourceFilter.flatMap { id in sources.first { $0.id == id } }.flatMap(root).map { $0.path + "/" }
        let within = albums.filter { album in
            if let place, !(album.root + "/").hasPrefix(place) { return false }
            if let genreFilter, album.genre != genreFilter { return false }
            if let detailFilter, album.genreDetail != detailFilter { return false }
            return true
        }
        switch filter {
        case .all: return within.count
        case .toCheck: return within.filter { !$0.isSure }.count
        case .compilations: return within.filter(\.isCompilation).count
        case .notOnCard: return within.filter { !onCard.contains($0.id) }.count
        }
    }

    func visible(onCard: Set<String>) -> [LibraryAlbum] {
        remembered("visible-\(filter.rawValue)-\(sort.rawValue)-\(search)\u{1}\(narrowingKey)") { visibleNow(onCard: onCard) }
    }

    private func visibleNow(onCard: Set<String>) -> [LibraryAlbum] {
        let words = search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace)
        let place = sourceFilter.flatMap { id in sources.first { $0.id == id } }.flatMap(root).map { $0.path + "/" }
        let kept = albums.filter { album in
            if let place, !(album.root + "/").hasPrefix(place) { return false }
            if let genreFilter, album.genre != genreFilter { return false }
            if let detailFilter, album.genreDetail != detailFilter { return false }
            switch filter {
            case .all: return true
            case .toCheck: return !album.isSure
            case .compilations: return album.isCompilation
            case .notOnCard: return !onCard.contains(album.id)
            }
        }
        .filter { album in
            guard !words.isEmpty else { return true }
            let text = ([album.title, album.artist, album.root] + (album.isCompilation ? album.tracks.map(\.artist) : []))
                .joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return words.allSatisfy { text.contains($0) }
        }
        // What the order compares is worked out once per album, not once per comparison: the date
        // and the weight of an album are sums over its tracks.
        var newest: [String: Double] = [:], bytes: [String: Int64] = [:]
        if sort == .recent { for album in kept { newest[album.id] = album.newest } }
        if sort == .size { for album in kept { bytes[album.id] = album.bytes } }
        return kept.sorted { a, b in
            switch sort {
            case .name: break
            case .artist:
                // Compilations after the artists.
                if a.isCompilation != b.isCompilation { return !a.isCompilation }
                let order = a.artist.localizedStandardCompare(b.artist)
                if order != .orderedSame { return order == .orderedAscending }
                if a.year != b.year { return a.year < b.year }
            case .year: if a.year != b.year { return a.year > b.year }
            case .size: if bytes[a.id] != bytes[b.id] { return bytes[a.id] ?? 0 > bytes[b.id] ?? 0 }
            case .recent: if newest[a.id] != newest[b.id] { return newest[a.id] ?? 0 > newest[b.id] ?? 0 }
            case .genre:
                if a.genre != b.genre { return Genres.order(a.genre) < Genres.order(b.genre) }
                let order = a.artist.localizedStandardCompare(b.artist)
                if order != .orderedSame { return order == .orderedAscending }
            }
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    /// The saved miniature of a cover, read once.
    func image(_ hash: String) -> CGImage? {
        guard !hash.isEmpty else { return nil }
        if let image = images[hash] { return image }
        guard let source = CGImageSourceCreateWithURL(LibraryIndex.thumbnailURL(hash) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        images[hash] = image
        return image
    }

    // MARK: Corrections by hand

    private func saveOverrides() {
        packedOverrides = PortablePaths.pack(overrides, roots: allRoots)
        savePackedOverrides()
        regroup()
    }

    /// Every track of the album's folder becomes one album.
    func mergeFolder(of album: LibraryAlbum) {
        overrides.split.remove(album.root)
        overrides.merged.insert(album.root)
        saveOverrides()
        openAlbum = albums.first { $0.root == album.root }?.id
        model?.toast(L("Grouping changed"), album.title)
    }

    /// The album's folder is split by album tag, whatever it looks like.
    func splitFolder(of album: LibraryAlbum) {
        overrides.merged.remove(album.root)
        overrides.split.insert(album.root)
        overrides.joined.removeAll { $0.contains(album.id) }
        saveOverrides()
        model?.toast(L("Grouping changed"), album.title)
    }

    func join(_ ids: [String]) {
        guard ids.count > 1 else { return }
        let ordered = albums.filter { ids.contains($0.id) }.sorted { $0.tracks.count > $1.tracks.count }.map(\.id)
        overrides.joined.append(ordered)
        saveOverrides()
        selected = []
        model?.toast(L("Grouping changed"), counted(ids.count, "album", "albums"))
    }

    func forgetCorrections(for album: LibraryAlbum) {
        overrides.merged.remove(album.root)
        overrides.split.remove(album.root)
        overrides.joined.removeAll { $0.contains(album.id) }
        saveOverrides()
        model?.toast(L("Grouping changed"), album.title)
    }

    // MARK: Deleting from the collection

    /// Erases albums from their place, after a confirmation that says so. The only thing ever changed there.
    func delete(_ ids: [String]) {
        guard let model, !model.isBusy else { return }
        // An album that waits to be sent must not vanish under the queue.
        guard !model.transfer.isActive else { model.message = L("Sending in progress: nothing can be deleted from the collection until it ends."); return }
        let wanted = albums.filter { ids.contains($0.id) }
        guard !wanted.isEmpty, let library = active else { return }
        let places = roots(of: library)
        let count = wanted.reduce(0) { $0 + $1.tracks.count }, bytes = wanted.reduce(Int64(0)) { $0 + $1.bytes }
        let names = Set(wanted.compactMap { album in sources(of: library).first { place in places[place.id].map { (album.root + "/").hasPrefix($0.path + "/") } ?? false }?.label })
        model.confirmation = Confirmation(
            title: wanted.count == 1 ? L("Delete this album from the collection") : L("Delete %@ albums from the collection", "\(wanted.count)"),
            summary: counted(count, "file", "files") + " · " + AppModel.size(bytes) + L(" on “%@”.", names.sorted().joined(separator: ", ")),
            lines: [],
            warning: L("The music files are erased from their location, along with the covers and notes of the folders thus emptied. On a network share there is no Trash: it is final."),
            confirmLabel: L("Delete"), subjects: wanted.map { model.subject($0) }, destructive: true) { [weak self] in
            guard let self else { return }
            // Only the albums erased are taken from the player: another one plays on.
            let erased = Set(wanted.flatMap { $0.tracks.compactMap(\.asTrack).map(\.url.standardizedFileURL) })
            model.run(L("Deleting from the collection…"), place: .collection, touching: { erased.contains($0.standardizedFileURL) }, work: { progress, flag -> LibraryRemover.Outcome in
                var total = LibraryRemover.Outcome()
                for (index, album) in wanted.enumerated() {
                    if flag.isCancelled { break }
                    Task { @MainActor in
                        model.progress?.albumTitle = album.title
                        model.progress?.albumArtist = album.artist
                        model.progress?.coverHash = album.coverHash
                        model.progress?.stage = counted(album.tracks.count, "file erased", "files erased") + " · " + AppModel.size(album.bytes)
                    }
                    progress(index, wanted.count)
                    guard let root = places.values.first(where: { (album.root + "/").hasPrefix($0.path + "/") }) else {
                        total.failures.append(L("%@: location not found", "\(album.title)"))
                        continue
                    }
                    let one = LibraryRemover.delete(album, root: root)
                    total.freed += one.freed
                    total.removed += one.removed
                    total.trashed += one.trashed
                    total.failures += one.failures
                }
                return total
            }, completion: { [weak self] outcome in
                guard let self else { return }
                let gone = Set(outcome.removed)
                self.tracks.removeAll { gone.contains($0.path) }
                for (id, root) in places { SourceIndex.save(self.tracks, id: id, root: root) }
                self.selected = []
                self.regroup()
                if outcome.failures.isEmpty {
                    model.toast(wanted.count == 1 ? L("“%@” deleted", "\(wanted[0].title)") : counted(wanted.count, "album deleted", "albums deleted"),
                                AppModel.size(outcome.freed) + L(" freed") + (outcome.trashed > 0 ? L(", files moved to the Trash.") : "."))
                } else {
                    model.report = ReportSheet(title: L("Deletion incomplete"),
                                               message: counted(outcome.removed.count, "file deleted", "files deleted") + ".",
                                               lines: outcome.failures.map { ReportMark.failed + $0 }, kind: .warning,
                                               subjects: wanted.map { model.subject($0) })
                }
            })
        }
    }

    // MARK: Sending

    func send(_ ids: [String], to place: TransferDestination? = nil) {
        let wanted = albums.filter { ids.contains($0.id) }
        model?.sendFromLibrary(wanted, to: place)
    }
}

// MARK: - Views

/// The cover of a library album, from the saved miniatures.
struct LibraryCover: View {
    @EnvironmentObject var store: LibraryStore
    let hash: String
    var radius: CGFloat = 10

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = store.image(hash) {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                } else {
                    CoverPlaceholder()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// A round mark in the corner of a cover: what it says is in its help, never a tag that reads as a button.
struct CoverMark: View {
    let symbol: String
    let tint: Color
    let help: String

    var body: some View {
        Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(.white)
            .frame(width: 22, height: 22).background(tint, in: Circle())
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .padding(7).help(help)
    }
}

struct LibraryTile: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    @EnvironmentObject var transfer: TransferQueue
    let album: LibraryAlbum
    let onCard: Bool
    @State private var hovered = false

    var body: some View {
        let isSelected = store.selected.contains(album.id)
        let pointed = store.pointedAlbum == album.id
        VStack(alignment: .leading, spacing: 7) {
            LibraryCover(hash: album.coverHash)
                .overlay(alignment: .topLeading) {
                    if store.selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(isSelected ? Color.white : .white.opacity(0.9), isSelected ? Color.brand : .black.opacity(0.35))
                            .shadow(radius: 2).padding(7)
                    } else if onCard, store.cardState(album) == .partly {
                        CoverMark(symbol: "circle.lefthalf.filled", tint: .orange, help: L("Partly on the drive"))
                    } else if onCard, store.cardState(album) == .complete {
                        CoverMark(symbol: "checkmark", tint: .green, help: L("On the drive"))
                    } else if transfer.ids.contains(album.id) {
                        let sending = transfer.current?.id == album.id
                        CoverMark(symbol: sending ? "arrow.down" : "clock", tint: .brand, help: sending ? L("Being sent") : L("In the queue"))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !store.selecting {
                        HStack(spacing: 0) {
                            if !album.isSure {
                                CoverMark(symbol: "questionmark", tint: .orange, help: L("To check"))
                                    .help(album.reasons.joined(separator: "\n"))
                            }
                            // As on a drive: the album is deleted from where the pointer is, after a confirmation.
                            if hovered {
                                CoverButton(symbol: "trash.fill") { store.delete([album.id]) }
                                    .padding(8)
                                    .help(L("Delete from the collection…"))
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    let playing = player.libraryAlbumID == album.id
                    if (hovered && !store.selecting) || playing {
                        CoverButton(symbol: playing && player.isPlaying ? "pause.fill" : "play.fill", tint: Color.brand, side: 38) {
                            if playing { player.toggle() } else { player.play(in: album, cover: store.image(album.coverHash)) }
                        }
                        .padding(8)
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.brand, lineWidth: pointed ? 5 : isSelected ? 3 : 0) }
                // Pointed out from the player: a frame, a glow and a larger tile, so that it cannot be taken for another.
                .shadow(color: Color.brand.opacity(pointed ? 0.9 : 0), radius: pointed ? 16 : 0)
                .shadow(color: .black.opacity(hovered ? 0.5 : 0.3), radius: hovered ? 12 : 5, y: hovered ? 6 : 2)
                .scaleEffect(pointed ? 1.07 : hovered ? 1.025 : 1)
                .animation(.spring(duration: 0.35, bounce: 0.4), value: pointed)
                .animation(.easeOut(duration: 0.15), value: hovered)
            VStack(alignment: .leading, spacing: 1) {
                Text(album.title).font(.callout.weight(.medium)).lineLimit(1)
                Text([album.artist, album.year].filter { !$0.isEmpty }.joined(separator: " · ") + " ")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

/// A library on screen: its albums as a grid, to browse, select and send to the card.
struct LibraryBrowser: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let library: LibraryInfo

    @AppStorage("artistsByCount") private var artistsByCount = false

    /// What "Refresh" offers: the whole collection, one of its locations, one folder; then the covers it lacks.
    private var refreshItems: [PopItem] {
        let places = store.sources(of: library).filter { store.root($0) != nil }
        var items = [PopItem(title: L("The whole collection"), icon: "arrow.clockwise") { store.refresh() }]
        if places.count > 1 {
            items += places.map { place in PopItem(title: place.label, icon: "externaldrive") { store.refresh(.place(place.id)) } }
        }
        items.append(PopItem(title: L("One folder…"), icon: "folder") { store.refreshFolder() })
        return items
    }

    /// What is done to the collection: choosing several albums, reading it again, looking for the covers it lacks.
    @ViewBuilder
    private func actions(icons: Bool) -> some View {
        if icons { actionRow.labelStyle(.iconOnly) } else { actionRow }
    }

    /// The actions with their names; the row above shows the same ones as icons when the width runs out.
    private var actionRow: some View {
        HStack(spacing: 8) {
            Button { store.selecting.toggle() } label: {
                Label(store.selecting ? L("Done") : L("Select"), systemImage: store.selecting ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(.pill(store.selecting ? .primary : .secondary))
            .help(L("Choose several albums to send to the drive (or ⌘-click the covers)"))
            PopMenu(items: refreshItems) { Label(L("Refresh"), systemImage: "arrow.clockwise") }
                .help(L("Look for albums added or changed; only new files are read again"))
            // In plain sight for as long as an album lacks its cover: tucked in a menu, it was not found.
            let missing = store.coverJob == nil ? store.albumsWithoutCover(retry: true).count : 0
            if missing > 0 {
                Button { store.fetchMissingCovers() } label: { Label(L("Missing covers (%@)", "\(missing)"), systemImage: "photo.badge.magnifyingglass") }
                    .buttonStyle(.pill(.secondary))
                    .help(L("Missing covers (%@)", "\(missing)"))
            }
            // What is shown, in any order: music for a while without choosing.
            Button {
                let shown = store.mode == .albums || !store.search.isEmpty ? store.visible(onCard: store.onCard) : store.albums
                player.play(tracks: shown.flatMap(\.tracks), id: "shuffle", name: library.name, cover: nil, shuffled: true, mixed: true)
            } label: { Label(L("Shuffle"), systemImage: "shuffle") }
                .buttonStyle(.pill(.secondary))
                .help(L("Play the albums shown, in a random order"))
        }
        .buttonStyle(.pill)
        .fixedSize()
    }

    /// What the collection weighs and when it was last read, under its name. Counted again every minute.
    private var facts: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let size = LibraryTrack.fileBytes(store.tracks)
            let parts = [counted(store.tracks.count, "track", "tracks"), AppModel.size(size)]
                + (store.lastRefresh(of: library).map { [Self.updated($0, now: context.date)] } ?? [])
            Text(parts.joined(separator: " · ")).font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }

    /// "updated 12 minutes ago", in the language of the app.
    static func updated(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return L("updated just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return L("updated %@", formatter.localizedString(for: date, relativeTo: now))
    }

    /// The menus that narrow the albums: one location, the genre, its styles.
    @ViewBuilder private var narrowing: some View {
        let places = store.sources(of: library).filter { store.root($0) != nil }
        let details = store.genreFilter.map { family in
            Array(Set(store.albums.filter { $0.genre == family }.map(\.genreDetail).filter { !$0.isEmpty })).sorted()
        } ?? []
        // One location only: chosen in the window of the collection, shown here while it holds.
        if let place = places.first(where: { $0.id == store.sourceFilter }) {
            Button { store.sourceFilter = nil } label: { MenuChip(title: place.label, icon: "externaldrive", active: true, closes: true) }
                .buttonStyle(.plain).help(L("All locations"))
        }
        // The precise genres written in the files of this family.
        if details.count > 1 {
            PopMenu(items: [PopItem(title: L("All styles"), icon: "music.note.list", checked: store.detailFilter == nil) { store.detailFilter = nil }]
                    + details.map { detail in
                        PopItem(title: detail, icon: "tag", checked: store.detailFilter == detail) { store.detailFilter = detail }
                    }) { MenuChip(title: store.detailFilter ?? L("Style"), icon: "tag", active: store.detailFilter != nil) }
                .buttonStyle(.plain)
        }
        // Chosen in the "Genres" view; shown here while it narrows the albums.
        if store.genreFilter != nil {
            Button { store.genreFilter = nil } label: { MenuChip(title: store.genreFilter ?? "", icon: "guitars", active: true, closes: true) }
                .buttonStyle(.plain).help(L("All genres"))
        }
    }

    /// The head of the collection, on two lines, as the page of a drive. First its name in large, the
    /// switch between albums, artists and genres, what it weighs, when it was read, and what is done to
    /// it. Then the tabs of the view shown, with the search and the order.
    private var head: some View {
        let onCard = store.onCard
        let searching = !store.search.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            // In a narrow window the facts go first, never the names of the buttons.
            // The widest that fits. Not `ViewThatFits`: it made and measured every one of them again at
            // each pass of layout, sixty times a second while the grid below scrolled.
            FirstFit([
                AnyView(top(searching: searching, withFacts: true)),
                AnyView(top(searching: searching, withFacts: false)),
                AnyView(top(searching: searching, withFacts: false, compact: true)),
                AnyView(top(searching: searching, withFacts: false, compact: true, icons: true)),
            ])
            HStack(alignment: .center, spacing: 26) {
                if searching {
                    FilterTab(title: L("Search"), selected: true) {}
                } else if store.mode == .albums {
                    ForEach(LibraryFilter.allCases) { filter in
                        FilterTab(title: filter.label, count: store.count(filter, onCard: onCard),
                                  tint: filter == .toCheck ? .orange : Color.brand, selected: store.filter == filter) { store.filter = filter }
                    }
                } else if store.mode == .artists {
                    FilterTab(title: L("All artists"), count: store.artists.count, selected: true) {}
                } else if store.mode == .genres {
                    FilterTab(title: L("All genres"), count: Set(store.albums.map(\.genre)).count, selected: true) {}
                } else if store.mode == .years {
                    FilterTab(title: L("All years"), count: store.decades.count, selected: true) {}
                } else if store.mode == .folders {
                    FilterTab(title: L("All folders"), count: store.folderTrees.reduce(0) { $0 + $1.folders.count }, selected: true) {}
                } else {
                    FilterTab(title: L("All composers"), count: store.composers.count, selected: true) {}
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if store.mode == .albums, !searching { narrowing }
                    SearchField(text: $store.search, prompt: L("Artist, album, track, genre or composer"))
                        .frame(maxWidth: 280)
                    if store.mode == .albums, !searching {
                        PopMenu(items: LibrarySort.allCases.map { sort in
                            PopItem(title: sort.label, icon: sort.icon, checked: store.sort == sort) { store.sort = sort }
                        }) { MenuChip(title: "", icon: "arrow.up.arrow.down", bare: true) }
                        .buttonStyle(.plain)
                        .help(L("Sort: %@", store.sort.label))
                    } else if store.mode == .artists, !searching {
                        // The order is a menu on every page, never tabs here and a menu there.
                        PopMenu(items: [PopItem(title: L("By name"), icon: "textformat", checked: !artistsByCount) { artistsByCount = false },
                                        PopItem(title: L("By number of albums"), icon: "square.stack", checked: artistsByCount) { artistsByCount = true }]) {
                            MenuChip(title: "", icon: "arrow.up.arrow.down", bare: true)
                        }
                        .buttonStyle(.plain)
                        .help(L("Sort: %@", artistsByCount ? L("By number of albums") : L("By name")))
                    }
                }
                .padding(.bottom, 8)
            }
            .overlay(alignment: .bottom) { Divider() }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
    }

    /// `compact`: the views by their symbols alone, the last resort of a narrow window.
    private func top(searching: Bool, withFacts: Bool, compact: Bool = false, icons: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(library.name).font(.system(size: 28, weight: .bold)).lineLimit(1)
                .frame(minWidth: 160, alignment: .leading)
                .layoutPriority(1)
            SegmentSwitch(items: LibraryMode.allCases.map { ($0.label, $0.icon) },
                          selected: searching ? nil : LibraryMode.allCases.firstIndex(of: store.mode), iconOnly: compact) { index in
                store.search = ""; store.mode = LibraryMode.allCases[index]
            }
            if withFacts { facts.fixedSize() }
            Spacer(minLength: 0)
            actions(icons: icons)
        }
    }

    private func tap(_ album: LibraryAlbum) {
        if store.selecting || NSEvent.modifierFlags.contains(.command) {
            store.selecting = true
            if store.selected.contains(album.id) { store.selected.remove(album.id) } else { store.selected.insert(album.id) }
        } else {
            store.openAlbum = album.id
        }
    }

    private var selectionBar: some View {
        let chosen = store.albums.filter { store.selected.contains($0.id) }
        return HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brand)
            Text(chosen.isEmpty ? L("Click the albums to send")
                 : counted(chosen.count, "album", "albums") + " · " + AppModel.size(chosen.reduce(Int64(0)) { $0 + $1.bytes }))
                .font(.callout.weight(.medium))
            Spacer()
            Button(L("Delete from the collection…")) { store.delete(chosen.map(\.id)) }.disabled(chosen.isEmpty)
                .buttonStyle(.pill(.destructive))
                .help(L("Erase these albums from the collection, after confirmation"))
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 20).padding(.horizontal, 4)
            if chosen.count > 1 {
                Button(L("Merge into one album")) { store.join(chosen.map(\.id)) }
                    .help(L("These albums are one: the choice is remembered, the files are not modified"))
            }
            Button(L("Deselect all")) { store.selected = [] }.disabled(chosen.isEmpty)
            AddToButton(tracks: { chosen.flatMap(\.tracks) }, disabled: chosen.isEmpty)
            SendButton(disabled: chosen.isEmpty, help: L("Copy these albums to the drive")) { store.send(chosen.map(\.id), to: $0) }
        }
        .controlSize(.regular)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func grid(_ albums: [LibraryAlbum], onCard: Set<String>) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 20)], spacing: 22) {
                    ForEach(albums) { album in
                        LibraryTile(album: album, onCard: onCard.contains(album.id))
                            .onTapGesture { tap(album) }
                            .modifier(AlbumCarry(album: album))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
                .scrollTargetLayout()
            }
            // Back from the card or from an album: the grid is where it was left.
            .scrollPosition(id: Binding(get: { store.gridScroll[library.id] }, set: { store.gridScroll[library.id] = $0 }), anchor: .top)
            .overlay {
                if store.loading {
                    ProgressView().controlSize(.large)
                } else if albums.isEmpty, !model.isBusy {
                    if store.albums.isEmpty {
                        EmptyState(symbol: "music.note.house", title: L("This collection has not been read yet."),
                                   message: L("Reading only looks at the files: nothing is modified."),
                                   actionTitle: L("Read the collection")) { store.refresh() }
                    } else {
                        EmptyState(symbol: "line.3.horizontal.decrease.circle", title: L("No album matches."),
                                   message: L("No album of the collection passes the filters chosen."),
                                   actionTitle: L("Show all the albums")) {
                            store.filter = .all; store.genreFilter = nil; store.sourceFilter = nil
                        }
                    }
                }
            }
            // Asked from the player bar: bring the album being played into view.
            .onChange(of: store.pointedAlbum) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            .onAppear {
                if let id = store.pointedAlbum { DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    var body: some View {
        let onCard = store.onCard
        // While searching, the results take the place of the grid: nothing to filter and sort for it.
        let albums = store.search.isEmpty ? store.visible(onCard: onCard) : []
        VStack(spacing: 0) {
            if !store.isConnected(library) {
                Notice(symbol: "wifi.slash", tint: .orange,
                       text: L("“%@” is not connected: you see its last known state. Mount the volume to listen or send.", "\(library.name)"))
                    .padding(.horizontal, 24).padding(.top, 12)
            }
            head
            if !store.search.isEmpty {
                LibrarySearchResults()
            } else if store.mode == .artists {
                LibraryArtistsGrid()
            } else if store.mode == .genres {
                LibraryGenresGrid()
            } else if store.mode == .years {
                LibraryYearsGrid()
            } else if store.mode == .folders {
                LibraryFoldersGrid()
            } else if store.mode == .composers {
                LibraryComposersGrid()
            } else {
                grid(albums, onCard: onCard)
            }
            if store.selecting { selectionBar }
        }
    }
}

/// One album of a library: read-only, to listen to, check and send.
struct LibraryAlbumPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let album: LibraryAlbum
    /// The tracks chosen by a click, in the order the rows are shown.
    @State private var chosen = PlayerSelection<String>()

    /// The rows as shown: disc after disc, each in the order of `album.tracks`.
    private var displayedTracks: [LibraryTrack] {
        album.discs.flatMap { disc in album.tracks.filter { $0.disc == disc } }
    }

    private func choose(_ track: LibraryTrack) {
        chosen.choose(track.id, in: displayedTracks.map(\.id), modifiers: NSEvent.modifierFlags)
    }

    /// What “Add to” carries: the chosen tracks when this one is part of them, else this one.
    private func carried(_ track: LibraryTrack) -> [LibraryTrack] {
        chosen.ids.contains(track.id) ? displayedTracks.filter { chosen.ids.contains($0.id) } : [track]
    }

    private var facts: String {
        let minutes = album.duration / 60_000
        let duration = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
            : minutes >= 1 ? L("%@ min", "\(minutes)") : "\(album.duration / 1000) s"
        var parts = [counted(album.tracks.count, "track", "tracks"), duration, Quality.text(album.tracks), AppModel.size(album.bytes)]
        if album.discs.count > 1 { parts.insert(L("%@ discs", "\(album.discs.count)"), at: 1) }
        return parts.joined(separator: " · ")
    }

    private var backdrop: some View {
        ZStack {
            if let image = store.image(album.coverHash) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity).frame(height: 420).blur(radius: 70).opacity(0.55).clipped()
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(height: 420).allowsHitTesting(false)
    }

    private var actions: some View {
        let playing = player.libraryAlbumID == album.id
        let onCard = store.cardState(album) == .complete
        return HStack(spacing: 10) {
            Button {
                if playing { player.toggle() } else { player.play(in: album, cover: store.image(album.coverHash)) }
            } label: {
                if playing { Label(player.isPlaying ? L("Pause") : L("Resume"), systemImage: player.isPlaying ? "pause.fill" : "play.fill") }
                else { Label(L("Play"), systemImage: "play.fill") }
            }
            SendButton(done: onCard, help: L("Copy this album to the drive, converted and fixed according to the profile")) { store.send([album.id], to: $0) }
            AddToButton(tracks: { album.tracks })
            PopMenu(items: [
                PopItem(title: L("Show in Finder"), icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: album.root)]) },
            ] + (album.ownCoverHash.isEmpty ? [
                album.onlineCoverHash.isEmpty
                    ? PopItem(title: L("Search for a cover online…"), icon: "globe") { store.model?.librarySearchAlbum = album }
                    : PopItem(title: L("Remove the cover found online"), icon: "photo.badge.minus") { store.removeOnlineCover(for: album) },
            ] : []) + [
                PopItem(title: L("Gather the whole folder into one album"), icon: "arrow.triangle.merge", dividerBefore: true) { store.mergeFolder(of: album) },
                PopItem(title: L("Split the folder by album tag"), icon: "arrow.triangle.branch") { store.splitFolder(of: album); store.openAlbum = nil },
                PopItem(title: L("Forget my corrections"), icon: "arrow.uturn.backward") { store.forgetCorrections(for: album) },
                PopItem(title: L("Delete from the collection…"), icon: "trash", destructive: true, dividerBefore: true) { store.delete([album.id]) },
            ]) { Label(L("More"), systemImage: "ellipsis").labelStyle(.iconOnly).frame(height: 18) }
        }
        .controlSize(.large)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 28) {
            LibraryCover(hash: album.coverHash, radius: 10).frame(width: 230, height: 230)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                .modifier(AlbumsDrag(ids: [album.id]))
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    if album.isSure {
                        Label(album.manual ? L("Gathered by you") : L("Album recognized"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    ForEach(album.reasons, id: \.self) { reason in
                        Label { Text(reason) } icon: { Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange) }
                    }
                }
                .font(.callout.weight(.medium))
                Text(album.title).font(.system(size: 38, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                if !album.artist.isEmpty {
                    let artist = store.artists.first { $0.id == LibraryBrowse.artistKey(album.artist) && !LibraryBrowse.isVarious(album) }
                    Button { if let artist { store.openAlbum = nil; store.openArtist = artist.id } } label: {
                        Text(album.artist + (album.year.isEmpty ? "" : " · " + album.year)).font(.title2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .buttonStyle(.plain).disabled(artist == nil)
                    .help(artist == nil ? "" : L("See all albums by %@", "\(album.artist)"))
                }
                HStack(spacing: 8) {
                    PopMenu(items: (Genres.families + [Genres.none]).map { family in
                        PopItem(title: family, icon: family == Genres.none ? "questionmark" : "guitars", checked: album.genre == family) {
                            store.setGenre(family == Genres.none ? "" : family, for: album)
                        }
                    } + [PopItem(title: L("Go back to the files' genre"), icon: "arrow.uturn.backward", dividerBefore: true) { store.setGenre(nil, for: album) }]) {
                        // Reads as a fact of the album that can be changed, not as a tag to press.
                        HStack(spacing: 5) {
                            Image(systemName: "guitars")
                            Text(album.genre + (album.genreDetail.isEmpty ? "" : " · " + album.genreDetail) + (album.genreDeduced ? L(" (inferred)") : ""))
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        }
                        .font(.callout).foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(album.genreDeduced ? L("Genre inferred from the artist's other albums; click to change it") : L("Change the genre: kept in the application, the files are not modified"))
                    Text(facts).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(album.folders.count == 1 ? album.folders[0] : L("%1$@ folders under %2$@", "\(album.folders.count)", "\(album.root)"))
                    .font(.caption).foregroundStyle(.tertiary).textSelection(.enabled).lineLimit(1).truncationMode(.head)
                actions.padding(.top, 12)
            }
            Spacer(minLength: 0)
        }
    }

    /// Back to the grid, and from album to album within what the grid shows (its filter, search and order).
    private var navigation: some View {
        let list = store.visible(onCard: store.onCard)
        let index = list.firstIndex { $0.id == album.id }
        let filterTitle: String? = {
            switch store.mode {
            case .genres: return store.genreFilter
            case .years: return store.decadeFilter.map { LibraryBrowse.decadeName($0.decadeValue) }
            case .folders: return store.folderFilter.flatMap { LibraryFolders.folder(at: $0, in: store.folderTrees)?.name }
            case .composers: return store.composerFilter.flatMap { key in store.composers.first { $0.id == key }?.name }
            default: return nil
            }
        }()
        return HStack(spacing: 8) {
            BackLink(title: store.openArtist.flatMap { id in store.artists.first { $0.id == id }?.name }
                     ?? filterTitle ?? L("Albums")) {
                // Escape first drops the choice, then goes back; a click on the arrow goes back at once.
                if chosen.ids.isEmpty || NSApp.currentEvent?.type != .keyDown { store.openAlbum = nil } else { chosen = PlayerSelection() }
            }
                .keyboardShortcut(.cancelAction)
                .help(L("Back to the grid of “%@” (Esc)", "\(store.active?.name ?? L("the collection"))"))
            Spacer()
            if let index {
                StepControl(position: L("%1$@ %2$@ of %3$@", "\(store.filter == .all ? L("Album") : store.filter.label)", "\(index + 1)", "\(list.count)"),
                            previous: index > 0 ? { store.openAlbum = list[index - 1].id } : nil,
                            next: index + 1 < list.count ? { store.openAlbum = list[index + 1].id } : nil,
                            previousHelp: index > 0 ? L("Previous album: %@", "\(list[index - 1].title)") : L("First album"),
                            nextHelp: index + 1 < list.count ? L("Next album: %@", "\(list[index + 1].title)") : L("Last album"))
            }
        }
    }

    private func row(_ track: LibraryTrack) -> some View {
        LibraryTrackRow(track: track, album: album,
                        selected: chosen.ids.contains(track.id),
                        choose: { choose(track) },
                        carried: { carried(track) })
            .modifier(TracksDrag(paths: { carried(track).map(\.id) }))
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                navigation
                header
                VStack(spacing: 2) {
                    HStack(spacing: 10) {
                        Text("").frame(width: 30)
                        Text(L("No.")).frame(width: 36, alignment: .leading)
                        Text(L("Title")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("Artist")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("Quality")).frame(width: 110, alignment: .trailing)
                        // The heart of each row, shown under the pointer or when the track is one.
                        Text("").frame(width: 28)
                        Image(systemName: "clock").frame(width: 50, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold)).textCase(.uppercase).kerning(0.5).foregroundStyle(.tertiary)
                    .padding(.horizontal, 12).padding(.bottom, 6)
                    Divider().padding(.bottom, 4)
                    ForEach(album.discs, id: \.self) { disc in
                        if album.discs.count > 1 {
                            Label(L("Disc %@", "\(disc)"), systemImage: "opticaldisc").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
                        }
                        ForEach(album.tracks.filter { $0.disc == disc }) { track in row(track).id(track.id) }
                    }
                }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) { backdrop }
        }
        // Opened from the player bar: the track being played is brought into view.
        .onAppear {
            if let playing = album.tracks.first(where: { player.isCurrent($0.playbackID) }) { proxy.scrollTo(playing.id, anchor: .center) }
        }
        // Another album is another list: nothing stays chosen from the one before.
        .onChange(of: album.id) { _, _ in chosen = PlayerSelection() }
        }
    }
}

struct LibraryTrackRow: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    @EnvironmentObject var playlists: Playlists
    let track: LibraryTrack
    let album: LibraryAlbum
    /// In search results: the album replaces the artist column's second half.
    var showsAlbum = false
    /// Chosen on its page: its background says so.
    var selected = false
    /// A click on the row, when the page lets tracks be chosen; nil elsewhere.
    var choose: (() -> Void)?
    /// What “Add to” carries: the chosen tracks when this one is part of them, else this one.
    var carried: (() -> [LibraryTrack])?
    @State private var hovered = false

    /// Ogg and Opus play when ffmpeg is there to decode them.
    private var playable: Bool { track.asTrack.map(PlayQueue.canPlay) ?? false }

    /// The play button, and a double-click on the row.
    private func play() {
        if player.isCurrent(track.playbackID) { player.toggle() }
        else { player.play(track.playbackID, in: album, cover: store.image(album.coverHash)) }
    }

    private var row: some View {
        let current = player.isCurrent(track.playbackID)
        let favorite = playlists.isFavorite(path: track.id)
        return HStack(spacing: 10) {
            Button(action: play) {
                Group {
                    if current && player.isPlaying && !hovered {
                        Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: true).foregroundStyle(Color.brand)
                    } else {
                        Image(systemName: current && player.isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(current ? Color.brand : hovered ? Color.primary : Color.primary.opacity(0.25))
                    }
                }
                .frame(width: 30, height: 30)
                .background(hovered && playable ? Color.primary.opacity(0.1) : .clear, in: Circle())
                .contentShape(Circle())
            }
            .buttonStyle(.plain).disabled(!playable)
            Text(track.number.map(String.init) ?? "–").frame(width: 36, alignment: .leading).foregroundStyle(.secondary).monospacedDigit()
            Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.body.weight(.medium))
                .italic(track.title.isEmpty)
                .foregroundStyle(current ? Color.brand : .primary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(showsAlbum ? [track.artist, album.title].filter { !$0.isEmpty }.joined(separator: " — ") : track.artist)
                .foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(Quality.text(track)).font(.caption).monospacedDigit().foregroundStyle(Quality.tint(track))
                .frame(width: 110, alignment: .trailing).lineLimit(1)
            // Under the pointer as the other buttons of a row; a full heart stays when the track is one.
            FavoriteButton(track: track)
                .opacity(hovered || favorite ? 1 : 0)
                .allowsHitTesting(hovered || favorite)
            Text(Player.trackClock(track.playbackMilliseconds, retro: track.retro)).help(track.retro?.durationHelp ?? "").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(selected ? Color.brand.opacity(0.22)
                    : current ? Color.brand.opacity(0.13) : hovered ? Color.primary.opacity(0.06) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .opacity(playable ? 1 : 0.55)
        .help(playable ? track.path : L("This track needs an ffmpeg build that can decode its format."))
        .contextMenu {
            Button(L("Play")) { player.play(track.playbackID, in: album, cover: store.image(album.coverHash)) }.disabled(!playable)
            Button(favorite ? L("Remove from favorites") : L("Add to favorites")) { playlists.toggleFavorite(track) }
            if let local = track.asTrack, local.kind == .mp3 {
                Button(L("File Info")) { player.fileInfo(local) }
            }
            AddToMenu(tracks: { carried?() ?? [track] })
        }
    }

    @ViewBuilder var body: some View {
        if let choose {
            row
                // The simple click first, the double one beside it: never a double click before it, which would delay it.
                .onTapGesture { choose() }
                .simultaneousGesture(TapGesture(count: 2).onEnded { if playable { play() } })
        } else {
            row
        }
    }
}
