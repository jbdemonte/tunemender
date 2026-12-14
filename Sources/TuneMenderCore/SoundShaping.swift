import Foundation

/// What the player does to the sound besides the equaliser. Everything is off by default.
public struct SoundShaping: Codable, Equatable, Sendable {
    /// -1 is all left, 0 the middle, 1 all right.
    public var balance: Double {
        didSet { balance = SoundShaping.fittedBalance(balance) }
    }
    public var mono: Bool
    /// How fast the track plays: 1 is as recorded.
    public var speed: Double {
        didSet { speed = SoundShaping.fittedSpeed(speed) }
    }
    /// In semitones, the voice and the instruments higher or lower without changing the speed.
    public var pitch: Double {
        didSet { pitch = SoundShaping.fittedPitch(pitch) }
    }
    public var night: Night
    public var room: Room
    /// A little of each side brought into the other, for headphones. Off by default.
    public var headphones: Headphones
    /// True by default: it only acts on what would distort.
    public var enhancer = Enhancement()
    public var limiter: Bool

    public enum Night: String, Codable, CaseIterable, Sendable {
        case off, light, strong

        /// The levels set on the dynamics processor, in decibels.
        public var law: (threshold: Double, headroom: Double, gain: Double)? {
            switch self {
            case .off: return nil
            case .light: return (-20, 8, 4)
            case .strong: return (-32, 5, 9)
            }
        }

        /// Draws the intended steady levels. The processor's attack and release are not measured here.
        public func output(for input: Double) -> Double {
            guard let law else { return input }
            let knee = law.threshold + law.gain
            if input <= law.threshold { return min(0, input + law.gain) }
            let ceiling = min(0, knee + law.headroom)
            let fraction = min(input - law.threshold, -law.threshold) / -law.threshold
            return knee + fraction * (ceiling - knee)
        }
    }
    public enum Room: String, Codable, CaseIterable, Sendable { case off, small, large, hall }
    public enum Headphones: String, Codable, CaseIterable, Sendable { case off, light, strong }

    /// Where the shaping is kept in the defaults.
    private static let key = "playerSoundShaping"

    public init() {
        balance = 0
        mono = false
        speed = 1
        pitch = 0
        night = .off
        room = .off
        headphones = .off
        limiter = true
    }

    /// Nothing here changes the sound (the limiter alone does not count).
    public var isNeutral: Bool {
        !enhancer.enabled && balance == 0 && !mono && speed == 1 && pitch == 0 && night == .off && room == .off && headphones == .off
    }

    /// The gains of the left and right sides for this balance: (1, 1) in the middle; turning right
    /// lowers the left only, down to 0, and never raises the right.
    public var sides: (left: Double, right: Double) {
        if balance > 0 { return (left: 1 - balance, right: 1) }
        if balance < 0 { return (left: 1, right: 1 + balance) }
        return (left: 1, right: 1)
    }

    // MARK: Fitting

    /// Clamped to -1...1; a value close to the middle becomes the middle.
    static func fittedBalance(_ value: Double) -> Double {
        guard !value.isNaN else { return 0 }
        let bounded = min(max(value, -1), 1)
        return abs(bounded) < 0.03 ? 0 : bounded
    }

    /// Clamped to 0.5...2 and rounded to the nearest 0.05, so that it reads as "1.25×"; a value
    /// close to the recorded speed becomes that speed.
    static func fittedSpeed(_ value: Double) -> Double {
        guard !value.isNaN else { return 1 }
        let bounded = (min(max(value, 0.5), 2) * 20).rounded() / 20
        return abs(bounded - 1) < 0.01 ? 1 : bounded
    }

    /// Clamped to -12...12, then rounded to the nearest half semitone.
    static func fittedPitch(_ value: Double) -> Double {
        guard !value.isNaN else { return 0 }
        let bounded = min(max(value, -12), 12)
        return (bounded * 2).rounded() / 2
    }

    // MARK: The file

    private enum CodingKeys: String, CodingKey {
        case enhancer, balance, mono, speed, pitch, night, room, headphones, limiter
    }

    /// Tolerant: an absent field takes its default, every value is fitted, an unknown name for the
    /// night, the room or the headphones is off, and a field of the wrong kind is left at its default.
    public init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        enhancer = (try? container.decode(Enhancement.self, forKey: .enhancer)) ?? Enhancement()
        if let value = try? container.decodeIfPresent(Double.self, forKey: .balance) {
            balance = SoundShaping.fittedBalance(value)
        }
        if let value = try? container.decodeIfPresent(Bool.self, forKey: .mono) {
            mono = value
        }
        if let value = try? container.decodeIfPresent(Double.self, forKey: .speed) {
            speed = SoundShaping.fittedSpeed(value)
        }
        if let value = try? container.decodeIfPresent(Double.self, forKey: .pitch) {
            pitch = SoundShaping.fittedPitch(value)
        }
        if let value = try? container.decodeIfPresent(Night.self, forKey: .night) {
            night = value
        }
        if let value = try? container.decodeIfPresent(Room.self, forKey: .room) {
            room = value
        }
        if let value = try? container.decodeIfPresent(Headphones.self, forKey: .headphones) {
            headphones = value
        }
        if let value = try? container.decodeIfPresent(Bool.self, forKey: .limiter) {
            limiter = value
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enhancer, forKey: .enhancer)
        try container.encode(balance, forKey: .balance)
        try container.encode(mono, forKey: .mono)
        try container.encode(speed, forKey: .speed)
        try container.encode(pitch, forKey: .pitch)
        try container.encode(night, forKey: .night)
        try container.encode(room, forKey: .room)
        try container.encode(headphones, forKey: .headphones)
        try container.encode(limiter, forKey: .limiter)
    }

    /// The shaping kept in `defaults`; the default one when nothing was kept or it cannot be read.
    public static func load(_ defaults: UserDefaults = .standard) -> SoundShaping {
        guard let data = defaults.data(forKey: Self.key),
              let shaping = try? JSONDecoder().decode(SoundShaping.self, from: data) else { return SoundShaping() }
        return shaping
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

extension SoundShaping.Headphones {
    /// The degree the crossfeed is set to.
    public var crossfeed: Crossfeed.Strength {
        switch self {
        case .off: return .off
        case .light: return .light
        case .strong: return .strong
        }
    }
}
