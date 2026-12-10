import Foundation
import Accelerate

/// A key on the twelve-note circle and on the Camelot wheel.
public struct MusicalKey: Codable, Equatable, Sendable {
    /// C = 0, C sharp = 1.
    public let root: Int
    public let minor: Bool

    public init(_ root: Int, minor: Bool) {
        self.root = (root % 12 + 12) % 12
        self.minor = minor
    }

    /// The Camelot number of each major key, by root: C is 8B, G is 9B, and so on.
    private static let majorWheel = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
    public var number: Int { Self.majorWheel[transposedRoot(minor ? 3 : 0)] }
    /// The order of the wheel: 1A, 1B, 2A, 2B… for the sort of the music table.
    public var order: Int { 2 * number + (minor ? 0 : 1) }
    public var camelot: String { "\(number)\(minor ? "A" : "B")" }
    public var musical: String {
        ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"][transposedRoot(0)] + (minor ? "m" : "")
    }
    private func transposedRoot(_ shift: Int) -> Int { ((root % 12 + shift % 12) % 12 + 12) % 12 }
    public func shifted(_ semitones: Int) -> Self { Self(transposedRoot(semitones), minor: minor) }

    /// Same key, a neighbour on the wheel of the same mode, or the same number in the other mode.
    public func compatible(with other: Self) -> Bool {
        let distance = abs(number - other.number)
        return distance == 0 || minor == other.minor && (distance == 1 || distance == 11)
    }

    /// The smallest shift of at most two semitones that makes this key compatible with `other`.
    public func match(_ other: Self) -> Int? { [0, -1, 1, -2, 2].first { shifted($0).compatible(with: other) } }
}

public enum KeyFinder {
    public struct Result: Equatable, Codable, Sendable {
        public var key: MusicalKey?
        public var confidence: Double
        public init(key: MusicalKey?, confidence: Double) { self.key = key; self.confidence = confidence }
    }

    /// The key of a deck as it is heard: the key of the track, moved by the key shift, and by the
    /// tempo too when the pitch is not kept. A tempo raised by 6 % is one semitone higher.
    public static func effective(_ key: MusicalKey, keyShift: Double, keylock: Bool, tempo: Double) -> MusicalKey {
        let pitch = keyShift + (keylock ? 0 : 12 * log2(max(0.01, tempo.isFinite ? tempo : 1)))
        return key.shifted(Int(pitch.rounded()))
    }

    /// The strongest peaks of a Hann-windowed spectrum vote for pitch classes; peaks below 250 Hz
    /// vote a second time, so that the bass settles which note is the root. The fractional part of
    /// all their pitches gives the tuning shared by the windows.
    ///
    /// `mono` is read at about 11 kHz and is at most the first four minutes of the track.
    public static func detect(mono: [Float], sampleRate: Double) -> Result {
        let unknown = Result(key: nil, confidence: 0)
        let size = 8192, half = size / 2
        guard sampleRate.isFinite, (4000...192_000).contains(sampleRate),
              mono.count >= size, let plan = vDSP_create_fftsetup(13, FFTRadix(kFFTRadix2)) else { return unknown }
        defer { vDSP_destroy_fftsetup(plan) }
        var window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        var frame = window
        var real = [Float](repeating: 0, count: half), imag = real, power = real
        // A one-cent histogram preserves the tuning until all the windows have voted.
        var pitches = [Double](repeating: 0, count: 1200)
        var bassPitches = [Double](repeating: 0, count: 1200)
        let first = max(2, Int(45 * Double(size) / sampleRate))
        let last = min(half - 2, Int(3600 * Double(size) / sampleRate))
        let bass = Double(size) / sampleRate * 250
        let limit = min(mono.count, Int(sampleRate * 240))
        var read = 0
        mono.withUnsafeBufferPointer { input in
            guard let base = input.baseAddress else { return }
            while read + size <= limit {
                vDSP_vmul(base + read, 1, window, 1, &frame, 1, vDSP_Length(size))
                frame.withUnsafeBufferPointer { samples in
                    guard let complex = samples.baseAddress?.withMemoryRebound(to: DSPComplex.self, capacity: half, { $0 }) else { return }
                    real.withUnsafeMutableBufferPointer { re in
                        imag.withUnsafeMutableBufferPointer { im in
                            var spectrum = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                            vDSP_ctoz(complex, 2, &spectrum, 1, vDSP_Length(half))
                            vDSP_fft_zrip(plan, &spectrum, 1, 13, FFTDirection(FFT_FORWARD))
                            vDSP_zvmags(&spectrum, 1, &power, 1, vDSP_Length(half))
                        }
                    }
                }
                var peak: Float = 0
                power.withUnsafeBufferPointer { vDSP_maxv($0.baseAddress! + first, 1, &peak, vDSP_Length(last - first + 1)) }
                guard peak > 0.001 else { read += size / 2; continue }
                for bin in first...last where power[bin] > peak * 0.015 && power[bin] > power[bin - 1] && power[bin] >= power[bin + 1] {
                    let a = log(max(power[bin - 1], 1e-20)), b = log(power[bin]), c = log(max(power[bin + 1], 1e-20))
                    let bend = a - 2 * b + c
                    let offset = bend == 0 ? 0 : min(0.5, max(-0.5, 0.5 * (a - c) / bend))
                    let hz = (Double(bin) + Double(offset)) * sampleRate / Double(size)
                    let cents = Int(((69 + 12 * log2(hz / 440)) * 100).rounded())
                    let slot = (cents % 1200 + 1200) % 1200
                    let weight = Double(power[bin].squareRoot())
                    pitches[slot] += weight
                    if Double(bin) < bass { bassPitches[slot] += weight }
                }
                // Half-overlapping windows: a little more to vote with, at about a second each.
                read += size / 2
            }
        }

        var x = 0.0, y = 0.0, total = 0.0
        for (i, weight) in pitches.enumerated() {
            let angle = Double(i % 100) * .pi / 50
            x += cos(angle) * weight; y += sin(angle) * weight; total += weight
        }
        // Silence, and sound with no stable tuning (noise): there is no key to be found.
        guard total > 0, hypot(x, y) > 0.25 * total else { return unknown }
        let tuning = atan2(y, x) / .pi * 50
        var chroma = [Double](repeating: 0, count: 12)
        for (i, weight) in pitches.enumerated() {
            chroma[(Int(((Double(i) - tuning) / 100).rounded()) % 12 + 12) % 12] += weight
        }
        // The bass tells the root when the chord alone could be the relative minor or major.
        for (i, weight) in bassPitches.enumerated() {
            chroma[(Int(((Double(i) - tuning) / 100).rounded()) % 12 + 12) % 12] += weight
        }

        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        let mean = chroma.reduce(0, +) / 12
        let norm = sqrt(chroma.reduce(0) { $0 + pow($1 - mean, 2) })
        // A chroma spread evenly over the twelve notes says nothing: it is silence as far as a key goes.
        guard norm > chroma.reduce(0, +) * 0.10 else { return unknown }
        var best = -2.0, second = -2.0, winner = MusicalKey(0, minor: false)
        for isMinor in [false, true] {
            let profile = isMinor ? minor : major
            let average = profile.reduce(0, +) / 12
            let scale = sqrt(profile.reduce(0) { $0 + pow($1 - average, 2) }) * norm
            guard scale > 0 else { continue }
            for root in 0..<12 {
                let score = (0..<12).reduce(0.0) { $0 + (profile[$1] - average) * (chroma[($1 + root) % 12] - mean) } / scale
                if score > best {
                    second = best
                    best = score
                    winner = MusicalKey(root, minor: isMinor)
                } else { second = max(second, score) }
            }
        }
        // Below this margin the two best keys are too close: the answer is not known.
        let margin = min(1, max(0, best - second))
        guard best >= 0.5, margin >= 0.01 else { return unknown }
        return Result(key: winner, confidence: margin)
    }
}
