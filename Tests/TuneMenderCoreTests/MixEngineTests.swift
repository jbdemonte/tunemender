import XCTest
@testable import TuneMenderCore

final class MixEngineTests: XCTestCase {
    /// A track holding one tone on the left and, when asked, another on the right.
    private func tone(_ frequency: Double, seconds: Double = 4, rate: Double = 44_100, level: Float = 0.5) -> TrackSamples {
        let count = Int(seconds * rate)
        let samples = TrackSamples(rate: rate, capacity: count)
        let wave = (0..<count).map { Float(sin(2 * Double.pi * frequency * Double($0) / rate)) * level }
        wave.withUnsafeBufferPointer { samples.append(left: $0.baseAddress!, right: $0.baseAddress!, count: count) }
        samples.finish()
        return samples
    }

    /// A track whose every frame says where it is: a slope from 0 to 1.
    private func ramp(frames: Int = 44_100, rate: Double = 44_100) -> TrackSamples {
        let samples = TrackSamples(rate: rate, capacity: frames)
        let wave = (0..<frames).map { Float($0) / Float(frames) * 0.9 }
        wave.withUnsafeBufferPointer { samples.append(left: $0.baseAddress!, right: $0.baseAddress!, count: frames) }
        samples.finish()
        return samples
    }

    /// A track with one tone on the left and another on the right.
    private func stereo(_ leftFrequency: Double, _ rightFrequency: Double, seconds: Double = 4, rate: Double = 44_100) -> TrackSamples {
        let count = Int(seconds * rate)
        let samples = TrackSamples(rate: rate, capacity: count)
        let left = (0..<count).map { Float(sin(2 * Double.pi * leftFrequency * Double($0) / rate)) * 0.5 }
        let right = (0..<count).map { Float(sin(2 * Double.pi * rightFrequency * Double($0) / rate)) * 0.5 }
        left.withUnsafeBufferPointer { one in right.withUnsafeBufferPointer { two in samples.append(left: one.baseAddress!, right: two.baseAddress!, count: count) } }
        samples.finish()
        return samples
    }

    /// The left channels in `main` and `cue`, the right ones beside them.
    private struct Heard { var main: [Float]; var cue: [Float]; var mainRight: [Float] = []; var cueRight: [Float] = [] }

    private func run(_ engine: MixEngine, seconds: Double, block: Int = 512) -> Heard {
        let total = Int(seconds * engine.sampleRate)
        var heard = Heard(main: [], cue: [])
        var left = [Float](repeating: 0, count: block), right = left, cueLeft = left, cueRight = left
        var done = 0
        while done < total {
            let part = min(block, total - done)
            engine.render(count: part, mainLeft: &left, mainRight: &right, cueLeft: &cueLeft, cueRight: &cueRight)
            heard.main += left.prefix(part); heard.cue += cueLeft.prefix(part)
            heard.mainRight += right.prefix(part); heard.cueRight += cueRight.prefix(part)
            done += part
        }
        return heard
    }

    /// The pitch of a tone, from how often it crosses zero going up.
    private func pitch(_ wave: ArraySlice<Float>, rate: Double) -> Double {
        var first: Double?, last = 0.0, crossings = 0
        let list = Array(wave)
        for index in 1..<list.count where list[index - 1] < 0 && list[index] >= 0 {
            let at = Double(index - 1) + Double(-list[index - 1] / (list[index] - list[index - 1]))
            if first == nil { first = at } else { crossings += 1 }
            last = at
        }
        guard let first, crossings > 0 else { return 0 }
        return Double(crossings) * rate / (last - first)
    }

    private func peak(_ wave: ArraySlice<Float>) -> Float { wave.reduce(0) { max($0, abs($1)) } }

    private func engine(_ rate: Double = 44_100, a: TrackSamples? = nil, b: TrackSamples? = nil) -> MixEngine {
        let engine = MixEngine(sampleRate: rate)
        engine.load(0, a); engine.load(1, b)
        // Deck A alone unless a test says otherwise.
        engine.update { $0.crossfader = 0 }
        return engine
    }

    func testFasterIsHigherAndTheRateOfTheFileIsFollowed() {
        let mixer = engine(a: tone(440))
        mixer.update(0) { $0.tempo = 1.08 }
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 1)
        XCTAssertEqual(pitch(heard.main[4000...], rate: 44_100), 440 * 1.08, accuracy: 0.5)
        XCTAssertEqual(mixer.status(0).position, 1.08, accuracy: 0.01)

        // A file at 44.1 kHz on a card at 48 kHz keeps its pitch.
        let other = engine(48_000, a: tone(440))
        other.setPlaying(0, true)
        XCTAssertEqual(pitch(run(other, seconds: 1).main[4000...], rate: 48_000), 440, accuracy: 0.5)
        XCTAssertEqual(other.status(0).position, 1, accuracy: 0.01)
    }

    func testBackwardsThePartsComeOutInReverse() {
        let mixer = engine(a: ramp())
        mixer.seek(0, to: 0.9)
        mixer.update(0) { $0.reverse = true }
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 0.5).main
        XCTAssertGreaterThan(heard[2000], heard[12_000])
        XCTAssertGreaterThan(heard[12_000], heard[20_000])
        XCTAssertEqual(mixer.status(0).position, 0.4, accuracy: 0.01)
        XCTAssertEqual(mixer.status(0).speed, -1, accuracy: 0.001)
    }

    func testAHandOnTheRecordLeadsIt() {
        let mixer = engine(a: ramp())
        mixer.seek(0, to: 0.5)
        mixer.setPlaying(0, true)
        mixer.scratch(0, touching: true, speed: -2)
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, 0.3, accuracy: 0.03)
        mixer.scratch(0, touching: true, speed: 0)
        _ = run(mixer, seconds: 0.1)
        let held = mixer.status(0).position
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, held, accuracy: 0.002, "held still under the hand")
        // Let go: it plays on from there.
        mixer.scratch(0, touching: false)
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, held + 0.1, accuracy: 0.01)
    }

    func testThePlatterTakesItsTimeAndABrakeSlowsToAStop() {
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0.5; $0.stopTime = 0.5 }
        mixer.setPlaying(0, true)
        _ = run(mixer, seconds: 0.25)
        XCTAssertEqual(mixer.status(0).speed, 0.5, accuracy: 0.05)
        _ = run(mixer, seconds: 0.5)
        XCTAssertEqual(mixer.status(0).speed, 1, accuracy: 0.001)
        mixer.brake(0, over: 1)
        _ = run(mixer, seconds: 0.5)
        XCTAssertEqual(mixer.status(0).speed, 0.5, accuracy: 0.05)
        _ = run(mixer, seconds: 0.7)
        XCTAssertEqual(mixer.status(0).speed, 0)
        XCTAssertFalse(mixer.status(0).playing)
        // Thrown backwards: it goes back, then stops.
        let before = mixer.status(0).position
        mixer.spinBack(0)
        _ = run(mixer, seconds: 2)
        XCTAssertLessThan(mixer.status(0).position, before - 0.3)
        XCTAssertEqual(mixer.status(0).speed, 0)
    }

    func testAStoppedRecordIsSilentAndStartsWithoutAClick() {
        // Stopped at once (no brake): the sample under the needle must not stay on as a constant level.
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0 }
        mixer.setPlaying(0, true)
        // Stopped a quarter of the way through a period: the needle rests near the top of the wave.
        let played = run(mixer, seconds: 13_255.0 / 44_100).main
        mixer.setPlaying(0, false)
        let stopped = run(mixer, seconds: 0.5).main
        XCTAssertEqual(mixer.status(0).speed, 0)
        XCTAssertLessThan(peak(stopped[Int(0.05 * 44_100)...]), 0.001, "silent once it stands still")
        mixer.setPlaying(0, true)
        let again = run(mixer, seconds: 0.2).main
        // No step on the way down nor on the way back up, the joins between recordings included: from one
        // sample to the next the level moves no more than a 440 Hz tone at this level does.
        assertSmooth(played.suffix(64) + stopped + again)
        XCTAssertGreaterThan(peak(again[Int(0.1 * 44_100)...]), 0.2, "it plays again")
    }

    /// From one sample to the next, no more than a 440 Hz tone at level 0.5 moves (with some room).
    /// No step larger than a sine of `frequency` at 0.5 makes, with a margin.
    private func assertSmooth(_ wave: [Float], frequency: Double = 440, file: StaticString = #filePath, line: UInt = #line) {
        let most: Float = 0.5 * Float(2 * Double.pi * frequency / 44_100) * 1.5
        let worst = zip(wave.dropFirst(), wave).map { abs($0 - $1) }.max() ?? 0
        XCTAssertLessThan(worst, most, "a step of \(worst)", file: file, line: line)
    }

    func testARecordHeldStillByHandFadesAndComesBackWithoutAClick() {
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0 }
        mixer.setPlaying(0, true)
        let played = run(mixer, seconds: 13_255.0 / 44_100, block: 300).main
        mixer.hold(0, true)
        let held = run(mixer, seconds: 0.2, block: 300).main
        XCTAssertLessThan(peak(held[Int(0.05 * 44_100)...]), 0.001, "silent while held")
        mixer.hold(0, false)
        let again = run(mixer, seconds: 0.2, block: 300).main
        assertSmooth(played.suffix(64) + held + again)
        XCTAssertGreaterThan(peak(again[Int(0.1 * 44_100)...]), 0.2, "it plays again")
    }

    func testAHandThatTakesTheRecordAndMovesItAtOnceDoesNotClick() {
        // The real gesture: the hand holds the deck and moves the track in the same instant, then
        // several times, to places whose waves are opposite. Both channels, in the room and in the
        // headphones.
        let mixer = engine(a: stereo(440, 660, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0; $0.cue = true }
        mixer.update { $0.cueMix = 0 }
        mixer.setPlaying(0, true)
        // A crest on the left: the hand then takes the track to a trough of it.
        let before = run(mixer, seconds: 13_255.0 / 44_100, block: 300)
        var heard = Heard(main: [], cue: [])
        mixer.hold(0, true)
        for place in [13_255.0 + 50, 22_000, 22_050, 30_000] {
            mixer.seek(0, to: place / 44_100)
            let part = run(mixer, seconds: 0.02, block: 300)
            heard.main += part.main; heard.cue += part.cue; heard.mainRight += part.mainRight; heard.cueRight += part.cueRight
        }
        mixer.hold(0, false)
        let after = run(mixer, seconds: 0.2, block: 300)
        assertSmooth(before.main.suffix(64) + heard.main + after.main, frequency: 440)
        assertSmooth(before.mainRight.suffix(64) + heard.mainRight + after.mainRight, frequency: 660)
        assertSmooth(before.cue.suffix(64) + heard.cue + after.cue, frequency: 440)
        assertSmooth(before.cueRight.suffix(64) + heard.cueRight + after.cueRight, frequency: 660)
        XCTAssertGreaterThan(peak(before.cue[Int(0.1 * 44_100)...]), 0.2, "the headphones hear the deck")
        XCTAssertGreaterThan(peak(after.mainRight[Int(0.1 * 44_100)...]), 0.2, "it plays again")
    }

    func testAHandThatLetsGoAtOnceDoesNotClickEither() {
        // Taken, moved to the opposite of the wave and let go after 0, 64, 128 or 256 frames: the
        // sound fades from the last frame heard into the new place, never jumps.
        for frames in [0, 64, 128, 256] {
            let mixer = engine(a: stereo(440, 660, seconds: 6))
            mixer.update(0) { $0.startTime = 0; $0.stopTime = 0 }
            mixer.setPlaying(0, true)
            let before = run(mixer, seconds: 13_255.0 / 44_100, block: 64)
            mixer.hold(0, true)
            mixer.seek(0, to: (13_255.0 + 50) / 44_100)
            let held = frames > 0 ? run(mixer, seconds: Double(frames) / 44_100, block: 64) : Heard(main: [], cue: [])
            mixer.hold(0, false)
            let after = run(mixer, seconds: 0.1, block: 64)
            assertSmooth(before.main.suffix(64) + held.main + after.main, frequency: 440)
            assertSmooth(before.mainRight.suffix(64) + held.mainRight + after.mainRight, frequency: 660)
            XCTAssertGreaterThan(peak(after.main[Int(0.05 * 44_100)...]), 0.2, "it plays again after \(frames) frames")
        }
    }

    func testARecordStartedAtSpeedWithTheKeyHeldFadesIn() {
        // Started by the booth on a beat, at full speed at once, read by grains (key lock, tempo moved):
        // from silence, never a jump to the level of the wave.
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0; $0.keylock = true; $0.tempo = 1.1 }
        mixer.seek(0, to: 13_255.0 / 44_100)
        mixer.setPlaying(0, true, atSpeed: true)
        let first = run(mixer, seconds: 0.1, block: 300).main
        XCTAssertLessThan(abs(first[0]), 0.01, "starts from silence")
        XCTAssertLessThan(peak(first[0..<20]), 0.06, "rises over a few milliseconds")
        XCTAssertGreaterThan(peak(first[Int(0.05 * 44_100)...]), 0.2, "then plays")
        // Stopped at once and started again at speed: the same.
        mixer.setPlaying(0, false)
        _ = run(mixer, seconds: 0.2, block: 300)
        mixer.setPlaying(0, true, atSpeed: true)
        let again = run(mixer, seconds: 0.1, block: 300).main
        XCTAssertLessThan(peak(again[0..<20]), 0.06)
    }

    func testANewRecordStartsFromSilence() {
        // A record just put on and started at once mid-wave, on a deck that never played: no click. (What
        // comes out first is what the room's limiter keeps in hand: silence, then the record fading in.)
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0 }
        mixer.seek(0, to: 13_255.0 / 44_100)
        mixer.setPlaying(0, true, atSpeed: true)
        let first = run(mixer, seconds: 0.1).main
        assertSmooth(first)
        XCTAssertGreaterThan(peak(first[Int(0.05 * 44_100)...]), 0.2, "it plays")
        // Stopped, then another record put on and started the same way: the same.
        mixer.setPlaying(0, false)
        let stopped = run(mixer, seconds: 0.2).main
        mixer.load(0, tone(440, seconds: 6))
        mixer.update(0) { $0.startTime = 0; $0.stopTime = 0 }
        mixer.seek(0, to: 13_255.0 / 44_100)
        mixer.setPlaying(0, true, atSpeed: true)
        assertSmooth(stopped + run(mixer, seconds: 0.1).main)
    }

    func testALoopGoesRoundAndTheEndIsTold() {
        let mixer = engine(a: ramp())
        mixer.update(0) { $0.loop = 0.2...0.3 }
        mixer.seek(0, to: 0.2)
        mixer.setPlaying(0, true)
        _ = run(mixer, seconds: 0.45)
        XCTAssertEqual(mixer.status(0).position, 0.25, accuracy: 0.01)
        mixer.update(0) { $0.loop = nil }
        _ = run(mixer, seconds: 1)
        let status = mixer.status(0)
        XCTAssertTrue(status.ended)
        XCTAssertFalse(status.playing)
        XCTAssertEqual(status.position, 1, accuracy: 0.001)
        // Started again from a place, the end is forgotten.
        mixer.seek(0, to: 0.5)
        XCTAssertFalse(mixer.status(0).ended)
    }

    func testThePitchIsKeptWhenAsked() {
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.tempo = 1.1; $0.keylock = true }
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 3)
        XCTAssertEqual(pitch(heard.main[20_000...], rate: 44_100), 440, accuracy: 3)
        XCTAssertEqual(mixer.status(0).position, 3.3, accuracy: 0.08, "the track still goes by faster")
        // The grains add back to the level of the tone, without holes.
        let level = peak(heard.main[20_000...])
        XCTAssertEqual(level, 0.5, accuracy: 0.12)
        var quietest: Float = 1
        for start in stride(from: 20_000, to: heard.main.count - 500, by: 500) { quietest = min(quietest, peak(heard.main[start..<start + 500])) }
        XCTAssertGreaterThan(quietest, 0.3)
    }

    func testTheKeyShiftMovesThePitchWithoutMovingTheTempo() {
        let mixer = engine(a: tone(440, seconds: 6))
        mixer.update(0) { $0.keyShift = 2; $0.keylock = false }
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 3)
        XCTAssertEqual(pitch(heard.main[20_000...], rate: 44_100), 440 * pow(2, 2.0 / 12), accuracy: 4)
        XCTAssertEqual(mixer.status(0).position, 3, accuracy: 0.05)

        let semitone = engine(a: tone(440, seconds: 6))
        semitone.update(0) { $0.keyShift = 1; $0.keylock = true; $0.tempo = 1.1 }
        semitone.setPlaying(0, true)
        let bent = run(semitone, seconds: 3)
        XCTAssertEqual(pitch(bent.main[20_000...], rate: 44_100), 440 * pow(2, 1.0 / 12), accuracy: 3)
        XCTAssertEqual(semitone.status(0).position, 3.3, accuracy: 0.1)
    }

    // MARK: Slip, section 4

    func testASlipLoopComesBackWhereTheTrackWouldHaveGone() {
        let mixer = engine(a: ramp(frames: 441_000))
        mixer.update(0) { $0.slip = true; $0.loop = 2.0...2.5 }
        mixer.seek(0, to: 2.0)
        mixer.setPlaying(0, true)
        _ = run(mixer, seconds: 1)
        XCTAssertTrue((1.99...2.51).contains(mixer.status(0).position), "the loop is what is heard")
        mixer.update(0) { $0.loop = nil }
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, 3.1, accuracy: 0.03)
    }

    func testASlipScratchComesBackWhereTheTrackWouldHaveGone() {
        let mixer = engine(a: ramp(frames: 441_000))
        mixer.update(0) { $0.slip = true }
        mixer.seek(0, to: 1.0)
        mixer.setPlaying(0, true)
        mixer.scratch(0, touching: true, speed: 0)
        _ = run(mixer, seconds: 0.5)
        XCTAssertEqual(mixer.status(0).position, 1.0, accuracy: 0.02)
        mixer.scratch(0, touching: false)
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, 1.6, accuracy: 0.03)
    }

    func testASlipReverseIsACensorAndComesBackForward() {
        let mixer = engine(a: ramp(frames: 441_000))
        mixer.update(0) { $0.slip = true; $0.reverse = true }
        mixer.seek(0, to: 2.0)
        mixer.setPlaying(0, true)
        _ = run(mixer, seconds: 1)
        XCTAssertEqual(mixer.status(0).position, 1.0, accuracy: 0.03)
        mixer.update(0) { $0.reverse = false }
        _ = run(mixer, seconds: 0.1)
        XCTAssertEqual(mixer.status(0).position, 3.1, accuracy: 0.03)
    }

    func testTheBalancingGainComesBeforeTheMeter() {
        let mixer = engine(a: tone(440))
        mixer.update(0) { $0.balance = 0.5 }
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 1)
        XCTAssertEqual(peak(heard.main[4_000...]), 0.25, accuracy: 0.02)
        // The lamp of the deck shows what the balancing and the gain knob made of the track.
        XCTAssertEqual(mixer.status(0).peak, 0.25, accuracy: 0.05)
    }

    func testTheCrossfaderKeepsThePowerOrCuts() {
        let mixer = engine(a: tone(440), b: tone(660))
        mixer.setPlaying(0, true)
        mixer.update { $0.crossfader = 0.5 }
        XCTAssertEqual(peak(run(mixer, seconds: 0.5).main[8000...]), 0.5 * Float(cos(Double.pi / 4)), accuracy: 0.01)
        mixer.update { $0.crossfader = 1 }
        XCTAssertLessThan(peak(run(mixer, seconds: 0.5).main[8000...]), 0.001, "all the way to B: A is gone")
        // Sharp: full almost at once, for cutting.
        mixer.update { $0.crossfader = 0.5; $0.sharp = true }
        XCTAssertEqual(peak(run(mixer, seconds: 0.5).main[8000...]), 0.5, accuracy: 0.01)
        mixer.update { $0.crossfader = 0.98 }
        XCTAssertEqual(peak(run(mixer, seconds: 0.5).main[8000...]), 0.5 * 0.24, accuracy: 0.02)
    }

    func testABandTurnedDownIsGoneAndFlatIsFlat() {
        for (frequency, band) in [(60.0, 0), (1000.0, 1), (9000.0, 2)] {
            let mixer = engine(a: tone(frequency))
            mixer.setPlaying(0, true)
            XCTAssertEqual(peak(run(mixer, seconds: 0.6).main[12_000...]), 0.5, accuracy: 0.06, "\(frequency) Hz through a flat equalizer")
            mixer.update(0) { if band == 0 { $0.low = 0 } else if band == 1 { $0.mid = 0 } else { $0.high = 0 } }
            XCTAssertLessThan(peak(run(mixer, seconds: 0.6).main[12_000...]), 0.02, "\(frequency) Hz with its band turned down")
        }
    }

    func testTheFilterKnobTakesHighsOrLows() {
        let high = engine(a: tone(8000))
        high.setPlaying(0, true)
        high.update(0) { $0.filter = -0.7 }
        XCTAssertLessThan(peak(run(high, seconds: 0.6).main[12_000...]), 0.01)
        high.update(0) { $0.filter = 0.6 }
        XCTAssertGreaterThan(peak(run(high, seconds: 0.6).main[12_000...]), 0.4)
        let low = engine(a: tone(80))
        low.setPlaying(0, true)
        low.update(0) { $0.filter = 0.7 }
        XCTAssertLessThan(peak(run(low, seconds: 0.6).main[12_000...]), 0.01)
        low.update(0) { $0.filter = 0 }
        XCTAssertEqual(peak(run(low, seconds: 0.6).main[12_000...]), 0.5, accuracy: 0.05)
    }

    func testADeckKeptOutOfTheRoomStaysInTheHeadphones() {
        let mixer = engine(a: tone(440), b: tone(660))
        mixer.setPlaying(0, true); mixer.setPlaying(1, true)
        // Its fader wide open: only the switch keeps it out.
        mixer.update(1) { $0.fader = 1; $0.cue = true; $0.room = false }
        mixer.update { $0.crossfader = 0.5; $0.sharp = true }
        var heard = run(mixer, seconds: 0.5)
        XCTAssertEqual(pitch(heard.main[8000...], rate: 44_100), 440, accuracy: 1, "the room hears A only")
        XCTAssertEqual(pitch(heard.cue[8000...], rate: 44_100), 660, accuracy: 1, "the headphones hear B")
        // Not a trace of it in the room: with A shut as well, the room is silent and the headphones are not.
        mixer.update(0) { $0.fader = 0 }
        heard = run(mixer, seconds: 0.5)
        XCTAssertEqual(peak(heard.main[8000...]), 0, accuracy: 0.001, "nothing of B leaks into the room")
        XCTAssertEqual(peak(heard.cue[8000...]), 0.5, accuracy: 0.01)
        // Let in again, both are in the room; and out of the headphones, B is in the room alone.
        mixer.update(1) { $0.room = true; $0.cue = false }
        heard = run(mixer, seconds: 0.5)
        XCTAssertEqual(pitch(heard.main[8000...], rate: 44_100), 660, accuracy: 1)
        XCTAssertEqual(peak(heard.cue[8000...]), 0, accuracy: 0.001)
    }

    func testTheHeadphonesHearWhatTheRoomDoesNot() {
        let mixer = engine(a: tone(440), b: tone(660))
        mixer.setPlaying(0, true); mixer.setPlaying(1, true)
        mixer.update(1) { $0.fader = 0; $0.cue = true }
        mixer.update { $0.crossfader = 0.5; $0.sharp = true }
        var heard = run(mixer, seconds: 0.5)
        XCTAssertEqual(pitch(heard.main[8000...], rate: 44_100), 440, accuracy: 1, "the room hears A only")
        XCTAssertEqual(pitch(heard.cue[8000...], rate: 44_100), 660, accuracy: 1, "the headphones hear B, fader down")
        XCTAssertEqual(peak(heard.cue[8000...]), 0.5, accuracy: 0.01)
        // The blend all the way to the room: the headphones hear what the room hears.
        mixer.update { $0.cueMix = 1 }
        heard = run(mixer, seconds: 0.5)
        XCTAssertEqual(pitch(heard.cue[8000...], rate: 44_100), 440, accuracy: 1)
        mixer.update { $0.cueVolume = 0 }
        XCTAssertEqual(peak(run(mixer, seconds: 0.2).cue[4000...]), 0)
    }

    func testTheWayOutNeverClips() {
        let mixer = engine(a: tone(440, level: 0.95), b: tone(440, level: 0.95))
        mixer.setPlaying(0, true); mixer.setPlaying(1, true)
        mixer.update { $0.crossfader = 0.5; $0.sharp = true; $0.master = 2 }
        let heard = run(mixer, seconds: 0.5)
        XCTAssertLessThanOrEqual(peak(heard.main[...]), 0.971)
        XCTAssertGreaterThan(peak(heard.main[8000...]), 0.9)
        XCTAssertTrue(mixer.meters.limiting)
        XCTAssertGreaterThan(mixer.meters.left, 0.9)
    }

    func testTheMusicGivesWayToTheVoice() {
        let mixer = engine(a: tone(440))
        mixer.setPlaying(0, true)
        mixer.microphoneRate = 44_100
        mixer.update { $0.micOn = true; $0.talkover = 1; $0.micGain = 0; $0.talkRelease = 0.2 }
        // A voice the room does not hear (its gain is down) would not duck anything: it has to be heard.
        XCTAssertEqual(peak(run(mixer, seconds: 0.4).main[8000...]), 0.5, accuracy: 0.02)
        mixer.update { $0.micGain = 1 }
        let voice = (0..<4410).map { Float(sin(2 * Double.pi * 300 * Double($0) / 44_100)) * 0.5 }
        var quiet: Float = 1
        for _ in 0..<8 {
            voice.withUnsafeBufferPointer { mixer.microphone.write(left: $0.baseAddress!, right: $0.baseAddress!, count: 4410) }
            let heard = run(mixer, seconds: 0.1)
            quiet = min(quiet, peak(heard.main[...]))
        }
        // The music at 0.5 is brought down to 0.075; the voice at 0.5 is on top of it.
        XCTAssertLessThan(quiet, 0.62)
        XCTAssertGreaterThan(mixer.meters.mic, 0.3)
        // Silence at the microphone: the music comes back.
        XCTAssertEqual(peak(run(mixer, seconds: 1.5).main[50_000...]), 0.5, accuracy: 0.03)
    }

    func testWhatTheRoomHeardIsKeptForTheScenes() {
        let mixer = engine(a: tone(440))
        mixer.setPlaying(0, true)
        let heard = run(mixer, seconds: 0.5)
        let kept = mixer.heard(2048)
        XCTAssertEqual(kept.left, Array(heard.main.suffix(2048)))
        XCTAssertEqual(kept.right.count, 2048)
    }

    func testARingHandsSoundOverAndDropsWhatIsLate() {
        let ring = SoundRing(capacity: 8)
        let numbers: [Float] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
        numbers.withUnsafeBufferPointer { ring.write(left: $0.baseAddress!, right: $0.baseAddress!, count: 10) }
        XCTAssertEqual(ring.count, 7, "one slot is kept empty; what does not fit is dropped")
        var left = [Float](repeating: -1, count: 4), right = left
        XCTAssertEqual(ring.read(left: &left, right: &right, count: 4), 4)
        XCTAssertEqual(left, [1, 2, 3, 4])
        ring.trim(to: 1)
        XCTAssertEqual(ring.read(left: &left, right: &right, count: 4), 1)
        XCTAssertEqual(left, [7, 0, 0, 0], "silence where nothing was written yet")
    }

    // MARK: Kept in step

    /// A track of clicks, one every beat.
    private func clicks(bpm: Double, seconds: Double = 30, rate: Double = 44_100) -> TrackSamples {
        let count = Int(seconds * rate), period = 60 / bpm * rate
        let samples = TrackSamples(rate: rate, capacity: count)
        let wave = (0..<count).map { index -> Float in
            let into = Double(index).truncatingRemainder(dividingBy: period)
            return into < 200 ? Float(sin(into * 0.3)) * 0.8 : 0
        }
        wave.withUnsafeBufferPointer { samples.append(left: $0.baseAddress!, right: $0.baseAddress!, count: count) }
        samples.finish()
        return samples
    }

    /// Two decks in step, the second pushed 40 ms late once they play, and led back by the follower. What is left of
    /// the gap is measured on the sound: only the follower is let into the room, and each of its clicks is set against
    /// the place the leader, read plainly at its own speed, had reached when it sounded.
    private func gapAfterFollowing(keylock: Bool, tempo: Double) -> (gap: Double, most: Double) {
        let engine = MixEngine(sampleRate: 44_100)
        let leaderGrid = BeatGrid(bpm: 120, first: 0), followerGrid = BeatGrid(bpm: 120 / tempo, first: 0)
        engine.load(0, clicks(bpm: 120)); engine.load(1, clicks(bpm: 120 / tempo))
        // The leader turns but is not let through: only the follower is in what is rendered.
        engine.update(0) { $0.startTime = 0; $0.stopTime = 0; $0.fader = 0 }
        engine.update(1) { $0.tempo = tempo; $0.keylock = keylock; $0.startTime = 0; $0.stopTime = 0 }
        engine.update { $0.crossfader = 1 }
        engine.seek(0, to: 2); engine.seek(1, to: 2 * tempo)
        engine.setPlaying(0, true, atSpeed: true); engine.setPlaying(1, true, atSpeed: true)
        _ = run(engine, seconds: 1)
        engine.seek(1, to: engine.status(1).position - 0.040 * tempo)
        var follow = BeatFollower(), now = 0.0, most = 0.0
        var heard = [Float](), leaderAt = [Double]()
        for _ in 0..<240 {
            let states = engine.statuses()
            var decks = [BeatFollower.Deck(), BeatFollower.Deck()]
            for deck in 0..<2 {
                decks[deck].position = states[deck].heard; decks[deck].speed = states[deck].speed
                decks[deck].playing = states[deck].playing
                decks[deck].handled = states[deck].handled; decks[deck].jumps = states[deck].jumps
            }
            decks[0].grid = leaderGrid; decks[1].grid = followerGrid; decks[1].tempo = tempo
            let trim = follow.step(now: now, follower: decks[1], leader: decks[0])
            most = max(most, abs(trim))
            engine.setTrim(1, trim)
            let start = states[0].position * 44_100
            let block = run(engine, seconds: 0.05, block: 441).main
            for index in block.indices { leaderAt.append(start + Double(index)) }
            heard += block
            now += 0.05
        }
        // The last three seconds: around each beat of the leader, where the loudest of the follower fell.
        let period = 22_050.0
        var worst = 0.0, beats = 0
        var index = heard.count - 3 * 44_100
        while index < heard.count - Int(period) {
            let beat = (leaderAt[index] / period).rounded(.up) * period
            let at = index + Int(beat - leaderAt[index])
            guard at + Int(period / 2) < heard.count else { break }
            var level: Float = 0
            for near in (at - Int(period / 2))..<(at + Int(period / 2)) where abs(heard[near]) > level { level = abs(heard[near]) }
            XCTAssertGreaterThan(level, 0.3, "no click of the follower around this beat")
            guard level > 0.3 else { return (1, most) }
            // Where that click begins, not which of its waves is the tallest.
            var onset = at - Int(period / 2)
            while abs(heard[onset]) < level * 0.25 { onset += 1 }
            worst = max(worst, abs(Double(onset - at)) / 44_100)
            beats += 1
            index = at + Int(period / 2)
        }
        XCTAssertGreaterThanOrEqual(beats, 4)
        return (worst, most)
    }

    func testFollowerBringsTheEngineBackInStep() {
        let plain = gapAfterFollowing(keylock: false, tempo: 1)
        XCTAssertLessThan(plain.gap, 0.008)
        XCTAssertGreaterThan(plain.most, 0.005)
    }

    func testFollowerBringsTheEngineBackInStepWithThePitchHeld() {
        XCTAssertLessThan(gapAfterFollowing(keylock: true, tempo: 1.04).gap, 0.008)
        XCTAssertLessThan(gapAfterFollowing(keylock: true, tempo: 0.95).gap, 0.008)
        XCTAssertLessThan(gapAfterFollowing(keylock: true, tempo: 0.72).gap, 0.008)
        XCTAssertLessThan(gapAfterFollowing(keylock: true, tempo: 1.3).gap, 0.008)
        XCTAssertLessThan(gapAfterFollowing(keylock: true, tempo: 1).gap, 0.008)
    }

    func testThreeMinutesWithAPushOfFortyMillisecondsEveryThirtySeconds() {
        // The follower beats a tenth of a beat per minute faster, and its grid says so: left alone the two drift apart
        // by 150 ms in three minutes. What is asserted is read from the true grids, so it is the gap of the clicks.
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, clicks(bpm: 120, seconds: 190)); engine.load(1, clicks(bpm: 120.1, seconds: 190))
        for deck in 0..<2 { engine.update(deck) { $0.startTime = 0; $0.stopTime = 0 } }
        engine.seek(0, to: 2); engine.seek(1, to: 2)
        engine.setPlaying(0, true, atSpeed: true); engine.setPlaying(1, true, atSpeed: true)
        var follow = BeatFollower(), now = 0.0, worst = 0.0, checked = 0
        let grids = [BeatGrid(bpm: 120, first: 0), BeatGrid(bpm: 120.1, first: 0)]
        for look in 0..<(180 * 20) {
            let states = engine.statuses()
            var decks = [BeatFollower.Deck(), BeatFollower.Deck()]
            for deck in 0..<2 {
                decks[deck].position = states[deck].heard; decks[deck].speed = states[deck].speed; decks[deck].playing = states[deck].playing
                decks[deck].handled = states[deck].handled; decks[deck].jumps = states[deck].jumps; decks[deck].grid = grids[deck]
            }
            engine.setTrim(1, follow.step(now: now, follower: decks[1], leader: decks[0]))
            // Ten seconds after each push, what is left of it.
            if look % 600 == 200, look > 600 { worst = max(worst, abs(follow.gap ?? 1)); checked += 1; XCTAssertEqual(follow.state, .inStep) }
            if look % 600 == 0, look > 0 { engine.seek(1, to: engine.status(1).position - 0.040) }
            _ = run(engine, seconds: 0.05, block: 2205)
            now += 0.05
        }
        XCTAssertEqual(checked, 5)
        // Nothing is done under 8 ms, so that is where a steady drift is caught: one look later at most.
        XCTAssertLessThan(worst, 0.009)
    }

    func testAHandOnTheRecordDropsTheCorrectionOnTheSpot() {
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, tone(440))
        engine.update(0) { $0.startTime = 0 }
        engine.setPlaying(0, true, atSpeed: true)
        engine.setTrim(0, 0.01)
        engine.nudge(0, by: 0.06)
        _ = run(engine, seconds: 0.01)
        XCTAssertEqual(engine.status(0).speed, 1.06, accuracy: 1e-6)
    }

    func testAGestureThatCameAndWentBetweenTwoLooksIsStillKnownOf() {
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, tone(440))
        let before = engine.status(0).jumps
        engine.nudge(0, by: 0.06); engine.nudge(0, by: 0)
        XCTAssertFalse(engine.status(0).handled)
        XCTAssertGreaterThan(engine.status(0).jumps, before)
    }

    func testTrimNeverTurnsThePitchLockOnOrOffByItself() {
        // At its own speed with the pitch held, the record is simply read: a correction that comes and goes around
        // zero must not start the grains, whose start and stop would be heard.
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, tone(440, seconds: 6))
        engine.update(0) { $0.keylock = true; $0.startTime = 0; $0.stopTime = 0 }
        engine.setPlaying(0, true, atSpeed: true)
        var heard = [Float]()
        for round in 0..<40 {
            engine.setTrim(0, round % 2 == 0 ? 0.006 : -0.006)
            heard += run(engine, seconds: 0.05, block: 441).main
        }
        // A sine read plainly never moves by more than its steepest slope from one sample to the next.
        var steepest: Float = 0
        for index in 1..<heard.count { steepest = max(steepest, abs(heard[index] - heard[index - 1])) }
        let slope = Float(2 * Double.pi * 440 / 44_100) * (heard.map(abs).max() ?? 0)
        XCTAssertLessThan(steepest, slope * 1.1)
    }

    func testTrimIsBoundedCountsAtAStartAtSpeedAndGoesWithTheTrack() {
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, tone(440))
        engine.update(0) { $0.startTime = 0.5 }
        engine.setTrim(0, 0.2)
        engine.setPlaying(0, true, atSpeed: true)
        XCTAssertEqual(engine.status(0).speed, 1.015, accuracy: 1e-9)
        let before = engine.status(0).jumps
        engine.seek(0, to: 1)
        XCTAssertEqual(engine.status(0).jumps, before + 1)
        engine.load(0, tone(440))
        engine.setPlaying(0, true, atSpeed: true)
        XCTAssertEqual(engine.status(0).speed, 1, accuracy: 1e-9)
    }

    func testAHandOnTheRecordIsTold() {
        let engine = MixEngine(sampleRate: 44_100)
        engine.load(0, tone(440))
        XCTAssertFalse(engine.status(0).handled)
        engine.nudge(0, by: 0.05)
        XCTAssertTrue(engine.statuses()[0].handled)
        engine.nudge(0, by: 0)
        engine.scratch(0, touching: true, speed: 1)
        XCTAssertTrue(engine.status(0).handled)
    }
}
