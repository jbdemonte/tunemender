import XCTest
import Foundation
@testable import TuneMenderCore

final class LoudnessStoreTests: XCTestCase {
    private func track(_ url: URL, cue: CueTrack? = nil, length: Int = 300_000) -> Track {
        Track(cue: cue, url: url, kind: .mp3, title: "", artist: "", album: "", albumArtist: "",
              trackNumber: "", year: "", sampleRate: 44_100, lengthMilliseconds: length,
              bitrate: 0, fileSize: 0, flacHasID3v2: false, pictures: [], discNumber: "", playOnly: false)
    }

    // MARK: The store

    func testCorrectionsGoRoundTheFile() throws {
        let scratch = Scratch()
        let file = LoudnessStore.file(in: scratch.url)
        XCTAssertEqual(file.lastPathComponent, "loudness.json")
        let store = LoudnessStore(file: file)
        store.set(-3.25, for: "/Music/one.mp3|1234|1700000000")
        store.set(2.5, for: "/Music/two.flac|5678|1700000001")
        store.flush()

        let again = LoudnessStore(file: file)
        XCTAssertEqual(again.decibels(for: "/Music/one.mp3|1234|1700000000") ?? 0, -3.25, accuracy: 1e-12)
        XCTAssertEqual(again.decibels(for: "/Music/two.flac|5678|1700000001") ?? 0, 2.5, accuracy: 1e-12)
        XCTAssertNil(again.decibels(for: "/Music/three.ogg|1|2"))
    }

    func testTheKeyChangesWhenTheFileChanges() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("one.mp3")
        try Data(repeating: 1, count: 10).write(to: file)
        let first = TrackFileKey.key(for: track(file))
        try Data(repeating: 2, count: 20).write(to: file)
        let second = TrackFileKey.key(for: track(file))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasPrefix(file.path + "|10|"))
        XCTAssertTrue(second.hasPrefix(file.path + "|20|"))
    }

    func testAPassageOfAFileHasItsOwnKey() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("album.flac")
        try Data(repeating: 1, count: 10).write(to: file)
        let first = TrackFileKey.key(for: track(file, cue: CueTrack(index: 1, start: 0, end: 1_000)))
        let second = TrackFileKey.key(for: track(file, cue: CueTrack(index: 2, start: 1_000, end: 2_000)))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasPrefix("1:" + file.path + "|"))
        XCTAssertTrue(second.hasPrefix("2:" + file.path + "|"))
    }

    func testTheOldestCorrectionsLeaveAtTheLimit() {
        let scratch = Scratch()
        let file = LoudnessStore.file(in: scratch.url)
        let store = LoudnessStore(file: file)
        for index in 0...LoudnessStore.limit {
            store.set(Double(index % 13) - 6, for: "key-\(index)")
        }
        XCTAssertEqual(store.count, LoudnessStore.limit)
        XCTAssertNil(store.decibels(for: "key-0"))
        XCTAssertNotNil(store.decibels(for: "key-1"))
        XCTAssertNotNil(store.decibels(for: "key-\(LoudnessStore.limit)"))
    }

    func testADamagedEntryDoesNotLoseTheOthers() throws {
        let scratch = Scratch()
        let file = LoudnessStore.file(in: scratch.url)
        try Data(#"{"good":-3.5,"bad":"not a number","other":4}"#.utf8).write(to: file)
        let store = LoudnessStore(file: file)
        XCTAssertEqual(store.decibels(for: "good") ?? 0, -3.5, accuracy: 1e-12)
        XCTAssertEqual(store.decibels(for: "other") ?? 0, 4, accuracy: 1e-12)
        XCTAssertNil(store.decibels(for: "bad"))

        try Data("not json at all".utf8).write(to: file)
        let broken = LoudnessStore(file: file)
        XCTAssertEqual(broken.count, 0)
        broken.set(-1, for: "after")
        broken.flush()
        XCTAssertEqual(LoudnessStore(file: file).decibels(for: "after") ?? 0, -1, accuracy: 1e-12)
    }

    // MARK: The measured correction

    func testABalancingCorrectionStaysUnderFullScale() {
        // Sparse peaks in a quiet sound: the level asks for +12 dB, but a peak at full scale
        // leaves no room for any boost.
        let rate = 1_000.0
        var tone = [Float](repeating: 0, count: Int(rate * 2))
        for index in stride(from: 0, to: tone.count, by: 500) { tone[index] = 1 }
        let result = try! XCTUnwrap(TrackGain.balancingAndPeak(mono: tone, sampleRate: rate))
        XCTAssertEqual(result.peak, 1, accuracy: 1e-6)
        XCTAssertEqual(result.decibels, 0, accuracy: 0.01)
        XCTAssertLessThanOrEqual(Float(pow(10, result.decibels / 20)) * result.peak, 1.0001)
    }

    func testAMeasuredTrackSoundsLikeATaggedOne() {
        // A track at -9 dBFS: the measure says -5 to reach -14, a tag would say -9 to reach -18.
        XCTAssertEqual(TrackGain.measuredFactor(decibels: -5), TrackGain.factor(decibels: -9), accuracy: 0.0001)
        // A quiet track is never turned up, as with a tag.
        XCTAssertEqual(TrackGain.measuredFactor(decibels: 12), 1)
    }

    // MARK: The meter

    private func loudness(amplitude: Float, frequency: Double, rate: Double, seconds: Double = 3) -> Double? {
        var meter = LoudnessMeter(sampleRate: rate)!
        let tone = (0..<Int(rate * seconds)).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / rate)) }
        tone.withUnsafeBufferPointer { samples in
            meter.add(left: samples.baseAddress!, right: samples.baseAddress!, count: samples.count)
        }
        return meter.loudness
    }

    func testAToneReadsAsTheRuleSays() throws {
        // The reference of the rule: 1 kHz at -20 dBFS on both sides reads -20 LUFS, at any rate.
        for rate in [44_100.0, 48_000.0, 96_000.0] {
            let level = try XCTUnwrap(loudness(amplitude: 0.1, frequency: 1_000, rate: rate))
            XCTAssertEqual(level, -20, accuracy: 0.15, "\(rate)")
        }
        // The deep bass counts for less, as the ear hears it.
        let bass = try XCTUnwrap(loudness(amplitude: 0.1, frequency: 40, rate: 44_100))
        XCTAssertLessThan(bass, -24)
    }

    func testSilenceHasNoLoudness() {
        XCTAssertNil(loudness(amplitude: 0, frequency: 1_000, rate: 44_100))
        XCTAssertNil(loudness(amplitude: 0.1, frequency: 1_000, rate: 44_100, seconds: 0.2))
    }

    func testAQuietEndingDoesNotCount() throws {
        var meter = LoudnessMeter(sampleRate: 44_100)!
        let loud = (0..<44_100 * 3).map { 0.1 * Float(sin(2 * Double.pi * 1_000 * Double($0) / 44_100)) }
        let quiet = loud.map { $0 * 0.01 }
        for part in [loud, quiet] {
            part.withUnsafeBufferPointer { meter.add(left: $0.baseAddress!, right: $0.baseAddress!, count: $0.count) }
        }
        XCTAssertEqual(try XCTUnwrap(meter.loudness), -20, accuracy: 0.3)
        XCTAssertEqual(try XCTUnwrap(meter.balancing), 6, accuracy: 0.3)
    }
}
