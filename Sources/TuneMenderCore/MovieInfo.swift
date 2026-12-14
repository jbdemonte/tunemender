import Foundation

/// Local container streams. IDs are the absolute stream indices used by
/// ffmpeg's -map, independent of language tags and localized track names.
public struct MovieInfo: Sendable {
    public struct Stream: Identifiable, Sendable {
        public let id: Int
        public let codec: String
        let nativeID: Int32?
        public let language: String?
        public fileprivate(set) var name: String?
        public let preferred: Bool

        public func label(number: Int) -> String {
            [String(number), name, language, codec].compactMap { $0 }.joined(separator: " · ")
        }
    }

    public private(set) var duration: Double = 0
    public private(set) var picture: Stream?
    public private(set) var audio: [Stream] = []
    public private(set) var subtitles: [Stream] = []

    public static func inspect(_ url: URL, ffmpeg: URL) throws -> MovieInfo {
        let data = try capture(url, ffmpeg: ffmpeg, limit: 512 << 10)
        let info = parse(String(decoding: data, as: UTF8.self))
        guard info.picture != nil || !info.audio.isEmpty else { throw Failure.unreadable }
        return info
    }

    public static func captions(_ url: URL, ffmpeg: URL, stream: Int) throws -> MovieCaptions {
        let data = try capture(url, ffmpeg: ffmpeg, limit: MovieCaptions.maxBytes,
                               output: ["-map", "0:\(stream)", "-c:s", "srt", "-f", "srt", "pipe:1"])
        return try MovieCaptions(data)
    }

    enum Failure: Error { case unreadable, limit }

    // Drain in small chunks. A probe exits with a non-zero status because it
    // has no output file. A subtitle export must finish successfully.
    private static func capture(_ url: URL, ffmpeg: URL, limit: Int, output: [String] = []) throws -> Data {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw Failure.unreadable }
        let process = Process(), pipe = Pipe()
        process.executableURL = ffmpeg
        process.arguments = ["-nostdin", "-hide_banner", "-protocol_whitelist", "file,pipe",
                             "-max_alloc", "134217728", "-threads", "2", "-i", url.path] + output
        process.standardInput = FileHandle.nullDevice
        process.standardError = output.isEmpty ? pipe : FileHandle.nullDevice
        process.standardOutput = output.isEmpty ? FileHandle.nullDevice : pipe
        try process.run()
        let watchdog = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + (output.isEmpty ? 8 : 30), execute: watchdog)
        defer {
            watchdog.cancel()
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
        }
        var result = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
            guard result.count + chunk.count <= limit else { throw Failure.limit }
            result.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit, output.isEmpty || process.terminationStatus == 0
        else { throw Failure.unreadable }
        return result
    }

    static func parse(_ text: String) -> MovieInfo {
        var result = MovieInfo()
        var last: String?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("  Duration: ") {
                if let time = line.dropFirst(12).split(separator: ",").first,
                   let seconds = MovieCaptions.time(String(time)), seconds <= 48 * 3600 { result.duration = seconds }
            } else if line.hasPrefix("  Stream #0:") {
                last = nil
                let parts = line.dropFirst(12).split(separator: ":", maxSplits: 2)
                guard parts.count == 3, let id = Int(parts[0].prefix(while: \.isNumber)),
                      let codec = parts[2].split(whereSeparator: { $0 == " " || $0 == "," }).first else { continue }
                var language: String?
                if let begin = parts[0].firstIndex(of: "("), let end = parts[0].lastIndex(of: ")"), end > begin {
                    let tag = String(parts[0][parts[0].index(after: begin)..<end])
                    if tag != "und", !tag.isEmpty { language = tag }
                }
                var nativeID: Int32?
                if let begin = parts[0].range(of: "[0x"), let end = parts[0].firstIndex(of: "]"), end > begin.upperBound {
                    nativeID = Int32(parts[0][begin.upperBound..<end], radix: 16)
                }
                let stream = Stream(id: id, codec: String(codec), nativeID: nativeID,
                                    language: language, preferred: line.contains("(default)"))
                switch parts[1] {
                case " Video" where result.picture == nil && !line.contains("attached pic"): result.picture = stream
                case " Audio": result.audio.append(stream); last = "audio"
                case " Subtitle": result.subtitles.append(stream); last = "subtitle"
                default: break
                }
            } else if let last, line.hasPrefix("      ") {
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "title" else { continue }
                let name = parts[1].prefix(256).trimmingCharacters(in: .whitespaces)
                if last == "audio" { result.audio[result.audio.count - 1].name = name }
                else { result.subtitles[result.subtitles.count - 1].name = name }
            }
        }
        return result
    }
}

/// A text-only subtitle timeline. A positive offset delays the cue.
public struct MovieCaptions: Sendable {
    struct Cue: Sendable { let start, end: Double; let text: String }
    static let maxBytes = 4 << 20
    private let cues: [Cue]

    public init(file: URL) throws {
        guard file.isFileURL, try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MovieInfo.Failure.unreadable
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try self.init(handle.read(upToCount: Self.maxBytes + 1) ?? Data())
    }

    init(_ data: Data) throws {
        guard data.count <= Self.maxBytes else { throw MovieInfo.Failure.limit }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard let decoded = String(data: data, encoding: utf16 ? .utf16 : .utf8)
                ?? String(data: data, encoding: .windowsCP1252) else { throw MovieInfo.Failure.unreadable }
        let text = decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var timeline = [Cue]()
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n")
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let pair = lines[index].components(separatedBy: "-->")
            guard pair.count == 2, let endToken = pair[1].split(whereSeparator: \.isWhitespace).first,
                  let start = Self.time(pair[0]), let end = Self.time(String(endToken)), end > start else { continue }
            let raw = lines.dropFirst(index + 1).joined(separator: "\n").prefix(4096)
            let label = raw.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
            if !label.isEmpty { timeline.append(Cue(start: start, end: end, text: label)) }
            guard timeline.count <= 50_000 else { throw MovieInfo.Failure.limit }
        }
        guard !timeline.isEmpty else { throw MovieInfo.Failure.unreadable }
        cues = timeline.sorted { $0.start < $1.start }
    }

    static func time(_ token: String) -> Double? {
        let fields = token.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\u{FEFF}")))
            .replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard (2...3).contains(fields.count) else { return nil }
        var result = 0.0
        for field in fields {
            guard let value = Double(field), value >= 0, value.isFinite else { return nil }
            result = 60 * result + value
        }
        return result.isFinite ? result : nil
    }

    public func text(at seconds: Double, offset: Double) -> String? {
        let target = seconds - offset
        var low = 0, high = cues.count
        while low < high {
            let mid = low + (high - low) / 2
            if cues[mid].start <= target { low = mid + 1 } else { high = mid }
        }
        guard low > 0, target < cues[low - 1].end else { return nil }
        return cues[low - 1].text
    }
}
