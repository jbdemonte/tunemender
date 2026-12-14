import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

/// The engine remains the sole transport. No AVPlayer, no separate audio
/// output and no time accumulation in the window or its refresh timer.
@MainActor
final class MovieWindow: NSObject, NSWindowDelegate, ObservableObject {
    enum Caption: Hashable { case off, embedded(Int), external(URL) }

    let file: URL
    let info: MovieInfo
    private let ffmpeg: URL
    private weak var player: Player?
    private var window: NSWindow?
    private var frames: MovieFrames?
    private var timer: Timer?
    private var rendering = false
    private var previous: Double?
    private var captions: MovieCaptions?
    private var loading: Task<Void, Never>?
    private var closed = false
    fileprivate let surface = NSView()
    @Published fileprivate(set) var selected: Int?
    @Published fileprivate(set) var subtitle: Caption = .off
    @Published fileprivate(set) var adjacent: [URL] = []
    @Published fileprivate(set) var text: String?
    @Published fileprivate var offset = 0.0 { didSet { updateText() } }
    @Published fileprivate var fontSize = 26.0
    @Published fileprivate var warning: String?

    init(file: URL, ffmpeg: URL, player: Player, info: MovieInfo) {
        self.file = file
        self.ffmpeg = ffmpeg
        self.player = player
        self.info = info
        super.init()
        surface.wantsLayer = true
        surface.layer?.contentsGravity = .resizeAspect
        surface.layer?.backgroundColor = NSColor.black.cgColor
    }

    func use(_ sound: MovieSound) {
        selected = sound.selected
        warning = sound.unsupported ? L("This audio track cannot be decoded. Choose another track.") : nil
    }

    func show() {
        guard window == nil, !closed, let player, let stream = info.picture else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 864, height: 562),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = file.lastPathComponent
        window.collectionBehavior = .fullScreenPrimary
        window.contentMinSize = NSSize(width: 580, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: MovieView(movie: self, player: player))
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        Task { [weak self, file, ffmpeg] in
            let decoder = await MovieFrames(file: file, ffmpeg: ffmpeg, stream: stream.id)
            guard let self, !self.closed else { await decoder.close(); return }
            self.frames = decoder
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.draw() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        Task { [weak self, file] in
            let sidecars = await Task.detached(priority: .utility) {
                let base = file.deletingPathExtension().lastPathComponent.lowercased() + "."
                guard let list = FileManager.default.enumerator(at: file.deletingLastPathComponent(),
                    includingPropertiesForKeys: nil, options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles])
                else { return [URL]() }
                return list.prefix(10_000).compactMap { $0 as? URL }.filter {
                    $0.lastPathComponent.lowercased().hasPrefix(base)
                        && ["srt", "vtt", "webvtt"].contains($0.pathExtension.lowercased())
                }.prefix(100).sorted { $0.path < $1.path }
            }.value
            guard let self, !self.closed else { return }
            self.adjacent += sidecars.filter { !self.adjacent.contains($0) }
        }
    }

    private func draw() {
        guard let player, !player.isLoading, !rendering, let frames, !closed else { return }
        let time = player.currentTime
        guard previous != time else { return }
        previous = time
        updateText()
        rendering = true
        Task { [weak self] in
            defer { self?.rendering = false }
            do {
                guard let frame = try await frames.frame(at: time), let self, !self.closed,
                      abs(player.currentTime - time) < 0.5 else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.surface.layer?.contents = frame.image
                CATransaction.commit()
            } catch {
                guard let self, !self.closed else { return }
                self.timer?.invalidate()
                self.warning = L("Cannot play: %@.", self.file.lastPathComponent)
                await frames.close()
            }
        }
    }

    fileprivate func fullScreen() { window?.toggleFullScreen(nil) }

    fileprivate func chooseAudio(_ id: Int) {
        guard id != selected, let player, !player.isLoading else { return }
        selected = id
        player.changeMovieAudio(self)
    }

    fileprivate func chooseSubtitle() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["srt", "vtt", "webvtt"].compactMap { UTType(filenameExtension: $0) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.closed, response == .OK, let url = panel.url else { return }
            if !self.adjacent.contains(url) { self.adjacent.append(url) }
            self.setSubtitle(.external(url))
        }
    }

    fileprivate func setSubtitle(_ choice: Caption) {
        loading?.cancel()
        subtitle = choice
        captions = nil
        updateText()
        guard choice != .off else { return }
        loading = Task { [weak self, file, ffmpeg] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> MovieCaptions? in
                switch choice {
                case .off: return nil
                case .embedded(let id): return try? MovieInfo.captions(file, ffmpeg: ffmpeg, stream: id)
                case .external(let url): return try? MovieCaptions(file: url)
                }
            }.value
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.captions = loaded
            if loaded == nil {
                self.subtitle = .off
                self.warning = L("Cannot read these subtitles.")
            }
            self.updateText()
        }
    }

    private func updateText() {
        let label = captions?.text(at: player?.currentTime ?? 0, offset: offset)
        if label != text { text = label }
    }

    func windowWillClose(_ notification: Notification) {
        // Detach first, so that programmatic closure on queue advance never
        // stops the incoming voice.
        let owner = player
        dismiss()
        owner?.closedMovie(self)
    }

    func dismiss() {
        guard !closed else { return }
        closed = true
        loading?.cancel()
        timer?.invalidate()
        if let frames { Task { await frames.close() } }
        self.frames = nil
        surface.layer?.contents = nil
        window?.delegate = nil
        window?.contentView = nil
        window?.orderOut(nil)
        window = nil
    }
}

private struct MovieSurface: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct MovieView: View {
    @ObservedObject var movie: MovieWindow
    @ObservedObject var player: Player
    @State private var seeking: Double?

    var body: some View {
        VStack(spacing: 0) {
            MovieSurface(view: movie.surface)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .overlay(alignment: .bottom) {
                    if let text = movie.text {
                        Text(verbatim: text).font(.system(size: movie.fontSize, weight: .medium))
                            .foregroundStyle(.white).multilineTextAlignment(.center)
                            .padding(6).background(.black.opacity(0.75)).padding()
                    }
                }
                .overlay(alignment: .top) {
                    if let warning = movie.warning {
                        Button { movie.warning = nil } label: {
                            Label(warning, systemImage: "xmark.circle")
                        }.padding()
                    }
                }
                .onTapGesture(count: 2) { movie.fullScreen() }
            HStack(spacing: 12) {
                Button(action: player.previous) { Image(systemName: "backward.end.fill") }.help(L("Previous"))
                Button(action: player.toggle) { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill") }
                    .help(player.isPlaying ? L("Pause") : L("Play"))
                Button(action: player.next) { Image(systemName: "forward.end.fill") }.help(L("Next"))
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let now = seeking ?? player.currentTime
                    Text(Player.clock(now)).monospacedDigit()
                    Slider(value: Binding(get: { now }, set: { seeking = $0 }),
                           in: 0...max(0.01, movie.info.duration)) { active in
                        if !active, let target = seeking { player.seek(to: target); seeking = nil }
                    }.disabled(player.isLoading)
                    Text(Player.clock(movie.info.duration)).monospacedDigit()
                }
                Menu {
                    Picker(L("Audio track"), selection: Binding(get: { movie.selected }, set: {
                        if let id = $0 { movie.chooseAudio(id) }
                    })) {
                        ForEach(Array(movie.info.audio.enumerated()), id: \.element.id) { index, stream in
                            Text(verbatim: stream.label(number: index + 1)).tag(Optional(stream.id))
                        }
                    }.pickerStyle(.inline)
                } label: { Image(systemName: "waveform") }
                    .disabled(movie.info.audio.isEmpty || player.isLoading)
                    .help(L("Audio track"))
                Menu {
                    Picker(L("Subtitles"), selection: Binding(get: { movie.subtitle }, set: movie.setSubtitle)) {
                        Text(L("Off")).tag(MovieWindow.Caption.off)
                        ForEach(Array(movie.info.subtitles.enumerated()), id: \.element.id) { index, stream in
                            Text(verbatim: stream.label(number: index + 1)).tag(MovieWindow.Caption.embedded(stream.id))
                        }
                        ForEach(movie.adjacent, id: \.self) { url in
                            Text(verbatim: url.lastPathComponent).tag(MovieWindow.Caption.external(url))
                        }
                    }.pickerStyle(.inline)
                    Button(L("Open subtitles…"), action: movie.chooseSubtitle)
                    Divider()
                    Menu(L("Subtitle delay") + String(format: " (%+.1f s)", movie.offset)) {
                        Button("−0.5 s") { movie.offset -= 0.5 }
                        Button("0 s") { movie.offset = 0 }
                        Button("+0.5 s") { movie.offset += 0.5 }
                    }
                    Picker(L("Subtitle size"), selection: $movie.fontSize) {
                        ForEach([18, 22, 26, 32, 40, 48], id: \.self) { size in
                            Text("\(size) pt").tag(Double(size))
                        }
                    }
                } label: { Image(systemName: "captions.bubble") }.help(L("Subtitles"))
                Button(action: movie.fullScreen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }.help(L("Full screen"))
            }
            .buttonStyle(.borderless).menuStyle(.borderlessButton).menuIndicator(.hidden)
            .padding()
        }
    }
}

#if DEBUG
extension MovieWindow {
    /// End-to-end test for scripts/test-media.sh. Only run with a temporary
    /// data directory, a separate defaults domain and generated files.
    static func checkPlayback(folder: URL, player: Player) async -> Bool {
        func check(_ name: String, _ test: () -> Bool) async -> Bool {
            for _ in 0..<50 {
                if test() { print("media: OK", name); return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            print("media: failed", name, player.debugLevel, player.error ?? "")
            return false
        }
        let files = ["test.mp4", "music.webm", "test.mkv"].map { folder.appendingPathComponent($0) }
        let batch = await OpenedBatch.expand(files)
        guard batch.tracks.map(\.url) == files, batch.tracks.map(\.isVideo) == [true, false, true] else {
            print("media: unexpected selection", batch.tracks.map(\.isVideo))
            return false
        }
        player.volume = 0
        player.openFiles(batch.tracks)
        func visible() -> MovieWindow? {
            NSApp.windows.compactMap { $0.delegate as? MovieWindow }.first { $0.window?.isVisible == true }
        }
        guard await check("MP4", { visible()?.surface.layer?.contents != nil && player.isPlaying }),
              let first = visible() else { return false }
        player.toggle()
        player.seek(to: 1)
        guard await check("paused seek", { !player.isPlaying && abs(player.currentTime - 1) < 0.1 }) else { return false }
        first.chooseAudio(2)
        guard await check("second track", {
            !player.isLoading && first.selected == 2 && !player.isPlaying && abs(player.currentTime - 1) < 0.1
        }) else { return false }
        first.setSubtitle(.embedded(4))
        guard await check("embedded captions", { first.text == "Blue & gold" }) else { return false }
        first.setSubtitle(.off)
        guard first.text == nil else { return false }
        first.setSubtitle(.external(folder.appendingPathComponent("side.srt")))
        guard await check("sidecar", { first.text == "Blue & gold" }) else { return false }
        player.toggle()
        player.seek(to: 3.5)
        guard await check("advance to music", {
            visible() == nil && player.current?.url == files[1] && player.isPlaying
        }) else { return false }
        player.next()
        guard await check("MKV", { visible()?.surface.layer?.contents != nil && player.isPlaying }) else { return false }
        visible()?.window?.performClose(nil)
        return await check("close retains queue") { visible() == nil && !player.isPlaying && player.queue.count == 3 }
    }
}
#endif
