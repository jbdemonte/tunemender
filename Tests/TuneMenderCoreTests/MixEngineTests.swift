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

    private struct Heard { var main: [Float]; var cue: [Float] }

    private func run(_ engine: MixEngine, seconds: Double, block: Int = 512) -> Heard {
        let total = Int(seconds * engine.sampleRate)
        var main = [Float](), cue = [Float]()
        var left = [Float](repeating: 0, count: block), right = left, cueLeft = left, cueRight = left
        var done = 0
        while done < total {
            let part = min(block, total - done)
            engine.render(count: part, mainLeft: &left, mainRight: &right, cueLeft: &cueLeft, cueRight: &cueRight)
            main += left.prefix(part); cue += cueLeft.prefix(part)
            done += part
        }
        return Heard(main: main, cue: cue)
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
}
