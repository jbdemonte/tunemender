import XCTest
@testable import TuneMenderCore

final class SoundShapingTests: XCTestCase {
    private let suite = "SoundShapingTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testDefaultsChangeNothing() {
        let shaping = SoundShaping()
        XCTAssertEqual(shaping.balance, 0)
        XCTAssertFalse(shaping.mono)
        XCTAssertEqual(shaping.speed, 1)
        XCTAssertEqual(shaping.pitch, 0)
        XCTAssertEqual(shaping.night, .off)
        XCTAssertEqual(shaping.room, .off)
        XCTAssertEqual(shaping.headphones, .off)
        XCTAssertTrue(shaping.limiter)
        XCTAssertTrue(shaping.isNeutral)
        XCTAssertEqual(shaping.sides.left, 1)
        XCTAssertEqual(shaping.sides.right, 1)
    }

    // MARK: Bounds and magnets

    func testBalanceIsBoundedAndSnapsToTheMiddle() {
        var shaping = SoundShaping()
        shaping.balance = 2
        XCTAssertEqual(shaping.balance, 1)
        shaping.balance = -2
        XCTAssertEqual(shaping.balance, -1)
        shaping.balance = 0.029
        XCTAssertEqual(shaping.balance, 0)
        shaping.balance = -0.029
        XCTAssertEqual(shaping.balance, 0)
        shaping.balance = 0.03
        XCTAssertEqual(shaping.balance, 0.03)
        shaping.balance = 0.5
        XCTAssertEqual(shaping.balance, 0.5)
        shaping.balance = .infinity
        XCTAssertEqual(shaping.balance, 1)
        shaping.balance = -Double.infinity
        XCTAssertEqual(shaping.balance, -1)
        shaping.balance = .nan
        XCTAssertEqual(shaping.balance, 0)
    }

    func testSpeedIsBoundedAndSnapsToTheRecordedSpeed() {
        var shaping = SoundShaping()
        shaping.speed = 0.1
        XCTAssertEqual(shaping.speed, 0.5)
        shaping.speed = 3
        XCTAssertEqual(shaping.speed, 2)
        shaping.speed = 1.005
        XCTAssertEqual(shaping.speed, 1)
        shaping.speed = 0.995
        XCTAssertEqual(shaping.speed, 1)
        shaping.speed = 1.25
        XCTAssertEqual(shaping.speed, 1.25)
        shaping.speed = 0.5
        XCTAssertEqual(shaping.speed, 0.5)
        shaping.speed = .infinity
        XCTAssertEqual(shaping.speed, 2)
        shaping.speed = -Double.infinity
        XCTAssertEqual(shaping.speed, 0.5)
        shaping.speed = .nan
        XCTAssertEqual(shaping.speed, 1)
    }

    func testPitchIsBoundedAndRoundedToHalfASemitone() {
        var shaping = SoundShaping()
        shaping.pitch = 20
        XCTAssertEqual(shaping.pitch, 12)
        shaping.pitch = -20
        XCTAssertEqual(shaping.pitch, -12)
        shaping.pitch = 2.3
        XCTAssertEqual(shaping.pitch, 2.5)
        shaping.pitch = 2.2
        XCTAssertEqual(shaping.pitch, 2)
        shaping.pitch = 0.24
        XCTAssertEqual(shaping.pitch, 0)
        shaping.pitch = 0.25
        XCTAssertEqual(shaping.pitch, 0.5)
        shaping.pitch = -0.25
        XCTAssertEqual(shaping.pitch, -0.5)
        shaping.pitch = .infinity
        XCTAssertEqual(shaping.pitch, 12)
        shaping.pitch = -Double.infinity
        XCTAssertEqual(shaping.pitch, -12)
        shaping.pitch = .nan
        XCTAssertEqual(shaping.pitch, 0)
    }

    // MARK: Night listening

    func testNightOffLeavesEveryLevelAlone() {
        XCTAssertNil(SoundShaping.Night.off.law)
        for input in stride(from: -100.0, through: 0, by: 0.5) {
            XCTAssertEqual(SoundShaping.Night.off.output(for: input), input)
        }
    }

    func testNightBringsUpQuietSoundsAndCompressesAboveTheThreshold() throws {
        for night in [SoundShaping.Night.light, .strong] {
            let law = try XCTUnwrap(night.law)
            let knee = law.threshold + law.gain
            let ceiling = min(0, knee + law.headroom)
            XCTAssertEqual(night.output(for: -40), -40 + law.gain)
            XCTAssertGreaterThan(night.output(for: -40), -40)
            XCTAssertLessThan(night.output(for: 0) - night.output(for: -40), 40)
            XCTAssertEqual(night.output(for: law.threshold - 0.0001), knee, accuracy: 0.00011)
            XCTAssertEqual(night.output(for: law.threshold), knee)
            XCTAssertEqual(night.output(for: law.threshold + 0.0001), knee, accuracy: 0.00011)
            XCTAssertEqual(night.output(for: law.threshold / 2), (knee + ceiling) / 2)
            XCTAssertEqual(night.output(for: 0), ceiling)
            var previous = -Double.infinity
            for input in stride(from: -100.0, through: 0, by: 0.5) {
                let output = night.output(for: input)
                XCTAssertGreaterThan(output, previous)
                XCTAssertLessThanOrEqual(output, 0)
                previous = output
            }
        }
    }

    // MARK: Sides

    func testSidesInTheMiddle() {
        let sides = SoundShaping().sides
        XCTAssertEqual(sides.left, 1)
        XCTAssertEqual(sides.right, 1)
    }

    func testTurningRightLowersTheLeftOnly() {
        var shaping = SoundShaping()
        shaping.balance = 0.5
        XCTAssertEqual(shaping.sides.left, 0.5)
        XCTAssertEqual(shaping.sides.right, 1)
        shaping.balance = 1
        XCTAssertEqual(shaping.sides.left, 0)
        XCTAssertEqual(shaping.sides.right, 1)
    }

    func testTurningLeftLowersTheRightOnly() {
        var shaping = SoundShaping()
        shaping.balance = -0.5
        XCTAssertEqual(shaping.sides.left, 1)
        XCTAssertEqual(shaping.sides.right, 0.5)
        shaping.balance = -1
        XCTAssertEqual(shaping.sides.left, 1)
        XCTAssertEqual(shaping.sides.right, 0)
    }

    // MARK: Neutral

    func testEverySettingMakesItNotNeutralButTheLimiterAlone() {
        var balance = SoundShaping()
        balance.balance = 0.5
        XCTAssertFalse(balance.isNeutral)

        var mono = SoundShaping()
        mono.mono = true
        XCTAssertFalse(mono.isNeutral)

        var speed = SoundShaping()
        speed.speed = 1.25
        XCTAssertFalse(speed.isNeutral)

        var pitch = SoundShaping()
        pitch.pitch = 1
        XCTAssertFalse(pitch.isNeutral)

        var night = SoundShaping()
        night.night = .light
        XCTAssertFalse(night.isNeutral)

        var room = SoundShaping()
        room.room = .small
        XCTAssertFalse(room.isNeutral)

        var headphones = SoundShaping()
        headphones.headphones = .light
        XCTAssertFalse(headphones.isNeutral)

        var limiter = SoundShaping()
        limiter.limiter = false
        XCTAssertTrue(limiter.isNeutral)
    }

    // MARK: The file

    func testJSONRoundTrip() throws {
        var shaping = SoundShaping()
        shaping.balance = -0.4
        shaping.mono = true
        shaping.speed = 1.25
        shaping.pitch = -3.5
        shaping.night = .strong
        shaping.room = .hall
        shaping.headphones = .light
        shaping.limiter = false
        let copy = try JSONDecoder().decode(SoundShaping.self, from: JSONEncoder().encode(shaping))
        XCTAssertEqual(copy, shaping)
        XCTAssertEqual(copy.sides.left, 1)
        XCTAssertEqual(copy.sides.right, 0.6)
    }

    func testAnEmptyJSONGivesTheDefaults() throws {
        let shaping = try JSONDecoder().decode(SoundShaping.self, from: Data("{}".utf8))
        XCTAssertEqual(shaping, SoundShaping())
    }

    func testAPartialJSONKeepsItsFieldsAndDefaultsTheOthers() throws {
        let json = #"{"balance":0.5,"night":"light","room":"hall"}"#
        let shaping = try JSONDecoder().decode(SoundShaping.self, from: Data(json.utf8))
        XCTAssertEqual(shaping.balance, 0.5)
        XCTAssertEqual(shaping.night, .light)
        XCTAssertEqual(shaping.room, .hall)
        XCTAssertEqual(shaping.speed, 1)
        XCTAssertEqual(shaping.pitch, 0)
        XCTAssertEqual(shaping.headphones, .off)
        XCTAssertFalse(shaping.mono)
        XCTAssertTrue(shaping.limiter)
    }

    func testValuesOutsideTheirBoundsAreBroughtBackIn() throws {
        let json = #"{"balance":4,"speed":0.1,"pitch":-40,"limiter":false}"#
        let shaping = try JSONDecoder().decode(SoundShaping.self, from: Data(json.utf8))
        XCTAssertEqual(shaping.balance, 1)
        XCTAssertEqual(shaping.speed, 0.5)
        XCTAssertEqual(shaping.pitch, -12)
        XCTAssertFalse(shaping.limiter)
    }

    func testAnUnknownNightRoomOrHeadphonesIsOff() throws {
        let json = #"{"night":"storm","room":"attic","headphones":"heavy"}"#
        let shaping = try JSONDecoder().decode(SoundShaping.self, from: Data(json.utf8))
        XCTAssertEqual(shaping.night, .off)
        XCTAssertEqual(shaping.room, .off)
        XCTAssertEqual(shaping.headphones, .off)
    }

    func testAFieldOfTheWrongKindKeepsItsDefault() throws {
        let json = #"{"mono":"yes","balance":"loud","night":4,"headphones":2}"#
        let shaping = try JSONDecoder().decode(SoundShaping.self, from: Data(json.utf8))
        XCTAssertFalse(shaping.mono)
        XCTAssertEqual(shaping.balance, 0)
        XCTAssertEqual(shaping.night, .off)
        XCTAssertEqual(shaping.headphones, .off)
    }

    func testLoadWithoutSavedValueGivesTheDefault() {
        XCTAssertEqual(SoundShaping.load(defaults), SoundShaping())
    }

    func testLoadWithACorruptValueGivesTheDefault() {
        defaults.set("not json", forKey: "playerSoundShaping")
        XCTAssertEqual(SoundShaping.load(defaults), SoundShaping())
        defaults.set(Data("not json".utf8), forKey: "playerSoundShaping")
        XCTAssertEqual(SoundShaping.load(defaults), SoundShaping())
    }

    func testSaveAndLoadInItsOwnDefaults() {
        var shaping = SoundShaping()
        shaping.balance = -0.5
        shaping.mono = true
        shaping.speed = 0.75
        shaping.pitch = 4.5
        shaping.night = .strong
        shaping.room = .small
        shaping.headphones = .strong
        shaping.limiter = false
        shaping.save(to: defaults)
        XCTAssertEqual(SoundShaping.load(defaults), shaping)
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(SoundShaping.load(defaults), SoundShaping())
    }
}
