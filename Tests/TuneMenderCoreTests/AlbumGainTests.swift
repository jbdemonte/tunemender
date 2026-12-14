import XCTest
@testable import TuneMenderCore

final class AlbumGainTests: XCTestCase {
    func testHeadroomAndCommonAlbumTags() throws {
        let options = AlbumGain.Options(album: true, measure: true, boost: true)
        let tag = ["REPLAYGAIN_ALBUM_GAIN": "8 dB", "REPLAYGAIN_ALBUM_PEAK": "0.8"]
        let value = try XCTUnwrap(AlbumGain.tagged([tag, tag], options: options))
        XCTAssertGreaterThan(value, 0)
        XCTAssertLessThan(TrackGain.balanceFactor(decibels: value) * 0.8, 1)
        XCTAssertNil(AlbumGain.tagged([tag, [:]], options: options))
        var other = tag
        other["REPLAYGAIN_ALBUM_PEAK"] = "0.9"
        XCTAssertNil(AlbumGain.tagged([tag, other], options: options))
        XCTAssertEqual(AlbumGain.correction(30, peak: 0.01, boost: true), 12)
        XCTAssertEqual(AlbumGain.correction(30, peak: .nan, boost: true), 0)
        XCTAssertEqual(AlbumGain.correction(10, peak: 0.01, boost: false), 0)
        XCTAssertEqual(AlbumGain.correction(-3, peak: 1, boost: false), -3)
    }

    func testMeasureCacheIsForEveryMemberAndNeverPartial() async throws {
        let scratch = Scratch()
        let first = scratch.url.appendingPathComponent("first.wav")
        let second = scratch.add("cd.flac", to: scratch.folder("two"))
        var tone = OtherFormatsTests.silenceWAV(seconds: 1)
        for i in stride(from: 44, to: tone.count, by: 4) {
            let byte = UInt8(bitPattern: Int8(90 * sin(Double(i) * 0.02)))
            tone[i + 1] = byte
            tone[i + 3] = byte
        }
        try tone.write(to: first)
        let tracks = try [first, second].map { try XCTUnwrap(LibraryTrack(path: $0.path).asTrack) }
        let store = LoudnessStore(file: scratch.url.appendingPathComponent("gain.json"))
        let options = AlbumGain.Options(album: true, measure: true, boost: false)
        let key = try XCTUnwrap(AlbumGain.fingerprint(tracks, options: options))
        let result = await AlbumGain.factor(for: tracks, options: options, ffmpeg: nil, store: store)
        XCTAssertNotNil(result)
        XCTAssertNotNil(store.decibels(for: key))
        try FileManager.default.removeItem(at: second)
        XCTAssertNil(AlbumGain.fingerprint(tracks, options: options))
        let missing = await AlbumGain.factor(for: tracks, options: options, ffmpeg: nil, store: store)
        XCTAssertNil(missing)
        XCTAssertEqual(store.snapshot().count, 1)
        store.flush()
    }

    func testGenreSurvivesSession() throws {
        let track = try XCTUnwrap(LibraryTrack(path: "/song.mp3", genre: " Électro ").asTrack)
        let item = try JSONDecoder().decode(Session.Entry.self, from: JSONEncoder().encode(Session.Entry(track)))
        XCTAssertEqual(item.track.genreKey, "electro")
    }

    func testEnhancerBypassProtectionAndRateChange() {
        let dsp = EnhancerDSP(rate: 44100)
        let samples = (0..<4096).map { Float(sin(Double($0) * 0.13) * 0.9) }
        var a = samples, b = samples
        dsp.process(left: &a, right: &b, count: samples.count)
        XCTAssertEqual(a, samples)
        XCTAssertEqual(b, samples)
        var controls = Enhancement()
        controls.enabled = true
        controls.bass = 100
        controls.boost = 100
        dsp.set(controls)
        for rate in [44_100, 48_000, 96_000] {
            dsp.reset(rate: Double(rate))
            a[5] = .infinity
            b[6] = .nan
            dsp.process(left: &a, right: &b, count: samples.count)
            XCTAssertTrue((a + b).allSatisfy { $0.isFinite && abs($0) <= 1 })
            XCTAssertNotEqual(a, samples)
        }
    }
}
