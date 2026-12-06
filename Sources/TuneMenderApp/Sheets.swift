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
                       tint: Color.brand)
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
                            Label(L("Conversion ") + progress.conversion, systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.orange, in: Capsule())
                                .padding(.top, 2)
                                .help(L("The profile asks for lighter files: the copy on the drive is an MP3, the original is not touched"))
                        }
                        if !progress.stage.isEmpty { Text(progress.stage).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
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
                    Text(L("%1$@ of %2$@", "\(progress.done)", "\(progress.total)"))
                    Spacer()
                    if let remaining = progress.remaining { Text(L("%@ left", "\(LibraryProgressCard.left(remaining))")) }
                    else if progress.done < progress.total { Text(L("in progress…")) }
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
                Label(L("Do not unplug the collection's disk or share"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else if model.progress?.place != .online {
                Label(model.sourceIsVolume ? L("Do not remove the drive") : L("Do not remove the destination folder"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Label(L("Only the title and artist of the albums are sent to musicbrainz.org"), systemImage: "globe")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Cancel")) { model.cancel() }.controlSize(.large)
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
                        Text(L("Last step: covers stored in the folders")).foregroundStyle(.secondary).lineLimit(2)
                    } else if status.reading {
                        Text(status.album.isEmpty ? " " : status.album).lineLimit(1)
                        Text(status.artist.isEmpty ? " " : status.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text(L("Looking for music files…")).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            if status.coverFoldersTotal > 0 {
                VStack(spacing: 6) {
                    ProgressView(value: Double(status.coverFoldersDone), total: Double(status.coverFoldersTotal))
                    Text(L("%1$@ of %2$@ folders", "\(status.coverFoldersDone.formatted())", "\(status.coverFoldersTotal.formatted())"))
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if status.reading, status.total > 0 {
                VStack(spacing: 6) {
                    ProgressView(value: Double(status.done), total: Double(status.total))
                    HStack {
                        Text(L("%1$@ of %2$@ files", "\(status.done.formatted())", "\(status.total.formatted())"))
                        Spacer()
                        if let rate = status.rate, let remaining = status.remaining, status.done < status.total {
                            Text(L("%1$@ files/s · %2$@ left", "\(Int(rate.rounded()))", "\(Self.left(remaining))"))
                        }
                    }
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                ProgressView().progressViewStyle(.linear)
            }

            HStack(spacing: 8) {
                if status.reading {
                    stat(status.albums.formatted(), L("Albums"))
                    stat(status.artists.formatted(), L("Artists"))
                    stat(AppModel.size(status.bytes), L("Size"))
                    stat(Self.length(status.seconds), L("Duration"))
                } else {
                    stat(status.done.formatted(), L("Files found"))
                    stat(AppModel.size(status.bytes), L("Size"))
                }
            }

            Label(status.folder.isEmpty ? " " : status.folder, systemImage: "folder")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Label(L("Read only: nothing is modified in the library"), systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Stop")) { model.cancel() }
                    .help(L("What has been read is kept: “Refresh” will pick up the rest."))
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
        seconds < 50 ? L("less than a minute") : L("about %@ min", "\(Int((seconds / 60).rounded(.up)))")
    }

    /// "2 ans 40 j", "3 j 4 h", "12 h 30", "45 min".
    static func length(_ seconds: Int) -> String {
        let minutes = seconds / 60, hours = minutes / 60
        let days = hours / 24
        if days >= 365 { return L("%1$@ y %2$@ d", "\(days / 365)", "\(days % 365)") }
        if hours >= 48 { return "\(hours / 24) j \(hours % 24) h" }
        if hours >= 1 { return "\(hours) h \(String(format: "%02d", minutes % 60))" }
        return L("%@ min", "\(minutes)")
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

    /// Rows that start with a mark get its symbol; "Album — detail" rows are split in two.
    private func parts(_ line: String) -> (symbol: String, tint: Color, title: String, detail: String?) {
        for (mark, symbol, tint) in [(ReportMark.failed, "xmark.circle.fill", Color.red), (ReportMark.skipped, "arrow.uturn.right.circle.fill", .orange),
                                     (ReportMark.manual, "hand.point.right.fill", .orange)] where line.hasPrefix(mark) {
            return (symbol, tint, String(line.dropFirst(mark.count)), nil)
        }
        let pieces = line.components(separatedBy: " — ")
        let head = pieces[0], rest = pieces.count > 1 ? pieces.dropFirst().joined(separator: " — ") : nil
        return (rest == nil ? "circle.fill" : "music.note", .secondary, head, rest)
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
                         tint: confirmation.warning == nil ? Color.brand : .orange,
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
                Button { model.confirmation = nil } label: { Text(L("Cancel")).frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    model.confirmation = nil
                    confirmation.action()
                } label: { Text(confirmation.confirmLabel).frame(maxWidth: .infinity) }
                    .buttonStyle(.pill(.primary))
                    // What cannot be undone is never one Return key away.
                    .keyboardShortcut(confirmation.warning == nil ? .defaultAction : nil)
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
        let duration = minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : L("%@ min", "\(minutes)")
        let formats = Set(album.tracks.map { ($0.path as NSString).pathExtension.uppercased() }).sorted().joined(separator: " + ")
        var parts = [counted(album.tracks.count, "track", "tracks"), duration, formats, AppModel.size(album.bytes)]
        if album.discs.count > 1 { parts.insert(L("%@ discs", "\(album.discs.count)"), at: 1) }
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
        case .info: return ("info.circle.fill", Color.brand)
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
                    Text(L("The original covers are backed up on this Mac.")).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([backup]) }
                        // Not the stock link style: it draws the blue keyboard ring when the sheet opens.
                        .buttonStyle(.plain).foregroundStyle(Color.brand).focusable(false)
                }
            }
            Button { model.report = nil } label: { Text(L("OK")).frame(maxWidth: .infinity) }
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
    let title: String
    let artistName: String
    /// Searches as soon as it opens, with the album's own words.
    var searchesAtOnce = false
    let pick: (Data) -> Void
    let close: () -> Void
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
            Text(L("Search for a cover")).font(.headline)
            HStack {
                TextField(L("Album"), text: $albumName)
                TextField(L("Artist (empty for a compilation)"), text: $artist)
                Button(L("Search")) { runSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(albumName.trimmingCharacters(in: .whitespaces).isEmpty || state == .searching || state == .downloading)
            }
            .textFieldStyle(.roundedBorder)
            Text(L("The album's name and artist are sent to musicbrainz.org."))
                .font(.caption).foregroundStyle(.secondary)

            Group {
                switch state {
                case .searching: ProgressView(L("Searching…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .downloading: ProgressView(L("Downloading…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty: Text(L("No cover found. Try other words.")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let reason):
                    VStack(spacing: 8) {
                        Text(reason).foregroundStyle(.secondary)
                        Button(L("Try again")) { runSearch() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .idle:
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                            ForEach(candidates) { candidate in
                                Button { choose(candidate) } label: {
                                    VStack(spacing: 4) {
                                        CoverThumbnail(image: Thumbnails.make(candidate.thumbnail, maxSide: 300), side: 150)
                                        Text(candidate.title).lineLimit(1)
                                        Text([candidate.artist, candidate.year, candidate.country,
                                              candidate.trackCount > 0 ? L("%@ tracks", "\(candidate.trackCount)") : ""]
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
                Button(L("Close"), role: .cancel) { close() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 700)
        .onAppear {
            albumName = title
            artist = artistName == LibraryGrouper.variousArtists ? "" : artistName
            search = model.onlineSearch
            if searchesAtOnce, !albumName.trimmingCharacters(in: .whitespaces).isEmpty { runSearch() }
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

    private func choose(_ candidate: CoverCandidate) {
        guard let search else { return }
        state = .downloading
        Task {
            do {
                let data = try await search.download(candidate)
                pick(data)
                close()
            } catch {
                state = .failed(Self.describe(error))
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        if error is CoverSearchError { return error.localizedDescription }
        return L("Cannot connect. Check your Internet access.")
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
            Text(L("Complete the tags from MusicBrainz")).font(.headline)
            HStack {
                TextField(L("Album"), text: $albumName)
                TextField(L("Artist (empty for a compilation)"), text: $artist)
                Button(L("Search")) { runSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(albumName.trimmingCharacters(in: .whitespaces).isEmpty || state == .searching || state == .downloading)
            }
            .textFieldStyle(.roundedBorder)
            Text(L("The album's name and artist are sent to musicbrainz.org. Choose the matching edition: its titles fill the table, and nothing is written before “Save”."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Group {
                switch state {
                case .searching: ProgressView(L("Searching…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .downloading: ProgressView(L("Reading titles…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .empty: Text(L("No album found. Try other words.")).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let reason):
                    VStack(spacing: 8) {
                        Text(reason).foregroundStyle(.secondary)
                        Button(L("Try again")) { runSearch() }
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
                                Text(L("%@ tracks", "\(release.trackCount)"))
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
                Text(L("This album has %@ tracks.", "\(album.tracks.count)")).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(L("Close"), role: .cancel) { model.tagSearchAlbum = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear {
            albumName = album.displayName
            let albumArtist = album.displayArtist
            artist = albumArtist == LibraryGrouper.variousArtists ? "" : albumArtist
            search = model.onlineSearch
            runSearch()
        }
    }

    private func describe(_ error: Error) -> String {
        error is CoverSearchError ? error.localizedDescription : L("Cannot connect. Check your Internet access.")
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
        case .high: return L("High")
        case .standard: return L("Standard")
        case .compact: return L("Compact")
        }
    }

    var body: some View {
        let items = items
        let before = items.reduce(Int64(0)) { $0 + $1.track.fileSize }
        let after = items.reduce(Int64(0)) { $0 + $1.estimatedSize }
        VStack(spacing: 18) {
            DialogHeader(symbol: "arrow.down.right.and.arrow.up.left", tint: Color.brand, title: L("Free up space"),
                         message: L("Converts the music already on the drive into lighter MP3s, to free up space."))
            Form {
                Picker(L("Albums"), selection: $wholeCard) {
                    Text(L("The whole drive")).tag(true)
                    if let album = model.selectedAlbum { Text(L("“%@” only", "\(album.displayName)")).tag(false) }
                }
                Picker(L("Quality"), selection: $quality) {
                    ForEach(Compressor.Quality.allCases, id: \.self) { quality in
                        Text(L("%1$@ · about %2$@ kbit/s", "\(label(quality))", "\(quality.averageKbps)")).tag(quality)
                    }
                }
                Toggle(L("Convert FLAC and OGG to MP3"), isOn: $convertLossless)
                Toggle(L("Convert M4A to MP3"), isOn: $convertM4A)
                Toggle(L("Re-encode MP3s above %@ kbit/s", "\(threshold)"), isOn: $shrinkMP3)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            // Five rows of 37 points and the margins of the grouped form: one more row needs 37 more.
            .frame(height: 5 * 37 + 46)

            VStack(spacing: 4) {
                if items.isEmpty {
                    Text(L("Nothing to convert with these settings.")).foregroundStyle(.secondary)
                } else {
                    Text(L("%1$@: %2$@ → about %3$@", "\(counted(items.count, "file", "files"))", "\(AppModel.size(before))", "\(AppModel.size(after))"))
                    Text(L("About %@ freed", "\(AppModel.size(before - after))")).font(.title3).bold().foregroundStyle(.green)
                }
                if model.converter == nil {
                    Text(Converter.installHint).font(.callout).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 12) {
                Button { model.showCompress = false } label: { Text(L("Cancel")).frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { model.compress(items, quality: quality) } label: { Text(L("Continue…")).frame(maxWidth: .infinity) }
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
            convertM4A = !profile.reads(.m4a)
            if !profile.reads(.flac) || profile.shrinkMP3 {
                convertLossless = !profile.reads(.flac)
                shrinkMP3 = profile.shrinkMP3
            }
        }
    }
}
