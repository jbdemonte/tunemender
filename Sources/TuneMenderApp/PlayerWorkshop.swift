import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

struct PlayerWorkshop: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var visual: Visual
    @ObservedObject var browser: PlayerBrowser
    @State private var selected = PlayerSelection<UUID>()
    private enum Pane { case queue, groups, browser }
    @State private var pane: Pane = .browser
    @FocusState private var searching: Bool
    @State private var columns = 1
    @State private var target: QueueDrop.Place?

    var body: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                header
                rule
                HStack(spacing: 0) {
                    queue.frame(width: min(420, max(300, area.size.width / 3)))
                    verticalRule
                    browse.frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            browser.attach(model)
            player.workshopKey = handle
        }
        .onDisappear { player.workshopKey = nil }
        .onChange(of: player.lineup.ids) { old, ids in
            let previous = selected.cursor.flatMap { old.firstIndex(of: $0) }
            let valid = Set(ids)
            selected.retain(valid)
            if pane == .queue, selected.cursor == nil, selected.ids.isEmpty, let previous,
               let neighbor = old[previous...].first(where: valid.contains) ?? old[..<previous].last(where: valid.contains) {
                selected.choose(neighbor, in: ids)
            }
        }
    }

    /// The house's hairline, between the three parts of the page.
    private var rule: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
    }

    private var verticalRule: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
    }

    private func focus(_ next: Pane) {
        pane = next
        searching = false
        if let window = NSApp.keyWindow, window.firstResponder is NSText { window.makeFirstResponder(nil) }
    }

    private var header: some View {
        let track = player.current
        return HStack(spacing: 10) {
            CoverThumbnail(image: player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }, side: 88)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.map { $0.title.isEmpty ? $0.url.deletingPathExtension().lastPathComponent : $0.title } ?? L("No track"))
                    .font(.title3.weight(.semibold)).lineLimit(1)
                Text([track?.artist ?? "", player.albumName].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Scrubber().disabled(track == nil)
                PlayerClocks()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Transport().disabled(track == nil)
            HStack(spacing: 0) {
                PlayerVolume()
                PlayerButton(icon: "waveform", help: L("Large player (V)")) { visual.expanded = true }.disabled(track == nil)
                PanelsButton().disabled(track == nil)
            }
        }
        .padding(.horizontal, 20).frame(height: 112)
        .contentShape(Rectangle())
        .overlay { if target == .header { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brand, lineWidth: 2) } }
        .onDrop(of: [.text], delegate: drop(at: .header))
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Listening queue")).font(.system(.title2, design: .rounded).weight(.bold))
                Text("\(player.queue.count) · " + Player.clock(player.queue.reduce(0.0) { $0 + Double($1.lengthMilliseconds) / 1000 }))
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            rule
            GeometryReader { box in
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(player.lineup.ids.enumerated()), id: \.element) { index, id in
                                queueRow(player.queue[index], index: index, id: id).id(id)
                            }
                            ZStack {
                                Color.clear
                                if player.queue.isEmpty {
                                    EmptyState(symbol: "music.note.list", title: L("Nothing to listen to"),
                                               message: L("Drag tracks or albums here, or double-click a track on the right."))
                                }
                            }
                            .frame(minHeight: max(28, box.size.height - CGFloat(player.queue.count) * 48))
                            .contentShape(Rectangle())
                            .onTapGesture { focus(.queue) }
                            .overlay(alignment: .top) { insertionLine(.end) }
                            .onDrop(of: [.text], delegate: drop(at: .end))
                        }
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: selected.cursor) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            rule
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        shuffleButton(labels: true)
                        Spacer(minLength: 8)
                        Button(L("Clear queue")) { player.clearRest() }.disabled(player.queue.isEmpty)
                        Button(L("Save as playlist…")) { model.playlists.saveQueue(player.queue) }.disabled(player.queue.isEmpty)
                    }
                    HStack(spacing: 10) {
                        shuffleButton(labels: false)
                        Spacer(minLength: 8)
                        Button { player.clearRest() } label: { Image(systemName: "trash") }
                            .help(L("Clear queue")).accessibilityLabel(L("Clear queue")).disabled(player.queue.isEmpty)
                        Button { model.playlists.saveQueue(player.queue) } label: { Image(systemName: "music.note.list") }
                            .help(L("Save as playlist…")).accessibilityLabel(L("Save as playlist…")).disabled(player.queue.isEmpty)
                    }
                }
            }
            .padding(12)
        }
    }

    private func queueRow(_ track: Track, index: Int, id: UUID) -> some View {
        let current = id == player.lineup.currentID
        let image = player.lookup?(track.url)?.cover ?? model.thumbnails[track.url.deletingLastPathComponent()]
        return QueueRow(
            track: track, index: index, current: current, isPlaying: player.isPlaying, image: image,
            selected: selected.ids.contains(id),
            insertion: target == .before(id),
            select: { focus(.queue); selected.choose(id, in: player.lineup.ids, modifiers: NSEvent.modifierFlags) },
            activate: { player.jump(to: index) },
            remove: { player.remove(at: index) },
            drag: {
                library.dragging = []
                model.draggingAlbums = []
                let ids = selected.ids.contains(id) ? player.lineup.ids.filter(selected.ids.contains) : [id]
                return NSItemProvider(object: ("occurrences:" + ids.map(\.uuidString).joined(separator: "\n")) as NSString)
            },
            drop: drop(at: .before(id)))
    }

    @ViewBuilder private func insertionLine(_ place: QueueDrop.Place) -> some View {
        if target == place { Rectangle().fill(Color.brand).frame(height: 2).allowsHitTesting(false) }
    }

    private func drop(at place: QueueDrop.Place) -> QueueDrop {
        QueueDrop(place: place, marker: $target, ids: player.lineup.ids) { payloads, place in
            guard model.playerPage, !model.isBusy else { return }
            browser.receive(payloads, at: place, into: player)
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    tabSwitch
                    searchField.frame(minWidth: 180, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: 8) {
                    tabSwitch
                    searchField
                }
            }
            .onChange(of: browser.tab) { _, _ in focus(browser.showsGroups ? .groups : .browser) }
            if browser.showsAlbum, let album = browser.album {
                BackLink(title: browser.groupName ?? L("Albums")) { browser.open(nil) }
                HStack(spacing: 12) {
                    LibraryCover(hash: album.coverHash, radius: 8).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title).font(.title3.weight(.bold)).lineLimit(1)
                        Text([album.artist, album.year].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button(L("Add all")) { player.insert(album.tracks, at: player.queue.count) }
                    Button(L("Play")) { player.playNow(album.tracks) }
                }
            }
            HStack(spacing: 8) {
                if browser.showsGroups {
                    groupList.frame(width: 160)
                    verticalRule
                }
                results
            }
            if browser.truncated {
                Text(L("Showing the first 1,500 tracks.")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 8)
                if browser.showsPlaylist && !browser.rows.isEmpty {
                    Button(L("Add all")) { player.insert(browser.rows.map(\.track), at: player.queue.count) }
                    if browser.missingTracks > 0 { Text(missingMessage).font(.caption).foregroundStyle(.secondary) }
                }
                if !browser.selection.ids.isEmpty {
                    Button(L("Add") + " (\(browser.selection.ids.count))") { appendSelection() }
                        .buttonStyle(.pill(.primary))
                }
            }
        }.padding(16)
    }

    /// The tabs at the house's look, by name or by icon alone.
    private var tabSwitch: some View {
        let items = PlayerBrowser.tabs.map { (title: $0.title, icon: tabIcon($0)) }
        let selected = PlayerBrowser.tabs.firstIndex(of: browser.tab)
        return ViewThatFits(in: .horizontal) {
            SegmentSwitch(items: items, selected: selected) { browser.tab = PlayerBrowser.tabs[$0] }
            SegmentSwitch(items: items, selected: selected, iconOnly: true) { browser.tab = PlayerBrowser.tabs[$0] }
        }
    }

    private func tabIcon(_ tab: BrowserCatalog.Source) -> String {
        switch tab {
        case .albums: return "square.grid.2x2"
        case .artists: return "person.2"
        case .genres: return "guitars"
        case .playlists: return "music.note.list"
        case .all: return "list.bullet"
        case .played: return "clock.arrow.circlepath"
        }
    }

    /// The search at the look of `SearchField`, with the field this page already had.
    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("", text: $browser.search, prompt: Text(L("Title, artist or album")))
                .textFieldStyle(.plain).focused($searching)
                .onChange(of: searching) { _, on in if on { pane = .browser } }
            if !browser.search.isEmpty {
                Button { browser.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
                }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Clear the search"))
                    .help(L("Clear the search"))
            }
        }
        .font(.body)
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Color.primary.opacity(searching ? 0.13 : 0.09), in: shape)
        .overlay(shape.strokeBorder(Color.brand.opacity(searching ? 0.7 : 0), lineWidth: 1.5))
    }

    /// Shuffle, lit when it is on: the pill of the house with the brand colours of a chosen control.
    private func shuffleButton(labels: Bool) -> some View {
        Button { player.shuffles.toggle() } label: {
            Group {
                if labels { Label(L("Shuffle"), systemImage: "shuffle") }
                else { Image(systemName: "shuffle") }
            }
            .font(.body.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(player.shuffles ? Color.brand : Color.primary)
            .background(player.shuffles ? Color.brand.opacity(0.22) : Color.primary.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(L("Shuffle"))
        .accessibilityLabel(L("Shuffle")).accessibilityValue(player.shuffles ? L("On") : L("Off"))
    }

    private var groupList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(browser.groups) { group in
                        GroupRow(name: group.name, selected: browser.picked == group.id) {
                            focus(.groups)
                            browser.pick(group.id)
                        }
                    }
                }
            }
            .onChange(of: browser.picked) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .accessibilityLabel(browser.tab.title)
    }

    private var emptyMessage: String {
        if !browser.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("No matching tracks.") }
        if browser.tab == .playlists && browser.groups.isEmpty { return L("No playlist yet") }
        if browser.showsPlaylist { return browser.missingTracks > 0 ? missingMessage : L("This playlist is empty.") }
        if browser.showsGroups { return L("Nothing here yet.") }
        return L("No tracks in the collection.")
    }

    private var missingMessage: String { L("%@ not found", "\(browser.missingTracks)") }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if browser.showsGrid { albumsGrid } else { tracksTable }
                if browser.displayedIDs.isEmpty {
                    EmptyState(symbol: tabIcon(browser.tab), title: emptyMessage)
                }
                if model.source == nil, library.connected.isEmpty {
                    Button { model.playerPage = false } label: { Label(L("Back"), systemImage: "chevron.left") }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: browser.selection.cursor) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    private var albumsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 10) {
            ForEach(browser.albums) { album in
                VStack(alignment: .leading, spacing: 2) {
                    LibraryCover(hash: album.coverHash, radius: 8).frame(width: 120, height: 120)
                    Text(album.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 120, alignment: .leading).padding(2)
                .modifier(BrowserItem(selected: browser.selection.ids.contains(album.id), outlined: true,
                    select: { choose(album.id) }, activate: { browser.open(album.id) }, drag: { browser.provider(for: album.id) }))
            }
        }
        .onGeometryChange(for: Int.self) { size in max(1, Int((size.size.width + 8) / 128)) } action: { columns = $0 }
    }

    private var tracksTable: some View {
        let queued = Set(player.queue.map { $0.url.path })
        return LazyVStack(spacing: 1) {
            ForEach(browser.rows) { row in
                let track = row.track
                HStack(spacing: 8) {
                    if browser.showsAlbum {
                        Text(track.trackNumber).font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 28)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title.isEmpty ? track.fileName : track.title).font(.body.weight(.medium)).lineLimit(1)
                        if !browser.showsAlbum {
                            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if queued.contains(track.path) {
                        Text(L("Already in queue")).font(.caption).foregroundStyle(Color.brand)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.brand.opacity(0.16), in: Capsule())
                    }
                    Text(Player.clock(Double(track.duration) / 1000))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).frame(height: 44)
                .modifier(BrowserItem(selected: browser.selection.ids.contains(row.id),
                    select: { choose(row.id) }, activate: { player.insert([track], at: player.queue.count) },
                    drag: { browser.provider(for: row.id) }))
            }
        }
    }

    private func choose(_ id: String) {
        focus(.browser)
        browser.selection.choose(id, in: browser.displayedIDs, modifiers: NSEvent.modifierFlags)
    }

    private func appendSelection() { player.insert(browser.selectedTracks(), at: player.queue.count) }

    private func handle(_ event: NSEvent) -> Bool {
        guard model.playerPage, !model.booth.shown, !visual.expanded, !visual.stage, !model.isBusy,
              let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true,
              window.attachedSheet == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.keyCode == 3 { searching = true; return true }
        guard flags.isEmpty || flags == .shift else { return false }
        if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        if event.keyCode == 48 { focus(pane == .queue ? .browser : .queue); return true }
        if window.firstResponder is NSTextView {
            guard searching else { return false }
            if event.keyCode == 53 { focus(.browser); if browser.opened != nil { browser.search = ""; browser.open(nil) }; return true }
            guard [125, 126, 36, 76].contains(event.keyCode) else { return false }
            focus(.browser)
        }
        if pane == .groups, browser.showsGroups {
            let ids = browser.groups.map(\.id)
            switch event.keyCode {
            case 125, 126:
                if let i = ids.firstIndex(where: { $0 == browser.picked }) {
                    let next = i + (event.keyCode == 125 ? 1 : -1)
                    if ids.indices.contains(next) { browser.pick(ids[next]) }
                }
                return true
            case 124, 36, 76:
                focus(.browser)
                if browser.selection.ids.isEmpty { browser.selection.step(1, in: browser.displayedIDs, extend: false) }
                return true
            default: break
            }
        }
        if event.keyCode == 123, flags.isEmpty, pane == .browser, browser.showsGroups {
            let i = browser.selection.cursor.flatMap { browser.displayedIDs.firstIndex(of: $0) } ?? 0
            if !browser.showsGrid || i % columns == 0 { focus(.groups); return true }
        }
        switch event.keyCode {
        case 123, 124:
            guard pane == .browser, browser.showsGrid else { return false }
            browser.selection.step(event.keyCode == 124 ? 1 : -1, in: browser.albumIDs, extend: flags == .shift)
        case 125, 126:
            let delta = event.keyCode == 125 ? 1 : -1
            if pane == .queue { selected.step(delta, in: player.lineup.ids, extend: flags == .shift) }
            else { browser.selection.step(delta * (browser.showsGrid ? columns : 1), in: browser.displayedIDs, extend: flags == .shift) }
        case 36, 76:
            guard flags.isEmpty else { return false }
            if !event.isARepeat {
                if pane == .browser { appendSelection() }
                else {
                    let chosen = selected.cursor.flatMap { selected.ids.contains($0) ? $0 : nil } ?? player.lineup.ids.first(where: selected.ids.contains)
                    if let chosen, let i = player.lineup.ids.firstIndex(of: chosen) { player.jump(to: i) }
                }
            }
        case 51, 117:
            guard pane == .queue, flags.isEmpty else { return false }
            let offsets = IndexSet(player.lineup.ids.indices.filter { selected.ids.contains(player.lineup.ids[$0]) })
            player.remove(offsets)
        case 53 where browser.opened != nil: browser.open(nil)
        case 53 where model.source == nil && library.connected.isEmpty: model.playerPage = false
        default: return false
        }
        return true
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
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .opacity(hovered ? 1 : 0).allowsHitTesting(hovered)
            .help(L("Remove from the queue"))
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

/// A group of the browser (an artist, a genre, a playlist): chosen, it takes the brand background.
private struct GroupRow: View {
    let name: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(name).font(.callout).lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.horizontal, 8)
                .background(selected ? Color.brand.opacity(0.22)
                            : hovered ? Color.primary.opacity(0.06) : .clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(name)
    }
}

private struct BrowserItem: ViewModifier {
    let selected: Bool
    /// An album tile: chosen, a border is drawn around it rather than a background laid under it.
    var outlined = false
    let select: () -> Void
    let activate: () -> Void
    let drag: () -> NSItemProvider
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(outlined ? Color.clear : (selected ? Color.brand.opacity(0.22)
                          : hovered ? Color.primary.opacity(0.06) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if outlined {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.brand, lineWidth: selected ? 2 : 0)
                }
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture(perform: select)
            .simultaneousGesture(TapGesture(count: 2).onEnded { activate() })
            .onDrag(drag)
    }
}

/// A drop remembers its target occurrence while AppKit delivers the payload asynchronously.
struct QueueDrop: DropDelegate {
    enum Place: Equatable { case header, before(UUID), end }
    let place: Place
    @Binding var marker: Place?
    let ids: [UUID]
    let receive: @MainActor ([String], Place) -> Void

    private func destination(_ info: DropInfo) -> Place {
        if case .before(let id) = place, info.location.y >= 24, let i = ids.firstIndex(of: id) {
            return i + 1 < ids.count ? .before(ids[i + 1]) : .end
        }
        return place
    }

    func dropEntered(info: DropInfo) { marker = destination(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        marker = destination(info)
        let internalMove = NSPasteboard(name: .drag).string(forType: .string)?.hasPrefix("occurrences:") == true
        return DropProposal(operation: internalMove ? (place == .header ? .forbidden : .move) : .copy)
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
