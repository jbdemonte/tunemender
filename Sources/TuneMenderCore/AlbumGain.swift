import CryptoKit
import Foundation

/// Shared correction for a complete album, or one track when peak-safe boost is selected.
public enum AlbumGain {
    public struct Options: Hashable, Sendable {
        public let album: Bool, measure: Bool, boost: Bool
        public init(album: Bool, measure: Bool, boost: Bool) {
            self.album = album
            self.measure = measure
            self.boost = boost
        }
    }

    static func tagged(_ list: [[String: String]], options: Options) -> Double? {
        var common: Double?, peak: Float?
        for tags in list {
            func tag(_ key: String) -> String? {
                tags.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
            }
            var fields = tags
            if options.album {
                fields = [:]
                fields["REPLAYGAIN_TRACK_GAIN"] = tag("REPLAYGAIN_ALBUM_GAIN")
                fields["R128_TRACK_GAIN"] = tag("R128_ALBUM_GAIN")
            }
            guard let db = TrackGain.decibels(from: fields), common == nil || common == db else { return nil }
            common = db
            if let value = tag(options.album ? "REPLAYGAIN_ALBUM_PEAK" : "REPLAYGAIN_TRACK_PEAK"),
               let p = Float(value.trimmingCharacters(in: .whitespacesAndNewlines)), p.isFinite, p > 0 {
                guard peak == nil || peak == p else { return nil }
                peak = p
            } else if options.album || (db > 0 && options.boost) { return nil }
        }
        guard let common else { return nil }
        return correction(common, peak: peak ?? 0, boost: options.boost)
    }

    static func correction(_ db: Double, peak: Float, boost: Bool) -> Double {
        guard db.isFinite else { return 0 }
        if db <= 0 { return max(-12, db) }
        guard boost, peak.isFinite, peak > 0 else { return 0 }
        return max(0, TrackGain.limited(db, peak: peak * 1.01))
    }

    static func fingerprint(_ tracks: [Track], options: Options) -> String? {
        guard !tracks.isEmpty else { return nil }
        var hash = SHA256()
        func add(_ value: String) { hash.update(data: Data((value + "\0").utf8)) }
        add("gain-1-\(options.album)-\(options.measure)-\(options.boost)")
        for track in tracks {
            var info = stat()
            guard !Task.isCancelled, track.url.isFileURL, !track.isVideo, !track.isMIDI,
                  stat(track.url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return nil }
            add(track.albumKey ?? "")
            add(track.trackKey)
            add("\(track.cue?.start ?? 0)-\(track.playbackMilliseconds)")
            add("\(info.st_dev)-\(info.st_ino)-\(info.st_size)-\(info.st_mtimespec.tv_sec)-\(info.st_mtimespec.tv_nsec)")
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func factor(for tracks: [Track], options: Options, ffmpeg: URL?, store: LoudnessStore) async -> Float? {
        guard let key = fingerprint(tracks, options: options) else { return nil }
        if let db = store.decibels(for: key) { return TrackGain.balanceFactor(decibels: db) }
        var list = [[String: String]]()
        for track in tracks {
            guard !Task.isCancelled else { return nil }
            guard let file = TagFile(url: track.url, readOnly: true) else { list.append([:]); continue }
            list.append(file.allProperties())
            file.close()
        }
        let db: Double
        if let tagged = tagged(list, options: options) {
            db = tagged
        } else {
            guard options.measure, var album = LoudnessMeter(sampleRate: 48_000) else { return nil }
            for track in tracks {
                guard !Task.isCancelled, let part = await measure(track, ffmpeg: ffmpeg) else { return nil }
                album.appendMeasurement(part)
            }
            guard let level = album.loudness else { return nil }
            db = correction(TrackGain.tagLevel - level, peak: album.peak, boost: options.boost)
        }
        guard !Task.isCancelled, key == fingerprint(tracks, options: options) else { return nil }
        store.set(db, for: key)
        return TrackGain.balanceFactor(decibels: db)
    }

    private static func measure(_ track: Track, ffmpeg: URL?) async -> LoudnessMeter? {
        if let ffmpeg, OpenedFiles.isPiped(track.url) {
            guard let pipe = try? PipedSource(file: track.url, ffmpeg: ffmpeg, retro: track.retro) else { return nil }
            return await withTaskCancellationHandler {
                read(pipe, track: track)
            } onCancel: { pipe.close() }
        }
        guard let source = try? AudioSource(url: track.url) else { return nil }
        return read(source, track: track)
    }

    private static func read(_ source: SampleSource, track: Track) -> LoudnessMeter? {
        defer { source.close() }
        let rate = source.sampleRate
        guard var meter = LoudnessMeter(sampleRate: rate) else { return nil }
        let start = Int64((Double(track.cue?.start ?? 0) * rate / 1000).rounded())
        let segment = track.cue.map { Int64((Double($0.milliseconds) * rate / 1000).rounded()) }
        let expected = segment ?? source.frames
        guard start >= 0, expected > 0 else { return nil }
        let chunk = 16_384
        let left = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer { left.deallocate(); right.deallocate() }
        var total: Int64 = 0
        do {
            if start != 0 { try source.seek(to: start) }
            while !Task.isCancelled {
                let wanted = segment.map { min(chunk, Int($0 - total)) } ?? chunk
                if wanted == 0 { break }
                let count = try source.read(wanted, left: left, right: right)
                if count == 0 { break }
                meter.add(left: left, right: right, count: count)
                total += Int64(count)
            }
        } catch { return nil }
        // Compressed duration estimates include encoder padding. Never cache a partial decode.
        let tolerance = segment == nil ? min(4096, expected / 50) : 1
        return !Task.isCancelled && total > 0 && total >= expected - tolerance ? meter : nil
    }
}
