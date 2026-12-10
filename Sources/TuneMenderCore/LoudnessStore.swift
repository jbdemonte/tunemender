import Foundation

/// The identity a measured correction is kept under: the file's path, its size and its date, and the
/// index of the passage when the track is one passage of a CUE sheet or console file.
public enum TrackFileKey {
    /// `path|size|date`, or `index:path|size|date` for a passage. The date is in whole seconds.
    public static func key(path: String, size: Int64, modified: Double, subTrack: Int? = nil) -> String {
        let date = modified.isFinite ? Int(modified) : 0
        return "\(CueTrack.key(path, subTrack))|\(size)|\(date)"
    }

    /// The key of `track` as its file is now on the disk. A file that cannot be asked keeps the size
    /// and date the track already knew, when it knew them.
    public static func key(for track: Track) -> String {
        // Asked of the disk each time: a URL keeps what it was told a moment ago.
        let values = try? FileManager.default.attributesOfItem(atPath: track.url.path)
        let found = (values?[.size] as? NSNumber)?.int64Value ?? 0
        let size = found > 0 ? found : track.fileSize
        let modified = (values?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let date = modified.isFinite ? Int(modified) : 0
        // The track's own key keeps the passages of one file apart.
        return "\(track.trackKey)|\(size)|\(date)"
    }
}

/// The volume corrections measured by TuneMender itself, by file identity. The list is kept in
/// `loudness.json` in the application's own folder: written a moment after a change, atomically,
/// and never in the music.
public final class LoudnessStore: @unchecked Sendable {
    /// Corrections kept: the oldest leave when the file grows past this.
    public static let limit = 50_000

    public static func file(in dataFolder: URL) -> URL {
        dataFolder.appendingPathComponent("loudness.json", isDirectory: false)
    }

    /// The key the corrections are kept under; the same identity as a resumed place.
    public static func key(for track: Track) -> String { TrackFileKey.key(for: track) }
    public static func key(path: String, size: Int64, modified: Double, subTrack: Int? = nil) -> String {
        TrackFileKey.key(path: path, size: size, modified: modified, subTrack: subTrack)
    }

    private let file: URL
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "player.loudness")
    /// The corrections, and the order they entered in, so that the oldest can leave.
    private var values: [String: Double]?
    private var order: [String] = []
    private var dirty = false
    private var scheduled = false

    public init(file: URL) { self.file = file }

    /// The correction kept for `key`, in decibels; nil when none is.
    public func decibels(for key: String) -> Double? {
        lock.withLock { load(); return values?[key] }
    }

    /// Keeps a correction for `key`, in decibels. A value outside ±12 dB is brought back inside.
    public func set(_ decibels: Double, for key: String) {
        guard decibels.isFinite, !key.isEmpty else { return }
        let correction = min(12, max(-12, decibels))
        let schedule = lock.withLock { () -> Bool in
            load()
            if values?[key] == nil { order.append(key) }
            values?[key] = correction
            trim()
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    /// Forgets the correction of `key`.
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

    /// The corrections as they are now, by key. The oldest are the first of the order but a
    /// dictionary keeps none: this is for checks, not for the file.
    public func snapshot() -> [String: Double] { lock.withLock { load(); return values ?? [:] } }

    public var count: Int { lock.withLock { load(); return values?.count ?? 0 } }

    /// Writes what is waiting now: called as the application quits.
    public func flush() { writer.sync { write() } }

    // MARK: The file

    private func trim() {
        guard order.count > LoudnessStore.limit else { return }
        let drop = order.count - LoudnessStore.limit
        for key in order.prefix(drop) { values?[key] = nil }
        order.removeFirst(drop)
    }

    /// Reads the file entry by entry: one damaged value does not lose the others, and a file that
    /// is not an object gives nothing. The order of the keys is read from the text, so that the
    /// oldest still leave first after a relaunch.
    private func load() {
        guard values == nil else { return }
        var found: [String: Double] = [:]
        if let data = try? Data(contentsOf: file),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (key, raw) in object {
                guard !(raw is Bool), let number = raw as? NSNumber else { continue }
                let value = number.doubleValue
                guard value.isFinite else { continue }
                found[key] = min(12, max(-12, value))
            }
        }
        var kept: [String] = []
        var seen: Set<String> = []
        if let data = try? Data(contentsOf: file) {
            for key in LoudnessStore.orderedKeys(in: data) where found[key] != nil {
                if seen.insert(key).inserted { kept.append(key) }
            }
        }
        // Keys the scan did not see still count; they go after the others.
        for key in found.keys.sorted() where seen.insert(key).inserted { kept.append(key) }
        values = found
        order = kept
        // A file written by another version may already be over the limit.
        if order.count > LoudnessStore.limit {
            for key in order.prefix(order.count - LoudnessStore.limit) { values?[key] = nil }
            order.removeFirst(order.count - LoudnessStore.limit)
        }
    }

    private func write() {
        let copy: (values: [String: Double], order: [String])? = lock.withLock {
            scheduled = false
            guard dirty else { return nil }
            dirty = false
            return values.map { (values: $0, order: order) }
        }
        guard let copy else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LoudnessStore.json(values: copy.values, order: copy.order).write(to: file, options: .atomic)
        } catch { lock.withLock { dirty = true } }
    }

    /// A JSON object whose keys stay in `order`, one decimal number each.
    private static func json(values: [String: Double], order: [String]) -> Data {
        var text = "{"
        var first = true
        for key in order {
            guard let value = values[key] else { continue }
            if !first { text += "," }
            first = false
            text += quoted(key) + ":" + String(value)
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
