import Foundation

public struct GoomControls: Codable, Equatable, Sendable {
    public var cube = false
    public var cinema = false
    public var automatic = true
    public var width = 640
    public var height = 480
    public var fps = 60
    public var distance = 4.0
    public var frameRate: Int { fps == 60 ? 60 : min(30, max(5, fps)) }
    public var camera: Double { distance.isFinite ? min(9, max(2.4, distance)) : 4 }
    public mutating func zoom(_ direction: Int) {
        distance = direction == 0 ? 4 : min(9, max(2.4, camera - Double(direction) * 0.2))
    }
    public init() {}
}

public struct VisualPolicy: Equatable, Sendable {
    public enum Timing: Equatable, Sendable { case never, track, interval(Double) }
    public var timing: Timing
    public var shuffle: Bool
    public init(_ timing: Timing, shuffle: Bool) { self.timing = timing; self.shuffle = shuffle }
}

public struct PresetControls: Codable, Equatable, Sendable {
    public enum Cycle: String, Codable, Sendable { case follow, never, track, interval }
    public var cycle: Cycle = .follow
    public var shuffle: Bool?
    public var seconds = 30
    public init() {}
    public func resolve(_ player: VisualPolicy) -> VisualPolicy {
        let timing: VisualPolicy.Timing
        switch cycle {
        case .follow: timing = player.timing
        case .never: timing = .never
        case .track: timing = .track
        case .interval: timing = .interval(Double(min(3600, max(1, seconds))))
        }
        return VisualPolicy(timing, shuffle: shuffle ?? player.shuffle)
    }
}

/// A boundary and a deadline are mutually exclusive. Paused and hidden
/// time do not count, even if an interval spans several playback sessions.
public struct VisualCycleClock: Sendable {
    private var policy: VisualPolicy?
    private var elapsed = 0.0
    public init() {}
    public mutating func reset() { elapsed = 0 }
    public mutating func advance(_ next: VisualPolicy, seconds: Double, boundary: Bool = false, active: Bool) -> Bool {
        if next != policy { policy = next; reset() }
        guard active else { return false }
        switch next.timing {
        case .never: return false
        case .track: return boundary
        case .interval(let interval):
            if seconds.isFinite { elapsed += max(0, seconds) }
            guard elapsed >= interval else { return false }
            reset()
            return true
        }
    }
}

public struct VisualControls: Codable, Equatable, Sendable {
    public var goom = GoomControls()
    public var avs = PresetControls()
    public var milkdrop = PresetControls()
    public var sharp = false
    public var showNames = false
    public private(set) var keys: [String: String] = [:]
    public static let slots = (1...12).map { "F\($0)" } + (0...9).map(String.init)
    public init() {}

    public func policy(_ engine: VisualEngine, player: VisualPolicy) -> VisualPolicy {
        switch engine {
        case .milkdrop: return milkdrop.resolve(player)
        case .avs: return avs.resolve(player)
        default: return player
        }
    }

    /// The caller supplies only the last confirmed preset, never a pending choice.
    @discardableResult
    public mutating func assign(_ preset: VisualPreset?, to slot: String, replacing: Bool = false) -> Bool {
        guard Self.slots.contains(slot), preset == nil || preset?.engine == .avs,
              replacing || keys[slot] == nil || keys[slot] == preset?.id else { return false }
        keys[slot] = preset?.id
        return true
    }

    public func recall(_ slot: String, in catalogue: [VisualPreset]) -> VisualPreset? {
        guard let id = keys[slot] else { return nil }
        return catalogue.first { $0.id == id && $0.engine == .avs }
    }
}

/// Commands are edge-triggered. Two presses between frames, including two
/// identical keys, are two commands. Never repeat the last command by default.
public struct GoomCommands: Sendable {
    private var commands = [Int]()
    public init() {}
    public mutating func enqueue(_ number: Int) {
        guard (1...8).contains(number) else { commands.removeAll(); return }
        if commands.count == 32 { commands.removeFirst() }
        commands.append(number)
    }
    public mutating func take() -> Int { commands.isEmpty ? 0 : commands.removeFirst() }
    public var isEmpty: Bool { commands.isEmpty }
}
