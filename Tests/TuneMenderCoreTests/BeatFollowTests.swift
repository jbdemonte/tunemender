import XCTest
@testable import TuneMenderCore

final class BeatFollowTests: XCTestCase {
    /// Two decks that only turn: the follower is played with the correction it is given.
    private struct Pair {
        var follower = BeatFollower.Deck(), leader = BeatFollower.Deck()
        var follow = BeatFollower()
        var now = 0.0
        var most = 0.0
        var follows = true

        init(bpm: Double = 120, leaderBpm: Double? = nil, offset: Double = 0) {
            follower.grid = BeatGrid(bpm: bpm, first: 0); leader.grid = BeatGrid(bpm: leaderBpm ?? bpm, first: 0)
            for deck in [\Pair.follower, \Pair.leader] { self[keyPath: deck].playing = true; self[keyPath: deck].speed = 1 }
            leader.position = 10; follower.position = 10 - offset
        }

        mutating func run(_ seconds: Double) {
            for _ in 0..<Int((seconds / 0.05).rounded()) {
                now += 0.05
                let trim = follow.step(now: now, follower: follower, leader: leader, follows: follows)
                most = max(most, abs(trim))
                if leader.playing { leader.position += 0.05 * leader.tempo }
                if follower.playing { follower.position += 0.05 * follower.tempo * (1 + trim) }
            }
        }
    }

    func testFortyMillisecondsAreTakenBackWithoutEverGoingPastTheLimit() {
        var pair = Pair(offset: 0.040)
        pair.run(8)
        XCTAssertLessThan(abs(pair.follow.gap ?? 1), 0.008)
        XCTAssertLessThanOrEqual(pair.most, 0.015 + 1e-9)
        XCTAssertGreaterThan(pair.most, 0.005)
        XCTAssertEqual(pair.follow.state, .inStep)
    }

    func testADeckAheadIsHeldBack() {
        var pair = Pair(offset: -0.040)
        pair.run(1)
        XCTAssertLessThan(pair.follow.trim, 0)
        pair.run(7)
        XCTAssertLessThan(abs(pair.follow.gap ?? 1), 0.008)
    }

    func testASlowDriftIsHeldForMinutes() {
        // A tempo found a tenth of a beat per minute off: a beat apart within ten minutes if left alone.
        var pair = Pair(bpm: 120)
        pair.leader.grid = BeatGrid(bpm: 120, first: 0)
        pair.follower.tempo = 1.0008; pair.follower.speed = 1.0008
        pair.run(180)
        XCTAssertLessThan(abs(pair.follow.gap ?? 1), 0.012)
        XCTAssertEqual(pair.follow.state, .inStep)
    }

    func testNothingIsCorrectedUnderTheQuietGap() {
        var pair = Pair(offset: 0.005)
        pair.run(3)
        XCTAssertEqual(pair.most, 0)
    }

    func testHalfTimeTracksThatFallTogetherAreLeftAlone() {
        var pair = Pair(bpm: 70, leaderBpm: 140)
        pair.run(4)
        XCTAssertEqual(pair.most, 0)
        XCTAssertEqual(pair.follow.state, .inStep)
    }

    func testTwoOctavesApartAreCountedOnTheFasterPulse() {
        var pair = Pair(bpm: 60, leaderBpm: 240)
        pair.run(4)
        XCTAssertEqual(pair.most, 0)
        XCTAssertEqual(pair.follow.state, .inStep)
    }

    func testGoneTooFarWhileCorrectingItLetsGoAtOnce() {
        var pair = Pair(offset: 0.040)
        pair.run(1)
        XCTAssertGreaterThan(pair.follow.trim, 0)
        // The grid is moved under it: no jump, no hand, only a gap that is now out of reach.
        pair.follower.grid = BeatGrid(bpm: 120, first: 0.2)
        pair.run(0.05)
        XCTAssertEqual(pair.follow.trim, 0)
        XCTAssertEqual(pair.follow.state, .lost)
    }

    func testAHandOnEitherRecordSuspendsTheCorrectionAndAMomentAfter() {
        var pair = Pair(offset: 0.040)
        pair.run(1)
        XCTAssertGreaterThan(pair.follow.trim, 0)
        pair.leader.handled = true
        pair.run(0.05)
        XCTAssertEqual(pair.follow.trim, 0)
        pair.leader.handled = false
        pair.run(0.4)
        XCTAssertEqual(pair.follow.trim, 0)
        pair.run(1)
        XCTAssertGreaterThan(pair.follow.trim, 0)
    }

    func testAJumpIsLeftToTheHandForAMoment() {
        var pair = Pair(offset: 0.040)
        pair.run(1)
        pair.follower.jumps += 1
        pair.run(0.05)
        XCTAssertEqual(pair.follow.trim, 0)
    }

    func testARecordThatWindsUpIsNotChased() {
        var pair = Pair(offset: 0.040)
        pair.follower.speed = 0.4
        pair.run(1)
        XCTAssertEqual(pair.most, 0)
    }

    func testMoreThanAQuarterOfABeatIsNotCaughtUpByItself() {
        var pair = Pair(offset: 0.2)
        pair.run(3)
        XCTAssertEqual(pair.most, 0)
        XCTAssertEqual(pair.follow.state, .lost)
    }

    func testNothingWithoutAGridATempoThatMatchesOrBothPlaying() {
        var none = Pair(offset: 0.040)
        none.follower.grid = nil
        none.run(2)
        XCTAssertEqual(none.most, 0)
        XCTAssertEqual(none.follow.state, .apart)
        var other = Pair(bpm: 120, leaderBpm: 126, offset: 0.040)
        other.run(2)
        XCTAssertEqual(other.most, 0)
        var stopped = Pair(offset: 0.040)
        stopped.leader.playing = false
        stopped.run(2)
        XCTAssertEqual(stopped.most, 0)
    }

    func testSwitchedOffItOnlyTellsAndEasesOutWhatItWasDoing() {
        var off = Pair(offset: 0.040)
        off.follows = false
        off.run(3)
        XCTAssertEqual(off.most, 0)
        XCTAssertEqual(off.follow.state, .tempo)
        var during = Pair(offset: 0.040)
        during.run(1)
        let before = during.follow.trim
        during.follows = false
        during.run(0.05)
        XCTAssertGreaterThan(during.follow.trim, 0)
        XCTAssertLessThan(during.follow.trim, before)
        during.run(3)
        XCTAssertEqual(during.follow.trim, 0)
    }

    func testInStepIsOnlySaidAfterFourBeatsTogether() {
        var pair = Pair(offset: 0.020)
        pair.run(1)
        XCTAssertEqual(pair.follow.state, .tempo)
        pair.run(1.2)
        XCTAssertEqual(pair.follow.state, .inStep)
    }
}
