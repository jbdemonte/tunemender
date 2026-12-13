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

/// A place albums are sent to: the open drive or folder, or another drive plugged in.
struct TransferDestination: Identifiable, Equatable {
    /// Where the albums go: the music folder of the drive.
    let folder: URL
    let label: String
    /// The player the copies are made for.
    let profile: Profile
    let isOpen: Bool
    let icon: String
    /// The drive it is on, as it was when this destination was offered (nil for a folder of the Mac):
    /// another medium put there since, or the same one taken out and back, is not this destination.
    var drive: DriveStamp? = nil
    var id: String { folder.standardizedFileURL.path }
    /// What the queue learns of this destination (what it holds, the folders it gave) belongs to this
    /// very medium: another one at the same place starts with nothing known.
    var medium: String { drive.map { "\(id)#\($0.identity ?? "")#\($0.departures)" } ?? id }
}

/// The folder each album was given on each destination, kept between sendings and launches: an album sent
/// again (cut short before) goes back to its own folder, and never into another album's (two editions of
/// one title are two albums). Kept for a folder of the Mac and for a drive known by its identity, once the
/// folder is on the drive, as a mark: its name and when it was made (a folder made since under that name,
/// or a link, is not it).
enum SentFolders {
    private static let key = "sentFolders"

    /// The destination as a key that outlives the drive's departures; nil for a drive known by no identity.
    static func place(_ destination: TransferDestination) -> String? { place(folder: destination.folder, drive: destination.drive) }

    static func place(folder: URL, drive: DriveStamp?) -> String? {
        let id = folder.standardizedFileURL.path
        guard let drive else { return id + "#mac" }
        return drive.identity.map { id + "#" + $0 }
    }

    /// The album as a key: its id, and for an album read on a drive (its id may be no more than a path
    /// there), the identity of that drive. Nil: nothing is kept for it (a drive known by no identity).
    static func album(_ id: String, origin: URL?, identity: String?) -> String? {
        guard origin != nil else { return id }
        return identity.flatMap { $0.isEmpty ? nil : id + "@" + $0 }
    }

    /// By album key, the folder each album was given on the destination, as a mark (the drive is not looked at).
    static func recorded(on destination: TransferDestination) -> [String: String] { recorded(folder: destination.folder, drive: destination.drive) }

    static func recorded(folder: URL, drive: DriveStamp?) -> [String: String] {
        guard let place = place(folder: folder, drive: drive) else { return [:] }
        return (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]])?[place] ?? [:]
    }

    /// The folder name a mark gives.
    static func name(_ mark: String) -> String { mark.components(separatedBy: "\u{1}")[0] }

    /// The folder given to an album, once it is on the drive. `top`: the top of the drive as just read: the
    /// marks of folders known to be gone, or replaced, are forgotten; nothing else is (an entry that could not
    /// be read proves nothing). Returns the marks forgotten, for what the open drive still shows there.
    @discardableResult
    static func record(_ mark: String, for album: String, on destination: TransferDestination, top: DriveFolders) -> [String] {
        guard let place = place(destination) else { return [] }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        let before = all[place] ?? [:]
        var here = before.filter { !top.lost($0.value) }
        let dropped = before.filter { top.lost($0.value) }.map(\.value)
        here[album] = mark
        all[place] = here
        UserDefaults.standard.set(all, forKey: key)
        return dropped
    }
}

/// All a sending plan depends on, gathered on the main actor: the room an album needs is counted as its
/// copy will be made, with the same profile, names and folders.
struct SendSetup: Sendable {
    let root: URL
    /// nil: the profile of the open drive.
    let profile: Profile?
    let converterAvailable: Bool
    let separator: String
    /// What was found online, by match key.
    let completions: [String: AlbumCompletion]
    /// The folders recorded for this destination, as marks, by album key (not looked at on the drive).
    let recorded: [String: String]
    /// The key of each album, by album id; none for an album nothing is kept for.
    let keys: [String: String]
    /// Album names written to tell an album from another of the same title (see `AppModel.renamedTitles`).
    let renamed: [String: String]
}

/// The folders of an album made ready for its copy.
enum SendFolders: Sendable {
    /// Made, or found still the album's: the folders made, and what each folder written into must still be
    /// (`DriveFolders.pin`), by path.
    case ready(made: [(name: String, pin: String)], anchors: [String: String])
    /// The top is not as it was read: a folder came under the name planned, or the album's was replaced.
    case changed
    /// The drive went.
    case gone
}

/// What the albums asked for find on their destination, read off the main thread.
struct SendSurvey: Sendable {
    /// Not there in full: to be sent.
    var fresh: [LibraryAlbum] = []
    /// What each needs on the drive, by album id, when it was counted (an album cut short before, or every
    /// album when the whole would not fit, with those waiting before them).
    var room: [String: Int64] = [:]
    /// The top of the destination could not be read.
    var unreadable = false
}

/// Where a queued album goes, and the drive it comes from when it is not the collection. Each end
/// keeps the drive it was on when the albums were queued (nil for a folder of the Mac): another medium
/// mounted at the same place since, or the same one taken out and put back, is not that drive.
struct TransferRoute: Sendable {
    let destination: TransferDestination
    let origin: URL?
    var destinationTicket: DriveTicket? = nil
    var originTicket: DriveTicket? = nil
    /// The destination folder itself as it was when the albums joined (`DriveFolders.pin`).
    var destinationPin: String? = nil

    /// The destination is there, on the very drive it was chosen on, still that very folder (not a link
    /// put in its place). Read afresh, from any thread.
    var destinationStillThere: Bool {
        (destinationTicket?.isValid ?? true) && FileManager.default.fileExists(atPath: destination.folder.path)
            && (destinationPin == nil || DriveFolders.pin(destination.folder) == destinationPin)
    }

    /// The drive read from is still that one (or the albums come from the collection).
    var originStillThere: Bool {
        guard let origin else { return true }
        return (originTicket?.isValid ?? true) && FileManager.default.fileExists(atPath: origin.path)
    }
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

    /// Where each album of the queue goes, by album.
    private var routes: [String: TransferRoute] = [:]
    func route(_ id: String) -> TransferRoute? { routes[id] }
    var currentRoute: TransferRoute? { current.flatMap { routes[$0.id] } }
    /// More than one destination in the queue: each album says where it goes.
    var isMixed: Bool { Set(([current].compactMap { $0 } + pending).compactMap { routes[$0.id]?.destination.id }).count > 1 }

    /// True when the queue reads from this drive or writes to it.
    func engages(_ volume: URL) -> Bool {
        let base = MusicSource.slashed(volume.standardizedFileURL.path)
        func inside(_ url: URL?) -> Bool { url.map { MusicSource.slashed($0.standardizedFileURL.path).hasPrefix(base) } ?? false }
        return ([current].compactMap { $0 } + pending).compactMap { routes[$0.id] }.contains { inside($0.destination.folder) || inside($0.origin) }
    }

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
    func remainingBytes(to destination: String) -> Int64 {
        var left = Int64(0)
        if let current, routes[current.id]?.destination.medium == destination {
            let done = currentFiles > 0 ? Double(min(max(filesDone - currentBase, 0), currentFiles)) / Double(currentFiles) : 0
            left = Int64(Double(room[current.id] ?? current.bytes) * (1 - done))
        }
        return pending.filter { routes[$0.id]?.destination.medium == destination }.reduce(left) { $0 + (room[$1.id] ?? $1.bytes) }
    }

    /// Seconds left at the pace so far, once a few files are done.
    var remaining: Double? {
        guard let paceStart, filesDone - paceStart.done >= 2, filesTotal > filesDone else { return nil }
        let elapsed = Date().timeIntervalSince(paceStart.date)
        return elapsed / Double(filesDone - paceStart.done) * Double(filesTotal - filesDone)
    }

    /// What an album of the queue needs on its drive, by album id: counted when it joined the queue (an
    /// album cut short before needs only what it lacks), then as planned once its turn came. Its size otherwise.
    private var room: [String: Int64] = [:]

    fileprivate func add(_ albums: [LibraryAlbum], route: TransferRoute, room: [String: Int64] = [:]) {
        for album in albums { routes[album.id] = route; self.room[album.id] = room[album.id] }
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

    /// What the album turned out to need on its drive, once planned.
    fileprivate func planned(_ id: String, bytes: Int64) { room[id] = bytes }

    /// What a waiting album was found to need, when it had not been counted.
    fileprivate func estimated(_ id: String, bytes: Int64, to destination: String) {
        if room[id] == nil, routes[id]?.destination.medium == destination, pending.contains(where: { $0.id == id }) { room[id] = bytes }
    }

    /// The albums waiting for a destination whose room was not counted yet.
    func uncounted(to destination: String) -> [LibraryAlbum] {
        pending.filter { routes[$0.id]?.destination.medium == destination && room[$0.id] == nil }
    }

    /// Counted up when the queue is given up ("Stop", quitting): what was asked before, and is still being
    /// looked at, does not join it afterwards.
    private(set) var generation = 0
    fileprivate func abandon() { generation += 1 }

    /// The files of an album turned out to be `planned`, not `expected`.
    fileprivate func adjust(expected: Int, planned: Int) {
        filesTotal = max(filesDone, filesTotal + planned - expected)
        currentFiles = planned
    }

    /// Puts the album being sent back at the head of the queue, counted as when it was asked for: planned again.
    fileprivate func again(_ album: LibraryAlbum, expected: Int, planned: Int) {
        filesTotal = max(filesDone, filesTotal + expected - planned)
        pending.insert(album, at: 0)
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
        filesDone = 0; filesTotal = 0; paceStart = nil; task = nil; currentBase = 0; currentFiles = 0; routes = [:]; room = [:]
    }
}

extension AppModel {
    /// Said whenever something is asked of the drive while albums are being sent to it.
    var driveLockedMessage: String { L("Sending in progress: the drive is locked until it ends.") }

    /// Queues collection albums for a drive: the one given, else the open one. Sending starts at once, behind
    /// the window; albums asked for while it runs are sent after the others.
    func sendFromLibrary(_ albums: [LibraryAlbum], to place: TransferDestination? = nil) {
        guard !albums.isEmpty else { return }
        guard let place = place ?? destinations.first else { message = L("Open a drive (or a folder) first: that is where the albums will be copied."); return }
        // The destination as it was offered: a medium put in its place since is refused.
        let destinationTicket: DriveTicket?
        do { destinationTicket = try place.drive.map { try ticket(for: $0) } } catch { message = error.localizedDescription; return }
        enqueue(albums, to: place, origin: nil, destinationTicket: destinationTicket, generation: transfer.generation)
    }

    /// Copies albums of the open drive to another drive. Nothing is changed on the drive they come from.
    /// They are read as the collection reads its own: a folder that mixes albums is sorted out by album tag.
    func copy(_ albums: [Album], to place: TransferDestination) {
        guard let source, !place.isOpen, !albums.isEmpty else { return }
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        let files = albums.map { $0.tracks.map(\.url) }
        // Both drives taken before the albums are read: a card swapped meanwhile, at either end, is
        // neither copied from nor written to.
        let originTicket: DriveTicket?, destinationTicket: DriveTicket?
        do {
            // The drive the albums shown were read from, as it was opened: never the medium now at its place.
            originTicket = try sourceTicket()
            destinationTicket = try place.drive.map { try ticket(for: $0) }
        } catch { message = error.localizedDescription; return }
        // Asked now: a "Stop" while the albums are read gives this up too, and another opening of the drive
        // is not what was asked about.
        let generation = transfer.generation, opening = self.opening
        Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) {
                files.flatMap { LibraryGrouper.albums(from: LibraryIndex.read(files: $0)) }
            }.value
            guard let self, self.source == source, self.opening == opening, generation == self.transfer.generation else { return }
            guard originTicket?.isValid ?? true, destinationTicket?.isValid ?? true else { self.message = DriveChanged().localizedDescription; return }
            self.enqueue(read, to: place, origin: source, originTicket: originTicket, destinationTicket: destinationTicket, generation: generation)
        }
    }

    /// `generation`: the queue's when the albums were asked for (before anything was read for them).
    private func enqueue(_ albums: [LibraryAlbum], to place: TransferDestination, origin: URL?, originTicket: DriveTicket? = nil,
                         destinationTicket: DriveTicket?, generation: Int) {
        guard !albums.isEmpty, generation == transfer.generation else { return }
        // A job on the drive (its scan, a fix) must end first.
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        let queued = transfer.ids
        // Not twice the same album; two albums of one title are told apart once it is known which are there.
        let asked = albums.filter { !queued.contains($0.id) }
        guard !asked.isEmpty else {
            toast(L("Already on the drive or in the queue"), albums.count == 1 ? albums[0].title : counted(albums.count, "album", "albums"), kind: .info)
            return
        }
        // What the destination holds, the room each album needs and the folders the albums were given are
        // read off the main thread; the albums join the queue after. What a drive that is not open holds is
        // read when its turn comes.
        let waiting = transfer.uncounted(to: place.medium)
        var origins: [String: (url: URL?, identity: String?)] = [:]
        for album in asked { origins[album.id] = (origin, originTicket?.identity) }
        for album in waiting { let route = transfer.route(album.id); origins[album.id] = (route?.origin, route?.originTicket?.identity) }
        let setup = sendSetup(waiting + asked, to: place, isOpen: place.isOpen, origins: origins)
        let holdings = place.isOpen ? AppModel.held(self.albums, root: place.folder) : nil
        let free = Importer.freeSpace(at: place.folder) - transfer.remainingBytes(to: place.medium)
        Task { [weak self] in
            let survey = await Task.detached(priority: .userInitiated) {
                AppModel.survey(asked, waiting: waiting, setup: setup, holdings: holdings, free: free)
            }.value
            await self?.admit(survey, asked: asked, generation: generation, to: place, origin: origin,
                              originTicket: originTicket, destinationTicket: destinationTicket)
        }
    }

    /// What the albums asked for find on the destination: those not there in full, and the room the ones cut
    /// short before need (every album's, with those waiting before them, when the whole would not fit).
    nonisolated static func survey(_ albums: [LibraryAlbum], waiting: [LibraryAlbum], setup: SendSetup, holdings: DriveHoldings?,
                                   free: Int64) -> SendSurvey {
        var survey = SendSurvey()
        #if DEBUG
        // TUNEMENDER_SLOW_SURVEY=<seconds>: a drive slow to read, to try what happens meanwhile.
        if let delay = ProcessInfo.processInfo.environment["TUNEMENDER_SLOW_SURVEY"].flatMap(Double.init) { Thread.sleep(forTimeInterval: delay) }
        #endif
        guard let top = try? DriveFolders.look(setup.root) else { survey.unreadable = true; return survey }
        var partial: Set<String> = []
        func sort(_ holdings: DriveHoldings?) {
            survey.fresh = []; partial = []
            var seen: Set<String> = []
            for album in albums {
                let given = folders(for: album, setup: setup, top: top)
                let there = holdings.map { AppModel.tracksThere(album, in: $0, given: given, top: top) } ?? 0
                // Not there in full; one album of a title at a time (the same album found twice in the collection).
                guard there < album.tracks.count, seen.insert(album.matchKey).inserted else { continue }
                survey.fresh.append(album)
                if there > 0 { partial.insert(album.id) }
            }
        }
        // A drive that is not open: what it holds is read when it decides (as the queue will read it): which
        // of two albums of one title asked together goes, or the room.
        var known = holdings
        let read = { DriveHoldings(Scanner.scan(setup.root).albums, root: setup.root, renamed: setup.renamed) }
        if known == nil, Set(albums.map(\.matchKey)).count < albums.count { known = read() }
        sort(known)
        var short = survey.fresh.reduce(Int64(0)) { $0 + $1.bytes } > free
        if short, known == nil {
            known = read()
            sort(known)
            short = survey.fresh.reduce(Int64(0)) { $0 + $1.bytes } > free
        }
        // What is read counts for the albums waiting too: one already there needs no room.
        let counted = (short ? waiting : []) + survey.fresh.filter { short || partial.contains($0.id) }
        if !counted.isEmpty { survey.room = roomNeeded(counted, setup: setup, top: top, holdings: known) }
        return survey
    }

    /// Queues albums once what they find on the destination is known. Asked before "Stop": nothing joins a
    /// queue given up since. A question at hand (a title to tell apart, a stop) is answered first, never replaced.
    private func admit(_ survey: SendSurvey, asked: [LibraryAlbum], generation: Int, to place: TransferDestination, origin: URL?,
                       originTicket: DriveTicket?, destinationTicket: DriveTicket?) async {
        guard generation == transfer.generation else { return }
        guard !survey.unreadable else {
            message = L("Cannot read “%@”. If macOS denied access, allow TuneMender in System Settings › Privacy & Security › Files and Folders, or use “Open Folder…”.", "\(place.label)")
            return
        }
        // Albums that joined the queue while these were looked at are not counted twice.
        let queued = transfer.ids
        let fresh = survey.fresh.filter { !queued.contains($0.id) }
        guard !fresh.isEmpty else {
            toast(L("Already on the drive or in the queue"), asked.count == 1 ? asked[0].title : counted(asked.count, "album", "albums"), kind: .info)
            return
        }
        // Albums waiting before these, counted with them: their room is known from now on.
        for (id, bytes) in survey.room { transfer.estimated(id, bytes: bytes, to: place.medium) }
        guard roomCheck(fresh, room: survey.room, to: place) else { return }
        // Nothing is looked for online for a copy between drives, nor for a profile that writes neither tags
        // nor covers: the profile the copy will follow (the open drive's, as it is set now).
        let profile = place.isOpen ? activeProfile : place.profile
        let writesOnline = profile.completesTags || profile.embedsCovers
        let incomplete = completeOnline && origin == nil && writesOnline ? fresh.filter { !library.onlineNeeds($0).isEmpty } : []
        let join = { [weak self] in
            self?.join(fresh, room: survey.room, generation: generation, to: place, origin: origin,
                       originTicket: originTicket, destinationTicket: destinationTicket)
        }
        if incomplete.isEmpty || UserDefaults.standard.bool(forKey: "completeOnlineAccepted") { join(); return }
        while confirmation != nil || report != nil {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard generation == transfer.generation else { return }
        }
        // Answered meanwhile (another sending asked it), or the option turned off: not asked again. The rest is
        // checked again as the albums join.
        if !completeOnline || UserDefaults.standard.bool(forKey: "completeOnlineAccepted") { join(); return }
        guard originTicket?.isValid ?? true, destinationTicket?.isValid ?? true else { message = DriveChanged().localizedDescription; return }
        confirmation = Confirmation(
            title: L("Complete online before sending"),
            summary: (incomplete.count == 1 ? L("Titles, the year or the cover are missing on this album.") : L("Titles, the year or the cover are missing on ") + counted(incomplete.count, "album", "albums") + "."),
            lines: [L("The title and artist of these albums are sent to musicbrainz.org; the cover comes from coverartarchive.org."),
                    L("What is found goes into the copy on the drive. The collection's files are not modified."),
                    L("This is only asked once; the option is turned off in Settings → Online search.")],
            warning: nil, confirmLabel: L("Search and continue"), subjects: incomplete.map { subject($0) }, symbol: "globe",
            drive: place.drive) {
            UserDefaults.standard.set(true, forKey: "completeOnlineAccepted")
            join()
        }
    }

    /// True when the albums fit on the destination, with what the queue still has to write there; said otherwise.
    private func roomCheck(_ albums: [LibraryAlbum], room: [String: Int64], to place: TransferDestination) -> Bool {
        let needed = albums.reduce(Int64(0)) { $0 + (room[$1.id] ?? $1.bytes) }
        let free = Importer.freeSpace(at: place.folder) - transfer.remainingBytes(to: place.medium)
        guard needed > free else { return true }
        let said = L("%1$@ needed, %2$@ left on “%3$@”.", "\(AppModel.size(needed))", "\(AppModel.size(max(free, 0)))", "\(place.label)")
        // A report already open stays: this one is said in the corner.
        if report != nil { message = L("Not enough room") + " — " + said; return false }
        report = ReportSheet(title: L("Not enough room"), message: said, lines: [], kind: .warning)
        return false
    }

    /// The albums join the queue, checked once more right before: the queue, the drives and the room may have
    /// changed while they were looked at or asked about.
    private func join(_ albums: [LibraryAlbum], room: [String: Int64], generation: Int, to place: TransferDestination, origin: URL?,
                      originTicket: DriveTicket?, destinationTicket: DriveTicket?) {
        guard generation == transfer.generation else { return }
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        // Both ends still the drives they were.
        guard originTicket?.isValid ?? true, destinationTicket?.isValid ?? true else { message = DriveChanged().localizedDescription; return }
        let queued = transfer.ids
        let fresh = albums.filter { !queued.contains($0.id) }
        guard !fresh.isEmpty, roomCheck(fresh, room: room, to: place) else { return }
        let wasActive = transfer.isActive
        // The destination folder as it is now: a link put in its place later gets nothing.
        guard let pin = DriveFolders.pin(place.folder) else { message = L("Cannot write") + " — " + place.label; return }
        transfer.add(fresh, route: TransferRoute(destination: place, origin: origin, destinationTicket: destinationTicket, originTicket: originTicket,
                                                 destinationPin: pin),
                     room: room)
        library.selecting = false
        if wasActive { toast(L("Added to the queue"), fresh.count == 1 ? fresh[0].title : counted(fresh.count, "album", "albums"), kind: .info) }
        runTransfer()
    }

    /// Asks before stopping: what waits is given up.
    func stopTransfer() {
        guard transfer.isActive else { return }
        confirmation = Confirmation(
            title: L("Stop sending?"),
            summary: L("The file being copied is finished, then sending stops. What is already on the drive stays there."),
            lines: [], warning: nil, confirmLabel: L("Stop"), symbol: "stop.circle.fill") { [weak self] in self?.cancelTransfer() }
    }

    /// What a plan of albums for a destination depends on, as the queue will make it. `origins`, by album id:
    /// the drive an album is read from (nil for the collection) and its identity.
    func sendSetup(_ albums: [LibraryAlbum], to place: TransferDestination, isOpen: Bool,
                   origins: [String: (url: URL?, identity: String?)]) -> SendSetup {
        var completions: [String: AlbumCompletion] = [:], keys: [String: String] = [:]
        for album in albums {
            let origin = origins[album.id] ?? (nil, nil)
            if origin.url == nil { completions[album.matchKey] = library.completion(for: album) }
            keys[album.id] = SentFolders.album(album.id, origin: origin.url, identity: origin.identity)
        }
        return SendSetup(root: place.folder, profile: isOpen ? nil : place.profile, converterAvailable: converter != nil,
                         separator: sendNameSeparator, completions: completions, recorded: SentFolders.recorded(on: place), keys: keys,
                         renamed: AppModel.renamedTitles)
    }

    /// The folder an album was given on the drive, when it is still that very folder, and the folders given to
    /// the other albums, in lower case.
    nonisolated static func folders(for album: LibraryAlbum, setup: SendSetup, top: DriveFolders) -> (own: String?, others: Set<String>) {
        given(setup.keys[album.id], recorded: setup.recorded, top: top)
    }

    /// How many tracks of an album a drive holds: in its own folder, else in the albums of its key, leaving out
    /// the folders given to other albums and what is no longer a real folder at the top (a link put there).
    nonisolated static func tracksThere(_ album: LibraryAlbum, in holdings: DriveHoldings, given: (own: String?, others: Set<String>),
                                        top: DriveFolders) -> Int {
        holdings.tracks(of: album.matchKey, own: given.own, isOthers: { given.others.contains($0) || !top.isFolder($0) })
    }

    /// The folder an album was given on a drive, when the top read shows it is still that folder (none when
    /// the top is not known), and the folders given to the other albums, in lower case.
    nonisolated static func given(_ key: String?, recorded: [String: String], top: DriveFolders?) -> (own: String?, others: Set<String>) {
        let own = key.flatMap { recorded[$0] }.flatMap { top?.folder(marked: $0) }
        let others = Set(recorded.filter { $0.key != key }.values.map { SentFolders.name($0).lowercased() })
        return (own, others)
    }

    /// The plan of one album for a destination, as the queue makes it and as its room is counted. `top`: the
    /// top of the drive. The album goes back to the folder it was given there; nothing else already there (a
    /// folder, a file, a link) is its own or ever added to: two editions of one title are never mixed, and an
    /// album whose folder was not recorded starts one of its own. `taken`: the folders given to other albums of
    /// the queue, in lower case.
    nonisolated static func sendPlan(_ album: LibraryAlbum, setup: SendSetup, top: DriveFolders, taken: Set<String>,
                                     existing: Set<String> = [], freeBytes: Int64? = nil, readsPictures: Bool = true) -> LibrarySender.Result {
        let own = folders(for: album, setup: setup, top: top).own
        let reserved = taken.union(top.names.subtracting([own?.lowercased()].compactMap { $0 }))
        return Profile.$forTask.withValue(setup.profile) {
            LibrarySender.plan([album], root: setup.root, existing: existing, converterAvailable: setup.converterAvailable,
                               freeBytes: freeBytes, completions: setup.completions, separator: setup.separator, reserved: reserved,
                               own: own.map { [album.id: $0] } ?? [:],
                               picture: readsPictures ? { SendCompletion.picture($0) } : { _ in nil })
        }
    }

    /// The album's own folders on the drive: the first folder under `root` of each file of a plan.
    nonisolated static func albumFolders(of plan: ImportPlan, root: URL) -> Set<String> {
        let base = root.standardizedFileURL.path.hasSuffix("/") ? root.standardizedFileURL.path : root.standardizedFileURL.path + "/"
        return Set(plan.items.map { item in
            let path = item.destinationFolder.standardizedFileURL.path
            let relative = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : item.destinationFolder.lastPathComponent
            return relative.split(separator: "/").first.map(String.init) ?? relative
        })
    }

    /// What each album needs on the drive, by album id, counted as the queue will plan them one after the
    /// other: only the files not there yet, under their names and in their folders. Reads the drive.
    nonisolated static func roomNeeded(_ albums: [LibraryAlbum], setup: SendSetup, top: DriveFolders,
                                       holdings: DriveHoldings? = nil) -> [String: Int64] {
        var taken: Set<String> = [], room: [String: Int64] = [:]
        for album in albums {
            // Known to be there in full: nothing to write.
            if let holdings {
                let given = folders(for: album, setup: setup, top: top)
                if tracksThere(album, in: holdings, given: given, top: top) >= album.tracks.count { room[album.id] = 0; continue }
            }
            let result = sendPlan(album, setup: setup, top: top, taken: taken, freeBytes: .max, readsPictures: false)
            room[album.id] = result.plan.totalBytes
            taken.formUnion(albumFolders(of: result.plan, root: setup.root).map { $0.lowercased() })
        }
        return room
    }

    /// A folder of the open drive no longer the one its album was read from: read again (another folder in its
    /// place), or out of the list (a link put there).
    fileprivate func readShownAgain(_ folder: URL, root: URL, route: TransferRoute) async {
        // The whole branch, as the drive's opening reads it (an album may lie in a folder of it), never through
        // a link: one put in its place gives nothing.
        let read = await Task.detached(priority: .userInitiated) { () -> (albums: [(URL, Album?, CGImage?)], refused: [URL]) in
            guard !Importer.linkInPath(from: root, to: folder) else { return ([], [folder]) }
            return AppModel.read(Scanner.albumFolders(under: folder), within: root)
        }.value
        guard source?.standardizedFileURL.path == root.standardizedFileURL.path, route.destinationStillThere else { return }
        // An album read again just as it was shown (the same files) keeps what was chosen for it.
        let fresh = Dictionary(read.albums.compactMap { url, album, _ in album.map { (url.standardizedFileURL, $0) } }, uniquingKeysWith: { first, _ in first })
        let same = Set(albums.filter { fresh[$0.folder.standardizedFileURL].map(AppModel.sameFiles($0)) ?? false }.map { $0.folder.standardizedFileURL })
        forget(branches: [folder], sparing: same)
        install(read.albums)
    }

    /// The album's folders of the top, made ready right before a copy. `reused`: the folder it goes back to
    /// (lower case), which must still be the folder told apart by `made`; the others are made now, each while
    /// `driveThere`, and never one already there. Each is then pinned for the copy (`DriveFolders.pin`); one
    /// that cannot be: those made are taken away again.
    nonisolated static func prepare(_ own: Set<String>, root: URL, reused: String?, made known: String?,
                                    driveThere: () -> Bool) -> SendFolders {
        let base = root.standardizedFileURL
        var made: [(name: String, pin: String)] = [], anchors: [String: String] = [:]
        for folder in own.sorted() where !folder.isEmpty {
            let url = base.appendingPathComponent(folder, isDirectory: true)
            if folder.lowercased() == reused {
                guard let known, DriveFolders.seen(url) == .folder(known), let pin = DriveFolders.pin(url) else {
                    takeAwayEmpty(made, root: root)
                    return .changed
                }
                anchors[url.path] = pin
                continue
            }
            guard driveThere() else { takeAwayEmpty(made, root: root); return .gone }
            // Made now (failing when anything is there under that name), and still a real folder right after.
            guard (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)) != nil,
                  let pin = DriveFolders.pin(url) else {
                takeAwayEmpty(made, root: root)
                return .changed
            }
            made.append((folder, pin)); anchors[url.path] = pin
        }
        return .ready(made: made, anchors: anchors)
    }

    /// Takes away the folders made for a copy that are still empty and still those very folders.
    nonisolated static func takeAwayEmpty(_ made: [(name: String, pin: String)], root: URL) {
        for folder in made {
            let url = root.standardizedFileURL.appendingPathComponent(folder.name, isDirectory: true)
            if DriveFolders.pin(url) == folder.pin { rmdir(url.path) }
        }
    }

    /// What a drive holds, for a sending. `root`: where albums are sent on it.
    nonisolated static func held(_ albums: [Album], root: URL? = nil) -> DriveHoldings {
        DriveHoldings(albums, root: root, renamed: renamedTitles)
    }

    /// Album names written to tell an album from another of the same title, by the match key of the album
    /// under its new name: the title it bears in the collection.
    nonisolated static var renamedTitles: [String: String] { UserDefaults.standard.dictionary(forKey: "renamedTitles") as? [String: String] ?? [:] }

    /// Stops after the file at hand and gives up what waits. No question asked.
    /// `atOnce`: the drive went or the app quits, so the conversion at hand is killed; "Stop" lets it end,
    /// as its window promises.
    func cancelTransfer(atOnce: Bool = false) {
        transfer.flag.cancel()
        // What was asked before and is still being looked at does not join afterwards.
        transfer.abandon()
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
    private func runTransfer() {
        guard transfer.task == nil else { return }
        // The drives are locked from here on: nothing is played from them, no album of them stays open.
        stopDrivePlayback()
        selection = nil
        let flag = CancelFlag()
        transfer.flag = flag
        let queue = transfer
        transfer.task = Task { [weak self] in
            var total = FixReport()
            var sent: [LibraryAlbum] = []
            var places: [String] = []
            var gains: [String] = [], notes: [String] = []
            /// Folders given to albums planned earlier, by destination then by album, and what the drives that
            /// are not open hold, by destination. An album sent again (cut short before) finds its own folder.
            var folders: [String: [String: Set<String>]] = [:]
            var held: [String: DriveHoldings] = [:]
            /// The top of each destination, read once and kept up to date as albums are copied there.
            var tops: [String: DriveFolders] = [:]
            // Albums planned again once because the top changed right before writing.
            var retried: Set<String> = []
            // The name each album is sent under, as answered (nil: its own title), asked once.
            var titleAnswers: [String: String?] = [:]
            var misses = 0
            // The album planned again (put back by `again`): what was answered for it holds; any other request
            // of it starts afresh.
            var replanning: String?
            while let self, !flag.isCancelled, let asked = queue.next() {
                if replanning != asked.id { titleAnswers[asked.id] = nil; retried.remove(asked.id) }
                replanning = nil
                guard let route = queue.route(asked.id) else { continue }
                let place = route.destination
                let root = place.folder
                // As counted when it joined the queue, even if the collection was read again since.
                let expected = asked.tracks.count
                // A drive pulled out, or another one in its place: its albums are given up, the others go on.
                guard route.destinationStillThere, route.originStillThere else {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(asked.title)"))
                    queue.adjust(expected: expected, planned: 0)
                    continue
                }
                let fromCollection = route.origin == nil
                var album = fromCollection ? (self.library.album(asked.id) ?? asked) : asked
                queue.show(album)
                // What the destination holds: known for the open drive, read once for another.
                let isOpen = self.source?.standardizedFileURL.path == root.standardizedFileURL.path
                // What the album lacks is looked for online first; it goes into the copy only, for a profile
                // that writes tags or covers.
                let sendProfile = isOpen ? self.activeProfile : place.profile
                // Never without the consent asked once: whatever profile the drive was given since.
                if fromCollection, self.completeOnline, UserDefaults.standard.bool(forKey: "completeOnlineAccepted"),
                   sendProfile.completesTags || sendProfile.embedsCovers, misses < 2 {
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
                if flag.isCancelled { break }
                var there: DriveHoldings
                if isOpen { there = AppModel.held(self.albums, root: root) } else if let known = held[place.medium] { there = known } else {
                    queue.stage = L("Reading “%@”…", "\(place.label)")
                    there = await Task.detached(priority: .userInitiated) {
                        AppModel.held(Scanner.scan(root, shouldContinue: { !flag.isCancelled }).albums, root: root)
                    }.value
                    queue.stage = ""
                    if flag.isCancelled { break }
                    held[place.medium] = there
                }
                let converter = self.converter
                let known = fromCollection ? self.library.completion(for: album) : nil
                // The copy follows the player of its destination, whatever the open drive is set for.
                let profile: Profile? = isOpen ? nil : place.profile
                let setup = self.sendSetup([album], to: place, isOpen: isOpen,
                                           origins: [album.id: (route.origin, route.originTicket?.identity)])
                // The top of the drive, read once, off the main thread. Not read: nothing is taken as gone,
                // nothing is sent there.
                var top: DriveFolders
                if let known = tops[place.medium] { top = known } else {
                    guard let read = await Task.detached(priority: .userInitiated, operation: { try? DriveFolders.look(root) }).value else {
                        notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                        queue.adjust(expected: expected, planned: 0)
                        continue
                    }
                    top = read
                    tops[place.medium] = read
                }
                if flag.isCancelled { break }
                // Read and searched a while: both ends still the drives they were.
                guard route.destinationStillThere, route.originStillThere else {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    queue.adjust(expected: expected, planned: 0)
                    continue
                }
                // Cut short on the drive: planned again, the files already there are left alone. Counted in
                // the album's own folder when it was given one; never in another album's.
                var given = AppModel.folders(for: album, setup: setup, top: top)
                // The folder the album goes back to, as the top was read a while ago: still that very folder
                // (nothing is planned from what a folder put in its place holds), else the top is read again.
                if let own = given.own, let made = setup.keys[album.id].flatMap({ setup.recorded[$0] }).flatMap(DriveFolders.made),
                   DriveFolders.seen(root.appendingPathComponent(own, isDirectory: true)) != .folder(made) {
                    if isOpen { await self.readShownAgain(root.appendingPathComponent(own, isDirectory: true), root: root, route: route) }
                    guard let now = await Task.detached(priority: .userInitiated, operation: { try? DriveFolders.look(root) }).value else {
                        notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                        queue.adjust(expected: expected, planned: 0)
                        continue
                    }
                    top = now
                    tops[place.medium] = now
                    given = AppModel.folders(for: album, setup: setup, top: top)
                    if isOpen { there = AppModel.held(self.albums, root: root) }
                } else if given.own == nil, isOpen, let mark = setup.keys[album.id].flatMap({ setup.recorded[$0] }), top.lost(mark) {
                    // Its folder was already gone or replaced when the top was read: what the open drive still
                    // shows there is read again, or leaves the list, before anything is counted.
                    await self.readShownAgain(root.appendingPathComponent(SentFolders.name(mark), isDirectory: true), root: root, route: route)
                    there = AppModel.held(self.albums, root: root)
                }
                var existing = Set(there.counts.keys)
                if AppModel.tracksThere(album, in: there, given: given, top: top) < album.tracks.count {
                    existing.remove(album.matchKey)
                } else {
                    existing.insert(album.matchKey)
                }
                // Per album as queued (two editions of one title are two albums): one sent again finds its own,
                // in this queue or since an earlier one.
                let taken = (folders[place.medium] ?? [:]).filter { $0.key != asked.id }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
                let result = AppModel.sendPlan(album, setup: setup, top: top, taken: taken, existing: existing)
                var plan = result.plan
                // Another album of the destination bears this title: players that go by the title alone would
                // play the two as one. This one arrives under a name of its own (asked once, even when the album
                // is planned again).
                let title = LibraryGrouper.normalize(album.title)
                var sentAs: String?
                if (profile ?? self.activeProfile).distinctTitles, !plan.items.isEmpty,
                   !(there.titles[title] ?? []).subtracting([album.matchKey]).isEmpty {
                    let name: String?
                    if let answered = titleAnswers[asked.id] { name = answered } else {
                        name = await self.askDistinctTitle(album.title, proposed: "\(album.title) (\(album.artist.isEmpty ? "2" : album.artist))", place: place.label)
                        // Answered a while later: stopped, or a drive gone meanwhile, nothing of it is kept.
                        if flag.isCancelled { break }
                        guard route.destinationStillThere, route.originStillThere else {
                            notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                            queue.adjust(expected: expected, planned: 0)
                            continue
                        }
                        titleAnswers[asked.id] = .some(name)
                    }
                    if let name {
                        for index in plan.items.indices { plan.items[index].set["ALBUM"] = name }
                        sentAs = name
                    }
                }
                // Said only once the album is written to the folder it was given (a plan given up says nothing).
                var planNotes: [String] = [], planGains: [String] = []
                if !result.alreadyThere.isEmpty { planNotes.append(ReportMark.skipped + L("%@: already on the drive", "\(album.title)")) }
                if !plan.conflicts.isEmpty { planNotes.append("\(album.title) — " + counted(plan.conflicts.count, "file already there, skipped", "files already there, skipped")) }
                if !plan.unconvertible.isEmpty {
                    planNotes.append("\(album.title) — " + counted(plan.unconvertible.count, "file to convert refused", "files to convert refused") + ". \(Converter.installHint)")
                }
                queue.adjust(expected: expected, planned: plan.items.count)
                guard !plan.items.isEmpty else { notes += planNotes; continue }
                guard plan.hasEnoughSpace else {
                    notes += planNotes
                    notes.append(ReportMark.failed + "\(album.title) — " + L("Not enough room"))
                    queue.adjust(expected: plan.items.count, planned: 0)
                    continue
                }
                // A plain copy writes neither tags nor covers: there is nothing completed to report.
                if sendProfile.completesTags || sendProfile.embedsCovers {
                    let summary = SendCompletion.summary(album, known: known)
                    if !summary.gains.isEmpty { planGains.append("\(album.title) — " + L("Completed: ") + summary.gains.joined(separator: ", ")) }
                    if !summary.lacks.isEmpty { planGains.append("\(album.title) — " + L("Will stay without ") + summary.lacks.joined(separator: L(" or "))) }
                }
                // The album's folder, which may sit above the disc folders a plain copy keeps: its own, in this
                // queue and for the sendings to come.
                let own = AppModel.albumFolders(of: plan, root: root)
                // Right before writing (the drive is not locked for the Finder): the folder the album goes back to
                // is still that very folder; a new one is made here and now, on the drive it is meant for, never
                // one that came meanwhile under its name. Only these folders are looked at.
                let reused = given.own?.lowercased()
                let ownMade = setup.keys[album.id].flatMap { setup.recorded[$0] }.flatMap(DriveFolders.made)
                let ready = await Task.detached(priority: .userInitiated) { () -> SendFolders in
                    AppModel.prepare(own, root: root, reused: reused, made: ownMade, driveThere: { route.destinationStillThere })
                }.value
                // The folder the album went back to is no longer that folder: what the open drive shows of it is
                // read again (another folder), or leaves the list (a link put there).
                if case .changed = ready, isOpen, let reused = given.own {
                    await self.readShownAgain(root.appendingPathComponent(reused, isDirectory: true), root: root, route: route)
                }
                if case .changed = ready, route.destinationStillThere, route.originStillThere, retried.insert(asked.id).inserted {
                    // The top changed since it was read (a folder came, or went): planned again once, on what is there now.
                    let now = await Task.detached(priority: .userInitiated) { try? DriveFolders.look(root) }.value
                    if let now {
                        tops[place.medium] = now
                        queue.again(asked, expected: expected, planned: plan.items.count)
                        replanning = asked.id
                        continue
                    }
                }
                guard case .ready(let made, let anchors) = ready, route.destinationStillThere, route.originStillThere else {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    queue.adjust(expected: plan.items.count, planned: 0)
                    continue
                }
                notes += planNotes
                folders[place.medium, default: [:]][asked.id, default: []].formUnion(own.map { $0.lowercased() })
                queue.planned(asked.id, bytes: plan.totalBytes)
                for folder in made { top.note(folder.name, as: DriveFolders.seen(root.appendingPathComponent(folder.name, isDirectory: true))) }
                tops[place.medium] = top
                // What tells the album's folder apart as it was when the copy began: only that one is kept.
                let began = own.sorted().first.flatMap { top.mark($0) }

                // The importer goes folder by folder: the card follows the same order.
                let ordered = Dictionary(grouping: plan.items, by: \.destinationFolder).sorted { $0.key.path < $1.key.path }.flatMap(\.value)
                let base = queue.filesDone
                let follow: @Sendable (Int, Int) -> Void = { done, _ in
                    let item = done < ordered.count ? ordered[done] : nil
                    Task { @MainActor in
                        queue.step(done: base + done)
                        guard let item else { return }
                        queue.stage = item.needsConversion ? L("Tags and cover added")
                            : (sendProfile.completesTags || sendProfile.embedsCovers ? L("Copy, tags and cover") : L("Copy"))
                        queue.conversion = item.needsConversion ? AppModel.conversionLabel(item.source) : ""
                        queue.detail = item.destinationName
                    }
                }
                follow(0, plan.items.count)
                let report = await Task.detached(priority: .userInitiated) {
                    Profile.$forTask.withValue(profile) {
                        // Each file is written only on the drive it was meant for, into the folder it was given.
                        Importer.run(plan, converter: converter, progress: follow, shouldContinue: { !flag.isCancelled },
                                     driveThere: { route.destinationStillThere && route.originStillThere }, anchors: anchors)
                    }
                }.value
                total.merge(report)
                queue.step(done: base + plan.items.count)
                // What was completed is said once something was written with it.
                if report.changedCount > 0 { gains += planGains }
                // A folder made for this album and left empty (stopped before its first file) is taken away: only
                // on the drive it was made on, and only while it is the folder that was made. Then the album's
                // folders as they are now.
                let after = await Task.detached(priority: .utility) { () -> [(String, DriveFolders.Seen)] in
                    if route.destinationStillThere { AppModel.takeAwayEmpty(made, root: root) }
                    return own.map { ($0, DriveFolders.seen(root.appendingPathComponent($0, isDirectory: true))) }
                }.value
                for (folder, seen) in after { top.note(folder, as: seen) }
                tops[place.medium] = top
                // The album's folder, once on the drive (even cut short), kept for the sendings to come, under
                // the drive the albums went to, still that one: only when it is still the folder the copy began in.
                if route.destinationStillThere, !report.folderChanged, let key = setup.keys[album.id], let folder = own.sorted().first,
                   let mark = top.mark(folder), mark == began {
                    let dropped = SentFolders.record(mark, for: key, on: place, top: top)
                    // The folders of other albums found gone or replaced: what the open drive still shows there
                    // is read again, or leaves the list, before their marks are no more (their turn may come).
                    if isOpen {
                        for lost in dropped { await self.readShownAgain(root.appendingPathComponent(SentFolders.name(lost), isDirectory: true), root: root, route: route) }
                    }
                }
                // The collection knows the album under the name it was sent with, once a file bears it.
                if let sentAs, report.changedCount > 0 {
                    var renamed = AppModel.renamedTitles
                    renamed[LibraryGrouper.matchKey(title: sentAs, artist: album.artist)] = album.title
                    UserDefaults.standard.set(renamed, forKey: "renamedTitles")
                }

                if isOpen {
                    // What the drive holds now, read off the main thread: the album shows "on the drive" at once.
                    // Only folders reached without a link: what a link leads to is never taken for the drive's.
                    let touched = Set(plan.items.map(\.destinationFolder)).sorted { $0.path < $1.path }
                    let read = await Task.detached(priority: .userInitiated) { AppModel.read(touched, within: root) }.value
                    if self.source?.standardizedFileURL.path == root.standardizedFileURL.path, route.destinationStillThere {
                        self.install(read.albums)
                        self.forget(branches: read.refused)
                    }
                }
                if report.cancelled || report.volumeLost {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    // Stopped: nothing more is taken. A drive gone: the albums of the other drives go on.
                    if report.cancelled || flag.isCancelled { break }
                    continue
                }
                if !isOpen, report.changedCount > 0, let folder = own.sorted().first?.lowercased() {
                    // What its folder holds now, under the title written: complete only if all of it is there
                    // (an album cut short, or with tracks that could not be converted, can be sent again).
                    let complete = report.failures.isEmpty && plan.unconvertible.isEmpty
                    let before = given.own == nil ? 0 : (held[place.medium]?.inFolders[folder] ?? 0)
                    let keys = sentAs.map { [LibraryGrouper.matchKey(title: $0, artist: album.artist), album.matchKey] } ?? [album.matchKey]
                    held[place.medium, default: DriveHoldings()].replace(.init(
                        keys: keys, folder: folder, tracks: complete ? album.tracks.count : min(album.tracks.count, before + report.changedCount),
                        title: LibraryGrouper.normalize(sentAs ?? album.title)))
                }
                guard report.failures.isEmpty else {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    continue
                }
                sent.append(album)
                if !places.contains(place.label) { places.append(place.label) }
            }
            guard let self else { return }
            let left = queue.empty()
            let stopped = flag.isCancelled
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
                self.toast(what + L(" on “%@”", "\(places.joined(separator: ", "))"), ([sheet.message ?? ""] + gains).filter { !$0.isEmpty }.joined(separator: " "))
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
                        Text(L("Sending to “%@”…", "\(transfer.currentRoute?.destination.label ?? "")")).font(.callout.weight(.semibold)).lineLimit(1)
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
                                Text((album.artist.isEmpty ? counted(album.tracks.count, "track", "tracks") : album.artist)
                                     + (transfer.isMixed ? " → " + (transfer.route(album.id)?.destination.label ?? "") : ""))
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
    func receiveDrag(_ providers: [NSItemProvider], to place: TransferDestination? = nil) -> Bool {
        let ids = dragging
        let fresh = Date().timeIntervalSince(draggingSince) < 120
        dragging = []
        guard !ids.isEmpty, fresh, !providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else { return false }
        send(ids, to: place)
        return true
    }
}

/// "Send to drive": a plain button with one destination, a menu of the drives with several.
/// `done`: the open drive already holds it; with one destination there is then nothing to send.
struct SendButton: View {
    @EnvironmentObject var model: AppModel
    var disabled = false
    var done = false
    let help: String
    let send: (TransferDestination?) -> Void

    var body: some View {
        let places = model.destinations
        if places.count > 1 {
            PopMenu(items: places.map { place in PopItem(title: L("Send to “%@”", "\(place.label)"), icon: place.icon) { send(place) } }) {
                Label(L("Send to drive"), systemImage: "sdcard")
            }
            .buttonStyle(.pill(.primary)).disabled(disabled)
            .help(help)
        } else {
            Button { send(places.first) } label: { Label(done ? L("Already on the drive") : L("Send to drive"), systemImage: done ? "checkmark" : "sdcard") }
                .buttonStyle(.pill(.primary)).disabled(disabled || done || places.isEmpty)
                .help(places.isEmpty ? L("Insert an SD card or a USB drive, or open a destination folder") : help)
        }
    }
}
