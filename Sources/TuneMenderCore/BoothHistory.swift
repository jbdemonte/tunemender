import Foundation

/// One time a track was heard in the room: when it started, how long it was heard, and on which deck.
public struct BoothPlay: Codable, Equatable, Sendable {
    public var path: String
    public var title: String
    public var artist: String
    /// 0 for deck A, 1 for deck B.
    public var deck: Int
    /// The moment it became audible in the room.
    public var start: Date
    /// Seconds it was heard there.
    public var heard: Double

    public init(path: String, title: String, artist: String, deck: Int, start: Date, heard: Double = 0) {
        self.path = path; self.title = title; self.artist = artist; self.deck = deck; self.start = start; self.heard = max(0, heard)
    }
}

/// The recording of a session: the file the room was written to, and when it began.
public struct BoothRecording: Codable, Equatable, Sendable {
    public var url: URL
    public var since: Date
    public init(url: URL, since: Date) { self.url = url; self.since = since }
}

/// One evening at the booth: a run of tracks with no more than two hours of silence in it.
public struct BoothSession: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var plays: [BoothPlay]
    public var recording: BoothRecording?

    public init(id: UUID = UUID(), start: Date, end: Date? = nil, plays: [BoothPlay] = [], recording: BoothRecording? = nil) {
        self.id = id; self.start = start; self.end = end ?? start; self.plays = plays; self.recording = recording
    }
}

/// What has been played, kept by evening. The app's own folder holds it; the music is never written.
public struct BoothHistory: Codable, Equatable, Sendable {
    /// A silence longer than this begins another evening.
    public static let gap: TimeInterval = 2 * 60 * 60
    /// Evenings kept; the oldest are let go.
    public static let limit = 60

    public private(set) var sessions: [BoothSession]

    public init(sessions: [BoothSession] = []) {
        self.sessions = Array(sessions.sorted { $0.start < $1.start }.suffix(BoothHistory.limit))
    }

    private enum CodingKeys: String, CodingKey { case sessions }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sessions: try values.decodeIfPresent([BoothSession].self, forKey: .sessions) ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sessions, forKey: .sessions)
    }

    /// Starts a play: in the evening going when the silence since it is short enough, else a new one.
    /// Gives the evening and the place of the play in it.
    @discardableResult
    public mutating func begin(_ play: BoothPlay) -> (session: UUID, index: Int) {
        if let last = sessions.last, play.start.timeIntervalSince(last.end) <= BoothHistory.gap {
            sessions[sessions.count - 1].plays.append(play)
            sessions[sessions.count - 1].end = max(last.end, play.start)
            return (last.id, sessions[sessions.count - 1].plays.count - 1)
        }
        let made = BoothSession(start: play.start, plays: [play])
        sessions.append(made)
        if sessions.count > BoothHistory.limit { sessions.removeFirst(sessions.count - BoothHistory.limit) }
        return (made.id, 0)
    }

    /// The play ended: how long it was heard, and when the evening last sounded.
    public mutating func finish(session: UUID, index: Int, heard: Double, at end: Date) {
        guard let evening = sessions.firstIndex(where: { $0.id == session }),
              sessions[evening].plays.indices.contains(index) else { return }
        sessions[evening].plays[index].heard = max(0, heard)
        sessions[evening].end = max(sessions[evening].end, end)
    }

    /// The recording of the evening being written, from this instant. Started before anything played,
    /// it waits in an evening of its own, which the first track then joins.
    public mutating func attach(_ recording: BoothRecording, to session: UUID?) {
        guard let evening = session.flatMap({ id in sessions.firstIndex { $0.id == id } }) ?? sessions.indices.last else {
            sessions.append(BoothSession(start: recording.since, recording: recording))
            if sessions.count > BoothHistory.limit { sessions.removeFirst(sessions.count - BoothHistory.limit) }
            return
        }
        sessions[evening].recording = recording
        sessions[evening].end = max(sessions[evening].end, recording.since)
    }

    /// The evening named, or the last one; nil when nothing has been played.
    public func evening(_ id: UUID? = nil) -> BoothSession? {
        if let id { return sessions.first { $0.id == id } }
        return sessions.last
    }

    /// The evening a recording belongs to.
    public func evening(recording url: URL) -> BoothSession? {
        sessions.last { $0.recording?.url == url }
    }
}

/// Keeps the evenings in the app's folder: written a moment after the change, atomically, never in the music.
public final class BoothHistoryStore: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "booth.history")
    private var kept: BoothHistory?
    private var dirty = false
    private var scheduled = false

    public init(file: URL) { self.file = file }

    public func load() -> BoothHistory {
        lock.withLock {
            if let kept { return kept }
            let read = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(BoothHistory.self, from: $0) } ?? BoothHistory()
            kept = read
            return read
        }
    }

    public func save(_ history: BoothHistory) {
        let schedule = lock.withLock {
            kept = history
            dirty = true
            guard !scheduled else { return false }
            scheduled = true
            return true
        }
        if schedule { writer.asyncAfter(deadline: .now() + 1.5) { self.write() } }
    }

    /// Writes at once what was waiting, after any write under way: called as the app quits.
    public func flush() { writer.sync { write() } }

    private func write() {
        let copy: BoothHistory? = lock.withLock {
            scheduled = false
            guard dirty else { return nil }
            dirty = false
            return kept
        }
        guard let copy else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(copy).write(to: file, options: .atomic)
        } catch { lock.withLock { dirty = true } }
    }
}

/// The track list of an evening, as a text file and as a cue sheet.
public enum BoothExport {
    /// One line per play: `HH:MM  Artist — Title`, with two spaces after the time.
    public static func text(_ session: BoothSession, timeZone: TimeZone = .current) -> String {
        text(session.plays, timeZone: timeZone)
    }

    public static func text(_ plays: [BoothPlay], timeZone: TimeZone = .current) -> String {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm"
        return plays.map { play in
            let line = play.artist.isEmpty ? play.title : play.artist + " — " + play.title
            return clock.string(from: play.start) + "  " + line
        }.joined(separator: "\n") + (plays.isEmpty ? "" : "\n")
    }

    /// A cue sheet pointing at `recording`, its times counted from the moment it began.
    public static func cue(_ session: BoothSession, recording: URL? = nil, since: Date? = nil) -> String {
        cue(session.plays, recording: recording ?? session.recording?.url,
            since: since ?? session.recording?.since ?? session.start)
    }

    public static func cue(_ plays: [BoothPlay], recording: URL?, since: Date) -> String {
        guard let file = recording else { return "" }
        var lines = ["FILE \"\(quoted(file.lastPathComponent))\" \(kind(of: file))"]
        for (offset, play) in plays.enumerated() {
            let at = max(0, play.start.timeIntervalSince(since))
            lines.append("  TRACK \(String(format: "%02d", offset + 1)) AUDIO")
            lines.append("    TITLE \"\(quoted(play.title))\"")
            lines.append("    PERFORMER \"\(quoted(play.artist))\"")
            lines.append("    INDEX 01 \(cueClock(at))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `minutes:seconds:frames`, 75 frames a second, as a cue sheet counts.
    public static func cueClock(_ seconds: Double) -> String {
        let frames = max(0, Int((seconds * 75).rounded()))
        return String(format: "%02d:%02d:%02d", frames / (60 * 75), (frames / 75) % 60, frames % 75)
    }

    private static func quoted(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
    }

    private static func kind(of file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "wav", "wave", "aif", "aiff", "flac": return "WAVE"
        default: return "MP3"
        }
    }
}
