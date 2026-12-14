import SwiftUI
import DiskArbitration
import AppKit
import ImageIO
import TuneMenderCore

/// Disk Arbitration's word on the disks: one that disappears (a card pulled out, ejected or not) or
/// whose volume path changes (mounted, unmounted). The calls come on the main queue.
final class DiskWatcher {
    private let session: DASession?
    private let changed: (URL?) -> Void

    /// `changed` gets the place where the volume of a disk that vanished was mounted, when it is known.
    init(changed: @escaping @MainActor (URL?) -> Void) {
        self.changed = { place in MainActor.assumeIsolated { changed(place) } }
        session = DASessionCreate(kCFAllocatorDefault)
        guard let session else { return }
        DASessionSetDispatchQueue(session, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskDisappearedCallback(session, nil, { disk, context in
            guard let context else { return }
            let place = (DADiskCopyDescription(disk) as? [CFString: Any])?[kDADiskDescriptionVolumePathKey] as? URL
            Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().changed(place)
        }, context)
        let keys = [kDADiskDescriptionVolumePathKey] as CFArray
        DARegisterDiskDescriptionChangedCallback(session, nil, keys, { _, _, context in
            guard let context else { return }
            Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().changed(nil)
        }, context)
    }

    /// Off its queue, the session calls nothing more: no call reaches a watcher that is gone.
    deinit {
        if let session { DASessionSetDispatchQueue(session, nil) }
    }
}

/// Thread-safe cancel switch shared with background work.
/// The flag of a job, kept where what follows the job can still ask whether it was stopped.
final class FlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var held: CancelFlag?
    var flag: CancelFlag? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
}

/// An eject that was asked about: it stops being valid the moment its drive goes away.
final class EjectTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var revoked = false
    private var held: Cleaner.Pinned?
    let url: URL
    init(_ url: URL) { self.url = url }
    func revoke() { lock.lock(); revoked = true; held = nil; lock.unlock() }
    /// The music folder, held open from before it is looked at until its files are removed: what is removed is
    /// reached from it. Let go before the drive is ejected, or it would be in use.
    var pin: Cleaner.Pinned? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
    var isValid: Bool { lock.lock(); defer { lock.unlock() }; return !revoked }
}

/// The drive asked about is no longer there, or another one took its place.
struct DriveChanged: LocalizedError {
    var errorDescription: String? { L("The drive was taken out in the meantime: nothing was done.") }
}

/// The media whose first opening asks which profile it should get.
struct ProfileQuestion: Identifiable {
    let id = UUID()
    let folder: URL
    /// The drive it is about: the answer is dropped if another one took its place.
    var drive: DriveStamp?
}

struct VolumeInfo: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    /// How the card is formatted, in short: "FAT32", "exFAT", "APFS".
    var format = ""
    /// Size of an allocation block, in bytes; 0 when unknown.
    var blockSize = 0
    var capacity: Int64 = 0
    var kind = Kind.external
    /// What tells this medium from another one mounted at the same place (see `AppModel.identity(of:)`).
    var identity: String?

    /// What the medium is, as far as the system tells.
    enum Kind {
        case card, stick, external

        var label: String {
            switch self {
            case .card: return L("SD card")
            case .stick: return L("USB drive")
            case .external: return L("External disk")
            }
        }

        var icon: String {
            switch self {
            case .card: return "sdcard.fill"
            case .stick: return "mediastick"
            case .external: return "externaldrive.fill"
            }
        }
    }

    /// A card or a stick is there for music: opened by itself. A large disk holds other things: opened on request.
    var opensByItself: Bool { kind != .external && capacity <= 600_000_000_000 }

    /// Asks the system what holds the volume. Nil for a disk image, which is not a medium to prepare.
    static func kind(of url: URL) -> Kind? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let description = DADiskCopyDescription(disk) as? [CFString: Any] else { return .external }
        let bus = (description[kDADiskDescriptionDeviceProtocolKey] as? String ?? "").lowercased()
        let model = ((description[kDADiskDescriptionDeviceModelKey] as? String ?? "") + " "
                     + (description[kDADiskDescriptionMediaNameKey] as? String ?? "")).lowercased()
        #if DEBUG
        // TUNEMENDER_DISK_IMAGES=1: a disk image counts as a card, to try cards without one.
        if ProcessInfo.processInfo.environment["TUNEMENDER_DISK_IMAGES"] == "1", bus.contains("virtual") || bus.contains("disk image") { return .card }
        #endif
        if bus.contains("virtual") || bus.contains("disk image") { return nil }
        if bus.contains("secure digital") || model.contains("card") || model.contains("sd/") || model.contains("sdxc") || model.contains("sdhc")
            || model.contains("reader") { return .card }
        let removable = description[kDADiskDescriptionMediaRemovableKey] as? Bool ?? false
        return removable ? .stick : .external
    }

    /// Car stereos read FAT32, and many read exFAT; the formats of the Mac or of Windows are rarely read.
    var isUsualForCars: Bool { format.isEmpty || format.hasPrefix("FAT") || format == "exFAT" }

    /// Everything known about the card, for the tooltip.
    var technical: String {
        var lines = [L("Format: %@", "\(format.isEmpty ? L("unknown") : format)")]
        if capacity > 0 { lines.append(L("Capacity: %@", "\(AppModel.size(capacity))")) }
        if blockSize > 0 { lines.append(L("Block size: %@ KB", "\(blockSize / 1024)")) }
        lines.append(L("Mounted at %@", "\(url.path)"))
        if !isUsualForCars { lines.append(L("Few car stereos read this format: prefer FAT32 or exFAT.")) }
        return lines.joined(separator: "\n")
    }

    /// The file system as the kernel names it, turned into the name people know.
    static func format(of url: URL, described: String?) -> (name: String, blockSize: Int) {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return ("", 0) }
        let kind = withUnsafeBytes(of: &info.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let name: String
        switch kind {
        case "msdos": name = ["FAT32", "FAT16", "FAT12"].first { described?.contains($0) == true } ?? "FAT"
        case "exfat": name = "exFAT"
        case "apfs": name = "APFS"
        case "hfs": name = L("Mac OS Extended (HFS+)")
        case "ntfs": name = "NTFS"
        default: name = described ?? kind
        }
        return (name, Int(info.f_bsize))
    }
}

struct Progress {
    var title: String
    var done = 0
    var total = 0
    /// Set while a library is read: the card is then not involved.
    var library: LibraryIndex.Status?
    var libraryName = ""
    /// The job leaves the played files alone: the player stays usable while it runs.
    var keepsPlaying = false
    /// What is being handled right now, when the job says so.
    var detail = ""
    /// The album at hand, shown with its cover (a hash of the collection's miniatures), and what is done to it.
    var albumTitle = ""
    var albumArtist = ""
    var coverHash = ""
    /// The cover itself, for an album of the card.
    var coverImage: CGImage?
    var stage = ""
    /// Set when the file at hand changes format: "FLAC → MP3".
    var conversion = ""
    /// Good news about the album at hand: "14 titres trouvés".
    var note = ""
    /// What the job works on: the panel warns about that, and only that.
    enum Place { case card, online, collection }
    var place = Place.card
    var started = Date()
    /// When the first item was done: the pace is measured from there.
    var firstDone: Date?

    /// Seconds left at the pace so far, once a few items are done.
    var remaining: Double? {
        guard let firstDone, done >= 2, total > done else { return nil }
        let elapsed = Date().timeIntervalSince(firstDone)
        guard elapsed > 2 else { return nil }
        return elapsed / Double(done - 1) * Double(total - done)
    }
}

/// A recap the user must accept before anything is written.
struct Confirmation: Identifiable {
    let id = UUID()
    let title: String
    let summary: String
    let lines: [String]
    let warning: String?
    let confirmLabel: String
    /// The albums the action is about, shown with their covers.
    var subjects: [DialogSubject] = []
    /// The symbol of the head; without one, it follows what the action does.
    var symbol: String?
    /// Erases something for good: the head and the button turn red.
    var destructive = false
    /// A plain remark under the lines, where a warning would cry wolf.
    var note: String?
    /// A text to check or change before confirming: its first value, and what confirming does with it
    /// in place of `action`.
    var field: String?
    var fieldAction: ((String) -> Void)?
    /// The value that changes nothing: with it, or with nothing typed, there is nothing to confirm.
    var fieldUnchanged: String?
    /// The other button, when it is a choice of its own and not a way out; dismissing the dialog takes it.
    var cancelLabel: String?
    var cancelAction: (() -> Void)?
    /// The drive the action works on, as it was when it was asked: confirming does nothing if that
    /// drive was taken out since, or another one put in its place.
    var drive: DriveStamp?
    /// Told once the question is gone, answered or not, after its answer ran: one a task waits for is
    /// always answered, even when something else takes its place.
    var whenGone: (() -> Void)?
    /// Which waiting task asks it: the question is taken away when that task is stopped.
    var asking: UUID?
    let action: () -> Void
}

/// A drive as it was at one moment: where it is mounted, what it is, and how many times a medium
/// left that place before.
struct DriveStamp: Equatable, Sendable {
    let path: String
    let identity: String?
    let departures: Int
}

/// An album as every dialog shows it: cover, name, artist and a line of facts.
struct DialogSubject: Identifiable {
    let id: String
    var title: String
    var subtitle = ""
    var facts = ""
    var image: CGImage?
}

struct ReportSheet: Identifiable {
    enum Kind { case success, warning, info }
    let id = UUID()
    let title: String
    /// One sentence under the title.
    var message: String?
    var lines: [String]
    var kind: Kind = .info
    /// Folder holding the saved originals, offered as a Finder link.
    var backup: URL?
    /// The albums the report is about, shown with their covers.
    var subjects: [DialogSubject] = []
}

/// A short notice in the bottom right corner of the window, which goes away by itself.
struct Toast: Identifiable, Equatable {
    let id = UUID()
    let title: String
    var message = ""
    var kind: ReportSheet.Kind = .success
    var keepsSolo = false
    /// A button that answers the notice, when it asks something.
    var actionTitle = ""
    var action: (() -> Void)?

    static func == (left: Toast, right: Toast) -> Bool {
        left.id == right.id && left.title == right.title && left.message == right.message
            && left.kind == right.kind && left.actionTitle == right.actionTitle
    }
}

/// Put in front of a report line to say how it went, whatever the language of the line.
enum ReportMark {
    static let failed = "\u{2717} "
    static let skipped = "\u{21B7} "
    static let manual = "\u{261E} "
}

enum Thumbnails {
    static func make(_ data: Data, maxSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Orders of the album list.
enum AlbumSort: String, CaseIterable, Identifiable {
    case name, artist, year, size, state
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .name: return "textformat"
        case .artist: return "person"
        case .year: return "calendar"
        case .size: return "internaldrive"
        case .state: return "exclamationmark.triangle"
        }
    }
    var label: String {
        switch self {
        case .name: return L("Album name")
        case .artist: return L("Artist")
        case .year: return L("Year, newest first")
        case .size: return L("Size, largest first")
        case .state: return L("Problems first")
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    /// What the launch decided: until the first lot is looked at, nothing of the window is shown.
    enum Launch { case undecided, solo, normal }

    enum LaunchMode { case main, miniPlayer, files }
    @Published private(set) var launch: Launch = .undecided {
        willSet { launchTrace("launch \(newValue)") }
    }
    @Published var welcoming = false
    @Published var launchWindow = LaunchWindow.load(.standard) {
        didSet { launchWindow?.save(.standard) }
    }
    @Published var volumes: [VolumeInfo] = []
    @Published var source: URL? {
        didSet {
            if source != oldValue { sourceDrive = driveStamp(for: source) }
            if source == nil { activeProfileID = Profile.plainCopy.id }
        }
    }
    @Published var albums: [Album] = [] { didSet { albumsStamp &+= 1; lookAtTop() } }
    /// Changes with the albums of the drive: what is worked out from them is kept until then.
    private(set) var albumsStamp = 0
    /// The top of the open drive, read off the main thread each time its albums change: tells whether the
    /// folders given to albums sent there are still those folders. Nil until read, or when it cannot be.
    @Published private(set) var sourceTop: DriveFolders?
    /// Changes with `sourceTop`.
    private(set) var topStamp = 0
    private var lookingAtTop = false

    private func lookAtTop() {
        guard !lookingAtTop else { return }   // looked at again once the look under way ends
        guard let root = source else {
            if sourceTop != nil { sourceTop = nil; topStamp &+= 1 }
            return
        }
        lookingAtTop = true
        let opening = self.opening, stamp = albumsStamp
        Task.detached(priority: .utility) { [weak self] in
            let top = try? DriveFolders.look(root)
            await MainActor.run {
                guard let self else { return }
                self.lookingAtTop = false
                if self.opening == opening, self.source == root {
                    self.sourceTop = top
                    self.topStamp &+= 1
                }
                if self.albumsStamp != stamp || self.opening != opening { self.lookAtTop() }
            }
        }
    }
    private var listMemo: (key: String, value: [Album])?
    @Published var thumbnails: [URL: CGImage] = [:]
    @Published var selection: URL?
    private var destinationsKey = "\u{0}"
    private var destinationsMemo: [TransferDestination] = []
    /// Albums of the open drive being dragged, to be dropped on another drive.
    var draggingAlbums: [URL] = [] { didSet { draggingAlbumsSince = Date() } }
    private(set) var draggingAlbumsSince = Date.distantPast
    /// The whole card by default; false keeps only the albums with something to fix.
    @Published var showAll = true
    let player = Player()
    let library = LibraryStore()
    let playlists = Playlists()
    /// ⌘Z and ⇧⌘Z, for the queue, the playlists, the favorites and the history.
    let undo = UndoCenter()
    lazy var browserLibrary = MusicBrowserLibrary(library, playlists)
    let booth = Booth()
    /// The media keys, the headsets and the Control Centre: they command the player and show its track.
    private(set) var nowPlaying: NowPlaying!
    /// The cover of the track being played on the Dock icon, when the setting asks for it.
    private(set) var dockCover: DockCover!
    /// The notification that says each new track.
    private(set) var trackAnnouncer: TrackAnnouncer!
    /// The albums being sent to the drive, behind the window.
    let transfer = TransferQueue()
    @Published var sort = AlbumSort(rawValue: UserDefaults.standard.string(forKey: "albumSort") ?? "") ?? .name {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "albumSort") }
    }
    /// Covers in a grid rather than rows.
    @Published var gridView = UserDefaults.standard.object(forKey: "gridView") as? Bool ?? true {
        didSet { UserDefaults.standard.set(gridView, forKey: "gridView") }
    }
    /// Pictures picked by the user, not written yet, by album folder.
    @Published var chosenCovers: [URL: Data] = [:]
    private var previewMemo: [URL: (data: Data, image: CGImage?, info: ImageInfo)] = [:]

    /// The picture chosen for an album, ready to be drawn, and what it is: worked out once per picture,
    /// not at each redraw of the page.
    func chosenPreview(_ data: Data, for folder: URL) -> (image: CGImage?, info: ImageInfo) {
        if let known = previewMemo[folder], known.data == data { return (known.image, known.info) }
        let made = (data: data, image: Thumbnails.make(data, maxSide: 600), info: ImageInspector.inspect(data))
        previewMemo = [folder: made]
        return (made.image, made.info)
    }

    /// Album names typed by the user for albums that share their title with another, not written yet, by album folder.
    @Published var chosenTitles: [URL: String] = [:]
    private var titlesMemo: (stamp: Int, value: [URL: String])?

    /// Asked while albums are sent: the album bears the title of another album of its destination. The name
    /// to write on the drive, or nil to keep the title. Waits for the dialog at hand to be answered first.
    func askDistinctTitle(_ title: String, proposed: String, place: String) async -> String? {
        // The queue stopped (or the app quits) while it waits: nothing is asked, the title is kept.
        while confirmation != nil || report != nil || progress != nil {
            guard !Task.isCancelled else { return nil }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        guard !Task.isCancelled else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                var answered = false
                let answer: (String?) -> Void = { name in
                    guard !answered else { return }
                    answered = true
                    continuation.resume(returning: name)
                }
                var question = Confirmation(
                    title: L("“%1$@” already holds an album called “%2$@”", place, title),
                    summary: L("Some cars play albums of the same title as one, tracks mixed. This album can be sent under a name of its own; you can change it. Your collection is not changed."),
                    lines: [], warning: nil, confirmLabel: L("Fix and use this name"), symbol: "square.stack.fill") {}
                question.asking = id
                question.field = proposed
                question.fieldUnchanged = title
                question.fieldAction = { typed in
                    let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                    answer(name.isEmpty || name == title ? nil : name)
                }
                question.cancelLabel = L("Keep the current title")
                question.cancelAction = { answer(nil) }
                // Taken away without an answer: the title is kept, and the queue goes on.
                question.whenGone = { answer(nil) }
                // Stopped between the check above and now: not asked.
                if Task.isCancelled { answer(nil); return }
                confirmation = question
            }
        } onCancel: {
            // Stopped while it is asked: the question goes (and so is answered), the queue can end.
            Task { @MainActor [weak self] in
                if let self, self.confirmation?.asking == id { self.confirmation = nil }
            }
        }
    }

    /// The album name "Fix" writes on an album that shares its title: the one typed, else the one proposed.
    func distinctTitle(for album: Album) -> String? {
        guard album.has(.sameTitle) else { return nil }
        if let typed = chosenTitles[album.folder]?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty { return typed }
        if titlesMemo?.stamp != albumsStamp { titlesMemo = (albumsStamp, SameTitle.proposals(for: albums)) }
        return titlesMemo?.value[album.folder]
    }
    @Published var progress: Progress?
    /// How far the reading of a collection is. Told seven times a second: kept apart, so that only the card that
    /// shows it is drawn again, and not every view that looks at this model.
    let reading = LibraryReading()
    @Published var confirmation: Confirmation? {
        willSet {
            if let gone = confirmation, gone.id != newValue?.id, let whenGone = gone.whenGone {
                DispatchQueue.main.async { whenGone() }
            }
        }
    }
    @Published var report: ReportSheet?
    @Published var searchAlbum: Album?
    /// Album of the collection whose cover is being chosen among what is found online.
    @Published var librarySearchAlbum: LibraryAlbum?
    /// The collection whose locations are being edited.
    @Published var editedCollection: UUID?
    /// True while the "free up space" sheet is open.
    @Published var showCompress = false
    /// Album whose text tags are being looked up online.
    @Published var tagSearchAlbum: Album?
    /// Official track lists picked by the user, by album folder; the detail view copies them into its table.
    @Published var tagProposals: [URL: ReleaseDetails] = [:]
    /// A refusal or an error to tell: shown as a notice in the corner, never as a stock alert.
    var message: String? {
        didSet {
            guard let message else { return }
            self.message = nil
            // Twice as long as a plain notice: it explains why nothing happened.
            toast(message, kind: .warning, lasting: 2)
        }
    }
    /// First album shown in the grid of the card: not published, scrolling must not redraw anything.
    var gridScroll: URL?
    /// Album the grid must scroll to and point out for a moment.
    @Published var pointedAlbum: URL?

    /// From the player bar: the grid of the card on the album being played, then its page.
    func showPlaying(_ folder: URL) {
        let onGrid = library.activeID == nil && selection == nil
        if onGrid, pointedAlbum == folder { pointedAlbum = nil; reveal(folder); return }
        library.activeID = nil
        selection = nil
        showAll = true
        searchText = ""
        gridView = true
        pointedAlbum = folder
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if self?.pointedAlbum == folder { self?.pointedAlbum = nil }
        }
    }
    @Published private(set) var toasts: [Toast] = []
    /// How long a notice stays, in seconds.
    @AppStorage("toastSeconds") var toastSeconds = 5.0

    /// Shows a notice for `toastSeconds`; several stack. A notice may carry one button, which
    /// closes it and runs its action.
    func toast(_ title: String, _ message: String = "", kind: ReportSheet.Kind = .success, lasting factor: Double = 1,
               keepsSolo: Bool = false, actionTitle: String = "", action: (() -> Void)? = nil) {
        // The same thing said twice in a row shows once.
        if let last = toasts.last, last.title == title, last.message == message, last.keepsSolo == keepsSolo { return }
        let toast = Toast(title: title, message: message, kind: kind, keepsSolo: keepsSolo,
                          actionTitle: actionTitle, action: action)
        toasts.append(toast)
        if toasts.count > 6 { toasts.removeFirst(toasts.count - 6) }
        // Alone, the mini player is the only place the notices are read: a warning brings the
        // window back so that it cannot be missed. With the reader put away, it brings the window
        // back too, the player attached.
        player.visual.flyingPlayer?.syncNotice()
        if kind == .warning && !keepsSolo {
            if player.visual.solo { leaveSolo() }
            else if keepsRunningWithoutWindow { showMainWindow() }
        }
        let seconds = min(max(toastSeconds, 1), 60) * factor
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            self?.dismiss(toast)
        }
    }

    func dismiss(_ toast: Toast) {
        toasts.removeAll { $0.id == toast.id }
        player.visual.flyingPlayer?.syncNotice()
    }

    func revealForOpen(needsSheet: Bool = false) {
        if keepsRunningWithoutWindow || (needsSheet && player.visual.solo) {
            showMainWindow()
        } else if !player.visual.solo, let main = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
                  main.isMiniaturized {
            main.deminiaturize(nil)
        }
    }

    func openNotice(_ text: String, kind: ReportSheet.Kind = .warning) {
        if kind == .warning { revealForOpen() }
        guard !keepsRunningWithoutWindow else { return }
        OpenJournal.log("notice solo=\(player.visual.solo) \(text)")
        toast(text, kind: kind, keepsSolo: true)
    }

    func openSkin(_ url: URL) {
        revealForOpen()
        let result = BoothSkins.shared.importFile(url)
        if let message = result.message { openNotice(message, kind: result.kind) }
    }

    @AppStorage("musicBrainzContact") var contact = ""
    /// Albums sent to the card that lack titles, a year or a cover are completed from MusicBrainz.
    @AppStorage("completeOnline") var completeOnline = true
    /// Between the number and the title in the names of the files sent to the card.
    @AppStorage("sendNameSeparator") var sendNameSeparator = LibrarySender.defaultSeparator

    /// The path to ffmpeg set by the user; empty, it is looked for in the usual places.
    @AppStorage("ffmpegPath") var ffmpegPath = ""
    @Published private(set) var converter = Converter.locate(preferred: UserDefaults.standard.string(forKey: "ffmpegPath") ?? "") {
        didSet { updateDecoders(); player.decoderSettingsChanged() }
    }

    /// Looks for ffmpeg again: after the path was changed, or when it was just installed.
    private func updateDecoders() {
        PlayQueue.decodesOgg = converter != nil
        RetroMusic.select(converter?.ffmpeg)
    }

    func detectConverter() { converter = Converter.locate(preferred: ffmpegPath) }

    /// The profile asks for conversions that cannot be made.
    var missesConverter: Bool { converter == nil && AudioKind.driveFormats.contains { !activeProfile.reads($0) } }
    var cancelFlag = CancelFlag()
    /// True while a search the user is waiting for runs (an album being sent): background searches stand aside.
    var urgentSearch = false
    private var sharedSearch: (contact: String, search: CoverSearch)?
    /// The one door to MusicBrainz: every search of the app waits its turn there, so that together they keep
    /// to one request a second.
    var onlineSearch: CoverSearch {
        if let sharedSearch, sharedSearch.contact == contact { return sharedSearch.search }
        let search = CoverSearch(contact: contact)
        sharedSearch = (contact, search)
        return search
    }
    private var observers: [NSObjectProtocol] = []
    /// Tells of the disks that vanish or lose their volume, ejected or not.
    private var diskWatcher: DiskWatcher?
    /// The looks at the volumes a moment after Disk Arbitration spoke, and after each change: a volume
    /// that is going may still be listed at the first look. Each says only what changed.
    private var diskRecheck: DispatchWorkItem?
    private var lateRecheck: DispatchWorkItem?
    /// How many times a medium left each mount point (taken out, ejected, or replaced by another).
    private var departures: [String: Int] = [:]
    /// The drive the job at hand works on, when it works on one.
    private var jobTicket: DriveTicket?
    /// Set while the completion of a job whose drive left runs: what it read is not shown.
    private(set) var completingWithoutItsDrive = false
    /// The tickets given out, revoked when their drive leaves.
    private let tickets = NSHashTable<DriveTicket>.weakObjects()
    /// The drive of the open folder, as it was opened.
    private(set) var sourceDrive: DriveStamp?

    // MARK: Profiles

    @Published var profiles: [Profile] = [.standard] { didSet { profilesChanged() } }
    /// The profile of the open media; `Profile.plainCopy` when none is open or when it has none.
    @Published var activeProfileID = Profile.plainCopy.id { didSet { profilesChanged() } }
    /// The media whose first opening asks which profile it should get.
    @Published var profileQuestion: ProfileQuestion?
    /// Changes when a drive's profile is chosen: what is drawn for it follows.
    @Published private(set) var driveProfileRevision = 0
    private var loadingProfiles = false
    private var afterFirstScan: (() -> Void)?

    var activeProfile: Profile {
        guard source != nil else { return .plainCopy }
        return profiles.first { $0.id == activeProfileID } ?? .plainCopy
    }

    /// The profile chosen for a drive or folder; nil when it was never chosen.
    func chosenProfile(for url: URL) -> Profile? {
        rememberedProfile(AppModel.remembered("driveProfiles")[profileKey(for: url)])
    }

    func profile(for url: URL) -> Profile { chosenProfile(for: url) ?? .plainCopy }

    private func rememberedProfile(_ text: String?) -> Profile? {
        guard let text, let id = UUID(uuidString: text) else { return nil }
        if id == Profile.plainCopyID { return .plainCopy }
        return profiles.first { $0.id == id }
    }

    /// What tells a drive or folder from another for its profile: its volume, else its path.
    func profileKey(for url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let volume = volumes.first(where: {
            let base = $0.url.standardizedFileURL.path
            return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }) {
            return AppModel.driveKey(volume.url)
        }
        return path
    }

    /// Remembers the profile of a drive or folder, and gives it to the media when it is the open one.
    /// Refused while albums are being sent there: the copy at hand follows the profile it started with.
    @discardableResult
    func chooseProfile(_ profile: Profile, for url: URL, drive: DriveStamp? = nil) -> Bool {
        guard !transfer.engages(url) else { message = driveLockedMessage; return false }
        // Asked about a drive that another one has replaced since: nothing is kept for either.
        if let drive, !isCurrent(drive) { message = L("The drive was taken out in the meantime: nothing was done."); return false }
        AppModel.remember(profile.id.uuidString, for: profileKey(for: url), in: "driveProfiles")
        driveProfileRevision &+= 1
        if let source, profileKey(for: source) == profileKey(for: url) { activeProfileID = profile.id }
        return true
    }

    private func loadProfiles() {
        loadingProfiles = true
        defer { loadingProfiles = false; Profile.current = activeProfile }
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "profiles"),
           let saved = try? JSONDecoder().decode([Profile].self, from: data), !saved.isEmpty {
            profiles = saved
        }
        // The profile belongs to the media: with nothing open, the application works on plain copies.
        activeProfileID = Profile.plainCopy.id
    }

    /// Saves the profiles, puts the profile of the open media in force and judges its albums again.
    private func profilesChanged() {
        guard !loadingProfiles else { return }
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "profiles") }
        // A changed profile changes what the drives get: the list of destinations is made again.
        driveProfileRevision &+= 1
        guard Profile.current != activeProfile.sanitized else { return }
        Profile.current = activeProfile
        albums = SameTitle.marked(albums.map { album in
            var copy = album
            copy.diagnostics = Diagnostics.evaluate(album)
            return copy
        })
    }

    func addProfile(copying source: Profile? = nil, preset: Profile.Preset? = nil) {
        var profile = source ?? preset?.profile ?? Profile(name: L("New profile"))
        profile.id = UUID()
        if source != nil { profile.name += L(" (copy)") }
        profiles.append(profile)
    }

    func removeProfile(_ id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        if activeProfileID == id { activeProfileID = profiles[0].id }
    }

    // MARK: What is remembered about each drive

    /// What tells a drive from another: its volume identifier, else its name.
    static func driveKey(_ volume: URL) -> String {
        (try? volume.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? volume.lastPathComponent
    }

    private static func remembered(_ key: String) -> [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
    private static func remember(_ value: String?, for drive: String, in key: String) {
        var all = remembered(key)
        all[drive] = value
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The drive that holds the open folder, when it is on one.
    var openVolume: VolumeInfo? {
        guard let path = source?.standardizedFileURL.path else { return nil }
        return volumes.first { volume in
            let base = volume.url.standardizedFileURL.path
            return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }

    /// Where albums can be sent: the open drive or folder first, then the other drives plugged in. Never a
    /// place of the collection. A disk that was never given a music folder is left out until it is opened once.
    var destinations: [TransferDestination] {
        // A medium that left and came back is another destination: what was chosen before it left is not it.
        let key = ([source?.path ?? "", activeProfileID.uuidString, "\(driveProfileRevision)", "\(profiles.count)", "\(library.sources.count)"]
                   + volumes.map { "\($0.url.path)=\($0.identity ?? "")#\(departures[AppModel.place($0.url)] ?? 0)" }).joined(separator: "\u{1}")
        if key == destinationsKey { return destinationsMemo }
        var list: [TransferDestination] = []
        if let source {
            list.append(TransferDestination(folder: source, label: openVolume?.name ?? source.lastPathComponent, profile: activeProfile,
                                            isOpen: true, icon: openVolume?.kind.icon ?? "folder.fill", drive: sourceDrive))
        }
        let open = openVolume?.url
        for volume in volumes where volume.url != open && library.location(overlapping: volume.url) == nil {
            let drive = AppModel.driveKey(volume.url)
            var folder: URL?
            if let relative = AppModel.remembered("driveFolders")[drive] {
                let kept = relative.isEmpty ? volume.url : volume.url.appendingPathComponent(relative, isDirectory: true)
                if FileManager.default.fileExists(atPath: kept.path) { folder = kept }
            }
            if folder == nil, volume.kind != .external { folder = volume.url }
            guard let folder else { continue }
            // A drive that was never given a profile is copied as it is, until one is chosen for it.
            let profile = rememberedProfile(AppModel.remembered("driveProfiles")[drive]) ?? .plainCopy
            list.append(TransferDestination(folder: folder, label: volume.name, profile: profile, isOpen: false, icon: volume.kind.icon,
                                            drive: driveStamp(for: folder)))
        }
        destinationsKey = key
        destinationsMemo = list
        return list
    }

    /// The destination that is this drive, if albums can be sent to it.
    func destination(on volume: URL) -> TransferDestination? {
        let base = MusicSource.slashed(volume.standardizedFileURL.path)
        return destinations.first { MusicSource.slashed($0.folder.standardizedFileURL.path).hasPrefix(base) }
    }

    /// The music folder of the open drive, relative to it; empty when it is the whole drive.
    var musicFolderOfOpenDrive: String {
        guard let volume = openVolume, let source else { return "" }
        return String(source.standardizedFileURL.path.dropFirst(volume.url.standardizedFileURL.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Opens a drive on its music folder: the one remembered, the whole drive for a card or a stick,
    /// and a folder to choose for a disk, which holds other things than music.
    func open(volume: VolumeInfo) {
        guard !isBusy else { return }
        if let relative = AppModel.remembered("driveFolders")[AppModel.driveKey(volume.url)] {
            let folder = relative.isEmpty ? volume.url : volume.url.appendingPathComponent(relative, isDirectory: true)
            if FileManager.default.fileExists(atPath: folder.path) { open(folder); return }
        }
        if volume.kind == .external { chooseMusicFolder(on: volume) } else { open(volume.url) }
    }

    /// Asks which folder of the drive holds the music. Nothing is read, cleaned or deleted outside it.
    func chooseMusicFolder(on volume: VolumeInfo) {
        guard !isBusy else { return }
        guard !transfer.isActive else { message = driveLockedMessage; return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = volume.url
        panel.message = L("Choose the folder of “%@” that holds the music. TuneMender reads, cleans and deletes nothing outside it.", "\(volume.name)")
        panel.prompt = L("Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let base = volume.url.standardizedFileURL.path, path = url.standardizedFileURL.path
        guard path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/") else {
            message = L("This folder is not on “%@”.", "\(volume.name)")
            return
        }
        let relative = String(path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        AppModel.remember(relative, for: AppModel.driveKey(volume.url), in: "driveFolders")
        open(url)
    }

    /// The model of the running application, for the application delegate. The scene uses the same one.
    static let shared = AppModel()
    static weak var current: AppModel?

    init() {
        AppModel.current = self
        undo.model = self
        // Ogg and Opus play only when ffmpeg is there to decode them.
        updateDecoders()
        library.model = self
        playlists.model = self
        booth.model = self
        player.visual.live = booth
        playlists.attach(library)
        // A queue put together by hand mixes albums: each track then shows its own.
        player.lookup = { [weak self] url in
            guard let self, let album = self.playlists.album(ofPath: url.path) else { return nil }
            return (album.title, self.library.image(album.coverHash))
        }
        // The scenes show the cover of what is played, wherever it comes from.
        player.visual.coverSource = { [weak self] in
            guard let self else { return nil }
            if self.booth.onAir { return self.booth.live.cover }
            return self.player.coverShown(self.thumbnails)
        }
        library.preload()
        loadProfiles()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // Read here, not later: the same card mounted again at the same place is another mount.
                let gone = name == NSWorkspace.didUnmountNotification ? note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL : nil
                // On the spot, on the main queue this runs on: a job that deletes must not see its ticket valid a moment longer.
                MainActor.assumeIsolated {
                    if let gone, let self {
                        if self.ejecting?.url.standardizedFileURL.path == gone.standardizedFileURL.path { self.revokeEject() }
                        self.departed(gone)
                    }
                }
                Task { @MainActor in self?.volumesChanged() }
            })
        }
        // A card pulled out without being ejected: the disk vanishes, and the unmount above may never
        // be told. Disk Arbitration says it.
        diskWatcher = DiskWatcher { [weak self] place in
            guard let self else { return }
            // A volume known to be gone counts at once, before any look at the list.
            if let place { self.departed(place) }
            // Several calls for one card: one look once they are over, and another later, each on its
            // own: a volume that is going may still be listed at the first.
            self.diskRecheck = self.recheckVolumes(after: 0.3, replacing: self.diskRecheck)
            self.lateRecheck = self.recheckVolumes(after: 1.5, replacing: self.lateRecheck)
        }
        // ffmpeg may have been installed while the application was in the background.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isBusy else { return }
                if self.converter.map({ !FileManager.default.isExecutableFile(atPath: $0.ffmpeg.path) }) ?? true { self.detectConverter() }
            }
        })
        // The media keys, the headsets and the Control Centre are told of the player from here on.
        nowPlaying = NowPlaying(player: player, booth: booth)
        dockCover = DockCover(player: player)
        trackAnnouncer = TrackAnnouncer(player: player)
    }

    /// The setting of the Dock cover changed: the icon is put on or taken away at once.
    func refreshDockCover() {
        dockCover.refresh(force: true)
    }

    /// Decides the launch, once: the ordinary one, or the player alone in front of a window nobody sees.
    /// What used to run in `init` runs here, in the same order; the decision comes first.
    func start(_ mode: LaunchMode) {
        guard launch == .undecided else { return }
        OpenJournal.log("decision \(mode)")
        launchTrace("start \(mode)")
        let solo = mode != .main
        player.visual.soloByChoice = mode == .miniPlayer
        player.visual.solo = solo
        launch = solo ? .solo : .normal
        GlobalControls.shared.refresh()
        refreshVolumes()
        // `TuneMender <folder>` opens that folder straight away.
        // `TuneMender --library <folder>` registers that folder as a library and shows it.
        var arguments = Array(CommandLine.arguments.dropFirst())
        if let flag = arguments.firstIndex(of: "--library"), arguments.indices.contains(flag + 1) {
            let folder = URL(fileURLWithPath: arguments[flag + 1])
            arguments.removeSubrange(flag...flag + 1)
            // Shown once the card, if any, has been read: one background job at a time.
            afterFirstScan = { [weak self] in
                guard let library = self?.library else { return }
                library.add([folder])
                if library.activeID == nil { library.activeID = library.connected.first?.id }
            }
        }
        if let path = arguments.first(where: { !$0.hasPrefix("-") }) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                open(URL(fileURLWithPath: path))
            }
        } else if !solo, volumes.count == 1, volumes[0].opensByItself, !CommandLine.arguments.contains("--no-auto-open") {
            open(volume: volumes[0])      // One card or stick inserted: no need to ask which one.
        }
        if source == nil { afterFirstScan?(); afterFirstScan = nil }
        launchTrace("drive \(source?.path ?? "-")")
        player.visual.syncFlyingPlayer()
        resumeLastSession(unless: mode == .files)
    }

    enum SessionRestore { case pending, restoring, settled }
    #if DEBUG
    var restoreChanged: ((String) -> Void)?
    #endif
    private var waitingForSession: [CheckedContinuation<Void, Never>] = []
    private(set) var sessionRestore = SessionRestore.pending {
        didSet {
            OpenJournal.log("sessionRestore \(sessionRestore)")
            if sessionRestore == .settled {
                for waiter in waitingForSession { waiter.resume() }
                waitingForSession.removeAll()
            }
            #if DEBUG
            restoreChanged?(String(describing: sessionRestore))
            #endif
        }
    }

    func waitForSession() async {
        if sessionRestore == .settled { return }
        await withCheckedContinuation { waitingForSession.append($0) }
    }

    /// The session goes first even on a mini player launch. Only the deciding file lot bypasses it.
    private func resumeLastSession(unless files: Bool) {
        guard !files, SessionKeeper.enabled, player.queue.isEmpty else { sessionRestore = .settled; return }
        sessionRestore = .restoring
        let file = SessionKeeper.file
        Task {
            defer { sessionRestore = .settled }
            let session = await Task.detached(priority: .userInitiated) { () -> Session? in
                Session.load(from: file)?.keeping { FileManager.default.fileExists(atPath: $0.path) }
            }.value
            guard let session, !session.tracks.isEmpty else { return }
            #if DEBUG
            if let delay = Double(OpenJournal.setting("ResumeDelay", "RESUME_DELAY") ?? ""), delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            #endif
            guard player.queue.isEmpty, SessionKeeper.enabled else { return }
            player.resume(session)
        }
    }

    /// Whether the main window may step aside for the detached player alone.
    var canEnterSolo: Bool {
        let visual = player.visual
        guard launch == .normal, !isBusy, confirmation == nil, !booth.shown, !visual.solo else { return false }
        if visual.mainHasSheet { return false }
        let main = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
        return main?.attachedSheet == nil
    }

    /// Puts the main window aside and leaves the detached player alone, on demand. Nothing is
    /// remembered: the next launch shows the window again.
    func enterSolo() {
        guard canEnterSolo else { return }
        let visual = player.visual
        // What the window showed of the player is put away before the window goes.
        visual.expanded = false
        visual.setStage(false)
        if !visual.playerDetached { visual.playerDetached = true }
        visual.soloByChoice = true
        // The window goes away before the reader takes the keyboard: showing it is not the same as
        // playing alone, and the gate must not bring it back on the way.
        launch = .solo
        visual.solo = true
    }

    /// The reader was put away with the window still hidden: closing the last window is not a
    /// reason to quit, and the Dock brings the window back with the player attached.
    private(set) var keepsRunningWithoutWindow = false

    /// The cross of the reader while the window is out of sight: the player goes away and the
    /// window stays hidden. The music goes on, and the Dock brings the window back with the
    /// player attached to it.
    func closePlayerAlone() {
        guard launch == .solo, player.visual.solo else { return }
        keepsRunningWithoutWindow = true
        player.visual.soloByChoice = false
        // Detached first: while the player is still alone, the reader stays up. Leaving solo
        // then puts the reader away.
        player.visual.playerDetached = false
        player.visual.solo = false
        launch = .normal
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.alphaValue = 1
            window.ignoresMouseEvents = false
        }
        player.visual.flyingPlayer?.watchMainWindow()
    }

    /// Brings the main window back with the player attached, from the Dock or its menu.
    func showMainWindow() {
        guard launch != .undecided else { return }
        keepsRunningWithoutWindow = false
        // The player is no longer a module of its own: the window shows it in its bar.
        player.visual.playerDetached = false
        if player.visual.solo { leaveSolo(); return }
        launch = .normal
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        window.alphaValue = 1
        window.ignoresMouseEvents = false
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// Leaves the player alone for the window, once. The player stays where it is; the music does not stop.
    func leaveSolo() {
        guard launch == .solo else { return }
        keepsRunningWithoutWindow = false
        player.visual.soloByChoice = false
        player.visual.solo = false
        launch = .normal
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.alphaValue = 1
            window.ignoresMouseEvents = false
            window.makeKeyAndOrderFront(nil)
        }
        // The window may only be arriving now: the detached player watches it from here on.
        player.visual.flyingPlayer?.watchMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Total and free bytes of the volume holding `url`.
    static func space(at url: URL) -> (total: Int64, free: Int64)? {
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity, total > 0 else { return nil }
        return (Int64(total), Int64(free))
    }

    var musicBytes: Int64 { albums.reduce(0) { $0 + $1.tracks.reduce(0) { $0 + $1.fileSize } } }
    var trackCount: Int { albums.reduce(0) { $0 + $1.tracks.count } }

    var isBusy: Bool { progress != nil }
    var blocksPlayback: Bool { progress?.keepsPlaying == false }
    var sourceIsVolume: Bool { openVolume != nil }
    var selectedAlbum: Album? { albums.first { $0.id == selection } }

    /// Words typed in the search field of the album list.
    @Published var searchText = ""

    var visibleAlbums: [Album] {
        let key = "\(albumsStamp)-\(showAll)-\(sort.rawValue)-\(chosenCovers.count)-\(searchText)"
        if let listMemo, listMemo.key == key { return listMemo.value }
        let value = visibleAlbumsNow
        listMemo = (key, value)
        return value
    }

    private var visibleAlbumsNow: [Album] {
        let words = searchText.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
        return albums.filter { showAll || needsFixing($0) }
            .filter { album in
                guard !words.isEmpty else { return true }
                let text = "\(album.displayName) \(album.displayArtist) \(album.folder.lastPathComponent)"
                    .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                return words.allSatisfy { text.contains($0) }
            }
            .sorted { a, b in
                switch sort {
                case .name: break
                case .artist:
                    let order = a.displayArtist.localizedStandardCompare(b.displayArtist)
                    if order != .orderedSame { return order == .orderedAscending }
                case .year:
                    if a.year != b.year { return a.year > b.year }
                case .size:
                    let x = AppModel.bytes(a), y = AppModel.bytes(b)
                    if x != y { return x > y }
                case .state:
                    if a.severity != b.severity { return a.severity > b.severity }
                }
                let order = a.displayName.localizedStandardCompare(b.displayName)
                return order == .orderedSame ? a.folder.path < b.folder.path : order == .orderedAscending
            }
    }

    static func bytes(_ album: Album) -> Int64 { album.tracks.reduce(0) { $0 + $1.fileSize } }

    /// Albums the "to fix" list holds.
    var toFixCount: Int { albums.filter(needsFixing).count }

    /// A real problem, or a cover waiting to be written. A cover that only could be normalised does not count.
    func needsFixing(_ album: Album) -> Bool { album.severity >= .warning || chosenCovers[album.folder] != nil }

    /// Opens the album before or after the open one, in the order of the library.
    func step(_ offset: Int) {
        let list = visibleAlbums
        guard let index = list.firstIndex(where: { $0.id == selection }), list.indices.contains(index + offset) else { return }
        selection = list[index + offset].id
    }

    /// Selects an album, leaving the "to fix" list or the search if they hide it.
    func reveal(_ folder: URL) {
        guard albums.contains(where: { $0.id == folder }) else { return }
        if !visibleAlbums.contains(where: { $0.id == folder }) { showAll = true; searchText = "" }
        selection = folder
    }

    /// Folder of an album relative to the opened source, shown when the name alone is ambiguous.
    func relativePath(_ album: Album) -> String {
        guard let source else { return album.folder.lastPathComponent }
        let base = source.standardizedFileURL.path, path = album.folder.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : album.folder.lastPathComponent
    }

    // MARK: Sources

    func refreshVolumes() {
        refreshVolumes(currentVolumes())
    }

    /// The volumes listed become `now`: each medium that left its place (gone, or another one there)
    /// is counted, so that what was asked about it is no longer valid.
    private func refreshVolumes(_ now: [VolumeInfo]) {
        for old in volumes where !now.contains(where: { AppModel.place($0.url) == AppModel.place(old.url) && $0.identity == old.identity }) {
            departures[AppModel.place(old.url), default: 0] += 1
            revokeTickets(at: AppModel.place(old.url))
        }
        volumes = now
        dropWhatIsNoLongerThere()
    }

    /// The key of a mount point.
    private static func place(_ url: URL) -> String { url.standardizedFileURL.path }

    /// A medium left `place` (told by the system before the list is read again): what was asked or
    /// started on it is let go of now.
    private func departed(_ place: URL) {
        departures[AppModel.place(place), default: 0] += 1
        revokeTickets(at: AppModel.place(place))
        dropWhatIsNoLongerThere()
    }

    private func revokeTickets(at path: String) {
        for ticket in tickets.allObjects where ticket.path == path { ticket.revoke() }
    }

    /// A ticket for the drive holding `url`, as it is now: nil only when `url` is on no drive listed (a
    /// folder of the Mac). A drive listed that cannot say what it is, or that is no longer the one listed
    /// (another one in its place), is refused: nothing is begun on it unwatched.
    func driveTicket(for url: URL?) throws -> DriveTicket? {
        guard let stamp = driveStamp(for: url) else { return nil }
        return try ticket(for: stamp)
    }

    /// A ticket for the drive as stamped, if it is still that one now.
    func ticket(for stamp: DriveStamp) throws -> DriveTicket {
        guard let identity = stamp.identity, isCurrent(stamp) else { throw DriveChanged() }
        let ticket = DriveTicket(path: stamp.path, identity: identity)
        tickets.add(ticket)
        return ticket
    }

    /// Questions about a drive that is no longer there go away, and a job working on it stops.
    private func dropWhatIsNoLongerThere() {
        if let drive = confirmation?.drive, !isCurrent(drive) { confirmation = nil }
        if let drive = profileQuestion?.drive, !isCurrent(drive) { profileQuestion = nil }
        if progress?.place == .card, let ticket = jobTicket, !ticket.isValid { cancel() }
        closeSourceIfGone()
    }

    /// The drive the open folder was opened on is no longer the one (gone, or another medium at its
    /// place, even one the list never showed), or the folder is gone: what is shown of it goes, at once.
    /// Nothing asked from its albums can then reach the medium now at that place.
    private func closeSourceIfGone() {
        guard let source, !FileManager.default.fileExists(atPath: source.path) || sourceDrive.map({ !isCurrent($0) }) == true else { return }
        stopDrivePlayback()
        self.source = nil
        forgetSourceAlbums()
    }

    /// Counted up at each opening of a folder, and when what was shown of it is closed: an answer asked for
    /// the albums of one opening (a cover, a track list found online) is never given to those of another,
    /// even at the same place.
    private(set) var opening = 0

    /// Counted up each time albums leave the list on their own (`forget(branches:)`), with the count each left
    /// at: an answer asked for an album before it left is never given to one read later at the same place.
    private var leavings = 0
    private var leftAt: [URL: Int] = [:]

    /// When an answer about an album (a cover, tags found online) was asked.
    struct AnswerTicket { let opening: Int; let leavings: Int }
    var answerTicket: AnswerTicket { AnswerTicket(opening: opening, leavings: leavings) }

    /// True when an answer asked with `ticket` is still for the album shown at `folder`: same opening, and
    /// that album has not left the list since.
    func still(_ ticket: AnswerTicket, for folder: URL) -> Bool {
        ticket.opening == opening && (leftAt[folder.standardizedFileURL].map { $0 <= ticket.leavings } ?? true)
    }

    /// Lets go of all that belongs to the albums shown: what was typed, chosen or found for them, and the
    /// windows open on them. Another drive at the same place starts with nothing of it.
    private func forgetSourceAlbums() {
        opening += 1
        leftAt = [:]; readPins = [:]
        albums = []; thumbnails = [:]; chosenCovers = [:]; chosenTitles = [:]; tagProposals = [:]
        searchAlbum = nil; tagSearchAlbum = nil; selection = nil; draggingAlbums = []
    }

    /// A ticket for the drive the open folder was opened on, as it was then (never the medium now at
    /// that place): nil for a folder of the Mac. Refused when that drive is no longer the one.
    func sourceTicket() throws -> DriveTicket? {
        guard source != nil, let stamp = sourceDrive else { return nil }
        return try ticket(for: stamp)
    }

    /// The drive holding `url` now: one of the volumes listed, or, when the list does not show it (a disk
    /// image, a volume not listed yet, one whose details would not read), the volume that really holds
    /// it. Nil only for a folder of the Mac's own disk.
    func driveStamp(for url: URL?) -> DriveStamp? {
        guard let url else { return nil }
        let path = url.standardizedFileURL.path
        if let volume = volumes.first(where: { volume in
            let base = volume.url.standardizedFileURL.path
            return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }) {
            return DriveStamp(path: AppModel.place(volume.url), identity: volume.identity, departures: departures[AppModel.place(volume.url)] ?? 0)
        }
        guard let values = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeIsRootFileSystemKey]), let mount = values.volume else {
            // Nothing said of where it is: under /Volumes, a drive that cannot say what it is (refused).
            let parts = path.split(separator: "/")
            guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
            let place = "/Volumes/\(parts[1])"
            return DriveStamp(path: place, identity: nil, departures: departures[place] ?? 0)
        }
        if values.volumeIsRootFileSystem == true || mount.standardizedFileURL.path == "/" { return nil }
        let place = AppModel.place(mount)
        return DriveStamp(path: place, identity: AppModel.identity(of: mount), departures: departures[place] ?? 0)
    }

    /// The drive is still the one stamped: never left its place, and answers to the same identity now,
    /// read afresh (a card swapped between two looks is seen here); when the list shows it, the list
    /// says the same. A drive whose identity could not be read is never taken for the same.
    func isCurrent(_ drive: DriveStamp) -> Bool {
        guard let identity = drive.identity else { return false }
        let listed = volumes.first { AppModel.place($0.url) == drive.path }
        return (departures[drive.path] ?? 0) == drive.departures
            && (listed.map { $0.identity == identity } ?? true)
            && AppModel.identity(of: URL(fileURLWithPath: drive.path, isDirectory: true)) == identity
    }

    /// Confirming a dialog: its action runs only if the drive it is about is still the same.
    func confirm(_ asked: Confirmation, typed: String?) {
        confirmation = nil
        if let drive = asked.drive, !isCurrent(drive) {
            message = L("The drive was taken out in the meantime: nothing was done.")
            return
        }
        if let fieldAction = asked.fieldAction { fieldAction(typed ?? asked.field ?? "") } else { asked.action() }
    }

    /// A look at the volumes, later: when the media listed are no longer those there (gone, or another
    /// at the same place), everything that follows a change of volumes runs.
    private func recheckVolumes(after delay: TimeInterval, replacing previous: DispatchWorkItem?) -> DispatchWorkItem {
        previous?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = self.currentVolumes()
                guard now.map({ [$0.url.path, $0.identity ?? ""] }) != self.volumes.map({ [$0.url.path, $0.identity ?? ""] }) else {
                    // The list is the same, but a drive it never showed may have gone: told without its place,
                    // or not told at all. What is shown, asked or copied is looked at all the same.
                    self.dropWhatIsNoLongerThere()
                    self.stopConversionIfItsDriveWent()
                    return
                }
                self.volumesChanged(listed: now)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return item
    }

    /// The cards, sticks and external disks mounted now.
    private func currentVolumes() -> [VolumeInfo] {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["TUNEMENDER_TEST_STICK"] {
            let url = URL(fileURLWithPath: folder, isDirectory: true)
            return [VolumeInfo(url: url, name: url.lastPathComponent, kind: .stick, identity: Self.identity(of: url))]
        }
        #endif
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsLocalKey,
                                      .volumeLocalizedFormatDescriptionKey, .volumeTotalCapacityKey, .volumeUUIDStringKey, .volumeCreationDateKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let external = values.volumeIsRemovable == true || values.volumeIsEjectable == true || values.volumeIsInternal == false
            // Network shares are not cards.
            guard external, values.volumeIsLocal != false, url.path != "/" else { return nil }
            guard let kind = VolumeInfo.kind(of: url) else { return nil }
            let format = VolumeInfo.format(of: url, described: values.volumeLocalizedFormatDescription)
            return VolumeInfo(url: url, name: values.volumeName ?? url.lastPathComponent, format: format.name, blockSize: format.blockSize,
                              capacity: Int64(values.volumeTotalCapacity ?? 0), kind: kind, identity: AppModel.identity(of: url))
        }
    }

    /// Stops the music only when it is played from the drive: what comes from the collection is
    /// elsewhere, and ejecting, opening or fixing a drive does not touch it. A file opened from the
    /// Finder may sit on the drive being ejected: stopping too much is harmless.
    func stopDrivePlayback() {
        if player.libraryAlbumID == nil || player.playsFinderFiles { player.stop() }
    }

    /// A lot of files handed over by the Finder: those that can be played join the end of the queue and
    /// the first of them starts. Their tags are read behind the window, one file at a time.
    /// `startsPlaying` false: the files only join the end of the queue (the Classic playlist's Add).
    func receive(_ batch: OpenedBatch, startsPlaying: Bool = true, fromFinder: Bool = false) {
        // Classic keeps its existing warnings. The folder and limit notices stay on the reader.
        func warn(_ text: String) {
            if fromFinder { openNotice(text) }
            else { message = text }
        }

        func notice(_ text: String) {
            if fromFinder { openNotice(text) }
            else { toast(text, kind: .warning, keepsSolo: true) }
        }

        // A job that rewrites files blocks everything, the queue included.
        guard !(isBusy && progress?.keepsPlaying != true) else {
            warn(L("A job is running: open the files again once it is done."))
            return
        }
        let tracks = batch.tracks
        player.openFiles(tracks, startsPlaying: startsPlaying)
        if !tracks.isEmpty {
            Task.detached(priority: .utility) {
                for track in tracks where track.retro == nil && track.cue == nil {
                    if let enriched = await OpenedBatch.read(track) {
                        await MainActor.run { AppModel.current?.player.refresh(enriched) }
                    }
                }
            }
        }
        // One message only: what kept the files from playing, else what was left out.
        if tracks.isEmpty, let ext = batch.unplayed {
            warn(L("TuneMender does not play this format yet: %@", ext.uppercased()))
        } else if tracks.isEmpty, let name = batch.unreadablePlaylist {
            warn(L("This playlist could not be read: %@", name))
        } else if tracks.isEmpty, let name = batch.unreadableCue {
            warn(L("This CUE sheet could not be read: %@", name))
        } else if batch.missing > 0 {
            warn(L("Not found and left out: %@", counted(batch.missing, "track", "tracks")))
        } else if batch.tracksTruncated {
            notice(L("Only the first %@ tracks were added.", 5_000.formatted()))
        } else if batch.walkTruncated {
            notice(L("This folder is too large: only part of it was read."))
        } else if let name = batch.playlistTruncated {
            notice(L("This playlist was only read in part: %@", name))
        } else if let name = batch.emptyFolder {
            notice(L("Nothing to play in this folder: %@", name))
        } else if let first = batch.leftOut.first {
            if !tracks.isEmpty || batch.includesImports {
                notice(L("Left out: %@", counted(batch.leftOut.count, "file", "files")))
            } else {
                notice(batch.leftOut.count == 1 ? L("TuneMender cannot open “%@”.", first.lastPathComponent)
                                                 : L("TuneMender cannot open these files."))
            }
        }
    }

    private func volumesChanged(listed: [VolumeInfo]? = nil) {
        let known = Set(volumes.map { "\($0.url.path)\u{1}\($0.identity ?? "")" })
        refreshVolumes(listed ?? currentVolumes())
        // Once more a moment later: a card torn out can still be listed while its volume dies.
        lateRecheck = recheckVolumes(after: 1.5, replacing: lateRecheck)
        // A drive that went away takes with it what was being asked about it.
        if let asked = ejecting, !volumes.contains(where: { $0.url.standardizedFileURL.path == asked.url.standardizedFileURL.path }) { revokeEject() }
        library.volumesChanged()
        let inserted = volumes.filter { !known.contains("\($0.url.path)\u{1}\($0.identity ?? "")") }
        if launch == .normal, source == nil, !isBusy, !transfer.isActive, inserted.count == 1, inserted[0].opensByItself, library.location(overlapping: inserted[0].url) == nil {
            open(volume: inserted[0]); return
        }
        // A drive of the album being copied went away: the conversion at hand is killed, the copy reports the
        // loss, and the queue goes on with what the other drives can still take.
        stopConversionIfItsDriveWent()
        // Gone, or another medium now at the same place: what is shown is no longer there.
        closeSourceIfGone()
    }

    /// A drive of the album being copied went away: the conversion at hand is killed.
    private func stopConversionIfItsDriveWent() {
        if let route = transfer.currentRoute, !route.destinationStillThere || !route.originStillThere {
            Converter.terminateAll()
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("Open")
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// True when the folder was opened (its albums are being read).
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard !isBusy else { return false }
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else {
            message = L("Cannot read “%@”. If macOS denied access, allow TuneMender in System Settings › Privacy & Security › Files and Folders, or use “Open Folder…”.", "\(url.lastPathComponent)")
            return false
        }
        // A drive is fixed, cleaned and converted in place: never a folder of the collection.
        guard !transfer.isActive else { message = driveLockedMessage; return false }
        if let place = library.location(overlapping: url) {
            message = L("“%1$@” belongs to your collection (location “%2$@”): it cannot be opened as a drive, where files are fixed, converted and cleaned in place.", url.lastPathComponent, place.label)
            return false
        }
        stopDrivePlayback()
        library.activeID = nil
        // A question about the drive as it was (even the same one, opened again) is not answered after this.
        // One whose dismissal is a choice of its own (eject without deleting) is left to the user.
        if let asked = confirmation, asked.drive != nil, asked.cancelAction == nil { confirmation = nil }
        source = url
        // Opened again, even at the same place: the drive it is on is taken as it is now.
        sourceDrive = driveStamp(for: url)
        forgetSourceAlbums()
        // A drive gets back the profile it was last given. The first time it is opened, it is asked once;
        // until it is answered, the drive is copied as it is.
        profileQuestion = nil
        if let known = chosenProfile(for: url) {
            activeProfileID = known.id
        } else {
            activeProfileID = Profile.plainCopy.id
            profileQuestion = ProfileQuestion(folder: url, drive: driveStamp(for: url))
        }
        rescan()
        return true
    }

    // MARK: Background work

    /// Runs `work` off the main thread with progress and cancellation, then `completion` on the main actor.
    func run<T: Sendable>(_ title: String,
                                  keepsPlaying: Bool = false,
                                  place: Progress.Place = .card,
                                  touching: ((URL) -> Bool)? = nil,
                                  work: @escaping @Sendable (_ progress: @escaping @Sendable (Int, Int) -> Void, _ flag: CancelFlag) -> T,
                                  completion: @escaping @MainActor (T) -> Void) {
        // One job at a time: a second one would take over the progress and the cancel button of the first.
        guard progress == nil else { message = L("A job is already running: wait for it to finish."); return }
        // Albums are being sent to the drive: nothing else touches it.
        if place == .card, transfer.isActive { message = driveLockedMessage; return }
        // A job on the drive stops as soon as that drive is no longer the one it began on: taken out, or
        // another one mounted in its place. Looked at by the job itself between its steps, right before
        // each write, and here when the system tells. A drive that is already not the one listed, or
        // cannot say what it is, is not begun on.
        let ticket: DriveTicket?
        do { ticket = place == .card ? try sourceTicket() : nil } catch {
            message = error.localizedDescription; return
        }
        // Anything that may rewrite or remove files needs the player to let go of them first.
        // Music played from the collection goes on while a job runs on the drive, and when the job
        // says which files it touches, so does any album it leaves alone.
        if let touching { player.stop(ifQueued: touching) }
        else if !keepsPlaying { if place == .collection { player.stop() } else { stopDrivePlayback() } }
        let flag = CancelFlag()
        // Quitting was asked for: what a finished job starts next does nothing.
        if quitsWhenIdle { flag.cancel() }
        jobTicket = ticket
        if let ticket { flag.follows(ticket) }
        cancelFlag = flag
        progress = Progress(title: title, keepsPlaying: keepsPlaying)
        progress?.place = place
        let model = self
        Task.detached(priority: .userInitiated) {
            let result = work({ done, total in
                Task { @MainActor in
                    guard model.progress != nil else { return }
                    if done >= 1, model.progress?.firstDone == nil { model.progress?.firstDone = Date() }
                    model.progress?.done = done
                    model.progress?.total = total
                }
            }, flag)
            await MainActor.run {
                model.progress = nil
                model.jobTicket = nil
                // The drive left during the job: its report is given, what it read is not shown.
                model.completingWithoutItsDrive = ticket.map { !$0.isValid } ?? false
                defer { model.completingWithoutItsDrive = false }
                completion(result)
                // The file at hand is finished: now the app may go.
                model.replyIfIdle()
            }
        }
    }

    /// Only a job on the drive converts: a job on the collection must not kill the conversion of an album being sent.
    func cancel() {
        cancelFlag.cancel()
        if progress?.place == .card, !transfer.isActive { Converter.terminateAll() }
    }

    /// Set when the user quits during a job: the job is cancelled and the app leaves once the file
    /// being written is finished, never in the middle of it.
    var quitsWhenIdle = false

    /// One step of a job on the card: the file handled, and what is done to it.
    struct Step: Sendable {
        var folder: URL
        var file: String
        var stage: String
        var conversion = ""
    }

    /// A progress callback that also shows, in the panel, the album and file of the step about to run.
    nonisolated func following(_ steps: [Step], _ progress: @escaping @Sendable (Int, Int) -> Void) -> @Sendable (Int, Int) -> Void {
        let model = self
        let report: @Sendable (Int, Int) -> Void = { done, total in
            progress(done, total)
            guard steps.indices.contains(done) else { return }
            let step = steps[done]
            Task { @MainActor in
                let album = model.albums.first { $0.folder == step.folder }
                model.progress?.albumTitle = album?.displayName ?? step.folder.lastPathComponent
                model.progress?.albumArtist = album?.displayArtist ?? ""
                model.progress?.coverImage = model.thumbnails[step.folder]
                model.progress?.stage = step.stage
                model.progress?.conversion = step.conversion
                model.progress?.detail = step.file
            }
        }
        report(0, steps.count)
        return report
    }

    nonisolated static func thumbnail(for album: Album) -> CGImage? {
        album.mainPictureData.flatMap { Thumbnails.make($0, maxSide: 600) }
    }

    func rescan(select: (([Album]) -> URL?)? = nil) {
        guard let source else { return }
        // `stopped`: the folders read, when the scan was stopped before the end (nil when it read them all).
        run(L("Scanning…"), keepsPlaying: true, work: { progress, flag -> ([Album], [URL: CGImage], [URL: String], Set<URL>?) in
            // Folder by folder: the album just read is shown with its cover and its full path, all three together.
            let folders = Scanner.albumFolders(under: source)
            var albums: [Album] = []
            var thumbnails: [URL: CGImage] = [:]
            var pins: [URL: String] = [:]
            var read = Set<URL>()
            for (index, folder) in folders.enumerated() {
                guard !flag.isCancelled else { break }
                read.insert(folder.standardizedFileURL)
                let pin = DriveFolders.pin(folder)
                let album = Scanner.scanAlbum(folder)
                let thumbnail = album.flatMap { AppModel.thumbnail(for: $0) }
                if let album {
                    thumbnails[album.folder] = thumbnail
                    albums.append(album)
                    if let pin { pins[album.folder.standardizedFileURL] = pin }
                }
                let title = album?.displayName ?? folder.lastPathComponent, artist = album?.displayArtist ?? ""
                Task { @MainActor in
                    guard self.progress != nil else { return }
                    self.progress?.albumTitle = title
                    self.progress?.albumArtist = artist
                    self.progress?.coverImage = thumbnail
                    self.progress?.stage = folder.path
                }
                progress(index + 1, folders.count)
            }
            return (albums, thumbnails, pins, read.count < folders.count ? read : nil)
        }, completion: { [weak self] albums, thumbnails, pins, stopped in
            // The drive pulled out, or another one opened (even at the same place), during the scan: its
            // albums are nobody's.
            guard let self, self.source == source, !self.completingWithoutItsDrive else { return }
            // Each album shown read again from another folder, or gone: what was chosen for it is let go; one
            // read again from the very folder keeps it. Stopped before the end: only the folders read are
            // looked at, the albums of the others stay as they were shown, with all that is theirs.
            let looked = { (album: Album) in stopped?.contains(album.folder.standardizedFileURL) ?? true }
            let now = Dictionary(self.albums.filter(looked).map { album -> (URL, String?) in
                let key = album.folder.standardizedFileURL
                return (key, pins[key])
            }, uniquingKeysWith: { first, _ in first })
            self.letGo(self.notTheSame(now))
            if stopped != nil {
                // In their places: the albums of the folders not read as they were, those read again where they
                // were (or gone), the new ones after.
                var fresh = albums
                let list = self.albums.compactMap { album -> Album? in
                    guard looked(album) else { return album }
                    self.thumbnails[album.folder] = nil
                    self.readPins[album.folder.standardizedFileURL] = nil
                    guard let position = fresh.firstIndex(where: { $0.folder.standardizedFileURL == album.folder.standardizedFileURL }) else { return nil }
                    return fresh.remove(at: position)
                } + fresh
                for album in albums {
                    self.thumbnails[album.folder] = thumbnails[album.folder]
                    self.readPins[album.folder.standardizedFileURL] = pins[album.folder.standardizedFileURL]
                }
                self.albums = SameTitle.marked(list)
            } else {
                self.albums = SameTitle.marked(albums)
                self.thumbnails = thumbnails
                self.readPins = pins
            }
            let albums = self.albums
            if let wanted = select?(albums) { self.selection = wanted }
            self.afterFirstScan?()
            self.afterFirstScan = nil
            // No album open means the library is shown.
            if !albums.contains(where: { $0.id == self.selection }) { self.selection = nil }
        })
    }

    /// Reads the open drive again: what was changed from the Finder shows. The album shown stays shown.
    func refreshDrive() {
        guard source != nil, !isBusy else { return }
        guard !transfer.isActive else { message = driveLockedMessage; return }
        let shown = selection
        rescan(select: { albums in albums.contains { $0.id == shown } ? shown : nil })
    }

    /// Re-reads the given album folders after a write.
    func refresh(_ folders: [URL]) {
        // Within the open drive: a folder reached through a link put in the way is not read, its albums leave.
        let read = AppModel.read(folders, within: source)
        install(read.albums)
        forget(branches: read.refused)
    }

    /// What album folders hold now, with their miniature. Reads the drive: called off the main thread
    /// at the end of a job, so that the window does not wait for the card.
    /// An album folder as read: what it holds, its miniature, and what the folder was (`DriveFolders.pin`,
    /// taken before it was read; nil when it could not be told apart).
    typealias FolderRead = (URL, Album?, CGImage?, String?)

    nonisolated static func read(_ folders: [URL]) -> [FolderRead] {
        folders.map { folder in
            let pin = DriveFolders.pin(folder)
            let album = Scanner.scanAlbum(folder)
            return (folder, album, album.flatMap { thumbnail(for: $0) }, pin)
        }
    }

    /// The same, for folders written into on the drive at `root`: a folder reached through a link put in the
    /// way is not read; the branch of the top it lies in is given back as refused.
    nonisolated static func read(_ folders: [URL], within root: URL?) -> (albums: [FolderRead], refused: [URL]) {
        guard let root else { return (read(folders), []) }
        var plain: [URL] = [], refused: Set<URL> = []
        for folder in folders {
            if Importer.linkInPath(from: root, to: folder) { refused.insert(Importer.topFolder(of: folder, root: root) ?? folder) }
            else { plain.append(folder) }
        }
        return (read(plain), refused.sorted { $0.path < $1.path })
    }

    /// What each album folder shown was when it was read (`DriveFolders.pin`), by folder: an album read again
    /// in the very folder it was read from keeps what was chosen for it; one whose folder is another since
    /// (or could not be told apart) does not.
    private var readPins: [URL: String] = [:]

    /// Albums shown whose folder is another since they were read, or gone: what was chosen, proposed or asked
    /// for them is let go (an answer still on its way is too), the album itself stays where it is listed.
    private func letGo(_ folders: Set<URL>) {
        guard !folders.isEmpty else { return }
        leavings += 1
        for folder in folders { leftAt[folder] = leavings }
        let theirs = { (url: URL) in folders.contains(url.standardizedFileURL) }
        if chosenCovers.keys.contains(where: theirs) { chosenCovers = chosenCovers.filter { !theirs($0.key) } }
        if chosenTitles.keys.contains(where: theirs) { chosenTitles = chosenTitles.filter { !theirs($0.key) } }
        if tagProposals.keys.contains(where: theirs) { tagProposals = tagProposals.filter { !theirs($0.key) } }
        if let searched = searchAlbum, theirs(searched.folder) { searchAlbum = nil }
        if let searched = tagSearchAlbum, theirs(searched.folder) { tagSearchAlbum = nil }
    }

    /// The album folders shown that `pins` (as just read) no longer gives as the folders they were read from:
    /// another folder in their place, one gone, or one that could not be told apart then or now.
    private func notTheSame(_ pins: [URL: String?]) -> Set<URL> {
        let shown = Set(albums.map { $0.folder.standardizedFileURL })
        return Set(pins.compactMap { folder, pin in
            guard shown.contains(folder) else { return nil }
            guard let pin, let known = readPins[folder], known == pin else { return folder }
            return nil
        })
    }

    /// The album folders among `read` that are still the very folders their albums shown were read from.
    func readFromTheSameFolders(_ read: [FolderRead]) -> Set<URL> {
        Set(read.compactMap { folder, album, _, pin in
            let key = folder.standardizedFileURL
            guard album != nil, let pin, readPins[key] == pin, albums.contains(where: { $0.folder.standardizedFileURL == key }) else { return nil }
            return key
        })
    }

    /// Albums whose folder lies in a branch now reached through a link: they leave the list, with their
    /// miniature and the selection; nothing more is done to them until the drive is read again.
    /// `sparing`: album folders read again just as they were shown, kept with all that is theirs.
    func forget(branches: [URL], sparing: Set<URL> = []) {
        guard !branches.isEmpty else { return }
        let paths = branches.map { $0.standardizedFileURL.path }
        let under = { (url: URL) -> Bool in
            let path = url.standardizedFileURL.path
            return !sparing.contains(url.standardizedFileURL) && paths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        let gone = albums.filter { under($0.folder) }
        guard !gone.isEmpty else { return }
        // With all that was chosen, proposed or asked for them: an album read later at the same place starts
        // with nothing of theirs.
        letGo(Set(gone.map { $0.folder.standardizedFileURL }))
        for album in gone {
            readPins[album.folder.standardizedFileURL] = nil
            thumbnails[album.folder] = nil
        }
        if let selection, gone.contains(where: { $0.id == selection }) { self.selection = nil }
        draggingAlbums.removeAll(where: under)
        albums.removeAll { under($0.folder) }
    }

    /// Puts what `read` found in the list of the drive.
    func install(_ read: [FolderRead]) {
        // Read by a job whose drive left, or for a drive no longer open: nothing of it is shown.
        guard !completingWithoutItsDrive, source != nil, sourceDrive.map({ isCurrent($0) }) ?? true else { return }
        // Read from another folder than the one shown (or gone): nothing of the album shown goes to it.
        letGo(notTheSame(Dictionary(read.map { folder, album, _, pin in (folder.standardizedFileURL, album == nil ? nil : pin) },
                                    uniquingKeysWith: { first, _ in first })))
        var list = albums
        for (folder, album, thumbnail, pin) in read {
            let index = list.firstIndex { $0.folder == folder }
            readPins[folder.standardizedFileURL] = album == nil ? nil : pin
            if let album {
                if let index { list[index] = album } else { list.append(album) }
                thumbnails[folder] = thumbnail
            } else if let index {
                list.remove(at: index)
                thumbnails[folder] = nil
            }
        }
        albums = SameTitle.marked(list)
    }

    /// The sheet shown after a write: what was done, then only what went wrong.
    /// An album of the card, for a dialog.
    func subject(_ album: Album) -> DialogSubject {
        let bytes = album.tracks.reduce(Int64(0)) { $0 + $1.fileSize }
        let formats = Set(album.tracks.map { $0.url.pathExtension.uppercased() }).sorted().joined(separator: " + ")
        return DialogSubject(id: album.folder.path, title: album.displayName, subtitle: album.displayArtist,
                             facts: [counted(album.tracks.count, "track", "tracks"), formats, AppModel.size(bytes)].filter { !$0.isEmpty }.joined(separator: " · "),
                             image: thumbnails[album.folder])
    }

    /// An album of the collection, for a dialog.
    func subject(_ album: LibraryAlbum) -> DialogSubject {
        DialogSubject(id: album.id, title: album.title, subtitle: [album.artist, album.year].filter { !$0.isEmpty }.joined(separator: " · "),
                      facts: ConfirmationView.facts(album), image: library.image(album.coverHash))
    }

    func reportSheet(_ title: String, _ report: FixReport, subjects: [DialogSubject] = []) -> ReportSheet {
        // Only what happened: "17 fichiers convertis en MP3", not "0 fichier écrit, 17 convertis".
        var parts: [String] = []
        if !report.written.isEmpty || report.converted.isEmpty { parts.append(counted(report.written.count, "file written", "files written")) }
        if !report.converted.isEmpty {
            parts.append(parts.isEmpty ? counted(report.converted.count, "file converted to MP3", "files converted to MP3")
                                       : counted(report.converted.count, "converted to MP3", "converted to MP3"))
        }
        let message = parts.joined(separator: ", ") + "."
        var lines: [String] = []
        if report.cancelled { lines.append(L("Operation cancelled before the end.")) }
        if report.volumeLost { lines.append(L("The volume disappeared during the operation.")) }
        lines += report.failures.map { ReportMark.failed + L("%1$@: %2$@", "\($0.url.lastPathComponent)", "\($0.reason)") }
        lines += report.skipped.map { ReportMark.skipped + L("%1$@: %2$@", "\($0.url.lastPathComponent)", "\($0.reason)") }
        let clean = report.failures.isEmpty && !report.cancelled && !report.volumeLost
        return ReportSheet(title: clean ? title : L("%@ with errors", "\(title)"), message: message, lines: lines,
                           kind: clean ? .success : .warning, backup: report.backupDirectory, subjects: subjects)
    }

    // MARK: Covers

    func chooseCover(for album: Album) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .image]
        panel.prompt = L("Choose")
        // Chosen for the albums of this opening: another drive opened meanwhile does not get it.
        let asked = answerTicket
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            setChosenCover(data, for: album, asked: asked)
        }
    }

    /// `asked`: when the picture was looked for or dropped, when it comes later (a search, a picture taken
    /// from a web page); one meant for the albums of another opening, or for an album that left the list
    /// since, is let go.
    func setChosenCover(_ data: Data, for album: Album, asked: AnswerTicket? = nil) {
        guard asked.map({ still($0, for: album.folder) }) ?? true else { return }
        guard Thumbnails.make(data, maxSide: 64) != nil else { message = L("This image cannot be read."); return }
        chosenCovers[album.folder] = data
    }

    private func nothingToFix(_ albums: [Album]) -> String {
        var text = L("Nothing to fix automatically.")
        if albums.contains(where: { $0.has(.missingTags) }) {
            text += L(" Fill in missing titles or artists in the album's table, then “Save”.")
        }
        return text
    }

    func fix(_ album: Album) { confirmFix([album], title: L("Fix “%@”", "\(album.displayName)")) }

    func fixAll() {
        let wanted = albums.filter {
            $0.severity >= .warning || chosenCovers[$0.folder] != nil || (activeProfile.normalizeAllCovers && $0.has(.coverNotCanonical))
        }
        confirmFix(wanted, title: L("Fix all"))
    }

    private func confirmFix(_ candidates: [Album], title: String) {
        var plans: [CoverPlan] = []
        var lines: [String] = []
        var manual: [String] = []
        var deletesOriginals = false
        for album in candidates {
            do {
                let plan = try Fixer.plan(for: album, chosen: chosenCovers[album.folder], name: distinctTitle(for: album))
                if plan.needsManualCover { manual.append(album.displayName) }
                guard !plan.isEmpty else { continue }
                var parts: [String] = []
                if !plan.tracksToWrite.isEmpty, let info = plan.targetInfo {
                    parts.append(L("cover %1$@×%2$@ on ", "\(info.width)", "\(info.height)") + counted(plan.tracksToWrite.count, "file", "files"))
                }
                if !plan.tracksToConvert.isEmpty {
                    if converter == nil {
                        parts.append(counted(plan.tracksToConvert.count, "track left as is", "tracks left as is") + " : \(Converter.installHint)")
                    } else {
                        parts.append(counted(plan.tracksToConvert.count, "track converted to MP3", "tracks converted to MP3"))
                        deletesOriginals = true
                    }
                }
                if !plan.tracksToName.isEmpty {
                    parts.append(L("album renamed “%@” on ", plan.albumName) + counted(plan.tracksToName.count, "file", "files"))
                }
                if !plan.renumbering.isEmpty {
                    parts.append(L("numbering corrected on ") + counted(plan.renumbering.count, "file", "files"))
                }
                // Why: what the check found on this album, in its own words.
                let reasons = album.diagnostics.filter { $0.code != .missingTags && $0.code != .albumTagInconsistent && $0.code != .unsupportedFiles }.map(\.message)
                lines.append("\(album.displayName) — \(parts.joined(separator: ", "))" + (reasons.isEmpty ? "" : "\n" + reasons.joined(separator: " · ")))
                plans.append(plan)
            } catch {
                lines.append(ReportMark.failed + L("%1$@: %2$@", "\(album.displayName)", "\(error.localizedDescription)"))
            }
        }
        lines += manual.map { ReportMark.manual + L("%@ — to complete by hand (no cover available)", "\($0)") }
        guard !plans.isEmpty else {
            report = ReportSheet(title: title, message: lines.isEmpty ? nothingToFix(candidates) : L("Nothing could be fixed automatically."), lines: lines)
            return
        }
        let files = plans.reduce(0) { $0 + $1.changedFiles }
        confirmation = Confirmation(
            title: title, summary: counted(plans.count, "album", "albums") + ", " + counted(files, "file changed", "files changed") + L(" on the drive."), lines: lines,
            warning: deletesOriginals ? L("The original files will be deleted from the drive after conversion. They are not backed up.") : nil,
            confirmLabel: L("Fix"), subjects: plans.map { subject($0.album) }, symbol: "wand.and.stars", drive: sourceDrive) { [weak self] in self?.apply(plans) }
    }

    private func apply(_ plans: [CoverPlan]) {
        let converter = converter
        // Same order as the fixer: per album, the covers to write, then the files to convert.
        let steps = plans.flatMap { plan in
            plan.tracksToWrite.map { Step(folder: plan.album.folder, file: $0.url.lastPathComponent, stage: L("Cover normalized and embedded")) }
                + plan.tracksToConvert.map { Step(folder: plan.album.folder, file: $0.url.lastPathComponent, stage: L("Cover and tags carried over"),
                                                  conversion: AppModel.conversionLabel($0.url)) }
                + plan.tracksToName.map { Step(folder: plan.album.folder, file: $0.url.lastPathComponent, stage: L("Album name written")) }
                + plan.renumbering.map { Step(folder: plan.album.folder, file: $0.name, stage: L("Numbering corrected")) }
        }
        let root = source
        run(L("Fixing…"), touching: Player.inside(plans.map(\.album.folder)), work: { [self] progress, flag in
            let result = Fixer.apply(plans, converter: converter, progress: following(steps, progress), shouldContinue: { !flag.isCancelled },
                                     driveThere: { flag.driveHere }, root: root)
            return (result, AppModel.read(plans.map(\.album.folder), within: root))
        }, completion: { [weak self] result, read in
            guard let self else { return }
            // The collection still knows the albums written under another name.
            var renamed = AppModel.renamedTitles
            for plan in plans where !plan.tracksToName.isEmpty && !result.cancelled {
                let artist = plan.album.displayArtist
                renamed[LibraryGrouper.matchKey(title: plan.albumName, artist: artist)] = renamed[LibraryGrouper.matchKey(title: plan.album.displayName, artist: artist)] ?? plan.album.displayName
            }
            UserDefaults.standard.set(renamed, forKey: "renamedTitles")
            for plan in plans { self.chosenCovers[plan.album.folder] = nil; self.chosenTitles[plan.album.folder] = nil }
            self.install(read.albums)
            self.forget(branches: read.refused)
            // After the refresh: the covers shown are the corrected ones.
            let folders = Set(plans.map(\.album.folder))
            self.report = self.reportSheet(L("Fix finished"), result, subjects: self.albums.filter { folders.contains($0.folder) }.map { self.subject($0) })
        })
    }

    // MARK: Tags

    func saveTags(_ edit: AlbumEdit, for album: Album) {
        let count = TagEditor.affectedTracks(in: album, edit: edit).count
        guard count > 0 else { message = L("No changes to save."); return }
        confirmation = Confirmation(title: L("Save tags"), summary: counted(count, "file changed", "files changed") + L(" in “%@”.", "\(album.displayName)"),
                                    lines: [], warning: nil, confirmLabel: L("Save"), subjects: [subject(album)], symbol: "tag.fill", drive: sourceDrive) { [weak self] in
            let root = self?.source
            self?.run(L("Saving…"), work: { _, flag in
                TagEditor.apply(edit, to: album, root: root, shouldContinue: { !flag.isCancelled }, driveThere: { flag.driveHere })
            }, completion: { result in
                guard let self else { return }
                self.refresh([album.folder])
                if !result.failures.isEmpty || result.cancelled || result.volumeLost {
                    self.report = self.reportSheet(L("Save finished"), result, subjects: [self.subject(album)])
                } else {
                    self.toast(L("Tags saved"), album.displayName)
                }
            })
        }
    }

    // MARK: Import

    /// Asks for folders or files to add to the card.
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.message = L("Choose the music folders or files to add to the drive.")
        panel.prompt = L("Add")
        if panel.runModal() == .OK, !panel.urls.isEmpty { importFiles(panel.urls) }
    }

    func importFiles(_ urls: [URL]) {
        guard let source else { message = L("Open a drive or a folder first."); return }
        guard !isBusy else { return }
        let converter = converter
        // Stamped before the drive is read: a card swapped while the plan is made is caught.
        let drive = sourceDrive
        run(L("Preparing the import…"), keepsPlaying: true, work: { _, _ in
            Importer.plan(inputs: urls, root: source, converterAvailable: converter != nil)
        }, completion: { [weak self] plan in
            guard let self else { return }
            // The drive went while the import was prepared: nothing is asked about it.
            if let drive, !self.isCurrent(drive) { return }
            var lines = Dictionary(grouping: plan.items, by: \.destinationFolder).sorted { $0.key.path < $1.key.path }.map { folder, items in
                "\(folder.lastPathComponent) — \(counted(items.count, "file", "files"))\(FileManager.default.fileExists(atPath: folder.path) ? "" : L(" (new folder)"))"
            }
            if !plan.conflicts.isEmpty { lines.append(counted(plan.conflicts.count, "file already there, skipped", "files already there, skipped")) }
            if plan.ignoredCount > 0 { lines.append(counted(plan.ignoredCount, "file ignored", "files ignored")) }
            if !plan.unconvertible.isEmpty { lines.append(counted(plan.unconvertible.count, "file to convert refused", "files to convert refused") + ". \(Converter.installHint)") }
            let size = ByteCountFormatter.string(fromByteCount: plan.totalBytes, countStyle: .file)
            guard !plan.items.isEmpty else {
                self.report = ReportSheet(title: L("Import"), message: lines.isEmpty ? L("No audio files to import.") : nil, lines: lines)
                return
            }
            guard plan.hasEnoughSpace else {
                let free = ByteCountFormatter.string(fromByteCount: plan.freeBytes, countStyle: .file)
                self.report = ReportSheet(title: L("Import failed"), message: L("%1$@ needed, %2$@ left on the destination.", "\(size)", "\(free)"), lines: [], kind: .warning)
                return
            }
            self.confirmation = Confirmation(
                title: L("Import"), summary: counted(plan.items.count, "file", "files") + (plan.conversionCount > 0 ? L(", including ") + counted(plan.conversionCount, "converted to MP3", "converted to MP3") : "") + " · \(size).",
                lines: lines, warning: nil, confirmLabel: L("Import"), symbol: "square.and.arrow.down.fill", drive: drive) { [weak self] in self?.runImport(plan) }
        })
    }

    private func runImport(_ plan: ImportPlan) {
        let converter = converter
        // The importer goes folder by folder.
        let steps = Dictionary(grouping: plan.items, by: \.destinationFolder).sorted { $0.key.path < $1.key.path }.flatMap(\.value).map { item in
            Step(folder: item.destinationFolder, file: item.destinationName, stage: item.needsConversion ? L("Tags and cover carried over") : L("Copy and cover"),
                 conversion: item.needsConversion ? AppModel.conversionLabel(item.source) : "")
        }
        let folders = Set(plan.items.map(\.destinationFolder))
        run(L("Importing…"), keepsPlaying: true, work: { [self] progress, flag in
            // The folders found when the import was planned are still those, the new ones are made now: what
            // came meanwhile in their place gets nothing.
            var result = FixReport()
            switch Importer.readyTops(plan, driveThere: { flag.driveHere }, shouldContinue: { !flag.isCancelled }) {
            case .ready(let anchors, let made):
                result = Importer.run(plan, converter: converter, progress: following(steps, progress), shouldContinue: { !flag.isCancelled },
                                      driveThere: { flag.driveHere }, anchors: anchors, rootPin: plan.rootPin)
                // A folder made for the import and left empty (stopped, or nothing could go in) is taken away:
                // on that drive, and while it is the folder made.
                if flag.driveHere, DriveFolders.pin(plan.root) == plan.rootPin { Importer.takeAwayEmpty(made) }
            case .changed:
                result.failures.append((plan.root, L("Cannot write")))
                result.folderChanged = true
            case .gone: result.volumeLost = true
            case .stopped: result.cancelled = true
            }
            // Only folders reached without a link: what a link leads to is never taken for the drive's.
            return (result, AppModel.read(folders.sorted { $0.path < $1.path }, within: plan.root))
        }, completion: { [weak self] result, read in
            guard let self else { return }
            self.install(read.albums)
            self.forget(branches: read.refused)
            let imported = self.albums.filter { folders.contains($0.folder) }
            self.selection = (imported.first { $0.has(.coverMissing) } ?? imported.first)?.id ?? self.selection
            self.report = self.reportSheet(L("Import finished"), result, subjects: imported.map { self.subject($0) })
        })
    }

    // MARK: Freeing space

    /// What happens to a file that changes: "Conversion FLAC → MP3", or an MP3 encoded again to weigh less.
    nonisolated static func conversionLabel(_ file: URL) -> String {
        let kind = file.pathExtension.uppercased()
        return kind == "MP3" ? L("MP3 made lighter") : L("Conversion %@ → MP3", kind)
    }

    nonisolated static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    /// Asks for confirmation, then converts the given tracks to lighter MP3 files.
    func compress(_ items: [Compressor.Item], quality: Compressor.Quality) {
        guard let converter else { message = Converter.installHint; return }
        guard !items.isEmpty else { return }
        let before = items.reduce(Int64(0)) { $0 + $1.track.fileSize }
        let after = items.reduce(Int64(0)) { $0 + $1.estimatedSize }
        let folders = Dictionary(grouping: items, by: \.albumFolder)
        let lines = albums.filter { folders[$0.folder] != nil }.map { album -> String in
            let list = folders[album.folder] ?? []
            let gain = list.reduce(Int64(0)) { $0 + $1.track.fileSize - $1.estimatedSize }
            return L("%1$@ — %2$@, about %3$@ saved", "\(album.displayName)", "\(counted(list.count, "file", "files"))", "\(AppModel.size(gain))")
        }
        showCompress = false
        confirmation = Confirmation(
            title: L("Free up space"),
            summary: counted(items.count, "file will be converted", "files will be converted") + L(" to MP3: %1$@ → about %2$@.", "\(AppModel.size(before))", "\(AppModel.size(after))"),
            lines: lines,
            warning: L("The original files are deleted from the drive after conversion and are not backed up. This cannot be undone."),
            confirmLabel: items.allSatisfy({ $0.track.url.pathExtension.lowercased() == "mp3" }) ? L("Make lighter") : L("Convert"), subjects: albums.filter { folders[$0.folder] != nil }.map { subject($0) }, symbol: "exclamationmark.triangle.fill", destructive: true, drive: sourceDrive) { [weak self] in
            guard let self else { return }
            let steps = items.map { item in
                Step(folder: item.albumFolder, file: item.track.url.lastPathComponent,
                     stage: L("%1$@ → about %2$@", "\(AppModel.size(item.track.fileSize))", "\(AppModel.size(item.estimatedSize))"),
                     conversion: AppModel.conversionLabel(item.track.url))
            }
            let root = self.source
            self.run(L("Freeing up space…"), touching: Player.inside(items.map(\.albumFolder)), work: { progress, flag in
                let result = Compressor.run(items, converter: converter, quality: quality, progress: self.following(steps, progress), shouldContinue: { !flag.isCancelled },
                                            driveThere: { flag.driveHere }, root: root)
                let folders = Array(Set(items.map(\.albumFolder)))
                return (result, AppModel.read(folders, within: root))
            }, completion: { result, read in
                self.install(read.albums)
                self.forget(branches: read.refused)
                let touched = Set(items.map(\.albumFolder))
                var sheet = self.reportSheet(L("Conversion finished"), result.report, subjects: self.albums.filter { touched.contains($0.folder) }.map { self.subject($0) })
                sheet.message = counted(result.report.converted.count, "file converted", "files converted")
                    + L(", %@ freed on the drive.", "\(AppModel.size(result.bytesFreed))")
                self.report = sheet
            })
        }
    }

    // MARK: Deleting

    func delete(_ album: Album) {
        guard let source, !isBusy else { return }
        guard !transfer.isActive else { message = driveLockedMessage; return }
        let bytes = album.tracks.reduce(Int64(0)) { $0 + $1.fileSize }
        confirmation = Confirmation(
            title: L("Delete “%@”", "\(album.displayName)"),
            summary: L("%1$@ will be freed · folder “%2$@”.", "\(AppModel.size(bytes))", "\(relativePath(album))"),
            lines: [],
            warning: L("The album is erased from the drive, along with the other files in its folder. This cannot be undone."),
            confirmLabel: L("Delete"), subjects: [subject(album)], destructive: true, drive: sourceDrive) { [weak self] in
            guard let self, !self.transfer.isActive, !self.isBusy else { return }
            // Another album being played is not in the way.
            self.player.stop(ifQueued: Player.inside([album.folder]))
            do {
                // Anchored to the drive it was asked about: every file is reached from a folder opened on it.
                let (pinned, ticket) = try self.pinSource()
                let freed = try Remover.delete(album, root: source, pinned: pinned, goOn: { ticket?.isValid ?? true })
                self.chosenCovers[album.folder] = nil
                self.refresh([album.folder])
                if self.selection == album.id { self.selection = nil }
                self.toast(L("“%@” deleted", "\(album.displayName)"), L("%@ freed on the drive.", "\(AppModel.size(freed))"))
            } catch {
                self.refresh([album.folder])
                let said = error is JobStopped ? L("The drive was taken out during the deletion: what was not deleted yet stays.") : error.localizedDescription
                self.report = ReportSheet(title: L("Deletion incomplete"), message: said, lines: [], kind: .warning, subjects: [self.subject(album)])
            }
        }
    }

    // MARK: Cleaning and ejecting

    func clean() {
        guard let source, activeProfile.removesJunk else { return }
        // A cover.jpg is still needed where tracks lack their embedded cover.
        let keepImages = Set(albums.filter { $0.has(.coverMissing) || $0.has(.coverPartial) }.map(\.folder))
        // Stamped before the drive is read: a card swapped while it is looked at is caught.
        let drive = sourceDrive
        run(L("Looking for useless files…"), keepsPlaying: true, work: { _, _ in
            (Cleaner.junkFiles(under: source), Cleaner.uselessFiles(under: source, keepImagesIn: keepImages))
        }, completion: { [weak self] hidden, useless in
            guard let self else { return }
            // The drive went while it was looked at: nothing is asked about it.
            if let drive, !self.isCurrent(drive) { return }
            let files = hidden + useless
            guard !files.isEmpty else {
                self.report = ReportSheet(title: L("Nothing to clean up"), message: L("The drive holds nothing but music."), lines: [], kind: .success)
                return
            }
            var lines: [String] = []
            if !hidden.isEmpty { lines.append(L("Hidden macOS files (._*, .DS_Store) — %@", "\(hidden.count)")) }
            let kinds = Dictionary(grouping: useless) { $0.pathExtension.isEmpty ? L("no extension") : "." + $0.pathExtension.lowercased() }
            lines += kinds.sorted { $0.value.count > $1.value.count }.map { kind, list in
                L("%1$@ files — %2$@%3$@", "\(kind)", "\(list.count)", "\(list.count <= 2 ? " : " + list.map(\.lastPathComponent).joined(separator: ", ") : "")")
            }
            let sizes = Dictionary(files.map { ($0, Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)) }, uniquingKeysWith: { a, _ in a })
            let bytes = sizes.values.reduce(0, +)
            self.confirmation = Confirmation(
                title: L("Clean up"), summary: counted(files.count, "file useless to the car will be deleted", "files useless to the car will be deleted") + " (\(AppModel.size(bytes))).",
                lines: lines,
                warning: useless.isEmpty ? nil : L("What is not music is erased from the folders that hold music. Playlists, lyrics and cue sheets stay, and so does any folder without music. This cannot be undone."),
                confirmLabel: L("Delete"), destructive: true, drive: drive) { [weak self] in
                    guard let self, !self.transfer.isActive, !self.isBusy else { return }
                    // Anchored to the drive it was asked about: every file is reached from a folder opened on it.
                    guard let (pinned, ticket) = try? self.pinSource() else {
                        self.message = L("The drive was taken out in the meantime: nothing was done."); return
                    }
                    let goOn = { ticket?.isValid ?? true }
                    let failed = Cleaner.delete(files, pinned: pinned, goOn: goOn)
                    // The empty folders through the same opened folder only, and not once the drive left.
                    Cleaner.pruneEmptyFolders(parentsOf: files, root: source, pinned: pinned, goOn: goOn)
                    let freed = bytes - Set(failed).reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
                    self.report = ReportSheet(title: L("Cleanup finished"),
                                               message: counted(files.count - failed.count, "file deleted", "files deleted") + L(", %@ freed.", "\(AppModel.size(freed))"),
                                               lines: failed.map { ReportMark.failed + $0.lastPathComponent },
                                               kind: failed.isEmpty ? .success : .warning)
                }
        })
    }

    /// The open folder `root`, opened from its drive and checked to be on that very drive after it was
    /// opened: what is deleted through it can reach no other medium mounted at the same place. Nil
    /// folder for a folder of the Mac; refused when the drive is no longer the one.
    func pinSource() throws -> (Cleaner.Pinned?, DriveTicket?) {
        guard let root = source else { throw DriveChanged() }
        guard let ticket = try sourceTicket() else { return (nil, nil) }
        guard let pinned = Cleaner.Pinned(root, on: URL(fileURLWithPath: ticket.path, isDirectory: true)), ticket.isValid else {
            throw DriveChanged()
        }
        return (pinned, ticket)
    }

    func eject() {
        guard let volume = openVolume else { return }
        eject(volume.url)
    }

    /// Ejects a card, open or not. Refused while a job runs on it.
    func eject(_ url: URL) {
        let isOpen = openVolume?.url.standardizedFileURL.path == url.standardizedFileURL.path
        // Albums are read from it or written to it.
        guard !transfer.engages(url) else { message = driveLockedMessage; return }
        if isOpen {
            guard !transfer.isActive else { message = driveLockedMessage; return }
            guard !isBusy else { message = L("A job is running on this drive: wait for it to finish before ejecting it."); return }
            stopDrivePlayback()
        }
        // What macOS leaves behind (._*, .DS_Store) is offered to go first: some car players try to play those files.
        // Only in the music folder of the drive that is shown, and only once it is said and agreed to.
        guard isOpen, let source else { unmount(url); return }
        // A profile that removes nothing leaves the drive as it is when it is ejected.
        guard activeProfile.removesJunk else { unmount(url); return }
        // The music folder must really be on that drive: one replaced by a link would lead elsewhere.
        let inside = source.resolvingSymlinksInPath().standardizedFileURL.path, root = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard !Scanner.isLink(source), inside == root || inside.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { unmount(url); return }
        // The drive that is looked at is the one that will be cleaned and ejected, not whatever is mounted there later:
        // the request dies with the first unmount of that place, and the drive must still answer to the same name.
        let identity = AppModel.identity(of: url), ticket = EjectTicket(url)
        ejecting?.revoke(); ejecting = ticket
        let same: @MainActor () -> Bool = { [weak self] in
            guard let self, let identity, ticket.isValid, self.ejecting === ticket else { return false }
            return self.openVolume?.url.standardizedFileURL.path == url.standardizedFileURL.path && AppModel.identity(of: url) == identity
        }
        // A job like any other: nothing else starts on the drive while it is looked at.
        let looking = FlagBox()
        run(L("Looking for useless files…"), keepsPlaying: true, work: { _, flag -> [URL]? in
            looking.flag = flag
            // Held open before anything is read under it: what is removed later is reached from this very folder.
            // Opened step by step from the drive itself. A music folder that cannot be opened is not cleaned:
            // the drive is ejected as it is.
            guard let pin = Cleaner.Pinned(source, on: url) else { return [] }
            ticket.pin = pin
            // Stopped: neither cleaned nor ejected.
            guard let hidden = pin.hiddenFiles(stopped: { flag.isCancelled }), !flag.isCancelled else { return nil }
            return hidden
        }, completion: { [weak self] found in
            // Stop pressed while the answer was on its way counts too.
            // Given up: the folder is let go, or the drive would stay in use.
            guard let self, let hidden = found, same(), looking.flag?.isCancelled != true else { ticket.pin = nil; return }
            guard !hidden.isEmpty else { ticket.pin = nil; self.unmount(url); return }
            self.confirmation = Confirmation(
                title: L("Eject"), summary: counted(hidden.count, "file useless to the car will be deleted", "files useless to the car will be deleted") + ".",
                lines: [L("Hidden macOS files (._*, .DS_Store) — %@", "\(hidden.count)")], warning: nil,
                confirmLabel: L("Delete and eject"), destructive: true,
                note: L("macOS leaves these hidden files on a drive, and some car players try to play them. This cannot be undone."),
                cancelLabel: L("Eject without deleting"), cancelAction: { [weak self] in if same() { ticket.pin = nil; self?.unmount(url) } }) { [weak self] in
                    guard let self, same(), !self.transfer.isActive, !self.isBusy else { ticket.pin = nil; return }
                    let deleting = FlagBox()
                    self.run(L("Looking for useless files…"), keepsPlaying: true, work: { _, flag -> (removed: Int, failed: Int)? in
                        deleting.flag = flag
                        // The very folder that was looked at, held open for as long as files are removed under it.
                        guard let pin = ticket.pin else { return nil }
                        var removed = 0, failed = 0
                        for file in hidden {
                            // Stopped: what is left stays, and the drive is not ejected.
                            if flag.isCancelled || !ticket.isValid { return nil }
                            // A plain file reached from the folder held open: a folder swapped for a link leads nowhere.
                            if pin.unlinkFile(file) { removed += 1 } else { failed += 1 }
                        }
                        // Stopped on the last one: not ejected either.
                        return flag.isCancelled || !ticket.isValid ? nil : (removed, failed)
                    }, completion: { [weak self] done in
                        ticket.pin = nil
                        guard let self, let done, same(), deleting.flag?.isCancelled != true else { return }
                        self.unmount(url, removed: done.removed, failed: done.failed)
                    })
                }
        })
    }

    /// The eject that is being asked about, and for which drive.
    private var ejecting: EjectTicket?

    /// The drive went away: the question about it goes with it, and whatever was deleting stops.
    private func revokeEject() {
        ejecting?.revoke(); ejecting = nil
        if confirmation?.title == L("Eject") { confirmation = nil }
    }

    /// What tells one drive from another mounted at the same place.
    nonisolated static func identity(of url: URL) -> String? { VolumeIdentity.of(url) }

    private func unmount(_ url: URL, removed: Int = 0, failed: Int = 0) {
        guard !transfer.engages(url) else { message = driveLockedMessage; return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            volumesChanged()
            var said = removed > 0 ? L("Hidden macOS files (._*, .DS_Store) — %@", counted(removed, "file deleted", "files deleted")) + ". " : ""
            if failed > 0 { said += L("Some hidden files could not be deleted: the drive may be write-protected.") + " " }
            toast(L("“%@” ejected", url.lastPathComponent), said + L("It can be removed."))
        } catch {
            message = L("Cannot eject: %@", "\(error.localizedDescription)")
        }
    }
}

/// The running totals of a collection being read, for the one card that shows them.
@MainActor final class LibraryReading: ObservableObject {
    @Published var status: LibraryIndex.Status?
}
