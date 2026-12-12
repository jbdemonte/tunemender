#if DEBUG
import Foundation

/// Measurement and test only (tasks/084 B4, DEBUG builds): what the HD preparations did, and two
/// gates that hold each one until it is let through. The sequences of B1 (one preparation at a
/// time, no late publication) can then be played without relying on how fast a preparation is:
/// `classic.hd.hold:start` holds the next ones at their start, `classic.hd.hold:end` holds them
/// with their result made, before it returns (a late success), `classic.hd.hold:off` lets every
/// held one go; `classic.hd.release` lets the oldest held one go; `classic.hd.log` prints the
/// events and the most preparations ever past the start gate at once (it must stay at most 1).
///
/// The start gate sits in the detached task, after it has waited for the preparation started
/// before it. Cancelling a held preparation does not let it through: it leaves when released,
/// and then stops at its cancellation check (start) or returns its result (end).
final class ClassicHDProbe: @unchecked Sendable {
    static let shared = ClassicHDProbe()

    /// Where a preparation can be held.
    enum Gate: String, Sendable {
        case start, end
    }

    /// One thing a preparation did: its serial, what (requested, held, began, prepared,
    /// cancelled, failed, cancel asked, published, dropped) and when, in seconds since the probe
    /// was made.
    struct Event: Sendable {
        let serial: Int
        let what: String
        let time: Double
    }

    private let lock = NSLock()
    private let origin = CFAbsoluteTimeGetCurrent()
    private var holding: Set<Gate> = []
    private var waiting: [(serial: Int, gate: Gate, resume: CheckedContinuation<Void, Never>)] = []
    private var running = 0
    private var mostRunning = 0
    private var events: [Event] = []
    /// The events of the measurement running (`classic.perf`), nil without one: kept apart from
    /// `events`, so a `classic.hd.clear` during the measurement loses none of them.
    private var measured: [Event]?

    /// Holds the preparations that reach `gate` from now on; nil lets every held one go and
    /// holds none any more.
    func hold(_ gate: Gate?) {
        lock.lock()
        var released: [(serial: Int, gate: Gate, resume: CheckedContinuation<Void, Never>)] = []
        if let gate {
            holding.insert(gate)
        } else {
            holding = []
            released = waiting
            waiting = []
        }
        lock.unlock()
        for held in released { held.resume.resume() }
    }

    /// Lets the oldest held preparation go; its serial, or nil when none is held.
    func releaseNext() -> Int? {
        lock.lock()
        guard !waiting.isEmpty else { lock.unlock(); return nil }
        let first = waiting.removeFirst()
        lock.unlock()
        first.resume.resume()
        return first.serial
    }

    /// A gate: returns at once unless the probe holds there, else when this preparation is
    /// released.
    func gate(serial: Int, at gate: Gate) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if holding.contains(gate) {
                waiting.append((serial: serial, gate: gate, resume: continuation))
                recordLocked(serial, "held at \(gate.rawValue)")
                lock.unlock()
            } else {
                lock.unlock()
                continuation.resume()
            }
        }
    }

    /// A preparation is past the gate.
    func began(_ serial: Int) {
        lock.lock()
        running += 1
        mostRunning = max(mostRunning, running)
        recordLocked(serial, "began")
        lock.unlock()
    }

    /// A preparation that began has returned: "prepared", "cancelled" or "failed".
    func ended(_ serial: Int, _ outcome: String) {
        lock.lock()
        running -= 1
        recordLocked(serial, outcome)
        lock.unlock()
    }

    /// What the main actor decided about a preparation: requested, cancel asked, published,
    /// dropped.
    func note(_ serial: Int, _ what: String) {
        lock.lock()
        recordLocked(serial, what)
        lock.unlock()
    }

    /// The events so far, the most preparations past the start gate at once, those running now
    /// and the serials held.
    func report() -> (events: [Event], mostRunning: Int, running: Int, held: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        return (events, mostRunning, running, waiting.map(\.serial))
    }

    /// A measurement begins: the events from now on are kept for it too. The events kept so far
    /// are returned, to find when a preparation that ends during the measurement began.
    func startMeasuring() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        measured = []
        return events
    }

    /// The measurement ends: its events, none recorded after this call.
    func stopMeasuring() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        let kept = measured ?? []
        measured = nil
        return kept
    }

    /// Forgets the events; the most running starts again from those running now.
    func clear() {
        lock.lock()
        events = []
        mostRunning = running
        lock.unlock()
    }

    private func recordLocked(_ serial: Int, _ what: String) {
        let event = Event(serial: serial, what: what, time: CFAbsoluteTimeGetCurrent() - origin)
        events.append(event)
        measured?.append(event)
    }
}
#endif
