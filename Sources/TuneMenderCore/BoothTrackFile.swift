import Foundation

/// Small enough to keep after the decoded sound and waveform are released: what a deck remembers
/// of one file from one session to the next.
public struct BoothTrackFile: Codable, Equatable, Sendable {
    public struct Mark: Codable, Equatable, Sendable {
        public var position: Double
        public var name: String
        public init(_ position: Double, name: String = "") { self.position = position; self.name = name }
    }
    public struct Loop: Codable, Equatable, Sendable {
        public var start: Double
        public var beats: Double
        public init(start: Double, beats: Double) { self.start = start; self.beats = beats }

        /// The loop in seconds of the track, once a beat is known.
        public func range(period: Double) -> ClosedRange<Double>? {
            guard start.isFinite, start >= 0, beats.isFinite, beats > 0, period.isFinite, period > 0 else { return nil }
            return start...(start + beats * period)
        }
    }

    public var grid: BeatGrid?
    /// A tempo was read, found, or corrected by hand; a file without one is read again.
    public var beatChecked = false
    public var key: KeyFinder.Result?
    public var gainDB: Double?
    public var cue: Double?
    public var marks: [Mark?] = Array(repeating: nil, count: 8)
    /// The last loop set on the track, offered again when it is loaded, never active by itself.
    public var loop: Loop?
    public var note = ""
    /// 0: none; 1...6: the six colours of the music table.
    public var colour = 0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case grid, beatChecked, key, gainDB, cue, marks, loop, note, colour
    }

    /// A file written by an earlier version has only some of these fields: what is missing keeps its rest value.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        grid = try values.decodeIfPresent(BeatGrid.self, forKey: .grid)
        beatChecked = try values.decodeIfPresent(Bool.self, forKey: .beatChecked) ?? false
        key = try values.decodeIfPresent(KeyFinder.Result.self, forKey: .key)
        gainDB = try values.decodeIfPresent(Double.self, forKey: .gainDB)
        cue = try values.decodeIfPresent(Double.self, forKey: .cue)
        marks = try values.decodeIfPresent([Mark?].self, forKey: .marks) ?? Array(repeating: nil, count: 8)
        loop = try values.decodeIfPresent(Loop.self, forKey: .loop)
        note = try values.decodeIfPresent(String.self, forKey: .note) ?? ""
        colour = try values.decodeIfPresent(Int.self, forKey: .colour) ?? 0
        normalize()
    }

    /// The bounds the booth promises: eight marks named in 24 letters, a note of one line of 80,
    /// six colours, a balance correction of at most 12 dB, a loop of a musical length.
    public mutating func normalize() {
        func line(_ value: String, _ length: Int) -> String {
            String(value.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(length))
        }
        note = line(note, 80)
        colour = min(6, max(0, colour))
        marks = Array(marks.prefix(8))
        marks += Array(repeating: nil, count: 8 - marks.count)
        for i in marks.indices {
            if let mark = marks[i] {
                marks[i] = mark.position.isFinite ? Mark(max(0, mark.position), name: line(mark.name, 24)) : nil
            }
        }
        cue = cue.flatMap { $0.isFinite ? max(0, $0) : nil }
        gainDB = gainDB.flatMap { $0.isFinite ? min(12, max(-12, $0)) : nil }
        if let loop, !loop.start.isFinite || loop.start < 0 || !loop.beats.isFinite || loop.beats <= 0 {
            self.loop = nil
        } else if let loop {
            self.loop = Loop(start: loop.start, beats: min(32, max(0.125, loop.beats)))
        }
        if let found = key {
            var repaired = found
            repaired.confidence = repaired.confidence.isFinite ? min(1, max(0, repaired.confidence)) : 0
            if let written = repaired.key { repaired.key = MusicalKey(written.root, minor: written.minor) }
            key = repaired
        }
    }

    /// The key of the file with this size and date: the same key as the tempo cache has always used.
    public static func id(_ track: LibraryTrack) -> String { "\(track.path)|\(track.size)|\(Int(track.modified))" }
}

/// Serializes snapshots in write order. Edits and analysis merge only the fields they own.
public final class BoothTrackStore: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "booth.track-files")
    private var records: [String: BoothTrackFile]?
    private var dirty = false
    private var scheduled = false
    private var changes = 0

    public init(file: URL) { self.file = file }
    public var revision: Int { lock.withLock { changes } }

    /// The file this cache has always been: `{key: {"bpm", "first"}}` for the tempos of earlier
    /// versions, and a whole track sheet now. Each entry is read on its own: one damaged sheet
    /// must not lose the others.
    private func load() {
        guard records == nil else { return }
        guard let data = try? Data(contentsOf: file),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            records = [:]
            return
        }
        var found: [String: BoothTrackFile] = [:]
        for (key, value) in object {
            // A bare string or number is no sheet, and JSONSerialization raises on one.
            guard JSONSerialization.isValidJSONObject(value),
                  let entry = try? JSONSerialization.data(withJSONObject: value) else { continue }
            if let grid = try? JSONDecoder().decode(BeatGrid.self, from: entry) {
                var record = BoothTrackFile()
                record.grid = grid
                record.beatChecked = true
                found[key] = record
            } else if var record = try? JSONDecoder().decode(BoothTrackFile.self, from: entry) {
                record.normalize()
                found[key] = record
            }
        }
        records = found
    }
    public func record(_ id: String) -> BoothTrackFile? { lock.withLock { load(); return records?[id] } }
    public func snapshot() -> [String: BoothTrackFile] { lock.withLock { load(); return records ?? [:] } }

    public func update(_ id: String, _ edit: (inout BoothTrackFile) -> Void) {
        let schedule = lock.withLock {
            load()
            var record = records?[id] ?? BoothTrackFile()
            edit(&record)
            record.normalize()
            guard records?[id] != record else { return false }
            records?[id] = record
            changes += 1; dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    private func write() {
        let copy: [String: BoothTrackFile]? = lock.withLock {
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
    public func flush() { writer.sync { write() } }
}
