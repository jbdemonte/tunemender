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
                        ZStack {
                            Rectangle().fill(.quaternary)
                            Image(systemName: symbol).font(.system(size: box.size.width * 0.3)).foregroundStyle(.secondary)
                        }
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

/// Told while genres are not in the index yet.
struct GenresNotice: View {
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        if store.needsGenres {
            HStack(spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.brand)
                Text("Les genres ne sont pas encore lus dans vos fichiers. « Actualiser » les relit tous une fois (une dizaine de minutes pour 12 000 fichiers sur un partage).")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Actualiser") { store.refresh() }
            }
            .padding(12)
            .background(Color.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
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
            HStack(spacing: 8) {
                Text(counted(artists.count, "artiste", "artistes")).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Chip(title: "Par nom", count: nil, tint: Color.brand, selected: !byCount) { byCount = false }
                Chip(title: "Par nombre d'albums", count: nil, tint: Color.brand, selected: byCount) { byCount = true }
            }
            .padding(.horizontal, 24).padding(.bottom, 10)
            ScrollView {
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(artists) { artist in
                        MosaicTile(hashes: artist.covers, symbol: "music.mic", title: artist.name,
                                   caption: counted(artist.albums.count, "album", "albums")
                                       + (artist.appearsOn.isEmpty ? "" : " · +\(artist.appearsOn.count)"), round: true)
                            .onTapGesture { store.openArtist = artist.id }
                            .help(artist.appearsOn.isEmpty ? artist.name : "\(artist.name) apparaît aussi sur \(counted(artist.appearsOn.count, "autre album", "autres albums"))")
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
                LazyVGrid(columns: tileColumns, spacing: 22) {
                    ForEach(names, id: \.self) { name in
                        let albums = groups[name] ?? []
                        let artists = Set(albums.filter { !LibraryBrowse.isVarious($0) }.map { LibraryBrowse.artistKey($0.artist) }).count
                        MosaicTile(hashes: covers(albums), symbol: name == Genres.none ? "questionmark" : "guitars", title: name,
                                   caption: counted(albums.count, "album", "albums") + (artists > 0 ? " · " + counted(artists, "artiste", "artistes") : ""))
                            .onTapGesture {
                                store.genreFilter = name
                                store.filter = .all
                                store.mode = .albums
                            }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 6)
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

/// What the search field found, by kind.
struct LibrarySearchResults: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player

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
        let albums = found.albums.compactMap { store.album($0.id) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !found.artists.isEmpty {
                    title("Artistes", found.artists.count)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 140), spacing: 18)], spacing: 16) {
                        ForEach(found.artists.prefix(24)) { artist in
                            MosaicTile(hashes: artist.covers, symbol: "music.mic", title: artist.name,
                                       caption: counted(artist.albums.count, "album", "albums"), round: true)
                                .onTapGesture { store.openArtist = artist.id }
                        }
                    }
                }
                if !albums.isEmpty {
                    title("Albums", albums.count)
                    LazyVGrid(columns: tileColumns, spacing: 22) {
                        ForEach(albums) { album in
                            LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                                .onTapGesture { store.openAlbum = album.id }
                        }
                    }
                }
                if !found.tracks.isEmpty {
                    title("Titres", found.tracks.count)
                    VStack(spacing: 2) {
                        ForEach(found.tracks) { hit in
                            if let album = store.album(hit.albumID) {
                                HStack(spacing: 0) {
                                    LibraryTrackRow(track: hit.track, album: album, showsAlbum: true)
                                    Button { store.openAlbum = album.id } label: { Image(systemName: "chevron.right") }
                                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 8)
                                        .help("Ouvrir « \(album.title) »")
                                }
                            }
                        }
                    }
                    if found.tracks.count >= 60 {
                        Text("Seuls les 60 premiers titres sont affichés : précisez la recherche.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if found.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Rien ne correspond à « \(store.search) ».").font(.title3).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
    }
}

/// An artist: their albums, then the albums of others they have a track on.
struct LibraryArtistPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var player: Player
    let artist: LibraryArtist

    var body: some View {
        let own = artist.albums.compactMap { store.album($0) }
        let guest = artist.appearsOn.compactMap { store.album($0) }
        let onCard = store.onCard
        let playing = player.libraryAlbumID == "artist:" + artist.id
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Button { store.openArtist = nil } label: { HStack(spacing: 5) { Image(systemName: "chevron.left"); Text("Retour") } }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                }
                HStack(alignment: .bottom, spacing: 28) {
                    CoverMosaic(hashes: artist.covers, symbol: "music.mic", radius: 400).frame(width: 190, height: 190)
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Artiste").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        Text(artist.name).font(.system(size: 38, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                        Text([counted(own.count, "album", "albums"), counted(own.reduce(0) { $0 + $1.tracks.count }, "piste", "pistes"),
                              AppModel.size(own.reduce(Int64(0)) { $0 + $1.bytes }),
                              Array(Set(own.map(\.genre).filter { $0 != Genres.none })).sorted().joined(separator: ", ")]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 10) {
                            Button {
                                if playing { player.toggle() }
                                else {
                                    let tracks = own.sorted { ($0.year, $0.title) < ($1.year, $1.title) }.flatMap(\.tracks)
                                    player.play(tracks: tracks, id: "artist:" + artist.id, name: artist.name, cover: artist.covers.first.flatMap { store.image($0) })
                                }
                            } label: {
                                Label(playing ? (player.isPlaying ? "Pause" : "Reprendre") : "Tout lire", systemImage: playing && player.isPlaying ? "pause.fill" : "play.fill")
                            }
                            Button { store.send(own.map(\.id)) } label: { Label("Envoyer sur la carte", systemImage: "sdcard") }
                                .buttonStyle(.pill(.primary)).disabled(model.source == nil)
                                .help(model.source == nil ? "Insérez une carte SD, ou ouvrez un dossier de destination" : "Copier tous ses albums sur la carte ; ceux qui y sont déjà sont sautés")
                        }
                        .controlSize(.large).padding(.top, 12)
                    }
                    Spacer(minLength: 0)
                }
                section("Albums", own, onCard: onCard)
                if !guest.isEmpty { section("Apparaît aussi sur", guest, onCard: onCard) }
            }
            .frame(maxWidth: 1080, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func section(_ title: String, _ albums: [LibraryAlbum], onCard: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold))
            LazyVGrid(columns: tileColumns, spacing: 22) {
                ForEach(albums) { album in
                    LibraryTile(album: album, onCard: onCard.contains(album.matchKey))
                        .onTapGesture { store.openAlbum = album.id }
                }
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
                        RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                            .overlay { Image(systemName: "photo").font(.title2).foregroundStyle(.secondary) }
                    } else {
                        LibraryCover(hash: job.lastHash, radius: 8).id(job.lastHash).transition(.opacity)
                    }
                }
                .frame(width: 76, height: 76)
                .animation(.easeOut(duration: 0.3), value: job.lastHash)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Recherche de pochettes").font(.callout.weight(.semibold))
                    }
                    Text(job.current.isEmpty ? " " : job.current).font(.caption).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                    HStack {
                        Text("\(job.done) sur \(job.total) · \(counted(job.found, "trouvée", "trouvées"))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        Spacer()
                        Button("Arrêter") { store.stopCoverSearch() }.controlSize(.small)
                    }
                    if !job.lastTitle.isEmpty {
                        Text("Dernière : \(job.lastTitle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(12)
            .frame(width: 360, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
        }
    }
}

/// Réglages → Collection.
struct CollectionSettings: View {
    @ObservedObject var library: LibraryStore

    var body: some View {
        Form {
            Section {
                Picker("Organisation", selection: Binding(get: { library.unified }, set: { library.setUnified($0) })) {
                    Text("Une seule collection").tag(true)
                    Text("Collections séparées").tag(false)
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Organisation") } footer: {
                Text("Une seule collection : toute votre musique est réunie, où que soient les fichiers ; vous y ajoutez autant d'emplacements que vous voulez. Collections séparées : une collection par emplacement. Changer d'avis ne relit aucun fichier.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
