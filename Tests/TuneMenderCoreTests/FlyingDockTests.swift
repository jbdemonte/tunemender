import XCTest
@testable import TuneMenderCore

final class FlyingDockTests: XCTestCase {
    typealias Docks = FlyingDock.Docks
    private let reader = CGRect(x: 100, y: 200, width: 470, height: 180)
    private let native = DockSizing(reader: CGSize(width: 470, height: 180),
                                    equaliser: CGSize(width: 470, height: 312),
                                    queue: CGSize(width: 600, height: 270), nativeQueue: true)
    private let down = Dock(to: .reader, side: .below)
    private let right = Dock(to: .reader, side: .right)
    private let underEQ = Dock(to: .equaliser, side: .below)

    private func area(_ width: CGFloat, _ height: CGFloat = 1200) -> CGRect {
        CGRect(x: -2000, y: 500, width: width, height: height)
    }

    private func valid(_ docks: Docks, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotNil(FlyingDock.order(docks), file: file, line: line)
        XCTAssertEqual(Set(docks.values).count, docks.count, file: file, line: line)
        XCTAssertEqual(FlyingDock.repaired(docks, visible: Set(docks.keys)), docks, file: file, line: line)
    }

    func testTextFramesAndOrder() {
        for window in DockWindow.allCases {
            for side in DockSide.allCases {
                let dock = Dock(to: window, side: side)
                XCTAssertEqual(Dock(text: dock.text), dock)
                XCTAssertEqual(side.opposite.opposite, side)
            }
        }
        for bad in ["", "reader", "reader..left", "reader.right.", "queue.x", "x.right", " reader.left"] {
            XCTAssertNil(Dock(text: bad))
        }
        let size = CGSize(width: 80, height: 30)
        let expected: [DockSide: CGPoint] = [.below: CGPoint(x: 100, y: 170), .above: CGPoint(x: 100, y: 380),
                                             .left: CGPoint(x: 20, y: 350), .right: CGPoint(x: 570, y: 350)]
        for (side, origin) in expected {
            XCTAssertEqual(FlyingDock.frame(size: size, side: side, anchor: reader), CGRect(origin: origin, size: size))
        }
        XCTAssertEqual(FlyingDock.order([:]), [])
        XCTAssertEqual(FlyingDock.order([.equaliser: right, .queue: down]), [.queue, .equaliser])
        XCTAssertEqual(FlyingDock.order([.queue: down, .equaliser: Dock(to: .queue, side: .left)]), [.queue, .equaliser])
        XCTAssertEqual(FlyingDock.order([.queue: underEQ, .equaliser: down]), [.equaliser, .queue])
        for bad: Docks in [[.queue: underEQ], [.queue: Dock(to: .queue, side: .left)],
                           [.queue: underEQ, .equaliser: Dock(to: .queue, side: .left)], [.reader: right]] {
            XCTAssertNil(FlyingDock.order(bad))
            XCTAssertNil(FlyingDock.layout(reader: reader, sizing: native, docks: bad))
        }
    }

    func testArrivalDepartureChainsAndEdges() throws {
        for side in DockSide.allCases {
            let at = Dock(to: .reader, side: side)
            for (arriving, old) in [(DockWindow.queue, DockWindow.equaliser), (.equaliser, .queue)] {
                let start = FlyingDock.docking(old, at: at, in: [:])
                XCTAssertEqual(start, [old: at])
                let chain = FlyingDock.docking(arriving, at: at, in: start)
                valid(chain)
                XCTAssertEqual(chain, [arriving: at, old: Dock(to: arriving, side: side)])
                let frames = try XCTUnwrap(FlyingDock.layout(reader: reader, sizing: native, docks: chain))
                let a = try XCTUnwrap(frames[arriving])
                let b = try XCTUnwrap(frames[old])
                XCTAssertEqual(a, FlyingDock.frame(size: a.size, side: side, anchor: reader))
                XCTAssertEqual(b, FlyingDock.frame(size: b.size, side: side, anchor: a))
                XCTAssertEqual(frames[.queue]?.width, side.sharesWidth ? 470 : 600)
                XCTAssertEqual(frames[.equaliser]?.size, native.equaliser)
                XCTAssertEqual(FlyingDock.sharedEdges(chain), [.reader: [side], arriving: [side, side.opposite],
                                                               old: [side.opposite]])
                XCTAssertEqual(FlyingDock.leaving(arriving, in: chain), start)
                XCTAssertEqual(FlyingDock.leaving(old, in: chain), [arriving: at])
                XCTAssertEqual(FlyingDock.leaving(old, in: [:]), [:])
            }
        }
    }

    func testSizing() {
        var sizing = native
        sizing.queue = CGSize(width: 100, height: 50)
        let anchor = CGSize(width: 456, height: 120)
        XCTAssertEqual(sizing.size(of: .queue, dock: nil, anchorSize: anchor), CGSize(width: 260, height: 120))
        for side in DockSide.allCases {
            let dock = Dock(to: .equaliser, side: side)
            XCTAssertEqual(sizing.size(of: .queue, dock: dock, anchorSize: anchor),
                           side.sharesWidth ? CGSize(width: 456, height: 120) : CGSize(width: 260, height: 180))
        }
        sizing.nativeQueue = false
        XCTAssertEqual(sizing.size(of: .queue, dock: down, anchorSize: anchor), sizing.queue)
        XCTAssertEqual(sizing.size(of: .queue, dock: nil, anchorSize: anchor), sizing.queue)
    }

    func testMagnetDistancesAndDisplacement() {
        for side in DockSide.allCases {
            let frame = FlyingDock.frame(size: native.equaliser, side: side, anchor: reader)
            func target(_ gap: CGFloat, _ alignment: CGFloat) -> Dock? {
                let proposed = frame.offsetBy(dx: side.sharesWidth ? alignment : gap, dy: side.sharesWidth ? gap : alignment)
                return FlyingDock.magnet(moving: .equaliser, proposed: proposed, reader: reader, sizing: native, docks: [:])?.dock
            }
            XCTAssertEqual(target(14, 40), Dock(to: .reader, side: side))
            XCTAssertNil(target(-15, 0))
            XCTAssertNil(target(0, -41))
        }
        let proposed = FlyingDock.frame(size: native.equaliser, side: .below, anchor: reader)
        let arrival = FlyingDock.magnet(moving: .equaliser, proposed: proposed, reader: reader,
                                        sizing: native, docks: [.queue: down])
        XCTAssertEqual(arrival?.docks, [.equaliser: down, .queue: underEQ])
        let child = FlyingDock.magnet(moving: .queue, proposed: proposed.offsetBy(dx: 0, dy: -312),
                                      reader: reader, sizing: native, docks: [.equaliser: down])
        XCTAssertEqual(child?.dock, underEQ)
    }

    func testMagnetChecksTheNewWidthAndAllOverlaps() {
        let below = FlyingDock.frame(size: native.queue, side: .below, anchor: reader)
        var raw = native
        raw.nativeQueue = false
        XCTAssertNil(FlyingDock.magnet(moving: .queue, proposed: below, reader: reader,
                                       sizing: raw, docks: [.equaliser: right]))
        XCTAssertEqual(FlyingDock.magnet(moving: .queue, proposed: below, reader: reader,
                                         sizing: native, docks: [.equaliser: right])?.dock, down)
        let a = reader.offsetBy(dx: 466, dy: 0)
        XCTAssertTrue(FlyingDock.overlaps([.reader: reader, .queue: a]).isEmpty)
        XCTAssertEqual(FlyingDock.overlaps([.reader: reader, .queue: a.offsetBy(dx: -1, dy: 0)]).count, 1)
    }

    func testMagnetRanksGapThenAlignmentThenAnchorAndSide() {
        // Tiny strips make multiple candidates reachable simultaneously.
        let small = CGRect(x: 0, y: 0, width: 10, height: 10)
        let sizing = DockSizing(reader: small.size, equaliser: small.size, queue: small.size, nativeQueue: false)
        func pick(_ x: CGFloat, _ y: CGFloat, _ docks: Docks = [:]) -> Dock? {
            FlyingDock.magnet(moving: .queue, proposed: small.offsetBy(dx: x, dy: y),
                              reader: small, sizing: sizing, docks: docks)?.dock
        }
        XCTAssertEqual(pick(10, -9), right)
        XCTAssertEqual(pick(12, -8), right)
        XCTAssertEqual(pick(10, -10), down)
        XCTAssertEqual(pick(10, 10), right)
        XCTAssertEqual(pick(-10, 10), Dock(to: .reader, side: .above))
        XCTAssertEqual(pick(5, -10, [.equaliser: right]), down)
        XCTAssertEqual(pick(6, -10, [.equaliser: right]), underEQ)
    }

    func testRepairsOnlyActiveDocksAndQueueWinsDuplicates() {
        let loop: Docks = [.queue: underEQ, .equaliser: Dock(to: .queue, side: .left)]
        let both: Set<DockWindow> = [.queue, .equaliser]
        XCTAssertEqual(FlyingDock.repaired(loop, visible: both),
                       [.queue: down, .equaliser: Dock(to: .reader, side: .left)])
        XCTAssertEqual(FlyingDock.repaired([.queue: underEQ, .equaliser: down], visible: [.queue]), [.queue: down])
        XCTAssertEqual(FlyingDock.repaired([.queue: underEQ], visible: both), [.queue: down])
        XCTAssertEqual(FlyingDock.repaired([.queue: right, .equaliser: right], visible: both),
                       [.queue: right, .equaliser: Dock(to: .queue, side: .right)])
        XCTAssertEqual(FlyingDock.repaired([.queue: Dock(to: .queue, side: .below)], visible: both), [.queue: down])
    }

    func testMigrationIsIdempotent() {
        for queue in [nil, "below", "right", "free", "hidden"] as [String?] {
            for eq in [nil, "hidden", "free", "docked"] as [String?] {
                for last in [nil, "below", "right", "free"] as [String?] {
                    var raw: [String: String] = [:]
                    raw["flyingQueue"] = queue
                    raw["flyingEqualiser"] = eq
                    raw["flyingQueueLast"] = last
                    raw["flyingEqualiserLast"] = last == nil ? nil : "free"
                    let result = FlyingDock.migrated(raw)
                    let inactive = queue == "free" || queue == "hidden"
                    let onRight = (inactive ? last : queue) == "right"
                    XCTAssertEqual(result["flyingQueue"], inactive ? queue : "docked")
                    XCTAssertEqual(result["flyingQueueLast"], last == "free" ? "free" : "docked")
                    XCTAssertEqual(result["flyingEqualiser"], eq ?? "hidden")
                    XCTAssertEqual(result["flyingEqualiserLast"], last == nil ? "docked" : "free")
                    XCTAssertEqual(result["flyingEqualiserDock"], "reader.below")
                    XCTAssertEqual(result["flyingQueueDock"], onRight ? "reader.right" : eq == "docked" ? "equaliser.below" : "reader.below")
                    XCTAssertEqual(result, FlyingDock.migrated(result))
                }
            }
        }
        let fresh = FlyingDock.migrated([:])
        XCTAssertEqual(FlyingDock.migrated(fresh.mapValues { _ in "?" }), fresh)
        let current = fresh.merging(["flyingQueueDock": "reader.left", "flyingEqualiserDock": "queue.above"]) { $1 }
        XCTAssertEqual(FlyingDock.migrated(current), current)
    }

    func testLegacyPlaceOverridesAStaleDockAfterDowngrade() {
        for place in ["right", "below", "hidden", "free"] {
            let raw = ["flyingQueue": place, "flyingQueueLast": "right", "flyingQueueDock": "equaliser.left",
                       "flyingEqualiser": "docked"]
            let result = FlyingDock.migrated(raw)
            XCTAssertEqual(result["flyingQueueDock"], place == "below" ? "equaliser.below" : "reader.right")
            XCTAssertEqual(result, FlyingDock.migrated(result))
        }
    }

    func testLegacyStackDoesNotReverseWhenAStaleEqualiserDockPointsBack() {
        let raw = ["flyingQueue": "below", "flyingEqualiser": "docked", "flyingEqualiserDock": "queue.below"]
        let result = FlyingDock.migrated(raw)
        XCTAssertEqual(result["flyingQueueDock"], "equaliser.below")
        XCTAssertEqual(result["flyingEqualiserDock"], "reader.below")
        XCTAssertEqual(result, FlyingDock.migrated(result))
        let compatible = raw.merging(["flyingEqualiserDock": "reader.left"]) { $1 }
        XCTAssertEqual(FlyingDock.migrated(compatible)["flyingEqualiserDock"], "reader.left")
    }

    func testOversizedClassicPlaylistClearsThePinnedReader() {
        let visible = area(1920, 1050)
        let player = CGRect(x: 800, y: 200, width: 550, height: 232)
        let sizes = DockSizing(reader: player.size, equaliser: player.size,
                               queue: CGSize(width: 600, height: 1392), nativeQueue: false)
        let chosen: Docks = [.queue: Dock(to: .reader, side: .left)]
        var pin = false
        let result = FlyingDock.effective(chosen, reader: player, sizing: sizes, area: visible, pinReader: &pin)
        XCTAssertTrue(pin)
        XCTAssertEqual(result.floating, [.queue])
        let pinned = CGRect(x: visible.minX, y: visible.maxY - player.height, width: player.width, height: player.height)
        let old = CGRect(x: visible.minX + 200, y: visible.maxY - sizes.queue.height,
                         width: sizes.queue.width, height: sizes.queue.height)
        let moved = FlyingDock.clearing(old, of: pinned, in: visible)
        XCTAssertEqual(moved, old.offsetBy(dx: 350, dy: 0))
        XCTAssertEqual(FlyingDock.clearing(moved, of: pinned, in: visible), moved)
        let wide = CGRect(x: visible.minX, y: pinned.minY, width: 1600, height: 232)
        XCTAssertEqual(FlyingDock.clearing(wide, of: pinned, in: visible).maxY, pinned.minY)
        XCTAssertEqual(FlyingDock.effective(chosen, reader: player, sizing: sizes, area: area(1920, 1600)).docks, chosen)
    }

    func testEffectiveOverlapAndWidthHaveStablePriority() {
        var sizes = native
        sizes.nativeQueue = false
        let shaded = CGRect(x: 50, y: 500, width: 470, height: 14)
        sizes.reader = shaded.size
        for first in [DockWindow.queue, .equaliser] {
            var chosen: Docks = [first: first == .queue ? down : right]
            chosen[.queue] = down
            chosen[.equaliser] = right
            let result = FlyingDock.effective(chosen, reader: shaded, sizing: sizes, area: area(2000))
            XCTAssertEqual(result.docks, [.queue: down, .equaliser: Dock(to: .queue, side: .below)])
            XCTAssertEqual(chosen, [.queue: down, .equaliser: right])
            sizes.queue.width = 470
            chosen[.queue] = Dock(to: .reader, side: .left)
            let narrow = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: area(950))
            XCTAssertEqual(narrow.docks, [.queue: chosen[.queue]!, .equaliser: down])
            sizes.queue.width = 600
        }
    }

    func testOverlapThatSurvivesRelocationReleasesOnlyTheMovedModule() {
        var sizes = native
        sizes.nativeQueue = false
        let chosen: Docks = [.equaliser: right, .queue: Dock(to: .equaliser, side: .left)]
        var pin = false
        let result = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: area(2000), pinReader: &pin)
        XCTAssertEqual(result.docks, [.equaliser: right])
        XCTAssertEqual(result.floating, [.queue])
        XCTAssertFalse(pin)
        let short = FlyingDock.effective([.queue: down], reader: reader, sizing: sizes, area: area(900, 180),
                                         pinReader: &pin)
        XCTAssertTrue(pin)
        XCTAssertEqual(short.floating, [.queue])
    }

    func testScreenFallbacksAndHeightAreTemporary() throws {
        var sizes = native
        let chain: Docks = [.queue: right, .equaliser: Dock(to: .queue, side: .below)]
        let stack: Docks = [.queue: down, .equaliser: Dock(to: .queue, side: .below)]
        let narrow = FlyingDock.effective(chain, reader: reader, sizing: sizes, area: area(900, 700))
        XCTAssertEqual(narrow.docks, stack)
        XCTAssertEqual(narrow.queueHeight, 208)
        XCTAssertEqual(FlyingDock.effective(chain, reader: reader, sizing: sizes, area: area(2000)).docks, chain)
        let above: Docks = [.queue: Dock(to: .reader, side: .above)]
        XCTAssertEqual(FlyingDock.effective(above, reader: reader, sizing: sizes, area: area(900, 400)).queueHeight, 220)
        XCTAssertEqual(FlyingDock.effective(above, reader: reader, sizing: sizes, area: area(900, 400)).docks, [.queue: down])
        XCTAssertEqual(FlyingDock.effective(above, reader: reader, sizing: sizes, area: area(900)).docks, above)
        sizes.queue.height = 1400
        for side in [DockSide.left, .right] {
            let chosen: Docks = [.queue: Dock(to: .reader, side: side)]
            let result = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: area(1500, 500))
            XCTAssertEqual(result.docks, chosen)
            XCTAssertEqual(result.queueHeight, 500)
            XCTAssertEqual(FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: area(1500, 150)).queueHeight, 180)
        }
        XCTAssertEqual(FlyingDock.effective(stack, reader: reader, sizing: sizes, area: area(900, 250)).queueHeight, 120)
        XCTAssertEqual(FlyingDock.effective(stack, reader: reader, sizing: sizes, area: area(900, 250)).floating, [.equaliser])
        sizes.nativeQueue = false
        let result = FlyingDock.effective(stack, reader: reader, sizing: sizes, area: area(900, 600))
        XCTAssertNil(result.queueHeight)
        XCTAssertEqual(result.floating, [.equaliser])
        let layout = try XCTUnwrap(FlyingDock.layout(reader: reader, sizing: sizes, docks: result.docks))
        XCTAssertEqual(layout[.queue]?.size, sizes.queue)
        XCTAssertEqual(FlyingDock.effective(stack, reader: reader, sizing: sizes, area: area(900, 2200)).docks, stack)
    }

    func testDeliberateMoveDuringFallbackAndRelaunch() {
        for moving in [DockWindow.queue, .equaliser] {
            var sizes = native
            let old: DockWindow = moving == .queue ? .equaliser : .queue
            if moving == .queue { sizes.queue.width = 300 }
            let narrow = area(moving == .queue ? 900 : 1000)
            var chosen = [old: right]
            valid(chosen)
            let seen = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: narrow)
            XCTAssertEqual(seen.docks, [old: down])
            let target = FlyingDock.frame(size: sizes.size(of: moving, dock: nil, anchorSize: .zero),
                                          side: .right, anchor: reader)
            let magnet = FlyingDock.magnet(moving: moving, proposed: target, reader: reader, sizing: sizes, docks: seen.docks)
            XCTAssertEqual(magnet?.dock, right)
            chosen = FlyingDock.docking(moving, at: right, in: chosen)
            valid(chosen)
            XCTAssertEqual(chosen, [moving: right, old: Dock(to: moving, side: .right)])
            let shown = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: narrow)
            XCTAssertEqual(shown.docks, [moving: right, old: down])
            let restored = FlyingDock.repaired(chosen, visible: Set(chosen.keys))
            valid(restored)
            XCTAssertEqual(FlyingDock.effective(restored, reader: reader, sizing: sizes, area: area(2000)).docks, chosen)
            let free = FlyingDock.leaving(moving, in: chosen)
            valid(free)
            XCTAssertEqual(free, [old: right])
        }
    }

    func testEveryValidPairAcrossScreenSizes() throws {
        for first in [DockWindow.queue, .equaliser] {
            let second: DockWindow = first == .queue ? .equaliser : .queue
            for side in DockSide.allCases {
                for target in [DockWindow.reader, first] {
                    for other in DockSide.allCases where target != .reader || other != side {
                        let a = Dock(to: .reader, side: side)
                        let b = Dock(to: target, side: other)
                        let chosen = [first: a, second: b]
                        valid(chosen)
                        for window in [first, second] {
                            let remaining = FlyingDock.leaving(window, in: chosen)
                            valid(remaining)
                            for anchor in DockWindow.allCases {
                                valid(FlyingDock.docking(window, at: Dock(to: anchor, side: side), in: remaining))
                            }
                        }
                        for isNative in [false, true] {
                            var sizes = native
                            sizes.nativeQueue = isNative
                            for screen in [area(420, 160), area(650, 400), area(970, 580), area(2000)] {
                                let result = FlyingDock.effective(chosen, reader: reader, sizing: sizes, area: screen)
                                let reverse = FlyingDock.effective([second: b, first: a], reader: reader,
                                                                   sizing: sizes, area: screen)
                                XCTAssertEqual(result.docks, reverse.docks)
                                XCTAssertEqual(result.queueHeight, reverse.queueHeight)
                                XCTAssertEqual(result.floating, reverse.floating)
                                valid(result.docks)
                                XCTAssertEqual(result.floating, Set(chosen.keys).subtracting(result.docks.keys))
                                var shown = sizes
                                if let height = result.queueHeight {
                                    XCTAssertTrue(isNative)
                                    shown.queue.height = height
                                }
                                var frames = try XCTUnwrap(FlyingDock.layout(reader: reader, sizing: shown, docks: result.docks))
                                frames[.reader] = reader
                                XCTAssertTrue(FlyingDock.overlaps(frames).isEmpty)
                            }
                        }
                    }
                }
            }
        }
    }

    func testHideShowAndReset() {
        var docks = FlyingDock.reset([.queue: down], free: [.equaliser])
        valid(docks)
        XCTAssertEqual(docks, [.queue: underEQ, .equaliser: down])
        docks = FlyingDock.leaving(.equaliser, in: docks)
        valid(docks)
        XCTAssertEqual(docks, [.queue: down])
        docks = FlyingDock.docking(.equaliser, at: down, in: docks)
        valid(docks)
        XCTAssertEqual(docks, [.queue: underEQ, .equaliser: down])
        XCTAssertEqual(FlyingDock.reset([:], free: [.queue, .equaliser]), docks)
        XCTAssertEqual(FlyingDock.reset([:], free: []), [:])
        XCTAssertEqual(FlyingDock.docking(.queue, at: underEQ, in: [:]), [.queue: down])
        XCTAssertEqual(FlyingDock.reset([.equaliser: right], free: [.queue]), [.equaliser: right, .queue: down])
    }
}
