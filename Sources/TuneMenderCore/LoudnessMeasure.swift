import AVFoundation
import Foundation

/// Measures a track once, as the broadcast rule does (`LoudnessMeter`), to find the correction that
/// evens its volume. A CUE sheet's track is read from its own start to its own end, and no track is read past
/// its first ten minutes. The whole reading is off the main thread and gives way when its task is
/// cancelled.
public enum LoudnessMeasure {
    /// The correction in decibels, and the peak of the sound as it was read (before thinning).
    public struct Result: Equatable, Sendable {
        public var decibels: Double
        public var peak: Float
        public init(decibels: Double, peak: Float) {
            self.decibels = decibels
            self.peak = peak
        }
    }

    /// Ten minutes at most.
    public static let maximumSeconds = 600.0

    /// The correction of `track`, or nil when the sound cannot be read or has nothing to measure.
    public static func measure(_ track: Track, ffmpeg: URL?) async -> Result? {
        let start = track.cue.map { Double($0.start) / 1000 } ?? 0
        let end = track.cue.map { Double($0.end) / 1000 }
        if let ffmpeg, OpenedFiles.isPiped(track.url) {
            return await measurePiped(track, start: start, end: end, ffmpeg: ffmpeg)
        }
        return measureFile(track, start: start, end: end)
    }

    /// Ogg, Opus, WMA, console music and the other formats ffmpeg decodes, through the same pipe as
    /// the player. Closing the source from the cancellation handler lets a read waiting on the
    /// pipe return.
    private static func measurePiped(_ track: Track, start: Double, end: Double?, ffmpeg: URL) async -> Result? {
        guard let source = try? PipedSource(file: track.url, ffmpeg: ffmpeg, retro: track.retro) else { return nil }
        return await withTaskCancellationHandler {
            defer { source.close() }
            let rate = source.sampleRate
            guard var meter = LoudnessMeter(sampleRate: rate) else { return nil }
            if start > 0 { try? source.seek(to: Int64((start * rate).rounded())) }
            let limit = min(maximumSeconds, end.map { max(0, $0 - start) } ?? maximumSeconds)
            guard limit > 0 else { return nil }
            let frames = Int(limit * rate)
            let chunk = 16_384
            let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
            let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
            left.initialize(repeating: 0, count: chunk)
            right.initialize(repeating: 0, count: chunk)
            defer { left.deallocate(); right.deallocate() }
            var done = 0
            while done < frames {
                if Task.isCancelled { return nil }
                let wanted = min(chunk, frames - done)
                let count: Int
                do { count = try source.read(wanted, left: left, right: right) } catch { break }
                guard count > 0 else { break }
                meter.add(left: left, right: right, count: count)
                done += count
            }
            return meter.balancing.map { Result(decibels: $0, peak: meter.peak) }
        } onCancel: {
            source.close()
        }
    }

    /// MP3, M4A, FLAC, WAV and the other formats macOS reads itself. The passage of a CUE sheet
    /// is reached by its frame and stops at its end.
    private static func measureFile(_ track: Track, start: Double, end: Double?) -> Result? {
        guard let file = try? AVAudioFile(forReading: track.url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard file.length > 0, var meter = LoudnessMeter(sampleRate: rate) else { return nil }
        let firstFrame = AVAudioFramePosition((max(0, start) * rate).rounded())
        guard firstFrame < file.length else { return nil }
        file.framePosition = firstFrame
        let available = Double(file.length - firstFrame) / rate
        let limit = min(maximumSeconds, min(available, end.map { max(0, $0 - start) } ?? available))
        guard limit > 0 else { return nil }
        let chunk: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        let wantedFrames = Int64(limit * rate)
        var done: Int64 = 0
        while done < wantedFrames {
            if Task.isCancelled { return nil }
            let wanted = AVAudioFrameCount(min(Int64(chunk), wantedFrames - done))
            do { try file.read(into: buffer, frameCount: wanted) } catch { break }
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            let left = UnsafePointer(channels[0])
            let right = format.channelCount > 1 ? UnsafePointer(channels[1]) : left
            meter.add(left: left, right: right, count: count)
            done += Int64(count)
            if count < Int(wanted) { break }
        }
        return meter.balancing.map { Result(decibels: $0, peak: meter.peak) }
    }
}
