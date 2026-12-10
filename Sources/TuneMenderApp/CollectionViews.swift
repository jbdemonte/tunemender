import SwiftUI
import AppKit
import TuneMenderCore

/// "MP3 · 320 kb/s", "FLAC".
enum Quality {
    static let lossless: Set<String> = ["FLAC", "WAV", "AIF", "AIFF", "APE", "WV"]

    static func format(_ track: LibraryTrack) -> String { (track.path as NSString).pathExtension.uppercased() }

    static func text(_ track: LibraryTrack) -> String {
        let kind = format(track)
        if lossless.contains(kind) || track.bitrate <= 0 { return kind }
        return "\(kind) · \(track.bitrate) kb/s"
    }

    /// For a whole album: "MP3 320 kb/s", "MP3 128–320 kb/s", "FLAC + MP3 192 kb/s".
    static func text(_ tracks: [LibraryTrack]) -> String {
        Dictionary(grouping: tracks, by: format).sorted { $0.key < $1.key }.map { kind, list in
            let rates = list.map(\.bitrate).filter { $0 > 0 }
            guard !lossless.contains(kind), let low = rates.min(), let high = rates.max() else { return kind }
            return high - low <= 8 ? "\(kind) \(high) kb/s" : "\(kind) \(low)–\(high) kb/s"
        }
        .joined(separator: " + ")
    }

    /// Green for lossless or 256 kb/s and more, orange under 160.
    static func tint(_ track: LibraryTrack) -> Color {
        if lossless.contains(format(track)) || track.bitrate >= 256 { return .green }
        return track.bitrate > 0 && track.bitrate < 160 ? .orange : .secondary
    }
}

/// One cover, or four of them in a square.
struct CoverMosaic: View {
    @EnvironmentObject var store: LibraryStore
    let hashes: [String]
    var symbol = "music.mic"
    var radius: CGFloat = 10

    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { box in
                    let images = hashes.prefix(4).compactMap { store.image($0) }
                    if images.count >= 4 {
                        let side = box.size.width / 2
                        VStack(spacing: 0) {
                            ForEach(0..<2, id: \.self) { row in
                                HStack(spacing: 0) {
                                    ForEach(0..<2, id: \.self) { column in
                                        Image(decorative: images[row * 2 + column], scale: 1).resizable().aspectRatio(contentMode: .fill)
                                            .frame(width: side, height: side).clipped()
                                    }
                                }
                            }
                        }
                    } else if let image = images.first {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: box.size.width, height: box.size.height).clipped()
                    } else {
                        CoverPlaceholder(symbol: symbol)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

/// A tile with a mosaic, a name and a line under it: an artist or a genre.
struct MosaicTile: View {
    let hashes: [String]
    let symbol: String
    let title: String
    let caption: String
    var round = false
    @State private var hovered = false

    var body: some View {
        VStack(alignment: round ? .center : .leading, spacing: 7) {
            CoverMosaic(hashes: hashes, symbol: symbol, radius: round ? 400 : 10)
                .shadow(color: .black.opacity(hovered ? 0.5 : 0.3), radius: hovered ? 12 : 5, y: hovered ? 6 : 2)
                .scaleEffect(hovered ? 1.025 : 1)
                .animation(.easeOut(duration: 0.15), value: hovered)
            VStack(alignment: round ? .center : .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private let tileColumns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 20)]
/// Genres are few: larger tiles, further apart.
private let genreColumns = [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 34, alignment: .top)]

/// Told while genres are not in the index yet.
struct GenresNotice: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        if store.needsGenres {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.brand)
                Text(L("Genres have not been read from your files yet. “Refresh” reads them all again once (about ten minutes for 12,000 files on a network share)."))
                    // Takes the width left and wraps. A fixed height here empties the whole window.
                    .font(.callout).lineLimit(nil).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(L("Refresh")) { store.refresh() }
            }
            .padding(12)
            .background(Color.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 24).padding(.bottom, 10)
        }
    }
}

struct LibraryArtistsGrid: View {
    @EnvironmentObject var store: LibraryStore
    @AppStorage("artistsByCount") private var byCount = false

    var body: some View {
        let artists = byCount ? store.artists.sorted { ($0.albums.count, $1.name) > ($1.albums.count, $0.name) } : store.artists
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(artists) { artist in
                        MosaicTile(hashes: artist.covers, symbol: "music.mic", title: artist.name,
                                   caption: counted(artist.albums.count, "album", "albums")
                                       + (artist.appearsOn.isEmpty ? "" : " · +\(artist.appearsOn.count)"), round: true)
                            .onTapGesture { store.openArtist = artist.id }
                            .modifier(AlbumsDrag(ids: artist.albums))
                            .help(artist.appearsOn.isEmpty ? artist.name : L("%1$@ also appears on %2$@", "\(artist.name)", "\(counted(artist.appearsOn.count, "other album", "other albums"))"))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

struct LibraryGenresGrid: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        let groups = Dictionary(grouping: store.albums, by: \.genre)
        let names = (Genres.families + [Genres.none]).filter { groups[$0] != nil }
        VStack(spacing: 0) {
            GenresNotice()
            ScrollView {
                LazyVGrid(columns: genreColumns, alignment: .leading, spacing: 38) {
                    ForEach(names, id: \.self) { name in
                        let albums = groups[name] ?? []
                        let artists = Set(albums.filter { !LibraryBrowse.isVarious($0) }.map { LibraryBrowse.artistKey($0.artist) }).count
                        MosaicTile(hashes: covers(albums), symbol: name == Genres.none ? "questionmark" : "guitars", title: name,
                                   caption: counted(albums.count, "album", "albums") + (artists > 0 ? " · " + counted(artists, "artist", "artists") : ""))
                            // Its own page, as an artist has: the view stays "Genres", to come back to.
                            .onTapGesture {
                                store.genreFilter = name
                                store.filter = .all
                            }
                            .modifier(AlbumsDrag(ids: albums.map(\.id)))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 28).padding(.top, 10)
            }
        }
    }

    /// Four covers of different artists when possible.
    private func covers(_ albums: [LibraryAlbum]) -> [String] {
        var seen: Set<String> = [], result: [String] = []
        for album in albums.sorted(by: { $0.newest > $1.newest }) where !album.coverHash.isEmpty && seen.insert(album.artist).inserted {
            result.append(album.coverHash)
            if result.count == 4 { break }
        }
        return result.isEmpty ? Array(albums.map(\.coverHash).filter { !$0.isEmpty }.prefix(1)) : result
    }
}

/// The decades of the collection, as the families of genres are shown.
struct LibraryYearsGrid: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        let decades = store.decades
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: genreColumns, alignment: .leading, spacing: 38) {
                    ForEach(decades) { decade in
                        MosaicTile(hashes: [], symbol: "calendar", title: decade.name,
                                   caption: counted(decade.count, "album", "albums"))
                            .onTapGesture {
                                store.decadeFilter = LibraryYearFilter(decade.decade)
                                store.filter = .all
                            }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 28).padding(.top, 10)
            }
        }
    }
}

/// Told while the index holds no composer.
struct ComposersNotice: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        if store.composers.isEmpty, !store.albums.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.brand)
                // Once every file has been read again, nothing more can come: the files name no composer.
                Text(store.readEverythingAgain
                     ? L("No composer is written in the files of this collection.")
                     : L("Composers appear as the collection is read again. “Read everything again” brings them all at once."))
                    // Takes the width left and wraps. A fixed height here empties the whole window.
                    .font(.callout).lineLimit(nil).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !store.readEverythingAgain {
                    Button(L("Read everything again")) { store.readAgain() }
                        .disabled(store.loading)
                }
            }
            .padding(12)
            .background(Color.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 24).padding(.bottom, 10)
        }
    }
}

/// The composers of the collection, as the artists are listed, without a portrait.
struct LibraryComposersGrid: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        let composers = store.composers
        VStack(spacing: 0) {
            ComposersNotice()
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(composers) { composer in
                        MosaicTile(hashes: [], symbol: "music.quarternote.3", title: composer.name,
                                   caption: counted(composer.count, "album", "albums"))
                            .onTapGesture {
                                store.composerFilter = composer.id
                                store.filter = .all
                            }
                            .modifier(AlbumsDrag(ids: composer.albums))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

/// The top folders of each place of the collection.
struct LibraryFoldersGrid: View {
    @EnvironmentObject var store: LibraryStore

    private func tile(_ folder: LibraryFolders.Folder) -> some View {
        MosaicTile(hashes: [], symbol: "folder", title: folder.name,
                   caption: counted(folder.count, "album", "albums"))
            .onTapGesture {
                store.folderFilter = folder.path
                store.filter = .all
            }
    }

    var body: some View {
        let trees = store.folderTrees
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    ForEach(trees) { tree in
                        VStack(alignment: .leading, spacing: 12) {
                            if trees.count > 1 {
                                Text(tree.sourceName).font(.title3.weight(.semibold))
                                    .padding(.horizontal, 24)
                            }
                            LazyVGrid(columns: genreColumns, alignment: .leading, spacing: 34) {
                                ForEach(tree.folders) { folder in tile(folder) }
                            }
                            .padding(.horizontal, 24)
                        }
                    }
                }
                .padding(.bottom, 28).padding(.top, 10)
            }
        }
    }
}

/// One decade: its albums, oldest year first.
struct LibraryDecadePage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let choice: LibraryYearFilter

    var body: some View {
        let shown = LibraryBrowse.albums(in: choice.decadeValue, from: store.albums)
        let onCard = store.onCard
        let title = LibraryBrowse.decadeName(choice.decadeValue)
        let playing = player.libraryAlbumID == "decade:" + choice.id
        let playTitle = playing ? (player.isPlaying ? L("Pause") : L("Resume")) : L("Play all")
        let playIcon = playing && player.isPlaying ? "pause.fill" : "play.fill"
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    BackLink(title: title, large: true) { store.decadeFilter = nil }
                        .keyboardShortcut(.cancelAction)
                        .help(L("Back") + " (Esc)")
                        .frame(minWidth: 160, alignment: .leading)
                        .layoutPriority(1)
                    Text([counted(shown.count, "album", "albums"), counted(shown.reduce(0) { $0 + $1.tracks.count }, "track", "tracks"),
                          AppModel.size(shown.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · "))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 12)
                    let actionRow = HStack(spacing: 8) {
                        Button {
                            if playing { player.toggle() }
                            else {
                                player.play(tracks: shown.flatMap(\.tracks), id: "decade:" + choice.id, name: title,
                                            cover: shown.first { !$0.coverHash.isEmpty }.flatMap { store.image($0.coverHash) })
                            }
                        } label: { Label(playTitle, systemImage: playIcon) }
                            .help(playTitle)
                        SendButton(help: L("Copy all their albums to the drive; those already there are skipped")) { store.send(shown.map(\.id), to: $0) }
                        AddToButton(tracks: { shown.flatMap(\.tracks) })
                    }
                    .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        actionRow.labelStyle(.iconOnly)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
            .overlay(alignment: .bottom) { Divider() }
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(shown) { album in
                        LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                            .onTapGesture { store.openAlbum = album.id }
                            .modifier(AlbumCarry(album: album))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

/// One folder: its subfolders first, then its own albums.
struct LibraryFolderPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let path: String

    private func heading(_ path: String, tree: LibraryFolders.Tree?) -> String {
        guard let tree else { return path }
        let base = tree.path == "/" ? "/" : tree.path + "/"
        let relative = path == tree.path ? "" : (path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path)
        let parts = relative.split(separator: "/").map(String.init)
        let name = parts.isEmpty ? tree.sourceName : parts.joined(separator: " / ")
        return store.folderTrees.count > 1 && !parts.isEmpty ? tree.sourceName + " › " + name : name
    }

    var body: some View {
        let folder = LibraryFolders.folder(at: path, in: store.folderTrees)
        let tree = LibraryFolders.tree(containing: path, in: store.folderTrees)
        let folders = folder?.folders ?? []
        let direct = (folder?.albums ?? []).compactMap { store.album($0) }
        let all = LibraryFolders.albums(under: path, from: store.albums)
        let onCard = store.onCard
        let title = heading(path, tree: tree)
        let playing = player.libraryAlbumID == "folder:" + path
        let playTitle = playing ? (player.isPlaying ? L("Pause") : L("Resume")) : L("Play all")
        let playIcon = playing && player.isPlaying ? "pause.fill" : "play.fill"
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    BackLink(title: title, large: true) {
                        if let parent = LibraryFolders.parent(of: path, in: store.folderTrees) {
                            store.folderFilter = parent.path
                        } else {
                            store.folderFilter = nil
                        }
                    }
                    .keyboardShortcut(.cancelAction)
                    .help(L("Back") + " (Esc)")
                    .frame(minWidth: 160, alignment: .leading)
                    .layoutPriority(1)
                    Text([counted(all.count, "album", "albums"), counted(all.reduce(0) { $0 + $1.tracks.count }, "track", "tracks"),
                          AppModel.size(all.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · "))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 12)
                    let actionRow = HStack(spacing: 8) {
                        Button {
                            if playing { player.toggle() }
                            else {
                                player.play(tracks: all.flatMap(\.tracks), id: "folder:" + path, name: title,
                                            cover: all.first { !$0.coverHash.isEmpty }.flatMap { store.image($0.coverHash) })
                            }
                        } label: { Label(playTitle, systemImage: playIcon) }
                            .help(playTitle)
                        SendButton(help: L("Copy all their albums to the drive; those already there are skipped")) { store.send(all.map(\.id), to: $0) }
                        AddToButton(tracks: { all.flatMap(\.tracks) })
                    }
                    .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        actionRow.labelStyle(.iconOnly)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
            .overlay(alignment: .bottom) { Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !folders.isEmpty {
                        LazyVGrid(columns: genreColumns, alignment: .leading, spacing: 34) {
                            ForEach(folders) { folder in
                                MosaicTile(hashes: [], symbol: "folder", title: folder.name,
                                           caption: counted(folder.count, "album", "albums"))
                                    .onTapGesture { store.folderFilter = folder.path }
                            }
                        }
                    }
                    if !direct.isEmpty {
                        LazyVGrid(columns: tileColumns, spacing: 22) {
                            ForEach(direct) { album in
                                LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                                    .onTapGesture { store.openAlbum = album.id }
                                    .modifier(AlbumCarry(album: album))
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 14)
            }
        }
    }
}

/// One composer: the albums with at least one of their tracks.
struct LibraryComposerPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let composer: String

    var body: some View {
        let found = store.composers.first { $0.id == composer }
        let shown = LibraryBrowse.albums(by: composer, from: store.albums)
        let title = found?.name ?? composer
        let onCard = store.onCard
        let playing = player.libraryAlbumID == "composer:" + composer
        let playTitle = playing ? (player.isPlaying ? L("Pause") : L("Resume")) : L("Play all")
        let playIcon = playing && player.isPlaying ? "pause.fill" : "play.fill"
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    BackLink(title: title, large: true) { store.composerFilter = nil }
                        .keyboardShortcut(.cancelAction)
                        .help(L("Back") + " (Esc)")
                        .frame(minWidth: 160, alignment: .leading)
                        .layoutPriority(1)
                    Text([counted(shown.count, "album", "albums"), counted(shown.reduce(0) { $0 + $1.tracks.count }, "track", "tracks"),
                          AppModel.size(shown.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · "))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 12)
                    let actionRow = HStack(spacing: 8) {
                        Button {
                            if playing { player.toggle() }
                            else {
                                player.play(tracks: shown.flatMap(\.tracks), id: "composer:" + composer, name: title,
                                            cover: shown.first { !$0.coverHash.isEmpty }.flatMap { store.image($0.coverHash) })
                            }
                        } label: { Label(playTitle, systemImage: playIcon) }
                            .help(playTitle)
                        SendButton(help: L("Copy all their albums to the drive; those already there are skipped")) { store.send(shown.map(\.id), to: $0) }
                        AddToButton(tracks: { shown.flatMap(\.tracks) })
                    }
                    .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        actionRow.labelStyle(.iconOnly)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
            .overlay(alignment: .bottom) { Divider() }
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(shown) { album in
                        LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                            .onTapGesture { store.openAlbum = album.id }
                            .modifier(AlbumCarry(album: album))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

/// What the search field found, by kind.
struct LibrarySearchResults: View {
    @EnvironmentObject var store: LibraryStore
    /// The tracks chosen by a click, in the order the rows are shown.
    @State private var chosen = PlayerSelection<String>()

    /// What “Add to” carries: the chosen tracks when this one is part of them, else this one.
    private func carried(_ track: LibraryTrack, in shown: [LibraryTrack]) -> [LibraryTrack] {
        chosen.ids.contains(track.id) ? shown.filter { chosen.ids.contains($0.id) } : [track]
    }

    private func title(_ text: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.title3.weight(.semibold))
            Text("\(count)").font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 6)
    }

    var body: some View {
        let found = store.searchIndex.find(store.search)
        let onCard = store.onCard
        // Looked up by name once, not by going through the collection for each line.
        let known = Dictionary(store.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let albums = found.albums.compactMap { known[$0.id] }
        // The tracks whose album is still there, in the order the rows are shown.
        let shown = found.tracks.filter { known[$0.albumID] != nil }.map(\.track)
        let order = shown.map(\.id)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !found.artists.isEmpty {
                    title(L("Artists"), found.artists.count)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 18)], spacing: 16) {
                        ForEach(found.artists.prefix(24)) { artist in
                            MosaicTile(hashes: artist.covers, symbol: "music.mic", title: artist.name,
                                       caption: counted(artist.albums.count, "album", "albums"), round: true)
                                .onTapGesture { store.openArtist = artist.id }
                                .modifier(AlbumsDrag(ids: artist.albums))
                        }
                    }
                }
                if !albums.isEmpty {
                    title(L("Albums"), albums.count)
                    LazyVGrid(columns: tileColumns, spacing: 22) {
                        // The first ones, as for the artists and the tracks: a letter alone matches
                        // most of a collection, and drawing it all made typing wait.
                        ForEach(albums.prefix(48)) { album in
                            LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                                .onTapGesture { store.openAlbum = album.id }
                                .modifier(AlbumCarry(album: album))
                        }
                    }
                }
                if !found.tracks.isEmpty {
                    title(L("Tracks"), found.tracks.count)
                    // Lazy: the lines out of sight are not made, and a letter typed no longer waits
                    // for sixty of them.
                    LazyVStack(spacing: 2) {
                        ForEach(found.tracks) { hit in
                            if let album = known[hit.albumID] {
                                HStack(spacing: 0) {
                                    LibraryTrackRow(
                                        track: hit.track, album: album, showsAlbum: true,
                                        selected: chosen.ids.contains(hit.track.id),
                                        choose: { chosen.choose(hit.track.id, in: order, modifiers: NSEvent.modifierFlags) },
                                        carried: { carried(hit.track, in: shown) })
                                        .modifier(TracksDrag(paths: {
                                            chosen.ids.contains(hit.track.id) ? carried(hit.track, in: shown).map(\.id) : [hit.track.id]
                                        }))
                                    Button { store.openAlbum = album.id } label: { Image(systemName: "chevron.right") }
                                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 8)
                                        .help(L("Open “%@”", "\(album.title)"))
                                }
                            }
                        }
                    }
                    if found.tracks.count >= 60 {
                        Text(L("Only the first 60 tracks are shown: narrow the search.")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if found.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: L("Nothing matches “%@”.", "\(store.search)"),
                               actionTitle: L("Clear the search")) { store.search = "" }
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
        // Another search is another list: nothing stays chosen from the one before.
        .onChange(of: store.search) { _, _ in chosen = PlayerSelection() }
    }
}

/// A genre: its albums, all of them or those of one of its styles. The same page as an artist's.
struct LibraryGenrePage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let genre: String

    var body: some View {
        let all = store.albums.filter { $0.genre == genre }
        let styles = Array(Set(all.map(\.genreDetail).filter { !$0.isEmpty })).sorted()
        let shown = all.filter { store.detailFilter == nil || $0.genreDetail == store.detailFilter }
            .sorted { ($0.artist.lowercased(), $0.year, $0.title.lowercased()) < ($1.artist.lowercased(), $1.year, $1.title.lowercased()) }
        let onCard = store.onCard
        let playing = player.libraryAlbumID == "genre:" + genre
        let playTitle = playing ? (player.isPlaying ? L("Pause") : L("Resume")) : L("Play all")
        let playIcon = playing && player.isPlaying ? "pause.fill" : "play.fill"
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    BackLink(title: genre, large: true) { store.genreFilter = nil }
                        .keyboardShortcut(.cancelAction)
                        .help(L("Back") + " (Esc)")
                        .frame(minWidth: 160, alignment: .leading)
                        .layoutPriority(1)
                    Text([counted(shown.count, "album", "albums"), counted(shown.reduce(0) { $0 + $1.tracks.count }, "track", "tracks"),
                          AppModel.size(shown.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · "))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 12)
                    let actionRow = HStack(spacing: 8) {
                        Button {
                            if playing { player.toggle() }
                            else {
                                player.play(tracks: shown.flatMap(\.tracks), id: "genre:" + genre, name: genre,
                                            cover: shown.first { !$0.coverHash.isEmpty }.flatMap { store.image($0.coverHash) })
                            }
                        } label: { Label(playTitle, systemImage: playIcon) }
                            .help(playTitle)
                        SendButton(help: L("Copy all their albums to the drive; those already there are skipped")) { store.send(shown.map(\.id), to: $0) }
                        AddToButton(tracks: { shown.flatMap(\.tracks) })
                    }
                    .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        actionRow.labelStyle(.iconOnly)
                    }
                }
                // The precise genres written in the files of this family.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 26) {
                        FilterTab(title: L("Albums"), count: all.count, selected: store.detailFilter == nil) { store.detailFilter = nil }
                        if styles.count > 1 {
                            ForEach(styles, id: \.self) { style in
                                FilterTab(title: style, count: all.filter { $0.genreDetail == style }.count, selected: store.detailFilter == style) { store.detailFilter = style }
                            }
                        }
                    }
                }
                .overlay(alignment: .bottom) { Divider() }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(shown) { album in
                        LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                            .onTapGesture { store.openAlbum = album.id }
                            .modifier(AlbumCarry(album: album))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

/// An artist: their albums, then the albums of others they have a track on.
struct LibraryArtistPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let artist: LibraryArtist

    /// Their own albums, or those they only appear on.
    @State private var showsGuest = false

    var body: some View {
        let own = artist.albums.compactMap { store.album($0) }
        let guest = artist.appearsOn.compactMap { store.album($0) }
        let onCard = store.onCard
        let playing = player.libraryAlbumID == "artist:" + artist.id
        let shown = showsGuest && !guest.isEmpty ? guest : own
        let playTitle = playing ? (player.isPlaying ? L("Pause") : L("Resume")) : L("Play all")
        let playIcon = playing && player.isPlaying ? "pause.fill" : "play.fill"
        // The same page as the rest of the collection: a head on two lines, then the grid.
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    BackLink(title: artist.name, large: true) { store.openArtist = nil }
                        .keyboardShortcut(.cancelAction)
                        .help(L("Back") + " (Esc)")
                        .frame(minWidth: 160, alignment: .leading)
                        .layoutPriority(1)
                    Text([counted(own.count, "album", "albums"), counted(own.reduce(0) { $0 + $1.tracks.count }, "track", "tracks"),
                          AppModel.size(own.reduce(Int64(0)) { $0 + $1.bytes })].joined(separator: " · "))
                        .font(.title3).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .padding(.leading, 6)
                    Spacer(minLength: 12)
                    let actionRow = HStack(spacing: 8) {
                        Button {
                            if playing { player.toggle() }
                            else {
                                let tracks = own.sorted { ($0.year, $0.title) < ($1.year, $1.title) }.flatMap(\.tracks)
                                player.play(tracks: tracks, id: "artist:" + artist.id, name: artist.name, cover: artist.covers.first.flatMap { store.image($0) })
                            }
                        } label: { Label(playTitle, systemImage: playIcon) }
                            .help(playTitle)
                        SendButton(help: L("Copy all their albums to the drive; those already there are skipped")) { store.send(own.map(\.id), to: $0) }
                        AddToButton(tracks: { own.sorted { ($0.year, $0.title) < ($1.year, $1.title) }.flatMap(\.tracks) })
                    }
                    .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        actionRow
                        actionRow.labelStyle(.iconOnly)
                    }
                }
                HStack(spacing: 26) {
                    FilterTab(title: L("Albums"), count: own.count, selected: !(showsGuest && !guest.isEmpty)) { showsGuest = false }
                    if !guest.isEmpty {
                        FilterTab(title: L("Also appears on"), count: guest.count, selected: showsGuest) { showsGuest = true }
                    }
                    Spacer(minLength: 0)
                }
                .overlay(alignment: .bottom) { Divider() }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(shown) { album in
                        LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                            .onTapGesture { store.openAlbum = album.id }
                            .modifier(AlbumCarry(album: album))
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
            }
        }
    }
}

/// While covers are searched online: what is being asked, and the last picture that came back.
struct CoverSearchCard: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        if let job = store.coverJob {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if job.lastHash.isEmpty {
                        CoverPlaceholder(symbol: "photo").clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        LibraryCover(hash: job.lastHash, radius: 10).id(job.lastHash).transition(.opacity)
                    }
                }
                .frame(width: 76, height: 76)
                .animation(.easeOut(duration: 0.3), value: job.lastHash)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L("Cover search")).font(.callout.weight(.semibold))
                    }
                    Text(job.current.isEmpty ? " " : job.current).font(.caption).lineLimit(1).truncationMode(.middle)
                    Bar(value: Double(job.done) / Double(max(job.total, 1)), height: 5)
                    HStack {
                        Text(L("%1$@ of %2$@ · %3$@", "\(job.done)", "\(job.total)", "\(counted(job.found, "found", "found"))")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Stop")) { store.stopCoverSearch() }
                    }
                    if !job.lastTitle.isEmpty {
                        Text(L("Last: %@", "\(job.lastTitle)")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .modifier(FloatingCard())
        }
    }
}

/// Réglages → Collection.
struct CollectionSettings: View {
    @ObservedObject var library: LibraryStore

    var body: some View {
        Form {
            Section {
                Picker(L("Organization"), selection: Binding(get: { library.unified }, set: { library.setUnified($0) })) {
                    Text(L("One collection")).tag(true)
                    Text(L("Separate collections")).tag(false)
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text(L("Organization")) } footer: {
                note(L("One collection: all your music is gathered, wherever the files are; you add as many locations as you like. Separate collections: one collection per location. Changing your mind reads no file again."))
            }
            Section {
                Button(L("Read everything again")) { library.readAgain() }
                    .buttonStyle(.pill(.secondary))
                    .disabled(library.loading || library.tracks.isEmpty)
            }
        }
    }
}

/// The window of a collection: its name and the folders it is read from, to see, change, remove and add.
struct CollectionPlacesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    let libraryID: UUID
    @State private var name = ""
    /// The name is shown; it becomes a field only when asked, so that opening the window edits nothing.
    @State private var renaming = false
    @FocusState private var nameFocused: Bool

    private func symbol(_ place: MusicSource) -> String {
        switch place.media.kind {
        case "network": return "network"
        case "mac": return "folder.fill"
        default: return "externaldrive.fill"
        }
    }

    private func row(_ place: MusicSource, alone: Bool) -> some View {
        let root = store.root(place)
        return HStack(spacing: 12) {
            Image(systemName: symbol(place)).font(.title3).foregroundStyle(root == nil ? Color.orange : Color.brand).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.label).font(.headline).lineLimit(1)
                Text(root?.path ?? place.lastPath).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if root == nil { Text(L("not connected")).font(.caption).foregroundStyle(.orange) }
            }
            Spacer(minLength: 8)
            if let root {
                if !alone {
                    RoundIconButton(icon: store.sourceFilter == place.id ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease",
                                    help: store.sourceFilter == place.id ? L("All locations") : L("Show only its albums")) {
                        store.sourceFilter = store.sourceFilter == place.id ? nil : place.id
                        if store.sourceFilter != nil { store.activeID = libraryID; store.openAlbum = nil; store.mode = .albums; model.editedCollection = nil }
                    }
                }
                RoundIconButton(icon: "folder", help: L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([root]) }
            } else if place.remount != nil {
                Button(L("Connect")) { store.connect(place) }
            }
            RoundIconButton(icon: "folder.badge.gearshape", help: L("Change the folder…")) { store.chooseReplacement(for: place) }
            RoundIconButton(icon: "trash", help: L("Remove this location")) {
                // The same question as from the sidebar; this window comes back after it.
                model.confirmation = Confirmation(
                    title: L("Remove this location"), summary: place.label, lines: [],
                    warning: nil, confirmLabel: L("Remove this location"), symbol: "minus.circle.fill", note: L("Nothing is deleted on its medium.")) { store.removeSource(place.id) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    var body: some View {
        let library = store.libraries.first { $0.id == libraryID }
        let places = library.map { store.sources(of: $0) } ?? []
        VStack(spacing: 18) {
            DialogHeader(symbol: "music.note.house.fill", tint: .collection, title: L("Collection locations"),
                         message: L("Your music collection, on the Mac or on a network volume. It is only read."))
            HStack(spacing: 10) {
                Text(L("Name")).foregroundStyle(.secondary)
                if renaming {
                    TextField(L("Name"), text: $name).textFieldStyle(.plain)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .focused($nameFocused)
                        .onSubmit { store.rename(libraryID, to: name); renaming = false }
                    RoundIconButton(icon: "checkmark", help: L("Rename")) { store.rename(libraryID, to: name); renaming = false }
                } else {
                    Text(library?.name ?? name).font(.headline).lineLimit(1)
                    Spacer(minLength: 8)
                    RoundIconButton(icon: "pencil", help: L("Rename…")) { renaming = true; nameFocused = true }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(spacing: 0) {
                ForEach(Array(places.enumerated()), id: \.element.id) { index, place in
                    if index > 0 { Divider().padding(.leading, 54) }
                    row(place, alone: places.count < 2)
                }
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 12) {
                PopMenu(items: store.mountedVolumes.map { volume in
                    PopItem(title: volume.lastPathComponent, icon: "externaldrive.connected.to.line.below") { store.add([volume], to: libraryID) }
                } + [PopItem(title: L("Choose one or more folders…"), icon: "folder", dividerBefore: !store.mountedVolumes.isEmpty) { store.addFolders(to: libraryID) }]) {
                    Label(L("Add a location…"), systemImage: "plus")
                }
                Spacer()
                Button(L("Done")) { if renaming { store.rename(libraryID, to: name) }; model.editedCollection = nil }
                    .buttonStyle(.pill(.primary)).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 540)
        .onAppear { name = library?.name ?? "" }
        // The last location removed, the collection goes with it.
        .onChange(of: library == nil) { _, gone in if gone { model.editedCollection = nil } }
    }
}

/// Albums of the collection are dragged to a drive from wherever they show: an artist or a genre carries all
/// its albums, a track or a cover its album.
struct AlbumsDrag: ViewModifier {
    @EnvironmentObject var store: LibraryStore
    let ids: [String]

    func body(content: Content) -> some View {
        content.onDrag {
            store.dragging = ids
            return NSItemProvider(object: ids.joined(separator: "\n") as NSString)
        }
    }
}

/// A track row of the collection, dragged: the tracks chosen when the row is one of them, else that track alone.
struct TracksDrag: ViewModifier {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    /// Paths in the order shown, read when the drag starts.
    let paths: () -> [String]
    static let mark = "io.github.tunemender.tracks"

    func body(content: Content) -> some View {
        content.onDrag {
            // Not albums: the cards of the drives must not light up for it.
            store.dragging = []
            model.draggingAlbums = []
            let provider = BrowserDrag.tracks(paths())
            // A mark of its own, read from the drop itself: the window knows these are not files to import.
            provider.registerDataRepresentation(forTypeIdentifier: TracksDrag.mark, visibility: .ownProcess) { done in done(Data(), nil); return nil }
            return provider
        }
    }
}

/// What an album tile of the collection lets be done wherever it is shown — the grid, the page of an artist,
/// the results of a search: dragged to a drive, and its menu.
struct AlbumCarry: ViewModifier {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let album: LibraryAlbum

    /// What a drag carries: the selection when the album is part of it, else the album alone.
    private var carried: [String] { store.selected.contains(album.id) ? Array(store.selected) : [album.id] }

    func body(content: Content) -> some View {
        content
            .onDrag {
                store.dragging = carried
                return NSItemProvider(object: store.dragging.joined(separator: "\n") as NSString)
            }
            .contextMenu {
                Button(L("Open")) { store.openAlbum = album.id }
                Button(L("Play")) { player.play(in: album, cover: store.image(album.coverHash)) }
                AddToMenu(tracks: { store.albums.filter { carried.contains($0.id) }.flatMap(\.tracks) })
                Divider()
                if model.destinations.count > 1 {
                    ForEach(model.destinations) { place in
                        Button(L("Send to “%@”", "\(place.label)")) { store.send(carried, to: place) }
                    }
                } else {
                    Button(L("Send to drive")) { store.send(carried) }.disabled(model.destinations.isEmpty)
                }
                Divider()
                Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: album.root)]) }
                Divider()
                Button(L("Delete from the collection…"), role: .destructive) { store.delete(carried) }
            }
    }
}
