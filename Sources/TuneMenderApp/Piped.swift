import Foundation
import TuneMenderCore

private enum PipedFailure: LocalizedError {
    case noConverter

    var errorDescription: String? { Converter.installHint }
}

/// The sources ffmpeg feeds as it decodes, one per track. A source is made off the main actor,
/// kept until it is taken, and closed as soon as the player no longer wants its track.
@MainActor
final class Piped {
    private struct Job {
        let token: UUID
        let task: Task<(source: PipedSource, duration: Double), Error>
    }

    private var ready: [URL: (source: PipedSource, duration: Double)] = [:]
    private var running: [URL: Job] = [:]
    /// What the player still wants: the current track and the next.
    private var kept: Set<URL>?
    /// Changes when everything is let go, so that a source made late is closed, not kept.
    private var generation = 0

    /// The source of `url`, made now when it is not ready yet. It is taken, like `take` would.
    /// A fabrication can finish between the wait and the take: one more turn is enough.
    func source(for track: Track) async throws -> (source: PipedSource, duration: Double) {
        for _ in 0..<2 {
            try await prepare(track)
            if let taken = take(track.id) { return taken }
        }
        throw CancellationError()
    }

    /// Makes sure the source of `url` is ready for a later `take`. One fabrication per URL at a
    /// time: the calls made meanwhile wait for the same one.
    func prepare(_ track: Track) async throws {
        let url = track.id
        try Task.checkCancellation()
        if ready[url] != nil { return }
        if let job = running[url] {
            _ = try await job.task.value
            // The call that started the fabrication stores it, on this same actor: let it run.
            while running[url]?.token == job.token { await Task.yield() }
            if ready[url] == nil { throw CancellationError() }
            return
        }
        let epoch = generation
        guard let converter = AppModel.current?.converter else { throw PipedFailure.noConverter }
        let ffmpeg = converter.ffmpeg
        let token = UUID()
        let task = Task.detached(priority: .userInitiated) { () throws -> (source: PipedSource, duration: Double) in
            try Task.checkCancellation()
            let source = try PipedSource(file: track.url, ffmpeg: ffmpeg, retro: track.retro)
            return (source, Double(source.frames) / source.sampleRate)
        }
        running[url] = Job(token: token, task: task)
        do {
            let made = try await task.value
            if running[url]?.token == token { running[url] = nil }
            // Let go while it was being made: the process does not stay behind.
            guard epoch == generation, kept.map({ $0.contains(url) }) ?? true else {
                made.source.close()
                throw CancellationError()
            }
            // Two calls can outlive a cancellation and finish twice: one source per track stays.
            if ready[url] != nil {
                made.source.close()
                return
            }
            ready[url] = made
        } catch {
            if running[url]?.token == token { running[url] = nil }
            throw error
        }
    }

    /// The source ready for `url`, forgotten: a source serves one voice alone.
    func take(_ url: URL) -> (source: PipedSource, duration: Double)? {
        ready.removeValue(forKey: url)
    }

    /// Whether a source is ready to be taken.
    func isReady(_ url: URL) -> Bool {
        ready[url] != nil
    }

    /// Keeps the sources of these tracks alone: the others are closed, their fabrications stopped.
    func keep(_ urls: Set<URL>) {
        kept = urls
        for url in Array(ready.keys) where !urls.contains(url) {
            ready.removeValue(forKey: url)?.source.close()
        }
        for (url, job) in Array(running) where !urls.contains(url) {
            job.task.cancel()
            running[url] = nil
        }
    }

    /// Stops every fabrication and closes every source.
    func clear() {
        generation += 1
        // Empty, not nil: a source asked for before the clear is refused, not started.
        kept = []
        for job in running.values { job.task.cancel() }
        running.removeAll()
        for value in ready.values { value.source.close() }
        ready.removeAll()
    }
}
