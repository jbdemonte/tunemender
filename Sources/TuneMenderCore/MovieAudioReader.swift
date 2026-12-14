import AVFoundation

/// AVFoundation's native soundtrack decoder. The track ID in an MP4's
/// stream descriptor maps to AVAssetTrack.trackID. Never fall back to a
/// language match, which could play a different commentary or dub.
public final class MovieAudioReader: SampleSource, @unchecked Sendable {
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let gate = NSLock()
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var position: Int64 = 0
    private var start: Int64 = 0
    private var pcm = [Float]()
    private var ended = false
    private var closed = false
    public let sampleRate = 48_000.0
    public let frames: Int64

    init(file: URL, trackID: Int32, duration: Double) async throws {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first(where: { $0.trackID == trackID }),
              try await track.load(.isDecodable) else { throw MovieInfo.Failure.unreadable }
        self.asset = asset
        self.track = track
        self.frames = Int64(duration * sampleRate)
        try seek(to: 0)
        guard !pcm.isEmpty else { throw MovieInfo.Failure.unreadable }
    }

    public func close() {
        gate.withLock {
            reader?.cancelReading()
            reader = nil
            output = nil
            closed = true
            pcm = []
        }
    }

    public func seek(to frame: Int64) throws {
        try gate.withLock {
            guard !closed else { return }
            reader?.cancelReading()
            position = min(max(0, frame), frames)
            ended = position >= frames
            pcm = []
            guard !ended else { return }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
            ])
            guard reader.canAdd(output) else { throw MovieInfo.Failure.unreadable }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: CMTime(value: max(0, position - 4800), timescale: 48_000), duration: .positiveInfinity)
            guard reader.startReading() else { throw MovieInfo.Failure.unreadable }
            self.reader = reader
            self.output = output
            try decode()
        }
    }

    private func decode() throws {
        guard let sample = output?.copyNextSampleBuffer(), let bytes = sample.dataBuffer else {
            if reader?.status == .failed { throw MovieInfo.Failure.unreadable }
            ended = true
            return
        }
        let count = CMBlockBufferGetDataLength(bytes)
        let time = sample.presentationTimeStamp.seconds
        guard (8...1_048_576).contains(count), count % 8 == 0, time.isFinite, abs(time) < 200_000
        else { throw MovieInfo.Failure.limit }
        start = Int64((time * sampleRate).rounded())
        pcm = [Float](repeating: 0, count: count / 4)
        let status = pcm.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(bytes, atOffset: 0, dataLength: count, destination: raw.baseAddress!)
        }
        if status != noErr { throw MovieInfo.Failure.unreadable }
    }

    public func read(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) throws -> Int {
        try gate.withLock {
            guard !closed, count > 0 else { return 0 }
            let wanted = min(count, Int(frames - position))
            var written = 0
            while written < wanted {
                if !ended, position >= start + Int64(pcm.count / 2) {
                    try decode()
                    continue
                }
                if ended || position < start {
                    let n = ended ? wanted - written : min(wanted - written, Int(start - position))
                    left.advanced(by: written).update(repeating: 0, count: n)
                    right.advanced(by: written).update(repeating: 0, count: n)
                    written += n
                    position += Int64(n)
                } else {
                    let offset = Int(position - start)
                    let n = min(wanted - written, pcm.count / 2 - offset)
                    for index in 0..<n {
                        left[written + index] = pcm[(offset + index) * 2]
                        right[written + index] = pcm[(offset + index) * 2 + 1]
                    }
                    written += n
                    position += Int64(n)
                }
            }
            return written
        }
    }
}
