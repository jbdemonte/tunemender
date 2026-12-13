import Foundation
import CAtomics
import os

// MARK: - Samples

/// A whole track decoded in memory, filled as it is read: a deck plays it at any speed, forwards and
/// backwards. Sixteen bits a sample: about 10 MB a minute.
public final class TrackSamples: @unchecked Sendable {
    public let rate: Double
    /// How many frames there is room for.
    public let capacity: Int
    private let data: UnsafeMutablePointer<Int16>
    /// Written by the one thread that decodes, read by the one that plays: a frame is counted once written.
    public private(set) var filled = 0
    public private(set) var complete = false

    public init(rate: Double, capacity: Int) {
        self.rate = rate
        self.capacity = max(1, capacity)
        // Zeroed by the system and only taken as it is written: a long track costs nothing until it is read.
        data = calloc(self.capacity * 2, MemoryLayout<Int16>.stride)!.bindMemory(to: Int16.self, capacity: self.capacity * 2)
    }

    deinit { free(data) }

    /// The length of the track once it is all read; what was announced until then.
    public var frames: Int { complete ? filled : capacity }
    public var duration: Double { Double(frames) / rate }

    public func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        let room = min(count, capacity - filled)
        guard room > 0 else { return }
        var target = data + filled * 2
        for index in 0..<room {
            target[0] = Int16(max(-32767, min(32767, left[index] * 32767)))
            target[1] = Int16(max(-32767, min(32767, right[index] * 32767)))
            target += 2
        }
        filled += room
    }

    public func finish() { complete = true }

    @inline(__always) func at(_ frame: Int, _ channel: Int) -> Float {
        frame >= 0 && frame < filled ? Float(data[frame * 2 + channel]) * (1 / 32768) : 0
    }

    @inline(__always) func mono(_ frame: Int) -> Float {
        guard frame >= 0, frame < filled else { return 0 }
        return Float(Int32(data[frame * 2]) + Int32(data[frame * 2 + 1])) * (1 / 65536)
    }

    /// The sound at a place between frames, read through a curve of four points: a deck turned by
    /// hand reads between the frames most of the time.
    @inline(__always) func read(_ position: Double, _ left: inout Float, _ right: inout Float) {
        let base = Int(position.rounded(.down))
        guard base >= -2, base < filled + 1 else { left = 0; right = 0; return }
        let t = Float(position - Double(base))
        @inline(__always) func curve(_ channel: Int) -> Float {
            let a = at(base - 1, channel), b = at(base, channel), c = at(base + 1, channel), d = at(base + 2, channel)
            let c1 = 0.5 * (c - a), c2 = a - 2.5 * b + 2 * c - 0.5 * d, c3 = 0.5 * (d - a) + 1.5 * (b - c)
            return ((c3 * t + c2) * t + c1) * t + b
        }
        left = curve(0); right = curve(1)
    }
}

/// Sound handed from one thread to another without either waiting: one writes, one reads.
/// How much sound is kept waiting for the headphones, and what is done when more or less than that waits.
/// Two outputs run on two clocks: without this the headphones drift behind the room, up to a quarter of a second.
public struct PhonesPace {
    /// The least that waited, each time the headphones asked, over the turns being counted: two outputs that hand
    /// sound over in pieces of different sizes make what waits go up and down, and only its low point says whether
    /// the headphones are about to run dry, or lag for nothing.
    private var low = Int.max, calls = 0
    /// What the turns counted before said to do at each call of these ones.
    private var mending = Step.plain

    public init() {}

    /// The least that should wait when `count` frames are about to be taken: those, and a margin.
    public static func floor(_ count: Int) -> Int { count + max(768, count) }

    /// What is kept when sound starts to flow: the floor, and what the room hands over beyond one call's worth,
    /// which will be eaten before it writes again.
    public static func wanted(_ count: Int, written: Int = 0) -> Int { floor(count) + max(0, written - count) }

    public enum Step: Hashable { case start(keep: Int), wait, jump(keep: Int), drop, stretch, plain }

    /// `primed`: sound is already flowing. Far too much waiting is thrown away at once; a low point a little too
    /// high or too low is brought back one frame a call, which is not heard.
    public mutating func step(waiting: Int, count: Int, written: Int = 0, primed: Bool) -> Step {
        let wanted = PhonesPace.wanted(count, written: written)
        if !primed {
            low = Int.max; calls = 0; mending = .plain
            return waiting >= wanted ? .start(keep: wanted) : .wait
        }
        if waiting > wanted + 2048 + max(count, written) { low = Int.max; calls = 0; mending = .plain; return .jump(keep: wanted) }
        low = min(low, waiting); calls += 1
        // Long enough to hold several pieces of the room, short enough to act well before anything runs dry.
        if calls >= 32 {
            let floor = PhonesPace.floor(count)
            mending = low > floor + 192 ? .drop : low < floor - 192 && count > 1 ? .stretch : .plain
            low = Int.max; calls = 0
        }
        // About to run dry whatever was counted: stretched at once.
        if waiting < count + 64, count > 1 { return .stretch }
        return mending
    }
}

/// Sound handed from one thread to another: one writer, one reader, neither ever waits. Each index
/// is written by its own side only, published with release once the samples before it are in
/// place, and read by the other side with acquire.
public final class SoundRing: @unchecked Sendable {
    private let left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>
    public let capacity: Int
    /// [0]: where the writer is; [1]: where the reader is.
    private let indices: UnsafeMutablePointer<CLong>
    private var writeIndex: Int { Int(tm_load_acquire(indices)) }
    private var readIndex: Int { Int(tm_load_acquire(indices + 1)) }

    public init(capacity: Int) {
        self.capacity = capacity
        left = .allocate(capacity: capacity); right = .allocate(capacity: capacity)
        left.initialize(repeating: 0, count: capacity); right.initialize(repeating: 0, count: capacity)
        indices = .allocate(capacity: 2); indices.initialize(repeating: 0, count: 2)
    }

    deinit { left.deallocate(); right.deallocate(); indices.deallocate() }

    public var count: Int { (writeIndex - readIndex + capacity) % capacity }

    /// What does not fit is dropped: the reader is late, and old sound is worth nothing.
    public func write(left newLeft: UnsafePointer<Float>, right newRight: UnsafePointer<Float>, count frames: Int) {
        var index = writeIndex
        let read = readIndex
        for frame in 0..<frames {
            let next = (index + 1) % capacity
            if next == read { break }
            left[index] = newLeft[frame]; right[index] = newRight[frame]
            index = next
        }
        tm_store_release(indices, CLong(index))
    }

    /// Fills what is asked; silence where the writer has not come yet. Returns how many frames were there.
    @discardableResult
    public func read(left outLeft: UnsafeMutablePointer<Float>, right outRight: UnsafeMutablePointer<Float>, count frames: Int) -> Int {
        var index = readIndex
        let written = writeIndex
        var got = 0
        for frame in 0..<frames {
            if index == written { outLeft[frame] = 0; outRight[frame] = 0; continue }
            outLeft[frame] = left[index]; outRight[frame] = right[index]
            index = (index + 1) % capacity
            got += 1
        }
        tm_store_release(indices + 1, CLong(index))
        return got
    }

    /// Lets go of the `frames` oldest, or of all there is. For the reader only.
    public func skip(_ frames: Int) {
        tm_store_release(indices + 1, CLong((readIndex + min(frames, count)) % capacity))
    }

    /// Lets go of the oldest frames, so that only `keep` wait: a reader whose clock is slower catches up.
    public func trim(to keep: Int) {
        let waiting = count
        if waiting > keep { tm_store_release(indices + 1, CLong((readIndex + waiting - keep) % capacity)) }
    }
}

// MARK: - Filters

/// A second-order filter on two channels.
struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var l1: Float = 0, l2: Float = 0, r1: Float = 0, r2: Float = 0

    enum Shape { case lowpass, highpass, lowShelf, highShelf }

    mutating func set(_ shape: Shape, frequency: Double, rate: Double, q: Double = 0.7071, gain: Double = 1) {
        let w = 2 * Double.pi * min(max(frequency, 10), rate * 0.45) / rate
        let cosw = cos(w), sinw = sin(w), alpha = sinw / (2 * q)
        var nb0 = 1.0, nb1 = 0.0, nb2 = 0.0, na0 = 1.0, na1 = 0.0, na2 = 0.0
        switch shape {
        case .lowpass:
            nb0 = (1 - cosw) / 2; nb1 = 1 - cosw; nb2 = nb0; na0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha
        case .highpass:
            nb0 = (1 + cosw) / 2; nb1 = -(1 + cosw); nb2 = nb0; na0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha
        case .lowShelf, .highShelf:
            let a = sqrt(max(gain, 0.001)), root = 2 * sqrt(a) * alpha
            let sign: Double = shape == .lowShelf ? 1 : -1
            nb0 = a * ((a + 1) - sign * (a - 1) * cosw + root)
            nb1 = sign * 2 * a * ((a - 1) - sign * (a + 1) * cosw)
            nb2 = a * ((a + 1) - sign * (a - 1) * cosw - root)
            na0 = (a + 1) + sign * (a - 1) * cosw + root
            na1 = -sign * 2 * ((a - 1) + sign * (a + 1) * cosw)
            na2 = (a + 1) + sign * (a - 1) * cosw - root
        }
        b0 = Float(nb0 / na0); b1 = Float(nb1 / na0); b2 = Float(nb2 / na0); a1 = Float(na1 / na0); a2 = Float(na2 / na0)
    }

    @inline(__always) mutating func run(_ left: inout Float, _ right: inout Float) {
        let outLeft = b0 * left + l1
        l1 = b1 * left - a1 * outLeft + l2
        l2 = b2 * left - a2 * outLeft
        let outRight = b0 * right + r1
        r1 = b1 * right - a1 * outRight + r2
        r2 = b2 * right - a2 * outRight
        // Numbers too small to hear slow the processor down a great deal: they are let go.
        if abs(l1) < 1e-20 { l1 = 0 }; if abs(l2) < 1e-20 { l2 = 0 }
        if abs(r1) < 1e-20 { r1 = 0 }; if abs(r2) < 1e-20 { r2 = 0 }
        left = outLeft; right = outRight
    }

    mutating func clear() { l1 = 0; l2 = 0; r1 = 0; r2 = 0 }
}

/// Lows, mids and highs set apart, each with its own gain down to nothing: turned fully down, a band is gone.
struct Isolator {
    private var lowA = Biquad(), lowB = Biquad(), restA = Biquad(), restB = Biquad()
    private var midA = Biquad(), midB = Biquad(), highA = Biquad(), highB = Biquad()

    init(rate: Double) {
        // Two filters in a row on each side of a crossing: the two sides then add back to the whole.
        lowA.set(.lowpass, frequency: 250, rate: rate); lowB = lowA
        restA.set(.highpass, frequency: 250, rate: rate); restB = restA
        midA.set(.lowpass, frequency: 2500, rate: rate); midB = midA
        highA.set(.highpass, frequency: 2500, rate: rate); highB = highA
    }

    @inline(__always) mutating func run(_ left: inout Float, _ right: inout Float, low: Float, mid: Float, high: Float) {
        var lowLeft = left, lowRight = right
        lowA.run(&lowLeft, &lowRight); lowB.run(&lowLeft, &lowRight)
        var restLeft = left, restRight = right
        restA.run(&restLeft, &restRight); restB.run(&restLeft, &restRight)
        var midLeft = restLeft, midRight = restRight
        midA.run(&midLeft, &midRight); midB.run(&midLeft, &midRight)
        highA.run(&restLeft, &restRight); highB.run(&restLeft, &restRight)
        left = lowLeft * low + midLeft * mid + restLeft * high
        right = lowRight * low + midRight * mid + restRight * high
    }
}

// MARK: - Settings

/// What the hands set on one deck and on its channel of the mixer.
public struct DeckSettings: Equatable, Sendable {
    /// How fast it plays: 1 is the speed of the record.
    public var tempo = 1.0
    /// The pitch kept when the tempo changes.
    public var keylock = false
    /// The key moved by whole semitones, independent of the tempo: -6...6.
    public var keyShift = 0.0
    public var reverse = false
    /// While a loop, a scratch, reverse or a brake has the sound, the track goes on silently:
    /// what is heard when it is let go is where it would have reached.
    public var slip = false
    /// Seconds the platter takes to reach its speed, and to stop: none for a CD player.
    public var startTime = 0.0
    public var stopTime = 0.0
    /// A part played round and round, in seconds of the track.
    public var loop: ClosedRange<Double>?
    public var gain: Float = 1
    /// The automatic balancing of the track, under the gain knob: 1 leaves it as recorded.
    public var balance: Float = 1
    /// 0 is the band gone, 1 as recorded, 2 twice as loud.
    public var low: Float = 1, mid: Float = 1, high: Float = 1
    /// One knob: towards -1 the highs go, towards 1 the lows go, nothing at 0.
    public var filter: Float = 0
    public var fader: Float = 1
    /// Heard in the headphones, whatever the fader.
    public var cue = false
    /// Let into the room. Without it the deck goes to the headphones only, whatever its fader.
    public var room = true
    /// Seconds of one beat as it is played now, for the effects.
    public var period = 0.5

    public init() {}
}

public struct MixSettings: Equatable, Sendable {
    /// 0 is all of deck A, 1 all of deck B.
    public var crossfader: Float = 0.5
    /// Sharp: both decks at full nearly all the way, for cutting; smooth: one fades as the other rises.
    public var sharp = false
    public var master: Float = 1
    /// In the headphones: 0 only what is pre-listened, 1 only what the room hears.
    public var cueMix: Float = 0
    public var cueVolume: Float = 1
    public var micOn = false
    public var micGain: Float = 1
    public var micLow: Float = 1, micHigh: Float = 1
    /// Cuts the rumble under the voice.
    public var micCut = true
    public var micCue = false
    /// How much the music gives way when someone speaks: 0 not at all, 1 down to a murmur.
    public var talkover: Float = 0
    /// Seconds the music takes to come back.
    public var talkRelease: Float = 0.8

    public init() {}
}

public struct EffectSettings: Equatable, Sendable {
    public enum Target: String, CaseIterable, Codable, Sendable { case a, b, mic, master }
    public var kind = EffectKind.echo
    public var target = Target.master
    public var wet: Float = 0.5
    public var beats = 1.0
    public var on = false

    public init() {}
}

public struct DeckStatus: Equatable, Sendable {
    public var loaded = false
    /// Seconds from the start of the track.
    public var position = 0.0
    public var duration = 0.0
    /// How fast the record turns at this instant: 0 stopped, negative backwards.
    public var speed = 0.0
    public var playing = false
    /// The track came to its end by itself.
    public var ended = false
    public var peak: Float = 0
    /// Seconds of the track read from the disk so far.
    public var buffered = 0.0
    /// A hand holds the record, pushes it or holds it back, or it is being braked.
    public var handled = false
    /// Grows every time the track is sent to another place or changed, and with every gesture of a hand on the
    /// record: one that came and went between two looks is still known of.
    public var jumps = 0
    /// Seconds from the start of the track of what is heard at this instant: with the pitch held, the grains
    /// the sound is made of are slid to fit one another, and sit a few milliseconds off the place counted.
    public var heard = 0.0
}

public struct MixLevels: Equatable, Sendable {
    public var left: Float = 0, right: Float = 0
    public var mic: Float = 0
    /// The limiter is holding the sound back.
    public var limiting = false
}

// MARK: - One deck

final class DeckCore {
    var samples: TrackSamples?
    var settings = DeckSettings()
    var position = 0.0           // frames of the file
    /// Where the track would be if what is heard had never been held, looped, reversed or braked.
    var slipPosition = 0.0
    var slipping = false
    var speed = 0.0
    var playing = false
    var ended = false
    /// Silent and still while a hand moves the track without scratch.
    var held = false
    /// How much of what the needle reads is let through: 1 while the record turns, falling to 0 in a
    /// few milliseconds once it stands still or is held, so that a stopped deck is silent instead of
    /// holding the level of the sample under the needle; back to 1 as quickly when it moves again,
    /// whichever way it is read (plainly or by grains). A record just put on starts from silence.
    private var moving: Float = 0
    /// The step of `moving` per frame: about 5 ms either way.
    private let still: Float
    /// The last frame given out, every fade included.
    private var outLeft: Float = 0, outRight: Float = 0
    /// The frame frozen when a hand took or let go of the record, and how much of it still sounds:
    /// it fades out in about 5 ms while the reading, wherever the hand left the track, fades in from
    /// silence. However short the hold, nothing jumps.
    private var frozenLeft: Float = 0, frozenRight: Float = 0, tail: Float = 0
    /// A hand took or let go of the record since the last frames were given.
    var touched = false
    var scratching = false
    var scratchSpeed = 0.0
    var nudge = 0.0
    /// A small correction of the speed that keeps this deck in step with the other one: 0.01 is one percent faster.
    var trim = 0.0
    var jumps = 0
    /// Seconds a brake asked for takes, until the platter has stopped.
    var braking: Double?
    var peak: Float = 0
    var isolator: Isolator
    var filter = Biquad(), filterB = Biquad()
    var shownFilter: Float = 0
    var gain: Float = 0, pre: Float = 1
    let rate: Double

    // The pitch kept while the tempo changes: grains of sound laid over one another.
    static let grain = 2048, hop = 1024
    private let grainA: UnsafeMutablePointer<Float>, grainB: UnsafeMutablePointer<Float>
    private var older: UnsafeMutablePointer<Float>, newer: UnsafeMutablePointer<Float>
    private let window: UnsafeMutablePointer<Float>
    private let reference: UnsafeMutablePointer<Float>
    private var phase = 0
    private var grainStart = 0.0
    /// Where the tempo alone would have the grain start: the slide of each grain is not carried to the next.
    private var nominal = 0.0
    /// How far, in frames, the grains have been sitting from where the tempo put them: averaged over a few of them.
    fileprivate var slid = 0.0
    /// Frames between the place counted and what is heard, while the pitch is held.
    fileprivate var lead = 0.0
    /// Two grains overlap at every instant, the older one a hop further into its sound than the newer: weighed by
    /// their windows over a whole grain, what is heard sits one hop of drift from the place counted. Far from its own
    /// speed a beat is heard from both grains, a few milliseconds apart: there is then no single place to tell.
    static let heardHops = 1.0
    fileprivate var stretching = false

    init(rate: Double) {
        self.rate = rate
        still = Float(exp(-1 / (0.005 * rate)))
        isolator = Isolator(rate: rate)
        grainA = .allocate(capacity: DeckCore.grain * 2); grainB = .allocate(capacity: DeckCore.grain * 2)
        grainA.initialize(repeating: 0, count: DeckCore.grain * 2); grainB.initialize(repeating: 0, count: DeckCore.grain * 2)
        older = grainA; newer = grainB
        window = .allocate(capacity: DeckCore.grain)
        for index in 0..<DeckCore.grain { window[index] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(DeckCore.grain))) }
        reference = .allocate(capacity: DeckCore.hop / 8)
        reference.initialize(repeating: 0, count: DeckCore.hop / 8)
    }

    deinit { grainA.deallocate(); grainB.deallocate(); window.deallocate(); reference.deallocate() }

    func load(_ new: TrackSamples?) {
        samples = new
        position = 0; slipPosition = 0; slipping = false
        speed = 0; playing = false; ended = false; scratching = false; held = false; nudge = 0; trim = 0; jumps += 1; braking = nil
        settings.loop = nil
        stretching = false
        moving = 0; outLeft = 0; outRight = 0; frozenLeft = 0; frozenRight = 0; tail = 0; touched = false
    }

    /// File frames gone through for one frame heard, at the speed of the record.
    private var step: Double { (samples?.rate ?? rate) / rate }

    /// Writes `count` frames of the deck as it comes off the record, before the mixer.
    func play(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int) {
        guard let samples else {
            for index in 0..<count { left[index] = 0; right[index] = 0 }
            speed = 0; outLeft = 0; outRight = 0; tail = 0
            return
        }
        defer {
            if count > 0 { outLeft = left[count - 1]; outRight = right[count - 1] }
            if tail < 0.0001 { tail = 0 }
        }
        if touched {
            touched = false
            // From the last frame heard, wherever the hand has taken the track: frozen and faded out,
            // while what is read starts again from silence.
            frozenLeft = outLeft; frozenRight = outRight; tail = 1; moving = 0
        }
        // Held in silence while a hand moves the track without wanting to hear it: nothing sounds and nothing
        // advances; playing takes up again where the hand leaves it.
        if held {
            var tail = self.tail
            for index in 0..<count {
                tail *= still
                left[index] = frozenLeft * tail; right[index] = frozenRight * tail
            }
            self.tail = tail
            moving = 0
            speed = 0; stretching = false
            return
        }
        let step = self.step
        // Slip: while a loop, a hand, reverse or a brake holds the sound, the track goes on in
        // silence; the moment it is let go, it is found where it would have reached.
        let slipOn = settings.slip
        let active = playing || scratching || braking != nil
        let deviating = slipOn && active && (settings.loop != nil || scratching || settings.reverse || braking != nil)
        if slipping, !deviating {
            position = slipPosition
            speed = (settings.tempo + nudge) * (settings.reverse ? -1 : 1)
            stretching = false
            jumps += 1
            slipping = false
        }
        if deviating, !slipping {
            slipping = true
            slipPosition = position
        }
        let direction: Double = settings.reverse ? -1 : 1
        // The speed the hand asked for, and the one played: the correction that keeps two decks in step is so small
        // that it must not decide, by itself, whether the pitch is held by grains or the record simply read.
        let asked = settings.tempo + nudge
        let wanted = scratching ? scratchSpeed : (playing ? asked * (1 + trim) * direction : 0)
        // A hand on the record is followed at once; the motor takes its time.
        let stop = braking ?? settings.stopTime
        let quick = 1 - exp(-1 / (0.006 * rate))
        let up = settings.startTime > 0.001 ? 1 / (settings.startTime * rate) : 10
        let down = stop > 0.001 ? 1 / (stop * rate) : 10
        let loop = settings.loop.map { ($0.lowerBound * samples.rate, $0.upperBound * samples.rate) }
        let settled = abs(speed - wanted) < 0.0005
        // A key shift is made by the same grains as a held pitch; without it, and with the key lock on,
        // the plain reading is kept when the tempo is the speed of the record.
        let shift = min(6, max(-6, settings.keyShift.isFinite ? settings.keyShift : 0))
        let shifting = abs(shift) > 0.0001
        let keyPitch = pow(2, shift / 12)
        // The pitch the grains produce: the key shift alone with Key lock, on top of the tempo without it.
        let grainPitch = settings.keylock ? keyPitch : keyPitch * wanted
        // Once the grains run, a tempo that moves is followed by them: going back to the plain reading would click.
        let stretch = (settings.keylock || shifting) && playing && !scratching && (settled || stretching)
            && wanted > 0.2 && (abs(asked - 1) > 0.002 || shifting)

        if stretch {
            if !stretching { begin(samples, at: position, step: step, pitch: grainPitch) }
            // The record turns: let through, faded in when it was still (started at speed at once).
            var through = moving, tail = self.tail
            for index in 0..<count {
                if phase == DeckCore.hop { advance(samples, speed: wanted, step: step, pitch: grainPitch, loop: loop) }
                let a = DeckCore.hop + phase
                through = 1 - (1 - through) * still
                left[index] = (older[a * 2] * window[a] + newer[phase * 2] * window[phase]) * through
                right[index] = (older[a * 2 + 1] * window[a] + newer[phase * 2 + 1] * window[phase]) * through
                if tail > 0 { tail *= still; left[index] += frozenLeft * tail; right[index] += frozenRight * tail }
                phase += 1
            }
            moving = through; self.tail = tail
            position = nominal + Double(phase) * step * wanted
            // Inside a grain the sound is read at its own pitch while the place counted moves at the tempo: what is
            // heard runs ahead of it when that pitch is lower, behind when it is higher.
            lead = slid + DeckCore.heardHops * Double(DeckCore.hop) * step * (grainPitch - wanted)
            speed = wanted
        } else {
            stretching = false
            var here = position, now = speed, through = moving, tail = self.tail
            let still = self.still
            for index in 0..<count {
                if scratching { now += (wanted - now) * quick }
                else if wanted == 0 {
                    // Slowing down to a stop, from whichever way it turns.
                    let less = down * max(1, abs(now))
                    now = now > 0 ? max(0, now - less) : min(0, now + less)
                }
                else if now < wanted { now = min(wanted, now + up * max(1, abs(wanted))) }
                else if now > wanted { now = max(wanted, now - up * max(1, abs(now))) }
                samples.read(here, &left[index], &right[index])
                // A hand that holds the record still stops it as surely as the motor does.
                through = abs(now) < 0.0005 ? through * still : 1 - (1 - through) * still
                left[index] *= through; right[index] *= through
                if tail > 0 { tail *= still; left[index] += frozenLeft * tail; right[index] += frozenRight * tail }
                here += now * step
                if let loop, now > 0, here >= loop.1, loop.1 > loop.0 { here -= loop.1 - loop.0 }
            }
            position = here
            speed = now
            moving = through; self.tail = tail
        }

        if braking != nil, speed == 0, !playing { braking = nil }
        if position < 0 { position = 0; if speed < 0, !scratching { speed = 0; if settings.reverse { playing = false } } }
        // The end of the record: only once all of it has been read from the disk.
        if samples.complete, position >= Double(samples.filled) {
            position = Double(samples.filled)
            if playing, !scratching { playing = false; ended = true; speed = 0 }
        }
        if slipOn {
            // The silent place moves at the tempo of the deck, whatever the hand, the loop or the brake does.
            if deviating { slipPosition += Double(count) * step * max(0, settings.tempo + nudge) }
            else { slipPosition = position }
        }
    }

    private func begin(_ samples: TrackSamples, at start: Double, step: Double, pitch: Double) {
        stretching = true
        slid = 0
        grainStart = start
        nominal = start
        fill(newer, samples, from: start, step: step * pitch)
        // The first grain has nothing before it: its rise is made up by itself, heard as a short swell.
        for index in 0..<DeckCore.grain * 2 { older[index] = newer[index] }
        phase = 0
        grainStart = start
    }

    private func fill(_ grain: UnsafeMutablePointer<Float>, _ samples: TrackSamples, from start: Double, step: Double) {
        var here = start
        for index in 0..<DeckCore.grain {
            samples.read(here, &grain[index * 2], &grain[index * 2 + 1])
            here += step
        }
    }

    /// The next grain: taken where the tempo says, then slid a little to where it best carries on
    /// the sound already going, so that the two overlap without beating against each other.
    private func advance(_ samples: TrackSamples, speed: Double, step: Double, pitch: Double, loop: (Double, Double)?) {
        swap(&older, &newer)
        // The grain already going reads `pitch` file frames for each frame it is heard: the next one
        // carries on where it stopped, then slides to where the tempo says.
        let natural = grainStart + Double(DeckCore.hop) * step * pitch
        var target = nominal + Double(DeckCore.hop) * step * speed
        if let loop, target >= loop.1, loop.1 > loop.0 { target -= loop.1 - loop.0 }
        nominal = target
        let slots = DeckCore.hop / 8
        let stride = max(1, Int((8 * step).rounded()))
        let from = Int(natural)
        for slot in 0..<slots { reference[slot] = samples.mono(from + slot * stride) }
        var best = 0, bestScore = -Float.infinity
        let reach = Int(400 * step)
        var offset = -reach
        let base = Int(target)
        while offset <= reach {
            var sum: Float = 0, energy: Float = 1e-9
            for slot in 0..<slots {
                let value = samples.mono(base + offset + slot * stride)
                sum += value * reference[slot]
                energy += value * value
            }
            let score = sum / energy.squareRoot()
            if score > bestScore { bestScore = score; best = offset }
            offset += 4
        }
        grainStart = max(0, target + Double(best))
        slid += (Double(best) - slid) * 0.15
        fill(newer, samples, from: grainStart, step: step * pitch)
        phase = 0
    }
}

// MARK: - The mixer

/// Two decks, a mixer between them, a microphone, effects, and two outputs: what the room hears and
/// what the headphones pre-listen. Everything here is arithmetic on samples: it knows nothing of the
/// sound card, and is run by whoever owns one.
public final class MixEngine: @unchecked Sendable {
    public let sampleRate: Double
    public static let block = 1024
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let decks: [DeckCore]
    private var mix = MixSettings()
    private var effects: [(settings: EffectSettings, effect: MixEffect?, wasOn: Bool)]
    private var levels = MixLevels()
    private var limiter: Float = 1
    private var duck: Float = 1
    private var micLevel: Float = 0
    private var fadeA: Float = 0, fadeB: Float = 0, master: Float = 1
    private var micLow = Biquad(), micHigh = Biquad(), micCut = Biquad()
    private var micShelves: (Float, Float) = (-1, -1)

    // Work buffers, one block long.
    private let deckLeft: [UnsafeMutablePointer<Float>], deckRight: [UnsafeMutablePointer<Float>]
    private let micLeft: UnsafeMutablePointer<Float>, micRight: UnsafeMutablePointer<Float>
    /// What the room heard last, for whoever draws the music.
    private let heardLeft: UnsafeMutablePointer<Float>, heardRight: UnsafeMutablePointer<Float>
    private static let heardCount = 8192
    private var heardIndex = 0

    /// The microphone, written by whoever listens to it.
    public let microphone = SoundRing(capacity: 16384)
    /// Eight short sounds, mixed into the room after the crossfader and before the limiter.
    public let padBank: PadBank
    /// The rate the microphone is sampled at.
    public var microphoneRate: Double {
        get { lock.withLock { micRate } }
        set { lock.withLock { micRate = newValue; micPhase = 0 } }
    }
    private var micRate = 48_000.0
    private var micPhase = 0.0
    private var micHeld: (Float, Float) = (0, 0), micNext: (Float, Float) = (0, 0)
    /// Receives what the room hears, block after block, while it is set: for a recording.
    public var recorder: SoundRing? {
        get { lock.withLock { tape } }
        set { lock.withLock { tape = newValue } }
    }
    private var tape: SoundRing?

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        padBank = PadBank(sampleRate: sampleRate)
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        decks = [DeckCore(rate: sampleRate), DeckCore(rate: sampleRate)]
        effects = [(EffectSettings(), nil, false), (EffectSettings(), nil, false)]
        func buffer(_ count: Int = MixEngine.block) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count)
            pointer.initialize(repeating: 0, count: count)
            return pointer
        }
        deckLeft = [buffer(), buffer()]; deckRight = [buffer(), buffer()]
        micLeft = buffer(); micRight = buffer()
        heardLeft = buffer(MixEngine.heardCount); heardRight = buffer(MixEngine.heardCount)
        micCut.set(.highpass, frequency: 110, rate: sampleRate)
    }

    deinit {
        (deckLeft + deckRight + [micLeft, micRight, heardLeft, heardRight]).forEach { $0.deallocate() }
        lock.deallocate()
    }

    // MARK: Hands on the decks

    public func load(_ deck: Int, _ samples: TrackSamples?) { lock.withLock { decks[deck].load(samples) } }

    public func update(_ deck: Int, _ change: (inout DeckSettings) -> Void) { lock.withLock { change(&decks[deck].settings) } }
    public func settings(_ deck: Int) -> DeckSettings { lock.withLock { decks[deck].settings } }

    public func update(_ change: (inout MixSettings) -> Void) { lock.withLock { change(&mix) } }
    public var settings: MixSettings { lock.withLock { mix } }

    public func setPlaying(_ deck: Int, _ playing: Bool, atSpeed: Bool = false) {
        lock.withLock {
            let core = decks[deck]
            guard core.samples != nil else { return }
            core.playing = playing
            core.braking = nil
            if playing { core.ended = false }
            // Started by the booth itself, on a beat: at full speed at once, whatever the platter.
            if playing, atSpeed { core.speed = (core.settings.tempo + core.nudge) * (1 + core.trim) * (core.settings.reverse ? -1 : 1) }
        }
    }

    /// Goes to a place of the track, in seconds.
    public func seek(_ deck: Int, to seconds: Double) {
        lock.withLock {
            let core = decks[deck]
            guard let samples = core.samples else { return }
            core.position = min(max(0, seconds * samples.rate), Double(samples.frames))
            core.slipPosition = core.position
            core.slipping = false
            core.ended = false
            core.jumps += 1
            // A jump while the pitch is held starts its grains anew.
            core.load(position: core.position)
        }
    }

    /// A hand on the record: while it touches, the record turns at the speed of the hand.
    public func scratch(_ deck: Int, touching: Bool, speed: Double = 0) {
        lock.withLock {
            decks[deck].scratching = touching && decks[deck].samples != nil
            // A hand has it: what kept it in step lets go on this very sample, not at the next look of the booth.
            if touching { decks[deck].jumps += 1; decks[deck].trim = 0 }
            decks[deck].scratchSpeed = speed
        }
    }

    /// Holds a deck silent and still while its track is moved by hand without scratch, and lets it go.
    public func hold(_ deck: Int, _ on: Bool) {
        lock.withLock {
            if decks[deck].held != on { decks[deck].touched = true }
            decks[deck].held = on
            if on { decks[deck].jumps += 1; decks[deck].trim = 0 }
        }
    }

    /// Pushes or holds the record a little while it plays, to bring two beats together.
    public func nudge(_ deck: Int, by amount: Double) { lock.withLock { decks[deck].nudge = amount; if amount != 0 { decks[deck].jumps += 1; decks[deck].trim = 0 } } }

    /// Stops the record as a hand on the stop button of a turntable does: it slows down for `seconds`.
    public func brake(_ deck: Int, over seconds: Double) {
        lock.withLock { decks[deck].braking = seconds; decks[deck].playing = false; decks[deck].jumps += 1; decks[deck].trim = 0 }
    }

    /// Throws the record backwards: it spins back fast, slows down and stops.
    public func spinBack(_ deck: Int) {
        lock.withLock {
            let core = decks[deck]
            guard core.samples != nil else { return }
            core.playing = false; core.speed = -5; core.braking = 1.1; core.jumps += 1
        }
    }

    public func status(_ deck: Int) -> DeckStatus { lock.withLock { read(deck) } }

    /// Both decks at the same instant: two looks one after the other would put them apart by the time between the two.
    public func statuses() -> [DeckStatus] { lock.withLock { [read(0), read(1)] } }

    private func read(_ deck: Int) -> DeckStatus {
        let core = decks[deck]
        guard let samples = core.samples else { return DeckStatus(jumps: core.jumps) }
        return DeckStatus(loaded: true, position: core.position / samples.rate, duration: samples.duration, speed: core.speed,
                          playing: core.playing, ended: core.ended, peak: core.peak, buffered: Double(samples.filled) / samples.rate,
                          handled: core.scratching || core.nudge != 0 || core.braking != nil, jumps: core.jumps,
                          heard: (core.position + (core.stretching ? core.lead : 0)) / samples.rate)
    }

    /// Plays a deck a touch faster or slower to keep its beats on those of the other one, without touching its tempo
    /// slider: never more than 1.5 %.
    public func setTrim(_ deck: Int, _ trim: Double) { lock.withLock { decks[deck].trim = min(0.015, max(-0.015, trim)) } }

    public var meters: MixLevels { lock.withLock { levels } }

    // MARK: Effects

    /// Sets one of the two effect units. The effect itself is made here, not while the sound is being computed.
    public func setEffect(_ unit: Int, _ new: EffectSettings) {
        let current = lock.withLock { effects[unit].settings.kind == new.kind ? effects[unit].effect : nil }
        let made = current ?? MixEffects.make(new.kind, sampleRate: sampleRate)
        let old: MixEffect? = lock.withLock {
            let before = effects[unit].effect
            effects[unit].settings = new
            effects[unit].effect = made
            return before === made ? nil : before
        }
        // Let go of here, away from the lock.
        _ = old
    }

    public func effect(_ unit: Int) -> EffectSettings { lock.withLock { effects[unit].settings } }

    // MARK: What was heard

    /// The last `count` frames the room heard, for the scenes.
    /// How long the sound waited for what else reads the mixer, in ticks of the machine: the longest wait and the
    /// sum of them since last asked. A wait is time taken from the computing of the sound.
    public func takeWaits() -> (most: UInt64, total: UInt64) {
        lock.withLock { defer { waitedMost = 0; waitedTotal = 0 }; return (waitedMost, waitedTotal) }
    }
    private var waitedMost: UInt64 = 0, waitedTotal: UInt64 = 0

    public func heard(_ count: Int) -> (left: [Float], right: [Float]) {
        let wanted = min(count, MixEngine.heardCount)
        var left = [Float](repeating: 0, count: wanted), right = left
        lock.withLock {
            var index = (heardIndex - wanted + MixEngine.heardCount) % MixEngine.heardCount
            for slot in 0..<wanted {
                left[slot] = heardLeft[index]; right[slot] = heardRight[index]
                index = (index + 1) % MixEngine.heardCount
            }
        }
        return (left, right)
    }

    // MARK: The sound

    /// Computes `count` frames: what the room hears in `main`, what the headphones hear in `cue`.
    public func render(count: Int, mainLeft: UnsafeMutablePointer<Float>, mainRight: UnsafeMutablePointer<Float>,
                       cueLeft: UnsafeMutablePointer<Float>, cueRight: UnsafeMutablePointer<Float>) {
        let asked = mach_absolute_time()
        os_unfair_lock_lock(lock)
        let waited = mach_absolute_time() - asked
        if waited > waitedMost { waitedMost = waited }
        waitedTotal += waited
        var done = 0
        while done < count {
            let part = min(MixEngine.block, count - done)
            block(part, mainLeft + done, mainRight + done, cueLeft + done, cueRight + done)
            done += part
        }
        os_unfair_lock_unlock(lock)
    }

    private func run(_ unit: Int, on target: EffectSettings.Target, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int, period: Double) {
        guard effects[unit].settings.target == target, let effect = effects[unit].effect else { return }
        let settings = effects[unit].settings
        if settings.on {
            effect.process(left: left, right: right, count: count, wet: settings.wet, period: period, beats: settings.beats, feeding: true)
            effects[unit].wasOn = true
        } else if settings.kind == .roll {
            // A roll listens all the time, so that the last beats are there the instant it is turned on.
            effect.process(left: left, right: right, count: count, wet: 0, period: period, beats: settings.beats, feeding: true)
        } else if effects[unit].wasOn {
            // Turned off: what was in it rings out.
            effect.process(left: left, right: right, count: count, wet: settings.wet, period: period, beats: settings.beats, feeding: false)
            if !effect.ringing { effects[unit].wasOn = false; effect.reset() }
        }
    }

    private func block(_ count: Int, _ mainLeft: UnsafeMutablePointer<Float>, _ mainRight: UnsafeMutablePointer<Float>,
                       _ cueLeft: UnsafeMutablePointer<Float>, _ cueRight: UnsafeMutablePointer<Float>) {
        let step = 1 / Float(count)
        for index in 0..<count { mainLeft[index] = 0; mainRight[index] = 0; cueLeft[index] = 0; cueRight[index] = 0 }

        // The crossfader: what each side lets through.
        let x = min(max(mix.crossfader, 0), 1)
        let throughA: Float, throughB: Float
        if mix.sharp { throughA = min(1, (1 - x) * 12); throughB = min(1, x * 12) }
        else { throughA = cos(x * .pi / 2); throughB = sin(x * .pi / 2) }

        // The microphone first: the music gives way to the voice.
        var voice: Float = 0
        if mix.micOn {
            readMicrophone(count)
            if micShelves != (mix.micLow, mix.micHigh) {
                micLow.set(.lowShelf, frequency: 200, rate: sampleRate, gain: Double(max(0.05, mix.micLow)))
                micHigh.set(.highShelf, frequency: 4000, rate: sampleRate, gain: Double(max(0.05, mix.micHigh)))
                micShelves = (mix.micLow, mix.micHigh)
            }
            for index in 0..<count {
                var left = micLeft[index] * mix.micGain, right = micRight[index] * mix.micGain
                if mix.micCut { micCut.run(&left, &right) }
                micLow.run(&left, &right); micHigh.run(&left, &right)
                micLeft[index] = left; micRight[index] = right
                voice = max(voice, abs(left), abs(right))
            }
            for unit in 0..<2 { run(unit, on: .mic, micLeft, micRight, count: count, period: 0.5) }
        }
        micLevel = max(voice, micLevel * 0.9)
        let speaking = mix.micOn && micLevel > 0.03
        let duckTarget: Float = speaking ? 1 - 0.85 * min(max(mix.talkover, 0), 1) : 1
        let blockSeconds = Float(count) / Float(sampleRate)
        // Down at once, back up slowly.
        let duckEnd = duckTarget < duck ? duck + (duckTarget - duck) * min(1, blockSeconds / 0.06)
                                        : duck + (duckTarget - duck) * min(1, blockSeconds / max(0.1, mix.talkRelease))

        var loudest = 0, loudestLevel: Float = -1
        for (number, deck) in decks.enumerated() {
            let left = deckLeft[number], right = deckRight[number]
            deck.play(left, right, count: count)
            let s = deck.settings
            // The filter knob: one filter or the other, or none in the middle.
            let knob = deck.shownFilter + (s.filter - deck.shownFilter) * 0.35
            deck.shownFilter = abs(knob) < 0.001 ? 0 : knob
            let filtering = abs(deck.shownFilter) > 0.02
            if filtering {
                let amount = Double(abs(deck.shownFilter))
                if deck.shownFilter < 0 { deck.filter.set(.lowpass, frequency: 20_000 * pow(90.0 / 20_000, amount), rate: sampleRate, q: 1.3) }
                else { deck.filter.set(.highpass, frequency: 25 * pow(9_000.0 / 25, amount), rate: sampleRate, q: 1.3) }
            } else { deck.filter.clear() }
            // The knob in the hand and the balancing of the track act together, before the meters.
            let wantedGain = s.gain * s.balance
            let pre = deck.pre, preStep = (wantedGain - deck.pre) * step
            var peak: Float = 0
            for index in 0..<count {
                let trim = pre + preStep * Float(index)
                var l = left[index] * trim, r = right[index] * trim
                deck.isolator.run(&l, &r, low: s.low, mid: s.mid, high: s.high)
                if filtering { deck.filter.run(&l, &r) }
                left[index] = l; right[index] = r
                peak = max(peak, abs(l), abs(r))
            }
            deck.pre = wantedGain
            for unit in 0..<2 { run(unit, on: number == 0 ? .a : .b, left, right, count: count, period: s.period) }
            deck.peak = max(peak, deck.peak * 0.88)
            if s.cue { for index in 0..<count { cueLeft[index] += left[index]; cueRight[index] += right[index] } }
            // The fader and the crossfader, moved without a click.
            let target = s.room ? min(max(s.fader, 0), 1) * (number == 0 ? throughA : throughB) : 0
            let from = number == 0 ? fadeA : fadeB
            let slope = (target - from) * step
            for index in 0..<count {
                let through = (from + slope * Float(index)) * (duck + (duckEnd - duck) * step * Float(index))
                mainLeft[index] += left[index] * through; mainRight[index] += right[index] * through
            }
            if number == 0 { fadeA = target } else { fadeB = target }
            if peak * target > loudestLevel { loudestLevel = peak * target; loudest = number }
        }
        duck = duckEnd

        if mix.micOn {
            for index in 0..<count { mainLeft[index] += micLeft[index]; mainRight[index] += micRight[index] }
            if mix.micCue { for index in 0..<count { cueLeft[index] += micLeft[index]; cueRight[index] += micRight[index] } }
        }

        // Effects on everything follow the beat of the deck that is heard most.
        for unit in 0..<2 { run(unit, on: .master, mainLeft, mainRight, count: count, period: decks[loudest].settings.period) }

        // The pads come after the crossfader and before the way out, so that they are heard and recorded like the mix.
        padBank.mix(into: mainLeft, right: mainRight, count: count)

        // The way out: the master volume, then a limiter that never lets the sound clip.
        let masterStep = (mix.master - master) * step
        var peakLeft: Float = 0, peakRight: Float = 0, held = false
        let release = Float(exp(-1 / (0.25 * sampleRate)))
        for index in 0..<count {
            let volume = master + masterStep * Float(index)
            var l = mainLeft[index] * volume, r = mainRight[index] * volume
            let loud = max(abs(l), abs(r))
            let needed: Float = loud > 0.97 ? 0.97 / loud : 1
            limiter = needed < limiter ? needed : min(1, 1 - (1 - limiter) * release)
            if limiter < 0.999 { held = held || limiter < 0.9; l *= limiter; r *= limiter }
            mainLeft[index] = l; mainRight[index] = r
            peakLeft = max(peakLeft, abs(l)); peakRight = max(peakRight, abs(r))
            heardLeft[heardIndex] = l; heardRight[heardIndex] = r
            heardIndex = (heardIndex + 1) % MixEngine.heardCount
        }
        master = mix.master
        levels.left = max(peakLeft, levels.left * 0.9); levels.right = max(peakRight, levels.right * 0.9)
        levels.mic = micLevel
        levels.limiting = held
        tape?.write(left: mainLeft, right: mainRight, count: count)

        // The headphones: what is pre-listened, what the room hears, or both.
        let blend = min(max(mix.cueMix, 0), 1), volume = mix.cueVolume
        for index in 0..<count {
            cueLeft[index] = min(1, max(-1, (cueLeft[index] * (1 - blend) + mainLeft[index] * blend) * volume))
            cueRight[index] = min(1, max(-1, (cueRight[index] * (1 - blend) + mainRight[index] * blend) * volume))
        }
    }

    /// Brings the microphone to the rate of the mixer, and keeps close behind whoever writes it.
    private func readMicrophone(_ count: Int) {
        let microphoneRate = micRate
        let ratio = microphoneRate / sampleRate
        // More than a tenth of a second waiting: the voice would lag behind the mouth.
        if microphone.count > Int(microphoneRate * 0.1) { microphone.trim(to: Int(microphoneRate * 0.03)) }
        var one: Float = 0, two: Float = 0
        for index in 0..<count {
            micPhase += ratio
            while micPhase >= 1 {
                micPhase -= 1
                micHeld = micNext
                if microphone.read(left: &one, right: &two, count: 1) == 1 { micNext = (one, two) } else { micNext = (0, 0) }
            }
            let t = Float(micPhase)
            micLeft[index] = micHeld.0 + (micNext.0 - micHeld.0) * t
            micRight[index] = micHeld.1 + (micNext.1 - micHeld.1) * t
        }
    }
}

extension DeckCore {
    /// After a jump: the grains of a held pitch start from the new place.
    func load(position new: Double) {
        position = new
        stretching = false
    }
}

extension UnsafeMutablePointer where Pointee == os_unfair_lock {
    @inline(__always) func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(self)
        defer { os_unfair_lock_unlock(self) }
        return body()
    }
}
