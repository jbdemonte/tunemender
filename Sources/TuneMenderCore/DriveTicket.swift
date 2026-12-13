import Foundation

/// What tells one drive from another mounted at the same place: its volume identifier, or, for cards
/// that have none of their own, when they were formatted, their name and their size. Nil when the
/// system says nothing of it. Read from the URL given: a URL made now reads what the system says now.
public enum VolumeIdentity {
    public static func of(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeCreationDateKey, .volumeNameKey, .volumeTotalCapacityKey]) else { return nil }
        return values.volumeUUIDString ?? "\(values.volumeCreationDate?.timeIntervalSince1970 ?? 0) \(values.volumeName ?? "") \(values.volumeTotalCapacity ?? 0)"
    }

    /// The identity of the drive mounted at `path` now.
    public static func now(at path: String) -> String? { of(URL(fileURLWithPath: path, isDirectory: true)) }
}

/// A drive as it was when something began on it: valid while that very medium is mounted there.
/// Revoked by the app the moment the system says it left (even if the same card comes back), and read
/// afresh on every look, from any thread: never a value cached a moment ago.
public final class DriveTicket: @unchecked Sendable {
    public let path: String
    public let identity: String
    private let read: @Sendable (String) -> String?
    private let lock = NSLock()
    private var revoked = false

    public init(path: String, identity: String, read: @escaping @Sendable (String) -> String? = { VolumeIdentity.now(at: $0) }) {
        self.path = path; self.identity = identity; self.read = read
    }

    public func revoke() { lock.lock(); revoked = true; lock.unlock() }

    public var isValid: Bool {
        guard !isRevoked else { return false }
        let same = read(path) == identity
        // Revoked while the drive was being read (gone, then the same card back): not valid either.
        return same && !isRevoked
    }

    private var isRevoked: Bool { lock.lock(); defer { lock.unlock() }; return revoked }
}

/// The stop switch of a job, shared with the work done off the main thread. A job on a drive follows
/// that drive's ticket too: it stops by itself once the drive is no longer the one.
public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var ticket: DriveTicket?
    private var lastLook = -Double.infinity
    private let clock: @Sendable () -> Double

    public init(clock: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) { self.clock = clock }

    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    public func follows(_ ticket: DriveTicket) { lock.lock(); self.ticket = ticket; lock.unlock() }

    /// For the loops of a job: the drive is looked at again at most every tenth of a second.
    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return true }
        guard let ticket else { return false }
        let now = clock()
        guard now - lastLook >= 0.1 else { return false }
        lastLook = now
        if !ticket.isValid { cancelled = true }
        return cancelled
    }

    /// Right before a write: the drive looked at now, every time.
    public var driveHere: Bool {
        lock.lock(); let ticket = self.ticket; lock.unlock()
        return ticket?.isValid ?? true
    }
}
