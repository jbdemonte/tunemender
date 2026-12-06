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
    @Published var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var error: String?

    /// True while the file of the track asked for is being fetched (a network share takes a moment).
    @Published private(set) var isLoading = false

    private var audio: AVAudioPlayer?
    private var timer: Timer?
    /// Files held in memory: the current track and its neighbours, fetched ahead so that
    /// « suivant » and « précédent » start at once even from a network share.
    private var loaded: [URL: Data] = [:]
    private var fetching: Set<URL> = []
    /// Changes at every start or stop, so that a late fetch does not start an old request.
    private var request = 0
    /// Bigger files are not kept in memory.
    private static let preloadLimit: Int64 = 250_000_000

    /// macOS has no Ogg Vorbis decoder.
    static func canPlay(_ track: Track) -> Bool { track.kind != .ogg }

    var current: Track? { (audio == nil && !isLoading) || !queue.indices.contains(index) ? nil : queue[index] }
    var hasNext: Bool { queue.indices.dropFirst(index + 1).contains { Player.canPlay(queue[$0]) } }

    func isCurrent(_ track: Track) -> Bool { current?.url == track.url }

    /// Starts `track`, with the rest of its album queued behind it.
    func play(_ track: Track? = nil, in album: Album) {
        let tracks = album.tracks
        let first = track.flatMap { wanted in tracks.firstIndex { $0.url == wanted.url } }
            ?? tracks.firstIndex(where: Player.canPlay)
        guard let first else { error = "Aucune piste lisible dans cet album."; return }
        queue = tracks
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
    func play(_ url: URL? = nil, tracks list: [LibraryTrack], id: String, name: String, cover: CGImage?) {
        let tracks = list.compactMap(\.asTrack)
        let first = url.flatMap { wanted in tracks.firstIndex { $0.url == wanted } } ?? tracks.firstIndex(where: Player.canPlay)
        guard let first else { error = "Aucune piste lisible."; return }
        queue = tracks
        albumFolder = nil
        libraryAlbumID = id
        self.cover = cover
        albumName = name
        start(at: first)
    }

    func isCurrent(_ url: URL) -> Bool { current?.url == url }

    private func start(at newIndex: Int) {
        audio?.stop()
        audio = nil
        timer?.invalidate()
        index = newIndex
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

    private func begin(_ url: URL, data: Data?) {
        do {
            let player: AVAudioPlayer
            if let data, let fromMemory = try? AVAudioPlayer(data: data, fileTypeHint: Player.hint(url)) { player = fromMemory }
            else { player = try AVAudioPlayer(contentsOf: url) }
            player.delegate = self
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            audio = player
            duration = player.duration
            position = 0
            isPlaying = true
            startTimer()
            preloadNeighbours()
        } catch {
            let name = url.lastPathComponent
            stop()
            self.error = "Lecture impossible : \(name)."
        }
    }

    /// Fetches the next and the previous playable tracks, and lets go of the others.
    private func preloadNeighbours() {
        let next = queue.indices.dropFirst(index + 1).first { Player.canPlay(queue[$0]) }
        let previous = queue.indices.prefix(index).last { Player.canPlay(queue[$0]) }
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
        if audio.isPlaying { audio.pause() } else { audio.play() }
        isPlaying = audio.isPlaying
    }

    /// Jumps to a track of the list being played.
    func jump(to target: Int) {
        guard queue.indices.contains(target), Player.canPlay(queue[target]) else { return }
        start(at: target)
    }

    func next() {
        guard let target = queue.indices.dropFirst(index + 1).first(where: { Player.canPlay(queue[$0]) }) else { stop(); return }
        start(at: target)
    }

    /// Back to the start of the track, or to the previous one in its first three seconds.
    func previous() {
        guard let audio else { return }
        if audio.currentTime > 3 { seek(to: 0); return }
        guard let target = queue.indices.prefix(index).last(where: { Player.canPlay(queue[$0]) }) else { seek(to: 0); return }
        start(at: target)
    }

    func seek(to seconds: Double) {
        audio?.currentTime = min(max(seconds, 0), max(duration - 0.2, 0))
        position = audio?.currentTime ?? 0
    }

    /// Stops and lets go of the file, so that it can be rewritten, deleted or the card ejected.
    func stop() {
        timer?.invalidate()
        timer = nil
        audio?.stop()
        audio = nil
        request += 1
        isLoading = false
        loaded = [:]
        queue = []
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
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let audio = self.audio, !self.isScrubbing else { return }
                self.position = audio.currentTime
            }
        }
    }

    /// True while the user drags the slider: the timer then leaves the position alone.
    var isScrubbing = false

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.audio else { return }
            self.next()
        }
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

/// The bar at the bottom of the window while something is loaded in the player.
/// The list being played, opened from the player bar: a click jumps to a track.
struct QueueList: View {
    @EnvironmentObject var player: Player
    @Binding var shown: Bool
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(player.albumName.isEmpty ? "Lecture en cours" : player.albumName).font(.headline).lineLimit(1)
                Spacer()
                Text("\(player.index + 1) sur \(player.queue.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                            let current = offset == player.index
                            let playable = Player.canPlay(track)
                            HStack(spacing: 10) {
                                Group {
                                    if current { Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill").foregroundStyle(Color.accentColor) }
                                    else if hovered == offset, playable { Image(systemName: "play.fill") }
                                    else { Text("\(offset + 1)").monospacedDigit().foregroundStyle(.secondary) }
                                }
                                .font(.caption).frame(width: 26, alignment: .center)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                                        .fontWeight(current ? .semibold : .regular).foregroundStyle(current ? Color.accentColor : Color.primary).lineLimit(1)
                                    if !track.artist.isEmpty { Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 8)
                                Text(playable ? Player.clock(Double(track.lengthMilliseconds) / 1000) : "OGG").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(current ? Color.accentColor.opacity(0.14) : hovered == offset ? Color.primary.opacity(0.07) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .opacity(playable ? 1 : 0.45)
                            .onHover { hovered = $0 ? offset : (hovered == offset ? nil : hovered) }
                            .onTapGesture { if playable { player.jump(to: offset) } }
                            .id(offset)
                        }
                    }
                    .padding(6)
                }
                .onAppear { proxy.scrollTo(player.index, anchor: .center) }
                .onChange(of: player.index) { _, index in withAnimation { proxy.scrollTo(index, anchor: .center) } }
            }
        }
        .frame(width: 380, height: min(CGFloat(player.queue.count) * 44 + 60, 460))
    }
}

struct PlayerBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @State private var showsQueue = false

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                Button {
                    // First click: the grid, on the album being played. Second click: its page, on the track.
                    if let folder = player.albumFolder { model.showPlaying(folder) }
                    else { model.library.showPlaying(track.url) }
                } label: {
                    HStack(spacing: 10) {
                        CoverThumbnail(image: player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }, side: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title.isEmpty ? track.url.lastPathComponent : track.title).lineLimit(1)
                            Text([track.artist, player.albumName].filter { !$0.isEmpty }.joined(separator: " — "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(width: 250, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .help("Montrer l'album dans la grille ; un second clic ouvre sa fiche")

                HStack(spacing: 14) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                        .help("Piste précédente")
                    Button { player.toggle() } label: {
                        if player.isLoading { ProgressView().controlSize(.small).frame(width: 24) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 24) }
                    }
                    .keyboardShortcut("p")
                    .help(player.isPlaying ? "Pause (⌘P)" : "Lecture (⌘P)")
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                        .disabled(!player.hasNext)
                        .help("Piste suivante")
                }
                .buttonStyle(.plain)

                Text(Player.clock(player.position)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Slider(value: $player.position, in: 0...max(player.duration, 1)) { editing in
                    player.isScrubbing = editing
                    if !editing { player.seek(to: player.position) }
                }
                .controlSize(.small)
                Text(Player.clock(player.duration)).font(.caption).monospacedDigit().foregroundStyle(.secondary)

                Button { showsQueue.toggle() } label: { Image(systemName: "list.bullet").font(.body.weight(.medium)).frame(width: 26, height: 22) }
                    .buttonStyle(.plain).foregroundStyle(showsQueue ? Color.accentColor : .secondary)
                    .keyboardShortcut("l")
                    .help("Liste des pistes en cours de lecture (⌘L)")
                    .popover(isPresented: $showsQueue, arrowEdge: .top) {
                        QueueList(shown: $showsQueue).environmentObject(player)
                    }

                Button { player.stop() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Arrêter la lecture")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }
}
