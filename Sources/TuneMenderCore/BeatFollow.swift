import Foundation

/// Keeps a deck in step with the other one once their tempos match: a tempo found to a tenth of a beat
/// per minute lets two tracks drift apart within a minute, and this takes the drift back as it comes,
/// by playing the deck that follows a touch faster or slower. It never jumps in the track.
public struct BeatFollower: Sendable {
    /// A deck as it is at the instant of the look, both decks read together.
    public struct Deck: Sendable {
        public var position = 0.0
        /// The speed set on the deck, and the one the record really turns at.
        public var tempo = 1.0
        public var speed = 0.0
        public var playing = false
        public var grid: BeatGrid?
        /// A hand holds the record, pushes it or brakes it.
        public var handled = false
        /// Changes when the track was sent to another place.
        public var jumps = 0
        public init() {}
    }

    public enum State: Equatable, Sendable {
        /// Nothing to compare: a deck is stopped, a tempo is not known, or the speeds do not match.
        case apart
        /// The speeds match, the beats are being brought together or are left to the hand.
        case tempo
        /// The beats have fallen together for four of them in a row.
        case inStep
        /// Too far to be caught up without being heard: only a jump, asked for, brings it back.
        case lost
    }

    public private(set) var state = State.apart
    /// What the deck that follows is played faster by: 0.01 is one percent.
    public private(set) var trim = 0.0
    /// Seconds, as they are heard, the deck that follows is behind by (positive) or ahead; nil when there is nothing to compare.
    public private(set) var gap: Double?

    /// The most the speed is changed by, the gap under which nothing is done, and the one that counts as in step.
    public static let most = 0.015, quiet = 0.008, close = 0.030
    /// Seconds a hand is left alone after it let go.
    public static let respite = 0.5

    private var last: Double?
    private var handsOffAt = -Double.infinity
    private var jumps: (Int, Int)?
    private var correcting = false
    private var closeSince: Double?

    public init() {}

    /// Seconds of the follower's track by which it is behind (positive) or ahead of the leader, on the pulse the two
    /// share — the faster one when one beats twice as fast as the other — and the length of that pulse.
    public static func apart(_ follower: Deck, _ leader: Deck) -> (gap: Double, pulse: Double)? {
        guard let mine = follower.grid, let theirs = leader.grid else { return nil }
        let my = mine.bpm * follower.tempo, their = theirs.bpm * leader.tempo
        guard my > 0, their > 0 else { return nil }
        // Folded by octaves exactly as the tempos are compared: 60 against 240 is counted on the pulse of 240.
        let fold = pow(2, log2(their / my).rounded())
        let twiceMe = max(1, fold), twiceThem = max(1, 1 / fold)
        let here = mine.beat(at: follower.position) * twiceMe, there = theirs.beat(at: leader.position) * twiceThem
        var gap = (there - there.rounded(.down)) - (here - here.rounded(.down))
        if gap > 0.5 { gap -= 1 } else if gap < -0.5 { gap += 1 }
        return (gap * mine.period / twiceMe, mine.period / twiceMe)
    }

    /// Looks at the two decks and answers with the correction to play the follower with.
    /// `follows`: the correction is wanted; without it the state is still told, and nothing is corrected.
    @discardableResult
    public mutating func step(now: Double, follower: Deck, leader: Deck, follows: Bool = true) -> Double {
        let elapsed = min(0.2, max(0, now - (last ?? now)))
        last = now
        // A hand on either record, a jump, or a record not yet at its speed: the hand has it, and a moment after.
        let moved = jumps.map { $0 != (follower.jumps, leader.jumps) } ?? false
        jumps = (follower.jumps, leader.jumps)
        let turning = { (deck: Deck) in abs(deck.speed - deck.tempo) <= 0.03 * max(0.2, deck.tempo) }
        let both = follower.playing && leader.playing
        if follower.handled || leader.handled || moved || both && (!turning(follower) || !turning(leader)) { handsOffAt = now + BeatFollower.respite }

        guard both, let measured = BeatFollower.apart(follower, leader), let mine = follower.grid, let theirs = leader.grid,
              abs(BeatGrid.rate(from: mine.bpm * follower.tempo, to: theirs.bpm * leader.tempo) - 1) < 0.004 else {
            state = .apart; gap = nil; correcting = false; closeSince = nil
            trim = 0
            return trim
        }
        let speed = max(0.2, follower.tempo)
        let heard = measured.gap / speed, pulse = measured.pulse / speed
        gap = heard

        if now < handsOffAt {
            // Left to the hand: nothing is added to what it does, and what is seen is only told.
            trim = 0; correcting = false; closeSince = nil
            state = .tempo
            return trim
        }
        if abs(heard) < BeatFollower.close { if closeSince == nil { closeSince = now } } else { closeSince = nil }
        var target = 0.0
        if abs(heard) > pulse / 4 {
            // Nothing goes on being changed under a button that says it has let go.
            state = .lost; correcting = false; trim = 0
            return trim
        } else {
            state = closeSince.map { now - $0 >= 4 * pulse } ?? false ? .inStep : .tempo
            // Started above the quiet gap, kept up until well under it: no hunting around the threshold.
            if abs(heard) > BeatFollower.quiet { correcting = true } else if abs(heard) < 0.002 { correcting = false }
            if correcting, follows { target = min(BeatFollower.most, max(-BeatFollower.most, heard * 0.6)) }
        }
        // Eased in and out: a change of speed that is not heard as one.
        trim += (target - trim) * (1 - exp(-elapsed / 0.3))
        if target == 0, abs(trim) < 0.00005 { trim = 0 }
        return trim
    }

    /// The deck stopped following: nothing is kept of what was seen.
    public mutating func reset() { self = BeatFollower() }
}
