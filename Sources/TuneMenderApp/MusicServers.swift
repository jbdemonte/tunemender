import AppKit
import SwiftUI
import TuneMenderCore

/// Discovery lives only while the user has enabled local music servers.
@MainActor
final class MusicServers: ObservableObject {
    static let shared = MusicServers()
    @Published var enabled = UserDefaults.standard.bool(forKey: "musicServersEnabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "musicServersEnabled")
            restart()
        }
    }
    @Published private(set) var directory = ServerDirectory()
    @Published private(set) var searching = false
    private var scan: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var window: NSWindow?

    private init() { if enabled { restart() } }

    func available(_ item: ServerItem) -> Bool { enabled && directory.devices[item.udn] != nil }

    private func restart() {
        scan?.cancel()
        expiry?.cancel()
        searching = false
        if !enabled {
            directory = ServerDirectory()
            publish()
            return
        }
        refresh()
        expiry = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                let count = directory.devices.count
                directory.expire(at: Date())
                if count != directory.devices.count { publish() }
            }
        }
    }

    private func publish() {
        PlayQueue.serversChanged(Set(directory.devices.keys))
        AppModel.current?.player.serversChanged()
    }

    func refresh() {
        guard enabled else { return }
        scan?.cancel()
        scan = Task {
            while !Task.isCancelled {
                searching = true
                let found = await MusicServer.discover()
                guard !Task.isCancelled, enabled else { break }
                searching = false
                for device in found { directory.receive(device) }
                directory.expire(at: Date())
                publish()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func show() {
        if window == nil {
            let view = ServerBrowser(store: self)
            let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
            panel.title = L("Music servers")
            panel.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            panel.setContentSize(NSSize(width: 780, height: 520))
            panel.isReleasedWhenClosed = false
            panel.center()
            window = panel
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct ServerSettings: View {
    @ObservedObject private var store = MusicServers.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("Discover UPnP and DLNA music servers"), isOn: $store.enabled)
            Text(L("Look for music servers on this local network. Your library stays on this Mac."))
                .font(.caption).foregroundStyle(.secondary)
            if store.enabled { Button(L("Music servers")) { store.show() } }
        }
    }
}

struct ServerSection: View {
    @ObservedObject private var store = MusicServers.shared
    var body: some View {
        Button(action: store.show) { Label(L("Music servers"), systemImage: "server.rack") }
    }
}

private struct ServerBrowser: View {
    @ObservedObject var store: MusicServers
    @State private var selected: String?
    @State private var path: [ServerObject] = []
    @State private var items: [ServerObject] = []
    @State private var next: Int?
    @State private var query = ""
    @State private var submitted = ""
    @State private var loading = false
    @State private var problem = false
    @State private var request: Task<Void, Never>?

    private var current: MusicServer? { selected.flatMap { store.directory.devices[$0] } }
    private var sorted: [MusicServer] {
        store.directory.devices.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle(L("Discover UPnP and DLNA music servers"), isOn: $store.enabled)
                Spacer()
                if store.searching { ProgressView().controlSize(.small) }
                Button(L("Refresh")) { store.refresh(); load() }.disabled(!store.enabled)
            }.padding()
            Divider()
            if !store.enabled {
                ContentUnavailableView(L("Music servers"), systemImage: "server.rack", description:
                    Text(L("Look for music servers on this local network. Your library stays on this Mac.")))
            } else {
                HSplitView {
                    List(sorted, selection: $selected) { server in
                        Label(server.name, systemImage: "externaldrive.connected.to.line.below").tag(server.id)
                    }.frame(minWidth: 140, idealWidth: 180, maxWidth: 300)
                    if let current { browser(current) }
                    else {
                        ContentUnavailableView(sorted.isEmpty ? L("No music server found.") : L("Choose a music server."),
                                               systemImage: "server.rack")
                    }
                }
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .onChange(of: selected) { _, _ in path = []; query = ""; submitted = ""; load() }
        .onChange(of: current?.location.url) { _, _ in load() }
        .onChange(of: store.enabled) { _, enabled in if !enabled { selected = nil; path = []; load() } }
        .onDisappear { request?.cancel() }
    }

    private func browser(_ server: MusicServer) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button { _ = path.popLast(); query = ""; submitted = ""; load() } label: {
                    Image(systemName: "chevron.left")
                }.disabled(path.isEmpty)
                Text(path.last?.title ?? server.name).lineLimit(1).font(.headline)
                Spacer()
                TextField(L("Search"), text: $query).textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 210).onSubmit { submitted = query.trimmingCharacters(in: .whitespaces); load() }
                if !submitted.isEmpty {
                    Button { query = ""; submitted = ""; load() } label: { Image(systemName: "xmark.circle") }
                }
            }.padding(10)
            Divider()
            List {
                ForEach(items) { item in
                    HStack {
                        ServerArt(server: server, item: item)
                        VStack(alignment: .leading) {
                            Text(verbatim: item.title).lineLimit(1)
                            let subtitle = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !subtitle.isEmpty { Text(verbatim: subtitle).lineLimit(1).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if item.container {
                            Button { path.append(item); query = ""; submitted = ""; load() } label: {
                                Image(systemName: "chevron.right")
                            }
                        } else if let track = item.track {
                            if item.duration > 0 { Text(Player.clock(item.duration)).monospacedDigit().foregroundStyle(.secondary) }
                            Button { play(track, now: true) } label: { Image(systemName: "play.fill") }.help(L("Play"))
                            Button { play(track, now: false) } label: { Image(systemName: "plus") }.help(L("Add to the queue"))
                        }
                    }
                    .buttonStyle(.borderless)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if item.container { path.append(item); query = ""; submitted = ""; load() }
                        else if let track = item.track { play(track, now: true) }
                    }
                }
                if loading { ProgressView().controlSize(.small) }
                else if problem {
                    Text(L("The server could not complete this request. Some servers do not support search."))
                    Button(L("Retry")) { load(next ?? 0) }
                } else if let next { Button(L("Load more")) { load(next) } }
                else if items.isEmpty { Text(L("No playable track.")) }
            }
        }
    }

    private func play(_ track: Track, now: Bool) {
        guard let model = AppModel.current, !model.isBusy, model.launch != .undecided else { return }
        model.player.openFiles([track], startsPlaying: now)
    }

    private func load(_ offset: Int = 0) {
        request?.cancel()
        if offset == 0 { items = []; next = nil }
        problem = false
        loading = false
        guard store.enabled, let current else { return }
        let container = path.last?.id.objectID ?? "0"
        let query = submitted.isEmpty ? nil : submitted
        loading = true
        request = Task {
            do {
                let page = try await current.browse(container, offset: offset, search: query)
                guard !Task.isCancelled else { return }
                var seen = Set(items.map(\.id))
                items += page.objects.filter { seen.insert($0.id).inserted }
                next = page.next
            } catch {
                guard !Task.isCancelled else { return }
                problem = true
            }
            loading = false
        }
    }
}

private struct ServerArt: View {
    let server: MusicServer
    let item: ServerObject
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else { Image(systemName: item.container ? "folder" : "music.note").foregroundStyle(.secondary) }
        }
        .frame(width: 36, height: 36)
        .task(id: item.artwork) {
            image = nil
            guard let url = item.artwork, let data = try? await server.artwork(url), !Task.isCancelled else { return }
            image = Thumbnails.make(data, maxSide: 88)
        }
    }
}
