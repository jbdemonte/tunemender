import Foundation

/// Exactly one engine voice per movie. A movie with no soundtrack, or
/// with an unsupported selection, advances on the same clock via silence.
public struct MovieSound: Sendable {
    public let info: MovieInfo
    public let selected: Int?
    public let source: SampleSource
    public let unsupported: Bool

    public init(file: URL, ffmpeg: URL, audioID: Int?) async throws {
        let info = try MovieInfo.inspect(file, ffmpeg: ffmpeg)
        guard info.duration > 0, info.picture != nil else { throw MovieInfo.Failure.unreadable }
        self.info = info
        let stream = info.audio.first { $0.id == audioID } ?? info.audio.first(where: \.preferred) ?? info.audio.first
        selected = stream?.id
        if let id = stream?.nativeID,
           let native = try? await MovieAudioReader(file: file, trackID: id, duration: info.duration) {
            source = native
            unsupported = false
        } else if let stream, let pipe = try? PipedSource(file: file, ffmpeg: ffmpeg, movie: (stream.id, info.duration)) {
            source = pipe
            unsupported = false
        } else {
            source = Silent(duration: info.duration)
            unsupported = stream != nil
        }
    }

    private final class Silent: SampleSource, @unchecked Sendable {
        let sampleRate = 48_000.0
        let frames: Int64
        private let lock = NSLock()
        private var position: Int64 = 0

        init(duration: Double) { frames = Int64(duration * sampleRate) }
        func seek(to frame: Int64) { lock.withLock { position = min(frames, max(0, frame)) } }
        func close() { lock.withLock { position = frames } }
        func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
            lock.withLock {
                let read = min(max(0, count), Int(frames - position))
                left.update(repeating: 0, count: read)
                right.update(repeating: 0, count: read)
                position += Int64(read)
                return read
            }
        }
    }
}
