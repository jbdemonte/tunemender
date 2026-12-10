import Foundation
import Darwin

/// How a pad plays: once, for as long as it is held, or round and round.
public enum PadMode: String, CaseIterable, Codable, Sendable {
    case oneShot, whileHeld, loop
}

/// Eight short sounds mixed into the room, after the crossfader and before the limiter.
///
/// The sound thread only reads what it needs: samples arrive through an atomic exchange of a reference,
/// and a press is a counter it compares with the one it saw last. Nothing here allocates or locks while
/// `mix` runs; every buffer is set aside in `init`, and replaced samples are let go only when the bank is.
public final class PadBank: @unchecked Sendable {
    public static let count = 8

    /// One sound, read by the sound thread and replaced from elsewhere. Held by the bank until it ends.
    private static func retained(_ samples: TrackSamples?) -> UnsafeMutableRawPointer? {
        samples.map { Unmanaged.passRetained($0).toOpaque() }
    }

    private static func modeCode(_ mode: PadMode) -> Int32 {
        switch mode {
        case .oneShot: return 0
        case .whileHeld: return 1
        case .loop: return 2
        }
    }

    private static func mode(_ code: Int32) -> PadMode {
        switch code {
        case 1: return .whileHeld
        case 2: return .loop
        default: return .oneShot
        }
    }

    /// What one pad is doing at this instant. Written and read by the sound thread alone.
    private struct Voice {
        var position = 0.0
        var playing = false
        /// Fading out: the sound is still read, so that a release does not click.
        var stopping = false
        var envelope: Float = 0
        var gain: Float = 0
        var seenTrigger: Int32 = 0
        var seenRelease: Int32 = 0
        var seenHalt: Int32 = 0
    }

    private let rate: Double
    /// One atomic reference per pad, to the `TrackSamples` being played.
    private let slots: UnsafeMutablePointer<UnsafeMutableRawPointer?>
    /// Written by whoever presses a pad, read by the sound thread.
    private let triggers: UnsafeMutablePointer<Int32>
    private let releases: UnsafeMutablePointer<Int32>
    private let halts: UnsafeMutablePointer<Int32>
    private let modes: UnsafeMutablePointer<Int32>
    private let volumes: UnsafeMutablePointer<Float>
    /// 1 while a pad is sounding, for the lights of the booth.
    private let sounding: UnsafeMutablePointer<Int32>
    private let voices: UnsafeMutablePointer<Voice>
    private let fade: Float
    /// Only the control side takes it, to keep the replaced references together.
    private let writing = NSLock()
    private var retired: [Unmanaged<TrackSamples>] = []

    public init(sampleRate: Double) {
        rate = sampleRate.isFinite && sampleRate >= 8_000 ? min(sampleRate, 384_000) : 44_100
        slots = .allocate(capacity: PadBank.count)
        slots.initialize(repeating: nil, count: PadBank.count)
        triggers = .allocate(capacity: PadBank.count)
        triggers.initialize(repeating: 0, count: PadBank.count)
        releases = .allocate(capacity: PadBank.count)
        releases.initialize(repeating: 0, count: PadBank.count)
        halts = .allocate(capacity: PadBank.count)
        halts.initialize(repeating: 0, count: PadBank.count)
        modes = .allocate(capacity: PadBank.count)
        modes.initialize(repeating: 0, count: PadBank.count)
        volumes = .allocate(capacity: PadBank.count)
        volumes.initialize(repeating: 1, count: PadBank.count)
        sounding = .allocate(capacity: PadBank.count)
        sounding.initialize(repeating: 0, count: PadBank.count)
        voices = .allocate(capacity: PadBank.count)
        voices.initialize(repeating: Voice(), count: PadBank.count)
        fade = Float(1 / (0.005 * rate))
    }

    deinit {
        var index = 0
        while index < PadBank.count {
            if let raw = slots[index] { Unmanaged<TrackSamples>.fromOpaque(raw).release() }
            index += 1
        }
        for sample in retired { sample.release() }
        slots.deallocate()
        triggers.deallocate()
        releases.deallocate()
        halts.deallocate()
        modes.deallocate()
        volumes.deallocate()
        sounding.deallocate()
        voices.deallocate()
    }

    // MARK: From the booth

    /// Hands a sound to a pad. The old one is kept alive until the bank ends, so that the sound thread
    /// can finish a block that was already reading it.
    public func setSamples(_ pad: Int, _ samples: TrackSamples?) {
        guard pad >= 0, pad < PadBank.count else { return }
        let new = PadBank.retained(samples)
        writing.lock()
        var old: UnsafeMutableRawPointer?
        var done = false
        while !done {
            let current = slots[pad]
            done = OSAtomicCompareAndSwapPtrBarrier(current, new, slots + pad)
            if done { old = current }
        }
        if let old { retired.append(Unmanaged<TrackSamples>.fromOpaque(old)) }
        writing.unlock()
    }

    public func setMode(_ pad: Int, _ mode: PadMode) {
        guard pad >= 0, pad < PadBank.count else { return }
        modes[pad] = PadBank.modeCode(mode)
    }

    public func mode(_ pad: Int) -> PadMode {
        guard pad >= 0, pad < PadBank.count else { return .oneShot }
        return PadBank.mode(modes[pad])
    }

    public func setVolume(_ pad: Int, _ volume: Float) {
        guard pad >= 0, pad < PadBank.count else { return }
        volumes[pad] = volume.isFinite ? min(1, max(0, volume)) : 0
    }

    public func volume(_ pad: Int) -> Float {
        guard pad >= 0, pad < PadBank.count else { return 0 }
        return volumes[pad]
    }

    /// A press: one shot and while held start from the beginning; loop starts or stops.
    public func trigger(_ pad: Int) {
        guard pad >= 0, pad < PadBank.count else { return }
        OSAtomicIncrement32Barrier(triggers + pad)
    }

    /// A release: only a pad in While held stops here.
    public func release(_ pad: Int) {
        guard pad >= 0, pad < PadBank.count else { return }
        OSAtomicIncrement32Barrier(releases + pad)
    }

    /// Stops a pad whatever its mode, fading out where it is.
    public func stop(_ pad: Int) {
        guard pad >= 0, pad < PadBank.count else { return }
        OSAtomicIncrement32Barrier(halts + pad)
    }

    /// True while the pad is heard: lit in the booth.
    public func isSounding(_ pad: Int) -> Bool {
        guard pad >= 0, pad < PadBank.count else { return false }
        return OSAtomicAdd32Barrier(0, sounding + pad) != 0
    }

    /// Silence every pad, as if the bank had just been made. Call it while nothing mixes.
    public func reset() {
        var index = 0
        while index < PadBank.count {
            voices[index] = Voice()
            triggers[index] = 0
            releases[index] = 0
            halts[index] = 0
            sounding[index] = 0
            index += 1
        }
    }

    // MARK: On the sound thread

    /// Adds the pads to a stereo block. No allocation, no lock: the buffers are all set aside already.
    public func mix(into left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var pad = 0
        while pad < PadBank.count {
            let trigger = OSAtomicAdd32Barrier(0, triggers + pad)
            let release = OSAtomicAdd32Barrier(0, releases + pad)
            let halt = OSAtomicAdd32Barrier(0, halts + pad)
            let mode = PadBank.mode(modes[pad])
            let volume = min(1, max(0, volumes[pad]))
            let raw = slots[pad]
            var samples: TrackSamples?
            if let raw { samples = Unmanaged<TrackSamples>.fromOpaque(raw).takeUnretainedValue() }
            var voice = voices[pad]

            if trigger != voice.seenTrigger {
                voice.seenTrigger = trigger
                switch mode {
                case .oneShot, .whileHeld:
                    voice.position = 0
                    voice.playing = true
                    voice.stopping = false
                    voice.gain = volume
                case .loop:
                    if voice.playing {
                        voice.playing = false
                        voice.stopping = true
                    } else {
                        voice.position = 0
                        voice.playing = true
                        voice.stopping = false
                        voice.gain = volume
                    }
                }
            }
            if release != voice.seenRelease {
                voice.seenRelease = release
                if mode == .whileHeld, voice.playing {
                    voice.playing = false
                    voice.stopping = true
                }
            }
            if halt != voice.seenHalt {
                voice.seenHalt = halt
                if voice.playing { voice.playing = false; voice.stopping = true }
            }

            guard let samples, voice.playing || (voice.stopping && voice.envelope > 0) else {
                // Nothing to read: the pad is back at rest, whatever it was doing.
                if samples == nil {
                    voice.position = 0
                    voice.playing = false
                    voice.stopping = false
                    voice.envelope = 0
                    voice.gain = 0
                }
                voices[pad] = voice
                sounding[pad] = 0
                pad += 1
                continue
            }

            let frames = samples.filled
            let step = samples.rate / rate
            var index = 0
            while index < count {
                let target: Float = voice.playing ? 1 : 0
                if voice.envelope < target {
                    voice.envelope = min(target, voice.envelope + fade)
                } else if voice.envelope > target {
                    voice.envelope = max(target, voice.envelope - fade)
                }
                if voice.gain < volume {
                    voice.gain = min(volume, voice.gain + fade)
                } else if voice.gain > volume {
                    voice.gain = max(volume, voice.gain - fade)
                }
                if voice.position >= Double(frames) {
                    if mode == .loop, frames > 0 {
                        voice.position.formTruncatingRemainder(dividingBy: Double(frames))
                    } else {
                        voice.playing = false
                        voice.stopping = true
                    }
                }
                var l: Float = 0, r: Float = 0
                if voice.position < Double(frames) { samples.read(voice.position, &l, &r) }
                let gain = voice.gain * voice.envelope
                left[index] += l * gain
                right[index] += r * gain
                voice.position += step
                if !voice.playing && voice.envelope == 0 { voice.stopping = false }
                if !voice.playing && voice.envelope == 0 { break }
                index += 1
            }
            // What is left of the block is silent for this pad.
            voices[pad] = voice
            sounding[pad] = voice.playing || voice.envelope > 0 ? Int32(1) : Int32(0)
            pad += 1
        }
    }
}
