import XCTest
@testable import TuneMenderCore

/// Two make-believe decks the orders of the director act on, and a clock that goes by steps of 50 ms.
private final class Rig {
    struct Track { var path: String; var duration: Double; var grid: BeatGrid?; var readPerSecond = Double.infinity; var unreadable = false }

    var view = MixView()
    var director = MixDirector()
    var lists: [[Track]] = [[], []]
    private var reading: [Double] = [.infinity, .infinity]
    private var startWhenReady = [false, false]
    private(set) var log: [MixOrder] = []
    /// The longest run of ticks with nothing let into the room, and the largest moves made in one tick.
    private(set) var silentRun = 0, worstSilence = 0
    private(set) var biggestCrossfaderStep: Float = 0, biggestFaderStep: Float = 0
    var watchSilence = false

    init(beats: Double = 16) { view.beats = beats; view.crossfader = 0 }

    func put(_ deck: Int, _ tracks: [Track], at index: Int = 0) {
        lists[deck] = tracks
        view.decks[deck].count = tracks.count
        show(deck, index)
    }

    private func show(_ deck: Int, _ index: Int) {
        let track = lists[deck][index]
        var state = view.decks[deck]
        state.load += 1
        state.index = index; state.count = lists[deck].count
        state.path = track.unreadable ? nil : track.path
        state.duration = track.duration; state.position = 0; state.cue = 0
        state.grid = track.grid; state.tempo = 1; state.playing = false; state.ended = false
        let next = index + 1
        state.nextGrid = next < lists[deck].count ? lists[deck][next].grid : nil
        state.nextPath = next < lists[deck].count ? lists[deck][next].path : nil
        reading[deck] = track.readPerSecond
        state.loading = track.readPerSecond.isFinite && !track.unreadable
        state.buffered = state.loading ? 0 : track.duration
        state.loaded = !state.loading && !track.unreadable
        view.decks[deck] = state
    }

    func play(_ deck: Int) { view.decks[deck].playing = true }

    /// Something the room hears, with sound to play where it is.
    private var audible: Bool {
        (0..<2).contains { view.inRoom($0) && view.decks[$0].position < (view.decks[$0].loading ? view.decks[$0].buffered : view.decks[$0].duration) }
    }
    /// Orders after which nothing was heard although something was just before.
    private(set) var cuts = 0

    func apply(_ orders: [MixOrder]) {
        log += orders
        for order in orders {
            let before = audible
            defer { if before, !audible { cuts += 1 } }
            switch order {
            case .room(let deck, let open): view.decks[deck].room = open
            case .seek(let deck, let seconds): view.decks[deck].position = seconds; view.decks[deck].ended = false
            case .play(let deck, _, _): if view.decks[deck].loaded { view.decks[deck].playing = true }
            case .pause(let deck): view.decks[deck].playing = false
            case .crossfader(let value):
                biggestCrossfaderStep = max(biggestCrossfaderStep, abs(value - view.crossfader))
                view.crossfader = value
            case .fader(let deck, let value):
                biggestFaderStep = max(biggestFaderStep, abs(value - view.decks[deck].fader))
                view.decks[deck].fader = value
            case .tempo(let deck, let rate): view.decks[deck].tempo = rate
            case .synced, .cancelSettle, .endsSoon: break
            case .settleTempo(let deck): view.decks[deck].tempo = 1
            case .loadNext(let deck, let start):
                guard let next = view.decks[deck].following else { break }
                show(deck, next)
                startWhenReady[deck] = start
            case .deal(let from, let to):
                guard let next = view.decks[from].following else { break }
                lists[to].append(lists[from].remove(at: next))
                view.decks[from].count = lists[from].count
                show(to, lists[to].count - 1)
            }
        }
    }

    @discardableResult
    func step(_ count: Int = 1) -> [MixOrder] {
        var all: [MixOrder] = []
        for _ in 0..<count {
            view.now += 0.05
            for deck in 0..<2 {
                var state = view.decks[deck]
                state.ended = false
                if state.loading {
                    state.buffered = min(state.duration, state.buffered + reading[deck] * 0.05)
                    if state.buffered >= min(3, state.duration) { state.loaded = true }
                    if state.buffered >= state.duration { state.loading = false }
                }
                if startWhenReady[deck], state.loaded { state.playing = true; startWhenReady[deck] = false }
                if state.playing {
                    state.position += 0.05 * state.tempo
                    if state.position >= state.duration { state.position = state.duration; state.playing = false; state.ended = true }
                }
                view.decks[deck] = state
            }
            let orders = director.tick(view)
            apply(orders)
            all += orders
            if watchSilence {
                silentRun = view.inRoom(0) || view.inRoom(1) ? 0 : silentRun + 1
                worstSilence = max(worstSilence, silentRun)
            }
        }
        return all
    }

    func seconds(_ time: Double) { step(Int((time / 0.05).rounded())) }
    func resetSteps() { biggestCrossfaderStep = 0; biggestFaderStep = 0 }
}

final class MixTransitionTests: XCTestCase {
    private func track(_ name: String, _ duration: Double = 200, bpm: Double? = 120, slow: Double = .infinity) -> Rig.Track {
        Rig.Track(path: name, duration: duration, grid: bpm.map { BeatGrid(bpm: $0, first: 0) }, readPerSecond: slow)
    }

    /// A playing on its own, B loaded and waiting.
    private func pair(_ a: Rig.Track? = nil, _ b: Rig.Track? = nil, beats: Double = 16) -> Rig {
        let rig = Rig(beats: beats)
        rig.put(0, [a ?? track("a")])
        rig.put(1, [b ?? track("b")])
        rig.play(0)
        return rig
    }

    // MARK: The plan

    func testPlanIsAPlainHalfSecondPerBeatWhenAGridIsMissing() {
        let rig = pair(track("a"), track("b", bpm: nil))
        let plan = rig.director.plan(rig.view)
        XCTAssertEqual(plan?.seconds ?? 0, 8, accuracy: 0.001)
        XCTAssertNil(plan?.rate)
    }

    func testPlanMarriesCloseTemposAndCountsInBeatsOfTheTrackThatPlays() {
        let rig = pair(track("a", bpm: 120), track("b", bpm: 126))
        let plan = rig.director.plan(rig.view)
        XCTAssertEqual(plan?.seconds ?? 0, 8, accuracy: 0.001)
        XCTAssertEqual(plan?.rate ?? 0, 120.0 / 126, accuracy: 0.001)
    }

    func testPlanTakesHalfTimeForTheSameTempo() {
        let rig = pair(track("a", bpm: 140), track("b", bpm: 70))
        XCTAssertEqual(rig.director.plan(rig.view)?.rate ?? 0, 1, accuracy: 0.001)
    }

    func testPlanIsPlainWhenTemposAreFarApartButKeepsTheLengthInBeats() {
        let rig = pair(track("a", bpm: 100), track("b", bpm: 120))
        let plan = rig.director.plan(rig.view)
        XCTAssertNil(plan?.rate)
        XCTAssertEqual(plan?.seconds ?? 0, 9.6, accuracy: 0.001)
    }

    func testPlanIsNoLongerThanWhatTheTrackComingInHasToPlay() {
        let rig = pair(track("a"), track("jingle", 4))
        XCTAssertEqual(rig.director.plan(rig.view)?.seconds ?? 0, 3, accuracy: 0.001)
    }

    func testPlanIsMadeForTheNextTrackOfADeckLeftAtItsEnd() {
        let rig = pair(track("a", bpm: 120), track("b", bpm: 120))
        rig.put(1, [track("b", bpm: 120), track("b2", bpm: nil)])
        rig.view.decks[1].position = rig.view.decks[1].duration
        XCTAssertNil(rig.director.plan(rig.view)?.rate)
    }

    // MARK: A whole transition

    func testMixNowGoesAllTheWayWithoutSilenceAndAtAnEvenPace() {
        let rig = pair()
        rig.watchSilence = true
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.director.phase, .running)
        XCTAssertTrue(rig.view.decks[1].playing)
        rig.resetSteps()
        rig.seconds(8.2)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertEqual(rig.view.crossfader, 1)
        XCTAssertFalse(rig.view.decks[0].playing)
        XCTAssertEqual(rig.view.decks[0].position, rig.view.decks[0].duration)
        XCTAssertTrue(rig.view.inRoom(1))
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
        XCTAssertLessThanOrEqual(rig.biggestCrossfaderStep, 1 / (8 * 20) + 0.0001)
    }

    func testADeckKeptForTheHeadphonesComesInAtTheVolumeItWasSetTo() {
        let rig = pair()
        rig.view.decks[1].room = false; rig.view.decks[1].fader = 0.25
        // The crossfader in the middle: opened as it is, the deck would burst in.
        rig.view.crossfader = 0.5
        XCTAssertFalse(rig.view.inRoom(1))
        let orders = rig.director.mixNow(rig.view)
        // Its volume goes to silence before its way to the room opens: nothing bursts in.
        let shut = orders.firstIndex(of: .fader(1, 0)), opened = orders.firstIndex(of: .room(1, true))
        XCTAssertNotNil(shut); XCTAssertNotNil(opened)
        if let shut, let opened { XCTAssertLessThan(shut, opened) }
        XCTAssertFalse(orders.contains(.fader(1, 1)), "the level it was set to is not thrown away")
        rig.apply(orders)
        rig.seconds(8.2)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertTrue(rig.view.decks[1].room)
        XCTAssertEqual(rig.view.decks[1].fader, 0.25, accuracy: 0.001)
        XCTAssertTrue(rig.view.inRoom(1))
    }

    func testAHandoffCalledOffGivesTheDeckBackToTheHeadphones() {
        let rig = pair()
        rig.view.decks[1].room = false; rig.view.decks[1].fader = 0.25; rig.view.crossfader = 0.5
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(2)
        XCTAssertTrue(rig.view.decks[1].room)
        rig.director.cancel(rig.view)
        rig.seconds(3)
        XCTAssertFalse(rig.view.decks[1].playing)
        XCTAssertFalse(rig.view.decks[1].room, "a Cue held afterwards stays in the headphones")
        XCTAssertEqual(rig.view.decks[1].fader, 0.25, accuracy: 0.001)
    }

    func testADeckLetInByAHandoffThatSucceededStaysInTheRoom() {
        let rig = pair()
        rig.view.decks[1].room = false; rig.view.crossfader = 0.5
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(8.2)
        XCTAssertEqual(rig.director.phase, .done)
        // Its track ends later: the next one of its list must be heard.
        rig.view.decks[1].playing = false
        let orders = rig.director.tick(rig.view)
        XCTAssertFalse(orders.contains(.room(1, false)))
        rig.apply(orders)
        XCTAssertTrue(rig.view.decks[1].room)
    }

    func testAnotherTrackPutOnTheDeckComingInGivesItBackToTheHeadphones() {
        let rig = pair()
        rig.view.decks[1].room = false; rig.view.crossfader = 0.5
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(2)
        XCTAssertTrue(rig.view.decks[1].room)
        // The fade is cut short and the deck stops, as when a track is loaded on it.
        // Before the next look at the decks: a Cue pressed at once is already for the headphones.
        rig.apply(rig.director.replaced(rig.view, deck: 1))
        XCTAssertFalse(rig.view.decks[1].room, "cueing the new track stays in the headphones")
    }

    func testTheDeckThatLeavesIsTheOneTheRoomHears() {
        let rig = pair()
        rig.play(1)
        // B louder on its fader, but kept for the headphones: A is the one the room would lose.
        rig.view.crossfader = 0.5; rig.view.decks[0].fader = 0.6; rig.view.decks[1].fader = 1; rig.view.decks[1].room = false
        XCTAssertEqual(rig.view.outgoing, 0)
    }

    func testMarriedTransitionSetsTheTempoAndStartsOnTheSharedBeat() {
        let rig = pair(track("a", bpm: 120), track("b", bpm: 126))
        rig.view.decks[0].position = 10.25
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.view.decks[1].tempo, 120.0 / 126, accuracy: 0.001)
        // Half a beat into A: half a beat into B, whose beats are 60/126 s long.
        XCTAssertEqual(rig.view.decks[1].position, 0.5 * 60 / 126, accuracy: 0.001)
    }

    func testHalfTimeTransitionStartsOnTheFasterPulse() {
        let rig = pair(track("a", bpm: 140), track("b", bpm: 70))
        // Half a beat into the fast one is a quarter of a beat of the slow one.
        rig.view.decks[0].position = 1.5 * 60 / 140
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.view.decks[1].position, 0.75 * 60 / 70, accuracy: 0.001)
    }

    func testPlainFadeBringsTheTrackInAtItsOwnSpeedAndDropsSync() {
        let rig = pair(track("a", bpm: 100), track("b", bpm: 120))
        rig.view.decks[1].tempo = 0.9
        let orders = rig.director.mixNow(rig.view)
        rig.apply(orders)
        XCTAssertEqual(rig.view.decks[1].tempo, 1)
        XCTAssertTrue(orders.contains(.synced(0, false)) && orders.contains(.synced(1, false)))
    }

    func testTrackComingInThroughAnOpenCrossfaderRisesFromSilence() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0.8
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.view.decks[1].fader, 0)
        rig.resetSteps()
        rig.seconds(1)
        XCTAssertGreaterThan(rig.view.decks[1].fader, 0)
        XCTAssertLessThan(rig.view.decks[1].fader, 0.8)
        rig.seconds(2)
        XCTAssertEqual(rig.view.decks[1].fader, 0.8)
        // Up over the first third of eight seconds: never faster than that.
        XCTAssertLessThanOrEqual(rig.biggestFaderStep, 0.8 * 3 / (8 * 20) + 0.0001)
    }

    func testVolumeTakenByHandDuringTheRiseIsLeftAlone() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(1)
        rig.view.decks[1].fader = 0.2
        rig.seconds(4)
        XCTAssertEqual(rig.view.decks[1].fader, 0.2)
    }

    func testShutVolumeIsOpenedSoThatSomethingComesIn() {
        let rig = pair()
        rig.view.decks[1].fader = 0
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.view.decks[1].fader, 1)
    }

    func testFadeIsNoLongerThanWhatTheTrackLeavingHasLeft() {
        let rig = pair(track("a", 100), track("b"))
        rig.watchSilence = true
        rig.view.decks[0].position = 98
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(2.1)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertEqual(rig.view.crossfader, 1)
        XCTAssertLessThanOrEqual(rig.worstSilence, 1); XCTAssertEqual(rig.cuts, 0)
    }

    // MARK: Cancelling

    func testCancelBeforeTheStartDropsEveryRequest() {
        let rig = pair()
        rig.director.arm(rig.view)
        rig.director.setAuto(true)
        rig.director.cancel(rig.view)
        XCTAssertFalse(rig.director.once || rig.director.auto)
        XCTAssertEqual(rig.director.phase, .cancelled)
        rig.seconds(4.2)
        XCTAssertEqual(rig.director.phase, .idle)
    }

    func testCancelDuringTheFadeComesBackAndPutsTheOtherDeckBackAsItWas() {
        let rig = pair()
        rig.watchSilence = true
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0.7
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(4)
        rig.director.cancel(rig.view)
        rig.resetSteps()
        rig.seconds(1.05)
        XCTAssertEqual(rig.director.phase, .cancelled)
        XCTAssertEqual(rig.view.crossfader, 0.5, accuracy: 0.001)
        XCTAssertFalse(rig.view.decks[1].playing)
        XCTAssertEqual(rig.view.decks[1].fader, 0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(rig.biggestFaderStep, 0.7 / 20 + 0.001)
        rig.seconds(0.7)
        XCTAssertEqual(rig.view.decks[1].fader, 0.7, accuracy: 0.001)
        XCTAssertEqual(rig.view.decks[1].position, 0)
        XCTAssertTrue(rig.view.inRoom(0))
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
    }

    func testCancelLeavesADeckThatWasShutShutAgain() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(4)
        rig.director.cancel(rig.view)
        rig.seconds(2)
        XCTAssertEqual(rig.view.decks[1].fader, 0)
    }

    func testCancelDoesNotUndoWhatTheHandDidMeanwhile() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(4)
        rig.director.cancel(rig.view)
        rig.seconds(1.05)
        rig.view.decks[1].fader = 0.4
        rig.view.decks[1].position = 60
        rig.seconds(1)
        XCTAssertEqual(rig.view.decks[1].fader, 0.4)
        XCTAssertEqual(rig.view.decks[1].position, 60)
    }

    func testCancelTooCloseToTheEndLetsTheFadeFinish() {
        let rig = pair(track("a", 100), track("b"))
        rig.view.decks[0].position = 95
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(3.8)
        rig.director.cancel(rig.view)
        rig.seconds(1.5)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertTrue(rig.view.decks[1].playing)
    }

    func testCancelledBarComesBackFromWhereItWas() {
        let rig = pair()
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(0.8)
        let before = rig.director.progress
        rig.director.cancel(rig.view)
        rig.step()
        XCTAssertLessThanOrEqual(rig.director.progress, before)
    }

    // MARK: The hand takes over

    func testTakingTheCrossfaderStopsThereWithoutMovingAnyLevel() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0.8
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(1)
        let fader = rig.view.decks[1].fader
        rig.director.crossfaderTaken(rig.view)
        rig.view.crossfader = 0.6
        let orders = rig.step(20)
        XCTAssertFalse(orders.contains { if case .fader = $0 { return true }; if case .crossfader = $0 { return true }; return false })
        XCTAssertEqual(rig.view.decks[1].fader, fader)
        XCTAssertTrue(rig.view.decks[0].playing && rig.view.decks[1].playing)
        XCTAssertEqual(rig.director.phase, .idle)
    }

    func testAutomationLeavesBothTracksAloneAfterATakeoverUntilANewTrack() {
        let rig = pair(track("a", 30), track("b", 300))
        rig.put(0, [track("a", 30), track("a2", 300)])
        rig.play(0)
        rig.director.setAuto(true)
        rig.view.decks[0].position = 20
        rig.seconds(3)
        XCTAssertEqual(rig.director.phase, .running)
        rig.director.crossfaderTaken(rig.view)
        rig.view.crossfader = 1
        rig.view.decks[0].playing = false
        rig.seconds(5)
        // B plays alone, A paused in the middle of its track: nothing brings A back by itself.
        XCTAssertNil(rig.director.countdown(rig.view))
        XCTAssertFalse(rig.director.guards(0, rig.view))
        XCTAssertFalse(rig.view.decks[0].playing)
    }

    func testStoppingTheTrackComingInByHandReturnsToTheOther() {
        let rig = pair()
        rig.watchSilence = true
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(4)
        rig.view.decks[1].playing = false
        rig.seconds(1.2)
        XCTAssertEqual(rig.view.crossfader, 0, accuracy: 0.001)
        XCTAssertTrue(rig.view.inRoom(0))
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
    }

    func testPuttingATrackByHandEndsTheTransitionWhereItStands() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0.6
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(1)
        rig.apply(rig.director.replaced(rig.view))
        XCTAssertFalse(rig.director.fading)
        XCTAssertEqual(rig.view.decks[1].fader, 0.6)
        XCTAssertEqual(rig.director.phase, .idle)
    }

    // MARK: No silence that could be avoided

    func testEndReachedBeforeTheStartHandsTheRoomOverAtOnce() {
        let rig = pair()
        rig.watchSilence = true
        rig.director.arm(rig.view)
        rig.step()
        rig.view.decks[0].position = rig.view.decks[0].duration - 0.01
        rig.seconds(0.3)
        XCTAssertTrue(rig.view.decks[1].playing)
        XCTAssertEqual(rig.view.crossfader, 1)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertLessThanOrEqual(rig.worstSilence, 1); XCTAssertEqual(rig.cuts, 0)
    }

    func testTrackStillBeingReadTakesTheRoomAsSoonAsItCan() {
        let rig = pair(track("a", 10), track("b", 200, slow: 2))
        rig.director.setAuto(true)
        rig.view.decks[0].position = 9.9
        rig.seconds(0.3)
        XCTAssertEqual(rig.director.pending, 1)
        XCTAssertEqual(rig.director.phase, .preparing)
        XCTAssertTrue(rig.director.guards(1, rig.view))
        rig.seconds(3)
        XCTAssertTrue(rig.view.decks[1].playing)
        XCTAssertNil(rig.director.pending)
    }

    func testAWaitStartedByTheAutomationEndsWithTheRequest() {
        let rig = pair(track("a", 10), track("b", 200, slow: 1))
        rig.director.setAuto(true)
        rig.view.decks[0].position = 9.9
        rig.seconds(0.3)
        XCTAssertEqual(rig.director.pending, 1)
        rig.director.setAuto(false)
        rig.seconds(6)
        XCTAssertNil(rig.director.pending)
        XCTAssertFalse(rig.view.decks[1].playing)
    }

    func testAWaitEndsWhenThePlayerTakesTheSound() {
        let rig = pair(track("a", 10), track("b", 200, slow: 1))
        rig.director.setAuto(true)
        rig.view.decks[0].position = 9.9
        rig.seconds(0.3)
        rig.director.playerStarted()
        rig.seconds(6)
        XCTAssertFalse(rig.view.decks[1].playing)
    }

    func testMixNowIsRefusedWhileTheCueIsNotReadYet() {
        let rig = pair(track("a"), track("b", 200, slow: 1))
        rig.seconds(3.2)
        XCTAssertEqual(rig.director.obstacle(rig.view), .stillReading(1))
        XCTAssertTrue(rig.director.mixNow(rig.view).isEmpty)
        XCTAssertNil(rig.director.pending)
    }

    func testMixNowIsKeptUntilTheWholeFadeIsReadAndOutlivesAutoMix() {
        let rig = pair(track("a"), track("b", 200, slow: 1))
        rig.watchSilence = true
        rig.seconds(5)
        XCTAssertNil(rig.director.obstacle(rig.view))
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.director.pending, 1)
        XCTAssertFalse(rig.view.decks[1].playing)
        rig.director.setAuto(true); rig.director.setAuto(false)
        rig.seconds(8)
        XCTAssertNil(rig.director.pending)
        XCTAssertEqual(rig.director.phase, .running)
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
    }

    func testMixNowOnADeckLeftAtItsEndReadsItsNextTrackFirst() {
        let rig = pair()
        rig.put(1, [track("b"), track("b2")])
        rig.view.decks[1].position = 200
        let orders = rig.director.mixNow(rig.view)
        XCTAssertEqual(orders, [.loadNext(1, start: false)])
        rig.apply(orders)
        rig.seconds(0.2)
        XCTAssertEqual(rig.view.decks[1].path, "b2")
        XCTAssertEqual(rig.director.phase, .running)
    }

    func testOwnListGoesFirstWhenTheOtherDeckIsStillBeingRead() {
        let rig = Rig()
        rig.put(0, [track("a", 10), track("a2")])
        rig.put(1, [track("b", 200, slow: 0.5)])
        rig.play(0)
        rig.director.arm(rig.view)
        rig.view.decks[0].position = 9.9
        rig.seconds(0.3)
        XCTAssertEqual(rig.view.decks[0].path, "a2")
        XCTAssertTrue(rig.view.decks[0].playing)
        XCTAssertNil(rig.director.pending)
        XCTAssertFalse(rig.director.once)
    }

    func testUnreadableTrackComingInGivesWayToTheNextOfItsList() {
        let rig = pair(track("a", 10), track("b"))
        var bad = track("bad"); bad.unreadable = true
        rig.put(1, [track("b0"), bad, track("good")], at: 0)
        rig.view.decks[1].position = 200
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertNil(rig.view.decks[1].path)
        rig.seconds(0.3)
        XCTAssertEqual(rig.view.decks[1].path, "good")
        XCTAssertEqual(rig.director.phase, .running)
    }

    func testShortTrackComingInThatRunsOutGivesTheRoomBack() {
        // The fade is planned no longer than the track coming in; sent near its end by hand, it runs out all the same.
        let rig = pair(track("a"), track("jingle", 60))
        rig.watchSilence = true
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(2)
        rig.view.decks[1].position = 59.8
        rig.seconds(2)
        XCTAssertTrue(rig.view.inRoom(0))
        XCTAssertEqual(rig.view.crossfader, 0, accuracy: 0.001)
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
        // It ran out by itself: it stays at its end, and nobody is said to have taken over.
        XCTAssertEqual(rig.view.decks[1].position, 60)
        rig.director.setAuto(true)
        XCTAssertFalse(rig.director.guards(1, rig.view))
    }

    func testOutgoingDeckStoppedDuringTheFadeLeavesTheRoomToTheOther() {
        let rig = pair()
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(2)
        rig.view.decks[0].playing = false
        rig.step(2)
        XCTAssertEqual(rig.view.crossfader, 1)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertTrue(rig.view.inRoom(1))
    }

    func testReturnThatLosesItsTargetKeepsTheDeckThatPlaysAudible() {
        let rig = pair()
        rig.view.crossfader = 0.5
        rig.view.decks[1].fader = 0
        rig.apply(rig.director.mixNow(rig.view))
        rig.seconds(4)
        rig.director.cancel(rig.view)
        rig.seconds(0.5)
        rig.view.decks[0].playing = false
        rig.seconds(1.5)
        XCTAssertEqual(rig.view.crossfader, 1)
        XCTAssertTrue(rig.view.inRoom(1))
        XCTAssertEqual(rig.view.decks[1].fader, 1)
    }

    func testBothTracksEndingInTheSameSecondLetAListCarryOn() {
        let rig = Rig()
        rig.put(0, [track("a", 30), track("a2")])
        rig.put(1, [track("b", 30)])
        rig.play(0)
        rig.director.setAuto(true)
        rig.view.decks[0].position = 22
        rig.seconds(1)
        XCTAssertEqual(rig.director.phase, .running)
        // Both sent to their very end: they run out on the same look.
        rig.view.decks[0].position = 29.99; rig.view.decks[1].position = 29.99
        let orders = rig.step(3)
        XCTAssertTrue(orders.contains(.loadNext(0, start: true)))
        rig.seconds(1)
        XCTAssertTrue(rig.view.decks.contains(where: \.playing))
        XCTAssertTrue(rig.view.inRoom(0) || rig.view.inRoom(1))
    }

    func testWithBothDecksPlayingEachListCarriesOn() {
        let rig = pair()
        rig.play(1)
        rig.director.arm(rig.view)
        XCTAssertFalse(rig.director.leaving(0, rig.view))
        XCTAssertFalse(rig.director.leaving(1, rig.view))
    }

    func testNoListStartsItsNextTrackDuringAFadeOrBeforeAHandover() {
        let rig = pair()
        rig.director.arm(rig.view)
        XCTAssertTrue(rig.director.leaving(0, rig.view))
        rig.director.arm(rig.view)
        XCTAssertFalse(rig.director.leaving(0, rig.view))
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertTrue(rig.director.leaving(0, rig.view) && rig.director.leaving(1, rig.view))
    }

    func testAKeptMixNowTakesTheRoomOnTheVeryLookTheOtherTrackEnds() {
        let rig = pair(track("a", 100), track("b", 200, slow: 1))
        rig.seconds(5)
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertEqual(rig.director.pending, 1)
        rig.view.decks[0].position = 99.99
        rig.step()
        XCTAssertTrue(rig.view.decks[1].playing, "no look goes by in silence")
        XCTAssertEqual(rig.view.crossfader, 1)
    }

    func testTwoEndsOnTheSameLookLetTheSecondSeeWhatTheFirstDecided() {
        let rig = Rig()
        var bad = track("bad"); bad.unreadable = true
        rig.put(0, [track("a", 30), bad, track("a3")])
        rig.put(1, [track("b", 30)])
        rig.play(0); rig.play(1)
        rig.director.setAuto(true)
        rig.view.decks[0].position = 29.99; rig.view.decks[1].position = 29.99
        rig.step()
        // A carries on with a track that cannot be read; B, which ended on the same look, knows A is taking its next one.
        XCTAssertEqual(rig.director.pending, 0)
        rig.seconds(0.5)
        XCTAssertEqual(rig.view.decks[0].path, "a3")
        XCTAssertTrue(rig.view.decks[0].playing)
    }

    func testAListThatCarriesOnAloneAfterBothEndedIsGivenTheRoom() {
        let rig = Rig()
        rig.put(0, [track("a", 30), track("a2", 200, slow: 2)])
        rig.put(1, [track("b", 30)])
        rig.play(0); rig.play(1)
        rig.view.crossfader = 1
        rig.director.setAuto(true)
        rig.view.decks[0].position = 29.99; rig.view.decks[1].position = 29.99
        rig.seconds(4)
        XCTAssertTrue(rig.view.decks[0].playing)
        XCTAssertTrue(rig.view.inRoom(0), "it plays where nobody hears it")
        XCTAssertNil(rig.director.pending)
    }

    func testADeckHeardUnderAHeldCueWhileItIsWaitedForIsNotSentToTheRoom() {
        let rig = pair(track("a", 10), track("b", 200, slow: 1))
        rig.view.crossfader = 0
        rig.view.decks[1].fader = 0
        rig.director.setAuto(true)
        rig.view.decks[0].position = 9.99
        rig.seconds(3.5)
        XCTAssertEqual(rig.director.pending, 1)
        // Cue held on B: it plays, for the headphones only.
        rig.view.decks[1].playing = true
        let orders = rig.step(2)
        XCTAssertFalse(orders.contains { if case .crossfader = $0 { return true }; if case .fader = $0 { return true }; return false })
        XCTAssertEqual(rig.view.decks[1].fader, 0)
    }

    func testAFadeStartingAsAVolumeIsGivenBackSeesThatVolume() {
        // The look on which the volume comes back is found by trying each one: the fade is started on that very look.
        var met = false
        for wait in 6...16 {
            let rig = pair(track("a", 100), track("b"))
            rig.view.crossfader = 0.5
            rig.view.decks[1].fader = 0.4
            rig.apply(rig.director.mixNow(rig.view))
            rig.seconds(3)
            rig.director.cancel(rig.view)
            rig.seconds(1.05)
            rig.director.arm(rig.view)
            rig.step(wait)
            rig.view.decks[0].position = 100 - 8.2
            let orders = rig.step()
            guard orders.contains(.fader(1, 0.4)), orders.contains(.play(1, atSpeed: true, keepsHeldCue: true)) else { continue }
            met = true
            rig.seconds(4)
            XCTAssertEqual(rig.director.phase, .running)
            XCTAssertEqual(rig.view.decks[1].fader, 0.4, accuracy: 0.001)
        }
        XCTAssertTrue(met, "no look had both the volume given back and the fade started")
    }

    func testAReCueThatFallsDueOnANaturalEndLeavesTheEndToTheList() {
        // Called back, started again by hand near its end, and ending on the very look it was to go back to its cue.
        for wait in 0...12 {
            for looks in 1...13 {
                let rig = Rig()
                rig.put(0, [track("a", 100)])
                rig.put(1, [track("b", 30), track("b2")])
                rig.play(0)
                rig.apply(rig.director.mixNow(rig.view))
                rig.seconds(3)
                // Called back with little left to play: it stops within a second of its end.
                rig.view.decks[1].position = 28.3
                rig.director.cancel(rig.view)
                rig.seconds(1.05)
                XCTAssertFalse(rig.view.decks[1].playing)
                XCTAssertEqual(rig.view.decks[1].path, "b")
                rig.step(wait)
                // Sent near its end and started by hand: it ends `looks` looks from here.
                rig.view.decks[1].position = 30 - 0.04 - Double(looks - 1) * 0.05
                rig.play(1)
                rig.step(looks + 4)
                XCTAssertEqual(rig.view.decks[1].path, "b2", "the list did not carry on (\(wait), \(looks))")
            }
        }
    }

    func testMixNowSaysWhetherItStartsOnTheSpot() {
        let slow = pair(track("a"), track("b", 200, slow: 1))
        slow.seconds(6)
        XCTAssertNil(slow.director.obstacle(slow.view))
        XCTAssertFalse(slow.director.startsNow(slow.view), "six seconds read, eight to last")
        slow.seconds(8)
        XCTAssertTrue(slow.director.startsNow(slow.view))
        let spent = pair()
        spent.put(1, [track("b"), track("b2")])
        spent.view.decks[1].position = 200
        XCTAssertNil(spent.director.obstacle(spent.view))
        XCTAssertFalse(spent.director.startsNow(spent.view), "its next track has to be read first")
    }

    // MARK: “At the end of the track”

    func testArmingNeedsATrackThatPlays() {
        let rig = Rig()
        rig.put(0, [track("a")])
        rig.director.arm(rig.view)
        XCTAssertFalse(rig.director.once)
    }

    func testArmedTransitionStartsNearTheEndAndIsAskedOnlyOnce() {
        let rig = pair(track("a", 60), track("b"))
        rig.watchSilence = true
        rig.director.arm(rig.view)
        rig.step()
        XCTAssertEqual(rig.director.phase, .armed)
        XCTAssertEqual(rig.director.countdown(rig.view) ?? 0, 60 - 0.05 - 8, accuracy: 0.01)
        rig.view.decks[0].position = 51
        rig.seconds(1)
        XCTAssertEqual(rig.director.phase, .running)
        rig.seconds(9)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertFalse(rig.director.once)
        XCTAssertEqual(rig.worstSilence, 0); XCTAssertEqual(rig.cuts, 0)
    }

    func testArmedRequestDoesNotPassOnToAnotherTrack() {
        let rig = pair()
        rig.director.arm(rig.view)
        rig.step()
        rig.view.decks[0].playing = false
        rig.play(1)
        rig.step(2)
        XCTAssertFalse(rig.director.once)
        XCTAssertEqual(rig.director.phase, .idle)
    }

    func testArmedRequestIsOverWhenTheListCarriedOnByItself() {
        let rig = Rig()
        rig.put(0, [track("a", 10), track("a2")])
        rig.play(0)
        rig.director.arm(rig.view)
        rig.view.decks[0].position = 9.9
        rig.seconds(0.3)
        XCTAssertEqual(rig.view.decks[0].path, "a2")
        XCTAssertFalse(rig.director.once)
    }

    func testNothingStartsInALoopOrBackwards() {
        let rig = pair(track("a", 60), track("b"))
        rig.director.arm(rig.view)
        rig.view.decks[0].position = 55
        rig.view.decks[0].looping = true
        rig.step(4)
        XCTAssertNotEqual(rig.director.phase, .running)
        XCTAssertNil(rig.director.countdown(rig.view))
        rig.view.decks[0].looping = false
        rig.view.decks[0].reverse = true
        rig.step(2)
        XCTAssertNotEqual(rig.director.phase, .running)
    }

    func testASingleRequestOnlyTakesFromTheListOfItsOwnDeck() {
        let rig = Rig()
        rig.put(0, [track("a", 60), track("a2")])
        rig.play(0)
        rig.view.decks[0].continues = false
        rig.director.arm(rig.view)
        let orders = rig.step(3)
        XCTAssertFalse(orders.contains { if case .deal = $0 { return true }; return false })
        XCTAssertEqual(rig.director.phase, .failed(.noNext))
    }

    func testAutoMixDealsOneListBetweenTheTwoDecks() {
        let rig = Rig()
        rig.put(0, [track("a", 60), track("a2"), track("a3")])
        rig.play(0)
        rig.director.setAuto(true)
        rig.step(2)
        XCTAssertEqual(rig.view.decks[1].path, "a2")
        XCTAssertEqual(rig.lists[0].map(\.path), ["a", "a3"])
        XCTAssertEqual(rig.director.phase, .armed)
    }

    func testAutoMixFeedsTheDeckThatWentOut() {
        let rig = Rig()
        rig.put(0, [track("a", 30), track("a2")])
        rig.put(1, [track("b")])
        rig.play(0)
        rig.director.setAuto(true)
        rig.view.decks[0].position = 22
        rig.seconds(9)
        XCTAssertEqual(rig.director.phase, .done)
        XCTAssertEqual(rig.view.decks[0].path, "a2")
        XCTAssertFalse(rig.view.decks[0].playing)
    }

    // MARK: Protection

    func testWhatTheRoomHearsIsGuardedHoweverQuiet() {
        let rig = pair()
        rig.view.decks[0].fader = 0.04
        XCTAssertTrue(rig.director.guards(0, rig.view))
        XCTAssertFalse(rig.director.guards(1, rig.view))
        rig.view.decks[0].fader = 0
        XCTAssertFalse(rig.director.guards(0, rig.view))
    }

    func testTheDeckAnArmedTransitionWaitsForIsGuardedEvenWhileItIsRead() {
        let rig = pair(track("a"), track("b", 200, slow: 1))
        rig.director.arm(rig.view)
        XCTAssertTrue(rig.director.guards(1, rig.view))
        rig.view.decks[1] = { var deck = rig.view.decks[1]; deck.loading = false; deck.loaded = true; deck.position = 200; return deck }()
        XCTAssertFalse(rig.director.guards(1, rig.view), "left at its end, it takes the next track freely")
    }

    func testBothDecksAreGuardedDuringAFade() {
        let rig = pair()
        rig.apply(rig.director.mixNow(rig.view))
        XCTAssertTrue(rig.director.guards(0, rig.view) && rig.director.guards(1, rig.view))
    }

    // MARK: The warning

    func testWarnsOncePerPlayingBetweenThirtyAndTwentySecondsFromTheEnd() {
        let rig = Rig()
        rig.put(0, [track("a", 100)])
        rig.play(0)
        rig.view.decks[0].position = 60
        XCTAssertFalse(rig.step(20).contains(.endsSoon(0, ready: false)))
        rig.view.decks[0].position = 71
        XCTAssertEqual(rig.step(40).filter { $0 == .endsSoon(0, ready: false) }.count, 1)
        // Sent back far from its end, the same track is warned about again.
        rig.view.decks[0].position = 40
        rig.step()
        rig.view.decks[0].position = 71
        XCTAssertTrue(rig.step(2).contains(.endsSoon(0, ready: false)))
    }

    func testWarningSaysTheOtherDeckIsReadyWhenItIs() {
        let rig = pair(track("a", 100), track("b"))
        rig.view.decks[0].position = 71
        XCTAssertTrue(rig.step(2).contains(.endsSoon(0, ready: true)))
    }

    func testNoWarningWhenSomethingWillFollow() {
        let rig = Rig()
        rig.put(0, [track("a", 100), track("a2")])
        rig.play(0)
        rig.view.decks[0].position = 71
        XCTAssertFalse(rig.step(4).contains { if case .endsSoon = $0 { return true }; return false })
        let short = Rig()
        short.put(0, [track("blip", 25)])
        short.play(0)
        XCTAssertFalse(short.step(40).contains { if case .endsSoon = $0 { return true }; return false })
    }
}
