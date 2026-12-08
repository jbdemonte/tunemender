import SwiftUI
import Combine
import TuneMenderCore

extension BrowserCatalog.Source {
    var title: String {
        switch self {
        case .all: return L("Everything")
        case .albums: return L("Albums")
        case .artists: return L("Artists")
        case .genres: return L("Genres")
        case .playlists: return L("Playlists")
        case .played: return L("Already played")
        }
    }
}

/// Both browsers observe the same index. Publish after applying the new values from the stores.
@MainActor
final class MusicBrowserLibrary {
    let catalog = BrowserCatalog()
    let changed = PassthroughSubject<Void, Never>()
    private var subscriptions = Set<AnyCancellable>()

    init(_ library: LibraryStore, _ playlists: Playlists) {
        library.$tracks.sink { [weak self] in self?.catalog.tracks = $0; self?.changed.send() }.store(in: &subscriptions)
        library.$albums.sink { [weak self] in self?.catalog.albums = $0; self?.changed.send() }.store(in: &subscriptions)
        library.$artists.sink { [weak self] in self?.catalog.artists = $0; self?.changed.send() }.store(in: &subscriptions)
        playlists.$store.sink { [weak self] in self?.catalog.playlists = $0.playlists; self?.changed.send() }.store(in: &subscriptions)
    }
}

/// Music can cross from either browser to a queue without losing order, duplicates or newlines in paths.
enum BrowserDrag {
    static func tracks(_ paths: [String]) -> NSItemProvider {
        let data = try! JSONEncoder().encode(paths)
        return NSItemProvider(object: ("tracks:" + String(decoding: data, as: UTF8.self)) as NSString)
    }

    static func paths(_ text: String) -> [String]? {
        if text.hasPrefix("track:") { return [String(text.dropFirst(6))] }
        guard text.hasPrefix("tracks:") else { return nil }
        return (try? JSONDecoder().decode([String].self, from: Data(text.dropFirst(7).utf8))) ?? []
    }

    @MainActor static func read(_ providers: [NSItemProvider], then: @escaping @MainActor ([String]) -> Void) {
        let group = DispatchGroup(), lock = NSLock()
        var texts = [String?](repeating: nil, count: providers.count)
        // Load during the drop callback, while AppKit's pasteboard grant is valid.
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: NSString.self) { item, _ in
                lock.withLock { texts[i] = item as? String }
                group.leave()
            }
        }
        group.notify(queue: .main) { then(texts.compactMap { $0 }) }
    }
}
