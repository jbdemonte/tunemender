import Foundation

public enum DockWindow: String, CaseIterable, Sendable {
    case reader, queue, equaliser
}

public enum DockSide: String, CaseIterable, Sendable {
    case below, above, right, left

    public var opposite: Self {
        switch self {
        case .below: .above
        case .above: .below
        case .right: .left
        case .left: .right
        }
    }

    public var sharesWidth: Bool { self == .below || self == .above }
}

public struct Dock: Equatable, Hashable, Sendable {
    public var to: DockWindow
    public var side: DockSide

    public init(to: DockWindow, side: DockSide) {
        self.to = to
        self.side = side
    }

    public init?(text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let target = DockWindow(rawValue: String(parts[0])),
              let side = DockSide(rawValue: String(parts[1])) else { return nil }
        self.init(to: target, side: side)
    }

    public var text: String { to.rawValue + "." + side.rawValue }
}

/// Sizes before the constraints of the current attachment and screen are applied.
public struct DockSizing: Equatable, Sendable {
    public var reader: CGSize
    public var equaliser: CGSize
    public var queue: CGSize
    public var nativeQueue: Bool

    public init(reader: CGSize, equaliser: CGSize, queue: CGSize, nativeQueue: Bool) {
        self.reader = reader
        self.equaliser = equaliser
        self.queue = queue
        self.nativeQueue = nativeQueue
    }

    public func size(of module: DockWindow, dock: Dock?, anchorSize: CGSize) -> CGSize {
        switch module {
        case .reader: return reader
        case .equaliser: return equaliser
        case .queue:
            guard nativeQueue else { return queue }
            if dock?.side.sharesWidth == true {
                return CGSize(width: anchorSize.width, height: max(120, queue.height))
            }
            return CGSize(width: max(260, queue.width), height: max(dock == nil ? 120 : 180, queue.height))
        }
    }
}

public enum FlyingDock {
    public typealias Docks = [DockWindow: Dock]
    private static let modules: [DockWindow] = [.queue, .equaliser]

    public static func frame(size: CGSize, side: DockSide, anchor: CGRect) -> CGRect {
        let origin: CGPoint
        switch side {
        case .below: origin = CGPoint(x: anchor.minX, y: anchor.minY - size.height)
        case .above: origin = CGPoint(x: anchor.minX, y: anchor.maxY)
        case .right: origin = CGPoint(x: anchor.maxX, y: anchor.maxY - size.height)
        case .left: origin = CGPoint(x: anchor.minX - size.width, y: anchor.maxY - size.height)
        }
        return CGRect(origin: origin, size: size)
    }

    /// The reader is always the root. Ties at a given depth put the queue first.
    public static func order(_ docks: Docks) -> [DockWindow]? {
        guard docks[.reader] == nil else { return nil }
        let direct = modules.filter { docks[$0]?.to == .reader }
        var result = direct
        for module in modules {
            guard let dock = docks[module], dock.to != .reader else { continue }
            guard direct.contains(dock.to) else { return nil }
            result.append(module)
        }
        return result
    }

    public static func layout(reader: CGRect, sizing: DockSizing, docks: Docks) -> [DockWindow: CGRect]? {
        guard let order = order(docks) else { return nil }
        var result: [DockWindow: CGRect] = [:]
        for module in order {
            guard let dock = docks[module] else { return nil }
            let anchor = result[dock.to] ?? reader
            let size = sizing.size(of: module, dock: dock, anchorSize: anchor.size)
            result[module] = frame(size: size, side: dock.side, anchor: anchor)
        }
        return result
    }

    public static func leaving(_ module: DockWindow, in docks: Docks) -> Docks {
        var result = docks
        guard let old = result.removeValue(forKey: module) else { return docks }
        for child in modules where docks[child]?.to == module { result[child] = old }
        return result
    }

    /// An arrival takes the place, pushing its occupant one step further out.
    public static func docking(_ module: DockWindow, at target: Dock, in docks: Docks) -> Docks {
        guard module != .reader else { return docks }
        var result = leaving(module, in: docks)
        let valid = target.to == .reader || result[target.to]?.to == .reader
        let place = valid ? target : Dock(to: .reader, side: target.side)
        for occupant in modules where result[occupant] == place {
            result[occupant] = Dock(to: module, side: place.side)
        }
        result[module] = place
        return result
    }

    public static func belowColumn(in docks: Docks) -> Dock {
        var place = Dock(to: .reader, side: .below)
        for _ in modules {
            guard let next = modules.first(where: { docks[$0] == place }) else { break }
            place.to = next
        }
        return place
    }

    public static func reset(_ docks: Docks, free: Set<DockWindow>) -> Docks {
        var result = docks
        if free.contains(.equaliser) {
            result = docking(.equaliser, at: Dock(to: .reader, side: .below), in: result)
        }
        if free.contains(.queue) {
            result = docking(.queue, at: belowColumn(in: result), in: result)
        }
        return result
    }

    public static func sharedEdges(_ docks: Docks) -> [DockWindow: Set<DockSide>] {
        var result: [DockWindow: Set<DockSide>] = [:]
        for (module, dock) in docks {
            result[dock.to, default: []].insert(dock.side)
            result[module, default: []].insert(dock.side.opposite)
        }
        return result
    }

    public static func repaired(_ docks: Docks, visible: Set<DockWindow>) -> Docks {
        var result: Docks = [:]
        for module in modules where visible.contains(module) {
            guard var dock = docks[module] else { continue }
            if dock.to != .reader && (!visible.contains(dock.to) || docks[dock.to]?.to != .reader) {
                dock.to = .reader
            }
            result[module] = dock
        }
        if let place = result[.queue], result[.equaliser] == place {
            return docking(.queue, at: place, in: result)
        }
        return result
    }

    public static func overlaps(_ frames: [DockWindow: CGRect]) -> [(DockWindow, DockWindow)] {
        var result: [(DockWindow, DockWindow)] = []
        let windows = DockWindow.allCases
        for (index, first) in windows.enumerated() {
            guard let a = frames[first] else { continue }
            for second in windows.dropFirst(index + 1) {
                guard let b = frames[second] else { continue }
                let common = a.intersection(b)
                if common.width > 4 && common.height > 4 { result.append((first, second)) }
            }
        }
        return result
    }

    /// Candidate order breaks exact ties. Measure against the visible anchor, but validate
    /// the entire new arrangement, including a displaced occupant and a change of width.
    public static func magnet(moving: DockWindow, proposed: CGRect, reader: CGRect,
                              sizing: DockSizing, docks: Docks) -> (dock: Dock, docks: Docks)? {
        guard moving != .reader, var current = layout(reader: reader, sizing: sizing, docks: docks) else { return nil }
        current[.reader] = reader
        var best: (dock: Dock, docks: Docks)?
        var distance = (CGFloat.infinity, CGFloat.infinity)
        for window in [DockWindow.reader, .equaliser, .queue] where window != moving {
            guard let anchor = current[window], docks[window]?.to != moving else { continue }
            for side in [DockSide.below, .right, .above, .left] {
                let ideal = frame(size: proposed.size, side: side, anchor: anchor)
                let dx = abs(proposed.minX - ideal.minX)
                let dy = abs(proposed.minY - ideal.minY)
                let gap = side.sharesWidth ? (dy, dx) : (dx, dy)
                guard gap.0 <= 14, gap.1 <= 40, gap < distance else { continue }
                let target = Dock(to: window, side: side)
                let candidate = docking(moving, at: target, in: docks)
                guard var frames = layout(reader: reader, sizing: sizing, docks: candidate) else { continue }
                frames[.reader] = reader
                guard overlaps(frames).isEmpty else { continue }
                distance = gap
                best = (target, candidate)
            }
        }
        return best
    }

    /// Temporary constraints never feed back into the stored choices. The two modules can
    /// each move down the reader's column once, and can always be released as a last resort.
    public static func effective(_ chosen: Docks, reader: CGRect, sizing: DockSizing,
                                 area: CGRect) -> (docks: Docks, floating: Set<DockWindow>, queueHeight: CGFloat?) {
        var pinReader = false
        return effective(chosen, reader: reader, sizing: sizing, area: area, pinReader: &pinReader)
    }

    /// The controller needs the decision made before off-screen modules are released.
    /// A module floating solely because of an overlap must not move the reader to a corner.
    public static func effective(_ chosen: Docks, reader: CGRect, sizing: DockSizing, area: CGRect,
                                 pinReader: inout Bool) -> (docks: Docks, floating: Set<DockWindow>, queueHeight: CGFloat?) {
        var docks = chosen
        var sizes = sizing
        var floating = Set<DockWindow>()
        var moved = Set<DockWindow>()
        var queueHeight: CGFloat?

        func frames() -> [DockWindow: CGRect] {
            var result = layout(reader: reader, sizing: sizes, docks: docks) ?? [:]
            result[.reader] = reader
            return result
        }
        func bounds() -> CGRect { frames().values.reduce(reader) { $0.union($1) } }
        func priority() -> [DockWindow] { (order(docks) ?? []).reversed() }
        func release(_ module: DockWindow) {
            docks = leaving(module, in: docks)
            floating.insert(module)
        }
        func moveDown(_ module: DockWindow) {
            docks = leaving(module, in: docks)
            docks = docking(module, at: belowColumn(in: docks), in: docks)
            moved.insert(module)
        }
        func resolveOverlaps() {
            while let pair = overlaps(frames()).first,
                  let last = priority().first(where: { $0 == pair.0 || $0 == pair.1 }) {
                if !moved.contains(last) { moveDown(last) }
                // A failed attempt releases that same module, even when changing its
                // depth has changed which module would now have priority.
                if overlaps(frames()).contains(where: { $0.0 == last || $0.1 == last }) {
                    release(last)
                }
            }
        }

        resolveOverlaps()
        // Leaving can promote a child onto the same side. Re-evaluate the order and
        // eligibility after each move, including a child initially below a side module.
        while bounds().width > area.width,
              let module = priority().first(where: { docks[$0]?.side.sharesWidth == false }) {
            moveDown(module)
        }
        while bounds().height > area.height,
              let module = priority().first(where: { docks[$0]?.side == .above }) {
            moveDown(module)
        }
        resolveOverlaps()

        // Only the queue and what hangs under it consume this vertical allowance.
        // Another column may be taller, independent of the queue.
        if sizes.nativeQueue, let dock = docks[.queue], bounds().height > area.height,
           let queue = frames()[.queue] {
            let below = docks[.equaliser] == Dock(to: .queue, side: .below) ? sizes.equaliser.height : 0
            let available = area.height - (reader.maxY - queue.maxY) - below
            let height = max(dock.side.sharesWidth ? 120 : 180, available)
            if height < queue.height {
                queueHeight = height
                sizes.queue.height = height
            }
        }

        // If the group cannot fit, the reader's top-left is pinned to the area's top-left.
        // Test in reader-relative coordinates, also for screens with a non-zero origin.
        let union = bounds()
        pinReader = union.width > area.width || union.height > area.height
        if pinReader {
            let visible = CGRect(x: reader.minX, y: reader.maxY - area.height,
                                 width: area.width, height: area.height)
            for module in priority() {
                guard let rect = frames()[module] else { continue }
                if rect.minX < visible.minX || rect.maxX > visible.maxX || rect.maxY > visible.maxY
                    || rect.maxY - min(14, rect.height) < visible.minY {
                    release(module)
                }
            }
        }
        return (docks, floating, queueHeight)
    }

    /// Pinning the reader can leave a released window covering the group. Preserve its
    /// on-screen position if possible, otherwise slide it just clear on a free axis.
    public static func clearing(_ frame: CGRect, of group: CGRect, in area: CGRect) -> CGRect {
        guard frame.intersects(group) else { return frame }
        if group.maxX + frame.width <= area.maxX { return frame.offsetBy(dx: group.maxX - frame.minX, dy: 0) }
        if group.minY - frame.height >= area.minY { return frame.offsetBy(dx: 0, dy: group.minY - frame.maxY) }
        return frame
    }

    public static func migrated(_ raw: [String: String]) -> [String: String] {
        var result = raw
        let equaliser = raw["flyingEqualiser"] ?? "hidden"
        result["flyingEqualiser"] = ["free", "docked"].contains(equaliser) ? equaliser : "hidden"
        result["flyingEqualiserLast"] = raw["flyingEqualiserLast"] == "free" ? "free" : "docked"
        result["flyingEqualiserDock"] = Dock(text: raw["flyingEqualiserDock"] ?? "")?.text ?? "reader.below"

        let queue = raw["flyingQueue"] ?? "below"
        let last = raw["flyingQueueLast"]
        result["flyingQueue"] = ["free", "hidden"].contains(queue) ? queue : "docked"
        result["flyingQueueLast"] = last == "free" ? "free" : "docked"
        let oldSide = queue == "free" || queue == "hidden" ? last : queue
        let below = equaliser == "docked" ? "equaliser.below" : "reader.below"
        // An older version may have written a new place without clearing the newer dock key.
        let legacy = raw["flyingQueue"] != nil && (oldSide == "right" || oldSide == "below")
        let kept = legacy ? nil : Dock(text: raw["flyingQueueDock"] ?? "")
        result["flyingQueueDock"] = kept?.text ?? (oldSide == "right" ? "reader.right" : below)
        // A legacy stack put the equaliser immediately under the reader. A stale
        // attachment to the queue would turn that stack into a cycle and reverse it.
        if legacy, result["flyingQueue"] == "docked", result["flyingQueueDock"] == "equaliser.below",
           Dock(text: result["flyingEqualiserDock"] ?? "")?.to == .queue {
            result["flyingEqualiserDock"] = "reader.below"
        }
        return result
    }
}
