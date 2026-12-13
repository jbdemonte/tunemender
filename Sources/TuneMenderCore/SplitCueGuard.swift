import Foundation

/// Whether Split cue may put the pre-listening on the right of the room's output. Headphones that ran
/// on their own output and are gone (unplugged, or refused to open again and then left the list) must
/// not hand the pre-listening to the loudspeakers by themselves: split is held off until the headphones
/// really open again, the switch is touched, or the booth sleeps.
public struct SplitCueGuard: Equatable, Sendable {
    /// The headphones ran on their own output since the booth woke.
    public private(set) var heard = false
    public private(set) var held = false

    public init() {}

    /// Before a start: the headphones asked for are, or are not, among the cards.
    public mutating func before(splitCue: Bool, phonesListed: Bool) {
        if splitCue, heard, !phonesListed { held = true }
    }

    /// Whether the engine may split, for this start.
    public func allows(splitCue: Bool) -> Bool { splitCue && !held }

    /// After a start: the headphones opened on their own output, or not. Only a real opening lets go.
    public mutating func after(phonesOpened: Bool) {
        if phonesOpened { heard = true; held = false }
    }

    /// The switch touched, the headphones setting changed, or the booth asleep.
    public mutating func reset() { heard = false; held = false }
}
