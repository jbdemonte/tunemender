import Foundation
import TuneMenderCore

/// Keeps the session of the player: where its file is, when it is written, and how.
/// What the player knows is read on the main actor; only the writing leaves it.
@MainActor
final class SessionKeeper {
    static let shared = SessionKeeper()

    /// Where the last session waits for the next launch.
    nonisolated static var file: URL { Session.file(in: LibraryIndex.supportDirectory) }

    /// The setting that asks the player to find its queue again; on by default.
    static var enabled: Bool { UserDefaults.standard.object(forKey: "playerResume") as? Bool ?? true }

    private let io = DispatchQueue(label: "TuneMender.session", qos: .utility)
    private var pending: Task<Void, Never>?
    private var wanted: (@MainActor () -> Session?)?
    private var lastWrite = Date.distantPast

    private init() {}

    /// Asks for the session to be kept. Several asks within a second make one write.
    func schedule(_ snapshot: @escaping @MainActor () -> Session?) {
        wanted = snapshot
        guard pending == nil else { return }
        let delay = max(0, 1 - Date().timeIntervalSince(lastWrite))
        pending = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            // Forgotten or written at once meanwhile: this late task must not write anything.
            guard let self, !Task.isCancelled else { return }
            self.pending = nil
            self.flushWanted()
        }
    }

    /// Writes at once, synchronously: the application is leaving.
    func writeNow(_ snapshot: @MainActor () -> Session?) {
        pending?.cancel()
        pending = nil
        wanted = nil
        lastWrite = Date()
        let session = snapshot()
        io.sync { SessionKeeper.write(session) }
    }

    /// Forgets the session: the setting was turned off.
    func forget() {
        pending?.cancel()
        pending = nil
        wanted = nil
        io.async { SessionKeeper.write(nil) }
    }

    private func flushWanted() {
        let session = wanted?()
        wanted = nil
        lastWrite = Date()
        io.async { SessionKeeper.write(session) }
    }

    private nonisolated static func write(_ session: Session?) {
        guard let session else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? session.save(to: file)
    }
}

extension Player {
    /// Keeps the session, off the main thread and at most once a second.
    func saveSession() {
        guard SessionKeeper.enabled else { SessionKeeper.shared.forget(); return }
        SessionKeeper.shared.schedule { [weak self] in self?.sessionSnapshot }
    }

    /// The same, for the moment the application leaves: the write is over when the call returns.
    /// The long tracks' places and the measured corrections are written too.
    func saveSessionNow() {
        saveForQuit()
        guard sessionTouched else { return }
        SessionKeeper.shared.writeNow { [weak self] in
            guard SessionKeeper.enabled else { return nil }
            return self?.sessionSnapshot
        }
    }
}
