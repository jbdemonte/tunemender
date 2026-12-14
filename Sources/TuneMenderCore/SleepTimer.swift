import Foundation

/// Stops the music later: after a while, or at the end of what plays.
public enum SleepChoice: Equatable, Sendable {
    /// Any number of minutes; the popover offers 5 to 120, five at a time.
    case minutes(Int)
    case endOfTrack
    /// Nothing to do but say so: the queue stops by itself.
    case endOfQueue
}

/// The moment the music stops, and how the sound leaves before it.
public struct SleepTimer: Equatable, Sendable {
    public enum Action: String, Sendable, CaseIterable { case fade, pause, stop }
    public let choice: SleepChoice
    public let started: Date
    public let action: Action

    public init(choice: SleepChoice, started: Date = Date(), action: Action = .fade) {
        self.choice = choice
        self.started = started
        self.action = action
    }

    /// When the music stops, for a choice in minutes.
    public var deadline: Date? {
        guard case .minutes(let minutes) = choice else { return nil }
        return started.addingTimeInterval(Double(minutes) * 60)
    }

    /// What is left at `now`, never negative; nil for the other choices.
    public func remaining(at now: Date) -> TimeInterval? {
        guard let deadline else { return nil }
        return max(0, deadline.timeIntervalSince(now))
    }

    /// The volume factor at `now`: 1 until the last 20 seconds, then down to 0 in a straight line.
    public func fade(at now: Date) -> Double {
        guard action == .fade, let left = remaining(at: now) else { return 1 }
        guard left < 20 else { return 1 }
        return max(0, left / 20)
    }

    /// "29 min", "45 s": what the button shows.
    public func label(at now: Date) -> String? {
        guard let left = remaining(at: now) else { return nil }
        let seconds = Int(left.rounded(.down))
        return seconds >= 60 ? "\(seconds / 60) min" : "\(seconds) s"
    }
}
