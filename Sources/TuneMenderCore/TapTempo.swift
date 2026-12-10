import Foundation

/// The tempo read from the hand tapping a button: four taps are enough, the last eight intervals
/// are averaged, and a pause of more than two seconds begins again.
public struct TapTempo: Sendable {
    /// Intervals kept in the average: one for each pair of the last nine taps.
    public static let window = 8
    /// Taps needed before a tempo is told: three intervals.
    public static let least = 4
    /// A silence longer than this begins another tempo.
    public static let pause = 2.0

    private var taps: [Double] = []

    public init() {}

    /// How many taps are in the run going.
    public var count: Int { taps.count }

    public mutating func reset() { taps.removeAll() }

    /// Adds a tap at `time` (seconds on a clock that only goes forward), and gives the tempo when
    /// there are enough of them. Too slow a run, or one that jumps, gives nil.
    @discardableResult
    public mutating func tap(at time: Double) -> Double? {
        guard time.isFinite else { return nil }
        if let last = taps.last, time - last > TapTempo.pause || time <= last { taps.removeAll() }
        taps.append(time)
        if taps.count > TapTempo.window + 1 { taps.removeFirst(taps.count - TapTempo.window - 1) }
        guard taps.count >= TapTempo.least else { return nil }
        var total = 0.0
        for index in 1..<taps.count { total += taps[index] - taps[index - 1] }
        let period = total / Double(taps.count - 1)
        guard period > 0 else { return nil }
        let bpm = 60 / period
        return bpm >= 30 && bpm <= 300 ? bpm : nil
    }

    /// The tempo of the taps so far, without adding one.
    public var bpm: Double? {
        guard taps.count >= TapTempo.least else { return nil }
        var total = 0.0
        for index in 1..<taps.count { total += taps[index] - taps[index - 1] }
        let period = total / Double(taps.count - 1)
        guard period > 0 else { return nil }
        let bpm = 60 / period
        return bpm >= 30 && bpm <= 300 ? bpm : nil
    }
}
