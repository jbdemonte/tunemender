import SwiftUI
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
                Rectangle().fill(.white).frame(width: 2).shadow(color: .black.opacity(0.5), radius: 2)
                    .offset(x: width * fraction - 1).opacity(hovered || dragging ? 1 : 0)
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

/// The player shown large: the cover, the shape of the track, a scene, the list being played.
struct NowPlayingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: Player
    @EnvironmentObject var visual: Visual

    var body: some View {
        if let track = player.current {
            let cover = player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 18) {
                    BackLink(title: L("Now playing"), large: true) { visual.expanded = false }
                        .help(L("Close the large player (V)"))
                    HStack(alignment: .top, spacing: 22) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 16) {
                                CoverThumbnail(image: cover, side: 132)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .shadow(color: .black.opacity(0.4), radius: 12, y: 6)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                                        .font(.system(size: 24, weight: .bold)).lineLimit(2)
                                    if !track.artist.isEmpty { Text(track.artist).font(.title3).foregroundStyle(.secondary).lineLimit(1) }
                                    if !player.albumName.isEmpty { Text(player.albumName).font(.callout).foregroundStyle(.tertiary).lineLimit(1) }
                                }
                            }
                            scene
                        }
                        // The list sits beside the scene when the window is wide enough; it is in the bar otherwise.
                        if geometry.size.width >= 960 {
                            QueueList(shown: .constant(true))
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    VStack(spacing: 4) {
                        if let outline = visual.outline { OutlineScrubber(outline: outline, height: 72) }
                        else { Scrubber() }
                        PlayerClocks()
                    }
                }
                .padding(24)
            }
            // The choice of scenes covers the page, as it covers the full screen.
            .overlay { if visual.picker, !visual.stage { ScenePicker().transition(.opacity) } }
            .animation(.easeInOut(duration: 0.2), value: visual.picker)
            .onAppear { visual.watch(true) }
            .onDisappear { visual.watch(false); if !visual.stage { visual.picker = false } }
        }
    }

    private var scene: some View {
        SceneView()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { visual.setStage(true) }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Button { visual.picker = true } label: {
                        Label(visual.scene(nil)?.name ?? "", systemImage: "square.grid.2x2.fill").font(.callout.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.45), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("Choose the scene (S)"))
                    CoverButton(symbol: "arrow.up.left.and.arrow.down.right", side: 30) { visual.setStage(true) }
                        .help(L("Full screen (F)"))
                }
                .padding(10)
            }
            .frame(minHeight: 180)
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
            SceneView(guarded: true)
                .contentShape(Rectangle())
                // Two clicks leave the full screen, as two clicks on the scene of the large player enter it.
                .onTapGesture(count: 2) { visual.setStage(false) }
                .onTapGesture { if visual.picker { visual.picker = false } else { visual.step(1) } }
            if visual.picker { ScenePicker() }
            overlay.opacity(shown && !visual.picker ? 1 : 0)
            if let notice = visual.notice, !visual.picker {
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
                CoverButton(symbol: "square.grid.2x2.fill", side: 34) { visual.picker = true }.help(L("Choose the scene (S)"))
                CoverButton(symbol: "arrow.down.right.and.arrow.up.left", side: 34) { visual.setStage(false) }.help(L("Leave full screen (Esc)"))
            }
            Spacer()
            if let track = player.current {
                let cover = player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }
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

/// Every scene offered, each one moving: a click chooses.
struct ScenePicker: View {
    @EnvironmentObject var visual: Visual

    var body: some View {
        VStack(spacing: 0) {
            // How scenes follow one another, decided where they are chosen.
            HStack(spacing: 14) {
                Text(L("Choose the scene")).font(.title2.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Picker(L("Change of scene"), selection: $visual.cycle) {
                    ForEach(SceneCycle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Toggle(L("In a random order"), isOn: $visual.shuffles).toggleStyle(.switch).controlSize(.small).fixedSize()
                    .disabled(visual.cycle == .never).opacity(visual.cycle == .never ? 0.5 : 1)
                CoverButton(symbol: "xmark", side: 30) { visual.picker = false }.help(L("Close"))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 40).padding(.top, 28).padding(.bottom, 6)
            .environment(\.colorScheme, .dark)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 18)], spacing: 18) {
                ForEach(visual.offered) { item in
                    let chosen = item.id == visual.scene(nil)?.id
                    Button {
                        visual.show(item.id)
                        visual.picker = false
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            SceneView(scene: item.id, framesPerSecond: 20)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(chosen ? Color.brand : .white.opacity(0.15), lineWidth: chosen ? 3 : 1) }
                                .allowsHitTesting(false)
                            Text(item.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                            if !item.author.isEmpty { Text(item.author).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 40).padding(.vertical, 20)
        }
        }
        .background(.black.opacity(0.86))
    }
}

/// The scenes in the settings: which ones are offered, how they follow one another, how to add one.
struct VisualSettings: View {
    @EnvironmentObject var visual: Visual

    var body: some View {
        Form {
            Section {
                Picker(L("Change of scene"), selection: $visual.cycle) {
                    ForEach(SceneCycle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if visual.cycle != .never { Toggle(L("In a random order"), isOn: $visual.shuffles) }
            } footer: {
                note(L("While a track plays: V opens the large player, F the full screen. In full screen, S shows every scene, the up and down arrows go from one to the next, Escape leaves."))
            }
            Section {
                ForEach(visual.scenes) { scene in
                    SceneRow(scene: scene)
                }
            } header: { Text(L("Scenes")) }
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
                    Button { Visual.openGuide() } label: { Label(L("Write a visualization"), systemImage: "book") }
                    Spacer()
                }
            } header: { Text(L("Add your own")) } footer: {
                note(L("A scene is one text file ending in .tmviz, dropped in this folder: it shows up here at once, and again each time it is saved. It only draws: it cannot read your files nor reach the network."))
            }
        }
        .onAppear { visual.watch(true) }
        .onDisappear { visual.watch(false) }
    }
}

private struct SceneRow: View {
    @EnvironmentObject var visual: Visual
    let scene: SceneFile

    var body: some View {
        let refusal = visual.refused[scene.id]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(scene.name).fontWeight(.medium)
                        Text(scene.builtIn ? L("Supplied") : L("Added")).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((scene.builtIn ? Color.primary.opacity(0.12) : Color.brand.opacity(0.25)), in: Capsule())
                    }
                    if !scene.summary.isEmpty { Text(scene.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                Menu {
                    Button(L("Show the file")) { NSWorkspace.shared.activateFileViewerSelecting([scene.url]) }
                    Button(L("Duplicate to modify")) { visual.duplicate(scene) }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Toggle("", isOn: Binding(get: { !visual.hidden.contains(scene.id) },
                                         set: { on in if on { visual.hidden.remove(scene.id) } else { visual.hidden.insert(scene.id) } }))
                    .labelsHidden().toggleStyle(.switch).disabled(refusal != nil)
            }
            if let refusal {
                Label(L("This scene has an error and is not offered:"), systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                Text(refusal).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }
}
