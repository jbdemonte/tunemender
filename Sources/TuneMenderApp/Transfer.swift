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
/// one title are two albums). Kept for a folder of the Mac and for a drive known by its identity.
enum SentFolders {
    private static let key = "sentFolders"

    /// The destination as a key that outlives the drive's departures; nil for a drive known by no identity.
    static func place(_ destination: TransferDestination) -> String? { place(folder: destination.folder, drive: destination.drive) }

    static func place(folder: URL, drive: DriveStamp?) -> String? {
        let id = folder.standardizedFileURL.path
        guard let drive else { return id + "#mac" }
        return drive.identity.map { id + "#" + $0 }
    }

    /// By album id, what was recorded for the destination (the drive is not looked at).
    static func recorded(on destination: TransferDestination) -> [String: String] { recorded(folder: destination.folder, drive: destination.drive) }

    static func recorded(folder: URL, drive: DriveStamp?) -> [String: String] {
        guard let place = place(folder: folder, drive: drive) else { return [:] }
        return (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]])?[place] ?? [:]
    }

    /// What the drive holds under `root`, read off the main thread: those of `recorded` still there, by album
    /// id, and every folder there, in lower case.
    static func look(_ recorded: [String: String], under root: URL) -> Given {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let folders = Set(names.filter { name in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isFolder) && isFolder.boolValue
        }.map { $0.lowercased() })
        return Given(own: recorded.filter { folders.contains($0.value.lowercased()) }, folders: folders)
    }

    struct Given: Sendable {
        /// By album id, the folder each album was given, still on the drive.
        var own: [String: String] = [:]
        /// Every folder on the drive, in lower case.
        var folders: Set<String> = []
    }

    /// The folder given to an album; `there`, read before: those still on the drive (the others are forgotten).
    static func record(_ folder: String, for album: String, on destination: TransferDestination, there: [String: String]) {
        guard let place = place(destination) else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        var here = there
        here[album] = folder
        all[place] = here
        UserDefaults.standard.set(all, forKey: key)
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
    /// The folders recorded for this destination, by album id (not looked at on the drive).
    let recorded: [String: String]
}

/// Where a queued album goes, and the drive it comes from when it is not the collection. Each end
/// keeps the drive it was on when the albums were queued (nil for a folder of the Mac): another medium
/// mounted at the same place since, or the same one taken out and put back, is not that drive.
struct TransferRoute: Sendable {
    let destination: TransferDestination
    let origin: URL?
    var destinationTicket: DriveTicket? = nil
    var originTicket: DriveTicket? = nil

    /// The destination is there, on the very drive it was chosen on. Read afresh, from any thread.
    var destinationStillThere: Bool { (destinationTicket?.isValid ?? true) && FileManager.default.fileExists(atPath: destination.folder.path) }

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
        enqueue(albums, to: place, origin: nil, destinationTicket: destinationTicket)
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
        Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) {
                files.flatMap { LibraryGrouper.albums(from: LibraryIndex.read(files: $0)) }
            }.value
            guard let self, self.source == source else { return }
            guard originTicket?.isValid ?? true, destinationTicket?.isValid ?? true else { self.message = DriveChanged().localizedDescription; return }
            self.enqueue(read, to: place, origin: source, originTicket: originTicket, destinationTicket: destinationTicket)
        }
    }

    private func enqueue(_ albums: [LibraryAlbum], to place: TransferDestination, origin: URL?, originTicket: DriveTicket? = nil,
                         destinationTicket: DriveTicket?) {
        guard !albums.isEmpty else { return }
        // A job on the drive (its scan, a fix) must end first.
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        // What a drive that is not open holds is read when its turn comes.
        let held = place.isOpen ? AppModel.held(self.albums, root: place.folder) : nil
        let recorded = SentFolders.recorded(on: place)
        let queued = transfer.ids
        var keys: Set<String> = []
        // An album cut short on the drive (a stop, a drive pulled out) can be sent again: what is there is kept.
        let fresh = albums.filter { album in
            (held.map { AppModel.onDrive(album, held: $0, own: recorded[album.id]) } ?? 0) < album.tracks.count
                && !queued.contains(album.id) && keys.insert(album.matchKey).inserted
        }
        guard !fresh.isEmpty else {
            toast(L("Already on the drive or in the queue"), albums.count == 1 ? albums[0].title : counted(albums.count, "album", "albums"), kind: .info)
            return
        }
        let whole = fresh.reduce(Int64(0)) { $0 + $1.bytes }
        let free = Importer.freeSpace(at: place.folder) - transfer.remainingBytes(to: place.medium)
        guard whole > free else {
            admit(fresh, room: [:], to: place, origin: origin, originTicket: originTicket, destinationTicket: destinationTicket)
            return
        }
        // Not room for all of it: an album cut short before only needs what it lacks. Counted as the copy
        // will be made (the same names and folders; the files already there are left alone), reading no
        // picture, off the main thread: the drive is looked at for each file.
        let setup = sendSetup(fresh, to: place, fromCollection: origin == nil, isOpen: place.isOpen)
        Task { [weak self] in
            let room = await Task.detached(priority: .userInitiated) { AppModel.roomNeeded(fresh, setup: setup) }.value
            self?.admit(fresh, room: room, to: place, origin: origin, originTicket: originTicket, destinationTicket: destinationTicket)
        }
    }

    /// Queues albums once the room they need is known: `room`, by album id; its size for an album not in it.
    private func admit(_ albums: [LibraryAlbum], room: [String: Int64], to place: TransferDestination, origin: URL?,
                       originTicket: DriveTicket?, destinationTicket: DriveTicket?) {
        // Counted a moment ago: the queue and the drive may have changed since.
        guard !isBusy, !transfer.isStopping else { message = L("A job is already running: wait for it to finish."); return }
        let queued = transfer.ids
        let fresh = albums.filter { !queued.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let needed = fresh.reduce(Int64(0)) { $0 + (room[$1.id] ?? $1.bytes) }
        let free = Importer.freeSpace(at: place.folder) - transfer.remainingBytes(to: place.medium)
        guard needed <= free else {
            report = ReportSheet(title: L("Not enough room"),
                                 message: L("%1$@ needed, %2$@ left on “%3$@”.", "\(AppModel.size(needed))", "\(AppModel.size(max(free, 0)))", "\(place.label)"),
                                 lines: [], kind: .warning)
            return
        }
        let start = { [weak self] in
            guard let self else { return }
            // Asked a while ago (a question in between): both ends still the drives they were.
            guard originTicket?.isValid ?? true, destinationTicket?.isValid ?? true else { self.message = DriveChanged().localizedDescription; return }
            let wasActive = self.transfer.isActive
            self.transfer.add(fresh, route: TransferRoute(destination: place, origin: origin,
                                                          destinationTicket: destinationTicket, originTicket: originTicket),
                              room: room)
            self.library.selecting = false
            if wasActive { self.toast(L("Added to the queue"), fresh.count == 1 ? fresh[0].title : counted(fresh.count, "album", "albums"), kind: .info) }
            self.runTransfer()
        }
        // Nothing is looked for online for a copy between drives, nor for a profile that writes neither tags nor covers.
        let writesOnline = place.profile.completesTags || place.profile.embedsCovers
        let incomplete = completeOnline && origin == nil && writesOnline ? fresh.filter { !library.onlineNeeds($0).isEmpty } : []
        if incomplete.isEmpty || UserDefaults.standard.bool(forKey: "completeOnlineAccepted") { start(); return }
        confirmation = Confirmation(
            title: L("Complete online before sending"),
            summary: (incomplete.count == 1 ? L("Titles, the year or the cover are missing on this album.") : L("Titles, the year or the cover are missing on ") + counted(incomplete.count, "album", "albums") + "."),
            lines: [L("The title and artist of these albums are sent to musicbrainz.org; the cover comes from coverartarchive.org."),
                    L("What is found goes into the copy on the drive. The collection's files are not modified."),
                    L("This is only asked once; the option is turned off in Settings → Online search.")],
            warning: nil, confirmLabel: L("Search and continue"), subjects: incomplete.map { subject($0) }, symbol: "globe",
            drive: driveStamp(for: place.folder)) {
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

    /// What a plan of albums for a destination depends on, as the queue will make it.
    func sendSetup(_ albums: [LibraryAlbum], to place: TransferDestination, fromCollection: Bool, isOpen: Bool) -> SendSetup {
        var completions: [String: AlbumCompletion] = [:]
        if fromCollection { for album in albums { completions[album.matchKey] = library.completion(for: album) } }
        return SendSetup(root: place.folder, profile: isOpen ? nil : place.profile, converterAvailable: converter != nil,
                         separator: sendNameSeparator, completions: completions, recorded: SentFolders.recorded(on: place))
    }

    /// The plan of one album for a destination, as the queue makes it and as its room is counted. `given`:
    /// what the drive holds. The album goes back to the folder it was given there; any other folder already
    /// on the drive is not its own and is never added to (two editions of one title are never mixed; an album
    /// whose folder was not recorded starts a folder of its own). `taken`: the folders given to other albums of
    /// the queue, in lower case.
    nonisolated static func sendPlan(_ album: LibraryAlbum, setup: SendSetup, given: SentFolders.Given, taken: Set<String>,
                                     existing: Set<String> = [], freeBytes: Int64? = nil, readsPictures: Bool = true) -> LibrarySender.Result {
        let own = given.own[album.id]
        let reserved = taken.union(given.folders.subtracting([own?.lowercased()].compactMap { $0 }))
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
    nonisolated static func roomNeeded(_ albums: [LibraryAlbum], setup: SendSetup) -> [String: Int64] {
        let given = SentFolders.look(setup.recorded, under: setup.root)
        var taken: Set<String> = [], room: [String: Int64] = [:]
        for album in albums {
            let result = sendPlan(album, setup: setup, given: given, taken: taken, freeBytes: .max, readsPictures: false)
            room[album.id] = result.plan.totalBytes
            taken.formUnion(albumFolders(of: result.plan, root: setup.root).map { $0.lowercased() })
        }
        return room
    }

    /// What a drive holds, for a sending: the tracks of each album by match key, and the albums by title.
    struct Held: Sendable {
        var counts: [String: Int] = [:]
        /// The match keys of the albums that bear each title.
        var titles: [String: Set<String>] = [:]
        /// The tracks under each folder of the top of the drive, by its name in lower case.
        var inFolders: [String: Int] = [:]
    }

    /// `root`: where albums are sent on that drive, to count the tracks of each of its folders.
    nonisolated static func held(_ albums: [Album], root: URL? = nil) -> Held {
        let renamed = renamedTitles
        let base = root.map { MusicSource.slashed($0.standardizedFileURL.path) }
        var held = Held()
        for album in albums {
            let keys = cardKeys(album, renamed: renamed)
            for key in keys { held.counts[key] = max(held.counts[key] ?? 0, album.tracks.count) }
            held.titles[LibraryGrouper.normalize(album.displayName), default: []].insert(keys[0])
            let path = album.folder.standardizedFileURL.path
            if let base, path.hasPrefix(base), let top = path.dropFirst(base.count).split(separator: "/").first {
                held.inFolders[top.lowercased(), default: 0] += album.tracks.count
            }
        }
        return held
    }

    /// How many tracks of an album the drive holds: those in the folder it was given there, when it was
    /// given one (another edition of the same title, complete, does not make it complete); else as many as
    /// the album of the drive that bears its title has.
    nonisolated static func onDrive(_ album: LibraryAlbum, held: Held, own: String?) -> Int {
        if let own { return held.inFolders[own.lowercased()] ?? 0 }
        return held.counts[album.matchKey] ?? 0
    }

    /// Album names written to tell an album from another of the same title, by the match key of the album
    /// under its new name: the title it bears in the collection.
    nonisolated static var renamedTitles: [String: String] { UserDefaults.standard.dictionary(forKey: "renamedTitles") as? [String: String] ?? [:] }

    /// The keys under which an album of a drive is the same as one of the collection: its own, then the one
    /// of the title it had before it was told apart from another album of the same title.
    nonisolated static func cardKeys(_ album: Album, renamed: [String: String]) -> [String] {
        let title = album.displayName, artist = album.displayArtist
        var keys = [LibraryGrouper.matchKey(title: title, artist: artist)]
        let plain = SameTitle.plain(title, artist: artist, year: album.year)
        if plain != title { keys.append(LibraryGrouper.matchKey(title: plain, artist: artist)) }
        if let old = renamed[keys[0]] { keys.append(LibraryGrouper.matchKey(title: old, artist: artist)) }
        return keys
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
            var held: [String: Held] = [:]
            var misses = 0
            while let self, !flag.isCancelled, let asked = queue.next() {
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
                if fromCollection, self.completeOnline, sendProfile.completesTags || sendProfile.embedsCovers, misses < 2 {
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
                var there: Held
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
                let setup = self.sendSetup([album], to: place, fromCollection: fromCollection, isOpen: isOpen)
                // The folders given before on this drive, still on it: looked at off the main thread.
                let recorded = setup.recorded
                let given = await Task.detached(priority: .userInitiated) { SentFolders.look(recorded, under: root) }.value
                if flag.isCancelled { break }
                // Cut short on the drive: planned again, the files already there are left alone. Counted in
                // the album's own folder when it was given one.
                var existing = Set(there.counts.keys)
                if AppModel.onDrive(album, held: there, own: given.own[album.id]) < album.tracks.count {
                    existing.remove(album.matchKey)
                } else {
                    existing.insert(album.matchKey)
                }
                // Per album as queued (two editions of one title are two albums): one sent again finds its own,
                // in this queue or since an earlier one.
                let taken = (folders[place.medium] ?? [:]).filter { $0.key != asked.id }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
                let result = AppModel.sendPlan(album, setup: setup, given: given, taken: taken, existing: existing)
                var plan = result.plan
                // Another album of the destination bears this title: players that go by the title alone would
                // play the two as one. This one arrives under a name of its own.
                let title = LibraryGrouper.normalize(album.title)
                if (profile ?? self.activeProfile).distinctTitles, !plan.items.isEmpty,
                   !(there.titles[title] ?? []).subtracting([album.matchKey]).isEmpty,
                   let name = await self.askDistinctTitle(album.title, proposed: "\(album.title) (\(album.artist.isEmpty ? "2" : album.artist))", place: place.label) {
                    for index in plan.items.indices { plan.items[index].set["ALBUM"] = name }
                    // The collection still knows the album under the name it was sent with.
                    var renamed = AppModel.renamedTitles
                    renamed[LibraryGrouper.matchKey(title: name, artist: album.artist)] = album.title
                    UserDefaults.standard.set(renamed, forKey: "renamedTitles")
                }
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
                // A plain copy writes neither tags nor covers: there is nothing completed to report.
                if sendProfile.completesTags || sendProfile.embedsCovers {
                    let summary = SendCompletion.summary(album, known: known)
                    if !summary.gains.isEmpty { gains.append("\(album.title) — " + L("Completed: ") + summary.gains.joined(separator: ", ")) }
                    if !summary.lacks.isEmpty { gains.append("\(album.title) — " + L("Will stay without ") + summary.lacks.joined(separator: L(" or "))) }
                }
                // The album's folder, which may sit above the disc folders a plain copy keeps: its own, in this
                // queue and for the sendings to come.
                let own = AppModel.albumFolders(of: plan, root: root)
                folders[place.medium, default: [:]][asked.id, default: []].formUnion(own.map { $0.lowercased() })
                if let folder = own.sorted().first { SentFolders.record(folder, for: asked.id, on: place, there: given.own) }
                queue.planned(asked.id, bytes: plan.totalBytes)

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
                        // Each file is written only on the drive it was meant for.
                        Importer.run(plan, converter: converter, progress: follow, shouldContinue: { !flag.isCancelled },
                                     driveThere: { route.destinationStillThere && route.originStillThere })
                    }
                }.value
                total.merge(report)
                queue.step(done: base + plan.items.count)

                if isOpen {
                    // What the drive holds now, read off the main thread: the album shows "on the drive" at once.
                    let touched = Set(plan.items.map(\.destinationFolder)).sorted { $0.path < $1.path }
                    let read = await Task.detached(priority: .userInitiated) { AppModel.read(touched) }.value
                    if self.source?.standardizedFileURL.path == root.standardizedFileURL.path, route.destinationStillThere { self.install(read) }
                }
                if report.cancelled || report.volumeLost {
                    notes.append(ReportMark.failed + L("“%@” was not sent in full.", "\(album.title)"))
                    // Stopped: nothing more is taken. A drive gone: the albums of the other drives go on.
                    if report.cancelled || flag.isCancelled { break }
                    continue
                }
                if !isOpen {
                    // Known as complete there only if all of it is there: an album cut short, or with tracks
                    // that could not be converted, can be sent again.
                    if report.failures.isEmpty, plan.unconvertible.isEmpty { held[place.medium, default: Held()].counts[album.matchKey] = album.tracks.count }
                    held[place.medium, default: Held()].titles[title, default: []].insert(album.matchKey)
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
