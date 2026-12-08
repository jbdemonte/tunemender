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
    private enum Pane { case queue, browser }
    @State private var pane: Pane = .browser
    @FocusState private var searching: Bool
    @State private var columns = 1
    @State private var target: QueueDrop.Place?

    var body: some View {
        GeometryReader { area in
            VStack(spacing: 0) {
                header
                Divider()
                HStack(spacing: 0) {
                    queue.frame(width: min(420, max(300, area.size.width / 3)))
                    Divider()
                    browse.frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            browser.attach(library)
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

    private func focus(_ next: Pane) {
        pane = next
        searching = false
        if let window = NSApp.keyWindow, window.firstResponder is NSText { window.makeFirstResponder(nil) }
    }

    private var header: some View {
        let track = player.current
        return HStack(spacing: 10) {
            CoverThumbnail(image: player.cover ?? player.albumFolder.flatMap { model.thumbnails[$0] }, side: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(track.map { $0.title.isEmpty ? $0.url.deletingPathExtension().lastPathComponent : $0.title } ?? L("No track"))
                    .font(.headline).lineLimit(1)
                Text([track?.artist ?? "", player.albumName].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
        .padding(.horizontal, 12).frame(height: 96)
        .contentShape(Rectangle())
        .overlay { if target == .header { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brand, lineWidth: 2) } }
        .onDrop(of: [.text], delegate: drop(at: .header))
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Listening queue")).font(.headline)
                Spacer()
                Text("\(player.queue.count) · " + Player.clock(player.queue.reduce(0.0) { $0 + Double($1.lengthMilliseconds) / 1000 }))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(10)
            if player.shuffles {
                HStack {
                    Text(L("Shuffle plays tracks in a different order.")).font(.caption)
                    Spacer()
                    Button(L("Off")) { player.shuffles = false }
                }.padding(.horizontal, 10).padding(.bottom, 6)
            }
            Divider()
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
                                    Text(L("Drag tracks or albums here, or double-click a track on the right."))
                                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(18)
                                }
                            }
                            .frame(minHeight: max(28, box.size.height - CGFloat(player.queue.count) * 36))
                            .contentShape(Rectangle())
                            .onTapGesture { focus(.queue) }
                            .overlay(alignment: .top) { insertionLine(.end) }
                            .onDrop(of: [.text], delegate: drop(at: .end))
                        }
                    }
                    .onChange(of: selected.cursor) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            Divider()
            HStack {
                Button(L("Clear queue")) { player.clearRest() }
                Spacer()
                Button(L("Save as playlist…")) { model.playlists.saveQueue(player.queue) }
            }
            .controlSize(.small).padding(8).disabled(player.queue.isEmpty)
        }
    }

    private func queueRow(_ track: Track, index: Int, id: UUID) -> some View {
        let current = id == player.lineup.currentID
        let image = player.lookup?(track.url)?.cover ?? model.thumbnails[track.url.deletingLastPathComponent()]
        return HStack(spacing: 6) {
            Text("\(index + 1)").font(.caption2).monospacedDigit().frame(minWidth: 16)
            CoverThumbnail(image: image, side: 28).clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(alignment: .bottomTrailing) {
                    if current { Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                        .font(.system(size: 9)).foregroundStyle(.white).padding(2).background(Color.brand, in: Circle()) }
                }
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title.isEmpty ? track.url.deletingPathExtension().lastPathComponent : track.title).lineLimit(1)
                Text(track.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            Text(Player.clock(Double(track.lengthMilliseconds) / 1000)).font(.caption).monospacedDigit()
            Button { player.remove(at: index) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless).help(L("Remove from the queue"))
        }
        .padding(.horizontal, 6).frame(height: 36)
        .background(selected.ids.contains(id) ? Color.accentColor.opacity(0.22) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { focus(.queue); selected.choose(id, in: player.lineup.ids, modifiers: NSEvent.modifierFlags) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { player.jump(to: index) })
        .onDrag {
            library.dragging = []
            model.draggingAlbums = []
            let ids = selected.ids.contains(id) ? player.lineup.ids.filter(selected.ids.contains) : [id]
            return NSItemProvider(object: ("occurrences:" + ids.map(\.uuidString).joined(separator: "\n")) as NSString)
        }
        .overlay(alignment: .top) { insertionLine(.before(id)) }
        .onDrop(of: [.text], delegate: drop(at: .before(id)))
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
            Picker(L("Music"), selection: $browser.tab) {
                Text(L("Albums")).tag(PlayerBrowser.Tab.albums)
                Text(L("Everything")).tag(PlayerBrowser.Tab.all)
            }.pickerStyle(.segmented).labelsHidden()
            TextField(L("Title, artist or album"), text: $browser.search)
                .textFieldStyle(.roundedBorder).focused($searching)
                .onChange(of: searching) { _, on in if on { pane = .browser } }
            if browser.showsAlbum, let album = browser.album {
                Button { browser.open(nil) } label: { Label(L("Albums"), systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                HStack(spacing: 8) {
                    LibraryCover(hash: album.coverHash).frame(width: 44, height: 44)
                    VStack(alignment: .leading) {
                        Text(album.title).font(.headline).lineLimit(1)
                        Text([album.artist, album.year].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Button(L("Add all")) { player.insert(album.tracks, at: player.queue.count) }
                    Button(L("Play")) { player.playNow(album.tracks) }
                }.controlSize(.small)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    if browser.showsGrid { albumsGrid } else { tracksTable }
                    if browser.displayedIDs.isEmpty {
                        Text(browser.search.isEmpty ? L("No tracks in the collection.") : L("No matching tracks."))
                            .foregroundStyle(.secondary).padding()
                    }
                    if model.source == nil, library.connected.isEmpty {
                        Button { model.playerPage = false } label: { Label(L("Back"), systemImage: "chevron.left") }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onChange(of: browser.selection.cursor) { _, id in if let id { proxy.scrollTo(id) } }
            }
            if browser.truncated {
                Text(L("Showing the first 1,500 tracks.")).font(.caption).foregroundStyle(.secondary)
            }
            if !browser.selection.ids.isEmpty {
                Button(L("Add") + " (\(browser.selection.ids.count))") { appendSelection() }
            }
        }.padding(10)
    }

    private var albumsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 10) {
            ForEach(browser.albums) { album in
                VStack(alignment: .leading, spacing: 2) {
                    LibraryCover(hash: album.coverHash).frame(width: 120, height: 120)
                    Text(album.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 120, alignment: .leading).padding(2)
                .modifier(BrowserItem(selected: browser.selection.ids.contains(album.id),
                    select: { choose(album.id) }, activate: { browser.open(album.id) }, drag: { browser.provider(for: album.id) }))
            }
        }
        .onGeometryChange(for: Int.self) { size in max(1, Int((size.size.width + 8) / 128)) } action: { columns = $0 }
    }

    private var tracksTable: some View {
        let queued = Set(player.queue.map { $0.url.path })
        return LazyVStack(spacing: 1) {
            ForEach(browser.rows) { track in
                HStack(spacing: 6) {
                    if browser.showsAlbum { Text(track.trackNumber).frame(width: 26).font(.caption.monospacedDigit()) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title.isEmpty ? track.fileName : track.title).lineLimit(1)
                        if !browser.showsAlbum {
                            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 1)
                    if queued.contains(track.path) {
                        Text(L("Already in queue")).font(.caption2).padding(.horizontal, 5)
                            .background(Color.brand.opacity(0.18), in: Capsule())
                    }
                    Text(Player.clock(Double(track.duration) / 1000)).font(.caption.monospacedDigit())
                }
                .padding(.horizontal, 4).frame(height: 34)
                .modifier(BrowserItem(selected: browser.selection.ids.contains(track.id),
                    select: { choose(track.id) }, activate: { player.insert([track], at: player.queue.count) },
                    drag: { browser.provider(for: track.id) }))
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

private struct BrowserItem: ViewModifier {
    let selected: Bool
    let select: () -> Void
    let activate: () -> Void
    let drag: () -> NSItemProvider

    func body(content: Content) -> some View {
        content.background(selected ? Color.accentColor.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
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
        if case .before(let id) = place, info.location.y >= 18, let i = ids.firstIndex(of: id) {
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
        let group = DispatchGroup(), lock = NSLock()
        var texts = [String?](repeating: nil, count: providers.count)
        // Start loading during the drop callback, while the pasteboard grant is valid.
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: NSString.self) { item, _ in
                lock.withLock { texts[i] = item as? String }
                group.leave()
            }
        }
        group.notify(queue: .main) { receive(texts.compactMap { $0 }, destination) }
        return true
    }
}
