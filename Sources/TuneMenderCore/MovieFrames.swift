import AVFoundation
import CoreImage
import Foundation

/// Pictures have no player of their own. Keep at most one future frame and
/// consult the engine's sample clock again on each display refresh.
public actor MovieFrames {
    public struct Frame: Sendable {
        public let seconds: Double
        public let image: CGImage
    }

    private let file: URL
    private let ffmpeg: URL
    private let stream: Int
    private var native: Native?
    private var pipe: PipeReader?
    private var ahead: Frame?
    private var lastTime: Double?
    private var ended = false
    private var closed = false
    public var usesNativeVideo: Bool { native != nil }

    public init(file: URL, ffmpeg: URL, stream: Int) async {
        self.file = file
        self.ffmpeg = ffmpeg
        self.stream = stream
        if file.isFileURL, let native = try? await Native(file) { self.native = native }
    }

    public func close() {
        closed = true
        native = nil
        pipe = nil
        ahead = nil
    }

    public func frame(at seconds: Double) throws -> Frame? {
        guard !closed, file.isFileURL, (0...172_800).contains(seconds) else { throw MovieInfo.Failure.unreadable }
        let jump = lastTime.map { seconds < $0 - 0.001 || seconds - $0 > 0.5 } ?? true
        if jump {
            ahead = nil
            ended = false
            pipe = nil
            if let native {
                do { try native.seek(seconds) } catch { self.native = nil }
            }
        }
        let first = lastTime == nil
        lastTime = seconds
        var latest: Frame?
        // Don't monopolize the worker on files with extreme frame rates.
        for _ in 0..<32 where !ended {
            if ahead == nil {
                if let native {
                    do { ahead = try native.read() } catch { self.native = nil }
                    if jump && ahead == nil { self.native = nil }
                }
                if native == nil {
                    if pipe == nil { pipe = try PipeReader(file, ffmpeg: ffmpeg, stream: stream, start: seconds) }
                    ahead = try pipe?.read()
                }
                if ahead == nil {
                    if first && latest == nil { throw MovieInfo.Failure.unreadable }
                    ended = true
                    break
                }
            }
            guard let next = ahead, next.seconds <= seconds + 0.001 else { break }
            latest = next
            ahead = nil
        }
        return latest
    }

    /// The timestamp is the presentation timestamp, including variable frame
    /// durations. Apply the track's orientation before displaying its pixels.
    private final class Native {
        let asset: AVURLAsset
        let track: AVAssetTrack
        let transform: CGAffineTransform
        let context = CIContext(options: [.cacheIntermediates: false])
        var reader: AVAssetReader?
        var output: AVAssetReaderTrackOutput?

        init(_ file: URL) async throws {
            let asset = AVURLAsset(url: file)
            guard let track = try await asset.loadTracks(withMediaType: .video).first,
                  try await track.load(.isDecodable) else { throw MovieInfo.Failure.unreadable }
            let size = try await track.load(.naturalSize)
            guard (1...8192).contains(size.width), (1...8192).contains(size.height),
                  size.width * size.height <= 4096 * 2160 else { throw MovieInfo.Failure.limit }
            self.asset = asset
            self.track = track
            self.transform = try await track.load(.preferredTransform)
        }

        deinit { reader?.cancelReading() }

        func seek(_ seconds: Double) throws {
            reader?.cancelReading()
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw MovieInfo.Failure.unreadable }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: seconds, preferredTimescale: 60_000),
                                           duration: .positiveInfinity)
            guard reader.startReading() else { throw MovieInfo.Failure.unreadable }
            self.reader = reader
            self.output = output
        }

        func read() throws -> Frame? {
            guard let sample = output?.copyNextSampleBuffer(), let pixels = sample.imageBuffer else {
                if reader?.status == .failed { throw MovieInfo.Failure.unreadable }
                return nil
            }
            let image = CIImage(cvPixelBuffer: pixels).transformed(by: transform)
            let rect = image.extent
            guard rect.width > 0, rect.height > 0, rect.width * rect.height <= 4096 * 2160,
                  let cg = context.createCGImage(image, from: rect) else { throw MovieInfo.Failure.unreadable }
            return Frame(seconds: sample.presentationTimeStamp.seconds, image: cg)
        }
    }

    /// FFmpeg does frame-rate conversion on the source timestamps. Frame N
    /// is indexed from the seek origin, never by summing refresh intervals.
    static func time(start: Double, frame: Int) -> Double { start + Double(frame) / 30 }

    private final class PipeReader {
        let process = Process()
        let input: FileHandle
        let start: Double
        var index = 0

        init(_ file: URL, ffmpeg: URL, stream: Int, start: Double) throws {
            let pipe = Pipe()
            self.input = pipe.fileHandleForReading
            self.start = start
            process.executableURL = ffmpeg
            process.arguments = ["-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe",
                "-max_alloc", "134217728", "-threads", "2", "-filter_threads", "1",
                "-ss", String(start), "-i", file.path, "-map", "0:\(stream)", "-an", "-sn",
                "-vf", "fps=30:start_time=0,scale=w='min(iw,1280)':h='min(ih,720)':force_original_aspect_ratio=decrease:reset_sar=1",
                "-threads", "1", "-c:v", "ppm", "-f", "image2pipe", "pipe:1"]
            process.standardOutput = pipe
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in }
            try process.run()
        }

        deinit {
            try? input.close()
            if process.isRunning { process.terminate() }
        }

        func read() throws -> Frame? {
            let timeout = DispatchWorkItem { [process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: timeout)
            defer { timeout.cancel() }
            // Only our ppm encoder's three-line P6 header is accepted.
            var header: [UInt8] = [], lines = 0
            while lines < 3 {
                guard let byte = try input.read(upToCount: 1)?.first else { return nil }
                guard header.count < 64 else { throw MovieInfo.Failure.unreadable }
                header.append(byte)
                if byte == 10 { lines += 1 }
            }
            let fields = String(decoding: header, as: UTF8.self).split(whereSeparator: \.isWhitespace)
            guard fields.count == 4, fields[0] == "P6", fields[3] == "255",
                  let w = Int(fields[1]), let h = Int(fields[2]), (1...1280).contains(w), (1...720).contains(h)
            else { throw MovieInfo.Failure.limit }
            let count = w * h * 3
            var data = Data(capacity: count)
            while data.count < count {
                guard let part = try input.read(upToCount: count - data.count), !part.isEmpty
                else { throw MovieInfo.Failure.unreadable }
                data.append(part)
            }
            guard let provider = CGDataProvider(data: data as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24,
                                      bytesPerRow: w * 3, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: true,
                                      intent: .defaultIntent) else { throw MovieInfo.Failure.unreadable }
            defer { index += 1 }
            return Frame(seconds: MovieFrames.time(start: start, frame: index), image: image)
        }
    }
}
