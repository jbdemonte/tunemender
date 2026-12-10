import Foundation

/// A track inside one audio file, as a CUE sheet describes it: its place among the tracks of
/// that file, and the milliseconds where it starts and ends.
public struct CueTrack: Codable, Equatable, Sendable {
    /// From 1, in the order the sheet gives its tracks.
    public var index: Int
    /// Milliseconds from the start of the file.
    public var start: Int
    /// Milliseconds from the start of the file.
    public var end: Int

    public init(index: Int, start: Int, end: Int) {
        self.index = index
        self.start = start
        self.end = end
    }

    public var milliseconds: Int { max(0, end - start) }

    /// The key of a track inside a file: its place, then the path. Without an index, the path alone.
    public static func key(_ path: String, _ index: Int?) -> String {
        index.map { "\($0):\(path)" } ?? path
    }

    /// The same file with a fragment that names the track inside it.
    public static func identity(_ file: URL, _ index: Int?) -> URL {
        guard let index, var parts = URLComponents(url: file, resolvingAgainstBaseURL: false) else { return file }
        parts.fragment = "track=\(index)"
        return parts.url ?? file
    }
}

/// A `.cue` sheet: the album it describes, and the tracks of each file it names.
/// Reading it writes nothing; the audio files are not opened.
public struct CueSheet: Equatable, Sendable {
    public struct Track: Equatable, Sendable {
        /// The number written after `TRACK`.
        public var number: Int
        public var title: String
        public var performer: String
        /// `INDEX 01`, in milliseconds from the start of the file.
        public var start: Int
        /// Where the next track starts, or nil for the last track of the file.
        public var end: Int?
    }

    public struct File: Equatable, Sendable {
        public var name: String
        /// WAVE, MP3, FLAC, BINARY and the other types a sheet may write; empty when it names none.
        public var type: String
        public var tracks: [Track]
    }

    /// `TITLE` and `PERFORMER` written before the first `TRACK`.
    public var title = ""
    public var performer = ""
    /// `REM DATE`, as written.
    public var date = ""
    /// `REM GENRE`, as written.
    public var genre = ""
    public var files: [File] = []

    /// The sheet read from `data`: UTF-8 with or without a byte order mark, else Windows-1252.
    /// Nil when no track carries an `INDEX 01`.
    public static func parse(_ data: Data) -> CueSheet? {
        parse(text: text(of: data))
    }

    public static func sheet(at url: URL) -> CueSheet? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }

    /// The text of a sheet: UTF-8 (a byte order mark removed), else Windows-1252.
    public static func text(of data: Data) -> String {
        var text: String
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            text = String(decoding: data.dropFirst(3), as: UTF8.self)
        } else if let decoded = String(data: data, encoding: .utf8) {
            text = decoded
        } else {
            text = String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    private struct RawTrack {
        var number: Int
        var title = ""
        var performer = ""
        var start: Int?
    }

    public static func parse(text: String) -> CueSheet? {
        var sheet = CueSheet()
        var file: File?
        var tracks: [RawTrack] = []
        var current: RawTrack?

        func value(_ rest: String) -> String {
            let trimmed = rest.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"") else { return trimmed }
            let after = trimmed.index(after: trimmed.startIndex)
            guard let end = trimmed[after...].firstIndex(of: "\"") else { return String(trimmed[after...]) }
            return String(trimmed[after..<end])
        }

        func addCurrent() {
            guard let track = current, track.start != nil else { current = nil; return }
            tracks.append(track)
            current = nil
        }

        func closeFile() {
            addCurrent()
            defer { file = nil; tracks = [] }
            guard let file, !tracks.isEmpty else { return }
            var ordered = tracks.sorted { ($0.start ?? 0, $0.number) < ($1.start ?? 0, $1.number) }
            for index in ordered.indices { ordered[index].start = ordered[index].start ?? 0 }
            var result: [Track] = []
            for (index, raw) in ordered.enumerated() {
                let start = raw.start ?? 0
                let end = index + 1 < ordered.count ? (ordered[index + 1].start ?? start) : nil
                result.append(Track(number: raw.number, title: raw.title, performer: raw.performer,
                                    start: start, end: end.map { max($0, start) }))
            }
            sheet.files.append(File(name: file.name, type: file.type, tracks: result))
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            let command = parts[0].uppercased()
            let rest = parts.count > 1 ? String(parts[1]) : ""
            switch command {
            case "FILE":
                closeFile()
                let trimmed = rest.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("\"") {
                    file = File(name: value(trimmed), type: typeName(after: trimmed), tracks: [])
                } else {
                    let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
                    if words.count > 1 {
                        file = File(name: words.dropLast().joined(separator: " "), type: words.last.map(String.init) ?? "", tracks: [])
                    } else {
                        file = File(name: trimmed, type: "", tracks: [])
                    }
                }
            case "TRACK":
                addCurrent()
                let words = rest.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if words.count >= 2, words[1].uppercased() == "AUDIO", let number = Int(words[0]) {
                    current = RawTrack(number: number)
                }
            case "TITLE":
                if current != nil { current?.title = value(rest) } else { sheet.title = value(rest) }
            case "PERFORMER":
                if current != nil { current?.performer = value(rest) } else { sheet.performer = value(rest) }
            case "REM":
                let words = rest.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
                guard words.count == 2 else { continue }
                switch words[0].uppercased() {
                case "DATE": sheet.date = value(String(words[1]))
                case "GENRE": sheet.genre = value(String(words[1]))
                default: break
                }
            case "INDEX":
                let words = rest.split(whereSeparator: { $0 == " " || $0 == "\t" })
                // INDEX 00 is the gap before the track: it is not where the track starts.
                guard words.count >= 2, words[0] == "01", current?.start == nil,
                      let start = milliseconds(String(words[1])) else { continue }
                current?.start = start
            default:
                continue
            }
        }
        closeFile()
        return sheet.files.isEmpty ? nil : sheet
    }

    /// The type written after a quoted file name: the first word that follows the closing quote.
    private static func typeName(after text: String) -> String {
        let after = text.index(after: text.startIndex)
        guard let end = text[after...].firstIndex(of: "\"") else { return "" }
        let rest = text[text.index(after: end)...].trimmingCharacters(in: .whitespaces)
        return rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
    }

    /// "mm:ss:ff" with 75 frames per second, in milliseconds.
    static func milliseconds(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 3,
              let minutes = Int(parts[0]), let seconds = Int(parts[1]), let frames = Int(parts[2]),
              minutes >= 0, (0..<60).contains(seconds), (0..<75).contains(frames) else { return nil }
        return (minutes * 60 + seconds) * 1000 + Int((Double(frames) * 1000 / 75).rounded())
    }
}
