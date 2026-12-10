import Foundation
import CoreFoundation

/// Shortcuts are saved by action name and macOS virtual key code, independent of keyboard layout.
public struct BoothKeymap: Equatable {
    public enum Action: String, CaseIterable {
        case cueA, playA, syncA, loopA, slowA, fastA
        case cueB, playB, syncB, loopB, slowB, fastB
        case mix
        // Section 4 of the booth: manual loops, jumps, slip and held loop rolls.
        case loopInA, loopOutA, loopExitA, jumpBackA, jumpForwardA, slipA
        case rollQuarterA, rollHalfA, rollOneA, rollTwoA
        case loopInB, loopOutB, loopExitB, jumpBackB, jumpForwardB, slipB
        case rollQuarterB, rollHalfB, rollOneB, rollTwoB
        case quantize
        case tapA, tapB
    }

    private var codes: [Action: UInt16]
    private init(codes: [Action: UInt16]) { self.codes = codes }

    public static let factory = BoothKeymap(codes: [
        .cueA: 18, .playA: 12, .syncA: 13, .loopA: 14, .slowA: 0, .fastA: 1,
        .cueB: 28, .playB: 34, .syncB: 31, .loopB: 35, .slowB: 40, .fastB: 37, .mix: 46,
        .loopInA: 2, .loopOutA: 3, .loopExitA: 4, .jumpBackA: 6, .jumpForwardA: 7, .slipA: 10,
        .rollQuarterA: 11, .rollHalfA: 15, .rollOneA: 16, .rollTwoA: 17,
        .loopInB: 19, .loopOutB: 20, .loopExitB: 21, .jumpBackB: 22, .jumpForwardB: 23, .slipB: 24,
        .rollQuarterB: 25, .rollHalfB: 26, .rollOneB: 27, .rollTwoB: 29, .quantize: 30,
        .tapA: 33, .tapB: 39
    ])

    public func key(for action: Action) -> UInt16 { codes[action]! }
    public func action(for code: UInt16) -> Action? { codes.first { $0.value == code }?.key }

    /// Character keys on ANSI, ISO and JIS keyboards, including the numeric keypad.
    public static func isAssignable(_ code: UInt16) -> Bool {
        switch code {
        case 0...35, 37...47, 50, 65, 67, 69, 75, 78, 81...89, 91...95: return true
        default: return false
        }
    }

    public enum Change: Equatable {
        case reserved, assigned, swapped(Action)
    }

    @discardableResult
    public mutating func assign(_ code: UInt16, to action: Action) -> Change {
        guard Self.isAssignable(code) else { return .reserved }
        let previous = key(for: action)
        guard previous != code else { return .assigned }
        let other = self.action(for: code)
        if let other { codes[other] = previous }
        codes[action] = code
        return other.map(Change.swapped) ?? .assigned
    }

    public mutating func reset(_ action: Action) -> Change {
        assign(Self.factory.key(for: action), to: action)
    }

    public init(defaults: UserDefaults) {
        guard let saved = defaults.dictionary(forKey: "boothKeys") else { self = .factory; return }
        codes = [:]
        var taken = Set<UInt16>()
        // Reserve valid saved choices first, in a stable order even if the dictionary is damaged.
        for action in Action.allCases {
            guard let number = saved[action.rawValue] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let code = UInt16(exactly: number), Self.isAssignable(code), taken.insert(code).inserted else { continue }
            codes[action] = code
        }
        for action in Action.allCases where codes[action] == nil {
            let code = Self.factory.key(for: action)
            if taken.insert(code).inserted { codes[action] = code }
        }
        var remaining = Action.allCases.map { Self.factory.key(for: $0) }.filter { !taken.contains($0) }.makeIterator()
        for action in Action.allCases where codes[action] == nil { codes[action] = remaining.next() }
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(Dictionary(uniqueKeysWithValues: codes.map { ($0.key.rawValue, Int($0.value)) }), forKey: "boothKeys")
    }
}

/// Remembers who owns each physical press, even if the keymap or the keyboard focus changes.
public struct BoothKeyInput {
    public typealias Action = BoothKeymap.Action
    public private(set) var listening: Action?
    private var pressed: [UInt16: Action] = [:]
    private var silenced = Set<UInt16>()

    public init() {}

    public mutating func press(_ code: UInt16, in map: BoothKeymap) -> Action? {
        let action = map.action(for: code)
        pressed[code] = action
        return action
    }

    /// End active deck presses immediately. Their repeats and eventual releases still belong to us.
    public mutating func releaseAll() -> [Action] {
        silenced.formUnion(pressed.keys)
        let actions = Array(pressed.values)
        pressed.removeAll()
        return actions
    }

    public mutating func listen(for action: Action) -> [Action] {
        let held = releaseAll()
        listening = action
        return held
    }

    public mutating func cancel() { listening = nil }

    public enum Event: Equatable {
        case pass, consumed, release(Action), assign(Action), reserved, modified
    }

    /// Called before window, text-entry and library shortcuts: a popover may have its own window.
    public mutating func intercept(_ code: UInt16, down: Bool, repeating: Bool, modified: Bool) -> Event {
        if !down {
            if let action = pressed.removeValue(forKey: code) { return .release(action) }
            let captured = silenced.remove(code) != nil
            return captured || listening != nil ? .consumed : .pass
        }
        if repeating {
            return listening != nil || silenced.contains(code) || pressed[code] != nil ? .consumed : .pass
        }
        // A release can be lost when another app takes the keyboard. A fresh press starts over.
        silenced.remove(code)
        if let stale = pressed.removeValue(forKey: code) { return .release(stale) }
        guard let listening else { return .pass }
        silenced.insert(code)
        guard !modified else { return .modified }
        if code == 53 { cancel(); return .consumed }
        guard BoothKeymap.isAssignable(code) else { return .reserved }
        cancel()
        return .assign(listening)
    }
}
