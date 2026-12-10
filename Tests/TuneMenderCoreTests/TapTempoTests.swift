import XCTest
@testable import TuneMenderCore

final class TapTempoTests: XCTestCase {
    func testFourTapsAreEnough() {
        var taps = TapTempo()
        XCTAssertNil(taps.tap(at: 0))
        XCTAssertNil(taps.tap(at: 0.5))
        XCTAssertNil(taps.tap(at: 1))
        XCTAssertEqual(taps.tap(at: 1.5) ?? 0, 120, accuracy: 1e-9)
        XCTAssertEqual(taps.bpm ?? 0, 120, accuracy: 1e-9)
    }

    func testTheLastEightIntervalsAreAveraged() {
        var taps = TapTempo()
        // Three quick taps at 240, then eight at 120: the slow run wins and the first is forgotten.
        for time in [0.0, 0.25, 0.5] { _ = taps.tap(at: time) }
        var last = 0.5
        for _ in 0..<9 {
            last += 0.5
            _ = taps.tap(at: last)
        }
        XCTAssertEqual(taps.bpm ?? 0, 120, accuracy: 1e-6)
        XCTAssertEqual(taps.count, TapTempo.window + 1)
    }

    func testAPauseBeginsAnotherTempo() {
        var taps = TapTempo()
        _ = taps.tap(at: 0)
        _ = taps.tap(at: 0.5)
        XCTAssertNil(taps.tap(at: 3.0), "three seconds later, the run starts over")
        XCTAssertEqual(taps.count, 1)
        for time in [3.5, 4.0, 4.5] { _ = taps.tap(at: time) }
        XCTAssertEqual(taps.bpm ?? 0, 120, accuracy: 1e-9)
    }

    func testTooSlowOrTooFastIsRefused() {
        var slow = TapTempo()
        for index in 0..<4 { slow.tap(at: Double(index) * 3) } // 20 BPM
        XCTAssertNil(slow.bpm)
        var fast = TapTempo()
        for index in 0..<4 { fast.tap(at: Double(index) * 0.1) } // 600 BPM
        XCTAssertNil(fast.bpm)
    }
}
