import Foundation
import Dispatch

/// What went wrong with a source read from the output of ffmpeg.
public enum PipedError: Error {
    case notAudio
    case cannotStart
}

/// The samples of a file decoded by an ffmpeg whose standard output is read as it plays.
/// One reader at a time; `seek` and `close` may come from another thread while a read waits on
/// the pipe: they kill the process first, which lets the read return, then take the source lock.
public final class PipedSource: SampleSource, @unchecked Sendable {
    /// What ffmpeg says of a file before it is decoded.
    public struct Probe: Sendable, Equatable {
        public let sampleRate: Double
        public let duration: Double
        /// The average bitrate of the file, in kbit/s; 0 when ffmpeg does not say.
        public var bitrate = 0
        var tags: [String: String] = [:]
        var estimated = false
        /// A stream of moving pictures: a `.mka` or `.webm` that is not music.
        var hasVideo = false
    }

    public let sampleRate: Double
    /// The estimate of the length: the duration of the probe at this rate, 0 when unknown.
    public let frames: Int64

    private let file: URL
    private let ffmpeg: URL
    public var isRetro: Bool { retro != nil }
    private let retro: RetroTrack?
    private let timing: RetroTiming?
    private let mono: Bool
    public var isMovie: Bool { movie != nil }
    private let movie: (stream: Int, duration: Double)?

    /// Held for a whole `read`, so that a kill makes it give way.
    private let gate = NSLock()
    /// The stream itself: the process, the pipe and the place read so far.
    private let state = NSLock()
    private var process: Process?
    private var output: FileHandle?
    /// The bytes of a frame cut at the end of a read, kept for the next one.
    private var leftover = Data()
    private var position: Int64 = 0
    private var reading = false
    private var closed = false

    /// Opens `file` and starts decoding it from the beginning. `probe` is asked of ffmpeg when it
    /// is not given; `sampleRate` forces another output rate (the analyser asks for a low one).
    public init(file: URL, ffmpeg: URL, probe: Probe? = nil, sampleRate: Double? = nil, mono: Bool = false,
                retro: RetroTrack? = nil, movie: (stream: Int, duration: Double)? = nil) throws {
        self.movie = movie
        let measured: Probe
        let retro = try RetroMusic.resolved(retro, file: file, ffmpeg: ffmpeg)
        let timing = retro?.timing
        self.retro = retro
        self.timing = timing
        if let movie {
            guard movie.stream >= 0, movie.duration > 0, movie.duration <= 48 * 3600 else { throw PipedError.notAudio }
            measured = Probe(sampleRate: 48_000, duration: movie.duration)
        } else if let timing { measured = Probe(sampleRate: 44_100, duration: timing.seconds) }
        else if let probe { measured = probe } else { measured = try PipedSource.probe(file, ffmpeg: ffmpeg) }
        let rate = sampleRate ?? measured.sampleRate
        self.file = file
        self.ffmpeg = ffmpeg
        self.mono = mono
        self.sampleRate = rate
        frames = Int64(measured.duration * rate)
        let launched = try PipedSource.launch(ffmpeg: ffmpeg, file: file, rate: rate, mono: mono, retro: retro, timing: timing, movie: movie, at: 0)
        process = launched.process
        output = launched.output
        if movie != nil {
            // Validate and prime a full engine buffer off the main actor. A
            // failed mapping can then be reported before the voice starts.
            let watchdog = DispatchWorkItem { [process = launched.process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: watchdog)
            defer { watchdog.cancel() }
            let target = 16_384 * 8
            while leftover.count < target, let chunk = try launched.output.read(upToCount: target - leftover.count),
                  !chunk.isEmpty { leftover.append(chunk) }
            guard leftover.count >= 8 else { throw PipedError.notAudio }
        }
    }

    deinit {
        close()
    }

    // MARK: Asking ffmpeg what it sees

    /// No more than four ffmpeg probes at a time: a probe starts a process.
    private static let probeGate = DispatchSemaphore(value: 4)

    /// What ffmpeg says of `file`: its duration and the rate of its first audio stream.
    /// The process leaves with an error, which is expected: the answer is on its error output.
    /// Never runs on the main thread: a probe starts a process and waits for it.
    public static func probe(_ file: URL, ffmpeg: URL, input: [String] = []) throws -> Probe {
        if Thread.isMainThread {
            return try DispatchQueue.global(qos: .utility).sync { try probeNow(file, ffmpeg: ffmpeg, input: input) }
        }
        return try probeNow(file, ffmpeg: ffmpeg, input: input)
    }

    private static func probeNow(_ file: URL, ffmpeg: URL, input: [String]) throws -> Probe {
        probeGate.wait()
        defer { probeGate.signal() }
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = ["-nostdin", "-hide_banner"] + input + ["-i", file.path]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { throw PipedError.cannotStart }
        // Drained on another thread: a full pipe would block the process, and the wait with it.
        let text = ProbeText()
        let reading = DispatchSemaphore(value: 0)
        let handle = errors.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            text.value = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
            reading.signal()
        }
        process.waitUntilExit()
        reading.wait()
        guard let probe = parse(text.value) else { throw PipedError.notAudio }
        return probe
    }

    /// The probe from the text ffmpeg writes about a file; nil when it names no audio stream.
    static func parse(_ text: String) -> Probe? {
        var duration: Double = 0
        var bitrate = 0
        if let line = text.range(of: "Duration: ") {
            let rest = String(text[line.upperBound...].prefix(while: { $0 != "\n" && $0 != "\r" }))
            let parts = rest.components(separatedBy: ",")
            let value = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
            if value != "N/A", let seconds = parseDuration(value) { duration = seconds }
            if let range = rest.range(of: "bitrate: ") {
                let digits = rest[range.upperBound...].prefix { $0.isNumber }
                bitrate = Int(digits) ?? 0
            }
        }
        // The first stream that is an audio one: a video may come first.
        var found: Double?
        var hasVideo = false
        for line in text.components(separatedBy: .newlines) {
            guard line.range(of: "Stream #") != nil else { continue }
            if line.range(of: "Video:") != nil, !line.contains("attached pic") { hasVideo = true }
            guard found == nil, let audio = line.range(of: "Audio:") else { continue }
            found = hertz(in: line[audio.upperBound...]) ?? 44_100
        }
        guard let rate = found else { return nil }
        // A DSD announces megahertz: a rate nothing else can play is brought back to the usual one.
        let sampleRate = rate >= 8_000 && rate <= 192_000 ? rate : 44_100
        var result = Probe(sampleRate: sampleRate, duration: duration)
        result.bitrate = bitrate
        result.estimated = text.contains("Estimating duration from bitrate")
        result.hasVideo = hasVideo
        // Only the metadata of the container: the streams' own lines are indented further.
        for line in text.split(separator: "\n") where line.hasPrefix("    ") && !line.hasPrefix("     ") {
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            if ["tracks", "system", "game", "song", "author", "title", "artist", "album",
                "album_artist", "albumartist", "track", "disc", "date", "genre"].contains(key) {
                result.tags[key] = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return result
    }

    /// "00:02:03.45" as 123.45.
    private static func parseDuration(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        guard parts.count == 3,
              let hours = Double(String(parts[0])),
              let minutes = Double(String(parts[1])),
              let seconds = Double(String(parts[2])) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    /// The first rate written ", 44100 Hz" after an `Audio:` tag.
    private static func hertz(in text: Substring) -> Double? {
        for part in text.split(separator: ",") {
            let token = String(part).trimmingCharacters(in: .whitespaces)
            guard let hertz = token.range(of: " Hz") else { continue }
            let head = String(token[..<hertz.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard let number = head.split(whereSeparator: { $0 == " " || $0 == "\t" }).last,
                  let value = Double(String(number)) else { continue }
            return value
        }
        return nil
    }

    /// The text read on another thread, handed over through a semaphore.
    private final class ProbeText: @unchecked Sendable {
        var value = ""
    }

    // MARK: Reading

    /// Up to `count` frames, de-interleaved into `left` and `right` (mono fills both). 0 at the end.
    public func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
        guard count > 0 else { return 0 }
        let channels = mono ? 1 : 2
        let bytesPerFrame = channels * 4
        gate.lock()
        defer { gate.unlock() }
        state.lock()
        guard !closed, let handle = output else { state.unlock(); return 0 }
        // GME timestamps are in milliseconds. Its last packet may extend past the song.
        let limit = retro != nil && frames > 0 ? min(Int64(count), frames - position) : Int64(count)
        guard limit > 0 else { state.unlock(); return 0 }
        let wanted = Int(limit) * bytesPerFrame
        reading = true
        var data = leftover
        leftover = Data()
        state.unlock()
        defer {
            state.lock()
            reading = false
            state.unlock()
        }
        // Whole frames are wanted: a short read may be the pipe handing what it has.
        while data.count < wanted {
            let chunk: Data?
            do { chunk = try handle.read(upToCount: wanted - data.count) } catch { chunk = nil }
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
        }
        let readFrames = min(data.count, wanted) / bytesPerFrame
        let used = readFrames * bytesPerFrame
        if readFrames > 0 {
            data.withUnsafeBytes { raw in
                if channels == 2 {
                    for index in 0..<readFrames {
                        let offset = index * bytesPerFrame
                        left[index] = raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
                        right[index] = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float.self)
                    }
                } else {
                    for index in 0..<readFrames {
                        let value = raw.loadUnaligned(fromByteOffset: index * bytesPerFrame, as: Float.self)
                        left[index] = value
                        right[index] = value
                    }
                }
            }
        }
        state.lock()
        if used < data.count { leftover = Data(data[used...]) }
        position += Int64(readFrames)
        state.unlock()
        return readFrames
    }

    /// Moves the reading point. The same frame as the current place does nothing. Any other place
    /// kills the process in flight and starts another one there.
    public func seek(to frame: Int64) throws {
        let target = max(0, frame)
        state.lock()
        let same = !closed && !reading && target == position
        state.unlock()
        if same { return }
        // The kill comes first: a read waiting on the pipe then gives way.
        let old = stopProcess()
        gate.lock()
        defer { gate.unlock() }
        if let output = old.output { try? output.close() }
        // A seek already under way may have started a process after the first kill.
        let late = stopProcess()
        if let output = late.output { try? output.close() }
        state.lock()
        defer { state.unlock() }
        guard !closed else { return }
        leftover = Data()
        position = target
        let launched = try PipedSource.launch(ffmpeg: ffmpeg, file: file, rate: sampleRate, mono: mono,
                                              retro: retro, timing: timing, movie: movie, at: Double(target) / sampleRate)
        process = launched.process
        output = launched.output
    }

    /// Kills the process and lets go of the pipe. Idempotent; reading afterwards gives 0.
    public func close() {
        state.lock()
        if closed { state.unlock(); return }
        closed = true
        let process = self.process
        let output = self.output
        self.process = nil
        self.output = nil
        state.unlock()
        if let process, process.isRunning { process.terminate() }
        // Waits for the read in flight, which the kill just ended, before closing its handle.
        gate.lock()
        // A seek already under way may have started another process.
        let late = stopProcess()
        if let process = late.process, process.isRunning { process.terminate() }
        if let output = late.output { try? output.close() }
        if let output { try? output.close() }
        gate.unlock()
    }

    // MARK: The process

    /// Kills the running process and hands back what held it. The caller keeps the output alive
    /// until the read in flight has given way.
    private func stopProcess() -> (process: Process?, output: FileHandle?) {
        state.lock()
        let process = self.process
        let output = self.output
        self.process = nil
        self.output = nil
        state.unlock()
        if let process, process.isRunning { process.terminate() }
        return (process, output)
    }

    private static func launch(ffmpeg: URL, file: URL, rate: Double, mono: Bool, retro: RetroTrack?, timing: RetroTiming?,
                               movie: (stream: Int, duration: Double)?, at seconds: Double)
        throws -> (process: Process, output: FileHandle) {
        let process = Process()
        process.executableURL = ffmpeg
        var arguments = ["-nostdin", "-v", "error"]
        // Before the input: ffmpeg then jumps instead of decoding and throwing the beginning away.
        // Preroll compressed movie audio before trimming to the requested point.
        // AVI/MP3 in particular needs earlier packets to rebuild the bit reservoir.
        let preroll = movie == nil ? 0 : min(1, seconds)
        if seconds > preroll && retro == nil { arguments += ["-ss", String(format: "%.6f", seconds - preroll)] }
        if let retro { arguments += RetroMusic.input(file.pathExtension.lowercased(), index: retro.index) }
        if movie != nil { arguments += ["-protocol_whitelist", "file,pipe", "-max_alloc", "134217728", "-threads", "2"] }
        arguments += ["-i", file.path]
        if let movie {
            if preroll > 0 { arguments += ["-ss", String(preroll)] }
            // Align late audio to the movie timeline and keep its last, silent frames on the same clock.
            arguments += ["-af", "aresample=async=1:first_pts=0,apad", "-t", String(max(0, movie.duration - seconds))]
        }
        arguments += timing?.output(at: seconds) ?? []
        arguments += ["-vn", "-map", movie.map { "0:\($0.stream)" } ?? "0:a:0", "-ac", mono ? "1" : "2",
                      "-ar", rateArgument(rate), "-f", "f32le", "pipe:1"]
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // The process is never waited for on the calling thread: the handler sees it end.
        process.terminationHandler = { _ in }
        do { try process.run() } catch { throw PipedError.cannotStart }
        return (process, pipe.fileHandleForReading)
    }

    private static func rateArgument(_ rate: Double) -> String {
        let rounded = rate.rounded()
        return abs(rate - rounded) < 0.5 ? String(Int(rounded)) : String(format: "%.3f", rate)
    }
}
