import XCTest
@testable import TuneMenderCore

final class EqualiserTests: XCTestCase {
    private let suite = "EqualiserTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testDefaultIsFlatAndOff() {
        let equaliser = Equaliser()
        XCTAssertFalse(equaliser.enabled)
        XCTAssertEqual(equaliser.gains, Array(repeating: 0, count: 10))
        XCTAssertTrue(equaliser.isFlat)
        XCTAssertEqual(equaliser.headroom, 0)
        XCTAssertEqual(equaliser.preset, Equaliser.Preset.flat)
    }

    func testSetClampsAndIgnoresUnknownBands() {
        var equaliser = Equaliser()
        equaliser.set(40, band: 0)
        XCTAssertEqual(equaliser.gains[0], Equaliser.range)
        equaliser.set(-40, band: 9)
        XCTAssertEqual(equaliser.gains[9], -Equaliser.range)
        let before = equaliser.gains
        equaliser.set(5, band: 10)
        equaliser.set(5, band: -1)
        XCTAssertEqual(equaliser.gains, before)
    }

    func testHeadroom() {
        XCTAssertEqual(Equaliser().headroom, 0)
        XCTAssertEqual(Equaliser(gains: Equaliser.Preset.bass.gains).headroom, -6)
        XCTAssertEqual(Equaliser(gains: [-1, -2, -3, -4, -5, -6, -7, -8, -9, -10]).headroom, 0)
    }

    func testEveryPresetIsFoundAgain() {
        for preset in Equaliser.Preset.allCases {
            XCTAssertEqual(Equaliser(gains: preset.gains).preset, Optional(preset), preset.rawValue)
        }
    }

    func testPresetIsNilForACustomCurveAndTolerantUpToAFifthOfADecibel() {
        var changed = Equaliser(gains: Equaliser.Preset.rock.gains)
        changed.set(Equaliser.Preset.rock.gains[0] + 1, band: 0)
        XCTAssertNil(changed.preset)

        var close = Equaliser(gains: Equaliser.Preset.bass.gains)
        close.gains[2] += 0.04
        XCTAssertEqual(close.preset, Equaliser.Preset.bass)
    }

    func testEveryPresetHasTenValuesWithinTheRange() {
        for preset in Equaliser.Preset.allCases {
            XCTAssertEqual(preset.gains.count, Equaliser.frequencies.count, preset.rawValue)
            XCTAssertTrue(preset.gains.allSatisfy { abs($0) <= Equaliser.range }, preset.rawValue)
        }
    }

    func testJSONRoundTrip() throws {
        let equaliser = Equaliser(enabled: true, gains: Equaliser.Preset.jazz.gains)
        let copy = try JSONDecoder().decode(Equaliser.self, from: JSONEncoder().encode(equaliser))
        XCTAssertEqual(copy, equaliser)
        XCTAssertEqual(copy.preset, Equaliser.Preset.jazz)
        XCTAssertTrue(copy.enabled)
    }

    func testJSONWithAMissingFieldGivesTheDefault() throws {
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data("{}".utf8))
        XCTAssertFalse(equaliser.enabled)
        XCTAssertEqual(equaliser.gains, Array(repeating: 0, count: 10))
    }

    func testJSONWithThreeGainsIsCompletedWithSilence() throws {
        let json = #"{"enabled":true,"gains":[1,2,3]}"#
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data(json.utf8))
        XCTAssertTrue(equaliser.enabled)
        XCTAssertEqual(equaliser.gains, [1, 2, 3, 0, 0, 0, 0, 0, 0, 0])
    }

    func testJSONWithFourteenGainsIsCutToTen() throws {
        let json = "{\"gains\":[" + (1...14).map { "\($0)" }.joined(separator: ",") + "]}"
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data(json.utf8))
        XCTAssertEqual(equaliser.gains, (1...10).map { Double($0) })
    }

    func testJSONWithAValueAboveTheRangeIsBroughtBackIn() throws {
        let json = #"{"gains":[40,0,0,0,0,0,0,0,0,0]}"#
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data(json.utf8))
        XCTAssertEqual(equaliser.gains[0], Equaliser.range)
    }

    func testLoadWithoutSavedValueGivesTheDefault() {
        XCTAssertEqual(Equaliser.load(defaults), Equaliser())
    }

    func testLoadWithACorruptValueGivesTheDefault() {
        defaults.set("not json", forKey: "playerEqualiser")
        XCTAssertEqual(Equaliser.load(defaults), Equaliser())
        defaults.set(Data("not json".utf8), forKey: "playerEqualiser")
        XCTAssertEqual(Equaliser.load(defaults), Equaliser())
    }

    func testSaveAndLoad() {
        let equaliser = Equaliser(enabled: true, gains: Equaliser.Preset.vocal.gains)
        equaliser.save(defaults)
        XCTAssertEqual(Equaliser.load(defaults), equaliser)
    }
}
