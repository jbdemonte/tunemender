import Foundation

extension FlyingDock {
    /// The original three modules keep their own layout keys. Additional modules
    /// form trees rooted at any visible module, including a free-floating one.
    public enum Module: String, CaseIterable, Codable, Sendable {
        case artwork, lyrics, sleepTimer, studio, enhancer
    }

    public struct Placement: Codable, Equatable, Sendable {
        public var frame: CGRect
        public var scale: CGFloat
        public var visible: Bool
        public var parent: String?
        private var edge: String?
        public var side: DockSide? {
            get { edge.flatMap(DockSide.init(rawValue:)) }
            set { edge = newValue?.rawValue }
        }

        public func size(at currentScale: CGFloat, minimum: CGSize) -> CGSize {
            let ratio = currentScale / max(scale, 0.5)
            return CGSize(width: max(minimum.width, frame.width * ratio),
                          height: max(minimum.height, frame.height * ratio))
        }

        public init(frame: CGRect, scale: CGFloat = 1, visible: Bool = true, parent: String? = nil, side: DockSide? = nil) {
            self.frame = frame
            self.scale = scale
            self.visible = visible
            self.parent = parent
            self.edge = side?.rawValue
        }
    }

    public struct ModuleLayout: Sendable {
        public var frames: [String: CGRect]
        public var parents: [String: String] = [:]
    }

    public static func snap(_ name: String, proposed: CGRect, anchors: [String: CGRect],
                            places: [String: Placement], distance: CGFloat = 22) -> Placement {
        var result = Placement(frame: proposed)
        var nearest = CGFloat.infinity
        func dependsOnMoving(_ anchor: String) -> Bool {
            var next: String? = anchor, visited = Set<String>()
            while let key = next, visited.insert(key).inserted {
                if key == name { return true }
                next = places[key]?.parent
            }
            return next != nil
        }
        let stable = anchors.filter { !dependsOnMoving($0.key) }
        for key in stable.keys.sorted() {
            guard let anchor = stable[key] else { continue }
            for side in DockSide.allCases {
                let target = frame(size: proposed.size, side: side, anchor: anchor)
                let delta = hypot(target.minX - proposed.minX, target.minY - proposed.minY)
                guard delta <= distance, delta < nearest,
                      !stable.values.contains(where: { !$0.intersection(target).isEmpty }) else { continue }
                nearest = delta
                result = Placement(frame: target, parent: key, side: side)
            }
        }
        return result
    }

    /// The saved attachment survives a temporarily missing monitor or closed parent.
    /// Resolve parents before children and break cycles from corrupt saved defaults.
    public static func modules(anchors: [String: CGRect], places: [String: Placement], screens: [CGRect]) -> ModuleLayout {
        var result = ModuleLayout(frames: anchors)
        let areas = screens.filter { !$0.isEmpty }
        guard !areas.isEmpty else { return result }
        var pending = places.filter { $0.value.visible && !$0.value.frame.isEmpty && anchors[$0.key] == nil }
        while !pending.isEmpty {
            let keys = pending.keys.sorted()
            let key = keys.first { key in
                guard let parent = pending[key]?.parent else { return true }
                return pending[parent] == nil
            } ?? keys[0]
            guard let choice = pending.removeValue(forKey: key) else { continue }
            let occupied = Array(result.frames.values)
            let proposed = choice.frame
            if let parent = choice.parent, let anchor = result.frames[parent], let side = choice.side {
                let target = frame(size: proposed.size, side: side, anchor: anchor)
                if areas.contains(where: { $0.contains(target) }), !occupied.contains(where: { !$0.intersection(target).isEmpty }) {
                    result.frames[key] = target
                    result.parents[key] = parent
                    continue
                }
            }
            func overlap(_ area: CGRect) -> CGFloat {
                let part = proposed.intersection(area)
                return part.isNull ? 0 : part.width * part.height
            }
            let area = areas.dropFirst().reduce(areas[0]) { overlap($1) > overlap($0) ? $1 : $0 }
            let size = CGSize(width: min(proposed.width, area.width), height: min(proposed.height, area.height))
            let preferred = CGPoint(x: max(area.minX, min(proposed.minX, area.maxX - size.width)),
                                    y: max(area.minY, min(proposed.minY, area.maxY - size.height)))
            let initial = CGRect(origin: preferred, size: size)
            if !occupied.contains(where: { !$0.intersection(initial).isEmpty }) {
                result.frames[key] = initial
                continue
            }
            let xs = [preferred.x, area.minX, area.maxX - size.width] + occupied.flatMap { [$0.minX - size.width, $0.maxX] }
            let ys = [preferred.y, area.minY, area.maxY - size.height] + occupied.flatMap { [$0.minY - size.height, $0.maxY] }
            var best = initial, distance = CGFloat.infinity
            for x in xs {
                for y in ys {
                    let target = CGRect(x: x, y: y, width: size.width, height: size.height)
                    let delta = hypot(x - preferred.x, y - preferred.y)
                    guard area.contains(target), delta < distance,
                          !occupied.contains(where: { !$0.intersection(target).isEmpty }) else { continue }
                    best = target
                    distance = delta
                }
            }
            result.frames[key] = best
        }
        return result
    }
}
