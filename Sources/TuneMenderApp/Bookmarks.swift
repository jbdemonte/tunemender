import SwiftUI
import TuneMenderCore

@MainActor
final class Bookmarks: ObservableObject {
    static let shared = Bookmarks()
    private let file = LibraryIndex.supportDirectory.appendingPathComponent("bookmarks.json")
    @Published private(set) var items = [MusicBookmark]()
    private var window: NSWindow?
    private var failed = false

    private init() {
        do { items = try MusicBookmark.load(from: file) }
        catch { failed = true }
    }

    private func edit(_ change: (inout [MusicBookmark]) -> Void) {
        var next = items
        change(&next)
        do {
            if failed { throw CocoaError(.fileReadCorruptFile) }
            try MusicBookmark.save(next, to: file)
            items = next
        } catch { NSAlert(error: error).runModal() }
    }

    func add(_ tracks: [Track]) {
        edit { list in
            var keys = Set(list.map(\.key))
            for track in tracks where keys.insert(track.trackKey).inserted { list.append(MusicBookmark(track)) }
        }
    }

    func move(_ source: IndexSet, _ target: Int) { edit { $0.move(fromOffsets: source, toOffset: target) } }
    func remove(_ id: UUID) { edit { $0.removeAll { $0.id == id } } }

    private func input(_ title: String, _ initial: String) -> String? {
        let prompt = NSAlert()
        prompt.messageText = title
        let box = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        box.stringValue = initial
        prompt.accessoryView = box
        prompt.addButton(withTitle: L("Save"))
        prompt.addButton(withTitle: L("Cancel"))
        prompt.window.initialFirstResponder = box
        guard prompt.runModal() == .alertFirstButtonReturn else { return nil }
        return box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func link() {
        guard let text = input(L("Add a web link"), "https://") else { return }
        guard let value = MusicBookmark(link: text) else { NSAlert(error: URLError(.badURL)).runModal(); return }
        edit { if !$0.contains(where: { $0.key == value.key }) { $0.append(value) } }
    }

    func rename(_ item: MusicBookmark) {
        guard let text = input(L("Rename"), item.name), !text.isEmpty else { return }
        edit { if let i = $0.firstIndex(where: { $0.id == item.id }) { $0[i].name = text } }
    }

    func relink(_ item: MusicBookmark) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var copy = item
        guard copy.relink(to: url), !items.contains(where: { $0.key == copy.key && $0.id != item.id })
        else { NSAlert(error: CocoaError(.fileReadUnsupportedScheme)).runModal(); return }
        edit { if let i = $0.firstIndex(where: { $0.id == item.id }) { $0[i] = copy } }
    }

    func open(_ item: MusicBookmark, play: Bool = true) {
        if let link = item.link, MusicBookmark.accepts(link) { NSWorkspace.shared.open(link); return }
        guard let track = item.item?.track, let model = AppModel.current,
              model.launch != .undecided, !model.isBusy else { return }
        Task {
            let present = await Self.present(track)
            guard present else { show(); return }
            guard !model.isBusy else { return }
            model.player.openFiles([track], startsPlaying: play)
        }
    }

    static func present(_ track: Track) async -> Bool {
        if let server = track.serverItem { return MusicServers.shared.available(server) }
        return await Task.detached { track.url.isFileURL && FileManager.default.isReadableFile(atPath: track.url.path) }.value
    }

    func show() {
        if window == nil {
            let view = BookmarkList(store: self)
            let panel = NSWindow(contentViewController: NSHostingController(rootView: view))
            panel.title = L("Bookmarks")
            panel.isReleasedWhenClosed = false
            panel.setContentSize(NSSize(width: 640, height: 420))
            panel.center()
            window = panel
        }
        window?.makeKeyAndOrderFront(nil)
        if failed { NSAlert(error: CocoaError(.fileReadCorruptFile)).runModal() }
    }
}

struct BookmarkMenu: View {
    @ObservedObject var player: Player
    @ObservedObject private var store = Bookmarks.shared
    var body: some View {
        Button(L("Bookmark this track")) { if let current = player.current { store.add([current]) } }
            .disabled(player.current == nil)
        Button(L("Bookmarks") + "…") { store.show() }
        Button(L("Add a web link")) { store.link() }
        Divider()
        ForEach(store.items.prefix(30)) { item in
            Button { store.open(item) } label: {
                Label(item.name, systemImage: item.link == nil ? "music.note" : "safari")
            }
        }
    }
}

private struct BookmarkList: View {
    @ObservedObject var store: Bookmarks
    var body: some View {
        VStack {
            HStack {
                Button(L("Add a web link")) { store.link() }
                Spacer()
            }
            List {
                ForEach(store.items) { item in BookmarkRow(store: store, item: item) }
                    .onMove(perform: store.move)
            }
        }.padding().frame(minWidth: 480, minHeight: 280)
    }
}

private struct BookmarkRow: View {
    let store: Bookmarks
    let item: MusicBookmark
    @State private var missing = false
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.name).lineLimit(1)
                if missing { Text(L("Unavailable")).foregroundStyle(.orange) }
                Text(item.item?.path ?? item.link?.absoluteString ?? "").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(item.link == nil ? L("Play") : L("Open")) { store.open(item) }.disabled(missing)
            Menu {
                if item.item != nil {
                    Button(L("Add to the queue")) { store.open(item, play: false) }.disabled(missing)
                    if item.item?.serverItem == nil { Button(L("Locate file…")) { store.relink(item) } }
                }
                Button(L("Rename")) { store.rename(item) }
                Button(L("Remove"), role: .destructive) { store.remove(item.id) }
            } label: { Image(systemName: "ellipsis.circle") }
            .fixedSize().accessibilityLabel(L("Bookmarks"))
        }
        .buttonStyle(.borderless)
        .task(id: item.key) {
            guard let track = item.item?.track else { return }
            repeat {
                let present = await Bookmarks.present(track)
                guard !Task.isCancelled else { return }
                missing = !present
                try? await Task.sleep(for: .seconds(5))
            } while !Task.isCancelled
        }
    }
}
