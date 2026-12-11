import Foundation
import XCTest
@testable import TuneMenderCore

final class EqualiserPresetsTests: XCTestCase {
    private let suite = "EqualiserPresetsTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testSaveAndReplaceTheSameNameIgnoringCaseAndAccents() {
        var presets = EqualiserPresets()
        let first = presets.save("Été", gains: [1, 2, 3])
        XCTAssertNotNil(first)
        XCTAssertEqual(presets.all.count, 1)

        let second = presets.save("ete", gains: [3, 2, 1])
        XCTAssertEqual(second?.id, first?.id)
        XCTAssertEqual(presets.all.count, 1)
        XCTAssertEqual(presets.all[0].name, "Été")
        XCTAssertEqual(presets.all[0].gains, [3, 2, 1, 0, 0, 0, 0, 0, 0, 0])
    }

    func testRenameKeepsTheCurveAndRefusesANameAlreadyTaken() {
        var presets = EqualiserPresets()
        let first = presets.save("Evening", gains: Array(repeating: 2, count: 10))!
        _ = presets.save("Morning", gains: Array(repeating: -2, count: 10))
        XCTAssertFalse(presets.rename(first.id, to: "MORNING"))
        XCTAssertFalse(presets.rename(first.id, to: "   "))
        XCTAssertTrue(presets.rename(first.id, to: " Night "))
        XCTAssertEqual(presets.all.map(\.name), ["Morning", "Night"])
        XCTAssertEqual(presets.saved(named: "night")?.gains, first.gains)
        // Its own name in another spelling is a rename too.
        XCTAssertTrue(presets.rename(first.id, to: "NIGHT"))
        XCTAssertEqual(presets.saved(named: "night")?.name, "NIGHT")
    }

    func testAnEmptyNameIsRefused() {
        var presets = EqualiserPresets()
        XCTAssertNil(presets.save("", gains: [1]))
        XCTAssertNil(presets.save("   \n\t", gains: [1]))
        XCTAssertTrue(presets.all.isEmpty)
    }

    func testANameIsCutToTheLimit() {
        var presets = EqualiserPresets()
        let name = String(repeating: "a", count: 60)
        let saved = presets.save(name, gains: [])
        XCTAssertEqual(saved?.name.count, EqualiserPresets.nameLimit)
        XCTAssertEqual(presets.all.first?.name.count, EqualiserPresets.nameLimit)
    }

    func testTheListIsInTheOrderOfTheMenu() {
        var presets = EqualiserPresets()
        presets.save("beta", gains: [1])
        presets.save("Alpha", gains: [2])
        presets.save("gamma", gains: [3])
        XCTAssertEqual(presets.all.map(\.name), ["Alpha", "beta", "gamma"])
    }

    func testMatchFindsACurveUpToAFifthOfADecibel() {
        var presets = EqualiserPresets()
        let saved = presets.save("Mine", gains: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        XCTAssertEqual(presets.match([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])?.id, saved?.id)
        XCTAssertEqual(presets.match([1.04, 2, 3, 4, 5, 6, 7, 8, 9, 10])?.id, saved?.id)
        XCTAssertNil(presets.match([1.06, 2, 3, 4, 5, 6, 7, 8, 9, 10]))
        XCTAssertNil(presets.match(Equaliser.Preset.bass.gains))
    }

    func testMatchReturnsTheFirstByName() {
        var presets = EqualiserPresets()
        presets.save("b", gains: [1, 2, 3])
        presets.save("a", gains: [1, 2, 3])
        XCTAssertEqual(presets.match([1, 2, 3])?.name, "a")
    }

    func testDelete() {
        var presets = EqualiserPresets()
        let saved = presets.save("Mine", gains: [1])
        guard let id = saved?.id else { return XCTFail("nothing saved") }
        presets.delete(id)
        XCTAssertTrue(presets.all.isEmpty)
        XCTAssertNil(presets.match([1]))
    }

    func testEverySavedNameForAFactoryCurveCanBeDeletedSeparately() throws {
        let gains = Equaliser.Preset.rock.gains
        var presets = EqualiserPresets()
        let first = try XCTUnwrap(presets.save("A", gains: gains))
        let second = try XCTUnwrap(presets.save("B", gains: gains))
        presets.save("Other", gains: Equaliser.Preset.flat.gains)
        XCTAssertEqual(presets.matching(gains), [first, second])
        presets.delete(second.id)
        XCTAssertEqual(presets.matching(gains), [first])
        presets.delete(first.id)
        XCTAssertTrue(presets.matching(gains).isEmpty)
        XCTAssertEqual(presets.all.map(\.name), ["Other"])
    }

    func testTheFiftyFirstNewNameIsRefusedAndAReplacementPasses() {
        var presets = EqualiserPresets()
        for index in 0..<EqualiserPresets.countLimit {
            XCTAssertNotNil(presets.save("Preset \(index)", gains: [Double(index % 13 - 6)]))
        }
        XCTAssertEqual(presets.all.count, EqualiserPresets.countLimit)
        XCTAssertNil(presets.save("One more", gains: [1]))
        XCTAssertEqual(presets.all.count, EqualiserPresets.countLimit)

        let before = presets.all.first { $0.name == "Preset 0" }
        let replaced = presets.save("preset 0", gains: [5])
        XCTAssertEqual(replaced?.id, before?.id)
        XCTAssertEqual(presets.all.count, EqualiserPresets.countLimit)
    }

    func testJSONRoundTrip() throws {
        var presets = EqualiserPresets()
        presets.save("Mine", gains: [1, 2, 3])
        presets.save("Other", gains: [4, 5, 6])
        let copy = try JSONDecoder().decode(EqualiserPresets.self, from: JSONEncoder().encode(presets))
        XCTAssertEqual(copy, presets)
    }

    func testCorruptJSONGivesAnEmptyList() {
        defaults.set(Data("not json".utf8), forKey: "playerEqualiserPresets")
        XCTAssertEqual(EqualiserPresets.load(defaults), EqualiserPresets())
        defaults.set("still not json", forKey: "playerEqualiserPresets")
        XCTAssertEqual(EqualiserPresets.load(defaults), EqualiserPresets())
    }

    func testLoadIsTolerant() throws {
        let entries: [[String: Any]] = [
            ["id": UUID().uuidString, "name": "   ", "gains": [1, 2, 3]],
            ["id": UUID().uuidString, "name": "Loud", "gains": [40, -40, 1]],
            ["id": UUID().uuidString, "name": "Three", "gains": [1, 2, 3]],
        ]
        let data = try JSONSerialization.data(withJSONObject: ["all": entries])
        defaults.set(data, forKey: "playerEqualiserPresets")
        let presets = EqualiserPresets.load(defaults)
        XCTAssertEqual(presets.all.map(\.name), ["Loud", "Three"])
        XCTAssertEqual(presets.all[0].gains, [Equaliser.range, -Equaliser.range, 1, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(presets.all[1].gains, [1, 2, 3, 0, 0, 0, 0, 0, 0, 0])
    }

    func testLoadKeepsTheFirstFiftyByName() throws {
        let entries: [[String: Any]] = (0..<55).map { index in
            ["id": UUID().uuidString, "name": String(format: "P%02d", index), "gains": [0]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["all": entries])
        defaults.set(data, forKey: "playerEqualiserPresets")
        let presets = EqualiserPresets.load(defaults)
        XCTAssertEqual(presets.all.count, EqualiserPresets.countLimit)
        XCTAssertEqual(presets.all.first?.name, "P00")
        XCTAssertEqual(presets.all.last?.name, "P49")
    }

    func testThreeOrFourteenGainsAreFitted() {
        var presets = EqualiserPresets()
        XCTAssertEqual(presets.save("Three", gains: [1, 2, 3])?.gains, [1, 2, 3, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(presets.save("Fourteen", gains: (1...14).map { Double($0) })?.gains, (1...10).map { Double($0) })
    }

    func testSaveAndLoadInItsOwnDefaults() {
        var presets = EqualiserPresets()
        presets.save("Mine", gains: Equaliser.Preset.jazz.gains)
        presets.save("Other", gains: [1, 2, 3])
        presets.save(to: defaults)
        XCTAssertEqual(EqualiserPresets.load(defaults), presets)
    }
}
