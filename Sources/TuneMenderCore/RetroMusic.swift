import Foundation

/// A console song or module. Only the index distinguishes songs in the same file.
public struct RetroTrack: Codable, Equatable, Sendable {
    public var index: Int?
    public var system: String?
    public var channels: Int?
    public var nativeMilliseconds: Int?
    /// A later index pass can fill in this file when a suitable ffmpeg is available.
    var needsProbe = false

    public var isEstimated: Bool { system != nil && nativeMilliseconds == nil }
    public var timing: RetroTiming { RetroTiming(nativeMilliseconds: nativeMilliseconds, looping: isEstimated) }
    public var playbackMilliseconds: Int { nativeMilliseconds ?? Int((timing.seconds * 1000).rounded()) }
    var estimatedMP3Bytes: Int64 { Int64(timing.seconds * Double(Profile.current.audioQuality.kbps) * 125) + 150_000 }
    public var durationHelp: String {
        isEstimated ? L("This track has no stored duration. Its length and fade come from Sound settings.") : ""
    }

    public static func key(_ path: String, _ index: Int?) -> String {
        index.map { "\($0):\(path)" } ?? path
    }

    static func identity(_ file: URL, _ index: Int?) -> URL {
        guard let index, var parts = URLComponents(url: file, resolvingAgainstBaseURL: false) else { return file }
        parts.fragment = "track=\(index)"
        return parts.url ?? file
    }

    public func facts(extension ext: String) -> String {
        let detail = system ?? channels.map { L("%@ channels", "\($0)") }
        return [ext.uppercased(), detail].compactMap { $0 }.joined(separator: " · ")
    }
}

/// A snapshot of the playback limit. A seek keeps the original fade envelope.
public struct RetroTiming: Sendable {
    public let seconds: Double
    let fade: Int

    init(nativeMilliseconds: Int?, looping: Bool, minutes: Int = UserDefaults.standard.object(forKey: "retroLength") as? Int ?? 3,
         fade: Int = UserDefaults.standard.object(forKey: "retroFade") as? Int ?? 8) {
        self.fade = looping ? min(20, max(0, fade)) : 0
        seconds = looping ? Double(min(10, max(1, minutes)) * 60 + self.fade) : Double(nativeMilliseconds ?? 0) / 1000
    }

    func output(at position: Double = 0) -> [String] {
        var args: [String] = []
        if fade > 0 { args += ["-af", "afade=t=out:st=\(seconds - Double(fade)):d=\(fade)"] }
        if position > 0 { args += ["-ss", String(position)] }
        if seconds > 0 { args += ["-t", String(max(0, seconds - position))] }
        return args
    }
}

public enum RetroMusic {
    static let systems = ["gbs": "Game Boy", "nsf": "NES", "nsfe": "NES", "hes": "PC Engine", "kss": "MSX",
                          "sap": "Atari 8-bit", "ay": "ZX Spectrum / CPC", "spc": "Super Nintendo",
                          "gym": "Mega Drive", "vgm": "VGM"]
    static let modules: Set<String> = ["mod", "xm", "s3m", "stm", "it", "mptm", "med", "mtm", "669", "dbm", "ams",
                                        "far", "ult", "ptm", "okt", "amf", "dsm", "mdl", "mt2", "psm", "umx"]
    public static let extensions = Set(systems.keys).union(modules)
    static let multi: Set<String> = ["gbs", "nsf", "nsfe", "hes", "kss", "sap", "ay"]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [URL: Set<String>] = [:]
    nonisolated(unsafe) private static var selected: URL?
    public static var decoder: URL? { lock.withLock { selected } }
    public static func select(_ ffmpeg: URL?) {
        if let ffmpeg { _ = demuxers(ffmpeg) }
        lock.withLock { selected = ffmpeg }
    }

    public static func demuxers(_ ffmpeg: URL) -> Set<String> {
        lock.withLock {
            if let found = cache[ffmpeg] { return found }
            let listing = (try? Converter.run(ffmpeg, ["-hide_banner", "-demuxers"]))?.1 ?? ""
            let found = Set(listing.split(separator: "\n").compactMap { line -> String? in
                let words = line.split(whereSeparator: \.isWhitespace)
                guard words.count >= 2, words[0] == "D" else { return nil }
                return String(words[1])
            })
            cache[ffmpeg] = found
            return found
        }
    }

    static func demuxer(_ ext: String) -> String { modules.contains(ext) ? "libopenmpt" : "libgme" }

    public static func canDecode(_ ext: String, ffmpeg: URL?) -> Bool {
        guard extensions.contains(ext.lowercased()), let ffmpeg else { return false }
        return demuxers(ffmpeg).contains(demuxer(ext.lowercased()))
    }

    static func input(_ ext: String, index: Int?) -> [String] {
        var args = ["-f", demuxer(ext), "-sample_rate", "44100"]
        if let index { args += ["-track_index", String(index)] }
        return args
    }

    /// A queue or index saved while no decoder was available may only know the path.
    static func resolved(_ track: RetroTrack?, file: URL, ffmpeg: URL) throws -> RetroTrack? {
        let ext = file.pathExtension.lowercased()
        guard extensions.contains(ext), track == nil || track?.needsProbe == true else { return track }
        let info = try PipedSource.probe(file, ffmpeg: ffmpeg, input: input(ext, index: track?.index))
        return RetroTrack(index: track?.index, system: info.tags["system"] ?? systems[ext], channels: track?.channels,
                          nativeMilliseconds: nativeDuration(info))
    }

    private static func nativeDuration(_ info: PipedSource.Probe?) -> Int? {
        guard let info, !info.estimated, info.duration > 0 else { return nil }
        return Int((info.duration * 1000).rounded())
    }

    /// The fixed GBS and NSF headers carry the game, composer and song count.
    static func header(_ data: Data, ext: String) -> (count: Int, game: String, artist: String)? {
        let countAt: Int, nameAt: Int
        switch ext {
        case "gbs" where data.count >= 112 && data.starts(with: [71, 66, 83, 1]):
            countAt = 4; nameAt = 16
        case "nsf" where data.count >= 128 && data.starts(with: [78, 69, 83, 77, 26]):
            countAt = 6; nameAt = 14
        default: return nil
        }
        guard data[countAt] > 0 else { return nil }
        func field(_ start: Int) -> String {
            let bytes = data[start..<start + 32].prefix { $0 != 0 }
            return (String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (Int(data[countAt]), field(nameAt), field(nameAt + 32))
    }

    static func tracks(_ file: URL, size: Int64, modified: Double, ffmpeg: URL?) -> [LibraryTrack] {
        let ext = file.pathExtension.lowercased()
        let stem = file.deletingPathExtension().lastPathComponent
        var bytes = Data()
        if ["gbs", "nsf", "xm", "mod", "vgm"].contains(ext), let handle = try? FileHandle(forReadingFrom: file) {
            defer { try? handle.close() }
            bytes = (try? handle.read(upToCount: 1084)) ?? Data()
        }
        let fixed = header(bytes, ext: ext)
        // libgme exposes the intro and loop lengths separately. FFmpeg only reports
        // their total for a non-looping VGM. The header counts one complete pass.
        var vgmDuration: Int?
        var vgmWithoutTags = false
        if ext == "vgm", bytes.count >= 64, bytes.starts(with: "Vgm ".utf8) {
            let samples = bytes[24..<28].enumerated().reduce(0) { $0 + (Int($1.element) << (8 * $1.offset)) }
            if samples > 0 { vgmDuration = Int((Double(samples) / 44.1).rounded()) }
            vgmWithoutTags = bytes[20..<24].allSatisfy { $0 == 0 } && vgmDuration != nil
        }
        let needsMetadata = fixed == nil && !vgmWithoutTags
        let decoder = needsMetadata && canDecode(ext, ffmpeg: ffmpeg) ? ffmpeg : nil
        func probe(_ index: Int?) -> PipedSource.Probe? {
            guard let decoder else { return nil }
            return try? PipedSource.probe(file, ffmpeg: decoder, input: input(ext, index: index))
        }
        let first = probe(nil)
        if decoder != nil && first == nil { return [] }
        let several = multi.contains(ext)
        let count = several ? fixed?.count ?? Int(first?.tags["tracks"] ?? "") ?? 1 : 1
        guard (1...65_536).contains(count) else { return [] }
        var channels: Int?
        if ext == "xm", bytes.count >= 70, bytes.starts(with: "Extended Module: ".utf8) {
            let value = Int(bytes[68]) + 256 * Int(bytes[69])
            if (1...127).contains(value) { channels = value }
        } else if ext == "mod", bytes.count >= 1084, ["M.K.", "M!K!", "FLT4"].contains(String(decoding: bytes[1080..<1084], as: UTF8.self)) {
            channels = 4
        }
        var result: [LibraryTrack] = []
        for number in 0..<count {
            let info = number == 0 ? first : probe(number)
            if decoder != nil && info == nil { return [] }
            let tags = info?.tags ?? [:]
            let game = fixed?.game ?? tags["game"] ?? ""
            let album = game.isEmpty ? file.deletingLastPathComponent().lastPathComponent : game
            let duration = vgmDuration ?? nativeDuration(info)
            let retro = RetroTrack(index: several && (fixed != nil || info != nil) ? number : nil,
                                  system: tags["system"] ?? systems[ext], channels: channels,
                                  nativeMilliseconds: duration, needsProbe: needsMetadata && info == nil)
            let title = tags["song"] ?? tags["title"] ?? (systems[ext] != nil ? L("%@ — track %@", game.isEmpty ? stem : game, "\(number + 1)") : stem)
            result.append(LibraryTrack(path: file.path, size: size, modified: modified, title: title,
                                artist: fixed?.artist ?? tags["author"] ?? tags["artist"] ?? "", album: album,
                                trackNumber: several ? String(number + 1) : "", duration: duration ?? 0,
                                genre: tags["genre"] ?? retro.system ?? "", retro: retro))
        }
        return result
    }
}
