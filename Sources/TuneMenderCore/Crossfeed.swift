import Foundation

/// A little of each side brought into the other, as speakers do: the sound of the other side,
/// low-passed at 700 Hz and delayed by 0.3 ms, is added to each side. The whole output is reduced so
/// that a sound in the middle keeps its level: at the deepest bass and at 200 Hz, where the delay
/// turns the added side a little out of phase, it moves by no more than about a quarter of a
/// decibel, and by less between them.
///
/// `process` runs on the audio render thread: it never allocates, locks or waits. The delay line is
/// set aside in `init`, and the state is kept from one call to the next.
public struct Crossfeed: Sendable {
    public enum Strength: String, CaseIterable, Sendable {
        case off, light, strong

        /// The level of the other side let in, in decibels, before the whole output is reduced.
        public var decibels: Double {
            switch self {
            case .off: return -.infinity
            case .light: return -9
            case .strong: return -4.5
            }
        }

        var gain: Float {
            switch self {
            case .off: return 0
            case .light: return 0.354_813_39
            case .strong: return 0.595_662_12
            }
        }
    }

    /// The corner of the low-pass on the sound of the other side.
    public static let corner: Double = 700
    /// The delay of the sound of the other side, in seconds.
    public static let delaySeconds: Double = 0.0003

    public var strength: Strength
    /// The delay in samples, and the length of each half of the delay line.
    private let delay: Int
    private let smoothing: Float
    /// The magnitude of the low-pass at 200 Hz, and the cosine of its phase with the delay.
    private let centreFeed: Float
    private let centrePhase: Float
    private var lowLeft: Float = 0
    private var lowRight: Float = 0
    /// The low-passed left samples, then the low-passed right ones, in one line of `2 * delay`.
    private var line: [Float]
    private var at = 0

    public init(sampleRate: Double, strength: Strength = .off) {
        let rate = sampleRate.isFinite && sampleRate >= 8_000 ? min(sampleRate, 384_000) : 48_000
        self.strength = strength
        delay = max(1, Int((Crossfeed.delaySeconds * rate).rounded()))
        let a = 1 - exp(-2 * Double.pi * Crossfeed.corner / rate)
        smoothing = Float(a)
        // What the middle gains at 200 Hz, phase included: the reduction is measured there too,
        // since below it the delay barely turns the added side and 1 + gain is what it gives.
        let w = 2 * Double.pi * 200 / rate
        let real = 1 - (1 - a) * cos(w)
        let imaginary = (1 - a) * sin(w)
        let magnitude = a / (real * real + imaginary * imaginary).squareRoot()
        let phase = atan2(-imaginary, real) - w * Double(delay)
        centreFeed = Float(magnitude)
        centrePhase = Float(cos(phase))
        line = Array(repeating: 0, count: 2 * delay)
    }

    /// The reduction put on the whole output for the strength set.
    var outputScale: Float {
        let gain = strength.gain
        guard gain > 0 else { return 1 }
        return reduction(gain)
    }

    /// The geometric mean of what the middle gains at the deepest bass, 1 + gain, and at 200 Hz:
    /// neither goes past half of the small difference the other takes.
    private func reduction(_ gain: Float) -> Float {
        let feed = gain * centreFeed
        let centre = (1 + feed * feed + 2 * feed * centrePhase).squareRoot()
        return 1 / ((1 + gain) * centre).squareRoot()
    }

    /// Back to silence: the delay line and the low-pass start over.
    public mutating func reset() {
        var index = 0
        while index < line.count {
            line[index] = 0
            index += 1
        }
        lowLeft = 0
        lowRight = 0
        at = 0
    }

    /// Adds a little of each side into the other, in place. `off` leaves every sample as it is.
    public mutating func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0 else { return }
        let gain = strength.gain
        guard gain > 0 else { return }
        let scale = reduction(gain)
        let smoothing = self.smoothing
        let size = delay
        var lowL = lowLeft, lowR = lowRight, at = self.at
        var index = 0
        line.withUnsafeMutableBufferPointer { buffer in
            while index < count {
                let rawL = left[index], rawR = right[index]
                // A value that is not a number would stay in the low-pass for ever: it comes in as silence.
                let xL = rawL.isFinite ? rawL : 0
                let xR = rawR.isFinite ? rawR : 0
                lowL += smoothing * (xL - lowL)
                lowR += smoothing * (xR - lowR)
                // Letting a decaying state reach the denormals would make it crawl on Intel.
                if abs(lowL) < 1e-20 { lowL = 0 }
                if abs(lowR) < 1e-20 { lowR = 0 }
                // Read before writing: the slot holds the sample of `delay` samples ago.
                let feedLeft = buffer[size + at]
                let feedRight = buffer[at]
                buffer[at] = lowL
                buffer[size + at] = lowR
                at += 1
                if at == size { at = 0 }
                left[index] = (xL + gain * feedLeft) * scale
                right[index] = (xR + gain * feedRight) * scale
                index += 1
            }
        }
        lowLeft = lowL
        lowRight = lowR
        self.at = at
    }
}
