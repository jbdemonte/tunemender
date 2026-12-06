import SwiftUI
import AppKit
import TuneMenderCore

/// The albums on their way to the drive: one is copied at a time, the others wait their turn.
/// Sending runs behind the window: the collection stays free, the drive is locked until the end.
/// How far the queue is, file by file. Published apart from the queue: only the card and the tile of the
/// drive follow it, not every cover of the collection.
@MainActor
final class TransferMeter: ObservableObject {
    @Published var stage = ""
    @Published var detail = ""
    @Published var conversion = ""
    @Published var filesDone = 0
    @Published var filesTotal = 0
}

@MainActor
final class TransferQueue: ObservableObject {
    let meter = TransferMeter()
    /// The album being copied, and those that wait, in the order they were asked for.
    @Published private(set) var current: LibraryAlbum?
    @Published private(set) var pending: [LibraryAlbum] = []
    /// What is done to the file at hand.
    var stage: String { get { meter.stage } set { meter.stage = newValue } }
    var detail: String { get { meter.detail } set { meter.detail = newValue } }
    var conversion: String { get { meter.conversion } set { meter.conversion = newValue } }
    /// Files of the whole queue, since it started.
    private(set) var filesDone: Int { get { meter.filesDone } set { meter.filesDone = newValue } }
    private(set) var filesTotal: Int { get { meter.filesTotal } set { meter.filesTotal = newValue } }
    /// Where the album at hand started in that count, and how many files it has.
    private var currentBase = 0
    private var currentFiles = 0

    fileprivate var flag = CancelFlag()
    fileprivate var task: Task<Void, Never>?
    /// When the first file was done, and how many were then: the pace is measured from there.
    private var paceStart: (date: Date, done: Int)?

    var isActive: Bool { current != nil || !pending.isEmpty || task != nil }
    /// Albums copied, being copied or waiting: not to be queued twice.
    var ids: Set<String> { Set(pending.map(\.id)).union(current.map { [$0.id] } ?? []) }
    /// "Stop" was asked for, or the drive went: the file at hand ends, nothing more is taken.
    var isStopping: Bool { task != nil && flag.isCancelled }
    /// What the queue still has to write, at most. What is already written of the album at hand has
    /// left the free space of the drive: only the rest of it counts.
    var remainingBytes: Int64 {
        var left = Int64(0)
        if let current {
            let done = currentFiles > 0 ? Double(min(max(filesDone - currentBase, 0), currentFiles)) / Double(currentFiles) : 0
            left = Int64(Double(current.bytes) * (1 - done))
        }
        return pending.reduce(left) { $0 + $1.bytes }
    }

    /// Seconds left at the pace so far, once a few files are done.
    var remaining: Double? {
        guard let paceStart, filesDone - paceStart.done >= 2, filesTotal > filesDone else { return nil }
        let elapsed = Date().timeIntervalSince(paceStart.date)
        return elapsed / Double(filesDone - paceStart.done) * Double(filesTotal - filesDone)
    }

    fileprivate func add(_ albums: [LibraryAlbum]) {
        pending += albums
        filesTotal += albums.reduce(0) { $0 + $1.tracks.count }
    }

    fileprivate func next() -> LibraryAlbum? {
        guard !pending.isEmpty else { return nil }
        let album = pending.removeFirst()
        current = album
        currentBase = filesDone; currentFiles = album.tracks.count
        stage = ""; detail = ""; conversion = ""
        return album
    }

    /// Takes a waiting album out of the queue: asked for by mistake.
    func remove(_ id: String) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        filesTotal = max(filesDone, filesTotal - pending[index].tracks.count)
        pending.remove(at: index)
    }

    fileprivate func show(_ album: LibraryAlbum) { current = album }

    /// The files of an album turned out to be `planned`, not `expected`.
    fileprivate func adjust(expected: Int, planned: Int) {
        filesTotal = max(filesDone, filesTotal + planned - expected)
        currentFiles = planned
    }

    fileprivate func step(done: Int) {
        guard done > filesDone else { return }
        filesDone = done
        if paceStart == nil { paceStart = (Date(), done) }
    }

    fileprivate func empty() -> [LibraryAlbum] {
        let left = pending
        pending = []
        return left
    }

    fileprivate func reset() {
        current = nil; pending = []; stage = ""; detail = ""; conversion = ""
        filesDone = 0; filesTotal = 0; paceStart = nil; task = nil; currentBase = 0; currentFiles = 0
    }
}

extension AppModel {
    /// Said whenever something is asked of the drive while albums are being sent to it.
    var driveLockedMessage: String { L("Sending in progress: the drive is locked until it ends.") }

    /// Queues collection albums for the open drive. Sending starts at once, behind the window; albums
    /// asked for while it runs are sent after the others.
    func sendFromLibrary(_ albums: [LibraryAlbum]) {
        guard !albums.isEmpty else { return }
        guard let source else { message = L("Open a drive (or a folder) first: that is where the albums will be copied."); return }
        // A job on the drive (its scan, a fix) must end first.
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        let complete = completeOnCard
        let queued = transfer.ids
        var keys: Set<String> = []
        // An album cut short on the drive (a stop, a drive pulled out) can be sent again: what is there is kept.
        let fresh = albums.filter { (complete[$0.matchKey] ?? 0) < $0.tracks.count && !queued.contains($0.id) && keys.insert($0.matchKey).inserted }
        guard !fresh.isEmpty else {
            toast(L("Already on the drive or in the queue"), albums.count == 1 ? albums[0].title : counted(albums.count, "album", "albums"), kind: .info)
            return
        }
        let needed = fresh.reduce(Int64(0)) { $0 + $1.bytes }
        let free = Importer.freeSpace(at: source) - transfer.remainingBytes
        guard needed <= free else {
            report = ReportSheet(title: L("Not enough room"),
                                 message: L("%1$@ needed, %2$@ left on “%3$@”.", "\(AppModel.size(needed))", "\(AppModel.size(max(free, 0)))", "\(source.lastPathComponent)"),
                                 lines: [], kind: .warning)
            return
        }
        let start = { [weak self] in
            guard let self else { return }
            let wasActive = self.transfer.isActive
            self.transfer.add(fresh)
            self.library.selecting = false
            if wasActive { self.toast(L("Added to the queue"), fresh.count == 1 ? fresh[0].title : counted(fresh.count, "album", "albums"), kind: .info) }
            self.runTransfer(to: source)
        }
        let incomplete = completeOnline ? fresh.filter { !library.onlineNeeds($0).isEmpty } : []
        if incomplete.isEmpty || UserDefaults.standard.bool(forKey: "completeOnlineAccepted") { start(); return }
        confirmation = Confirmation(
            title: L("Complete online before sending"),
            summary: (incomplete.count == 1 ? L("Titles, the year or the cover are missing on this album.") : L("Titles, the year or the cover are missing on ") + counted(incomplete.count, "album", "albums") + "."),
            lines: [L("The title and artist of these albums are sent to musicbrainz.org; the cover comes from coverartarchive.org."),
                    L("What is found goes into the copy on the drive. The collection's files are not modified."),
                    L("This is only asked once; the option is turned off in Settings → Online search.")],
            warning: nil, confirmLabel: L("Search and continue"), subjects: incomplete.map { subject($0) }, symbol: "globe") {
            UserDefaults.standard.set(true, forKey: "completeOnlineAccepted")
            start()
        }
    }

    /// Asks before stopping: what waits is given up.
    func stopTransfer() {
        guard transfer.isActive else { return }
        confirmation = Confirmation(
            title: L("Stop sending?"),
            summary: L("The file being copied is finished, then sending stops. What is already on the drive stays there."),
            lines: [], warning: nil, confirmLabel: L("Stop"), symbol: "stop.circle.fill") { [weak self] in self?.cancelTransfer() }
    }

    /// How many tracks the drive holds of each album, by match key.
    var completeOnCard: [String: Int] {
        var counts: [String: Int] = [:]
        for album in albums {
            let key = LibraryGrouper.matchKey(title: album.displayName, artist: album.displayArtist)
            counts[key] = max(counts[key] ?? 0, album.tracks.count)
        }
        return counts
    }

    /// Stops after the file at hand and gives up what waits. No question asked.
    /// `atOnce`: the drive went or the app quits, so the conversion at hand is killed; "Stop" lets it end,
    /// as its window promises.
    func cancelTransfer(atOnce: Bool = false) {
        transfer.flag.cancel()
        // A search online does not hold the queue back.
        transfer.task?.cancel()
        if atOnce { Converter.terminateAll() }
    }

    /// Answers the question asked at quitting, once nothing writes any more: neither a job nor the queue.
    func replyIfIdle() {
        guard quitsWhenIdle, progress == nil, !transfer.isActive else { return }
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    /// The one task that empties the queue, album after album.
    private func runTransfer(to source: URL) {
        guard transfer.task == nil else { return }
        // The drive is locked from here on: nothing is played from it, no album of it stays open.
        stopDrivePlayback()
        selection = nil
        let flag = CancelFlag()
        transfer.flag = flag
        let queue = transfer
        transfer.task = Task { [weak self] in
            var total = FixReport()
            var sent: [LibraryAlbum] = []
            var gains: [String] = [], notes: [String] = []
            var folders: Set<String> = []
            var misses = 0
            while let self, !flag.isCancelled, self.source == source, let asked = queue.next() {
                var album = self.library.album(asked.id) ?? asked
                queue.show(album)
                // As counted when it joined the queue, even if the collection was read again since.
                let expected = asked.tracks.count
                // What the album lacks is looked for online first; it goes into the copy only.
                if self.completeOnline, misses < 2 {
                    let needs = self.library.onlineNeeds(album)
                    if !needs.isEmpty {
                        queue.stage = L("Searching online…")
                        self.urgentSearch = true
                        do {
                            let found = try await SendCompletion.fetch(album, needs: needs, search: self.onlineSearch)
                            self.library.remember(found, for: album)
                            misses = 0
                        } catch {
                            // This album goes as it is. Two failures in a row: the service is down, the rest goes as it is too.
                            misses += 1
                            if misses == 2 { notes.append(L("Online search interrupted") + L(" — sending continues with what the files hold.")) }
                        }
                        self.urgentSearch = false
                        album = self.library.album(album.id) ?? album
                        queue.show(album)
                        queue.stage = ""
                    }
                }
                if flag.isCancelled || self.source != source { break }
                let converter = self.converter
                let known = self.library.completion(for: album)
                var completions: [String: AlbumCompletion] = [:]
                completions[album.matchKey] = known
                // Cut short on the drive: planned again, the files already there are left alone.
                var existing = self.library.onCard
                if (self.completeOnCard[album.matchKey] ?? 0) < album.tracks.count { existing.remove(album.matchKey) }
                let result = LibrarySender.plan([album], root: source, existing: existing, converterAvailable: converter != nil,
                                                completions: completions, separator: self.sendNameSeparator, reserved: folders)
                let plan = result.plan
                if !result.alreadyThere.isEmpty { notes.append(ReportMark.skipped + L("%@: already on the drive", "\(album.title)")) }
                if !plan.conflicts.isEmpty { notes.append("\(album.title) — " + counted(plan.conflicts.count, "file already there, skipped", "files already there, skipped")) }
                if !plan.unconvertible.isEmpty {
                    notes.append("\(album.title) — " + counted(plan.unconvertible.count, "file to convert refused", "files to convert refused") + ". \(Converter.installHint)")
                }
                queue.adjust(expected: expected, planned: plan.items.count)
                guard !plan.items.isEmpty else { continue }
                guard plan.hasEnoughSpace else {
                    notes.append(ReportMark.failed + "\(album.title) — " + L("Not enough room"))
                    queue.adjust(expected: plan.items.count, planned: 0)
                    continue
                }
                let summary = SendCompletion.summary(album, known: known)
                if !summary.gains.isEmpty { gains.append("\(album.title) — " + L("Completed: ") + summary.gains.joined(separator: ", ")) }
                if !summary.lacks.isEmpty { gains.append("\(album.title) — " + L("Will stay without ") + summary.lacks.joined(separator: L(" or "))) }
                folders.formUnion(plan.items.map { $0.destinationFolder.lastPathComponent.lowercased() })

                // The importer goes folder by folder: the card follows the same order.
                let ordered = Dictionary(grouping: plan.items, by: \.destinationFolder).sorted { $0.key.path < $1.key.path }.flatMap(\.value)
                let base = queue.filesDone
                let follow: @Sendable (Int, Int) -> Void = { done, _ in
                    let item = done < ordered.count ? ordered[done] : nil
                    Task { @MainActor in
                        queue.step(done: base + done)
                        guard let item else { return }
                        queue.stage = item.needsConversion ? L("Tags and cover added") : L("Copy, tags and cover")
                        queue.conversion = item.needsConversion ? AppModel.conversionLabel(item.source) : ""
                        queue.detail = item.destinationName
                    }
                }
                follow(0, plan.items.count)
                let report = await Task.detached(priority: .userInitiated) {
                    Importer.run(plan, converter: converter, progress: follow, shouldContinue: { !flag.isCancelled })
                }.value
                total.merge(report)
                queue.step(done: base + plan.items.count)

                // What the drive holds now, read off the main thread: the album shows "on the drive" at once.
                let touched = Set(plan.items.map(\.destinationFolder)).sorted { $0.path < $1.path }
                let read = await Task.detached(priority: .userInitiated) { AppModel.read(touched) }.value
                if self.source == source { self.install(read) }
                if report.cancelled || report.volumeLost {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    break
                }
                sent.append(album)
            }
            guard let self else { return }
            let left = queue.empty()
            let stopped = flag.isCancelled || self.source != source
            if stopped, !left.isEmpty { notes.append(L("Not sent: ") + left.map(\.title).joined(separator: ", ")) }
            if stopped { total.cancelled = true }
            queue.reset()
            // The app was waiting for the file at hand to leave.
            if self.quitsWhenIdle { self.replyIfIdle(); return }
            guard !sent.isEmpty || !notes.isEmpty || total.changedCount > 0 else { return }
            // All went well: a notice is enough. Anything to read (failures, skipped files) keeps its window.
            let sheet = self.reportSheet(L("Sending finished"), total, subjects: sent.map { self.subject(self.library.album($0.id) ?? $0) })
            if sheet.kind == .success, sheet.lines.isEmpty, notes.isEmpty {
                let what = sent.count == 1 ? L("“%@” sent", "\(sent[0].title)") : counted(sent.count, "album sent", "albums sent")
                self.toast(what + L(" on “%@”", "\(source.lastPathComponent)"), ([sheet.message ?? ""] + gains).filter { !$0.isEmpty }.joined(separator: " "))
            } else {
                var sheet = sheet
                sheet.lines = gains + notes + sheet.lines
                if !notes.isEmpty, sheet.kind == .success { sheet.kind = .warning }
                self.report = sheet
            }
        }
    }
}

/// Sending followed from a corner of the window, as the search for covers: the album at hand, the file,
/// how far the whole queue is. Albums dropped on it join the queue.
struct TransferCard: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var transfer: TransferQueue
    @EnvironmentObject var meter: TransferMeter
    @State private var targeted = false

    var body: some View {
        if transfer.isActive {
            VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let album = transfer.current, !album.coverHash.isEmpty {
                        LibraryCover(hash: album.coverHash, radius: 10).id(album.coverHash).transition(.opacity)
                    } else {
                        CoverPlaceholder(symbol: "sdcard.fill").clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(L("Sending to “%@”…", "\(model.source?.lastPathComponent ?? "")")).font(.callout.weight(.semibold)).lineLimit(1)
                    }
                    Text(transfer.current.map { [$0.title, $0.artist].filter { !$0.isEmpty }.joined(separator: " — ") } ?? " ")
                        .font(.caption.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Bar(value: Double(meter.filesDone) / Double(max(meter.filesTotal, 1)), height: 5)
                    HStack {
                        Text(L("%1$@ of %2$@", "\(meter.filesDone)", "\(meter.filesTotal)") + (left.isEmpty ? "" : " · " + left))
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button(L("Stop")) { model.stopTransfer() }
                    }
                }
            }
            if !transfer.pending.isEmpty { waiting }
            }
            .modifier(FloatingCard(highlighted: targeted))
            .onDrop(of: [.text], isTargeted: $targeted) { providers in store.receiveDrag(providers) }
            .help(L("Drop albums here to send them after the others"))
        }
    }

    /// What waits, in order, each with its cover and a cross to take it out.
    private var waiting: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(L("Waiting: %@", counted(transfer.pending.count, "album", "albums")))
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(transfer.pending) { album in
                        HStack(spacing: 10) {
                            Group {
                                if !album.coverHash.isEmpty { LibraryCover(hash: album.coverHash, radius: 5) }
                                else { CoverPlaceholder().clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)) }
                            }
                            .frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(album.title).font(.caption.weight(.medium)).lineLimit(1)
                                Text(album.artist.isEmpty ? counted(album.tracks.count, "track", "tracks") : album.artist)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button { transfer.remove(album.id) } label: {
                                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(L("Remove from the queue"))
                        }
                    }
                }
            }
            .frame(height: min(CGFloat(transfer.pending.count) * 42 - 6, 204))
        }
    }

    /// The file at hand and what is done to it.
    private var line: String {
        let what = meter.conversion.isEmpty ? meter.stage : meter.conversion
        return [meter.detail, what].filter { !$0.isEmpty }.joined(separator: " · ").isEmpty ? " "
            : [meter.detail, what].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var left: String {
        transfer.remaining.map { L("%@ left", "\(LibraryProgressCard.left($0))") } ?? ""
    }
}

extension LibraryStore {
    /// Albums dragged from the collection and dropped on the drive or on the card of the transfer:
    /// they are sent. Only what was just dragged, never a text dropped from elsewhere.
    func receiveDrag(_ providers: [NSItemProvider]) -> Bool {
        let ids = dragging
        let fresh = Date().timeIntervalSince(draggingSince) < 120
        dragging = []
        guard !ids.isEmpty, fresh, !providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else { return false }
        send(ids)
        return true
    }
}
