import XCTest
@testable import TuneMenderCore

final class BoothKeymapTests: XCTestCase {
    private let suite = "BoothKeymapTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func checkInvariant(_ map: BoothKeymap, line: UInt = #line) {
        // The pads and the three ways of showing the decks: no key until one is chosen.
        let keyless: Set<BoothKeymap.Action> = [.pad1, .pad2, .pad3, .pad4, .pad5, .pad6, .pad7, .pad8,
                                                .viewA, .viewBoth, .viewB]
        for action in BoothKeymap.Action.allCases {
            guard let code = map.key(for: action) else {
                XCTAssertTrue(keyless.contains(action), "\(action) has no key", line: line)
                continue
            }
            XCTAssertTrue(BoothKeymap.isAssignable(code), line: line)
            XCTAssertEqual(map.action(for: code), action, line: line)
        }
    }

    func testFrenchPlayAndHoldBackSwapAndSurviveReload() {
        var map = BoothKeymap(defaults: defaults)
        XCTAssertEqual(map, .factory)
        XCTAssertEqual(map.action(for: 12), .playA) // A on a French keyboard
        XCTAssertEqual(map.action(for: 0), .slowA) // Q
        XCTAssertEqual(map.assign(0, to: .playA), .swapped(.slowA))
        map.save(to: defaults)
        let loaded = BoothKeymap(defaults: defaults)
        XCTAssertEqual(loaded, map)
        XCTAssertEqual(loaded.action(for: 0), .playA)
        XCTAssertEqual(loaded.action(for: 12), .slowA)
        checkInvariant(loaded)
    }

    func testReservedPositionsCannotBeAssigned() {
        var map = BoothKeymap.factory
        let reserved: [UInt16] = [36, 76, 48, 49, 51, 117, 53, 55, 63, 122, 64, 90, 123, 124, 125, 126, .max]
        for code in reserved {
            XCTAssertEqual(map.assign(code, to: .mix), .reserved)
            XCTAssertNil(map.action(for: code))
        }
        XCTAssertEqual(map, .factory)
    }

    func testResetOneSwapsWithCurrentOwnerAndResetAllPersists() {
        var map = BoothKeymap.factory
        XCTAssertEqual(map.assign(8, to: .playA), .assigned)
        XCTAssertEqual(map.assign(12, to: .mix), .assigned)
        XCTAssertEqual(map.reset(.playA), .swapped(.mix))
        XCTAssertEqual(map.action(for: 12), .playA)
        XCTAssertEqual(map.action(for: 8), .mix)
        XCTAssertNil(map.action(for: 46))
        checkInvariant(map)
        map.save(to: defaults)
        map = .factory
        map.save(to: defaults)
        XCTAssertEqual(BoothKeymap(defaults: defaults), .factory)
    }

    func testLoadIgnoresUnknownReservedAndMalformedEntries() {
        defaults.set(["futureAction": 3, "cueA": 123, "playA": -1, "fastB": "a",
                      "slowB": false, "cueB": 6.5, "mix": 9] as [String: Any], forKey: "boothKeys")
        let map = BoothKeymap(defaults: defaults)
        var expected = BoothKeymap.factory
        expected.assign(9, to: .mix)
        XCTAssertEqual(map, expected)
        checkInvariant(map)
    }

    func testDuplicateUsesOwnDefaultOrFirstFreeDefaultInDeclarationOrder() {
        defaults.set(["loopA": 5, "playA": 5, "syncA": 5, "cueA": 12], forKey: "boothKeys")
        var map = BoothKeymap(defaults: defaults)
        XCTAssertEqual(map.action(for: 5), .playA)
        XCTAssertEqual(map.action(for: 13), .syncA)
        XCTAssertEqual(map.action(for: 14), .loopA)
        checkInvariant(map)

        defaults.set(["mix": 5, "playA": 5, "cueA": 46, "cueB": 9], forKey: "boothKeys")
        map = BoothKeymap(defaults: defaults)
        XCTAssertEqual(map.action(for: 5), .playA)
        XCTAssertEqual(map.action(for: 46), .cueA)
        XCTAssertEqual(map.key(for: .mix), UInt16(18)) // first free factory position
        XCTAssertEqual(map.action(for: 9), .cueB)
        checkInvariant(map)
    }

    func testPadsHaveNoKeyUntilOneIsChosenAndCanBeClearedAgain() {
        var map = BoothKeymap.factory
        let pads: [BoothKeymap.Action] = [.pad1, .pad2, .pad3, .pad4, .pad5, .pad6, .pad7, .pad8]
        for action in pads {
            XCTAssertNil(map.key(for: action), "\(action) starts without a key")
        }
        XCTAssertEqual(map.assign(8, to: .pad1), .assigned)
        XCTAssertEqual(map.action(for: 8), .pad1)
        map.save(to: defaults)
        XCTAssertEqual(BoothKeymap(defaults: defaults).key(for: .pad1), UInt16(8))
        XCTAssertEqual(map.reset(.pad1), .cleared)
        XCTAssertNil(map.key(for: .pad1))
        XCTAssertNil(map.action(for: 8))
        checkInvariant(map)
    }

    func testKeyUpBelongsToOriginalActionAfterReassignment() {
        var input = BoothKeyInput(), map = BoothKeymap.factory
        XCTAssertEqual(input.press(0, in: map), .slowA)
        map.assign(0, to: .cueB)
        XCTAssertEqual(input.intercept(0, down: false, repeating: false, modified: true), .release(.slowA))
        XCTAssertEqual(input.intercept(0, down: false, repeating: false, modified: false), .pass)
        XCTAssertEqual(input.press(0, in: map), .cueB)
    }

    func testCaptureReleasesHeldActionsAndOwnsPressesThroughKeyUp() {
        var input = BoothKeyInput()
        for code: UInt16 in [18, 40, 1] { _ = input.press(code, in: .factory) }
        XCTAssertEqual(Set(input.listen(for: .playA)), [.cueA, .slowB, .fastA])
        XCTAssertEqual(input.intercept(18, down: true, repeating: true, modified: false), .consumed)
        XCTAssertEqual(input.intercept(18, down: false, repeating: false, modified: false), .consumed)
        XCTAssertEqual(input.intercept(123, down: true, repeating: false, modified: false), .reserved)
        XCTAssertEqual(input.intercept(3, down: true, repeating: false, modified: true), .modified)
        XCTAssertEqual(input.listening, .playA)
        XCTAssertEqual(input.intercept(0, down: true, repeating: false, modified: false), .assign(.playA))
        XCTAssertNil(input.listening)
        for code: UInt16 in [0, 40, 1, 123, 3] {
            XCTAssertEqual(input.intercept(code, down: true, repeating: true, modified: false), .consumed)
            XCTAssertEqual(input.intercept(code, down: false, repeating: false, modified: false), .consumed)
        }
        XCTAssertTrue(input.releaseAll().isEmpty)
        XCTAssertEqual(input.intercept(123, down: true, repeating: false, modified: false), .pass)
    }

    func testEscapeCancelsCaptureWithoutLeakingItsRepeatOrRelease() {
        var input = BoothKeyInput()
        _ = input.listen(for: .playA)
        XCTAssertEqual(input.intercept(53, down: true, repeating: false, modified: false), .consumed)
        XCTAssertNil(input.listening)
        XCTAssertEqual(input.intercept(53, down: true, repeating: true, modified: false), .consumed)
        XCTAssertEqual(input.intercept(53, down: false, repeating: false, modified: false), .consumed)
        XCTAssertEqual(input.intercept(53, down: true, repeating: false, modified: false), .pass)
    }

    func testFreshPressAfterLostReleaseLeavesRepeatsToTheTextField() {
        var input = BoothKeyInput()
        XCTAssertEqual(input.press(0, in: .factory), .slowA)
        XCTAssertEqual(input.intercept(0, down: true, repeating: false, modified: false), .release(.slowA))
        // The window routes this fresh press to the search field.
        XCTAssertEqual(input.intercept(0, down: true, repeating: true, modified: false), .pass)
        XCTAssertEqual(input.intercept(0, down: false, repeating: false, modified: false), .pass)
    }
}
