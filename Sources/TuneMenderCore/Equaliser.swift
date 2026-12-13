import Foundation

/// One parametric filter, in hertz, decibels and octaves.
public struct EqualiserBand: Equatable, Sendable {
    public let frequency: Double
    public let gain: Double
    public let bandwidth: Double
}

/// A ten-band equaliser, with presets, kept from one launch to the next.
public struct Equaliser: Codable, Equatable, Sendable {
    /// The centre of each band, in hertz.
    public static let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    /// The most a band is raised or lowered, in decibels.
    public static let range: Double = 12
    /// Where the equaliser is kept in the defaults.
    private static let key = "playerEqualiser"

    public var enabled: Bool
    /// Ten values, each within `-range...range`. A value set from outside is brought back in.
    public var gains: [Double] {
        didSet { gains = Equaliser.fitted(gains) }
    }
    /// A level given back to the whole signal, in decibels, within `-range...range`.
    /// It is set by hand and belongs to no preset.
    public var preamp: Double {
        didSet { preamp = min(max(preamp, -Self.range), Self.range) }
    }

    public init(enabled: Bool = false, gains: [Double] = Array(repeating: 0, count: 10), preamp: Double = 0) {
        self.enabled = enabled
        self.gains = Equaliser.fitted(gains)
        self.preamp = min(max(preamp, -Equaliser.range), Equaliser.range)
    }

    /// Exactly ten values, each within the range: taken short and completed with silence, cut long.
    static func fitted(_ gains: [Double]) -> [Double] {
        var values = Array(gains.prefix(Self.frequencies.count))
        if values.count < Self.frequencies.count {
            values += Array(repeating: 0, count: Self.frequencies.count - values.count)
        }
        return values.map { min(max($0, -Self.range), Self.range) }
    }

    /// What the whole signal is lowered by so that no band pushes it over full scale: minus the
    /// highest positive gain, 0 when no band is raised.
    public var headroom: Double {
        let highest = gains.max() ?? 0
        return highest > 0 ? -highest : 0
    }

    /// True when every band is at 0.
    public var isFlat: Bool { gains.allSatisfy { $0 == 0 } }

    /// True when the whole equaliser changes nothing: no band raised or lowered, and no preamp.
    public var isNeutral: Bool { isFlat && preamp == 0 }

    /// Settings shared by the player's and the booth's audio units.
    public var bands: [EqualiserBand] {
        zip(Self.frequencies, gains).map { EqualiserBand(frequency: $0, gain: $1, bandwidth: 1) }
    }
    public var globalGain: Double { headroom + preamp }
    public var bypassed: Bool { !enabled || isNeutral }

    /// What the ten bands do to a frequency, in decibels: the curve the panel draws. Each band is the
    /// peaking filter of one octave the engine plays it with. The preamp and the headroom move the
    /// whole curve and are left out.
    public func response(at frequency: Double, sampleRate: Double = 48_000) -> Double {
        guard frequency > 0, frequency < sampleRate / 2 else { return 0 }
        var total = 0.0
        let w = 2 * Double.pi * frequency / sampleRate
        for (centre, gain) in zip(Self.frequencies, gains) where gain != 0 && centre < sampleRate / 2 {
            total += Peak(centre: centre, gain: gain, sampleRate: sampleRate).response(at: w)
        }
        return total
    }

    /// Samples the same response at equal intervals on a logarithmic frequency scale.
    public func curve(points: Int = 96, from low: Double = 20, to high: Double = 20_000) -> [Double] {
        guard points >= 2, low.isFinite, high.isFinite, low > 0, high > 0 else { return [] }
        let sampleRate = 48_000.0
        let step = (log(high) - log(low)) / Double(points - 1)
        let ratio = exp(step)
        var values = Array(repeating: 0.0, count: points)
        for (centre, gain) in zip(Self.frequencies, gains) where gain != 0 {
            let peak = Peak(centre: centre, gain: gain, sampleRate: sampleRate)
            var frequency = low
            for index in values.indices {
                if index == points - 1 { frequency = high }
                if frequency < sampleRate / 2 {
                    values[index] += peak.response(at: 2 * .pi * frequency / sampleRate)
                }
                frequency *= ratio
            }
        }
        return values
    }

    /// The coefficients of one octave-wide peaking filter, shared by every point of the curve.
    private struct Peak {
        let b: (Double, Double, Double)
        let d: (Double, Double, Double)

        init(centre: Double, gain: Double, sampleRate: Double) {
            let w0 = 2 * Double.pi * centre / sampleRate
            let a = pow(10, gain / 40)
            let alpha = sin(w0) * sinh(log(2) / 2 * w0 / sin(w0))
            b = (1 + alpha * a, -2 * cos(w0), 1 - alpha * a)
            d = (1 + alpha / a, -2 * cos(w0), 1 - alpha / a)
        }

        func response(at w: Double) -> Double {
            let cosine = cos(w), sine = sin(w)
            let cosine2 = cos(2 * w), sine2 = sin(2 * w)
            // The squared magnitude of the polynomial on the unit circle.
            func size(_ c: (Double, Double, Double)) -> Double {
                let real = c.0 + c.1 * cosine + c.2 * cosine2
                let imaginary = -(c.1 * sine + c.2 * sine2)
                return real * real + imaginary * imaginary
            }
            let below = size(d)
            return below > 0 ? 10 * log10(size(b) / below) : 0
        }
    }

    /// Sets one band, clamped to the range. An index out of bounds does nothing.
    public mutating func set(_ gain: Double, band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = min(max(gain, -Self.range), Self.range)
    }

    /// Sets the preamp, clamped to the range.
    public mutating func setPreamp(_ gain: Double) {
        preamp = min(max(gain, -Self.range), Self.range)
    }

    /// The preset whose gains these are (to 0.05 dB), or nil for a custom curve.
    public var preset: Preset? {
        Preset.allCases.first { candidate in
            let values = candidate.gains
            return values.count == gains.count && zip(values, gains).allSatisfy { pair in abs(pair.0 - pair.1) <= 0.05 }
        }
    }

    public enum Preset: String, CaseIterable, Sendable {
        case flat, bass, treble, loudness, vocal, rock, pop, jazz, classical, electronic, acoustic, podcast

        /// The curve, in decibels, from the lowest band to the highest.
        public var gains: [Double] {
            switch self {
            case .flat: return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            case .bass: return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
            case .treble: return [0, 0, 0, 0, 0, 0, 2, 4, 5, 6]
            case .loudness: return [6, 4, 1, 0, -1, -1, 0, 1, 4, 5]
            case .vocal: return [-2, -2, -1, 1, 3, 4, 3, 2, 0, -1]
            case .rock: return [5, 4, 2, 0, -1, -1, 1, 3, 4, 4]
            case .pop: return [-1, 0, 2, 3, 4, 3, 1, 0, -1, -1]
            case .jazz: return [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]
            case .classical: return [4, 3, 2, 1, 0, 0, 0, 1, 2, 3]
            case .electronic: return [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]
            case .acoustic: return [4, 3, 2, 1, 2, 2, 3, 3, 2, 1]
            case .podcast: return [-6, -4, -1, 1, 3, 4, 3, 1, -1, -3]
            }
        }
    }

    // MARK: The file

    private enum CodingKeys: String, CodingKey { case enabled, gains, preamp }

    /// Tolerant: a list of the wrong length is brought to ten values, and every value to the range.
    /// A field that is absent takes its default, the preamp included.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let savedEnabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        let savedGains = try container.decodeIfPresent([Double].self, forKey: .gains)
        let savedPreamp = try container.decodeIfPresent(Double.self, forKey: .preamp)
        enabled = savedEnabled ?? false
        gains = Equaliser.fitted(savedGains ?? [])
        preamp = min(max(savedPreamp ?? 0, -Equaliser.range), Equaliser.range)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(gains, forKey: .gains)
        try container.encode(preamp, forKey: .preamp)
    }

    /// The equaliser kept in `defaults`; the default one when nothing was kept or it cannot be read.
    public static func load(_ defaults: UserDefaults = .standard) -> Equaliser {
        guard let data = defaults.data(forKey: Self.key),
              let equaliser = try? JSONDecoder().decode(Equaliser.self, from: data) else { return Equaliser() }
        return equaliser
    }

    public func save(_ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
