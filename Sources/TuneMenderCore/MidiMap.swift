import Foundation

/// One MIDI 1.0 channel message. Channels are numbered from 1, as they are shown to a person.
public enum MidiMessage: Equatable, Sendable {
    case note(channel: Int, number: Int, velocity: Int, on: Bool)
    case control(channel: Int, number: Int, value: Int)
    case pitchBend(channel: Int, value14: Int)
}

/// Reads MIDI 1.0 bytes. Running status is followed, a note-on at velocity 0 is a note-off,
/// and system messages are ignored.
public enum MidiParser {
    public static func parse(bytes: [UInt8]) -> [MidiMessage] {
        var messages: [MidiMessage] = []
        var status: UInt8?
        var data: [UInt8] = []
        var inSysEx = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            // Real-time messages may sit anywhere, even inside another message.
            if byte >= 0xF8 { index += 1; continue }
            if byte == 0xF7 {
                inSysEx = false
                status = nil
                data.removeAll()
                index += 1
                continue
            }
            if byte == 0xF0 {
                inSysEx = true
                status = nil
                data.removeAll()
                index += 1
                continue
            }
            if byte >= 0x80 {
                // A status byte ends any system exclusive data still being read.
                inSysEx = false
                if byte >= 0xF0 {
                    status = nil
                    data.removeAll()
                    // System common messages carry one or two bytes; the others none.
                    let extra: Int
                    switch byte {
                    case 0xF1, 0xF3: extra = 1
                    case 0xF2: extra = 2
                    default: extra = 0
                    }
                    index += 1 + extra
                    continue
                }
                status = byte
                data.removeAll()
                index += 1
                continue
            }
            if inSysEx { index += 1; continue }
            guard let current = status else { index += 1; continue }
            data.append(byte)
            if data.count >= dataCount(for: current) {
                if let message = message(status: current, data: data) { messages.append(message) }
                // The status stays: the next bytes are a message of the same kind (running status).
                data.removeAll()
            }
            index += 1
        }
        return messages
    }

    private static func dataCount(for status: UInt8) -> Int {
        switch status & 0xF0 {
        case 0x80, 0x90, 0xA0, 0xB0, 0xE0: return 2
        case 0xC0, 0xD0: return 1
        default: return 0
        }
    }

    private static func message(status: UInt8, data: [UInt8]) -> MidiMessage? {
        let channel = Int(status & 0x0F) + 1
        switch status & 0xF0 {
        case 0x80:
            return .note(channel: channel, number: Int(data[0]), velocity: Int(data[1]), on: false)
        case 0x90:
            let velocity = Int(data[1])
            return .note(channel: channel, number: Int(data[0]), velocity: velocity, on: velocity > 0)
        case 0xB0:
            return .control(channel: channel, number: Int(data[0]), value: Int(data[1]))
        case 0xE0:
            return .pitchBend(channel: channel, value14: Int(data[0]) | Int(data[1]) << 7)
        default:
            // After-touch, program changes and the rest are not commands of the booth.
            return nil
        }
    }
}

/// What identifies one control of a controller: its kind, its channel and its number.
public struct MidiSource: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case note, control, pitchBend
    }

    public var kind: Kind
    public var channel: Int
    public var number: Int

    public init(kind: Kind, channel: Int, number: Int) {
        self.kind = kind
        self.channel = channel
        self.number = number
    }

    public init(_ message: MidiMessage) {
        switch message {
        case .note(let channel, let number, _, _):
            self.init(kind: .note, channel: channel, number: number)
        case .control(let channel, let number, _):
            self.init(kind: .control, channel: channel, number: number)
        case .pitchBend(let channel, _):
            self.init(kind: .pitchBend, channel: channel, number: 0)
        }
    }
}

/// A command of the mixing booth that a controller control can be linked to.
public enum MidiTarget: Hashable, Codable, Sendable {
    /// Every action of the keyboard, pressed and released as the keys are.
    case action(BoothKeymap.Action)
    case mark(deck: Int, slot: Int)
    case keyLock(deck: Int)
    case headphones(deck: Int)
    case mixTo(deck: Int)
    case loadChosen(deck: Int)

    // Continuous commands, from 0 to 1.
    case volume(deck: Int)
    case gain(deck: Int)
    case high(deck: Int)
    case mid(deck: Int)
    case low(deck: Int)
    case filter(deck: Int)
    case tempo(deck: Int)
    case crossfader
    case roomVolume
    case cueMix
    case headphoneVolume

    // Relative commands.
    case scratch(deck: Int)
    case platterNudge(deck: Int)
    case browse

    /// Global commands.
    case record
    case nextTrack
    case previousTrack

    public var isContinuous: Bool {
        switch self {
        case .volume, .gain, .high, .mid, .low, .filter, .tempo,
             .crossfader, .roomVolume, .cueMix, .headphoneVolume:
            return true
        default:
            return false
        }
    }

    public var isPlatter: Bool {
        switch self {
        case .scratch, .platterNudge, .browse:
            return true
        default:
            return false
        }
    }
}

/// One link between a control of the controller and a command of the booth.
public struct MidiBinding: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// 0...127 becomes 0...1; a pitch bend uses its 14 bits.
        case absolute
        /// 1...63 turn one way, 65...127 the other.
        case relativeTwosComplement
        /// 65...127 turn one way, 63... the other.
        case relativeOffset64
        /// A note or a switch: pressed, then released.
        case button
        /// A switch that acts on the press only.
        case toggle
    }

    public var source: MidiSource
    public var target: MidiTarget
    public var mode: Mode

    public init(source: MidiSource, target: MidiTarget, mode: Mode) {
        self.source = source
        self.target = target
        self.mode = mode
    }

    /// The mode a control probably uses, from the values it sent while it was being learnt.
    /// A note is a button; a control that only sends values near its ends is relative; the rest
    /// are absolute. A pitch bend has enough resolution to be absolute.
    public static func guessMode(source: MidiSource, values: [Int]) -> Mode {
        switch source.kind {
        case .note:
            return .button
        case .pitchBend:
            return .absolute
        case .control:
            guard !values.isEmpty else { return .absolute }
            // A relative encoder turns by a few steps from 1 or from 127 (or from 63 and 65).
            let twos = values.allSatisfy { (1...3).contains($0) || $0 == 64 || (125...127).contains($0) }
            if twos, values.contains(where: { (1...3).contains($0) || (125...127).contains($0) }) {
                return .relativeTwosComplement
            }
            let offset = values.allSatisfy { (61...67).contains($0) }
            if offset, values.contains(where: { $0 != 64 }) { return .relativeOffset64 }
            return .absolute
        }
    }
}

/// Keeps a continuous fader from jumping when what is on screen (or a newly loaded track) moved it.
/// While the controller waits, it must come within `tolerance` of the value on screen before it acts.
public enum MidiSoftTakeover {
    public static let tolerance: Float = 0.03

    /// The value to apply, or nil while the controller has not caught up with `current`.
    public static func accept(incoming: Float, current: Float, waiting: Bool, tolerance: Float = 0.03) -> Float? {
        guard waiting else { return incoming }
        return abs(incoming - current) <= tolerance ? incoming : nil
    }
}

/// The links of one controller: each control drives at most one command, and a command may
/// be driven by several controls.
public struct MidiMap: Equatable, Codable, Sendable {
    public static let defaultsKey = "boothMidiMap"

    public private(set) var bindings: [MidiBinding]

    public init(bindings: [MidiBinding] = []) {
        self.bindings = bindings
    }

    public func binding(for source: MidiSource) -> MidiBinding? {
        bindings.first { $0.source == source }
    }

    public func sources(for target: MidiTarget) -> [MidiSource] {
        bindings.filter { $0.target == target }.map(\.source)
    }

    /// Links a control to a command. A control that was already linked elsewhere leaves its
    /// old command; the new command may keep the other controls already linked to it.
    public mutating func assign(_ source: MidiSource, to target: MidiTarget, mode: MidiBinding.Mode) {
        bindings.removeAll { $0.source == source }
        bindings.append(MidiBinding(source: source, target: target, mode: mode))
    }

    /// Changes the mode of a link without moving it. Used while a control is being learnt.
    public mutating func setMode(_ mode: MidiBinding.Mode, for source: MidiSource) {
        guard let index = bindings.firstIndex(where: { $0.source == source }) else { return }
        bindings[index].mode = mode
    }

    public mutating func detach(_ source: MidiSource) {
        bindings.removeAll { $0.source == source }
    }

    public mutating func detach(target: MidiTarget) {
        bindings.removeAll { $0.target == target }
    }

    public mutating func removeAll() {
        bindings.removeAll()
    }

    /// What a message does to the commands linked to its control.
    public func resolve(_ message: MidiMessage) -> [(target: MidiTarget, value: Float)] {
        let source = MidiSource(message)
        return bindings.compactMap { binding in
            guard binding.source == source, let value = Self.value(of: message, mode: binding.mode) else { return nil }
            return (target: binding.target, value: value)
        }
    }

    // MARK: Stored for the next launch

    /// One table per controller, by the controller's name, in JSON under `boothMidiMap`.
    public static func load(from defaults: UserDefaults = .standard) -> [String: MidiMap] {
        guard let data = defaults.data(forKey: defaultsKey),
              let maps = try? JSONDecoder().decode([String: MidiMap].self, from: data) else { return [:] }
        return maps
    }

    public static func save(_ maps: [String: MidiMap], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(maps) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    // MARK: Reading a message

    private static func value(of message: MidiMessage, mode: MidiBinding.Mode) -> Float? {
        switch mode {
        case .absolute:
            return absoluteValue(of: message)
        case .relativeTwosComplement:
            return relativeValue(of: message, offsetBy64: false)
        case .relativeOffset64:
            return relativeValue(of: message, offsetBy64: true)
        case .button:
            return isDown(message) ? 1 : 0
        case .toggle:
            return isDown(message) ? 1 : nil
        }
    }

    private static func absoluteValue(of message: MidiMessage) -> Float {
        switch message {
        case .note(_, _, let velocity, let on):
            return on ? Float(velocity) / 127 : 0
        case .control(_, _, let value):
            return Float(value) / 127
        case .pitchBend(_, let value14):
            return Float(value14) / 16383
        }
    }

    private static func isDown(_ message: MidiMessage) -> Bool {
        switch message {
        case .note(_, _, let velocity, let on):
            return on && velocity > 0
        case .control(_, _, let value):
            return value >= 64
        case .pitchBend(_, let value14):
            return value14 >= 8192
        }
    }

    private static func relativeValue(of message: MidiMessage, offsetBy64: Bool) -> Float {
        switch message {
        case .note(_, _, let velocity, let on):
            return on ? Float(Int(velocity) - 64) / 64 : 0
        case .control(_, _, let value):
            if offsetBy64 { return Float(Int(value) - 64) / 64 }
            let signed = value > 64 ? Int(value) - 128 : (value < 64 ? Int(value) : 0)
            return Float(signed) / 64
        case .pitchBend(_, let value14):
            return Float(value14 - 8192) / 8192
        }
    }
}
