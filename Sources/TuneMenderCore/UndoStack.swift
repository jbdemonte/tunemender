import Foundation

/// The gestures that can be undone, the most recent last, and those that can be redone.
public struct UndoStack<Step> {
    public let limit: Int
    public private(set) var done: [Step]
    public private(set) var undone: [Step]

    public init(limit: Int = 50) {
        self.limit = max(0, limit)
        done = []
        undone = []
    }

    /// A new gesture: it empties what could be redone; beyond `limit`, the oldest is forgotten.
    public mutating func push(_ step: Step) {
        undone.removeAll()
        done.append(step)
        if done.count > limit { done.removeFirst(done.count - limit) }
    }

    /// The gesture to undo: it passes to the side of what can be redone.
    public mutating func popUndo() -> Step? {
        guard let step = done.popLast() else { return nil }
        undone.append(step)
        return step
    }

    /// The gesture to redo: it passes back to the side of what can be undone.
    public mutating func popRedo() -> Step? {
        guard let step = undone.popLast() else { return nil }
        done.append(step)
        return step
    }

    /// Forgets, on both sides, the gestures that are no longer worth anything.
    public mutating func forget(where gone: (Step) -> Bool) {
        done.removeAll(where: gone)
        undone.removeAll(where: gone)
    }

    public var canUndo: Bool { !done.isEmpty }
    public var canRedo: Bool { !undone.isEmpty }
}
