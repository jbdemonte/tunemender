import XCTest
@testable import TuneMenderCore

final class EqualiserTests: XCTestCase {
    private let suite = "EqualiserTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    func testPlaybackBandsAndBypass() {
        let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
        let flat = [Double](repeating: 0, count: 10)
        let curve: [Double] = [-10, 9.25, 2, 0, -1, -4, 1, 3, 4, 4]
        func check(_ enabled: Bool, _ gains: [Double], preamp: Double, global: Double, bypassed: Bool) {
            let eq = Equaliser(enabled: enabled, gains: gains, preamp: preamp)
            XCTAssertEqual(eq.bands.map(\.frequency), frequencies)
            XCTAssertEqual(eq.bands.map(\.gain), gains)
            XCTAssertEqual(eq.bands.map(\.bandwidth), Array(repeating: 1, count: 10))
            XCTAssertEqual(eq.globalGain, global)
            XCTAssertEqual(eq.bypassed, bypassed)
        }
        check(false, curve, preamp: 3, global: -6.25, bypassed: true)
        check(true, flat, preamp: 0, global: 0, bypassed: true)
        check(true, flat, preamp: -3, global: -3, bypassed: false)
        check(true, curve, preamp: 3, global: -6.25, bypassed: false)
    }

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

    func testPreampIsZeroByDefault() {
        XCTAssertEqual(Equaliser().preamp, 0)
        XCTAssertTrue(Equaliser().isNeutral)
    }

    func testSetPreampClampsToTheRange() {
        var equaliser = Equaliser()
        equaliser.setPreamp(40)
        XCTAssertEqual(equaliser.preamp, Equaliser.range)
        equaliser.setPreamp(-40)
        XCTAssertEqual(equaliser.preamp, -Equaliser.range)
        equaliser.preamp = 100
        XCTAssertEqual(equaliser.preamp, Equaliser.range)
    }

    func testJSONWithoutAPreampGivesZero() throws {
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data(#"{"enabled":true,"gains":[1,2,3]}"#.utf8))
        XCTAssertEqual(equaliser.preamp, 0)
    }

    func testJSONWithAPreampAboveTheRangeIsBroughtBackIn() throws {
        let equaliser = try JSONDecoder().decode(Equaliser.self, from: Data(#"{"preamp":40}"#.utf8))
        XCTAssertEqual(equaliser.preamp, Equaliser.range)
    }

    func testIsNeutralLooksAtTheBandsAndThePreamp() {
        XCTAssertTrue(Equaliser(preamp: 0).isNeutral)
        XCTAssertFalse(Equaliser(preamp: 1).isNeutral)
        XCTAssertFalse(Equaliser(gains: Equaliser.Preset.bass.gains).isNeutral)
        XCTAssertFalse(Equaliser(gains: Equaliser.Preset.bass.gains, preamp: 1).isNeutral)
    }

    func testPreampChangesNeitherThePresetNorTheHeadroom() {
        let flat = Equaliser(preamp: 6)
        XCTAssertEqual(flat.preset, Equaliser.Preset.flat)
        XCTAssertEqual(flat.headroom, 0)

        let bass = Equaliser(gains: Equaliser.Preset.bass.gains, preamp: -6)
        XCTAssertEqual(bass.preset, Equaliser.Preset.bass)
        XCTAssertEqual(bass.headroom, -6)
    }

    func testPreampRoundTrip() throws {
        let equaliser = Equaliser(enabled: true, gains: Equaliser.Preset.rock.gains, preamp: -3.5)
        let copy = try JSONDecoder().decode(Equaliser.self, from: JSONEncoder().encode(equaliser))
        XCTAssertEqual(copy, equaliser)
        XCTAssertEqual(copy.preamp, -3.5)
    }

    func testTheCurveOfAFlatEqualiserIsFlat() {
        let flat = Equaliser()
        for frequency in [20.0, 100, 1000, 10_000, 20_000] {
            XCTAssertEqual(flat.response(at: frequency), 0, accuracy: 0.0001)
        }
    }

    func testTheCurvePeaksAtTheBandRaised() {
        var equaliser = Equaliser()
        equaliser.set(6, band: 5)   // 1 kHz
        XCTAssertEqual(equaliser.response(at: 1000), 6, accuracy: 0.05)
        // One octave wide: half the gain half an octave away, almost nothing far from it.
        XCTAssertEqual(equaliser.response(at: 1000 * 2.0.squareRoot()), 3, accuracy: 0.6)
        XCTAssertLessThan(abs(equaliser.response(at: 60)), 0.2)
        XCTAssertLessThan(abs(equaliser.response(at: 16_000)), 0.3)
        equaliser.set(-9, band: 5)
        XCTAssertEqual(equaliser.response(at: 1000), -9, accuracy: 0.05)
    }

    func testTheCurveLeavesThePreampOut() {
        var equaliser = Equaliser()
        equaliser.setPreamp(8)
        XCTAssertEqual(equaliser.response(at: 1000), 0, accuracy: 0.0001)
        XCTAssertEqual(equaliser.response(at: 0), 0)
        XCTAssertEqual(equaliser.response(at: 30_000), 0)
    }

    func testCurveSamplesIncludeBothEndsAndAreLogarithmicallySpaced() {
        let eq = Equaliser(gains: Equaliser.Preset.acoustic.gains, preamp: 5)
        let points = eq.curve(points: 8, from: 125, to: 16_000)
        XCTAssertEqual(points.count, 8)
        for (index, db) in points.enumerated() {
            XCTAssertEqual(db, eq.response(at: 125 * pow(2, Double(index))), accuracy: 1e-8)
        }
        XCTAssertEqual(Equaliser().curve(), Array(repeating: 0, count: 96))
        for count in [-1, 0, 1] { XCTAssertTrue(eq.curve(points: count).isEmpty) }
    }

    func testSampledCurvePeaksNearTheRaisedBand() throws {
        var eq = Equaliser()
        eq.set(9, band: 5)
        let samples = eq.curve()
        let peak = try XCTUnwrap(samples.indices.max { samples[$0] < samples[$1] })
        let frequency = 20 * pow(1000, Double(peak) / Double(samples.count - 1))
        XCTAssertEqual(log(frequency / 1000), 0, accuracy: log(1000) / 95)
        XCTAssertEqual(samples[peak], 9, accuracy: 0.1)
    }
}
