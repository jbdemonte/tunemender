import Foundation

/// The loudness of a sound as the broadcast rule measures it (ITU-R BS.1770): each side goes
/// through the two filters of the rule, the power is taken over 400 ms blocks that overlap by
/// three quarters, and the quiet blocks are left out twice: under -70 LUFS, then 10 LU under the
/// mean of what is left. This is what ReplayGain 2 and R128 tags are computed from, so a track
/// measured here and a tagged one end at the same level.
public struct LoudnessMeter {
    private struct Filter {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        @inline(__always)
        mutating func step(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            return y
        }
    }

    private var shelf: [Filter]
    private var highPass: [Filter]
    /// A quarter of a block: four of them in a row make one 400 ms block.
    private let quarter: Int
    private var sum = 0.0
    private var filled = 0
    private var quarters: [Double] = []
    public private(set) var peak: Float = 0

    public init?(sampleRate: Double) {
        guard sampleRate.isFinite, sampleRate >= 8_000 else { return nil }
        // The shelf that lifts what the ear hears best, then the high-pass that leaves the deep bass out.
        var first = Filter()
        do {
            let k = tan(Double.pi * 1681.974450955533 / sampleRate)
            let q = 0.7071752369554196
            let vh = pow(10, 3.999843853973347 / 20)
            let vb = pow(vh, 0.4996667741545416)
            let a0 = 1 + k / q + k * k
            first.b0 = (vh + vb * k / q + k * k) / a0
            first.b1 = 2 * (k * k - vh) / a0
            first.b2 = (vh - vb * k / q + k * k) / a0
            first.a1 = 2 * (k * k - 1) / a0
            first.a2 = (1 - k / q + k * k) / a0
        }
        var second = Filter()
        do {
            let k = tan(Double.pi * 38.13547087602444 / sampleRate)
            let q = 0.5003270373238773
            let a0 = 1 + k / q + k * k
            second.b0 = 1
            second.b1 = -2
            second.b2 = 1
            second.a1 = 2 * (k * k - 1) / a0
            second.a2 = (1 - k / q + k * k) / a0
        }
        shelf = [first, first]
        highPass = [second, second]
        quarter = max(1, Int((sampleRate * 0.1).rounded()))
    }

    /// Takes `count` frames in. `right` may be the same samples as `left` for a mono sound.
    public mutating func add(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        let mono = left == right
        var shelfL = shelf[0], shelfR = shelf[1], highL = highPass[0], highR = highPass[1]
        var sum = self.sum, filled = self.filled, peak = self.peak
        for index in 0..<count {
            let first = left[index].isFinite ? left[index] : 0
            let l = highL.step(shelfL.step(Double(first)))
            peak = max(peak, abs(first))
            if mono {
                // One side heard on both: the rule adds the power of the two.
                sum += 2 * l * l
            } else {
                let second = right[index].isFinite ? right[index] : 0
                let r = highR.step(shelfR.step(Double(second)))
                peak = max(peak, abs(second))
                sum += l * l + r * r
            }
            filled += 1
            if filled == quarter {
                quarters.append(sum / Double(quarter))
                sum = 0
                filled = 0
            }
        }
        shelf[0] = shelfL; shelf[1] = shelfR; highPass[0] = highL; highPass[1] = highR
        self.sum = sum; self.filled = filled; self.peak = peak
    }

    /// The loudness of all that came in, in LUFS; nil for silence or less than one block.
    /// Keep the gate common to all tracks, even when their sample rates differ.
    mutating func appendMeasurement(_ track: Self) {
        quarters.append(contentsOf: track.quarters)
        if track.filled > 0 { quarters.append(track.sum / Double(track.filled)) }
        peak = max(peak, track.peak)
    }

    public var loudness: Double? {
        guard quarters.count >= 4 else { return nil }
        var blocks: [Double] = []
        blocks.reserveCapacity(quarters.count - 3)
        for index in 0...(quarters.count - 4) {
            blocks.append((quarters[index] + quarters[index + 1] + quarters[index + 2] + quarters[index + 3]) / 4)
        }
        // -70 LUFS, as a power.
        let floor = pow(10, (-70 + 0.691) / 10)
        let audible = blocks.filter { $0.isFinite && $0 > floor }
        guard !audible.isEmpty else { return nil }
        let mean = audible.reduce(0, +) / Double(audible.count)
        let kept = audible.filter { $0 > mean * 0.1 }
        guard !kept.isEmpty else { return nil }
        let power = kept.reduce(0, +) / Double(kept.count)
        guard power > 0 else { return nil }
        return -0.691 + 10 * log10(power)
    }

    /// How much to turn the sound up or down to reach the level the booth aims at, within ±12 dB.
    public var balancing: Double? {
        loudness.map { min(12, max(-12, TrackGain.targetLevel - $0)) }
    }
}
