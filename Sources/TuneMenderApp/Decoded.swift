import Foundation
import TuneMenderCore

private enum DecodedError: LocalizedError {
    case notEnoughSpace
    case noConverter

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace: return L("Not enough free space to play this track.")
        case .noConverter: return Converter.installHint
        }
    }
}

/// The copies ffmpeg makes of the tracks macOS cannot decode (Ogg Vorbis and Opus), in the caches.
/// At most the track being played and the next one are kept; everything else is stopped and erased.
@MainActor
final class Decoded {
    /// Next to the copies the analyser makes for files off the local disks.
    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TuneMender/decoded", isDirectory: true)
    }

    /// Removes what a previous run may have left.
    static func sweep() { try? FileManager.default.removeItem(at: folder) }

    private struct Job {
        let token: UUID
        let task: Task<URL, Error>
    }

    private var made: [URL: URL] = [:]
    private var running: [URL: Job] = [:]
    /// What the player still wants: the current track and the next.
    private var kept: Set<URL>?
    /// Names come from a counter, never from the track: a name says nothing of the music.
    private var counter = 0
    /// Changes when everything is let go, so that a decode finishing late writes nothing down.
    private var generation = 0

    /// The decoded file of `url`, made now when it is not there yet. One fabrication per URL at a
    /// time: the calls made meanwhile wait for the same one.
    func file(for url: URL) async throws -> URL {
        try Task.checkCancellation()
        // Let go since the call was made (the player stopped): nothing is decoded.
        if let kept, !kept.contains(url) { throw CancellationError() }
        if let file = fileIfReady(for: url) { return file }
        let epoch = generation
        if let job = running[url] {
            let file = try await job.task.value
            guard epoch == generation, kept?.contains(url) != false else { throw CancellationError() }
            if let ready = fileIfReady(for: url) { return ready }
            guard FileManager.default.fileExists(atPath: file.path) else { throw CancellationError() }
            return file
        }
        guard let converter = AppModel.current?.converter else { throw DecodedError.noConverter }
        // The user's disk is small: a track is not decoded when little room is left.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let values = try? caches.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free < 1_000_000_000 {
            throw DecodedError.notEnoughSpace
        }
        try FileManager.default.createDirectory(at: Decoded.folder, withIntermediateDirectories: true)
        counter += 1
        let name = "track-\(counter)"
        let folder = Decoded.folder
        let token = UUID()
        let task = Task.detached(priority: .userInitiated) {
            try converter.decodeForPlayback(source: url, into: folder, name: name,
                                            cancelled: { Task.isCancelled })
        }
        running[url] = Job(token: token, task: task)
        do {
            let file = try await task.value
            if running[url]?.token == token { running[url] = nil }
            // Let go while it was being made: the file does not stay behind.
            if epoch != generation || kept.map({ !$0.contains(url) }) == true {
                try? FileManager.default.removeItem(at: file)
                throw CancellationError()
            }
            // Two calls can outlive a cancellation and finish twice: one file per track stays.
            if let existing = made[url], existing != file {
                if FileManager.default.fileExists(atPath: existing.path) {
                    try? FileManager.default.removeItem(at: file)
                    return existing
                }
                made[url] = nil
            }
            made[url] = file
            return file
        } catch {
            if running[url]?.token == token { running[url] = nil }
            throw error
        }
    }

    /// The decoded file of `url` when it is ready; nil while it is not made or being made.
    func fileIfReady(for url: URL) -> URL? {
        guard let file = made[url] else { return nil }
        guard FileManager.default.fileExists(atPath: file.path) else {
            made[url] = nil
            return nil
        }
        return file
    }

    /// Keeps the decoded files of these tracks alone: the others are stopped and erased.
    func keep(_ urls: Set<URL>) {
        kept = urls
        for source in Array(running.keys) where !urls.contains(source) {
            running[source]?.task.cancel()
            running[source] = nil
        }
        for source in Array(made.keys) where !urls.contains(source) {
            if let file = made.removeValue(forKey: source) { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Stops every decode and empties the folder.
    func clear() {
        generation += 1
        // Empty, not nil: a decode asked for before the clear is refused rather than started.
        kept = []
        for job in running.values { job.task.cancel() }
        running.removeAll()
        made.removeAll()
        try? FileManager.default.removeItem(at: Decoded.folder)
    }
}
