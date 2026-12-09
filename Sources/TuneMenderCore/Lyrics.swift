import Foundation

/// The lyrics of a track: a text, or lines with their instant.
public struct Lyrics: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        /// Rank of the line.
        public let id: Int
        /// Seconds; nil when the lyrics are not timed.
        public let time: Double?
        public let text: String
    }

    public let lines: [Line]
    /// True when every line has its instant.
    public let synced: Bool

    /// At most this many lines are kept.
    private static let maximumLines = 5000
    /// A `.lrc` file bigger than this is not read.
    private static let maximumBytes = 2_000_000

    /// The header tags of an LRC file. `offset` is read, the others are ignored.
    private static let headerKeys: Set<String> = ["ar", "ti", "al", "by", "offset", "length", "re", "ve"]

    private struct TimedLine {
        let time: Double
        let text: String
        /// Place in the text, so that lines sharing an instant keep their order.
        let order: Int
    }

    /// Reads a text of lyrics, timed or not. Nil when it leaves no line of text.
    public init?(_ raw: String) {
        var text = raw
        // A byte order mark at the head of the file belongs to no line.
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
                   .replacingOccurrences(of: "\r", with: "\n")

        var timedLines: [TimedLine] = []
        var plainLines: [String] = []
        // Thousandths of a second: a positive offset makes the lyrics come earlier.
        var offset = 0.0
        var order = 0

        for row in text.components(separatedBy: "\n") {
            if let header = Lyrics.header(row) {
                if header.key == "offset" {
                    let value = header.value.trimmingCharacters(in: .whitespaces)
                    if let milliseconds = Int(value) { offset = Double(milliseconds) / 1000 }
                }
                continue
            }
            guard let (instants, body) = Lyrics.timedLine(row) else {
                plainLines.append(row)
                continue
            }
            let content = Lyrics.clean(body)
            for instant in instants {
                timedLines.append(TimedLine(time: instant, text: content, order: order))
                order += 1
            }
        }

        // A text with a single instant is timed: only the timed lines are kept, in their order.
        if !timedLines.isEmpty {
            let shifted = timedLines.map {
                TimedLine(time: max(0, $0.time - offset), text: $0.text, order: $0.order)
            }
            // A stable sort: lines sharing an instant stay in the order they were written.
            let sorted = shifted.sorted {
                $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time
            }
            lines = sorted.prefix(Lyrics.maximumLines).enumerated().map { rank, line in
                Line(id: rank, time: line.time, text: line.text)
            }
            synced = true
            return
        }

        // Plain text: trailing blanks go, so do the blank lines at the edges, and no more than
        // two blank lines are kept in a row.
        var kept = plainLines.map { Lyrics.trimTrailingBlanks(Lyrics.removingWordMarks($0)) }
        while kept.first?.isEmpty == true { kept.removeFirst() }
        while kept.last?.isEmpty == true { kept.removeLast() }
        var collapsed: [String] = []
        var blanks = 0
        for line in kept {
            if line.isEmpty {
                blanks += 1
                guard blanks <= 2 else { continue }
            } else {
                blanks = 0
            }
            collapsed.append(line)
        }
        collapsed = Array(collapsed.prefix(Lyrics.maximumLines))
        guard !collapsed.isEmpty else { return nil }
        lines = collapsed.enumerated().map { rank, text in
            Line(id: rank, time: nil, text: text)
        }
        synced = false
    }

    /// The rank of the line sung at `seconds`: the last one whose instant has passed. Nil before
    /// the first one, or when the lyrics are not timed.
    public func line(at seconds: Double) -> Int? {
        guard synced, !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if let time = lines[middle].time, time <= seconds {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The lyrics of a file: its LYRICS tag, otherwise the `.lrc` file of the same name beside it
    /// (at most 2 MB, UTF-8 then Latin-1). Call it off the main thread.
    public static func read(for file: URL) -> Lyrics? {
        // Nothing is ever written: the tag is opened read-only.
        if let tag = TagFile(url: file, readOnly: true) {
            // Taggers do not agree on the name: LYRICS for most, with a language or a description
            // after it for some, UNSYNCEDLYRICS for others.
            let properties = tag.allProperties()
            tag.close()
            let named = properties.keys.filter { key in
                let name = key.uppercased()
                return name == "LYRICS" || name.hasPrefix("LYRICS:") || name.hasPrefix("LYRICS-")
                    || name == "UNSYNCEDLYRICS" || name == "UNSYNCED LYRICS" || name == "SYNCEDLYRICS"
            }.sorted { ($0.uppercased() == "LYRICS" ? 0 : 1, $0) < ($1.uppercased() == "LYRICS" ? 0 : 1, $1) }
            for key in named {
                if let lyrics = Lyrics(properties[key] ?? "") { return lyrics }
            }
        }
        let sidecar = file.deletingPathExtension().appendingPathExtension("lrc")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: sidecar.path),
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size <= maximumBytes,
              let data = try? Data(contentsOf: sidecar, options: .mappedIfSafe),
              data.count <= maximumBytes else { return nil }
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return Lyrics(text)
    }

    // MARK: Reading the lines

    /// The header tag at the head of `row`, when it is one.
    private static func header(_ row: String) -> (key: String, value: String)? {
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 2, trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return nil }
        let body = trimmed.dropFirst().dropLast()
        guard let colon = body.firstIndex(of: ":") else { return nil }
        let key = body[..<colon].lowercased()
        guard headerKeys.contains(key) else { return nil }
        return (key, String(body[body.index(after: colon)...]))
    }

    /// The instants at the head of `row` and the text that follows, when the row is timed.
    private static func timedLine(_ row: String) -> ([Double], String)? {
        let characters = Array(row)
        var instants: [Double] = []
        var cursor = 0
        while let parsed = time(in: characters, from: cursor, open: "[", close: "]") {
            instants.append(parsed.seconds)
            cursor = parsed.end
        }
        guard !instants.isEmpty else { return nil }
        return (instants, String(characters[cursor...]))
    }

    /// One `[mm:ss.xx]` at `start`, or nil when there is none there. Minutes have one to three
    /// digits, seconds two; the fraction, after a point or a colon, has one to three.
    private static func time(in characters: [Character], from start: Int, open: Character, close: Character) -> (seconds: Double, end: Int)? {
        guard start < characters.count, characters[start] == open else { return nil }
        var cursor = start + 1
        var minutes = 0
        var minuteDigits = 0
        while cursor < characters.count, minuteDigits < 3, let value = digit(characters[cursor]) {
            minutes = minutes * 10 + value
            cursor += 1
            minuteDigits += 1
        }
        guard minuteDigits > 0, cursor < characters.count, characters[cursor] == ":" else { return nil }
        cursor += 1
        guard cursor + 1 < characters.count,
              let tens = digit(characters[cursor]), let units = digit(characters[cursor + 1]) else { return nil }
        let seconds = tens * 10 + units
        cursor += 2
        var fraction = 0
        var fractionDigits = 0
        if cursor < characters.count, characters[cursor] == "." || characters[cursor] == ":" {
            cursor += 1
            while cursor < characters.count, fractionDigits < 3, let value = digit(characters[cursor]) {
                fraction = fraction * 10 + value
                cursor += 1
                fractionDigits += 1
            }
            guard fractionDigits > 0 else { return nil }
        }
        guard cursor < characters.count, characters[cursor] == close else { return nil }
        let scale = [1, 10, 100, 1000][fractionDigits]
        let milliseconds = (minutes * 60 + seconds) * scale + fraction
        return (Double(milliseconds) / Double(scale), cursor + 1)
    }

    /// The value of one ASCII digit, nil for anything else.
    private static func digit(_ character: Character) -> Int? {
        guard character.isASCII else { return nil }
        return character.wholeNumberValue
    }

    /// The text without its `<mm:ss.xx>` word marks.
    private static func removingWordMarks(_ text: String) -> String {
        let characters = Array(text)
        var result = String()
        result.reserveCapacity(text.count)
        var cursor = 0
        while cursor < characters.count {
            if characters[cursor] == "<", let mark = time(in: characters, from: cursor, open: "<", close: ">") {
                cursor = mark.end
            } else {
                result.append(characters[cursor])
                cursor += 1
            }
        }
        return result
    }

    /// A timed line, without its word marks and without the blanks that set it off the instant.
    private static func clean(_ text: String) -> String {
        removingWordMarks(text).trimmingCharacters(in: .whitespaces)
    }

    /// A plain line, without its word marks and without the blanks at its end.
    private static func trimTrailingBlanks(_ text: String) -> String {
        var text = text
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text
    }
}
