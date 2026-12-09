import Foundation
import Dispatch

public enum ConversionError: Error, LocalizedError {
    case ffmpegFailed(String)
    case unreadableSource
    case unreadableOutput
    case durationMismatch
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case .ffmpegFailed(let message): return L("ffmpeg failed: %@", "\(message)")
        case .unreadableSource: return L("Source file unreadable")
        case .unreadableOutput: return L("MP3 produced is unreadable")
        case .durationMismatch: return L("The MP3's duration does not match the original")
        case .saveFailed: return L("Cannot save the MP3's tags")
        }
    }
}

/// Any format the application handles to MP3, through ffmpeg: a separate program.
public struct Converter: Sendable {
    /// Where the ffmpeg in use comes from.
    public enum Origin: Sendable { case chosen, bundled, system }

    public let ffmpeg: URL
    public let origin: Origin
    /// As ffmpeg names itself: "9.1"; empty when it does not say.
    public let version: String
    public static let installHint = L("Install ffmpeg: brew install ffmpeg")

    public init(ffmpeg: URL, origin: Origin = .system, version: String = "") {
        self.ffmpeg = ffmpeg
        self.origin = origin
        self.version = version
    }

    /// The ffmpeg shipped inside the application, when there is one (a release build).
    public static var bundled: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// The usual places of an ffmpeg installed on the Mac: Homebrew, MacPorts, then the PATH.
    public static var systemPaths: [String] {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/ffmpeg" }
    }

    /// Finds an ffmpeg that can encode MP3, or nil: the path set by the user first, then the
    /// one shipped inside the application, then the ones installed on the Mac.
    public static func locate(preferred: String = "", bundled: URL? = Converter.bundled, system: [String] = Converter.systemPaths) -> Converter? {
        var candidates: [(String, Origin)] = []
        let chosen = (preferred.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if !chosen.isEmpty { candidates.append((chosen, .chosen)) }
        if let bundled { candidates.append((bundled.path, .bundled)) }
        candidates += system.map { ($0, .system) }
        for (path, origin) in candidates where FileManager.default.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path)
            if let (status, output) = try? run(url, ["-hide_banner", "-encoders"]), status == 0, output.contains("libmp3lame") {
                return Converter(ffmpeg: url, origin: origin, version: version(of: url))
            }
        }
        return nil
    }

    /// "ffmpeg version 9.1 Copyright…" → "9.1".
    static func version(of ffmpeg: URL) -> String {
        guard let (status, output) = try? run(ffmpeg, ["-version"]), status == 0 else { return "" }
        let words = output.split(whereSeparator: { $0 == " " || $0 == "\n" })
        guard words.count > 2, words[0] == "ffmpeg", words[1] == "version" else { return "" }
        return String(words[2])
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: [Process] = []

    /// Stops every ffmpeg at work: a cancelled job, or the app quitting, does not wait for a read that
    /// hangs on a network share. The file being converted fails and is left as it was.
    public static func terminateAll() {
        lock.lock(); let processes = running; lock.unlock()
        for process in processes where process.isRunning { process.terminate() }
    }

    static func run(_ executable: URL, _ arguments: [String]) throws -> (Int32, String) {
        let process = Process()
        lock.lock(); running.append(process); lock.unlock()
        defer { lock.lock(); running.removeAll { $0 === process }; lock.unlock() }
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Converts `source` to an MP3 at `destination` (which must be on the Mac, not on the card),
    /// carrying over the text tags and one normalized cover.
    /// `cover` is the canonical picture to embed; nil reuses the source's own picture.
    /// `bitrate` is constant, in kbit/s.
    public func convertToMP3(source: URL, destination: URL, cover: Data?, bitrate: Int = Profile.current.audioQuality.kbps) throws {
        let (status, output) = try Converter.run(ffmpeg, [
            "-nostdin", "-v", "error", "-y", "-i", source.path, "-vn",
            "-map_metadata", "0", "-map_metadata", "0:s:a:0",
            "-c:a", "libmp3lame", "-b:a", "\(bitrate)k", "-id3v2_version", "3", destination.path,
        ])
        guard status == 0 else {
            throw ConversionError.ffmpegFailed(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let original = TagFile(url: source, readOnly: true) else { throw ConversionError.unreadableSource }
        defer { original.close() }
        guard let converted = TagFile(url: destination, readOnly: false) else { throw ConversionError.unreadableOutput }
        defer { converted.close() }
        guard abs(original.lengthMilliseconds - converted.lengthMilliseconds) <= 500 else {
            throw ConversionError.durationMismatch
        }
        for key in TagFile.textKeys {
            let value = original.property(key)
            if converted.property(key) != value { converted.setProperty(key, value) }
        }
        var picture = cover
        if picture == nil, let own = original.pictures().first?.data {
            picture = try? CoverNormalizer.normalize(own)
        }
        if let picture {
            let info = ImageInspector.inspect(picture)
            guard converted.setSinglePicture(picture, width: info.width, height: info.height) else {
                throw ConversionError.saveFailed
            }
        }
        guard converted.save() else { throw ConversionError.saveFailed }
    }

    /// Decodes `source` into `folder` for the player, and returns the file written: lossless WAV
    /// when this ffmpeg can write it, else a 320 kbit/s MP3. Blocking: called off the main thread.
    /// `cancelled` is asked every tenth of a second; when it says yes the process is stopped alone
    /// and `CancellationError` is thrown. A partial file is removed.
    public func decodeForPlayback(source: URL, into folder: URL, name: String,
                                  cancelled: @escaping @Sendable () -> Bool) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let common = ["-nostdin", "-v", "error", "-y", "-i", source.path, "-vn", "-map_metadata", "-1"]
        let wav = folder.appendingPathComponent("\(name).wav")
        do {
            try Converter.decode(ffmpeg, arguments: common + ["-c:a", "pcm_s16le", "-f", "wav", wav.path],
                                 cancelled: cancelled)
            return wav
        } catch {
            try? FileManager.default.removeItem(at: wav)
            // Cancelled: the MP3 fallback is not another chance to take.
            if error is CancellationError { throw error }
        }
        let mp3 = folder.appendingPathComponent("\(name).mp3")
        do {
            try Converter.decode(ffmpeg, arguments: common + ["-c:a", "libmp3lame", "-b:a", "320k", "-f", "mp3", mp3.path],
                                 cancelled: cancelled)
            return mp3
        } catch {
            try? FileManager.default.removeItem(at: mp3)
            throw error
        }
    }

    /// What ffmpeg said, read on its own queue so that a long message cannot fill the pipe.
    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func store(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        var text: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// Runs one decoding process, followed apart from `Converter.run`: it can be stopped on its own.
    private static func decode(_ executable: URL, arguments: [String],
                               cancelled: @escaping @Sendable () -> Bool) throws {
        if cancelled() { throw CancellationError() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let output = Output()
        let read = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let handle = pipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            output.store(handle.readDataToEndOfFile())
            read.signal()
        }
        var stopped = false
        while process.isRunning {
            if cancelled() {
                stopped = true
                process.terminate()
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        process.waitUntilExit()
        read.wait()
        if stopped || cancelled() { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            throw ConversionError.ffmpegFailed(output.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
