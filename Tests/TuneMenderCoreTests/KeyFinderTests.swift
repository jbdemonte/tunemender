import XCTest
@testable import TuneMenderCore

final class KeyFinderTests: XCTestCase {
    private let rate = 11_025.0

    private func frequency(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    /// A held chord with its root in the bass, as a synth would play it.
    private func chord(root: Int, minor: Bool, seconds: Double = 5) -> [Float] {
        let count = Int(seconds * rate)
        let third = minor ? 3 : 4
        let notes = [root + 36, root + 60, root + 60 + third, root + 67]
        let gains = [0.40, 0.18, 0.18, 0.18]
        var sound = [Float](repeating: 0, count: count)
        for (note, gain) in zip(notes, gains) {
            let step = 2 * Double.pi * frequency(note) / rate
            for index in 0..<count { sound[index] += Float(sin(step * Double(index))) * Float(gain) }
        }
        return normalised(sound)
    }

    /// The same notes one after the other, over a held bass.
    private func arpeggio(root: Int, minor: Bool, seconds: Double = 5) -> [Float] {
        let count = Int(seconds * rate)
        let third = minor ? 3 : 4
        let order = [root + 60, root + 60 + third, root + 67, root + 72]
        var sound = [Float](repeating: 0, count: count)
        let bassStep = 2 * Double.pi * frequency(root + 36) / rate
        for index in 0..<count { sound[index] += Float(sin(bassStep * Double(index))) * 0.40 }
        let each = max(1, Int(0.25 * rate))
        for index in 0..<count {
            let note = order[(index / each) % order.count]
            let step = 2 * Double.pi * frequency(note) / rate
            sound[index] += Float(sin(step * Double(index))) * 0.28
        }
        return normalised(sound)
    }

    private func normalised(_ values: [Float]) -> [Float] {
        let peak = values.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 0 else { return values }
        return values.map { $0 / peak * 0.9 }
    }

    // MARK: Detection

    func testHeldTriadsFindTheirKey() {
        var exact = 0
        for minor in [false, true] {
            for root in 0..<12 {
                let expected = MusicalKey(root, minor: minor)
                let found = KeyFinder.detect(mono: chord(root: root, minor: minor), sampleRate: rate)
                guard let key = found.key else {
                    XCTFail("no key for \(expected.camelot)")
                    continue
                }
                XCTAssertTrue(key.compatible(with: expected), "\(expected.camelot) was read as \(key.camelot)")
                if key == expected { exact += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(exact, 22)
    }

    func testArpeggiosFindTheirKey() {
        var exact = 0
        for minor in [false, true] {
            for root in 0..<12 {
                let expected = MusicalKey(root, minor: minor)
                let found = KeyFinder.detect(mono: arpeggio(root: root, minor: minor), sampleRate: rate)
                guard let key = found.key else {
                    XCTFail("no key for \(expected.camelot)")
                    continue
                }
                XCTAssertTrue(key.compatible(with: expected), "\(expected.camelot) was read as \(key.camelot)")
                if key == expected { exact += 1 }
            }
        }
        XCTAssertGreaterThanOrEqual(exact, 22)
    }

    func testSilenceHasNoKey() {
        let found = KeyFinder.detect(mono: [Float](repeating: 0, count: Int(rate * 4)), sampleRate: rate)
        XCTAssertNil(found.key)
        XCTAssertEqual(found.confidence, 0)
    }

    func testNoiseHasNoKey() {
        var seed: UInt64 = 0x1234_5678_9abc_def0
        var noise = [Float](repeating: 0, count: Int(rate * 5))
        for index in noise.indices {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            noise[index] = Float(seed >> 40) / Float(1 << 24) * 2 - 1
        }
        XCTAssertNil(KeyFinder.detect(mono: noise, sampleRate: rate).key)
    }

    func testATuningAHairSharpOrFlatKeepsTheKey() {
        // The same C major triad, every note moved ten cents up: the tuning estimate takes it back.
        var sound = [Float](repeating: 0, count: Int(rate * 4))
        for midi in [48, 60, 64, 67] {
            let step = 2 * Double.pi * frequency(midi) * pow(2, 10.0 / 1200) / rate
            for index in sound.indices { sound[index] += Float(sin(step * Double(index))) * 0.2 }
        }
        let found = KeyFinder.detect(mono: normalised(sound), sampleRate: rate)
        XCTAssertEqual(found.key, MusicalKey(0, minor: false))
    }

    // MARK: The key as it is heard

    func testATempoRaisedBySixPercentIsOneSemitoneUpWithoutKeyLock() {
        let c = MusicalKey(0, minor: false)
        XCTAssertEqual(KeyFinder.effective(c, keyShift: 0, keylock: false, tempo: 1.06), MusicalKey(1, minor: false))
        XCTAssertEqual(KeyFinder.effective(c, keyShift: 0, keylock: true, tempo: 1.06), c)
        XCTAssertEqual(KeyFinder.effective(c, keyShift: 2, keylock: true, tempo: 1.06), MusicalKey(2, minor: false))
    }

    // MARK: The Camelot wheel

    func testWheelNumbersAreTheUsualOnes() {
        XCTAssertEqual(MusicalKey(0, minor: false).camelot, "8B")   // C
        XCTAssertEqual(MusicalKey(9, minor: true).camelot, "8A")    // A minor
        XCTAssertEqual(MusicalKey(7, minor: false).camelot, "9B")   // G
        XCTAssertEqual(MusicalKey(4, minor: true).camelot, "9A")    // E minor
        XCTAssertEqual(MusicalKey(5, minor: false).camelot, "7B")   // F
        XCTAssertEqual(MusicalKey(2, minor: true).camelot, "7A")    // D minor
    }

    func testCompatibilityIsTheWheelRule() {
        let c = MusicalKey(0, minor: false)
        XCTAssertTrue(c.compatible(with: MusicalKey(9, minor: true)))   // relative
        XCTAssertTrue(c.compatible(with: MusicalKey(7, minor: false)))  // a fifth up
        XCTAssertTrue(c.compatible(with: MusicalKey(5, minor: false)))  // a fifth down
        XCTAssertTrue(c.compatible(with: c))
        XCTAssertFalse(c.compatible(with: MusicalKey(0, minor: true)))  // C minor is 5A: three steps away
        XCTAssertFalse(c.compatible(with: MusicalKey(2, minor: false))) // D, two steps away
    }

    func testMatchKeyTakesTheSmallestShift() {
        let c = MusicalKey(0, minor: false)
        XCTAssertEqual(c.match(MusicalKey(0, minor: false)), 0)
        XCTAssertEqual(c.match(MusicalKey(2, minor: false)), 2)     // up a whole tone
        XCTAssertEqual(c.match(MusicalKey(10, minor: false)), -2)   // down a whole tone
        XCTAssertEqual(c.match(MusicalKey(6, minor: false)), -1)    // F sharp is 2B: B, a semitone down, is its neighbour 1B
    }

    func testTheWheelOrderRunsFromOneAToTwelveB() {
        XCTAssertEqual(MusicalKey(0, minor: false).order, 17)       // 8B
        XCTAssertLessThan(MusicalKey(11, minor: false).order, MusicalKey(0, minor: false).order)
        XCTAssertLessThan(MusicalKey(0, minor: false).order, MusicalKey(7, minor: false).order)
    }
}
