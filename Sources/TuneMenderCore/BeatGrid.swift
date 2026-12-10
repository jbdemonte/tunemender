import Foundation
import Accelerate

/// Where the beats of a track fall: its tempo and the time of one beat.
public struct BeatGrid: Codable, Equatable, Sendable {
    /// Beats per minute, above zero.
    public var bpm: Double
    /// Seconds of the first beat: at least 0 and less than one period.
    public var first: Double

    /// `first` may be any beat of the track: it is wrapped into the first period.
    /// A tempo that is not above zero would put every beat at the same time, so it is taken as 120.
    public init(bpm: Double, first: Double) {
        let tempo = bpm.isFinite && bpm > 0 ? bpm : 120
        self.bpm = tempo
        self.first = Self.wrap(first, period: 60 / tempo)
    }

    private enum CodingKeys: String, CodingKey { case bpm, first }

    /// A stored grid goes through the same checks as a new one, so a damaged file cannot bring back a zero tempo.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(bpm: try values.decode(Double.self, forKey: .bpm), first: try values.decode(Double.self, forKey: .first))
    }

    /// Seconds between two beats.
    public var period: Double { 60 / bpm }

    /// Fractional index of the beat at that time: 0 at `first`, 1.5 halfway between the second and third beats.
    public func beat(at seconds: Double) -> Double { (seconds - first) / period }

    public func time(ofBeat index: Double) -> Double { first + index * period }

    /// Time of the beat nearest to `seconds`, never before the start of the track.
    public func nearest(to seconds: Double) -> Double {
        time(ofBeat: max(beat(at: seconds).rounded(), earliestBeat))
    }

    /// Time of the beat at or just before `seconds`; before the first beat, the first beat.
    public func previous(before seconds: Double) -> Double {
        // A time computed from a beat can land a hair before it: the tolerance keeps it on that beat, not the one before.
        time(ofBeat: max((beat(at: seconds) + 1e-9).rounded(.down), earliestBeat))
    }

    /// Twice the tempo: the beats stay where they were and one more falls halfway between each pair.
    public func doubled() -> BeatGrid { BeatGrid(bpm: bpm * 2, first: first) }

    /// Half the tempo: every other beat, starting from the first.
    public func halved() -> BeatGrid { BeatGrid(bpm: bpm / 2, first: first) }

    /// The same tempo with every beat moved by `seconds`.
    public func shifted(by seconds: Double) -> BeatGrid { BeatGrid(bpm: bpm, first: first + seconds) }

    /// `beats` beats from the beat nearest to `seconds`, never before the first beat nor after
    /// the last one of a track that lasts `duration`: a jump always lands on the grid.
    public func jump(from seconds: Double, by beats: Double, within duration: Double) -> Double {
        let here = beat(at: seconds).rounded()
        // Without a length there is no end to run into.
        guard duration.isFinite, duration > 0 else { return time(ofBeat: max(here + beats, earliestBeat)) }
        let last = beat(at: max(0, duration - 1e-6)).rounded(.down)
        return time(ofBeat: min(max(here + beats, earliestBeat), max(earliestBeat, last)))
    }

    /// The playback rate that brings a track at `bpm` to `target`, folding by 2 so that the result is
    /// the closest to 1 (a 70 BPM track meets a 140 BPM one at rate 1, not 2). 1 when either is <= 0.
    public static func rate(from bpm: Double, to target: Double) -> Double {
        guard bpm.isFinite, target.isFinite, bpm > 0, target > 0 else { return 1 }
        let ratio = target / bpm
        // Closeness is measured in octaves, as the ear hears a change of speed: 1.4 stays 1.4 rather than becoming 0.7.
        return ratio / pow(2, log2(ratio).rounded())
    }

    /// Index of the earliest beat not before the start of the track: 0 unless `first` was set out of its range.
    private var earliestBeat: Double { (-first / period).rounded(.up) }

    private static func wrap(_ seconds: Double, period: Double) -> Double {
        guard seconds.isFinite, period.isFinite, period > 0 else { return 0 }
        var result = seconds.truncatingRemainder(dividingBy: period)
        if result < 0 { result += period }
        // Adding the period to a remainder a hair below zero can round up to the period itself.
        return result < period ? result : 0
    }
}

// MARK: - Detection

extension BeatGrid {
    /// The onset envelope is read every 5 ms: fine enough to place a beat well within what the ear hears as on time.
    private static let framesPerSecond = 200.0
    /// Shorter clips hold too few beats to tell a steady pulse from chance.
    private static let shortestClip = 8.0
    /// Correlations are read up to this many seconds apart: enough beats to sharpen the tempo, few enough that a slight drift still lines up.
    private static let longestLag = 8.0
    /// Loudness is compared in logarithmic steps above a floor this far below the average level,
    /// so a quiet passage still shows its hits while the tail of a decaying one does not count.
    private static let floorRatio = 1e-3
    /// Below this correlation the envelope has no steady pulse: noise scores near 0, a click track near 1.
    private static let minimumStrength = 0.1
    /// Tempi an octave apart scoring within this fraction of each other are taken as equally likely.
    private static let octaveTolerance = 0.15
    /// When octaves tie, the tempo DJs usually count in: 140 rather than 70, but also 90 rather than 180.
    private static let usualTempi = 90.0...150.0

    /// The tempo and the phase of `mono` (samples -1...1 at `sampleRate`), or nil when no steady beat is found
    /// (silence, noise, less than ~8 s). Tempo is looked for in `range` BPM.
    public static func detect(mono: [Float], sampleRate: Double, range: ClosedRange<Double> = 60...200) -> BeatGrid? {
        guard sampleRate.isFinite, sampleRate >= 4000, range.lowerBound > 0, range.upperBound.isFinite,
              Double(mono.count) >= shortestClip * sampleRate else { return nil }
        let hop = max(1, Int((sampleRate / framesPerSecond).rounded()))
        let frameSeconds = Double(hop) / sampleRate
        guard let envelopes = onsetEnvelopes(mono, sampleRate: sampleRate, hop: hop),
              let lag = tempoLag(envelopes.onsets, frameSeconds: frameSeconds, range: range),
              let alignment = align(envelopes, lag: lag) else { return nil }
        let period = alignment.period * frameSeconds
        // An onset is counted in the frame its attack falls in, whatever the band: the middle of that frame
        // is the best guess of when, within a couple of milliseconds on clicks and kicks.
        let beat = (alignment.beat + 0.5) * frameSeconds
        return BeatGrid(bpm: 60 / period, first: beat)
    }

    // MARK: Onsets

    /// One band of the filter bank the onsets are read in.
    private struct Band {
        var low: Double?
        var high: Double?
        /// Frames the energy is summed over: a bass note needs a few cycles before its level stops rippling.
        var window: Int
        /// Whether a kick would show here.
        var bass = false
    }

    /// Kick, low and high mid, presence and cymbals each get their own band,
    /// so a hit stands out in its band even when another one is busy.
    private static let bands = [
        Band(low: nil, high: 150, window: 4, bass: true),
        Band(low: 150, high: 500, window: 2, bass: true),
        Band(low: 500, high: 2000, window: 1),
        Band(low: 2000, high: 6000, window: 1),
        Band(low: 6000, high: nil, window: 1),
    ]

    /// Two readings, frame by frame, of how much louder the sound gets.
    private struct Envelopes {
        /// Rise in level, in logarithmic steps summed over the bands and lightly smoothed: every hit counts, however quiet.
        var onsets: [Float]
        /// Rise in amplitude of the bass: the kick outweighs a hat or a bass note between two kicks.
        var bass: [Float]
    }

    /// Nil for silence.
    private static func onsetEnvelopes(_ samples: [Float], sampleRate: Double, hop: Int) -> Envelopes? {
        var mono = samples
        let frames = mono.count / hop
        guard frames > 8 else { return nil }
        var energy = sumOfSquares(mono, count: frames * hop)
        if !energy.isFinite {
            mono = mono.map { $0.isFinite ? max(-1, min(1, $0)) : 0 }
            energy = sumOfSquares(mono, count: frames * hop)
        }
        // Below -80 dBFS on average there is nothing to hear.
        guard energy / Double(frames * hop) > 1e-8 else { return nil }
        let floorPerFrame = energy / Double(frames) * floorRatio
        let limit = sampleRate * 0.45
        var flux = [Float](repeating: 0, count: frames)
        var bass = [Float](repeating: 0, count: frames)
        for band in bands {
            if let low = band.low, low >= limit { continue }
            var sections: [Double] = []
            if let low = band.low { sections += butterworth(lowPass: false, cutoff: low, sampleRate: sampleRate) }
            if let high = band.high, high < limit { sections += butterworth(lowPass: true, cutoff: high, sampleRate: sampleRate) }
            let energies = bandEnergies(mono, sections: sections, hop: hop, frames: frames)
            let floor = floorPerFrame * Double(band.window)
            var previousLevel = log(floor), previousAmplitude = 0.0
            for frame in 0..<frames {
                var sum = 0.0
                for back in 0..<min(band.window, frame + 1) { sum += energies[frame - back] }
                let level = log(sum + floor)
                flux[frame] += Float(max(0, level - previousLevel))
                previousLevel = level
                if band.bass {
                    let amplitude = (sum / Double(band.window)).squareRoot()
                    bass[frame] += Float(max(0, amplitude - previousAmplitude))
                    previousAmplitude = amplitude
                }
            }
        }
        return Envelopes(onsets: smoothed(flux), bass: bass)
    }

    private static func sumOfSquares(_ samples: [Float], count: Int) -> Double {
        var result: Float = 0
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            vDSP_svesq(base, 1, &result, vDSP_Length(min(count, buffer.count)))
        }
        return Double(result)
    }

    /// Second-order Butterworth section, normalised for vDSP: b0, b1, b2, a1, a2.
    private static func butterworth(lowPass: Bool, cutoff: Double, sampleRate: Double) -> [Double] {
        let omega = 2 * Double.pi * cutoff / sampleRate
        let cosine = cos(omega), alpha = sin(omega) / 2.squareRoot()
        let scale = 1 + alpha
        let b0 = (lowPass ? 1 - cosine : 1 + cosine) / 2
        let b1 = lowPass ? 1 - cosine : -(1 + cosine)
        return [b0 / scale, b1 / scale, b0 / scale, -2 * cosine / scale, (1 - alpha) / scale]
    }

    /// Energy of each frame of `samples` once filtered by `sections`, worked through in chunks so a whole track never needs a second copy.
    private static func bandEnergies(_ samples: [Float], sections: [Double], hop: Int, frames: Int) -> [Double] {
        var energies = [Double](repeating: 0, count: frames)
        let sectionCount = sections.count / 5
        let setup = sectionCount > 0 ? vDSP_biquad_CreateSetup(sections, vDSP_Length(sectionCount)) : nil
        defer { if let setup { vDSP_biquad_DestroySetup(setup) } }
        var delay = [Float](repeating: 0, count: 2 * sectionCount + 2)
        let chunkFrames = 512
        var filtered = [Float](repeating: 0, count: chunkFrames * hop)
        samples.withUnsafeBufferPointer { input in
            filtered.withUnsafeMutableBufferPointer { output in
                guard let source = input.baseAddress, let target = output.baseAddress else { return }
                var frame = 0
                while frame < frames {
                    let count = min(chunkFrames, frames - frame)
                    let start = source + frame * hop
                    var read = UnsafePointer(start)
                    if let setup {
                        vDSP_biquad(setup, &delay, start, 1, target, 1, vDSP_Length(count * hop))
                        read = UnsafePointer(target)
                    }
                    for index in 0..<count {
                        var sum: Float = 0
                        vDSP_svesq(read + index * hop, 1, &sum, vDSP_Length(hop))
                        energies[frame + index] = Double(sum)
                    }
                    frame += count
                }
            }
        }
        return energies
    }

    /// A short bell-shaped blur: symmetric, so it rounds off the jitter of single frames without moving the peaks.
    private static func smoothed(_ values: [Float]) -> [Float] {
        let weights: [Float] = [1, 4, 6, 4, 1].map { $0 / 16 }
        var result = [Float](repeating: 0, count: values.count)
        for index in values.indices {
            var sum: Float = 0
            for (offset, weight) in weights.enumerated() {
                let source = index + offset - 2
                if source >= 0, source < values.count { sum += weight * values[source] }
            }
            result[index] = sum
        }
        return result
    }

    // MARK: Tempo

    /// The beat period in frames, or nil when the envelope repeats too weakly to call it a beat.
    private static func tempoLag(_ envelope: [Float], frameSeconds: Double, range: ClosedRange<Double>) -> Double? {
        let shortest = 60 / range.upperBound / frameSeconds
        let longest = 60 / range.lowerBound / frameSeconds
        let span = min(longestLag / frameSeconds, Double(envelope.count) / 2)
        guard shortest >= 2, longest < span, let correlations = autocorrelation(envelope, longestLag: Int(span) + 2) else { return nil }

        func correlation(at lag: Double) -> Double {
            let index = Int(lag), fraction = lag - Double(index)
            guard index >= 0, index + 1 < correlations.count else { return 0 }
            return correlations[index] * (1 - fraction) + correlations[index + 1] * fraction
        }
        // A true period repeats at each of its multiples; averaging them sharpens the peak
        // and sinks the tempi whose multiples fall between the beats.
        func score(_ lag: Double) -> Double {
            let multiples = max(1, Int(span / lag))
            var total = 0.0
            for multiple in 1...multiples { total += correlation(at: Double(multiple) * lag) }
            return total / Double(multiples)
        }

        var best = shortest, bestScore = -Double.infinity
        func consider(_ lag: Double) {
            let value = score(lag)
            if value > bestScore { best = lag; bestScore = value }
        }
        var lag = shortest
        while lag <= longest { consider(lag); lag += 0.05 }
        let coarse = best
        for step in -30...30 { consider(coarse + Double(step) * 0.002) }

        // Half the tempo repeats as well as the tempo itself, and a beat with strong off-beats nearly as well at double:
        // among the octaves that score alike, take the usual DJ tempo, else the fastest.
        let octaves = (-3...3).map { best * pow(2, Double($0)) }.filter { $0 >= shortest * 0.995 && $0 <= longest * 1.005 }
        let scored = octaves.map { (lag: $0, score: score($0)) }
        let top = scored.map(\.score).max() ?? bestScore
        let likely = scored.filter { $0.score >= top * (1 - octaveTolerance) }
        let usual = likely.first { usualTempi.contains(60 / ($0.lag * frameSeconds)) }
        guard let chosen = usual ?? likely.min(by: { $0.lag < $1.lag }), chosen.score >= minimumStrength else { return nil }
        return chosen.lag
    }

    /// Correlation of the envelope with itself at each lag, 1 at lag 0; nil for a flat envelope.
    private static func autocorrelation(_ envelope: [Float], longestLag: Int) -> [Double]? {
        let count = envelope.count
        var mean: Float = 0
        vDSP_meanv(envelope, 1, &mean, vDSP_Length(count))
        // Without its mean, the envelope correlates only where onsets line up, not merely because it is positive.
        let centred = envelope.map { $0 - mean }
        var result = [Double](repeating: 0, count: min(longestLag, count - 1) + 1)
        centred.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            for lag in result.indices {
                var dot: Float = 0
                vDSP_dotpr(base, 1, base + lag, 1, &dot, vDSP_Length(count - lag))
                // Averaged over the overlap, so long lags are not penalised for having fewer frames.
                result[lag] = Double(dot) / Double(count - lag)
            }
        }
        guard let zero = result.first, zero > 0 else { return nil }
        return result.map { $0 / zero }
    }

    // MARK: Phase

    /// A period and the time of one beat, both in frames, with how many onsets they line up.
    private struct Fit {
        var period: Double
        var beat: Double
        var score = -Double.infinity
    }

    /// The period and the time of one beat, both in frames, that line the most onsets up.
    /// The beat is looked for near the middle of the clip, so that a small error on the period
    /// spreads evenly to both ends instead of piling up at one.
    private static func align(_ envelopes: Envelopes, lag: Double) -> Fit? {
        let envelope = envelopes.onsets
        let middle = Double(envelope.count) / 2
        // Beats counted on each side of the middle, leaving room for the period and the beat to move.
        let reach = Int((middle - lag - 10) / (lag * 1.004)) - 1
        guard reach >= 2 else { return nil }

        func comb(_ period: Double, _ beat: Double) -> Double {
            var total: Float = 0
            for index in -reach...reach { total += sample(envelope, at: beat + Double(index) * period) }
            return Double(total)
        }
        func refined(_ start: Fit, periods: ClosedRange<Int> = 0...0, periodStep: Double = 0, beats: ClosedRange<Int>, beatStep: Double) -> Fit {
            var best = start
            for periodIndex in periods {
                let period = start.period * (1 + Double(periodIndex) * periodStep)
                for beatIndex in beats {
                    let beat = start.beat + Double(beatIndex) * beatStep
                    let score = comb(period, beat)
                    if score > best.score { best = Fit(period: period, beat: beat, score: score) }
                }
            }
            return best
        }
        // The beat over a whole period, then period and beat together, coarse then fine:
        // the period to a hundred-thousandth, the beat to a quarter of a millisecond.
        var fit = refined(Fit(period: lag, beat: middle), beats: Int(-lag * 2)...Int(lag * 2), beatStep: 0.25)
        fit = refined(fit, periods: -30...30, periodStep: 1e-4, beats: -16...16, beatStep: 0.25)
        fit = refined(fit, periods: -10...10, periodStep: 1e-5, beats: -5...5, beatStep: 0.05)

        // The onsets that line up best may be off-beats: a hat, or a bass note between two kicks.
        // The beat moves to another quarter of the period only where the bass rises clearly more.
        func bassRise(at beat: Double) -> Float {
            var total: Float = 0
            for index in -reach...reach {
                let frame = Int((beat + Double(index) * fit.period).rounded())
                // The bass level is summed over a few frames, so its rise trails the attack by as many.
                for offset in -2...6 where frame + offset >= 0 && frame + offset < envelopes.bass.count {
                    total += envelopes.bass[frame + offset]
                }
            }
            return total
        }
        let onBeat = bassRise(at: fit.beat)
        var chosen = fit, strongest = onBeat
        for quarter in 1...3 {
            var guess = fit.beat + Double(quarter) * fit.period / 4
            if guess > middle + fit.period / 2 { guess -= fit.period }
            // Settle on the onset nearest to that quarter, as the first beat was.
            var candidate = refined(Fit(period: fit.period, beat: guess), beats: -8...8, beatStep: 0.25)
            candidate = refined(candidate, beats: -5...5, beatStep: 0.05)
            let rise = bassRise(at: candidate.beat)
            if candidate.score >= fit.score * 0.3, rise > onBeat * 1.25, rise > strongest {
                chosen = candidate
                strongest = rise
            }
        }
        return chosen
    }

    /// The envelope between frames, read on a straight line; 0 outside.
    private static func sample(_ envelope: [Float], at position: Double) -> Float {
        let index = Int(position.rounded(.down))
        guard index >= 0, index + 1 < envelope.count else { return 0 }
        let fraction = Float(position - Double(index))
        return envelope[index] * (1 - fraction) + envelope[index + 1] * fraction
    }
}
