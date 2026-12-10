import XCTest
@testable import TuneMenderCore

final class SleepTimerTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func testMinutesHaveADeadlineAndWhatIsLeft() {
        let timer = SleepTimer(choice: .minutes(30), started: start)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(1_800))
        XCTAssertEqual(timer.remaining(at: start)!, 1_800, accuracy: 0.001)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(1_770))!, 30, accuracy: 0.001)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(1_800))!, 0, accuracy: 0.001)
        // Never negative, even well after the deadline.
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(9_999))!, 0, accuracy: 0.001)
    }

    func testTheVolumeGoesDownOverTheLastTwentySeconds() {
        let timer = SleepTimer(choice: .minutes(15), started: start)
        XCTAssertEqual(timer.fade(at: start), 1, accuracy: 0.001)
        XCTAssertEqual(timer.fade(at: start.addingTimeInterval(880)), 1, accuracy: 0.001)
        XCTAssertEqual(timer.fade(at: start.addingTimeInterval(890)), 0.5, accuracy: 0.001)
        XCTAssertEqual(timer.fade(at: start.addingTimeInterval(899)), 0.05, accuracy: 0.001)
        XCTAssertEqual(timer.fade(at: start.addingTimeInterval(900)), 0, accuracy: 0.001)
        XCTAssertEqual(timer.fade(at: start.addingTimeInterval(999)), 0, accuracy: 0.001)
    }

    func testTheButtonReadsMinutesThenSeconds() {
        let timer = SleepTimer(choice: .minutes(30), started: start)
        XCTAssertEqual(timer.label(at: start), "30 min")
        XCTAssertEqual(timer.label(at: start.addingTimeInterval(30)), "29 min")
        XCTAssertEqual(timer.label(at: start.addingTimeInterval(1_755)), "45 s")
        XCTAssertEqual(timer.label(at: start.addingTimeInterval(1_799.5)), "0 s")
        XCTAssertEqual(timer.label(at: start.addingTimeInterval(1_800)), "0 s")
    }

    func testTheOtherChoicesHaveNoClock() {
        for choice in [SleepChoice.endOfTrack, .endOfQueue] {
            let timer = SleepTimer(choice: choice, started: start)
            XCTAssertNil(timer.deadline)
            XCTAssertNil(timer.remaining(at: start))
            XCTAssertNil(timer.label(at: start))
            XCTAssertEqual(timer.fade(at: start), 1)
        }
    }
}
