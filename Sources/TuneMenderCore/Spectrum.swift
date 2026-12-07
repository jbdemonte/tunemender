import Foundation
import Accelerate

/// What a slice of sound looks like: its level in bands of frequency, for the visualisations.
public final class Spectrum {
    public let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]

    /// `size` samples are analysed at a time; it is rounded down to a power of two.
    public init(size: Int = 2048) {
        let power = max(6, Int(log2(Double(max(size, 64)))))
        self.size = 1 << power
        log2n = vDSP_Length(power)
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: self.size)
        vDSP_hann_window(&window, vDSP_Length(self.size), Int32(vDSP_HANN_DENORM))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// The amplitude of each frequency bin, from 0 Hz to half the sample rate: 1 is a full-scale sine.
    public func magnitudes(_ samples: [Float]) -> [Float] {
        var input = [Float](repeating: 0, count: size)
        let count = min(size, samples.count)
        guard count > 0 else { return [Float](repeating: 0, count: size / 2) }
        vDSP_vmul(samples, 1, window, 1, &input, 1, vDSP_Length(count))
        let half = size / 2
        var real = [Float](repeating: 0, count: half), imaginary = [Float](repeating: 0, count: half)
        var result = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                input.withUnsafeBufferPointer { pointer in
                    pointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &result, 1, vDSP_Length(half))
            }
        }
        // The transform doubles and the window halves a sine of amplitude 1 spread over size / 2: back to 1.
        var scale = 2 / Float(size)
        vDSP_vsmul(result, 1, &scale, &result, 1, vDSP_Length(half))
        return result
    }

    /// `count` bands from 40 Hz to 16 kHz, evenly spaced to the ear, each between 0 (silence) and 1 (loud).
    public func bands(_ samples: [Float], sampleRate: Double, count: Int) -> [Float] {
        guard count > 0, sampleRate > 0 else { return [] }
        let bins = magnitudes(samples)
        let low = 40.0, high = min(16_000.0, sampleRate / 2)
        let width = sampleRate / Double(size)
        var result = [Float](repeating: 0, count: count)
        for band in 0..<count {
            let from = low * pow(high / low, Double(band) / Double(count))
            let to = low * pow(high / low, Double(band + 1) / Double(count))
            let first = min(bins.count - 1, max(1, Int((from / width).rounded(.down))))
            let last = min(bins.count - 1, max(first, Int((to / width).rounded(.up)) - 1))
            var peak: Float = 0
            for bin in first...last { peak = max(peak, bins[bin]) }
            guard peak > 0 else { continue }
            // Music gets quieter as it gets higher: three decibels an octave are given back, so that
            // the right of the picture moves as much as the left.
            let centre = (from * to).squareRoot()
            let decibels = 20 * log10(Double(peak)) + 3 * log2(centre / 1000)
            result[band] = Float(min(1, max(0, (decibels + 72) / 60)))
        }
        return result
    }

    public static func bands(_ samples: [Float], sampleRate: Double, count: Int) -> [Float] {
        Spectrum(size: samples.count).bands(samples, sampleRate: sampleRate, count: count)
    }

    /// Bands that rise at once and fall slowly, with peaks that hold and then drop: what the eye follows.
    public struct Smoother: Sendable {
        public private(set) var values: [Float]
        public private(set) var peaks: [Float]
        private var held: [Float]
        /// Units a second.
        public var fall: Float = 1.6
        public var peakFall: Float = 0.45
        public var hold: Float = 0.35

        public init(count: Int) {
            values = [Float](repeating: 0, count: count)
            peaks = values
            held = values
        }

        public mutating func update(_ bands: [Float], elapsed: Float) {
            let step = max(0, elapsed)
            for index in values.indices {
                let new = index < bands.count ? bands[index] : 0
                values[index] = max(new, values[index] - fall * step)
                if values[index] >= peaks[index] {
                    peaks[index] = values[index]
                    held[index] = hold
                } else if held[index] > 0 {
                    held[index] -= step
                } else {
                    peaks[index] = max(values[index], peaks[index] - peakFall * step)
                }
            }
        }
    }

    /// A pulse at each attack of the low end: 1 on the beat, falling to 0 in a fraction of a second.
    public struct Beat: Sendable {
        public private(set) var pulse: Float = 0
        private var average: Float = 0
        private var rest: Float = 0

        public init() {}

        public mutating func update(bass: Float, elapsed: Float) {
            let step = max(0, elapsed)
            rest -= step
            pulse *= exp(-6 * step)
            if bass > 0.12, bass > average * 1.3 + 0.02, rest <= 0 {
                pulse = 1
                rest = 0.18
            }
            average += (bass - average) * min(1, step * 2.5)
        }
    }

    /// How loud a slice of sound is, from 0 to 1: the law of the level handed to the scenes.
    public static func loudness(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var square: Float = 0
        for sample in samples { square += sample * sample }
        return min(1, (square / Float(samples.count)).squareRoot() * 3.2)
    }

    /// The level of each of the two channels, for meters: one that follows the sound as the level of the
    /// whole does, and its crest, which rises at once and comes down slowly.
    public struct Channels: Sendable {
        public private(set) var left: Float = 0, right: Float = 0
        public private(set) var peakLeft: Float = 0, peakRight: Float = 0
        /// The seconds a crest takes to come down from 1 to 0.
        public static let release: Float = 1.5

        public init() {}

        /// `left` and `right` are the samples heard now; empty, or nil, is silence.
        public mutating func update(left heardLeft: [Float], right heardRight: [Float], elapsed: Float) {
            let step = max(0, elapsed)
            let rise = min(1, step * 18), fall = min(1, step * 4), drop = step / Channels.release
            func follow(_ level: inout Float, _ crest: inout Float, _ samples: [Float]) {
                let loud = Spectrum.loudness(samples)
                level += (loud - level) * (loud > level ? rise : fall)
                crest = max(loud, crest - drop, 0)
            }
            follow(&left, &peakLeft, heardLeft)
            follow(&right, &peakRight, heardRight)
        }
    }
}

/// The outline of a whole track: its loudest sample in each of a number of slices.
public enum Waveform {
    public static func peaks(_ samples: [Float], buckets: Int) -> [Float] {
        var gatherer = Gatherer(frames: samples.count, buckets: buckets)
        gatherer.add(samples)
        return gatherer.peaks
    }

    /// Gathers the outline block after block, for a file read in pieces.
    public struct Gatherer: Sendable {
        public private(set) var peaks: [Float]
        private var squares: [Float]
        private var counts: [Int]
        private let frames: Int
        private var seen = 0

        /// How loud each slice is on the whole (its root mean square): a track mastered loud has all its
        /// peaks at the top, and only this shows where it breathes.
        public var loudness: [Float] {
            zip(squares, counts).map { $1 > 0 ? ($0 / Float($1)).squareRoot() : 0 }
        }

        /// A track shorter than `buckets` samples gets one slice a sample.
        public init(frames: Int, buckets: Int) {
            self.frames = max(0, frames)
            peaks = [Float](repeating: 0, count: max(0, min(buckets, max(0, frames))))
            squares = peaks
            counts = [Int](repeating: 0, count: peaks.count)
        }

        public mutating func add(_ block: [Float]) {
            guard !peaks.isEmpty else { return }
            for sample in block {
                guard seen < frames else { return }
                let slice = min(peaks.count - 1, seen * peaks.count / frames)
                let level = min(1, abs(sample))
                if level > peaks[slice] { peaks[slice] = level }
                squares[slice] += level * level
                counts[slice] += 1
                seen += 1
            }
        }
    }
}
