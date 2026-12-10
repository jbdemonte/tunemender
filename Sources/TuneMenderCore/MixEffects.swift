import Foundation

// MARK: - Public face

public enum EffectKind: String, CaseIterable, Codable, Sendable {
    case echo, reverb, flanger, phaser, filter, crusher, roll, gate
    case pingPong, freeze, transform
}

/// One effect, working in place on a stereo signal.
///
/// `process` runs on the audio render thread: it never allocates, locks or waits. Every buffer is set aside in `init`.
/// `reset` touches the same memory, so call it from the render thread too, or while nothing renders.
public protocol MixEffect: AnyObject {
    /// - wet: 0...1, how much of the effect is heard (0 leaves the signal as it is, bit for bit or within 1e-6).
    /// - period: seconds of one beat of the music (0.25...2; 0.5 when unknown).
    /// - beats: the length of the effect in beats (0.125, 0.25, 0.5, 1, 2, 4...).
    /// - feeding: false once the effect is turned off: nothing new goes in, what was in rings out
    ///   (the tail of an echo or of a reverb dies by itself); the dry signal then passes untouched and only the tail is added.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool)
    /// True while something still rings after `feeding` went false (so that the caller can stop calling).
    /// Always true while `feeding` is true; false for an effect that was never fed or was just reset.
    var ringing: Bool { get }
    /// Back to silence: tails, loops and sweeps start over, as if the effect had just been made.
    func reset()
}

public enum MixEffects {
    /// A new effect of this kind, with all its memory set aside now so that `process` never allocates.
    public static func make(_ kind: EffectKind, sampleRate: Double) -> MixEffect {
        // A broken rate would size the buffers wrongly; fall back to CD quality.
        let rate = sampleRate.isFinite && sampleRate >= 8_000 ? min(sampleRate, 384_000) : 44_100
        switch kind {
        case .echo: return Echo(rate: rate)
        case .reverb: return Reverb(rate: rate)
        case .flanger: return Flanger(rate: rate)
        case .phaser: return Phaser(rate: rate)
        case .filter: return AutoFilter(rate: rate)
        case .crusher: return Crusher(rate: rate)
        case .roll: return Roll(rate: rate)
        case .gate: return Gate(rate: rate)
        case .pingPong: return PingPong(rate: rate)
        case .freeze: return Freeze(rate: rate)
        case .transform: return Transform(rate: rate)
        }
    }
}

// MARK: - Shared pieces
//
// Every loop that runs on the render thread counts by hand with `while`: in a debug build, a `for` over a range
// allocates on each turn, and the render thread must never allocate.

/// Below this a tail is no longer heard (-80 dB), so the effect stops ringing.
private let audible: Float = 1e-4

/// The knobs as the caller sent them, made safe: a NaN or a wild value must never reach a feedback path.
private struct Knobs {
    let wet: Float
    let period: Double
    let beats: Double

    init(wet: Float, period: Double, beats: Double) {
        self.wet = wet.isFinite ? min(max(wet, 0), 1) : 0
        self.period = period.isFinite ? min(max(period, 0.25), 2) : 0.5
        self.beats = beats.isFinite && beats > 0 ? min(max(beats, 1.0 / 32), 32) : 1
    }

    /// Seconds of the musical length the effect follows.
    var length: Double { period * beats }
}

/// The wet level and the feed move to a new value in 10 ms: quick enough to feel instant, slow enough not to click.
private func glideStep(_ rate: Double) -> Float { Float(1 / (0.01 * rate)) }

/// One step of a straight walk towards `target`; it lands on the target exactly, so that wet 0 really is 0.
@inline(__always) private func glide(_ value: Float, to target: Float, by step: Float) -> Float {
    if value < target { return min(target, value + step) }
    if value > target { return max(target, value - step) }
    return value
}

/// Values this small are silence; letting a decaying feedback reach denormals would make it crawl on Intel.
@inline(__always) private func flushed(_ x: Float) -> Float { abs(x) < 1e-20 ? 0 : x }

/// A NaN or an infinity coming in would stay in a feedback loop forever: it goes in as silence.
@inline(__always) private func finite(_ x: Float) -> Float { x.isFinite ? x : 0 }

/// Feedback and resonance can pile up on a loud steady tone. Up to +3.5 dB the wet signal is untouched;
/// above, it bends softly towards 3 instead of growing without end.
@inline(__always) private func tamed(_ x: Float) -> Float {
    let size = abs(x)
    if size <= 1.5 { return x }
    let bent = 1.5 + 1.5 * tanh((size - 1.5) / 1.5)
    return x < 0 ? -bent : bent
}

/// Coefficient of a one-pole smoother whose corner is at `hertz`.
private func onePole(_ hertz: Double, _ rate: Double) -> Float { Float(1 - exp(-2 * Double.pi * hertz / rate)) }

private func zeroed(_ count: Int) -> UnsafeMutablePointer<Float> {
    let memory = UnsafeMutablePointer<Float>.allocate(capacity: count)
    memory.initialize(repeating: 0, count: count)
    return memory
}

/// What a delay line held `delay` samples before `at`, the slot written next, between two samples when the delay is fractional.
@inline(__always) private func interpolated(_ line: UnsafeMutablePointer<Float>, _ size: Int, _ at: Int, _ delay: Double) -> Float {
    let place = Double(at) - delay
    let whole = place.rounded(.down)
    var first = Int(whole)
    if first < 0 { first += size }
    let second = first + 1 == size ? 0 : first + 1
    let fraction = Float(place - whole)
    return line[first] + (line[second] - line[first]) * fraction
}

/// The coefficient of a first-order allpass that turns the phase a quarter at `hertz`.
@inline(__always) private func allpassCoefficient(_ hertz: Double, _ rate: Double) -> Float {
    let t = Float(tan(Double.pi * hertz / rate))
    return (t - 1) / (t + 1)
}

// MARK: - Echo

/// A stereo delay of one musical length; each repeat comes back a little softer and darker.
private final class Echo: MixEffect {
    private static let feedback: Float = 0.55
    private let rate: Double
    private let size: Int
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    private let step: Float
    private let darken: Float
    /// Samples a crossfade takes to a new read head, when the length changes a lot: a jump would click.
    private let crossing: Int
    /// A small change, such as a tempo drifting with the pitch fader, slides the read head instead, by at most
    /// `slide` samples per sample (a bend of 3 %): crossfading heads that close together would sound like a phaser.
    private let slideRange: Double
    private static let slide = 1.0 / 32

    private var at = 0
    /// Read distance in samples; between two samples only while it slides.
    private var delay = 1.0
    private var nextDelay = 1
    private var crossed = 0
    private var shadeLeft: Float = 0, shadeRight: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    /// Samples since something audible went into the lines.
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        size = Int(4 * rate) + 2
        left = zeroed(size)
        right = zeroed(size)
        step = glideStep(rate)
        darken = onePole(6_000, rate)
        crossing = max(1, Int(0.05 * rate))
        slideRange = 0.003 * rate
        quiet = size
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    var ringing: Bool { feeding || feedNow > 0 || quiet <= max(Int(delay.rounded(.up)), nextDelay) }

    func reset() {
        left.update(repeating: 0, count: size)
        right.update(repeating: 0, count: size)
        at = 0
        delay = 1
        nextDelay = 1
        crossed = 0
        shadeLeft = 0
        shadeRight = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = size
    }

    /// While the echo is on it repeats with the usual feedback; once off, a long delay repeats less,
    /// so that whatever is left is gone within about ten seconds.
    private static func tailFeedback(seconds: Double) -> Float {
        let repeats = max(1, Int(10 / seconds) - 1)
        return min(feedback, Float(pow(4e-5, 1 / Double(repeats))))
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        let size = self.size, step = self.step, darken = self.darken, crossing = self.crossing, slideRange = self.slideRange
        let lineL = left, lineR = right
        let target = min(size - 1, max(1, Int((knobs.length * rate).rounded())))
        let feedTarget: Float = feeding ? 1 : 0
        let tail = Echo.tailFeedback(seconds: Double(target) / rate)
        var at = self.at, delay = self.delay, nextDelay = self.nextDelay, crossed = self.crossed
        var shadeL = shadeLeft, shadeR = shadeRight, wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            if crossed == 0 && delay != Double(target) {
                let gap = Double(target) - delay
                if quiet > max(Int(delay.rounded(.up)), target) {
                    // Neither head can reach anything audible: move at once, there is nothing to click.
                    delay = Double(target)
                } else if abs(gap) <= slideRange {
                    delay += min(Echo.slide, max(-Echo.slide, gap))
                } else {
                    nextDelay = target
                    crossed = 1
                }
            }
            var heardL = interpolated(lineL, size, at, delay), heardR = interpolated(lineR, size, at, delay)
            if crossed > 0 {
                var to = at - nextDelay
                if to < 0 { to += size }
                let t = Float(crossed) / Float(crossing + 1)
                heardL += (lineL[to] - heardL) * t
                heardR += (lineR[to] - heardR) * t
                crossed += 1
                if crossed > crossing {
                    delay = Double(nextDelay)
                    crossed = 0
                }
            }
            shadeL = flushed(shadeL + darken * (heardL - shadeL))
            shadeR = flushed(shadeR + darken * (heardR - shadeR))
            let feedback = tail + (Echo.feedback - tail) * feedNow
            let inL = flushed(finite(l[i]) * feedNow + feedback * shadeL)
            let inR = flushed(finite(r[i]) * feedNow + feedback * shadeR)
            lineL[at] = inL
            lineR[at] = inR
            if abs(inL) > audible || abs(inR) > audible { quiet = 0 } else if quiet < size { quiet += 1 }
            l[i] += wetNow * tamed(heardL)
            r[i] += wetNow * tamed(heardR)
            at += 1
            if at == size { at = 0 }
            i += 1
        }
        self.at = at
        self.delay = delay
        self.nextDelay = nextDelay
        self.crossed = crossed
        shadeLeft = shadeL
        shadeRight = shadeR
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Ping-pong delay

/// An echo of one musical length whose repeats come back on the other side each time: left, right, left.
/// The input goes into the left line; what that line gives back is played on the right and returns to the
/// left, so every repeat has crossed the stereo field once more.
private final class PingPong: MixEffect {
    private static let feedback: Float = 0.55
    /// The longest delay: two seconds. The lines hold four times that, so that the ring counter below can
    /// always pass a whole round trip.
    private static let longest = 2.0
    private let rate: Double
    private let size: Int
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    private let step: Float
    private let darken: Float

    private var at = 0
    /// Read distance in samples; whole while it slides to a new length.
    private var delay = 1.0
    private var shade: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    /// Samples since something audible went into a line.
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        size = Int(4 * PingPong.longest * rate) + 2
        left = zeroed(size)
        right = zeroed(size)
        step = glideStep(rate)
        darken = onePole(6_000, rate)
        quiet = size
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    var ringing: Bool {
        feeding || feedNow > 0 || quiet <= max(1, Int(delay.rounded(.up))) * 2
    }

    func reset() {
        left.update(repeating: 0, count: size)
        right.update(repeating: 0, count: size)
        at = 0
        delay = 1
        shade = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = size
    }

    /// A round trip is two delays: the feedback is set so that whatever is left is gone within about ten seconds.
    private static func tailFeedback(seconds: Double) -> Float {
        let repeats = max(1, Int(10 / (2 * seconds)) - 1)
        return min(feedback, Float(pow(4e-5, 1 / Double(repeats))))
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        let size = self.size, step = self.step, darken = self.darken
        let lineL = left, lineR = right
        let most = Int(PingPong.longest * rate)
        let target = min(most, max(1, Int((knobs.length * rate).rounded())))
        let tail = PingPong.tailFeedback(seconds: Double(target) / rate)
        let feedTarget: Float = feeding ? 1 : 0
        var at = self.at, delay = self.delay, shade = self.shade
        var wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            if delay != Double(target) {
                // Nothing audible can be reached by either head: move at once. Otherwise slide, one sample per
                // sample, which bends the repeats for a moment rather than clicking.
                if quiet > max(Int(delay.rounded(.up)), target) {
                    delay = Double(target)
                } else if delay < Double(target) {
                    delay += 1
                } else {
                    delay -= 1
                }
            }
            let heardL = interpolated(lineL, size, at, delay), heardR = interpolated(lineR, size, at, delay)
            shade = flushed(shade + darken * (heardR - shade))
            let feedback = tail + (PingPong.feedback - tail) * feedNow
            let inL = flushed(finite(l[i]) * feedNow + feedback * shade)
            let inR = flushed(heardL)
            lineL[at] = inL
            lineR[at] = inR
            if abs(inL) > audible || abs(inR) > audible { quiet = 0 } else if quiet < size { quiet += 1 }
            l[i] += wetNow * tamed(heardL)
            r[i] += wetNow * tamed(heardR)
            at += 1
            if at == size { at = 0 }
            i += 1
        }
        self.at = at
        self.delay = delay
        self.shade = shade
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Reverb

/// A hall after Freeverb: eight damped combs and four allpasses per side, the right side a little longer for width.
/// Each comb's feedback is set from the decay time, so that they all die together.
private final class Reverb: MixEffect {
    private static let combTuning = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpassTuning = [556, 441, 341, 225]
    private static let spread = 23
    private static let damp: Float = 0.3
    private static let diffusion: Float = 0.5
    /// Sets the reverb, alone, at about half the level of what goes in.
    private static let inputGain = 0.2

    private let rate: Double
    private let memory: UnsafeMutablePointer<Float>
    private let total: Int
    /// Lines 0..<8 are the left combs, 8..<16 the right ones, 16..<20 the left allpasses, 20..<24 the right ones.
    private let starts: UnsafeMutablePointer<Int>, lengths: UnsafeMutablePointer<Int>, positions: UnsafeMutablePointer<Int>
    private let damped: UnsafeMutablePointer<Float>
    private let feedbacks: UnsafeMutablePointer<Float>
    private let hold: Int
    private let step: Float
    /// Bass in a reverb only muddies the mix, and near 0 Hz the combs would pile up: it is cut on the way in.
    private let rumble: Float

    private var bass: Float = 0
    private var decay = 0.0
    private var gain: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        let scale = rate / 44_100
        var lengths = [Int]()
        for side in 0..<2 {
            for tuning in Reverb.combTuning {
                lengths.append(max(1, Int((Double(tuning + side * Reverb.spread) * scale).rounded())))
            }
        }
        for side in 0..<2 {
            for tuning in Reverb.allpassTuning {
                lengths.append(max(1, Int((Double(tuning + side * Reverb.spread) * scale).rounded())))
            }
        }
        total = lengths.reduce(0, +)
        memory = zeroed(total)
        starts = .allocate(capacity: 24)
        self.lengths = .allocate(capacity: 24)
        positions = .allocate(capacity: 24)
        var start = 0
        for (index, length) in lengths.enumerated() {
            starts[index] = start
            self.lengths[index] = length
            positions[index] = 0
            start += length
        }
        damped = zeroed(16)
        feedbacks = zeroed(16)
        hold = (lengths[0..<16].max() ?? 0) + lengths[16..<20].reduce(0, +) + lengths[20..<24].reduce(0, +) + 1
        step = glideStep(rate)
        rumble = onePole(150, rate)
        quiet = hold
    }

    deinit {
        memory.deallocate()
        starts.deallocate()
        lengths.deallocate()
        positions.deallocate()
        damped.deallocate()
        feedbacks.deallocate()
    }

    var ringing: Bool { feeding || feedNow > 0 || quiet < hold }

    func reset() {
        memory.update(repeating: 0, count: total)
        positions.update(repeating: 0, count: 24)
        damped.update(repeating: 0, count: 16)
        bass = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = hold
    }

    /// `beats` sets the size of the room: a quarter of a beat is a small room, four beats a long hall.
    private func tune(seconds: Double) {
        guard seconds != decay else { return }
        decay = seconds
        var power = 0.0
        var k = 0
        while k < 16 {
            let g = pow(10, -3 * Double(lengths[k]) / (rate * seconds))
            feedbacks[k] = Float(g)
            power += g * g / 16
            k += 1
        }
        // The combs ring louder as their feedback grows; this takes that growth back, so that a long hall
        // comes out about as loud as a small room and only lasts longer.
        gain = Float(Reverb.inputGain * pow(1 - power, 0.25))
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        tune(seconds: min(6, max(0.3, knobs.length * 2.5)))
        let memory = self.memory, starts = self.starts, lengths = self.lengths, positions = self.positions
        let damped = self.damped, feedbacks = self.feedbacks
        let step = self.step, rumble = self.rumble, gain = self.gain, hold = self.hold
        let damp = Reverb.damp, keep = 1 - Reverb.damp, diffusion = Reverb.diffusion
        let feedTarget: Float = feeding ? 1 : 0
        var bass = self.bass, wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            var x = (finite(l[i]) + finite(r[i])) * 0.5 * feedNow
            bass = flushed(bass + rumble * (x - bass))
            x = (x - bass) * gain
            var sumL: Float = 0, sumR: Float = 0, level: Float = 0
            var k = 0
            while k < 16 {
                let line = memory + starts[k]
                let p = positions[k]
                let y = line[p]
                let shaded = flushed(y * keep + damped[k] * damp)
                damped[k] = shaded
                line[p] = x + shaded * feedbacks[k]
                positions[k] = p + 1 == lengths[k] ? 0 : p + 1
                if k < 8 { sumL += y } else { sumR += y }
                level += abs(y)
                k += 1
            }
            while k < 24 {
                let line = memory + starts[k]
                let p = positions[k]
                let delayed = line[p]
                let into = flushed((k < 20 ? sumL : sumR) + diffusion * delayed)
                line[p] = into
                positions[k] = p + 1 == lengths[k] ? 0 : p + 1
                let out = delayed - diffusion * into
                if k < 20 { sumL = out } else { sumR = out }
                k += 1
            }
            if level > audible { quiet = 0 } else if quiet < hold { quiet += 1 }
            let dry = 1 - 0.3 * wetNow * feedNow
            l[i] = l[i] * dry + wetNow * tamed(sumL)
            r[i] = r[i] * dry + wetNow * tamed(sumR)
            i += 1
        }
        self.bass = bass
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Reverb freeze

/// A reverb that holds its tail: while the effect is on, the combs feed back almost without loss, so that
/// what went in keeps turning; turned off, they lose their sound in a second or two.
private final class Freeze: MixEffect {
    private static let combTuning = [1116, 1277, 1422, 1557]
    private static let allpassTuning = [556, 441]
    private static let spread = 23
    private static let damp: Float = 0.3
    private static let diffusion: Float = 0.5
    /// Small on purpose: a frozen comb has a gain of nearly one, so a little input goes a long way.
    private static let inputGain: Float = 0.12
    /// The two decay times the combs move between: held, and let go.
    private static let heldSeconds = 120.0
    private static let releasedSeconds = 1.5

    private let rate: Double
    private let memory: UnsafeMutablePointer<Float>
    private let total: Int
    /// Lines 0..<4 are the left combs, 4..<8 the right ones, 8..<10 the left allpasses, 10..<12 the right ones.
    private let starts: UnsafeMutablePointer<Int>, lengths: UnsafeMutablePointer<Int>, positions: UnsafeMutablePointer<Int>
    private let damped: UnsafeMutablePointer<Float>
    private let held: UnsafeMutablePointer<Float>
    private let released: UnsafeMutablePointer<Float>
    private let hold: Int
    private let step: Float
    /// Bass in a reverb only muddies the mix, and near 0 Hz the combs would pile up: it is cut on the way in.
    private let rumble: Float

    private var bass: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        let scale = rate / 44_100
        var lengths = [Int]()
        for side in 0..<2 {
            for tuning in Freeze.combTuning {
                lengths.append(max(1, Int((Double(tuning + side * Freeze.spread) * scale).rounded())))
            }
        }
        for side in 0..<2 {
            for tuning in Freeze.allpassTuning {
                lengths.append(max(1, Int((Double(tuning + side * Freeze.spread) * scale).rounded())))
            }
        }
        total = lengths.reduce(0, +)
        memory = zeroed(total)
        starts = .allocate(capacity: 12)
        self.lengths = .allocate(capacity: 12)
        positions = .allocate(capacity: 12)
        var start = 0
        for (index, length) in lengths.enumerated() {
            starts[index] = start
            self.lengths[index] = length
            positions[index] = 0
            start += length
        }
        damped = zeroed(8)
        held = zeroed(8)
        released = zeroed(8)
        var k = 0
        while k < 8 {
            held[k] = Float(pow(10, -3 * Double(lengths[k]) / (rate * Freeze.heldSeconds)))
            released[k] = Float(pow(10, -3 * Double(lengths[k]) / (rate * Freeze.releasedSeconds)))
            k += 1
        }
        hold = Int(4 * rate)
        step = glideStep(rate)
        rumble = onePole(150, rate)
        quiet = hold
    }

    deinit {
        memory.deallocate()
        starts.deallocate()
        lengths.deallocate()
        positions.deallocate()
        damped.deallocate()
        held.deallocate()
        released.deallocate()
    }

    var ringing: Bool { feeding || feedNow > 0 || quiet < hold }

    func reset() {
        memory.update(repeating: 0, count: total)
        positions.update(repeating: 0, count: 12)
        damped.update(repeating: 0, count: 8)
        bass = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = hold
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        let memory = self.memory, starts = self.starts, lengths = self.lengths, positions = self.positions
        let damped = self.damped, held = self.held, released = self.released
        let step = self.step, rumble = self.rumble, hold = self.hold
        let damp = Freeze.damp, keep = 1 - Freeze.damp, diffusion = Freeze.diffusion, inputGain = Freeze.inputGain
        let feedTarget: Float = feeding ? 1 : 0
        var bass = self.bass, wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            var x = (finite(l[i]) + finite(r[i])) * 0.5 * feedNow
            bass = flushed(bass + rumble * (x - bass))
            x = (x - bass) * inputGain
            var sumL: Float = 0, sumR: Float = 0, level: Float = 0
            var k = 0
            while k < 8 {
                let line = memory + starts[k]
                let p = positions[k]
                let y = line[p]
                let shaded = flushed(y * keep + damped[k] * damp)
                damped[k] = shaded
                let feedback = released[k] + (held[k] - released[k]) * feedNow
                line[p] = x + shaded * feedback
                positions[k] = p + 1 == lengths[k] ? 0 : p + 1
                if k < 4 { sumL += y } else { sumR += y }
                level += abs(y)
                k += 1
            }
            while k < 12 {
                let line = memory + starts[k]
                let p = positions[k]
                let delayed = line[p]
                let into = flushed((k < 10 ? sumL : sumR) + diffusion * delayed)
                line[p] = into
                positions[k] = p + 1 == lengths[k] ? 0 : p + 1
                let out = delayed - diffusion * into
                if k < 10 { sumL = out } else { sumR = out }
                k += 1
            }
            if level > audible { quiet = 0 } else if quiet < hold { quiet += 1 }
            let dry = 1 - 0.3 * wetNow * feedNow
            l[i] = l[i] * dry + wetNow * tamed(sumL)
            r[i] = r[i] * dry + wetNow * tamed(sumR)
            i += 1
        }
        self.bass = bass
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Flanger

/// A short delay swept slowly with the music, fed back on itself: the jet-plane whoosh.
private final class Flanger: MixEffect {
    private static let feedback: Float = 0.5
    private let rate: Double
    private let size: Int
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    private let shortest: Double, octaves: Double
    private let step: Float
    /// Only what is above the bass goes back round: fed-back bass would swell by 6 dB.
    private let thin: Float

    private var at = 0
    private var phase = 0.0
    private var bassL: Float = 0, bassR: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        size = Int(0.008 * rate) + 4
        left = zeroed(size)
        right = zeroed(size)
        shortest = 0.0005 * rate
        octaves = log2(0.006 / 0.0005)
        step = glideStep(rate)
        thin = onePole(150, rate)
        quiet = size
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    var ringing: Bool { feeding || feedNow > 0 || quiet < size }

    func reset() {
        left.update(repeating: 0, count: size)
        right.update(repeating: 0, count: size)
        at = 0
        phase = 0
        bassL = 0
        bassR = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = size
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // Turned on from silence, the sweep starts from the top each time.
        if wetNow * feedNow == 0 && knobs.wet > 0 && feeding { phase = 0 }
        let increment = 1 / (knobs.length * 4 * rate)
        let size = self.size, step = self.step, thin = self.thin, shortest = self.shortest, octaves = self.octaves
        let lineL = left, lineR = right, feedback = Flanger.feedback
        let feedTarget: Float = feeding ? 1 : 0
        var at = self.at, phase = self.phase, bassL = self.bassL, bassR = self.bassR
        var wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet

        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            phase += increment
            if phase >= 1 { phase -= 1 }
            // The right side runs a quarter turn later, so that the sweep moves across the stereo field.
            var phaseR = phase + 0.25
            if phaseR >= 1 { phaseR -= 1 }
            // Swept evenly in octaves, the notches move at an even musical pace.
            let delayL = shortest * exp2((0.5 - 0.5 * cos(2 * Double.pi * phase)) * octaves)
            let delayR = shortest * exp2((0.5 - 0.5 * cos(2 * Double.pi * phaseR)) * octaves)
            let heardL = interpolated(lineL, size, at, delayL), heardR = interpolated(lineR, size, at, delayR)
            let backL = heardL - bassL, backR = heardR - bassR
            bassL = flushed(bassL + thin * backL)
            bassR = flushed(bassR + thin * backR)
            let inL = flushed(finite(l[i]) * feedNow + feedback * backL)
            let inR = flushed(finite(r[i]) * feedNow + feedback * backR)
            lineL[at] = inL
            lineR[at] = inR
            if abs(heardL) > audible || abs(heardR) > audible { quiet = 0 } else if quiet < size { quiet += 1 }
            let mix = wetNow * feedNow
            l[i] = l[i] * (1 - mix) + wetNow * tamed(0.5 * inL + 0.5 * heardL)
            r[i] = r[i] * (1 - mix) + wetNow * tamed(0.5 * inR + 0.5 * heardR)
            at += 1
            if at == size { at = 0 }
            i += 1
        }
        self.at = at
        self.phase = phase
        self.bassL = bassL
        self.bassR = bassR
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Phaser

/// Six allpass stages swept together, mixed back with the dry sound: notches that glide up and down.
private final class Phaser: MixEffect {
    private static let feedback: Float = 0.6
    private static let stageCount = 6
    private let rate: Double
    /// Six stage memories for the left side, then six for the right.
    private let stages: UnsafeMutablePointer<Float>
    private let lowest: Double, octaves: Double
    private let step: Float
    /// Only what is above the bass goes back round, or the bass would swell.
    private let thin: Float
    private let hold: Int

    private var phase = 0.0
    private var lastL: Float = 0, lastR: Float = 0
    private var bassL: Float = 0, bassR: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        stages = zeroed(2 * Phaser.stageCount)
        lowest = 300
        octaves = log2(min(3_500, 0.4 * rate) / 300)
        step = glideStep(rate)
        thin = onePole(150, rate)
        hold = Int(0.05 * rate)
        quiet = hold
    }

    deinit { stages.deallocate() }

    var ringing: Bool { feeding || feedNow > 0 || quiet < hold }

    func reset() {
        stages.update(repeating: 0, count: 2 * Phaser.stageCount)
        phase = 0
        lastL = 0
        lastR = 0
        bassL = 0
        bassR = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = hold
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // Turned on from silence, the sweep starts from its lowest each time.
        if wetNow * feedNow == 0 && knobs.wet > 0 && feeding { phase = 0 }
        let increment = 1 / (knobs.length * 4 * rate)
        let stages = self.stages, step = self.step, thin = self.thin, hold = self.hold
        let lowest = self.lowest, octaves = self.octaves, rate = self.rate, feedback = Phaser.feedback
        let feedTarget: Float = feeding ? 1 : 0
        var phase = self.phase, lastL = self.lastL, lastR = self.lastR, bassL = self.bassL, bassR = self.bassR
        var wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet

        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            phase += increment
            if phase >= 1 { phase -= 1 }
            var phaseR = phase + 0.25
            if phaseR >= 1 { phaseR -= 1 }
            // Swept evenly in octaves; each stage turns a quarter at the swept frequency.
            let hertzL = lowest * exp2((0.5 - 0.5 * cos(2 * Double.pi * phase)) * octaves)
            let hertzR = lowest * exp2((0.5 - 0.5 * cos(2 * Double.pi * phaseR)) * octaves)
            let aL = allpassCoefficient(hertzL, rate), aR = allpassCoefficient(hertzR, rate)
            let dryL = finite(l[i]) * feedNow, dryR = finite(r[i]) * feedNow
            let backL = lastL - bassL, backR = lastR - bassR
            bassL = flushed(bassL + thin * backL)
            bassR = flushed(bassR + thin * backR)
            var vL = dryL + feedback * backL, vR = dryR + feedback * backR
            var k = 0
            while k < Phaser.stageCount {
                let yL = aL * vL + stages[k]
                stages[k] = flushed(vL - aL * yL)
                vL = yL
                let yR = aR * vR + stages[k + Phaser.stageCount]
                stages[k + Phaser.stageCount] = flushed(vR - aR * yR)
                vR = yR
                k += 1
            }
            lastL = vL
            lastR = vR
            if abs(vL) > audible || abs(vR) > audible { quiet = 0 } else if quiet < hold { quiet += 1 }
            let mix = wetNow * feedNow
            l[i] = l[i] * (1 - mix) + wetNow * tamed(0.5 * (dryL + vL))
            r[i] = r[i] * (1 - mix) + wetNow * tamed(0.5 * (dryR + vR))
            i += 1
        }
        self.phase = phase
        self.lastL = lastL
        self.lastR = lastR
        self.bassL = bassL
        self.bassR = bassR
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Auto filter

/// A resonant low-pass whose cutoff sweeps from 12 kHz down to 200 Hz and back, in time with the music.
private final class AutoFilter: MixEffect {
    /// 1 / Q, with Q = 3.
    private static let damping: Float = 1.0 / 3
    private let rate: Double
    private let lowest: Double, octaves: Double
    private let step: Float
    private let hold: Int

    private var phase = 0.0
    private var bandL: Float = 0, lowL: Float = 0, bandR: Float = 0, lowR: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false
    private var quiet: Int

    init(rate: Double) {
        self.rate = rate
        lowest = 200
        octaves = log2(min(12_000, 0.45 * rate) / 200)
        step = glideStep(rate)
        hold = Int(0.05 * rate)
        quiet = hold
    }

    var ringing: Bool { feeding || feedNow > 0 || quiet < hold }

    func reset() {
        phase = 0
        bandL = 0
        lowL = 0
        bandR = 0
        lowR = 0
        wetNow = 0
        feedNow = 0
        feeding = false
        quiet = hold
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // Turned on from silence, the sweep starts wide open, so that the sound does not drop at once.
        if wetNow * feedNow == 0 && knobs.wet > 0 && feeding { phase = 0 }
        let increment = 1 / (knobs.length * 4 * rate)
        let step = self.step, hold = self.hold, lowest = self.lowest, octaves = self.octaves, rate = self.rate
        let k = AutoFilter.damping
        let feedTarget: Float = feeding ? 1 : 0
        var phase = self.phase, bandL = self.bandL, lowL = self.lowL, bandR = self.bandR, lowR = self.lowR
        var wetNow = self.wetNow, feedNow = self.feedNow, quiet = self.quiet
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            phase += increment
            if phase >= 1 { phase -= 1 }
            // The cutoff moves evenly in octaves, as the ear hears it.
            let hertz = lowest * exp2((0.5 + 0.5 * cos(2 * Double.pi * phase)) * octaves)
            // A state-variable filter in its trapezoidal form stays stable however fast the cutoff moves.
            let g = Float(tan(Double.pi * hertz / rate))
            let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2

            let inL = finite(l[i]) * feedNow
            let v3L = inL - lowL
            let v1L = a1 * bandL + a2 * v3L
            let v2L = lowL + a2 * bandL + a3 * v3L
            bandL = flushed(2 * v1L - bandL)
            lowL = flushed(2 * v2L - lowL)

            let inR = finite(r[i]) * feedNow
            let v3R = inR - lowR
            let v1R = a1 * bandR + a2 * v3R
            let v2R = lowR + a2 * bandR + a3 * v3R
            bandR = flushed(2 * v1R - bandR)
            lowR = flushed(2 * v2R - lowR)

            if abs(v2L) > audible || abs(v2R) > audible { quiet = 0 } else if quiet < hold { quiet += 1 }
            let mix = wetNow * feedNow
            l[i] = l[i] * (1 - mix) + wetNow * tamed(v2L)
            r[i] = r[i] * (1 - mix) + wetNow * tamed(v2R)
            i += 1
        }
        self.phase = phase
        self.bandL = bandL
        self.lowL = lowL
        self.bandR = bandR
        self.lowR = lowR
        self.wetNow = wetNow
        self.feedNow = feedNow
        self.quiet = quiet
    }
}

// MARK: - Crusher

/// Fewer samples and fewer bits: the shorter the length in beats, the harsher the grit.
private final class Crusher: MixEffect {
    private let rate: Double
    private let step: Float

    private var countdown = 0
    private var heldL: Float = 0, heldR: Float = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false

    init(rate: Double) {
        self.rate = rate
        step = glideStep(rate)
    }

    var ringing: Bool { feeding || feedNow > 0 }

    func reset() {
        countdown = 0
        heldL = 0
        heldR = 0
        wetNow = 0
        feedNow = 0
        feeding = false
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // 1/8 of a beat is the harshest (a sample held 24 times, 5 bits), 4 beats the mildest (held twice, 12 bits).
        let mildness = min(1, max(0, (log2(knobs.beats) + 3) / 5))
        // The hold is counted at 44.1 kHz, so that the grit sounds the same at any rate.
        let hold = max(1, Int((24 * pow(2.0 / 24, mildness) * rate / 44_100).rounded()))
        let levels = Float(exp2(4 + 7 * mildness))
        let step = self.step
        let feedTarget: Float = feeding ? 1 : 0
        var countdown = self.countdown, heldL = self.heldL, heldR = self.heldR
        var wetNow = self.wetNow, feedNow = self.feedNow
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            if countdown <= 0 {
                heldL = (finite(l[i]) * feedNow * levels).rounded() / levels
                heldR = (finite(r[i]) * feedNow * levels).rounded() / levels
                countdown = hold
            }
            countdown -= 1
            let mix = wetNow * feedNow
            l[i] = l[i] * (1 - mix) + mix * heldL
            r[i] = r[i] * (1 - mix) + mix * heldR
            i += 1
        }
        self.countdown = countdown
        self.heldL = heldL
        self.heldR = heldR
        self.wetNow = wetNow
        self.feedNow = feedNow
    }
}

// MARK: - Roll

/// Beat repeat: the last length heard before the roll was engaged, looped over and over.
private final class Roll: MixEffect {
    private let rate: Double
    /// The longest loop: 4 s, two beats at the slowest tempo.
    private let longest: Int
    /// Samples of the crossfade at each loop boundary.
    private let fade: Int
    /// Keeps recording the input, so that a slice is ready the instant the roll is engaged.
    private let ringSize: Int
    private let ringL: UnsafeMutablePointer<Float>, ringR: UnsafeMutablePointer<Float>
    /// The slice being looped, after the `fade` samples that came just before it.
    private let loopL: UnsafeMutablePointer<Float>, loopR: UnsafeMutablePointer<Float>
    private let step: Float

    private var recordAt = 0
    /// Samples recorded since the last reset, up to the size of the ring: only those may be read back.
    private var recorded = 0
    private var engaged = false
    private var looping = false
    private var sliceStart = 0
    private var loopLength = 1
    /// Samples of the slice copied from the ring into the loop so far.
    private var filled = 0
    /// How far behind the slot being recorded the next slice sample to copy lies.
    private var lag = 0
    private var position = 0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false

    init(rate: Double) {
        self.rate = rate
        longest = Int(4 * rate)
        fade = max(1, Int(0.003 * rate))
        ringSize = longest + fade + 2
        ringL = zeroed(ringSize)
        ringR = zeroed(ringSize)
        loopL = zeroed(longest + fade)
        loopR = zeroed(longest + fade)
        step = glideStep(rate)
    }

    deinit {
        ringL.deallocate()
        ringR.deallocate()
        loopL.deallocate()
        loopR.deallocate()
    }

    var ringing: Bool { feeding || feedNow > 0 }

    func reset() {
        // The recordings stay as they are, which keeps a reset cheap on the render thread:
        // `recorded` and `filled` start over, and nothing beyond them is ever read.
        recordAt = 0
        recorded = 0
        engaged = false
        looping = false
        sliceStart = 0
        loopLength = 1
        filled = 0
        lag = 0
        position = 0
        wetNow = 0
        feedNow = 0
        feeding = false
    }

    /// Takes the last `length` samples heard as the loop. With less than that recorded, the loop starts now instead:
    /// its first time round is what is playing anyway, and it repeats from there.
    private func capture(_ length: Int) {
        let behind = recorded >= length + fade ? length : 0
        sliceStart = (recordAt - behind + ringSize) % ringSize
        var k = 0
        while k < fade {
            let age = behind + fade - k
            if age <= recorded {
                let source = (recordAt - age + ringSize) % ringSize
                loopL[k] = ringL[source]
                loopR[k] = ringR[source]
            } else {
                loopL[k] = 0
                loopR[k] = 0
            }
            k += 1
        }
        loopLength = length
        filled = 0
        lag = behind
        position = 0
        looping = true
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        let length = min(longest, max(2 * fade + 2, Int((knobs.length * rate).rounded())))
        let wants = feeding && knobs.wet > 0
        if wants && !engaged {
            capture(length)
        } else if looping && length != loopLength {
            if length <= filled {
                // A shorter roll keeps its start, so that it stays on the beat.
                loopLength = length
                position %= length
            } else if lag + (filled - position) < ringSize - 1 {
                // A longer one carries on with what followed the slice, while the ring still holds it.
                loopLength = length
            } else {
                capture(length)
            }
        }
        engaged = wants
        let ringL = self.ringL, ringR = self.ringR, loopL = self.loopL, loopR = self.loopR
        let ringSize = self.ringSize, fade = self.fade, step = self.step, engaged = self.engaged
        let sliceStart = self.sliceStart, loopLength = self.loopLength
        let feedTarget: Float = feeding ? 1 : 0
        var recordAt = self.recordAt, recorded = self.recorded, looping = self.looping, filled = self.filled, lag = self.lag
        var position = self.position, wetNow = self.wetNow, feedNow = self.feedNow
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            ringL[recordAt] = finite(l[i])
            ringR[recordAt] = finite(r[i])
            if looping {
                var heardL: Float, heardR: Float
                if position < filled {
                    heardL = loopL[fade + position]
                    heardR = loopR[fade + position]
                } else {
                    var source = sliceStart + position
                    if source >= ringSize { source -= ringSize }
                    heardL = ringL[source]
                    heardR = ringR[source]
                    loopL[fade + position] = heardL
                    loopR[fade + position] = heardR
                    filled += 1
                    lag -= 1
                }
                // Over the last few milliseconds, cross into what led up to the slice, so that the jump back to its start is seamless.
                let remaining = loopLength - position
                if remaining <= fade {
                    let k = fade - remaining
                    let t = Float(k + 1) / Float(fade + 1)
                    heardL += (loopL[k] - heardL) * t
                    heardR += (loopR[k] - heardR) * t
                }
                position += 1
                if position >= loopLength { position = 0 }
                let mix = wetNow * feedNow
                l[i] = l[i] * (1 - mix) + mix * heardL
                r[i] = r[i] * (1 - mix) + mix * heardR
                if mix == 0 && !engaged { looping = false }
            }
            recordAt += 1
            if recordAt == ringSize { recordAt = 0 }
            if recorded < ringSize { recorded += 1 }
            lag += 1
            i += 1
        }
        self.recordAt = recordAt
        self.recorded = recorded
        self.looping = looping
        self.filled = filled
        self.lag = lag
        self.position = position
        self.wetNow = wetNow
        self.feedNow = feedNow
    }
}

// MARK: - Gate

/// The "trans": the sound cut on and off, half of each length on and half off, with soft edges.
private final class Gate: MixEffect {
    private let rate: Double
    private let step: Float

    private var phase = 0.0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false

    init(rate: Double) {
        self.rate = rate
        step = glideStep(rate)
    }

    var ringing: Bool { feeding || feedNow > 0 }

    func reset() {
        phase = 0
        wetNow = 0
        feedNow = 0
        feeding = false
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // Turned on from silence, the gate starts open, on the beat it was pressed.
        if wetNow * feedNow == 0 && knobs.wet > 0 && feeding { phase = 0 }
        let length = knobs.length
        let increment = 1 / (length * rate)
        // 4 ms edges, shorter on very short lengths so that the gate still closes.
        let edge = min(0.004, length / 8) / length
        let step = self.step
        let feedTarget: Float = feeding ? 1 : 0
        var phase = self.phase, wetNow = self.wetNow, feedNow = self.feedNow
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            // Open for the first half, shut for the second; each edge ends on its boundary,
            // so that the second half is fully shut and the sound is fully back on the beat.
            let open: Double
            if phase < 0.5 - edge {
                open = 1
            } else if phase < 0.5 {
                open = 0.5 + 0.5 * cos(Double.pi * (phase - (0.5 - edge)) / edge)
            } else if phase < 1 - edge {
                open = 0
            } else {
                open = 0.5 - 0.5 * cos(Double.pi * (phase - (1 - edge)) / edge)
            }
            let gain = 1 - wetNow * feedNow * (1 - Float(open))
            l[i] *= gain
            r[i] *= gain
            phase += increment
            if phase >= 1 { phase -= 1 }
            i += 1
        }
        self.phase = phase
        self.wetNow = wetNow
        self.feedNow = feedNow
    }
}

// MARK: - Transform

/// The sound chopped in time: open for half of each step, shut for the other half, from a quarter note
/// to a sixteenth note. The edges are short but soft, so that the cut does not click.
private final class Transform: MixEffect {
    private let rate: Double
    private let step: Float

    private var phase = 0.0
    private var wetNow: Float = 0, feedNow: Float = 0
    private var feeding = false

    init(rate: Double) {
        self.rate = rate
        step = glideStep(rate)
    }

    var ringing: Bool { feeding || feedNow > 0 }

    func reset() {
        phase = 0
        wetNow = 0
        feedNow = 0
        feeding = false
    }

    func process(left l: UnsafeMutablePointer<Float>, right r: UnsafeMutablePointer<Float>, count: Int,
                 wet: Float, period: Double, beats: Double, feeding: Bool) {
        guard count > 0 else { return }
        let knobs = Knobs(wet: wet, period: period, beats: beats)
        self.feeding = feeding
        // Engaged from silence, the first half starts open, on the beat it was pressed.
        if wetNow * feedNow == 0 && knobs.wet > 0 && feeding { phase = 0 }
        let length = knobs.length
        let increment = 1 / (length * rate)
        // 2 ms edges, shorter on very short steps so that the shut half is still reached.
        let edge = min(0.002, length / 8) / length
        let step = self.step
        let feedTarget: Float = feeding ? 1 : 0
        var phase = self.phase, wetNow = self.wetNow, feedNow = self.feedNow
        var i = 0
        while i < count {
            wetNow = glide(wetNow, to: knobs.wet, by: step)
            feedNow = glide(feedNow, to: feedTarget, by: step)
            let open: Double
            if phase < 0.5 - edge {
                open = 1
            } else if phase < 0.5 {
                open = 0.5 + 0.5 * cos(Double.pi * (phase - (0.5 - edge)) / edge)
            } else if phase < 1 - edge {
                open = 0
            } else {
                open = 0.5 - 0.5 * cos(Double.pi * (phase - (1 - edge)) / edge)
            }
            let gain = 1 - wetNow * feedNow * (1 - Float(open))
            l[i] *= gain
            r[i] *= gain
            phase += increment
            if phase >= 1 { phase -= 1 }
            i += 1
        }
        self.phase = phase
        self.wetNow = wetNow
        self.feedNow = feedNow
    }
}
