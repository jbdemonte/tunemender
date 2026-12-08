import SwiftUI
import AVFoundation
import TuneMenderCore

/// Plays the tracks of one album, one after the other.
@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var albumFolder: URL?
    /// Id of the library album being played, when it does not come from the card.
    @Published private(set) var libraryAlbumID: String?
    @Published private(set) var cover: CGImage?
    @Published private(set) var albumName = ""
    @Published private(set) var isPlaying = false
    /// Where the track is: in its own object, so that the half-second tick redraws the slider and the
    /// clocks, and nothing else of the window.
    let playhead = Playhead()
    var position: Double {
        get { playhead.position }
        set { playhead.position = newValue }
    }
    private(set) var duration: Double {
        get { playhead.duration }
        set { playhead.duration = newValue }
    }
    @Published var error: String?

    /// In which order the queue is played. Shuffling lays an order over the queue and leaves it as it is.
    @Published private(set) var order = PlayOrder(count: 0)
    @Published var shuffles = UserDefaults.standard.bool(forKey: "playerShuffle") {
        didSet {
            guard shuffles != oldValue else { return }
            dropUpcoming()
            UserDefaults.standard.set(shuffles, forKey: "playerShuffle")
            var generator = SystemRandomNumberGenerator()
            if shuffles { order.shuffle(first: current == nil ? nil : index, using: &generator) } else { order.straighten() }
            if audio != nil { preloadNeighbours() }
        }
    }
    @Published var again = PlayOrder.Again(rawValue: UserDefaults.standard.string(forKey: "playerRepeat") ?? "") ?? .off {
        didSet { UserDefaults.standard.set(again.rawValue, forKey: "playerRepeat"); dropUpcoming() }
    }
    /// The album and the cover of a track of the collection: a queue put together by hand mixes albums.
    var lookup: ((URL) -> (album: String, cover: CGImage?)?)?
    /// True once the queue holds more than what one album, artist or genre gave.
    private var mixed = false

    /// True while the file of the track asked for is being fetched (a network share takes a moment).
    @Published private(set) var isLoading = false

    private var audio: AVAudioPlayer?
    /// The track that fades out under the one that plays.
    private var leaving: AVAudioPlayer?
    /// The next track, set to start at the very instant this one ends: no blank between the two.
    private var upcoming: (player: AVAudioPlayer, index: Int, url: URL, data: Data?)?
    private func dropUpcoming() { upcoming?.player.stop(); upcoming = nil }
    /// Seconds one track fades into the next; 0 is none.
    static var fade: Double { UserDefaults.standard.double(forKey: "playerFade") }
    /// Whether the tracks of one album fade into each other too.
    static var fadesInAlbum: Bool { UserDefaults.standard.bool(forKey: "playerFadeInAlbum") }
    private var timer: Timer?
    /// How loud the player is, from 0 to 1, whatever the volume of the Mac; kept from one launch to the next.
    @Published var volume: Float = (UserDefaults.standard.object(forKey: "playerVolume") as? Float).map { min(1, max(0, $0)) } ?? 1 {
        didSet {
            audio?.volume = volume
            UserDefaults.standard.set(volume, forKey: "playerVolume")
            if volume > 0 { audible = volume }
        }
    }
    /// The volume to come back to when the sound is cut then put back.
    private var audible: Float = 1
    /// Cuts the sound, or puts it back where it was.
    func toggleMute() { volume = volume > 0 ? 0 : max(0.1, audible) }
    /// What the music looks like: the scenes and the shape of the track.
    let visual = Visual()
    /// Where the track is at this very instant; `position` follows it twice a second.
    var currentTime: Double { audio?.currentTime ?? 0 }
    /// Files held in memory: the current track and its neighbours, fetched ahead so that
    /// « suivant » and « précédent » start at once even from a network share.
    private var loaded: [URL: Data] = [:]
    private var fetching: Set<URL> = []
    /// Changes at every start or stop, so that a late fetch does not start an old request.
    private var request = 0
    /// Bigger files are not kept in memory.
    private static let preloadLimit: Int64 = 250_000_000

    /// The left and right arrows move within the track being played.
    private var keys: Any?
    static let step: Double = 5

    override init() {
        super.init()
        visual.player = self
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Key events come on the main thread.
            let code = event.keyCode, flags = event.modifierFlags.rawValue, number = event.windowNumber
            let typed = event.charactersIgnoringModifiers ?? ""
            let moved = MainActor.assumeIsolated { self?.arrow(code, typed, flags: NSEvent.ModifierFlags(rawValue: flags), windowNumber: number) == true }
            return moved ? nil : event
        }
    }

    /// True when the key moved the playback: the space bar pauses and resumes, an arrow alone moves
    /// within the track, with Command it goes to the previous or next track, as in the music players
    /// of the Mac. Keys are left alone
    /// while text is being typed, under a sheet, in a menu, or with another modifier key.
    private func arrow(_ code: UInt16, _ typed: String, flags: NSEvent.ModifierFlags, windowNumber: Int) -> Bool {
        // Shift with P opens a panel, with F closes the panels or brings them back.
        // M opens the mixing booth, with or without music playing.
        if code == 46, flags.intersection([.option, .control, .command, .shift]).isEmpty, let booth = AppModel.current?.booth, !booth.shown,
           let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
           window.windowNumber == windowNumber, window.attachedSheet == nil, !(window.firstResponder is NSText), AppModel.current?.library.connected.isEmpty == false {
            booth.open()
            return true
        }
        let panels = flags.intersection([.option, .control, .command, .shift]) == .shift && (code == 35 || code == 3)
        guard audio != nil, AppModel.current?.booth.shown != true,
              panels || flags.intersection([.option, .control, .shift]).isEmpty,
              let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              window.windowNumber == windowNumber, window.attachedSheet == nil,
              !(window.firstResponder is NSText) else { return false }
        if panels {
            if code == 35 { visual.newPanel() } else { visual.togglePanels() }
            return true
        }
        // The large player and the scenes have their own keys: V, F, S, up, down, Escape.
        if !flags.contains(.command), visual.key(typed, code: code) { return true }
        guard code == 123 || code == 124 || code == 49 else { return false }
        if code == 49 {
            guard !flags.contains(.command) else { return false }
            toggle()
        } else if flags.contains(.command) {
            // In the large player and in full screen these two keys go from scene to scene.
            if visual.expanded || visual.stage {
                if !visual.picker { visual.step(code == 123 ? -1 : 1) }
            } else if code == 123 { previous() } else if hasNext { next() }
        } else {
            seek(to: (audio?.currentTime ?? 0) + (code == 123 ? -Player.step : Player.step))
        }
        return true
    }

    /// macOS has no Ogg Vorbis decoder.
    static func canPlay(_ track: Track) -> Bool { track.kind != .ogg }

    var current: Track? { (audio == nil && !isLoading) || !queue.indices.contains(index) ? nil : queue[index] }
    var hasNext: Bool { order.hasNext(after: index, again: again == .all ? .all : .off) { Player.canPlay(queue[$0]) } }

    func isCurrent(_ track: Track) -> Bool { current?.url == track.url }

    /// Starts `track`, with the rest of its album queued behind it.
    func play(_ track: Track? = nil, in album: Album) {
        let tracks = album.tracks
        let first = track.flatMap { wanted in tracks.firstIndex { $0.url == wanted.url } }
            ?? tracks.firstIndex(where: Player.canPlay)
        guard let first else { error = L("No playable track in this album."); return }
        queue = tracks
        mixed = false
        order = PlayOrder(count: tracks.count, shuffled: shuffles, first: first)
        albumFolder = album.folder
        libraryAlbumID = nil
        cover = nil
        albumName = album.displayName
        start(at: first)
    }

    /// Plays an album of a library, from `url` or from its first playable track.
    func play(_ url: URL? = nil, in album: LibraryAlbum, cover: CGImage?) {
        play(url, tracks: album.tracks, id: album.id, name: album.title, cover: cover)
    }

    /// Plays tracks of the collection one after the other: an album, or all the albums of an artist.
    /// `shuffled` turns the shuffle on and starts anywhere; `mixed` says the tracks come from several
    /// albums, each then shown with its own cover.
    func play(_ url: URL? = nil, tracks list: [LibraryTrack], id: String, name: String, cover: CGImage?, shuffled: Bool = false, mixed: Bool = false) {
        let tracks = list.compactMap(\.asTrack)
        let playable = tracks.indices.filter { Player.canPlay(tracks[$0]) }
        let first = url.flatMap { wanted in tracks.firstIndex { $0.url == wanted } } ?? (shuffled ? playable.randomElement() : playable.first)
        guard let first else { error = L("No playable track."); return }
        if shuffled { shuffles = true }
        queue = tracks
        self.mixed = mixed
        order = PlayOrder(count: tracks.count, shuffled: shuffles, first: first)
        albumFolder = nil
        libraryAlbumID = id
        self.cover = cover
        albumName = name
        start(at: first)
    }

    func isCurrent(_ url: URL) -> Bool { current?.url == url }

    // MARK: The queue, changed while it plays

    /// Puts `tracks` right after the one being played, or starts them when nothing plays.
    func playNext(_ list: [LibraryTrack]) { add(list, next: true) }
    /// Puts `tracks` at the end of the queue, or starts them when nothing plays.
    func enqueue(_ list: [LibraryTrack]) { add(list, next: false) }

    private func add(_ list: [LibraryTrack], next: Bool) {
        dropUpcoming()
        let tracks = list.compactMap(\.asTrack)
        guard !tracks.isEmpty else { return }
        guard current != nil else {
            play(tracks: list, id: "queue", name: "", cover: nil, mixed: true)
            return
        }
        if !mixed { mixed = true; refreshAlbum() }
        let place = next ? index + 1 : queue.count
        queue.insert(contentsOf: tracks, at: place)
        order.inserted(at: place, count: tracks.count, after: next ? index : nil)
        // What plays is not an album any more: nothing in the grids is marked as playing.
        libraryAlbumID = "queue"
        albumFolder = nil
        preloadNeighbours()
    }

    /// Takes a track out of the queue. The one being played gives way to the next.
    func remove(at target: Int) {
        dropUpcoming()
        guard queue.indices.contains(target) else { return }
        if target == index {
            var ahead = order
            let following = ahead.next(after: index, again: .off) { Player.canPlay(queue[$0]) }
            guard let following else { stop(); return }
            start(at: following)
        }
        queue.remove(at: target)
        order.removed(at: target)
        if target < index { index -= 1 }
        preloadNeighbours()
    }

    /// Moves a track of the queue before the one at `destination`.
    func move(from source: Int, to destination: Int) {
        dropUpcoming()
        guard queue.indices.contains(source), destination >= 0, destination <= queue.count else { return }
        let playing = queue[index].url, at = index
        let marks = PlayOrder.moved(Array(queue.indices), from: source, to: destination)
        queue = marks.map { queue[$0] }
        order.moved(from: source, to: destination)
        index = marks.firstIndex(of: at) ?? queue.firstIndex { $0.url == playing } ?? index
        preloadNeighbours()
    }

    /// Forgets what was to be played after the current track.
    func clearRest() {
        dropUpcoming()
        guard current != nil else { return }
        let keep = queue[index]
        queue = [keep]
        index = 0
        order = PlayOrder(count: 1, shuffled: shuffles, first: 0)
        preloadNeighbours()
    }

    /// The album and the cover follow the track when the queue mixes albums.
    private func refreshAlbum() {
        guard mixed, queue.indices.contains(index), let found = lookup?(queue[index].url) else { return }
        albumName = found.album
        cover = found.cover
    }

    private func start(at newIndex: Int) {
        isScrubbing = false
        dropNeighbours()
        audio?.stop()
        audio = nil
        timer?.invalidate()
        index = newIndex
        refreshAlbum()
        request += 1
        position = 0
        duration = 0
        isPlaying = false
        let url = queue[newIndex].url
        if let data = loaded[url] {
            isLoading = false
            begin(url, data: data)
            return
        }
        // Not fetched ahead: read it off the main thread, the window stays alive meanwhile.
        isLoading = true
        let asked = request
        Task {
            let data = await Player.read(url)
            guard asked == self.request else { return }
            self.isLoading = false
            if let data { self.loaded[url] = data }
            self.begin(url, data: data)
        }
    }

    nonisolated private static func read(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
    }

    private static func hint(_ url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "mp3": return AVFileType.mp3.rawValue
        case "m4a", "aac", "mp4": return AVFileType.m4a.rawValue
        case "flac": return "org.xiph.flac"
        case "wav": return AVFileType.wav.rawValue
        default: return nil
        }
    }

    /// Screen captures of the player make no sound.
    private var hushed: Bool {
        #if DEBUG
        if let shown = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"], shown.hasPrefix("play") || shown.hasPrefix("stage") || shown.hasPrefix("large") || shown.hasPrefix("panel") { return true }
        #endif
        return false
    }

    private func make(_ url: URL, data: Data?) throws -> AVAudioPlayer {
        let player: AVAudioPlayer
        if let data, let fromMemory = try? AVAudioPlayer(data: data, fileTypeHint: Player.hint(url)) { player = fromMemory }
        else { player = try AVAudioPlayer(contentsOf: url) }
        player.delegate = self
        player.volume = hushed ? 0 : volume
        return player
    }

    /// The player that sounds from now on is this one.
    private func adopt(_ player: AVAudioPlayer, _ url: URL, data: Data?) {
        audio = player
        duration = player.duration
        position = 0
        isPlaying = true
        startTimer()
        preloadNeighbours()
        visual.trackStarted(url, data: data)
        // One sound at a time: the decks of the booth give way.
        AppModel.current?.booth.playerStarted()
    }

    /// Lets go of the track that fades out and of the one set to follow.
    private func dropNeighbours() {
        leaving?.stop(); leaving = nil
        upcoming?.player.stop(); upcoming = nil
    }

    /// Near the end of a track, brings the next one in: through a fade when one is asked, and
    /// otherwise at the very instant this one ends, without a blank.
    private func handOver() {
        guard let audio, isPlaying, again != .one, upcoming == nil, queue.indices.contains(index) else { return }
        let left = audio.duration - audio.currentTime
        var fade = Player.fade
        var ahead = order
        guard let target = ahead.next(after: index, again: again == .all ? .all : .off, playable: { Player.canPlay(queue[$0]) }), target != index else { return }
        let url = queue[target].url
        // Inside an album the tracks follow each other as on the record, unless asked otherwise.
        if !Player.fadesInAlbum, url.deletingLastPathComponent() == queue[index].url.deletingLastPathComponent() { fade = 0 }
        if audio.duration < fade * 3 { fade = 0 }
        guard left <= max(fade, 0.8), left > 0.05, let data = loaded[url], let player = try? make(url, data: data) else { return }
        if fade > 0 {
            player.volume = 0
            guard player.play() else { return }
            order = ahead
            leaving?.stop()
            leaving = audio
            audio.setVolume(0, fadeDuration: left)
            player.setVolume(hushed ? 0 : volume, fadeDuration: min(fade, left))
            index = target
            refreshAlbum()
            request += 1
            adopt(player, url, data: data)
        } else {
            player.prepareToPlay()
            guard player.play(atTime: player.deviceCurrentTime + left) else { return }
            upcoming = (player, target, url, data)
        }
    }

    private func begin(_ url: URL, data: Data?) {
        do {
            let player = try make(url, data: data)
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            adopt(player, url, data: data)
        } catch {
            let name = url.lastPathComponent
            stop()
            self.error = L("Cannot play: %@.", "\(name)")
        }
    }

    /// Fetches the next and the previous playable tracks, and lets go of the others.
    private func preloadNeighbours() {
        guard queue.indices.contains(index) else { return }
        var ahead = order
        let next = ahead.next(after: index, again: again == .all ? .all : .off) { Player.canPlay(queue[$0]) }
        let previous = order.previous(before: index) { Player.canPlay(queue[$0]) }
        let wanted = [next, previous].compactMap { $0 }.map { queue[$0] }
        let keep = Set(wanted.map(\.url) + [queue[index].url])
        loaded = loaded.filter { keep.contains($0.key) }
        let asked = request
        for track in wanted where loaded[track.url] == nil && !fetching.contains(track.url) && track.fileSize <= Player.preloadLimit {
            let url = track.url
            fetching.insert(url)
            Task {
                let data = await Player.read(url)
                self.fetching.remove(url)
                // Still the same track playing: keep it for the next press.
                if let data, asked == self.request { self.loaded[url] = data }
            }
        }
    }

    func toggle() {
        guard let audio else { return }
        dropNeighbours()
        if audio.isPlaying { audio.pause() } else { audio.play() }
        isPlaying = audio.isPlaying
        // Nothing moves in pause: no tick.
        if isPlaying { startTimer() } else { timer?.invalidate(); timer = nil }
    }

    /// Jumps to a track of the list being played.
    func jump(to target: Int) {
        guard queue.indices.contains(target), Player.canPlay(queue[target]) else { return }
        start(at: target)
    }

    func next() {
        guard let target = order.next(after: index, again: again == .all ? .all : .off, playable: { Player.canPlay(queue[$0]) }) else { stop(); return }
        start(at: target)
    }

    /// Back to the start of the track, or to the previous one in its first three seconds.
    func previous() {
        guard let audio else { return }
        if audio.currentTime > 3 { seek(to: 0); return }
        guard let target = order.previous(before: index, playable: { Player.canPlay(queue[$0]) }) else { seek(to: 0); return }
        start(at: target)
    }

    func seek(to seconds: Double) {
        upcoming?.player.stop(); upcoming = nil
        audio?.currentTime = min(max(seconds, 0), max(duration - 0.2, 0))
        position = audio?.currentTime ?? 0
    }

    /// Stops only when one of the files queued is about to be rewritten or deleted: the rest plays on.
    /// A file touched that only waits in the queue is taken out of it, and the music goes on.
    func stop(ifQueued touched: (URL) -> Bool) {
        guard queue.contains(where: { touched($0.url) }) else { return }
        if !queue.indices.contains(index) || touched(queue[index].url) { stop(); return }
        for target in queue.indices.reversed() where touched(queue[target].url) { remove(at: target) }
    }

    /// Whether `url` is inside one of `folders`.
    static func inside(_ folders: [URL]) -> (URL) -> Bool {
        let roots = folders.map { $0.standardizedFileURL.path + "/" }
        return { url in let path = url.standardizedFileURL.path; return roots.contains { path.hasPrefix($0) } }
    }

    /// Stops and lets go of the file, so that it can be rewritten, deleted or the card ejected.
    func stop() {
        // The scenes read the same file: it is let go first.
        visual.trackEnded()
        isScrubbing = false
        timer?.invalidate()
        timer = nil
        dropNeighbours()
        audio?.stop()
        audio = nil
        request += 1
        isLoading = false
        loaded = [:]
        queue = []
        order = PlayOrder(count: 0)
        mixed = false
        index = 0
        albumFolder = nil
        libraryAlbumID = nil
        cover = nil
        isPlaying = false
        position = 0
        duration = 0
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let audio = self.audio, !self.isScrubbing else { return }
                self.position = audio.currentTime
                self.handOver()
            }
        }
    }

    /// Where the track is, from 0 to 1, read from the sound at this very instant; while the slider
    /// is dragged or the music paused, where the slider says.
    func liveFraction(dragging: Bool) -> Double {
        guard duration > 0 else { return 0 }
        let seconds = dragging || isScrubbing || !isPlaying ? position : (audio?.currentTime ?? position)
        return min(max(seconds / duration, 0), 1)
    }

    /// True while the user drags the slider: the timer then leaves the position alone.
    var isScrubbing = false

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if player === self.leaving { self.leaving = nil; return }
            guard player === self.audio else { return }
            // The next track was set to start at this very instant: it is already sounding.
            if let ready = self.upcoming {
                self.upcoming = nil
                var ahead = self.order
                if self.again != .one, ahead.next(after: self.index, again: self.again == .all ? .all : .off, playable: { Player.canPlay(self.queue[$0]) }) == ready.index, self.queue.indices.contains(ready.index), self.queue[ready.index].url == ready.url {
                    self.order = ahead
                    self.audio = nil
                    self.index = ready.index
                    self.refreshAlbum()
                    self.request += 1
                    self.adopt(ready.player, self.queue[ready.index].url, data: ready.data)
                    return
                }
                ready.player.stop()
            }
            // One track again and again: only a press on « next » leaves it.
            if self.again == .one { self.start(at: self.index) } else { self.next() }
        }
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

/// The list being played, opened from the player bar: a click jumps to a track.
struct QueueList: View {
    @EnvironmentObject var player: Player
    @Binding var shown: Bool
    /// The size asked for, where the list can be resized; its own otherwise.
    var size: CGSize?
    /// In a window: the list takes all of it.
    var fills = false
    /// Room kept at the right of the title for the buttons laid over it.
    var reserved: CGFloat = 0
    @State private var hovered: Int?
    /// The row being dragged to another place, and the one it is over.
    @State private var carried: Int?
    @State private var over: Int?

    /// The queue kept as a playlist: its tracks of the collection, in the order of the queue.
    private func keep() {
        guard let playlists = AppModel.current?.playlists else { return }
        let tracks = player.queue.compactMap { track in playlists.library?.tracks.first { $0.path == track.url.path } }
        guard !tracks.isEmpty else { AppModel.current?.message = L("Only tracks of the collection go into a playlist."); return }
        playlists.create(with: tracks)
        shown = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(player.albumName.isEmpty ? L("Now playing") : player.albumName).font(.headline).lineLimit(1)
                Spacer()
                Text(L("%1$@ of %2$@", "\(player.index + 1)", "\(player.queue.count)")).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.trailing, 4)
                RoundIconButton(icon: "text.badge.plus", help: L("Save the queue as a playlist")) { keep() }
                RoundIconButton(icon: "text.badge.xmark", help: L("Forget what comes after this track")) { player.clearRest() }
                    .disabled(player.queue.count < 2)
            }
            .padding(.leading, 14).padding(.trailing, 14 + reserved).padding(.vertical, 10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                            let current = offset == player.index
                            let playable = Player.canPlay(track)
                            HStack(spacing: 10) {
                                Group {
                                    if current { Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill").foregroundStyle(Color.brand) }
                                    else if hovered == offset, playable { Image(systemName: "play.fill") }
                                    else { Text("\(offset + 1)").monospacedDigit().foregroundStyle(.secondary) }
                                }
                                .font(.caption).frame(width: 26, alignment: .center)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                                        .fontWeight(current ? .semibold : .regular).foregroundStyle(current ? Color.brand : Color.primary).lineLimit(1)
                                    if !track.artist.isEmpty { Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 8)
                                if hovered == offset {
                                    Button { player.remove(at: offset) } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                                        .buttonStyle(.plain).foregroundStyle(.secondary).help(L("Remove from the queue"))
                                }
                                Text(playable ? Player.clock(Double(track.lengthMilliseconds) / 1000) : "OGG").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(current ? Color.brand.opacity(0.14) : hovered == offset ? Color.primary.opacity(0.07) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .opacity(playable ? 1 : 0.45)
                            .onHover { hovered = $0 ? offset : (hovered == offset ? nil : hovered) }
                            .onTapGesture { if playable { player.jump(to: offset) } }
                            // Dragged to another place of the queue: a line shows where it would land.
                            .overlay(alignment: .top) { if over == offset, carried != offset { Capsule().fill(Color.brand).frame(height: 3).offset(y: -2) } }
                            .onDrag { carried = offset; return NSItemProvider(object: "queue:\(offset)" as NSString) }
                            .onDrop(of: [.text], isTargeted: Binding(get: { over == offset }, set: { over = $0 ? offset : (over == offset ? nil : over) })) { _ in
                                guard let carried else { return false }
                                player.move(from: carried, to: offset)
                                self.carried = nil
                                return true
                            }
                            .id(offset)
                        }
                    }
                    .padding(6)
                }
                .onAppear { proxy.scrollTo(player.index, anchor: .center) }
                .onChange(of: player.index) { _, index in withAnimation { proxy.scrollTo(index, anchor: .center) } }
            }
        }
        .frame(width: fills ? nil : size?.width ?? 380, height: fills ? nil : size?.height ?? min(CGFloat(player.queue.count) * 44 + 60, 460))
        .frame(maxWidth: fills ? .infinity : nil, maxHeight: fills ? .infinity : nil)
    }
}

/// The position and the length of the track being played. Published apart from the player.
@MainActor
final class Playhead: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
}

/// Elapsed time and length, under the slider.
struct PlayerClocks: View {
    @EnvironmentObject var playhead: Playhead

    var body: some View {
        HStack {
            Text(Player.clock(playhead.position))
            Spacer()
            Text(Player.clock(playhead.duration))
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
    }
}

/// The line of the track being played: a thin bar that thickens under the pointer, dragged to move in the track.
struct Scrubber: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playhead: Playhead
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = playhead.duration > 0 ? min(max(playhead.position / playhead.duration, 0), 1) : 0
            let lively = hovered || dragging
            // Drawn at the pace of the screen from the sound itself: the bar glides.
            TimelineView(.animation(paused: !player.isPlaying || dragging)) { _ in
                let live = dragging || !player.isPlaying ? fraction : player.liveFraction(dragging: dragging)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.14))
                    Capsule().fill(Color.brand.gradient).frame(width: width * live)
                }
                .frame(height: lively ? 7 : 4)
                .overlay(alignment: .leading) {
                    Circle().fill(.white).frame(width: 13, height: 13).shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .offset(x: width * live - 6.5).opacity(lively ? 1 : 0)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    dragging = true
                    player.isScrubbing = true
                    player.position = min(max(value.location.x / width, 0), 1) * player.duration
                }
                .onEnded { _ in
                    player.seek(to: player.position)
                    player.isScrubbing = false
                    dragging = false
                })
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: lively)
        }
        .frame(height: 16)
    }
}

/// A round button of the player: an icon that lights up under the pointer.
/// Opens a panel: a floating window that shows the scene, to drag to another screen. Its menu
/// closes the panels or brings back those of last time.
struct PanelsButton: View {
    @EnvironmentObject var visual: Visual

    var body: some View {
        PlayerButton(icon: "rectangle.on.rectangle", size: 13, tint: visual.panels.isEmpty ? .primary : .brand, help: L("New panel (⇧P)")) { visual.newPanel() }
            .contextMenu {
                Button(L("New panel (⇧P)")) { visual.newPanel() }
                if visual.panels.isEmpty {
                    if visual.hasSavedPanels { Button(L("Reopen the panels (⇧F)")) { visual.togglePanels() } }
                } else {
                    Button(L("Close all the panels (⇧F)")) { visual.closePanels() }
                }
            }
    }
}

/// The volume of the player: the loudspeaker cuts the sound, the slider sets it.
struct PlayerVolume: View {
    @EnvironmentObject var player: Player

    var body: some View {
        HStack(spacing: 0) {
            let icon = player.volume == 0 ? "speaker.slash.fill" : (player.volume < 0.34 ? "speaker.wave.1.fill" : (player.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
            PlayerButton(icon: icon, size: 13, tint: player.volume == 0 ? .secondary : .primary, help: player.volume == 0 ? L("Unmute") : L("Mute")) { player.toggleMute() }
            Slider(value: $player.volume, in: 0...1).controlSize(.mini).frame(width: 72)
                .help(L("Volume of the player"))
        }
        .padding(.trailing, 6)
    }
}

struct PlayerButton: View {
    let icon: String
    var size: CGFloat = 15
    var tint: Color = .primary
    let help: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold)).foregroundStyle(tint.opacity(enabled ? 1 : 0.3))
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(hovered && enabled ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}

/// Previous, play or pause, next: in the bar of the player and in the large player.
struct Transport: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual

    var body: some View {
        HStack(spacing: 4) {
            PlayerButton(icon: "shuffle", size: 13, tint: player.shuffles ? .brand : .secondary, help: player.shuffles ? L("Shuffle: on") : L("Shuffle: off")) { player.shuffles.toggle() }
            PlayerButton(icon: "backward.fill", help: L("Previous track") + (visual.expanded ? " (↑)" : " (⌘←)")) { player.previous() }
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.brand.gradient).shadow(color: Color.brand.opacity(0.5), radius: 8, y: 2)
                    if player.isLoading { ProgressView().controlSize(.small).tint(.white) }
                    else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 1.5)
                    }
                }
                .frame(width: 46, height: 46)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("p")
            .help(player.isPlaying ? L("Pause (⌘P)") : L("Play (⌘P)"))
            .padding(.horizontal, 4)
            PlayerButton(icon: "forward.fill", help: L("Next track") + (visual.expanded ? " (↓)" : " (⌘→)")) { player.next() }
                .disabled(!player.hasNext)
            PlayerButton(icon: player.again == .one ? "repeat.1" : "repeat", size: 13, tint: player.again == .off ? .secondary : .brand,
                         help: player.again == .off ? L("Repeat: off") : player.again == .all ? L("Repeat: the whole queue") : L("Repeat: this track")) {
                player.again = player.again == .off ? .all : player.again == .all ? .one : .off
            }
        }
    }
}

/// The player, floating at the bottom of the window while something is loaded: cover, track, controls and the line of the track.
struct PlayerBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    @State private var showsQueue = false

    var body: some View {
        // The large player has the same controls on its page: the bar would say it all twice. It
        // comes back during a job, when the page under the panel is frozen.
        if let track = player.current, !visual.expanded || model.isBusy {
            let cover = player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            HStack(spacing: 18) {
                Button {
                    // First click: the grid, on the album being played. Second click: its page, on the track.
                    if let folder = player.albumFolder { model.showPlaying(folder) }
                    else { model.library.showPlaying(track.url) }
                } label: {
                    HStack(spacing: 12) {
                        CoverThumbnail(image: cover, side: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title.isEmpty ? track.url.lastPathComponent : track.title).font(.headline).lineLimit(1)
                            Text([track.artist, player.albumName].filter { !$0.isEmpty }.joined(separator: " — "))
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(width: 290, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .help(L("Show the album in the grid; a second click opens its page"))

                Transport()

                VStack(spacing: 2) {
                    // The shape of the track once it is read; the plain bar until then.
                    Group {
                        OutlineScrubber(outline: visual.outline ?? Visual.flat)
                    }
                    .help(L("← and →: 5 seconds back or forward"))
                    PlayerClocks()
                }

                HStack(spacing: 2) {
                    PlayerVolume()
                    PlayerButton(icon: "waveform", tint: visual.expanded ? .brand : .primary, help: L("Large player (V)")) { visual.expanded.toggle() }
                    PlayerButton(icon: "arrow.up.left.and.arrow.down.right", size: 13, help: L("Full screen (F)")) { visual.setStage(true) }
                    PanelsButton()
                    // The list in a window of its own is shown and hidden by the same button.
                    PlayerButton(icon: "list.bullet", tint: showsQueue || (visual.queueDetached && visual.queueShown) ? .brand : .primary, help: L("List of the tracks being played (⌘L)")) {
                        if visual.queueDetached { visual.queueShown.toggle() } else { showsQueue.toggle() }
                    }
                        .keyboardShortcut("l")
                        .popover(isPresented: $showsQueue, arrowEdge: .top) {
                            QueueList(shown: $showsQueue).environmentObject(player)
                        }
                    PlayerButton(icon: "xmark", size: 12, tint: .secondary, help: L("Stop playback")) { player.stop() }
                }
            }
            .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
            .background {
                // The colours of the cover, washed out, behind the controls: laid over the shape so that it keeps its size.
                shape.fill(.regularMaterial)
                    .overlay {
                        if let cover {
                            Image(decorative: cover, scale: 1).resizable().aspectRatio(contentMode: .fill)
                                .blur(radius: 50).opacity(0.3).allowsHitTesting(false)
                        }
                    }
                    .clipShape(shape)
            }
            .overlay { shape.strokeBorder(Color.white.opacity(0.1)) }
            .shadow(color: .black.opacity(0.3), radius: 14, y: 4)
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 10)
        }
    }
}
