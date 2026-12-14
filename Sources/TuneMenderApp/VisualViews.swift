import SwiftUI
import AppKit
import TuneMenderCore

/// The shape of the track as its progress bar: what was played in the colour of the app, the rest dimmed.
/// It is clicked and dragged like the plain bar it replaces.
struct OutlineScrubber: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var playhead: Playhead
    let outline: [Float]
    var height: CGFloat = 26
    @State private var hovered = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let fraction = playhead.duration > 0 ? min(max(playhead.position / playhead.duration, 0), 1) : 0
            Canvas { context, size in
                // One bar every three points; each takes the loudest slice it covers.
                let step: CGFloat = 3
                let count = max(1, Int(size.width / step))
                let loudest = max(outline.max() ?? 1, 0.05)
                for bar in 0..<count {
                    let from = bar * outline.count / count, to = max(from + 1, (bar + 1) * outline.count / count)
                    var level: Float = 0
                    for index in from..<min(to, outline.count) { level = max(level, outline[index]) }
                    let tall = max(2, CGFloat(level / loudest) * size.height)
                    let x = CGFloat(bar) * step
                    let rect = CGRect(x: x, y: (size.height - tall) / 2, width: step - 1, height: tall)
                    let played = x / size.width < fraction
                    context.fill(Path(roundedRect: rect, cornerRadius: 1),
                                 with: .color(played ? Color.brand : Color.primary.opacity(hovered || dragging ? 0.32 : 0.22)))
                }
            }
            .overlay(alignment: .leading) {
                // The line follows the sound itself, at the pace of the screen: it glides instead of
                // jumping each time the clock of the player ticks.
                TimelineView(.animation(paused: !player.isPlaying || dragging)) { _ in
                    Rectangle().fill(.white).frame(width: 2).shadow(color: .black.opacity(0.5), radius: 2)
                        .offset(x: width * (dragging || !player.isPlaying ? fraction : player.liveFraction(dragging: dragging)) - 1).opacity(hovered || dragging ? 1 : 0)
                }
            }
            .overlay(alignment: .leading) {
                // The passage of the loop: two thin marks, and the zone between them lightly tinted.
                LoopMarks(start: player.loop.start, end: player.loop.end, duration: playhead.duration)
            }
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
        }
        .frame(height: height)
    }
}

/// Where A and B are, and the passage between them: two thin lines over a light wash.
private struct LoopMarks: View {
    let start: Double?
    let end: Double?
    let duration: Double

    var body: some View {
        GeometryReader { geometry in
            if let start = start, duration > 0 {
                let width = geometry.size.width
                let a = min(max(start / duration, 0), 1) * width
                let b = end.map { min(max($0 / duration, 0), 1) * width }
                ZStack(alignment: .leading) {
                    if let b {
                        Rectangle().fill(Color.brand.opacity(0.16))
                            .frame(width: max(0, b - a), height: geometry.size.height)
                            .offset(x: a)
                    }
                    Rectangle().fill(Color.brand.opacity(0.85))
                        .frame(width: 1, height: geometry.size.height)
                        .offset(x: a)
                    if let b {
                        Rectangle().fill(Color.brand.opacity(0.85))
                            .frame(width: 1, height: geometry.size.height)
                            .offset(x: b)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The player shown large: the cover, the shape of the track, a scene, the list being played.
struct NowPlayingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    @State private var showsQueue = false

    var body: some View {
        if let track = player.current {
            let cover = player.coverShown(model.thumbnails)
            GeometryReader { geometry in
                ZStack {
                    // The scene is the page itself; what is said of the track is written over it,
                    // as in full screen.
                    Color.black
                    // The choice of scenes covers it: nothing of the scene behind needs to be drawn.
                    PlayingScene(covered: visual.picker || visual.stage)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { visual.setStage(true) }
                    // Darker at the top and at the bottom, where the words are.
                    LinearGradient(stops: [.init(color: .black.opacity(0.3 + 0.4 * visual.dim), location: 0), .init(color: .clear, location: 0.22),
                                           .init(color: .clear, location: 0.55), .init(color: .black.opacity(0.5 + 0.45 * visual.dim), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            BackLink(title: L("Now playing"), large: true) { visual.expanded = false }
                                .help(L("Close the large player (V)"))
                            Spacer()
                            SceneControls(fullScreen: false)
                        }
                        HStack(alignment: .bottom, spacing: 22) {
                            VStack(alignment: .leading) {
                                Spacer(minLength: 0)
                                HStack(spacing: 16) {
                                    CoverThumbnail(image: cover, side: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .shadow(color: .black.opacity(0.6), radius: 12, y: 6)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                                            .font(.system(size: 26, weight: .bold)).lineLimit(2)
                                        if !track.artist.isEmpty { Text(track.artist).font(.title3).opacity(0.85).lineLimit(1) }
                                        if !player.albumName.isEmpty { Text(player.albumName).font(.callout).opacity(0.6).lineLimit(1) }
                                        // What the file is made of, under the artist and the album.
                                        Text(TrackFacts.text(track, rate: player.playingRate, speed: player.shaping.speed))
                                            .font(.callout).opacity(0.6).lineLimit(1)
                                    }
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.8), radius: 6)
                                    Spacer(minLength: 0)
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        // The controls of the player are here, on the scene: the bar below is put away.
                        HStack(spacing: 16) {
                            if !model.isBusy { Transport() }
                            VStack(spacing: 4) {
                                // Flat while the shape of a new track is being read: nothing moves on the page.
                                OutlineScrubber(outline: visual.outline ?? Visual.flat, height: 56)
                                    .help(L("← and →: 5 seconds back or forward"))
                                PlayerClocks()
                            }
                            if !model.isBusy {
                                HStack(spacing: 2) {
                                    PlayerVolume()
                                    SleepButton()
                                    LoopButton()
                                    LyricsButton()
                                    EqualiserButton()
                                    PlayerButton(icon: "waveform", tint: .brand, help: L("Close the large player (V)")) { visual.expanded = false }
                                    // The list over the scene is shown and hidden; in a narrow window it is under the button.
                                    let floats = geometry.size.width >= 720
                                    PlayerButton(icon: "list.bullet", tint: (floats ? visual.queueShown : showsQueue) ? .brand : .primary, help: L("List of the tracks being played (⌘L)")) {
                                        if floats { visual.queueShown.toggle() } else { showsQueue.toggle() }
                                    }
                                        .keyboardShortcut("l")
                                        .popover(isPresented: $showsQueue, arrowEdge: .top) { Group {
                                            QueueList(shown: $showsQueue).environmentObject(player)
                                        }.focusEffectDisabled() }
                                    PlayerButton(icon: "xmark", size: 12, tint: .secondary, help: L("Stop playback")) { player.stop() }
                                }
                            }
                        }
                    }
                    .padding(24)
                    // The list floats over the scene when the window is wide enough; it is behind a button otherwise.
                    .overlay {
                        if geometry.size.width >= 720, visual.queueShown {
                            FloatingQueue(page: CGSize(width: geometry.size.width, height: geometry.size.height + geometry.safeAreaInsets.top), top: geometry.safeAreaInsets.top)
                        }
                    }
                    // The words stay under the buttons of the window.
                    .padding(.top, max(0, geometry.safeAreaInsets.top - 14))
                    .environment(\.colorScheme, .dark)
                }
                .coordinateSpace(name: "page")
                // The scene goes up to the top of the window: no bar, no title over it.
                .ignoresSafeArea(.container, edges: .top)
            }
            .toolbarBackground(.hidden, for: .windowToolbar)
            .modifier(WithoutTitle())
            // The choice of scenes covers the page, as it covers the full screen.
            .overlay { if visual.picker, !visual.stage { ScenePicker().transition(.opacity) } }
            .animation(.easeInOut(duration: 0.2), value: visual.picker)
            .onAppear { visual.watch(true) }
            .onDisappear { visual.watch(false); if !visual.stage { visual.picker = false } }
        }
    }
}

/// The list of the tracks over the scene: dragged by its title, resized by any of its edges, and
/// it remembers where it was left. A double click on the title puts it back. Two buttons send it
/// to a window of its own and hide it.
private struct FloatingQueue: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    let page: CGSize
    let top: CGFloat
    @AppStorage("queueLeft") private var left = -1.0
    @AppStorage("queueTop") private var upper = -1.0
    @AppStorage("queueWidth") private var width = 380.0
    @AppStorage("queueHeight") private var height = 0.0
    @State private var start: CGRect?
    @State private var hovered = false

    /// Where the list is, kept inside the page whatever was stored and whatever the window became.
    private var frame: CGRect {
        // Until it is moved, the list leaves the title of the track readable in a narrow window.
        let most = left < 0 ? max(260, page.width * 0.33) : page.width - 16
        let w = min(max(width, 260), most)
        let wanted = height > 0 ? height : min(CGFloat(player.queue.count) * 44 + 60, 460)
        let h = min(max(wanted, 150), page.height - top - 16)
        let x = left < 0 ? page.width - 24 - w : left
        let y = upper < 0 ? page.height - 130 - h : upper
        return CGRect(x: min(max(x, 8), page.width - w - 8), y: min(max(y, top + 8), page.height - h - 8), width: w, height: h)
    }

    /// A strip along an edge, or a square at a corner, that resizes the list: `x` and `y` say which
    /// sides it moves, -1 the left or the top, 1 the right or the bottom.
    private func grip(_ x: Int, _ y: Int, in frame: CGRect) -> some View {
        let cursor: NSCursor = y == 0 ? .resizeLeftRight : x == 0 ? .resizeUpDown : .crosshair
        return Color.clear
            .frame(width: x == 0 ? nil : (y == 0 ? 7 : 14), height: y == 0 ? nil : (x == 0 ? 7 : 14))
            .frame(maxWidth: x == 0 ? .infinity : nil, maxHeight: y == 0 ? .infinity : nil)
            .padding(.horizontal, x == 0 ? 14 : 0).padding(.vertical, y == 0 ? 14 : 0)
            .contentShape(Rectangle())
            .onHover { inside in if inside { cursor.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(coordinateSpace: .named("page"))
                .onChanged { drag in
                    let from = start ?? frame
                    start = from
                    var minX = from.minX, maxX = from.maxX, minY = from.minY, maxY = from.maxY
                    if x < 0 { minX = max(8, min(from.minX + drag.translation.width, from.maxX - 260)) }
                    if x > 0 { maxX = min(page.width - 8, max(from.maxX + drag.translation.width, from.minX + 260)) }
                    if y < 0 { minY = max(top + 8, min(from.minY + drag.translation.height, from.maxY - 150)) }
                    if y > 0 { maxY = min(page.height - 8, max(from.maxY + drag.translation.height, from.minY + 150)) }
                    left = minX; upper = minY; width = maxX - minX; height = maxY - minY
                }
                .onEnded { _ in start = nil })
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: Alignment(horizontal: x < 0 ? .leading : x > 0 ? .trailing : .center, vertical: y < 0 ? .top : y > 0 ? .bottom : .center))
    }

    var body: some View {
        let frame = frame
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        QueueList(shown: .constant(true), size: frame.size, reserved: 62)
            .background(.black.opacity(0.1 + 0.85 * visual.dim), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(hovered ? 0.3 : 0.1)) }
            // The title is the handle.
            .overlay(alignment: .top) {
                Color.clear.frame(height: 40).contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .named("page"))
                        .onChanged { drag in
                            let from = start ?? frame
                            start = from
                            left = from.minX + drag.translation.width
                            upper = from.minY + drag.translation.height
                        }
                        .onEnded { _ in start = nil; left = self.frame.minX; upper = self.frame.minY })
                    .onTapGesture(count: 2) { left = -1; upper = -1; width = 380; height = 0 }
                    .help(L("Drag to move the list; double-click to put it back"))
            }
            .overlay(alignment: .topTrailing) {
                CoverButton(symbol: "xmark", side: 24) { visual.queueShown = false }
                    .help(L("Hide the list"))
                    .padding(.top, 8).padding(.trailing, 10)
            }
            // Every edge and every corner resizes.
            .overlay {
                ZStack {
                    ForEach([-1, 0, 1], id: \.self) { x in
                        ForEach([-1, 0, 1], id: \.self) { y in
                            if x != 0 || y != 0 { grip(x, y, in: frame) }
                        }
                    }
                }
            }
            .onHover { hovered = $0 }
            .position(x: frame.midX, y: frame.midY)
    }
}

/// Takes the title of the window away from over the page, where the system knows how to.
private struct WithoutTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// The name of the scene, which opens the choice of scenes, and the way in or out of full screen.
struct SceneControls: View {
    @EnvironmentObject var visual: Visual
    let fullScreen: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !fullScreen {
                // How dark the list and the words are over the scene: some scenes are bright.
                HStack(spacing: 6) {
                    Image(systemName: "circle.lefthalf.filled").font(.callout)
                    Slider(value: $visual.dim, in: 0...1).controlSize(.mini).frame(width: 84)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(.black.opacity(0.5), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
                .help(L("Darken the list over the visualization"))
            }
            // One scene back or forward without opening the whole choice.
            CoverButton(symbol: "chevron.left", side: 30) { visual.step(-1) }
                .help(L("Previous visualization") + (fullScreen ? " (↑)" : " (⌘←)"))
            CoverButton(symbol: "chevron.right", side: 30) { visual.step(1) }
                .help(L("Next visualization") + (fullScreen ? " (↓)" : " (⌘→)"))
            Button { visual.picker = true } label: {
                Label(visual.currentTitle, systemImage: "square.grid.2x2.fill").font(.callout.weight(.medium)).lineLimit(1)
                    .foregroundStyle(.white)
                    // One width for every name: the buttons beside it stay where they are from scene to scene.
                    .frame(width: 130, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.5), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.15)) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(visual.currentTitle + " · " + L("Choose the visualization (S)"))
            CoverButton(symbol: "rectangle.on.rectangle", side: 30) { visual.newPanel() }.help(L("New panel (⇧P)"))
            if fullScreen {
                CoverButton(symbol: "arrow.down.right.and.arrow.up.left", side: 34) { visual.setStage(false) }.help(L("Leave full screen (Esc)"))
            } else {
                CoverButton(symbol: "arrow.up.left.and.arrow.down.right", side: 34) { visual.setStage(true) }.help(L("Full screen (F)"))
            }
        }
    }
}

/// A scene over the whole window: what is played shows for a moment, then leaves the picture alone.
struct VisualStage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual
    /// Raised by the pointer and by a new track; the words fade when it has not changed for a while.
    @State private var stirred = 0
    @State private var shown = true

    var body: some View {
        ZStack {
            Color.black
            // Open over it, the choice of scenes holds the scene still: the grid takes the frame time.
            PlayingScene(guarded: true, covered: visual.picker)
                .contentShape(Rectangle())
                // Two clicks leave the full screen, as two clicks on the scene of the large player enter it.
                .onTapGesture(count: 2) { visual.setStage(false) }
                .onTapGesture { if visual.picker { visual.picker = false } else { visual.step(1) } }
            if visual.picker { ScenePicker() }
            overlay.opacity(shown && !visual.picker ? 1 : 0)
            if let notice = visual.notice, !visual.picker, visual.external.flash == nil {
                Text(notice).font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.black.opacity(0.55), in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 28)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.4), value: shown)
        .animation(.easeInOut(duration: 0.25), value: visual.notice)
        .animation(.easeInOut(duration: 0.2), value: visual.picker)
        .onContinuousHover { phase in if case .active = phase { stirred += 1 } }
        .onChange(of: player.index) { _, _ in stirred += 1 }
        .task(id: stirred) {
            shown = true
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            shown = false
            if !visual.picker { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        .onAppear { visual.watch(true) }
        .onDisappear { visual.watch(false) }
    }

    private var overlay: some View {
        VStack {
            HStack(spacing: 8) {
                Spacer()
                SceneControls(fullScreen: true)
            }
            Spacer()
            if let track = player.current {
                let cover = player.coverShown(model.thumbnails)
                HStack(spacing: 16) {
                    CoverThumbnail(image: cover, side: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.6), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                            .font(.system(size: 26, weight: .bold)).lineLimit(1)
                        Text([track.artist, player.albumName].filter { !$0.isEmpty }.joined(separator: " — "))
                            .font(.title3).opacity(0.8).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.8), radius: 6)
                    Spacer()
                }
            }
        }
        .padding(28)
        .allowsHitTesting(shown)
    }
}

/// Browsing the tabs never changes the player. A panel sees only the native scenes.
struct ScenePicker: View {
    @EnvironmentObject var visual: Visual
    @State private var search = ""
    @State private var browsing: VisualEngine?
    @State private var submitted: String?
    /// In a panel: the scene it shows, what to do with the one picked, and how to close the choice.
    /// Left out, the choice is that of the player.
    var current: String? = nil
    var pick: ((String) -> Void)? = nil
    var close: (() -> Void)? = nil
    /// In a panel in a window of its own: its header moves that window, as the panel's bar does.
    var movesWindow = false

    private var engine: VisualEngine {
        let wanted = browsing ?? visual.external.engine
        return pick == nil && visual.external.offers(wanted) ? wanted : .native
    }

    private var nativeSelection: String? {
        if pick != nil { return current }
        return visual.external.engine == .native ? visual.scene(nil)?.id : nil
    }

    var body: some View {
        // A small panel (down to 240 × 135): narrower margins, the title above the search, smaller tiles,
        // so that nothing spills out of the window.
        GeometryReader { proxy in
            content(narrow: proxy.size.width < 560, tiny: proxy.size.height < 300)
        }
    }

    private func content(narrow: Bool, tiny: Bool) -> some View {
        let margin: CGFloat = narrow ? 14 : 40
        let closeButton = CoverButton(symbol: "xmark", side: 30) { if let close { close() } else { visual.picker = false } }.help(L("Close"))
        let searchField = SearchField(text: $search, prompt: L("Search"), focusOnAppear: true) { query in
            if engine != .native, !query.isEmpty { submitted = query }
        }
        return VStack(spacing: 0) {
            // How scenes follow one another, decided where they are chosen.
            VStack(alignment: .leading, spacing: narrow ? 8 : 14) {
                if narrow {
                    HStack {
                        Text(L("Choose the visualization")).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        closeButton
                    }
                    searchField.frame(maxWidth: .infinity)
                } else {
                    HStack {
                        Text(L("Choose the visualization")).font(.title2.weight(.bold))
                        Spacer()
                        searchField.frame(width: 240)
                        closeButton
                    }
                }
                // One row of choices, the one in force lit: nothing to unfold.
                if pick == nil, !tiny {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { Text(L("Change of visualization")).font(.callout).opacity(0.7); cycles; order }
                        VStack(alignment: .leading, spacing: 8) { cycles; order }
                    }
                }
                if pick == nil, visual.external.available {
                    EngineTabs(external: visual.external, browsing: engine) { browsing = $0 }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, margin).padding(.top, narrow ? 10 : 28).padding(.bottom, 6)
            .environment(\.colorScheme, .dark)
            .background { if movesWindow { WindowMover() } }
            ScrollView {
                if engine == .native {
                    nativeTiles(narrow: narrow)
                        .padding(.horizontal, margin).padding(.vertical, narrow ? 10 : 20)
                } else {
                    PresetList(engine: engine, search: $search, submitted: $submitted)
                        .padding(.horizontal, margin).padding(.vertical, narrow ? 10 : 20)
                }
            }
            .id(engine)
            .onChange(of: engine) { _, _ in submitted = nil }
            .onChange(of: search) { _, query in if query != submitted { submitted = nil } }
        }
        // Nearly solid: the buttons of the page under it must not read through the search field.
        .background(.black.opacity(0.96))
    }

    private func nativeTiles(narrow: Bool) -> some View {
        let found = SceneFile.matching(search, in: visual.offered)
        let selected = nativeSelection
        return Group {
            if found.isEmpty {
                EmptyState(symbol: "magnifyingglass", title: L("Nothing matches “%@”.", search), actionTitle: L("Clear the search")) { search = "" }
                    .padding(.top, 60)
                    .environment(\.colorScheme, .dark)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 150 : 200, maximum: 300), spacing: narrow ? 10 : 18)], spacing: narrow ? 10 : 18) {
                ForEach(found) { item in
                    SceneTile(scene: item, chosen: item.id == selected) {
                        if let pick { pick(item.id) } else {
                            visual.show(item.id)
                            visual.picker = false
                        }
                    }
                }
            }
        }
    }

    private var cycles: some View {
        HStack(spacing: 2) {
            ForEach(SceneCycle.allCases, id: \.self) { choice in
                let chosen = visual.cycle == choice
                Button { visual.cycle = choice } label: {
                    Text(choice.title).font(.callout.weight(chosen ? .semibold : .regular)).lineLimit(1).fixedSize()
                        .foregroundStyle(.white.opacity(chosen ? 1 : 0.75))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(chosen ? Color.brand : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.white.opacity(0.1), in: Capsule())
        .animation(.easeOut(duration: 0.15), value: visual.cycle)
    }

    private var order: some View {
        let on = visual.shuffles && visual.cycle != .never
        return Button { visual.shuffles.toggle() } label: {
            Label(L("In a random order"), systemImage: "shuffle").font(.callout.weight(on ? .semibold : .regular)).lineLimit(1).fixedSize()
                .foregroundStyle(.white.opacity(on ? 1 : 0.75))
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(on ? Color.brand : .white.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(visual.cycle == .never).opacity(visual.cycle == .never ? 0.4 : 1)
    }
}

/// The scenes in the settings: which ones are offered, how they follow one another, how to add one.
struct VisualSettings: View {
    @EnvironmentObject var visual: Visual

    var body: some View {
        GeometryReader { area in
            settings(viewport: area.size)
        }
    }

    private func settings(viewport: CGSize) -> some View {
        ScrollViewReader { proxy in
        Form {
            EngineSettings()
            Section {
                Picker(L("Change of visualization"), selection: $visual.cycle) {
                    ForEach(SceneCycle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if visual.cycle != .never { Toggle(L("In a random order"), isOn: $visual.shuffles) }
            } footer: {
                note(L("While a track plays: V opens the large player, F the full screen. In full screen, S shows every visualization, the up and down arrows go from one to the next, Escape leaves."))
            }
            Section {
                SceneBrowser(viewport: viewport)
                    .id("visualizations")
            } header: { Text(L("Visualizations")) }
            if !visual.failures.isEmpty {
                Section {
                    ForEach(visual.failures, id: \.url) { failure in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(failure.url.lastPathComponent, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(failure.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                } header: { Text(L("Files set aside")) }
            }
            Section {
                HStack {
                    Button { Visual.openFolder() } label: { Label(L("Open the folder of visualizations"), systemImage: "folder") }
                    Button { restoreVisualizations() } label: { Label(L("Restore the supplied visualizations"), systemImage: "arrow.counterclockwise") }
                    Button { Visual.openGuide() } label: { Label(L("Write a visualization"), systemImage: "book") }
                    Spacer()
                }
            } header: { Text(L("Add your own")) } footer: {
                note(L("A visualization is one text file ending in .tmviz, dropped in this folder: it shows up here at once, and again each time it is saved. It only draws: it cannot read your files nor reach the network."))
            }
            // After the visualizations, in the same form: the skins of the detached player.
            ClassicSkinSettings()
                .id(Self.classicSkins)
        }
        .coordinateSpace(name: "visual-form")
        #if DEBUG
        .onReceive(DebugScript.sceneSettings) { command in
            if command.0 == "settings.scroll" { proxy.scrollTo("visualizations", anchor: .top) }
        }
        #endif
        .onAppear {
            visual.watch(true)
            // Opened from a Classic window or after an import: straight to the skins.
            if visual.classicSettingsAsked > visual.classicSettingsShown {
                visual.classicSettingsShown = visual.classicSettingsAsked
                let anchor = visual.takeClassicSettingsAnchor()
                DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) }
            }
        }
        .onChange(of: visual.classicSettingsAsked) { _, asked in
            visual.classicSettingsShown = asked
            let anchor = visual.takeClassicSettingsAnchor()
            withAnimation { proxy.scrollTo(anchor, anchor: .top) }
        }
        .onDisappear { visual.watch(false) }
        }
    }

    private static let classicSkins = "classic-skins"

    /// Puts the supplied visualizations back. When some files of the folder differ from them, one
    /// confirmation first; "Keep mine" restores only the missing ones.
    private func restoreVisualizations() {
        let changed = Visual.changedSupplied()
        guard !changed.isEmpty else {
            visual.restoreSupplied(replacingChanged: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("Restore the supplied visualizations")
        alert.informativeText = L("%@ files you changed will be replaced.", "\(changed.count)")
        alert.addButton(withTitle: L("Replace"))
        alert.addButton(withTitle: L("Keep mine"))
        alert.addButton(withTitle: L("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: visual.restoreSupplied(replacingChanged: true)
        case .alertSecondButtonReturn: visual.restoreSupplied(replacingChanged: false)
        default: return
        }
    }
}

/// One preview above the independently scrolling list. Only a listed scene can be previewed.
private struct SceneBrowser: View {
    @EnvironmentObject private var visual: Visual
    let viewport: CGSize
    @State private var search = ""
    @State private var hovered: String?
    @State private var lastHover: String?
    @State private var onScreen = false
    @State private var inFrame = false
    @State private var displayed = false

    private func selection(in list: [SceneFile]) -> SceneFile? {
        if let id = hovered ?? lastHover, let item = list.first(where: { $0.id == id }) { return item }
        let current = visual.scene(nil)?.id
        return list.first { $0.id == current } ?? list.first
    }

    private func hover(_ id: String, entered: Bool) {
        if entered {
            hovered = id
            lastHover = id
        } else if hovered == id {
            hovered = nil
        }
    }

    var body: some View {
        let list = SceneFile.matching(search, in: visual.scenes)
        let selected = selection(in: list)
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                preview(selected)
                    .frame(width: 320, height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onGeometryChange(for: Bool.self) { geometry in
                        geometry.frame(in: .named("visual-form")).intersects(CGRect(origin: .zero, size: viewport))
                    } action: { inFrame = $0 }
                VStack(alignment: .leading, spacing: 8) {
                    SearchField(text: $search, prompt: L("Search"))
                    Text(list.count == 1 ? L("%@ visualization", "1") : L("%@ visualizations", String(list.count)))
                        .font(.callout).foregroundStyle(.secondary)
                    if let selected {
                        Text(selected.name).font(.headline).lineLimit(2)
                        Text(selected.summary).font(.callout).foregroundStyle(.secondary).lineLimit(5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 180, alignment: .top)
            .padding(.vertical, 10)
            Divider()
            rows(list)
                .frame(height: max(300, viewport.height - 260))
        }
        .background(HostWindowProbe { onScreen = $0 })
        .onAppear { displayed = true }
        .onDisappear { displayed = false }
        .onChange(of: list.map(\.id)) { _, ids in
            if let lastHover, !ids.contains(lastHover) { self.lastHover = nil; hovered = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard note.object as? NSWindow === SettingsView.window else { return }
            search = ""; hovered = nil; lastHover = nil
        }
        #if DEBUG
        .onReceive(DebugScript.sceneSettings) { command in
            let (name, value) = command
            if name == "settings.search" { search = value }
            if name == "settings.hover", list.contains(where: { $0.id == value }) { hover(value, entered: true) }
            let matches = SceneFile.matching(search, in: visual.scenes)
            let id = selection(in: matches)?.id
            print("DO \(name) rows \(matches.count) preview \(id ?? "-") refused \(id.flatMap { visual.refused[$0] } != nil) page \(displayed) window \(onScreen) inFrame \(inFrame)")
        }
        #endif
    }

    @ViewBuilder private func preview(_ scene: SceneFile?) -> some View {
        if let scene {
            if let error = visual.refused[scene.id] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(scene.name).font(.headline)
                    SceneRefusal(message: error)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if displayed && onScreen {
                // AppKit can reuse the settings window after closing it. Its old Metal view
                // no longer receives frames, so keep the surface only while the host is visible.
                SceneView(scene: scene.id, framesPerSecond: 30, small: true, paused: !inFrame, fades: false)
                    .allowsHitTesting(false)
            } else {
                Color.clear
            }
        } else {
            Color.clear
        }
    }

    private func rows(_ list: [SceneFile]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if list.isEmpty {
                        HStack {
                            Text(L("Nothing matches “%@”.", search)).lineLimit(1)
                            Button(L("Clear the search")) { search = "" }
                        }.padding(.vertical)
                    }
                    ForEach(list) { scene in
                        SceneRow(scene: scene)
                            .padding(.vertical, 10).padding(.horizontal, 6)
                            .background(hovered == scene.id ? Color.primary.opacity(0.05) : .clear)
                            .contentShape(Rectangle())
                            .onHover { hover(scene.id, entered: $0) }
                            .onDisappear { hover(scene.id, entered: false) }
                            .overlay(alignment: .bottom) { Divider() }
                            .id(scene.id)
                    }
                }
            }
            .onChange(of: search) { _, _ in
                if let first = list.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            #if DEBUG
            .onReceive(DebugScript.sceneSettings) { command in
                if command.0 == "settings.scrollto" { proxy.scrollTo(command.1, anchor: .center) }
            }
            #endif
        }
    }
}

private struct SceneRefusal: View {
    let message: String

    var body: some View {
        Label(L("This visualization has an error and is not offered:"), systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
        Text(message).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
    }
}

private struct SceneRow: View {
    @EnvironmentObject var visual: Visual
    let scene: SceneFile
    @State private var deleting = false

    var body: some View {
        let refusal = visual.refused[scene.id]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(scene.name).fontWeight(.medium)
                        Text(scene.supplied ? L("Supplied") : L("Added")).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((scene.supplied ? Color.primary.opacity(0.12) : Color.brand.opacity(0.25)), in: Capsule())
                    }
                    if !scene.summary.isEmpty { Text(scene.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    SceneCredit(scene: scene)
                }
                Spacer()
                if refusal == nil, !visual.hidden.contains(scene.id) {
                    if visual.external.engine == .native, visual.scene(nil)?.id == scene.id {
                        Image(systemName: "checkmark").foregroundStyle(Color.brand)
                            .accessibilityLabel(L("In use now"))
                    } else {
                        EngineButton { visual.show(scene.id) } label: { Text(L("Use")) }
                            .help(L("Choose the visualization") + " · " + scene.name)
                    }
                }
                Menu {
                    Button(L("Show the file")) { NSWorkspace.shared.activateFileViewerSelecting([scene.url]) }
                    Button(L("Duplicate to modify")) { visual.duplicate(scene) }
                    Button(L("Save a copy…")) { visual.saveCopy(of: scene) }
                    if visual.isEditable(scene) {
                        Divider()
                        Button(L("Add an image…")) { visual.addImage(to: scene) }.disabled(scene.images.count >= SceneFile.mostImages)
                        ForEach(scene.images, id: \.name) { picture in
                            Button(L("Remove the image “%@”", picture.name)) { visual.removeImage(picture.name, from: scene) }
                        }
                        Divider()
                        Button(L("Delete this visualization…"), role: .destructive) { deleting = true }
                    }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .confirmationDialog(L("Delete the visualization “%@”?", scene.name), isPresented: $deleting) {
                    Button(L("Delete"), role: .destructive) { visual.delete(scene) }
                    Button(L("Cancel"), role: .cancel) {}
                } message: { Text(L("Its file goes to the Trash.")) }
                Toggle("", isOn: Binding(get: { !visual.hidden.contains(scene.id) },
                                         set: { on in if on { visual.hidden.remove(scene.id) } else { visual.hidden.insert(scene.id) } }))
                    .labelsHidden().toggleStyle(.switch).disabled(refusal != nil)
            }
            if let refusal {
                SceneRefusal(message: refusal)
            }
        }
    }
}

/// What the header of a scene says of its edition: author, version and day, then its terms and its page.
struct SceneCredit: View {
    let scene: SceneFile

    var body: some View {
        if !scene.credit.isEmpty || !scene.license.isEmpty || scene.link != nil || !scene.images.isEmpty {
            HStack(spacing: 8) {
                if !scene.credit.isEmpty { Text(scene.credit).lineLimit(1) }
                if !scene.license.isEmpty { Text(scene.license).lineLimit(1).padding(.horizontal, 5).padding(.vertical, 1).background(Color.primary.opacity(0.10), in: Capsule()) }
                if !scene.images.isEmpty {
                    Label("\(scene.images.count) · " + ByteCountFormatter.string(fromByteCount: Int64(scene.images.reduce(0) { $0 + $1.data.count }), countStyle: .file), systemImage: "photo")
                        .lineLimit(1).help(scene.images.map(\.name).joined(separator: ", "))
                }
                if let link = scene.link { Link(destination: link) { Label(link.host ?? link.absoluteString, systemImage: "link").lineLimit(1) }.buttonStyle(.plain).foregroundStyle(Color.brand) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One scene among those to choose from: its picture, its name, and under the pointer a "?" that opens its card.
private struct SceneTile: View {
    let scene: SceneFile
    let chosen: Bool
    let choose: () -> Void
    @State private var over = false
    /// TUNEMENDER_CARD=<scene> opens that card at once, for screen captures.
    @State private var card: Bool

    init(scene: SceneFile, chosen: Bool, choose: @escaping () -> Void) {
        self.scene = scene; self.chosen = chosen; self.choose = choose
        _card = State(initialValue: ProcessInfo.processInfo.environment["TUNEMENDER_CARD"] == scene.id)
    }

    var body: some View {
        EngineButton(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                // Thumbnails are drawn on few points: a grid of them stays fluid beside panels on other screens.
                SceneView(scene: scene.id, framesPerSecond: 20, small: true)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen ? Color.brand : .white.opacity(0.15), lineWidth: chosen ? 3 : 1) }
                    .allowsHitTesting(false)
                Text(scene.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                if !scene.author.isEmpty { Text(scene.author).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            // Kept while its card is open, so that the card has something to hang from.
            if over || card {
                CoverButton(symbol: "questionmark", side: 26) { card = true }
                    .help(L("About this visualization"))
                    .padding(8)
                    .popover(isPresented: $card, arrowEdge: .bottom) { Group { SceneCard(scene: scene) { card = false } }.focusEffectDisabled() }
            }
        }
        .onHover { over = $0 }
    }
}

/// The card of a scene: what its header says, what it carries, and what can be done with its file.
struct SceneCard: View {
    @EnvironmentObject var visual: Visual
    let scene: SceneFile
    var close: () -> Void = {}
    @State private var deleting = false

    private func said(_ value: String) -> String { value.isEmpty ? "—" : value }

    /// One thing the header says: its title small above, what it says under it, never cut short.
    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
            Text(value).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    var body: some View {
        let weight = (try? scene.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? scene.source.utf8.count
        // Always the same cases at the same places, whatever the header says: what it does not say is a dash.
        // Without a date in the header, the day the file was last written.
        let written = (try? scene.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        // A date written as 2026-12-07 is shown as dates are here; written otherwise, as it is written.
        let given = try? Date(scene.date, strategy: .iso8601.year().month().day())
        let date = (given ?? (scene.date.isEmpty ? written : nil)).map { $0.formatted(date: .numeric, time: .omitted) } ?? scene.date
        VStack(alignment: .leading, spacing: 14) {
            // The scene itself, playing: what the card is about.
            SceneView(scene: scene.id, framesPerSecond: 30)
                .frame(width: 524, height: 295)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(scene.name).font(.title2.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    Text(scene.supplied ? L("Supplied") : L("Added")).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((scene.supplied ? Color.primary.opacity(0.12) : Color.brand.opacity(0.25)), in: Capsule())
                    Spacer(minLength: 0)
                }
                if !scene.summary.isEmpty { Text(scene.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    fact(L("Author"), said(scene.author))
                    fact(L("Version"), said(scene.version))
                    fact(L("Date"), said(date))
                }
                HStack(alignment: .top, spacing: 8) {
                    fact(L("License"), said(scene.license))
                    fact(L("Size"), ByteCountFormatter.string(fromByteCount: Int64(weight), countStyle: .file))
                    fact(L("Pictures"), scene.images.isEmpty ? "—" : scene.images.map { "\($0.name) (\($0.width) × \($0.height))" }.joined(separator: ", "))
                }
                // The page of the scene: the one place a card leads out of the app.
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Website")).font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                    if let link = scene.link {
                        Link(destination: link) { Text(link.absoluteString).font(.callout).lineLimit(1).truncationMode(.middle) }
                            .buttonStyle(.plain).foregroundStyle(Color.brand)
                    } else { Text("—").font(.callout) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                fact(L("File"), scene.url.lastPathComponent)
            }
            // The buttons of the app, whatever window the card opens from (a panel has no style of its own).
            HStack(spacing: 8) {
                Button { visual.saveCopy(of: scene) } label: { Label(L("Save a copy…"), systemImage: "square.and.arrow.down").fixedSize() }
                Button { NSWorkspace.shared.activateFileViewerSelecting([scene.url]) } label: { Label(L("Show the file"), systemImage: "folder").fixedSize() }
                Spacer(minLength: 0)
                if visual.isEditable(scene) {
                    Button(role: .destructive) { deleting = true } label: { Label(L("Delete"), systemImage: "trash").fixedSize() }
                        .buttonStyle(.pill(.destructive))
                }
            }
            .buttonStyle(.pill)
        }
        .padding(18)
        .frame(width: 560, alignment: .leading)
        .confirmationDialog(L("Delete the visualization “%@”?", scene.name), isPresented: $deleting) {
            Button(L("Delete"), role: .destructive) { close(); visual.delete(scene) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { Text(L("Its file goes to the Trash.")) }
    }
}

/// The scenes dropped on the app, each playing with the music, before any is added:
/// all of them at a glance, or one at a time in large.
struct SceneImportView: View {
    @EnvironmentObject var visual: Visual
    /// The scene looked at in large; nil shows them all.
    @State private var focused: String?
    /// Asked before the sheet closes on several scenes: what was ticked would be lost.
    @State private var leaving = ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"] == "leaving"
    /// While a name is being typed, the arrows and the space bar belong to the field.
    @FocusState private var naming: Bool

    /// The name of a dropped scene, to be changed: under another name it is added beside the one in place.
    private func name(_ dropped: SceneImport.Candidate) -> some View {
        TextField(dropped.scene.name, text: Binding(get: { visual.incoming?.names[dropped.id] ?? dropped.scene.name },
                                                    set: { visual.incoming?.names[dropped.id] = $0 }))
            .focused($naming)
            .onSubmit { naming = false }
    }
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player

    /// Scenes are judged with music: this plays or pauses what the player holds, or starts an album
    /// taken at random when it holds nothing.
    private var music: some View {
        let nothing = player.current == nil && model.library.albums.isEmpty && model.visibleAlbums.isEmpty
        return Button {
            if player.current != nil { player.toggle() }
            else if let album = model.library.albums.randomElement() { player.play(in: album, cover: model.library.image(album.coverHash)) }
            else if let album = model.visibleAlbums.randomElement() { player.play(in: album) }
        } label: { Label(player.isPlaying ? L("Pause") : L("Play"), systemImage: player.isPlaying ? "pause.fill" : "play.fill") }
            .disabled(nothing)
    }

    private var candidates: [SceneImport.Candidate] { visual.incoming?.candidates ?? [] }
    private func sound(_ dropped: SceneImport.Candidate) -> Bool { visual.incomingRefused[dropped.id] == nil }
    private func ticked(_ dropped: SceneImport.Candidate) -> Bool { visual.incoming?.chosen.contains(dropped.id) == true && sound(dropped) }
    private func toggle(_ dropped: SceneImport.Candidate) {
        guard sound(dropped) else { return }
        if ticked(dropped) { visual.incoming?.chosen.remove(dropped.id) } else { visual.incoming?.chosen.insert(dropped.id) }
    }
    /// Goes to the scene before or after the one in large, round and round.
    private func step(_ by: Int) {
        guard let index = candidates.firstIndex(where: { $0.id == focused }), !candidates.isEmpty else { return }
        focused = candidates[(index + by + candidates.count) % candidates.count].id
    }

    var body: some View {
        let batch = visual.incoming
        let count = candidates.filter(ticked).count
        let large = candidates.first { $0.id == focused } ?? (candidates.count == 1 ? candidates.first : nil)
        VStack(spacing: 18) {
            if let reading = batch?.reading {
                DialogHeader(symbol: "sparkles.tv.fill", tint: Color.brand, title: L("Reading “%@”…", reading))
                ProgressView().controlSize(.large).padding(.vertical, 30)
            } else if candidates.isEmpty {
                DialogHeader(symbol: "sparkles.tv.fill", tint: .orange, title: L("No visualization in what was dropped."))
            } else if let large {
                one(large)
            } else {
                DialogHeader(symbol: "sparkles.tv.fill", tint: Color.brand, title: L("Add these visualizations?"),
                             message: L("They play here with the music. Untick those you do not want."))
                HStack(spacing: 10) {
                    Button(L("Select all")) { visual.incoming?.chosen = Set(candidates.filter(sound).map(\.id)) }
                    Button(L("Deselect all")) { visual.incoming?.chosen = [] }
                    Spacer()
                    music
                    Text("\(count) / \(candidates.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }
            if large == nil, batch?.reading == nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 340), spacing: 16, alignment: .top)], spacing: 16) {
                            ForEach(candidates) { dropped in card(dropped) }
                        }
                        if let failures = batch?.failures, !failures.isEmpty {
                            Text(L("Files set aside")).font(.headline)
                            ForEach(failures, id: \.url) { failure in
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(failure.url.lastPathComponent, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                    Text(failure.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .padding(2)
                }
                .frame(height: candidates.count > 3 ? 470 : 300)
            }
            HStack(spacing: 12) {
                // Escape goes one step back, never straight out: from a scene in large to all of them,
                // from all of them to a question, and from the question back to them.
                Button {
                    if focused != nil, candidates.count > 1 { focused = nil }
                    else if candidates.count > 1 { leaving = true }
                    else { visual.dropIncoming() }
                } label: { Text(focused != nil && candidates.count > 1 ? L("Back") : candidates.isEmpty && batch?.reading == nil ? L("Close") : L("Cancel")).frame(maxWidth: .infinity) }
                    .keyboardShortcut(leaving ? nil : .cancelAction)
                if !candidates.isEmpty {
                    Button { visual.addIncoming() } label: { Text(count > 1 ? "\(L("Add")) (\(count))" : L("Add")).frame(maxWidth: .infinity) }
                        .buttonStyle(.pill(.primary))
                        .disabled(count == 0)
                        .keyboardShortcut(leaving ? nil : .defaultAction)
                }
            }
            .controlSize(.large)
        }
        .padding(28)
        .frame(width: 860)
        .disabled(leaving)
        // The question lies over the sheet, which keeps its size and its place under it.
        .overlay {
            if leaving {
                ZStack {
                    Color.black.opacity(0.55).onTapGesture { leaving = false }
                    VStack(spacing: 20) {
                        DialogHeader(symbol: "questionmark.circle.fill", tint: .orange, title: L("Leave without adding these visualizations?"))
                        HStack(spacing: 12) {
                            Button { leaving = false } label: { Text(L("Back")).frame(maxWidth: .infinity) }
                                .keyboardShortcut(.cancelAction)
                            Button { visual.dropIncoming() } label: { Text(L("Close")).frame(maxWidth: .infinity) }
                                .buttonStyle(.pill(.destructive))
                        }
                        .controlSize(.large)
                    }
                    .padding(26)
                    .frame(width: 420)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.4), radius: 30, y: 12)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: leaving)
        .onAppear { visual.watch(true) }
        .onDisappear { visual.watch(false) }
    }

    /// One scene in large, with what it says of itself, and the way to the next.
    private func one(_ dropped: SceneImport.Candidate) -> some View {
        let refusal = visual.incomingRefused[dropped.id]
        let several = candidates.count > 1
        let place = (candidates.firstIndex { $0.id == dropped.id } ?? 0) + 1
        return VStack(alignment: .leading, spacing: 12) {
            if !several { music.controlSize(.small) }
            if several {
                HStack(spacing: 10) {
                    Button { focused = nil } label: { Label(L("Back"), systemImage: "square.grid.2x2") }
                    music
                    Spacer()
                    Text("\(place) / \(candidates.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }.keyboardShortcut(naming ? nil : KeyboardShortcut(.leftArrow, modifiers: [])).help(L("Previous visualization"))
                    Button { step(1) } label: { Image(systemName: "chevron.right") }.keyboardShortcut(naming ? nil : KeyboardShortcut(.rightArrow, modifiers: [])).help(L("Next visualization"))
                }
                .controlSize(.small)
            }
            SceneView(scene: dropped.id)
                .id(dropped.id)
                // A size said outright: a sheet that grows after it opened leaves a view of no size undrawn.
                .frame(width: 804, height: 452)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1) }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    name(dropped).textFieldStyle(.field).font(.title3.weight(.bold)).frame(maxWidth: 420)
                    SceneCredit(scene: dropped.scene)
                    if !dropped.scene.summary.isEmpty { Text(dropped.scene.summary).font(.callout).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    if let refusal {
                        Text(L("This visualization has an error and is not offered:")).font(.caption).foregroundStyle(.orange)
                        Text(refusal).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(8).textSelection(.enabled)
                    } else { note(dropped) }
                }
                Spacer(minLength: 0)
                if several, refusal == nil {
                    // Space ticks and unticks, the arrows go on: a pack is gone through without the mouse.
                    Toggle(L("Keep this visualization"), isOn: Binding(get: { ticked(dropped) }, set: { _ in toggle(dropped) }))
                        .toggleStyle(.switch)
                        .keyboardShortcut(naming ? nil : KeyboardShortcut(.space, modifiers: []))
                }
            }
        }
    }

    @ViewBuilder private func note(_ dropped: SceneImport.Candidate) -> some View {
        if let replaced = visual.replaced(by: dropped) {
            Label(replaced.source == dropped.scene.source ? L("Already there") : L("Replaces the visualization of the same name"), systemImage: "arrow.triangle.2.circlepath")
                .font(.caption).foregroundStyle(.orange)
            if replaced.source != dropped.scene.source { Text(L("Change its name to keep both.")).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func card(_ dropped: SceneImport.Candidate) -> some View {
        let refusal = visual.incomingRefused[dropped.id]
        let on = ticked(dropped)
        return VStack(alignment: .leading, spacing: 6) {
            SceneView(scene: dropped.id, framesPerSecond: 20, small: true)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(false)
                .opacity(on ? 1 : 0.55)
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.brand : Color.primary.opacity(0.15), lineWidth: on ? 3 : 1) }
                .overlay(alignment: .topLeading) {
                    Image(systemName: refusal != nil ? "exclamationmark.triangle.fill" : on ? "checkmark.circle.fill" : "circle")
                        .font(.title2).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, refusal != nil ? Color.orange : on ? Color.brand : Color.black.opacity(0.35))
                        .shadow(radius: 3).padding(8)
                }
                .contentShape(Rectangle())
                .onTapGesture { toggle(dropped) }
                .overlay(alignment: .topTrailing) {
                    CoverButton(symbol: "arrow.up.left.and.arrow.down.right", side: 28) { focused = dropped.id }
                        .help(L("See it larger")).padding(6)
                }
            HStack(spacing: 5) {
                name(dropped).textFieldStyle(.plain).font(.headline)
                Image(systemName: "pencil").font(.caption).foregroundStyle(.tertiary)
            }
            if !dropped.scene.credit.isEmpty { Text(dropped.scene.credit).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            if let refusal {
                Text(L("This visualization has an error and is not offered:")).font(.caption).foregroundStyle(.orange)
                Text(refusal).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(4).textSelection(.enabled)
            } else { note(dropped) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
