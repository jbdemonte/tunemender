import SwiftUI
import AppKit
import TuneMenderCore

/// The listening queue, at the right of every page: the rows, the drops and the keys. A narrow
/// detail keeps the band of 64 points rather than squeezing the page.
struct QueueColumn: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var visual: Visual
    /// The detail is too narrow for the whole column: the band shows, without writing `queueShown`.
    var forcedCollapsed = false

    @StateObject private var keyboard = QueueKeyboard()
    /// The length of the queue, recomputed when its content changes, not at every drawing.
    @State private var total: Double = 0
    @State private var bandTargeted = false
    /// The list shown beside the band, where the page is too narrow for the column.
    @State private var peeks = false

    private var expanded: Bool { visual.queueShown && !forcedCollapsed }

    var body: some View {
        Group {
            if expanded { column } else { band }
        }
        .frame(width: expanded ? 300 : 64)
        .frame(maxHeight: .infinity)
        // A quiet outline while the queue has the keyboard.
        .overlay {
            if keyboard.focused, expanded {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.brand.opacity(0.35), lineWidth: 1)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: expanded)
        .background(QueueFrameReporter { keyboard.frame = $0 })
        .onAppear {
            keyboard.model = model
            keyboard.player = player
            keyboard.acceptsKeys = expanded
            player.queueKey = { [weak keyboard] event in keyboard?.handle(event) ?? false }
            // Opened from the keyboard, the queue takes the keys: no mouse is needed to reach its rows.
            player.queueFocus = { [weak keyboard] in keyboard?.focused = true }
            keyboard.startMouseMonitor()
        }
        .onDisappear {
            player.queueKey = nil
            player.queueFocus = nil
            visual.queueWidth = 0
            keyboard.stopMouseMonitor()
        }
        .onChange(of: expanded, initial: true) { _, on in
            keyboard.acceptsKeys = on
            if !on { keyboard.focused = false }
            visual.queueWidth = on ? 301 : 65
        }
        .onChange(of: player.lineup.ids, initial: true) { old, ids in
            total = player.queue.reduce(0) { $0 + Double($1.lengthMilliseconds) / 1000 }
            let previous = keyboard.selection.cursor.flatMap { old.firstIndex(of: $0) }
            let valid = Set(ids)
            keyboard.selection.retain(valid)
            if keyboard.selection.cursor == nil, keyboard.selection.ids.isEmpty, let previous,
               let neighbor = old[previous...].first(where: valid.contains) ?? old[..<previous].last(where: valid.contains) {
                keyboard.selection.choose(neighbor, in: ids)
            }
        }
    }

    private var rule: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
    }

    private var column: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Listening queue")).font(.system(.title2, design: .rounded).weight(.bold))
                    Text(counted(player.queue.count, "track", "tracks") + " · " + Player.clock(total))
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PlayerButton(icon: "list.bullet", help: L("Collapse the queue")) { visual.queueShown = false }
            }
            .padding(16)
            rule
            GeometryReader { box in
                ScrollViewReader { proxy in
                    ScrollView {
                        // The queue can hold 18 000 tracks: the rows are built as they show.
                        LazyVStack(spacing: 0) {
                            ForEach(Array(player.lineup.ids.enumerated()), id: \.element) { index, id in
                                queueRow(player.queue[index], index: index, id: id).id(id)
                            }
                            ZStack {
                                Color.clear
                                if player.queue.isEmpty {
                                    EmptyState(symbol: "music.note.list", title: L("Nothing to listen to"),
                                               message: L("Drag tracks or albums here, or double-click a track."))
                                }
                            }
                            .frame(minHeight: max(28, box.size.height - CGFloat(player.queue.count) * 48))
                            .contentShape(Rectangle())
                            .overlay(alignment: .top) { insertionLine(.end) }
                            .onDrop(of: [.text], delegate: drop(at: .end))
                        }
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: keyboard.selection.cursor) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            rule
            footer
        }
    }

    /// The folded column: the way back, how many tracks, and the covers of what is coming.
    private var band: some View {
        VStack(spacing: 10) {
            // Too narrow for the column: the list opens beside the band for as long as it is needed.
            PlayerButton(icon: "list.bullet", tint: peeks ? .brand : .primary, help: L("Expand the queue")) {
                if forcedCollapsed { peeks.toggle() } else { visual.queueShown = true; keyboard.focused = true }
            }
            .popover(isPresented: $peeks, arrowEdge: .leading) { QueueList(shown: $peeks).environmentObject(player) }
            Text("\(player.queue.count)")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel(counted(player.queue.count, "track", "tracks"))
            VStack(spacing: 6) {
                ForEach(Array(upcoming.enumerated()), id: \.offset) { _, track in
                    CoverThumbnail(image: cover(of: track), side: 40)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onDrop(of: [.text], isTargeted: $bandTargeted) { providers in
            BrowserDrag.read(providers) { texts in
                // Checked again when the drop is delivered: a job may have started meanwhile.
                guard model.progress?.keepsPlaying == true || !model.isBusy else { return }
                model.draggingAlbums = []
                let tracks = model.library.carried(texts)
                guard !tracks.isEmpty else { return }
                player.insert(tracks, at: player.queue.count)
                model.toast(L("Added to the queue"), counted(tracks.count, "track", "tracks"))
            }
            return true
        }
        .overlay {
            if bandTargeted {
                Rectangle().strokeBorder(Color.brand, lineWidth: 2).allowsHitTesting(false)
            }
        }
    }

    /// Up to four playable occurrences following the current one in the order of the round, without
    /// drawing a new round and with duplicates kept.
    private var upcoming: [Track] {
        let order = player.lineup.order.order
        var start = 0
        if let current = player.lineup.currentID, let index = player.lineup.ids.firstIndex(of: current),
           let place = order.firstIndex(of: index) {
            start = place + 1
        }
        var found: [Track] = []
        var place = start
        while found.count < 4, place < order.count {
            let index = order[place]
            place += 1
            guard index < player.queue.count, Player.canPlay(player.queue[index]) else { continue }
            found.append(player.queue[index])
        }
        return found
    }

    private func cover(of track: Track) -> CGImage? {
        player.lookup?(track.url)?.cover ?? model.thumbnails[track.url.deletingLastPathComponent()]
    }

    private func queueRow(_ track: Track, index: Int, id: UUID) -> some View {
        let current = id == player.lineup.currentID
        return QueueRow(
            track: track, index: index, current: current, isPlaying: player.isPlaying, image: cover(of: track),
            selected: keyboard.selection.ids.contains(id),
            insertion: keyboard.target == .before(id),
            select: {
                keyboard.focused = true
                keyboard.selection.choose(id, in: player.lineup.ids, modifiers: NSEvent.modifierFlags)
            },
            activate: { player.jump(to: index) },
            remove: { player.remove(at: index, byHand: true) },
            drag: {
                library.dragging = []
                model.draggingAlbums = []
                let ids = keyboard.selection.ids.contains(id) ? player.lineup.ids.filter(keyboard.selection.ids.contains) : [id]
                return NSItemProvider(object: ("occurrences:" + ids.map(\.uuidString).joined(separator: "\n")) as NSString)
            },
            drop: drop(at: .before(id)))
    }

    @ViewBuilder private func insertionLine(_ place: QueueDrop.Place) -> some View {
        if keyboard.target == place { Rectangle().fill(Color.brand).frame(height: 2).allowsHitTesting(false) }
    }

    private func drop(at place: QueueDrop.Place) -> QueueDrop {
        QueueDrop(place: place, marker: $keyboard.target, ids: player.lineup.ids) { payloads, place in
            // Checked again when the drag is delivered: a job may have started meanwhile.
            guard !(model.isBusy && model.progress?.keepsPlaying != true) else { return }
            PlayerBrowser.receive(payloads, at: place, into: player, model: model)
        }
    }

    private func shuffleButton(labels: Bool) -> some View {
        Button { player.shuffles.toggle() } label: {
            Group {
                if labels { Label(L("Shuffle"), systemImage: "shuffle") }
                else { Image(systemName: "shuffle") }
            }
            .font(.body.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .foregroundStyle(player.shuffles ? Color.brand : Color.primary)
            .background(player.shuffles ? Color.brand.opacity(0.22) : Color.primary.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L("Shuffle"))
        .accessibilityLabel(L("Shuffle")).accessibilityValue(player.shuffles ? L("On") : L("Off"))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    shuffleButton(labels: true)
                    Spacer(minLength: 8)
                    Button(L("Clear queue")) { player.clearRest() }.disabled(player.queue.isEmpty)
                    Button(L("Save as playlist…")) { model.playlists.saveQueue(player.queue) }
                        .disabled(player.queue.isEmpty || model.isBusy)
                }
                HStack(spacing: 10) {
                    shuffleButton(labels: false)
                    Spacer(minLength: 8)
                    Button { player.clearRest() } label: { Image(systemName: "trash") }
                        .help(L("Clear queue")).accessibilityLabel(L("Clear queue")).disabled(player.queue.isEmpty)
                    Button { model.playlists.saveQueue(player.queue) } label: { Image(systemName: "music.note.list") }
                        .help(L("Save as playlist…")).accessibilityLabel(L("Save as playlist…"))
                        .disabled(player.queue.isEmpty || model.isBusy)
                }
            }
        }
        .controlSize(.large)
        .padding(12)
    }
}

/// A line of the listening queue: chosen, playing or under the pointer, and removable there.
private struct QueueRow: View {
    let track: Track
    let index: Int
    let current: Bool
    let isPlaying: Bool
    let image: CGImage?
    let selected: Bool
    let insertion: Bool
    let select: () -> Void
    let activate: () -> Void
    let remove: () -> Void
    let drag: () -> NSItemProvider
    let drop: QueueDrop
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)").font(.callout.monospacedDigit())
                .foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
            Group {
                if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) }
                else { CoverPlaceholder() }
            }
            .frame(width: 36, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if current {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                        .font(.system(size: 9)).foregroundStyle(.white).padding(2)
                        .background(Color.brand, in: Circle())
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(current ? Color.brand : .primary).lineLimit(1)
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(Player.clock(Double(track.lengthMilliseconds) / 1000))
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
            .help(L("Remove from the queue"))
            .accessibilityLabel(L("Remove from the queue"))
        }
        .padding(.horizontal, 6).frame(height: 48)
        .background(selected ? Color.brand.opacity(0.22)
                    : current ? Color.brand.opacity(0.13)
                    : hovered ? Color.primary.opacity(0.06) : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded { activate() })
        .onDrag(drag)
        .overlay(alignment: .top) {
            if insertion { Rectangle().fill(Color.brand).frame(height: 2).allowsHitTesting(false) }
        }
        .onDrop(of: [.text], delegate: drop)
    }
}

/// A drop remembers its target occurrence while AppKit delivers the payload asynchronously.
struct QueueDrop: DropDelegate {
    enum Place: Equatable { case before(UUID), end }
    let place: Place
    @Binding var marker: Place?
    let ids: [UUID]
    /// Half the height of a row: below it, a drop lands after the row.
    var middle: CGFloat = 24
    let receive: @MainActor ([String], Place) -> Void

    private func destination(_ info: DropInfo) -> Place {
        if case .before(let id) = place, info.location.y >= middle, let i = ids.firstIndex(of: id) {
            return i + 1 < ids.count ? .before(ids[i + 1]) : .end
        }
        return place
    }

    func dropEntered(info: DropInfo) { marker = destination(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        marker = destination(info)
        let internalMove = NSPasteboard(name: .drag).string(forType: .string)?.hasPrefix("occurrences:") == true
        return DropProposal(operation: internalMove ? .move : .copy)
    }
    func dropExited(info: DropInfo) { marker = nil }

    func performDrop(info: DropInfo) -> Bool {
        let destination = destination(info)
        let providers = info.itemProviders(for: [.text])
        marker = nil
        guard !providers.isEmpty else { return false }
        BrowserDrag.read(providers) { receive($0, destination) }
        return true
    }
}

/// The focus and the keys of the queue. A click inside the column takes the focus, a click anywhere
/// else in the window leaves it; Tab leaves it too.
@MainActor
final class QueueKeyboard: ObservableObject {
    @Published var focused = false
    @Published var selection = PlayerSelection<UUID>()
    @Published var target: QueueDrop.Place?
    var frame: CGRect = .zero
    var acceptsKeys = true
    weak var model: AppModel?
    weak var player: Player?
    private var mouse: Any?

    func startMouseMonitor() {
        guard mouse == nil else { return }
        mouse = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true else { return event }
            MainActor.assumeIsolated {
                self.focused = self.frame.contains(event.locationInWindow)
            }
            return event
        }
    }

    func stopMouseMonitor() {
        if let mouse { NSEvent.removeMonitor(mouse); self.mouse = nil }
    }

    /// True when the key was for the queue; the others go to the player and the pages.
    func handle(_ event: NSEvent) -> Bool {
        guard acceptsKeys, focused, let model, let player else { return false }
        guard !model.booth.shown, !model.player.visual.stage, !model.player.visual.expanded else { return false }
        guard !(model.isBusy && model.progress?.keepsPlaying != true) else { return false }
        guard let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true,
              window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let ids = player.lineup.ids
        switch event.keyCode {
        case 126, 125:
            guard flags.isEmpty || flags == .shift else { return false }
            guard !ids.isEmpty else { return true }
            selection.step(event.keyCode == 125 ? 1 : -1, in: ids, extend: flags == .shift)
            return true
        case 36, 76:
            guard flags.isEmpty else { return false }
            guard !event.isARepeat else { return true }
            if let chosen = selection.cursor.flatMap({ selection.ids.contains($0) ? $0 : nil }) ?? ids.first(where: selection.ids.contains),
               let index = ids.firstIndex(of: chosen) {
                player.jump(to: index)
            }
            return true
        case 51, 117:
            guard flags.isEmpty else { return false }
            let offsets = IndexSet(ids.indices.filter { selection.ids.contains(ids[$0]) })
            guard !offsets.isEmpty else { return true }
            player.remove(offsets, byHand: true)
            return true
        case _ where flags == .command && event.charactersIgnoringModifiers?.lowercased() == "a":
            guard !event.isARepeat else { return true }
            selection.selectAll(ids, cursor: player.lineup.currentID)
            return true
        case 48:
            focused = false
            return false
        default:
            return false
        }
    }
}

/// Reports the column's frame in window coordinates, so that a click anywhere else lets the focus go.
private struct QueueFrameReporter: NSViewRepresentable {
    let report: (CGRect) -> Void

    func makeNSView(context: Context) -> Reporter { Reporter() }
    func updateNSView(_ view: Reporter, context: Context) { view.report = report }

    final class Reporter: NSView {
        var report: (CGRect) -> Void = { _ in }

        /// Only there to measure: clicks and drops go to the views above.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            if window != nil { report(convert(bounds, to: nil)) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { report(convert(bounds, to: nil)) }
        }
    }
}
