import Foundation

/// Where a long track was left, by file identity. The places are kept in `resume.json` in the
/// application's own folder: written a moment after a change, atomically, and never in the music.
public final class ResumeStore: @unchecked Sendable {
    /// Tracks shorter than this are never resumed.
    public static let longMinutes = 20.0
    /// A place closer than this to the start is not worth keeping.
    public static let startMargin = 60.0
    /// A place closer than this to the end is not worth keeping either.
    public static let endMargin = 30.0
    /// The place given back is moved this far back, so that the music is heard again.
    public static let rewind = 5.0
    /// Places kept: the oldest leave when the file grows past this.
    public static let limit = 2_000

    /// One place: seconds into the track, and the moment it was kept.
    public struct Entry: Codable, Equatable, Sendable {
        public var seconds: Double
        public var date: Date
        public init(seconds: Double, date: Date = Date()) {
            self.seconds = seconds
            self.date = date
        }
    }

    public static func file(in dataFolder: URL) -> URL {
        dataFolder.appendingPathComponent("resume.json", isDirectory: false)
    }

    /// The same key as the measured corrections: path, size, date, and the passage's index.
    public static func key(for track: Track) -> String { TrackFileKey.key(for: track) }
    public static func key(path: String, size: Int64, modified: Double, subTrack: Int? = nil) -> String {
        TrackFileKey.key(path: path, size: size, modified: modified, subTrack: subTrack)
    }

    /// Whether a track of this length is long enough to be resumed: twenty minutes or more.
    public static func shouldKeep(duration: Double) -> Bool {
        duration.isFinite && duration >= longMinutes * 60
    }

    /// The place to keep for `position`, or nil when it is not worth keeping: too near the start or
    /// the end. Only a long track is kept.
    public static func place(toStore position: Double, duration: Double) -> Double? {
        guard position.isFinite, shouldKeep(duration: duration) else { return nil }
        guard position >= startMargin, duration - position > endMargin else { return nil }
        return min(max(position, 0), duration)
    }

    /// Where to start again from a kept place: five seconds earlier, never before the start.
    public static func place(toResume seconds: Double, duration: Double? = nil) -> Double {
        guard seconds.isFinite else { return 0 }
        let end = duration.flatMap { $0.isFinite ? $0 : nil }
        let clamped = end.map { min(max(seconds, 0), $0) } ?? max(seconds, 0)
        return max(0, clamped - rewind)
    }

    private let file: URL
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "player.resume")
    private var records: [String: Entry]?
    private var dirty = false
    private var scheduled = false

    public init(file: URL) { self.file = file }

    /// The place kept for `key`, when it is still a place.
    public func place(for key: String) -> Entry? {
        lock.withLock { load(); return records?[key] }
    }

    /// Keeps `seconds` for `key`; a place that is not worth keeping is forgotten instead.
    @discardableResult
    public func remember(position: Double, duration: Double, for key: String, at date: Date = Date()) -> Double? {
        guard let place = ResumeStore.place(toStore: position, duration: duration) else {
            forget(key)
            return nil
        }
        remember(place, for: key, at: date)
        return place
    }

    /// Keeps `seconds` for `key` as it is: the caller has already decided that it is worth keeping.
    public func remember(_ seconds: Double, for key: String, at date: Date = Date()) {
        guard seconds.isFinite, seconds >= 0, !key.isEmpty else { return }
        let schedule = lock.withLock { () -> Bool in
            load()
            records?[key] = Entry(seconds: seconds, date: date)
            trim()
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    public func forget(_ key: String) {
        let schedule = lock.withLock { () -> Bool in
            load()
            guard records?.removeValue(forKey: key) != nil else { return false }
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    public func snapshot() -> [String: Entry] { lock.withLock { load(); return records ?? [:] } }

    public var count: Int { lock.withLock { load(); return records?.count ?? 0 } }

    /// Writes what is waiting now: called as the application quits.
    public func flush() { writer.sync { write() } }

    // MARK: The file

    private func trim() {
        guard let records, records.count > ResumeStore.limit else { return }
        let oldest = records.sorted {
            ($0.value.date, $0.key) < ($1.value.date, $1.key)
        }.prefix(records.count - ResumeStore.limit)
        for (key, _) in oldest { self.records?.removeValue(forKey: key) }
    }

    /// Reads each place on its own: one damaged entry does not lose the others.
    private func load() {
        guard records == nil else { return }
        guard let data = try? Data(contentsOf: file),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            records = [:]
            return
        }
        var found: [String: Entry] = [:]
        for (key, value) in object {
            guard JSONSerialization.isValidJSONObject(value),
                  let entryData = try? JSONSerialization.data(withJSONObject: value),
                  let entry = try? JSONDecoder().decode(Entry.self, from: entryData),
                  entry.seconds.isFinite, entry.seconds >= 0 else { continue }
            found[key] = entry
        }
        records = found
        trim()
    }

    private func write() {
        let copy: [String: Entry]? = lock.withLock {
            scheduled = false
            guard dirty else { return nil }
            dirty = false
            return records
        }
        guard let copy else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(copy).write(to: file, options: .atomic)
        } catch { lock.withLock { dirty = true } }
    }
}
