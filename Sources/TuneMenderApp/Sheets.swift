import SwiftUI
import AppKit
import TuneMenderCore

struct ProgressCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let status = model.progress?.library {
            LibraryProgressCard(title: model.progress?.title ?? "", status: status)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(spacing: 14) {
            DialogIcon(symbol: model.progress?.place == .online ? "globe" : model.progress?.place == .collection ? "music.note.house.fill" : "sdcard.fill",
                       tint: .accentColor)
            Text(model.progress?.title ?? "").font(.title3).bold()
            if let progress = model.progress, !progress.albumTitle.isEmpty {
                HStack(spacing: 14) {
                    Group {
                        if let image = progress.coverImage ?? model.library.image(progress.coverHash) {
                            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            ZStack { Rectangle().fill(.quaternary); Image(systemName: "music.note").font(.title).foregroundStyle(.secondary) }
                        }
                    }
                    .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                    .id(progress.coverHash).transition(.opacity)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(progress.albumTitle).font(.headline).lineLimit(1)
                        if !progress.albumArtist.isEmpty { Text(progress.albumArtist).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        if !progress.conversion.isEmpty {
                            Label("Conversion " + progress.conversion, systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.orange, in: Capsule())
                                .padding(.top, 2)
                                .help("Le profil demande des fichiers plus légers : la copie sur la carte est un MP3, l'original n'est pas touché")
                        }
                        if !progress.stage.isEmpty { Text(progress.stage).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        if !progress.note.isEmpty {
                            Label(progress.note, systemImage: "sparkles").font(.caption.weight(.medium)).foregroundStyle(.green).lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .animation(.easeOut(duration: 0.25), value: progress.coverHash)
            }
            if let progress = model.progress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                HStack {
                    Text("\(progress.done) sur \(progress.total)")
                    Spacer()
                    if let remaining = progress.remaining { Text("reste \(LibraryProgressCard.left(remaining))") }
                    else if progress.done < progress.total { Text("en cours…") }
                }
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.large)
            }
            if let detail = model.progress?.detail, !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                    .truncationMode(.middle).frame(maxWidth: .infinity)
            }
            if model.progress?.place == .collection {
                Label("Ne débranchez pas le disque ou le partage de la collection", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else if model.progress?.place != .online {
                Label(model.sourceIsVolume ? "Ne retirez pas la carte" : "N'enlevez pas le dossier de destination", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label("Seuls le titre et l'artiste des albums sont envoyés à musicbrainz.org", systemImage: "globe")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Annuler") { model.cancel() }.controlSize(.large)
        }
        .padding(28)
        .frame(width: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
    }
}

/// What is shown while a library is read: what is being read and running totals. Nothing here touches the card.
struct LibraryProgressCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: LibraryStore
    let title: String
    let status: LibraryIndex.Status

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                Group {
                    if status.reading, !status.coverHash.isEmpty {
                        LibraryCover(hash: status.coverHash, radius: 10)
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(Color.purple.opacity(0.18))
                            .overlay { Image(systemName: "music.note.house.fill").font(.title).foregroundStyle(.purple) }
                    }
                }
                .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title3).bold().lineLimit(1)
                    if status.coverFoldersTotal > 0 {
                        Text("Dernière étape : pochettes rangées dans les dossiers").foregroundStyle(.secondary).lineLimit(2)
                    } else if status.reading {
                        Text(status.album.isEmpty ? " " : status.album).lineLimit(1)
                        Text(status.artist.isEmpty ? " " : status.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text("Recherche des fichiers de musique…").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if status.coverFoldersTotal > 0 {
                VStack(spacing: 6) {
                    ProgressView(value: Double(status.coverFoldersDone), total: Double(status.coverFoldersTotal))
                    Text("\(status.coverFoldersDone.formatted()) sur \(status.coverFoldersTotal.formatted()) dossiers")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if status.reading, status.total > 0 {
                VStack(spacing: 6) {
                    ProgressView(value: Double(status.done), total: Double(status.total))
                    HStack {
                        Text("\(status.done.formatted()) sur \(status.total.formatted()) fichiers")
                        Spacer()
                        if let rate = status.rate, let remaining = status.remaining, status.done < status.total {
                            Text("\(Int(rate.rounded())) fichiers/s · reste \(Self.left(remaining))")
                        }
                    }
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                ProgressView().progressViewStyle(.linear)
            }

            HStack(spacing: 8) {
                if status.reading {
                    stat(status.albums.formatted(), "Albums")
                    stat(status.artists.formatted(), "Artistes")
                    stat(AppModel.size(status.bytes), "Taille")
                    stat(Self.length(status.seconds), "Durée")
                } else {
                    stat(status.done.formatted(), "Fichiers trouvés")
                    stat(AppModel.size(status.bytes), "Taille")
                }
            }

            Label(status.folder.isEmpty ? " " : status.folder, systemImage: "folder")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Label("Lecture seule : rien n'est modifié dans la bibliothèque", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Arrêter") { model.cancel() }
                    .help("Ce qui est déjà lu est gardé : « Actualiser » reprendra la suite.")
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    static func left(_ seconds: Double) -> String {
        seconds < 50 ? "moins d'une minute" : "environ \(Int((seconds / 60).rounded(.up))) min"
    }

    /// "2 ans 40 j", "3 j 4 h", "12 h 30", "45 min".
    static func length(_ seconds: Int) -> String {
        let minutes = seconds / 60, hours = minutes / 60
        let days = hours / 24
        if days >= 365 { return "\(days / 365) an\(days >= 730 ? "s" : "") \(days % 365) j" }
        if hours >= 48 { return "\(hours / 24) j \(hours % 24) h" }
        if hours >= 1 { return "\(hours) h \(String(format: "%02d", minutes % 60))" }
        return "\(minutes) min"
    }
}

/// The round tinted symbol at the top of a dialog.
struct DialogIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 60, height: 60)
            .background(tint.opacity(0.16), in: Circle())
    }
}

/// Icon, title and message of a dialog, centred.
struct DialogHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    var message: String?

    var body: some View {
        VStack(spacing: 10) {
            DialogIcon(symbol: symbol, tint: tint)
            Text(title).font(.title2).bold().multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lines of a recap or report, one row each, with a symbol telling how it went.
struct LinesList: View {
    let lines: [String]

    /// "Échec — x" and "Sauté — x" rows get their own symbol; "Album — détail" rows are split in two.
    private func parts(_ line: String) -> (symbol: String, tint: Color, title: String, detail: String?) {
        let pieces = line.components(separatedBy: " — ")
        let head = pieces[0], rest = pieces.count > 1 ? pieces.dropFirst().joined(separator: " — ") : nil
        switch head {
        case "Échec": return ("xmark.circle.fill", .red, rest ?? head, nil)
        case "Sauté": return ("arrow.uturn.right.circle.fill", .orange, rest ?? head, nil)
        default:
            if let rest, rest.hasPrefix("impossible") { return ("xmark.circle.fill", .red, head, rest) }
            if let rest, rest.hasPrefix("à compléter") { return ("hand.point.right.fill", .orange, head, rest) }
            return (rest == nil ? "circle.fill" : "music.note", .secondary, head, rest)
        }
    }

    var body: some View {
        if !lines.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let row = parts(line)
                        if index > 0 { Divider().padding(.leading, 38) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: row.symbol)
                                .font(row.symbol == "circle.fill" ? .system(size: 6) : .body)
                                .foregroundStyle(row.tint).frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title).fixedSize(horizontal: false, vertical: true)
                                if let detail = row.detail {
                                    Text(detail).font(.callout).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: 260)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct ConfirmationView: View {
    @EnvironmentObject var model: AppModel
    let confirmation: Confirmation

    var body: some View {
        VStack(spacing: 18) {
            DialogHeader(symbol: confirmation.warning == nil ? "square.and.arrow.down.fill" : "exclamationmark.triangle.fill",
                         tint: confirmation.warning == nil ? .accentColor : .orange,
                         title: confirmation.title, message: confirmation.summary)
            SubjectList(subjects: confirmation.subjects)
            LinesList(lines: confirmation.lines)
            if let warning = confirmation.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack(spacing: 12) {
                Button { model.confirmation = nil } label: { Text("Annuler").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    model.confirmation = nil
                    confirmation.action()
                } label: { Text(confirmation.confirmLabel).frame(maxWidth: .infinity) }
                    .buttonStyle(.pill(.primary))
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 500)
    }
}

extension ConfirmationView {
    static func facts(_ album: LibraryAlbum) -> String {
        let minutes = album.duration / 60_000
        let duration = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : "\(minutes) min"
        let formats = Set(album.tracks.map { ($0.path as NSString).pathExtension.uppercased() }).sorted().joined(separator: " + ")
        var parts = [counted(album.tracks.count, "piste", "pistes"), duration, formats, AppModel.size(album.bytes)]
        if album.discs.count > 1 { parts.insert("\(album.discs.count) disques", at: 1) }
        return parts.joined(separator: " · ")
    }
}

/// The albums a dialog is about. One: its cover in large. Several: a list that scrolls.
struct SubjectList: View {
    let subjects: [DialogSubject]

    private func cover(_ subject: DialogSubject, side: CGFloat) -> some View {
        Group {
            if let image = subject.image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side > 60 ? 8 : 5))
    }

    private func row(_ subject: DialogSubject, side: CGFloat) -> some View {
        HStack(spacing: side > 60 ? 16 : 11) {
            cover(subject, side: side).shadow(color: .black.opacity(0.3), radius: side > 60 ? 8 : 2, y: 2)
            VStack(alignment: .leading, spacing: side > 60 ? 4 : 1) {
                Text(subject.title).font(side > 60 ? .title3.weight(.semibold) : .callout.weight(.medium)).lineLimit(side > 60 ? 2 : 1)
                if !subject.subtitle.isEmpty {
                    Text(subject.subtitle).font(side > 60 ? .body : .caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !subject.facts.isEmpty {
                    Text(subject.facts).font(.caption).foregroundStyle(side > 60 ? .secondary : .tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    var body: some View {
        if subjects.count == 1 {
            row(subjects[0], side: 110)
                .padding(14)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        } else if !subjects.isEmpty {
            ScrollView {
                LazyVStack(spacing: 8) { ForEach(subjects) { row($0, side: 44) } }.padding(12)
            }
            .frame(maxHeight: min(CGFloat(subjects.count) * 52 + 24, 240))
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var model: AppModel
    let report: ReportSheet

    private var look: (symbol: String, tint: Color) {
        switch report.kind {
        case .success: return ("checkmark.circle.fill", .green)
        case .warning: return ("exclamationmark.triangle.fill", .orange)
        case .info: return ("info.circle.fill", .accentColor)
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            DialogHeader(symbol: look.symbol, tint: look.tint, title: report.title, message: report.message)
            SubjectList(subjects: report.subjects)
            LinesList(lines: report.lines)
            if let backup = report.backup {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text("Les pochettes d'origine sont sauvegardées sur ce Mac.").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                        .buttonStyle(.link)
                }
            }
            Button { model.report = nil } label: { Text("OK").frame(maxWidth: .infinity) }
                .buttonStyle(.pill(.primary))
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 500)
    }
}

/// Looks an album up on MusicBrainz and lets the user pick a cover from Cover Art Archive.
struct CoverSearchView: View {
    @EnvironmentObject var model: AppModel
    let album: Album
    @State private var albumName = ""
    @State private var artist = ""
    @State private var candidates: [CoverCandidate] = []
    @State private var state: SearchState = .idle
    @State private var search: CoverSearch?

    enum SearchState: Equatable {
        case idle, searching, downloading, empty
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chercher une pochette").font(.headline)
            HStack {
                TextField("Album", text: $albumName)
                TextField("Artiste (vide pour une compilation)", text: $artist)
                Button("Chercher") { runSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(albumName.trimmingCharacters(in: .whitespaces).isEmpty || state == .searching || state == .downloading)
            }
            .textFieldStyle(.roundedBorder)
            Text("Le nom de l'album et de l'artiste sont envoyés à musicbrainz.org.")
                .font(.caption).foregroundStyle(.secondary)

            Group {
                switch state {
                case .searching: ProgressView("Recherche…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .downloading: ProgressView("Téléchargement…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty: Text("Aucune pochette trouvée. Essayez d'autres mots.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let reason):
                    VStack(spacing: 8) {
                        Text(reason).foregroundStyle(.secondary)
                        Button("Réessayer") { runSearch() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .idle:
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                            ForEach(candidates) { candidate in
                                Button { pick(candidate) } label: {
                                    VStack(spacing: 4) {
                                        CoverThumbnail(image: Thumbnails.make(candidate.thumbnail, maxSide: 300), side: 150)
                                        Text(candidate.title).lineLimit(1)
                                        Text([candidate.artist, candidate.year, candidate.country,
                                              candidate.trackCount > 0 ? "\(candidate.trackCount) pistes" : ""]
                                            .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .frame(height: 380)

            HStack {
                Spacer()
                Button("Fermer", role: .cancel) { model.searchAlbum = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 700)
        .onAppear {
            albumName = album.displayName
            let albumArtist = album.displayArtist
            artist = albumArtist == "Divers interprètes" ? "" : albumArtist
            search = model.onlineSearch
        }
    }

    private func runSearch() {
        guard let search else { return }
        state = .searching
        candidates = []
        Task {
            do {
                let found = try await search.search(album: albumName, artist: artist)
                candidates = found
                state = found.isEmpty ? .empty : .idle
            } catch {
                state = .failed(Self.describe(error))
            }
        }
    }

    private func pick(_ candidate: CoverCandidate) {
        guard let search else { return }
        state = .downloading
        Task {
            do {
                let data = try await search.download(candidate)
                model.setChosenCover(data, for: album)
                model.searchAlbum = nil
            } catch {
                state = .failed(Self.describe(error))
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if error is CoverSearchError { return error.localizedDescription }
        return "Connexion impossible. Vérifiez l'accès à Internet."
    }
}

/// Looks an album up on MusicBrainz and copies the official titles into the tag table.
struct TagSearchView: View {
    @EnvironmentObject var model: AppModel
    let album: Album
    @State private var albumName = ""
    @State private var artist = ""
    @State private var releases: [ReleaseSummary] = []
    @State private var state: CoverSearchView.SearchState = .idle
    @State private var search: CoverSearch?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compléter les tags depuis MusicBrainz").font(.headline)
            HStack {
                TextField("Album", text: $albumName)
                TextField("Artiste (vide pour une compilation)", text: $artist)
                Button("Chercher") { runSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(albumName.trimmingCharacters(in: .whitespaces).isEmpty || state == .searching || state == .downloading)
            }
            .textFieldStyle(.roundedBorder)
            Text("Le nom de l'album et de l'artiste sont envoyés à musicbrainz.org. Choisissez l'édition qui correspond : ses titres remplissent le tableau, et rien n'est écrit avant « Enregistrer ».")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Group {
                switch state {
                case .searching: ProgressView("Recherche…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .downloading: ProgressView("Lecture des titres…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty: Text("Aucun album trouvé. Essayez d'autres mots.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let reason):
                    VStack(spacing: 8) {
                        Text(reason).foregroundStyle(.secondary)
                        Button("Réessayer") { runSearch() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .idle:
                    List(releases) { release in
                        Button { pick(release) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(release.title)
                                    Text([release.artist, release.year, release.country].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(release.trackCount) pistes")
                                    .foregroundStyle(release.trackCount == album.tracks.count ? .primary : .secondary)
                                    .fontWeight(release.trackCount == album.tracks.count ? .semibold : .regular)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 320)

            HStack {
                Text("Cet album a \(album.tracks.count) pistes.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Fermer", role: .cancel) { model.tagSearchAlbum = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear {
            albumName = album.displayName
            let albumArtist = album.displayArtist
            artist = albumArtist == "Divers interprètes" ? "" : albumArtist
            search = model.onlineSearch
            runSearch()
        }
    }

    private func describe(_ error: Error) -> String {
        error is CoverSearchError ? error.localizedDescription : "Connexion impossible. Vérifiez l'accès à Internet."
    }

    private func runSearch() {
        guard let search else { return }
        state = .searching
        releases = []
        let wanted = album.tracks.count
        Task {
            do {
                let found = try await search.releases(album: albumName, artist: artist)
                // Editions with the same number of tracks first, in the order MusicBrainz ranked them.
                releases = found.filter { $0.trackCount == wanted } + found.filter { $0.trackCount != wanted }
                state = found.isEmpty ? .empty : .idle
            } catch {
                state = .failed(describe(error))
            }
        }
    }

    private func pick(_ release: ReleaseSummary) {
        guard let search else { return }
        state = .downloading
        Task {
            do {
                model.tagProposals[album.folder] = try await search.details(release.mbid)
                model.tagSearchAlbum = nil
            } catch {
                state = .failed(describe(error))
            }
        }
    }
}

/// Chooses what to convert to lighter MP3 files, and shows what it would free.
struct CompressView: View {
    @EnvironmentObject var model: AppModel
    @State private var wholeCard = true
    @State private var quality = Compressor.Quality.high
    @State private var convertLossless = true
    @State private var shrinkMP3 = true
    @State private var convertM4A = true

    private var scope: [Album] {
        if !wholeCard, let album = model.selectedAlbum { return [album] }
        return model.albums
    }

    private var items: [Compressor.Item] {
        Compressor.candidates(in: scope, options: .init(quality: quality, convertLossless: convertLossless, shrinkMP3: shrinkMP3,
                                                        mp3ThresholdKbps: threshold, convertM4A: convertM4A))
    }

    /// The profile's own threshold at the profile's quality, else the one that suits the chosen quality.
    private var threshold: Int {
        let profile = model.activeProfile
        return profile.shrinkMP3 && quality == profile.audioQuality ? profile.mp3ThresholdKbps : quality.mp3ThresholdKbps
    }

    private func label(_ quality: Compressor.Quality) -> String {
        switch quality {
        case .high: return "Haute"
        case .standard: return "Standard"
        case .compact: return "Compacte"
        }
    }

    var body: some View {
        let items = items
        let before = items.reduce(Int64(0)) { $0 + $1.track.fileSize }
        let after = items.reduce(Int64(0)) { $0 + $1.estimatedSize }
        VStack(spacing: 18) {
            DialogHeader(symbol: "arrow.down.right.and.arrow.up.left", tint: .accentColor, title: "Gagner de la place",
                         message: "Convertit la musique déjà sur la carte en MP3 plus légers, pour libérer de l'espace.")
            Form {
                Picker("Albums", selection: $wholeCard) {
                    Text("Toute la carte").tag(true)
                    if let album = model.selectedAlbum { Text("« \(album.displayName) » seulement").tag(false) }
                }
                Picker("Qualité", selection: $quality) {
                    ForEach(Compressor.Quality.allCases, id: \.self) { quality in
                        Text("\(label(quality)) · environ \(quality.averageKbps) kbit/s").tag(quality)
                    }
                }
                Toggle("Convertir les FLAC et les OGG en MP3", isOn: $convertLossless)
                Toggle("Convertir les M4A en MP3", isOn: $convertM4A)
                Toggle("Réencoder les MP3 de plus de \(threshold) kbit/s", isOn: $shrinkMP3)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            // Five rows of 37 points and the margins of the grouped form: one more row needs 37 more.
            .frame(height: 5 * 37 + 46)

            VStack(spacing: 4) {
                if items.isEmpty {
                    Text("Rien à convertir avec ces réglages.").foregroundStyle(.secondary)
                } else {
                    Text("\(counted(items.count, "fichier", "fichiers")) : \(AppModel.size(before)) → environ \(AppModel.size(after))")
                    Text("Environ \(AppModel.size(before - after)) libérés").font(.title3).bold().foregroundStyle(.green)
                }
                if model.converter == nil {
                    Text(Converter.installHint).font(.callout).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 12) {
                Button { model.showCompress = false } label: { Text("Annuler").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { model.compress(items, quality: quality) } label: { Text("Continuer…").frame(maxWidth: .infinity) }
                    .buttonStyle(.pill(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(items.isEmpty || model.converter == nil)
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 540)
        .onAppear {
            // Start from the profile; a profile that converts nothing still offers both here.
            let profile = model.activeProfile
            quality = profile.audioQuality
            convertM4A = profile.convertM4A
            if profile.convertLossless || profile.shrinkMP3 {
                convertLossless = profile.convertLossless
                shrinkMP3 = profile.shrinkMP3
            }
        }
    }
}
