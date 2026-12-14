import Foundation

extension Track {
    public var genreKey: String? {
        let key = LibraryGrouper.normalize(genre ?? "")
        return key.isEmpty ? nil : key
    }

    /// The key the collection groups albums under: the folder that stands for the album, and the
    /// album name without case, accents or punctuation. Nil when the track names no album, as a file
    /// opened from the Finder does not.
    public var albumKey: String? {
        let title = LibraryGrouper.normalize(album)
        guard !title.isEmpty else { return nil }
        let folder = url.deletingLastPathComponent().path
        let last = (folder as NSString).lastPathComponent
        let root = LibraryGrouper.isDiscFolder(last) ? (folder as NSString).deletingLastPathComponent : folder
        return root + "\u{1}" + title
    }
}

/// The equaliser settings kept for albums, by the key the collection groups albums under. They are
/// kept in `album-sound.json` in the application's own folder: written a moment after a change,
/// atomically, and never in the music.
public final class AlbumSound: @unchecked Sendable {
    /// Settings kept: the oldest leave when the file grows past this.
    public static let limit = 2_000

    public static func file(in dataFolder: URL) -> URL {
        dataFolder.appendingPathComponent("album-sound.json", isDirectory: false)
    }

    /// The key the setting of `track`'s album is kept under; nil when the track names no album.
    public static func key(for track: Track) -> String? { track.albumKey }

    private let file: URL
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "player.albumsound")
    /// The settings, and the order they entered in, so that the oldest can leave.
    private var values: [String: Equaliser]?
    private var order: [String] = []
    private var dirty = false
    private var scheduled = false

    public init(file: URL) { self.file = file }

    /// The setting kept for `key`; nil when none is.
    public func equaliser(for key: String) -> Equaliser? {
        lock.withLock { load(); return values?[key] }
    }

    /// Keeps a setting for `key`. An empty key is ignored.
    public func set(_ equaliser: Equaliser, for key: String) {
        guard !key.isEmpty else { return }
        let schedule = lock.withLock { () -> Bool in
            load()
            if values?[key] == nil { order.append(key) }
            values?[key] = equaliser
            trim()
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    /// Forgets the setting of `key`.
    public func forget(_ key: String) {
        let schedule = lock.withLock { () -> Bool in
            load()
            guard values?.removeValue(forKey: key) != nil else { return false }
            order.removeAll { $0 == key }
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    /// The settings as they are now, by key. The oldest are the first of the order but a dictionary
    /// keeps none: this is for checks, not for the file.
    public func snapshot() -> [String: Equaliser] { lock.withLock { load(); return values ?? [:] } }

    public var count: Int { lock.withLock { load(); return values?.count ?? 0 } }

    /// Writes what is waiting now: called as the application quits.
    public func flush() { writer.sync { write() } }

    // MARK: The file

    private func trim() {
        guard order.count > AlbumSound.limit else { return }
        let drop = order.count - AlbumSound.limit
        for key in order.prefix(drop) { values?[key] = nil }
        order.removeFirst(drop)
    }

    /// Reads the file entry by entry: one damaged setting does not lose the others, and a file that
    /// is not an object gives nothing. The order of the keys is read from the text, so that the
    /// oldest still leave first after a relaunch.
    private func load() {
        guard values == nil else { return }
        var found: [String: Equaliser] = [:]
        if let data = try? Data(contentsOf: file),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, raw) in object {
                guard let entry = raw as? [String: Any],
                      let body = try? JSONSerialization.data(withJSONObject: entry),
                      let equaliser = try? JSONDecoder().decode(Equaliser.self, from: body) else { continue }
                found[key] = equaliser
            }
        }
        var kept: [String] = []
        var seen: Set<String> = []
        if let data = try? Data(contentsOf: file) {
            for key in AlbumSound.orderedKeys(in: data) where found[key] != nil {
                if seen.insert(key).inserted { kept.append(key) }
            }
        }
        // Keys the scan did not see still count; they go after the others.
        for key in found.keys.sorted() where seen.insert(key).inserted { kept.append(key) }
        values = found
        order = kept
        // A file written by another version may already be over the limit.
        if order.count > AlbumSound.limit {
            for key in order.prefix(order.count - AlbumSound.limit) { values?[key] = nil }
            order.removeFirst(order.count - AlbumSound.limit)
        }
    }

    private func write() {
        let copy: (values: [String: Equaliser], order: [String])? = lock.withLock {
            scheduled = false
            guard dirty else { return nil }
            dirty = false
            return values.map { (values: $0, order: order) }
        }
        guard let copy else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AlbumSound.json(values: copy.values, order: copy.order).write(to: file, options: .atomic)
        } catch { lock.withLock { dirty = true } }
    }

    /// A JSON object whose keys stay in `order`, each value an equaliser.
    private static func json(values: [String: Equaliser], order: [String]) -> Data {
        var text = "{"
        var first = true
        for key in order {
            guard let value = values[key],
                  let encoded = try? JSONEncoder().encode(value),
                  let body = String(data: encoded, encoding: .utf8) else { continue }
            if !first { text += "," }
            first = false
            text += quoted(key) + ":" + body
        }
        return Data((text + "}").utf8)
    }

    private static func quoted(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    /// The keys of the object in the order the text writes them. Only a guide: the values are read
    /// by `JSONSerialization`, which tolerates what this scan may not follow.
    private static func orderedKeys(in data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #""((?:\\.|[^"\\])*)"\s*:"#) else { return [] }
        var keys: [String] = []
        let whole = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, range: whole) { match, _, _ in
            guard let match, match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound,
                  let range = Range(match.range(at: 1), in: text) else { return }
            // The capture is the inside of its quotes: putting the quotes back makes a JSON string.
            let inside = String(text[range])
            if let decoded = try? JSONDecoder().decode(String.self, from: Data(("\"\(inside)\"").utf8)) {
                keys.append(decoded)
            }
        }
        return keys
    }
}
