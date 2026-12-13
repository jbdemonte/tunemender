import AppKit
import Foundation

#if DEBUG
/// What is measured of the app while it runs, for the checks run from outside: how long the main thread keeps
/// what is sent to it waiting, and how many pictures each scene view draws.
final class Measure: @unchecked Sendable {
    static let shared = Measure()
    private let lock = NSLock()
    private var delays: [Double] = []
    private var pending = false
    private var frames: [ObjectIdentifier: Int] = [:]
    private var preview: ObjectIdentifier?
    private var gpu: [Double] = []
    private var timer: DispatchSourceTimer?
    private var since = CACurrentMediaTime()
    /// Nothing is kept unless a check is running.
    private var active = false

    /// Every 5 ms something is sent to the main thread; how long it waited there is kept.
    func start() {
        lock.lock()
        guard !active else { lock.unlock(); return }
        active = true
        lock.unlock()
        let made = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "measure", qos: .userInteractive))
        made.schedule(deadline: .now(), repeating: .milliseconds(5))
        made.setEventHandler { [self] in
            lock.lock(); let busy = pending; pending = true; lock.unlock()
            guard !busy else { return }
            let sent = CACurrentMediaTime()
            DispatchQueue.main.async { [self] in
                let waited = (CACurrentMediaTime() - sent) * 1000
                lock.lock(); delays.append(waited); pending = false; lock.unlock()
            }
        }
        made.resume()
        timer = made
    }

    func frame(_ view: AnyObject, preview: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        let id = ObjectIdentifier(view)
        frames[id, default: 0] += 1
        if preview { self.preview = id }
    }

    func previewReport() -> String {
        lock.lock(); defer { lock.unlock() }
        let count = preview.flatMap { frames[$0] } ?? 0
        return String(format: "preview frames/s %.1f", Double(count) / max(0.001, CACurrentMediaTime() - since))
    }

    func drawn(_ seconds: Double) { lock.lock(); if active { gpu.append(seconds * 1000) }; lock.unlock() }

    func reset() { lock.lock(); delays = []; frames = [:]; preview = nil; gpu = []; since = CACurrentMediaTime(); lock.unlock() }

    /// One line of numbers for what ran since the last reset.
    func report(over _: Double = 0) -> String {
        lock.lock(); let waits = delays.sorted(), counts = frames.values.sorted(), times = gpu.sorted(), seconds = max(0.001, CACurrentMediaTime() - since); lock.unlock()
        func at(_ list: [Double], _ part: Double) -> Double { list.isEmpty ? 0 : list[min(list.count - 1, Int(Double(list.count) * part))] }
        let late = { (limit: Double) in waits.filter { $0 > limit }.count }
        return String(format: "main p50 %.1f p99 %.1f max %.1f ms, over16 %d over50 %d over100 %d | frames/s %@ | gpu p50 %.1f p99 %.1f ms",
                      at(waits, 0.5), at(waits, 0.99), waits.last ?? 0, late(16), late(50), late(100),
                      counts.map { String(format: "%.0f", Double($0) / seconds) }.joined(separator: ","), at(times, 0.5), at(times, 0.99))
    }
}
#endif
