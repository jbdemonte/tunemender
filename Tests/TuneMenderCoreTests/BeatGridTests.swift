import XCTest
@testable import TuneMenderCore

final class BeatGridTests: XCTestCase {
    // MARK: Grid arithmetic

    func testBeatsAndTimes() {
        let grid = BeatGrid(bpm: 120, first: 0.1)
        XCTAssertEqual(grid.period, 0.5)
        XCTAssertEqual(grid.beat(at: 1.1), 2, accuracy: 1e-12)
        XCTAssertEqual(grid.beat(at: 0.35), 0.5, accuracy: 1e-12)
        XCTAssertEqual(grid.time(ofBeat: 3), 1.6, accuracy: 1e-12)
        XCTAssertEqual(grid.time(ofBeat: grid.beat(at: 42.42)), 42.42, accuracy: 1e-12)
    }

    func testNearestBeatIsNeverNegative() {
        let grid = BeatGrid(bpm: 120, first: 0.1)
        XCTAssertEqual(grid.nearest(to: 1.3), 1.1, accuracy: 1e-12)
        XCTAssertEqual(grid.nearest(to: 1.36), 1.6, accuracy: 1e-12)
        // The beat before the first one would be at -0.4 s.
        XCTAssertEqual(grid.nearest(to: 0), 0.1, accuracy: 1e-12)
        XCTAssertEqual(grid.nearest(to: -3), 0.1, accuracy: 1e-12)
    }

    func testPreviousBeat() {
        let grid = BeatGrid(bpm: 128, first: 0.137)
        XCTAssertEqual(grid.previous(before: grid.time(ofBeat: 3) + 0.2), grid.time(ofBeat: 3), accuracy: 1e-12)
        XCTAssertEqual(grid.previous(before: grid.time(ofBeat: 4) - 0.001), grid.time(ofBeat: 3), accuracy: 1e-12)
        // A time that is exactly on a beat keeps that beat, even far into the track.
        for index in [1.0, 7, 1234] {
            XCTAssertEqual(grid.previous(before: grid.time(ofBeat: index)), grid.time(ofBeat: index), accuracy: 1e-9)
        }
        XCTAssertEqual(grid.previous(before: 0.05), 0.137, accuracy: 1e-12)
    }

    func testFirstIsWrappedIntoOnePeriod() {
        XCTAssertEqual(BeatGrid(bpm: 120, first: 1.3).first, 0.3, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid(bpm: 120, first: -0.1).first, 0.4, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid(bpm: 120, first: 0.5).first, 0)
        // A hair below zero must not wrap to the period itself.
        let tiny = BeatGrid(bpm: 120, first: -1e-17)
        XCTAssertTrue(tiny.first >= 0 && tiny.first < tiny.period)
        XCTAssertEqual(BeatGrid(bpm: 0, first: 0.2).bpm, 120)
        XCTAssertEqual(BeatGrid(bpm: 120, first: .nan).first, 0)
    }

    func testDoubledHalvedShifted() {
        let grid = BeatGrid(bpm: 120, first: 0.4)
        let doubled = grid.doubled()
        XCTAssertEqual(doubled.bpm, 240)
        XCTAssertEqual(doubled.first, 0.15, accuracy: 1e-12)
        // Every beat of the original is still a beat at twice the tempo.
        let index = doubled.beat(at: grid.time(ofBeat: 5))
        XCTAssertEqual(index, index.rounded(), accuracy: 1e-9)

        let halved = grid.halved()
        XCTAssertEqual(halved.bpm, 60)
        XCTAssertEqual(halved.first, 0.4, accuracy: 1e-12)

        XCTAssertEqual(grid.shifted(by: 0.3).first, 0.2, accuracy: 1e-12)
        XCTAssertEqual(grid.shifted(by: -0.45).first, 0.45, accuracy: 1e-12)
        XCTAssertEqual(grid.shifted(by: -0.5).first, 0.4, accuracy: 1e-12)
        XCTAssertEqual(grid.shifted(by: 0.3).bpm, 120)
    }

    func testABeatJumpLandsOnTheGridAndStaysInTheTrack() {
        let grid = BeatGrid(bpm: 120, first: 0.1) // beats at 0.1, 0.6, 1.1, 1.6…
        XCTAssertEqual(grid.jump(from: 1.15, by: 1, within: 10), 1.6, accuracy: 1e-12)
        XCTAssertEqual(grid.jump(from: 1.15, by: -1, within: 10), 0.6, accuracy: 1e-12)
        // Four beats on would leave the track: the last beat of the track is where it stops.
        XCTAssertEqual(grid.jump(from: 1.4, by: 4, within: 2), 1.6, accuracy: 1e-12)
        // Before the first beat, the first beat.
        XCTAssertEqual(grid.jump(from: 1.2, by: -4, within: 10), 0.1, accuracy: 1e-12)
        XCTAssertEqual(grid.jump(from: 0, by: 0, within: 10), 0.1, accuracy: 1e-12)
        // Without a length, there is no end to run into.
        XCTAssertEqual(grid.jump(from: 1.15, by: 8, within: 0), 5.1, accuracy: 1e-12)
    }

    func testStoredGridIsRepaired() throws {
        let grid = BeatGrid(bpm: 126.5, first: 0.123)
        XCTAssertEqual(try JSONDecoder().decode(BeatGrid.self, from: JSONEncoder().encode(grid)), grid)
        let damaged = try JSONDecoder().decode(BeatGrid.self, from: Data(#"{"bpm": 0, "first": 7.3}"#.utf8))
        XCTAssertEqual(damaged.bpm, 120)
        XCTAssertEqual(damaged.first, 0.3, accuracy: 1e-9)
    }

    func testRateFoldsByOctaves() {
        XCTAssertEqual(BeatGrid.rate(from: 70, to: 140), 1, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid.rate(from: 128, to: 120), 0.9375, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid.rate(from: 100, to: 128), 1.28, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid.rate(from: 200, to: 95), 0.95, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid.rate(from: 140, to: 70), 1, accuracy: 1e-12)
        XCTAssertEqual(BeatGrid.rate(from: 0, to: 120), 1)
        XCTAssertEqual(BeatGrid.rate(from: 120, to: -1), 1)
    }

    // MARK: Detection

    func testClickTracks() {
        // 200 is read as 100, its half: both are right for a bare click, and “Twice the tempo” is one click away.
        for bpm in [60.0, 90, 120, 128, 174] {
            guard let grid = BeatGrid.detect(mono: Self.clicks(bpm: bpm, offset: 0.137, seconds: 60), sampleRate: 44_100) else {
                XCTFail("no beat found at \(bpm) BPM")
                continue
            }
            XCTAssertEqual(grid.bpm, bpm, accuracy: 0.15, "\(bpm) BPM")
            XCTAssertEqual(Self.phaseError(grid, truth: 0.137), 0, accuracy: 0.012, "\(bpm) BPM")
        }
    }

    func testKickWithQuieterOffBeatHat() throws {
        let signal = Self.kickAndHat(bpm: 124, offset: 0.21, seconds: 60, rate: 44_100)
        let grid = try XCTUnwrap(BeatGrid.detect(mono: signal, sampleRate: 44_100))
        XCTAssertEqual(grid.bpm, 124, accuracy: 0.3)
        XCTAssertEqual(Self.phaseError(grid, truth: 0.21), 0, accuracy: 0.02)
    }

    /// A bass note starting between two kicks lines up as many onsets as the kicks: the beat stays on the kick.
    func testOffBeatBassKeepsTheBeatOnTheKick() throws {
        let rate = 22_050.0, period = 60.0 / 128
        var signal = Self.kickAndHat(bpm: 128, offset: 0.1, seconds: 30, rate: rate)
        for index in signal.indices {
            let time = Double(index) / rate
            let level: Float = (time - 0.1).truncatingRemainder(dividingBy: period) >= period / 2 ? 0.35 : 0.07
            signal[index] += level * Float(sin(2 * .pi * 55 * time))
        }
        let grid = try XCTUnwrap(BeatGrid.detect(mono: signal, sampleRate: rate))
        XCTAssertEqual(grid.bpm, 128, accuracy: 0.15)
        XCTAssertEqual(Self.phaseError(grid, truth: 0.1), 0, accuracy: 0.02)
    }

    /// The booth hands over the track downmixed and thinned to about 11 kHz.
    func testThinnedTrack() throws {
        let grid = try XCTUnwrap(BeatGrid.detect(mono: Self.clicks(bpm: 120, offset: 0.137, seconds: 30, rate: 11_025), sampleRate: 11_025))
        XCTAssertEqual(grid.bpm, 120, accuracy: 0.15)
        XCTAssertEqual(Self.phaseError(grid, truth: 0.137), 0, accuracy: 0.012)
    }

    func testNoBeatInSilenceNoiseOrShortClips() {
        XCTAssertNil(BeatGrid.detect(mono: [Float](repeating: 0, count: 44_100 * 30), sampleRate: 44_100))
        var noise = Noise(seed: 3)
        XCTAssertNil(BeatGrid.detect(mono: (0..<44_100 * 30).map { _ in 0.5 * noise.next() }, sampleRate: 44_100))
        XCTAssertNil(BeatGrid.detect(mono: Self.clicks(bpm: 120, offset: 0.1, seconds: 5), sampleRate: 44_100))
        XCTAssertNil(BeatGrid.detect(mono: [], sampleRate: 44_100))
        XCTAssertNil(BeatGrid.detect(mono: Self.clicks(bpm: 120, offset: 0.1, seconds: 20), sampleRate: 0))
    }

    // MARK: Test signals

    /// Repeatable white noise between -1 and 1.
    private struct Noise {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> Float {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(state >> 40) / Float(1 << 23) - 1
        }
    }

    /// Adds `sound` to `signal` once per `period` from `offset`; only the sounds are written, so a minute of signal costs little.
    private static func place(_ sound: [Float], every period: Double, from offset: Double, rate: Double, into signal: inout [Float]) {
        var time = offset
        while time * rate < Double(signal.count) {
            let start = Int((time * rate).rounded())
            for index in sound.indices where start + index < signal.count { signal[start + index] += sound[index] }
            time += period
        }
    }

    /// A 30 ms burst of noise dying away, on every beat.
    private static func clicks(bpm: Double, offset: Double, seconds: Double, rate: Double = 44_100) -> [Float] {
        var noise = Noise(seed: 7)
        let burst = (0..<Int(0.03 * rate)).map { 0.7 * noise.next() * Float(exp(-Double($0) / rate / 0.005)) }
        var signal = [Float](repeating: 0, count: Int(seconds * rate))
        place(burst, every: 60 / bpm, from: offset, rate: rate, into: &signal)
        return signal
    }

    /// A kick sweeping down from 150 Hz on every beat, and a hat at a third of its level halfway between.
    private static func kickAndHat(bpm: Double, offset: Double, seconds: Double, rate: Double) -> [Float] {
        let length = Int(0.3 * rate)
        var phase = 0.0
        let kick = (0..<length).map { index -> Float in
            let time = Double(index) / rate
            phase += 2 * .pi * (50 + 100 * exp(-time / 0.03)) / rate
            let fade = min(1, Double(length - index) / (0.01 * rate))
            return Float(0.8 * sin(phase) * exp(-time / 0.08) * fade)
        }
        var noise = Noise(seed: 99)
        var last: Float = 0
        // The difference of two noise samples keeps mostly the highs, as a hat does.
        let hat = (0..<Int(0.05 * rate)).map { index -> Float in
            let value = noise.next()
            defer { last = value }
            return 0.3 * (value - last) / 2 * Float(exp(-Double(index) / rate / 0.012))
        }
        var signal = [Float](repeating: 0, count: Int(seconds * rate))
        let period = 60 / bpm
        place(kick, every: period, from: offset, rate: rate, into: &signal)
        place(hat, every: period, from: offset + period / 2, rate: rate, into: &signal)
        return signal
    }

    /// How far the grid's beats are from the true ones, between minus and plus half a period.
    private static func phaseError(_ grid: BeatGrid, truth: Double) -> Double {
        let difference = (grid.first - truth).truncatingRemainder(dividingBy: grid.period)
        return difference - grid.period * (difference / grid.period).rounded()
    }
}
