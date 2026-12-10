import XCTest
@testable import TuneMenderCore

final class PipedSourceTests: XCTestCase {
    private let scratch = Scratch()

    private var vorbis: URL {
        Bundle.module.url(forResource: "Fixtures/vorbis.ogg", withExtension: nil)!
    }

    // MARK: The probe, without ffmpeg

    func testParseReadsTheDurationAndTheFirstAudioRate() {
        let text = """
        Input #0, ogg, from 'music.ogg':
          Duration: 00:02:03.45, start: 0.000000, bitrate: 128 kb/s
          Stream #0:0: Audio: vorbis, 44100 Hz, stereo, fltp, 128 kb/s
        """
        let probe = PipedSource.parse(text)
        XCTAssertEqual(probe?.sampleRate ?? 0, 44_100, accuracy: 0.001)
        XCTAssertEqual(probe?.duration ?? 0, 123.45, accuracy: 0.001)
    }

    func testParseWithAnUnknownDurationKeepsZero() {
        let text = """
        Input #0, mp3, from 'live.mp3':
          Duration: N/A, start: 0.000000, bitrate: 128 kb/s
          Stream #0:0: Audio: mp3, 48000 Hz, stereo, fltp, 128 kb/s
        """
        let probe = PipedSource.parse(text)
        XCTAssertEqual(probe?.sampleRate ?? 0, 48_000, accuracy: 0.001)
        XCTAssertEqual(probe?.duration ?? -1, 0, accuracy: 0.001)
    }

    func testParseBringsAnOutOfRangeRateBackToFortyFourOne() {
        let text = """
        Input #0, dsf, from 'track.dsf':
          Duration: 00:01:00.00, start: 0.000000, bitrate: 5645 kb/s
          Stream #0:0: Audio: dsd_lsbf_planar, 2822400 Hz, stereo, flt, 5645 kb/s
        """
        XCTAssertEqual(PipedSource.parse(text)?.sampleRate ?? 0, 44_100, accuracy: 0.001)
    }

    func testParseTakesTheFirstAudioStreamAfterAVideo() {
        let text = """
        Input #0, matroska,webm, from 'clip.mkv':
          Duration: 00:00:10.00, start: 0.000000, bitrate: 1000 kb/s
          Stream #0:0: Video: h264 (High), yuv420p, 1920x1080, 25 fps
          Stream #0:1: Audio: aac (LC), 48000 Hz, stereo, fltp, 192 kb/s
          Stream #0:2: Audio: ac3, 44100 Hz, 5.1, fltp, 448 kb/s
        """
        XCTAssertEqual(PipedSource.parse(text)?.sampleRate ?? 0, 48_000, accuracy: 0.001)
    }

    func testParseWithoutAnAudioStreamIsNil() {
        let text = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'clip.mp4':
          Duration: 00:00:10.00, start: 0.000000, bitrate: 1000 kb/s
          Stream #0:0: Video: h264 (High), yuv420p, 1920x1080, 25 fps
        """
        XCTAssertNil(PipedSource.parse(text))
    }

    func testParseWithoutARateStillFindsTheAudio() {
        XCTAssertEqual(PipedSource.parse("  Stream #0:0: Audio: vorbis, stereo")?.sampleRate ?? 0,
                       44_100, accuracy: 0.001)
    }

    // MARK: With the real ffmpeg

    func testProbeAndReadTheWholeFixture() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let probe = try PipedSource.probe(vorbis, ffmpeg: converter.ffmpeg)
        XCTAssertGreaterThan(probe.sampleRate, 0)
        XCTAssertGreaterThan(probe.duration, 0)

        let source = try PipedSource(file: vorbis, ffmpeg: converter.ffmpeg, probe: probe)
        XCTAssertEqual(source.frames, Int64(probe.duration * probe.sampleRate))
        let (frames, loud) = try readAll(source)
        XCTAssertGreaterThan(frames, 0)
        XCTAssertLessThanOrEqual(abs(Double(frames) - Double(source.frames)), Double(source.frames) * 0.05)
        // The fixture is one second of silence: only its length is told.
        _ = loud
        source.close()
    }

    func testSeekToTheMiddleReadsAboutTheRest() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let probe = try PipedSource.probe(vorbis, ffmpeg: converter.ffmpeg)
        let source = try PipedSource(file: vorbis, ffmpeg: converter.ffmpeg, probe: probe)
        let half = source.frames / 2
        try source.seek(to: half)
        let (frames, _) = try readAll(source)
        let expected = Double(source.frames - half)
        XCTAssertEqual(Double(frames), expected, accuracy: max(expected * 0.1, 44_100))
        source.close()
    }

    func testMonoFillsBothSidesAlike() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let source = try PipedSource(file: vorbis, ffmpeg: converter.ffmpeg, mono: true)
        var left = [Float](repeating: 0, count: 2_048)
        var right = [Float](repeating: 0, count: 2_048)
        let read = try source.read(left.count, left: &left, right: &right)
        XCTAssertGreaterThan(read, 0)
        XCTAssertEqual(Array(left[0..<read]), Array(right[0..<read]))
        source.close()
    }

    func testTheSampleRateCanBeForced() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let probe = try PipedSource.probe(vorbis, ffmpeg: converter.ffmpeg)
        let source = try PipedSource(file: vorbis, ffmpeg: converter.ffmpeg, probe: probe, sampleRate: 8_000)
        XCTAssertEqual(source.sampleRate, 8_000)
        let expected = Double(source.frames)
        XCTAssertGreaterThan(expected, 0)
        let (frames, _) = try readAll(source)
        XCTAssertEqual(Double(frames), expected, accuracy: expected * 0.05)
        source.close()
    }

    func testCloseStopsReading() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let source = try PipedSource(file: vorbis, ffmpeg: converter.ffmpeg)
        var left = [Float](repeating: 0, count: 1_024)
        var right = [Float](repeating: 0, count: 1_024)
        _ = try source.read(1_024, left: &left, right: &right)
        source.close()
        source.close()
        let after = try source.read(1_024, left: &left, right: &right)
        XCTAssertEqual(after, 0)
    }

    func testAFileThatIsNotAudioThrows() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let text = scratch.url.appendingPathComponent("notes.txt")
        try Data("not audio".utf8).write(to: text)
        XCTAssertThrowsError(try PipedSource(file: text, ffmpeg: converter.ffmpeg))
    }

    /// Reads `source` to its end, and says whether any sample was not zero.
    private func readAll(_ source: PipedSource) throws -> (frames: Int, loud: Bool) {
        let chunk = 4_096
        var left = [Float](repeating: 0, count: chunk)
        var right = [Float](repeating: 0, count: chunk)
        var total = 0
        var loud = false
        while true {
            let read = try source.read(chunk, left: &left, right: &right)
            guard read > 0 else { break }
            total += read
            if !loud, left[0..<read].contains(where: { $0 != 0 }) { loud = true }
        }
        return (total, loud)
    }

    // MARK: The extensions and the queue

    func testPipedExtensionsSortAndPlaceholders() throws {
        let before = PlayQueue.decodesOgg
        defer { PlayQueue.decodesOgg = before }

        XCTAssertTrue(OpenedFiles.isPiped(URL(fileURLWithPath: "/music/a.WMA")))
        XCTAssertTrue(OpenedFiles.isPiped(URL(fileURLWithPath: "/music/a.opus")))
        XCTAssertFalse(OpenedFiles.isPiped(URL(fileURLWithPath: "/music/a.mp3")))

        PlayQueue.decodesOgg = false
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.wma")), .unplayed)
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.opus")), .unplayed)

        PlayQueue.decodesOgg = true
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.wma")), .track)
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.opus")), .track)
        // A cue sheet is not played yet; a playlist is read, never played.
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.cue")), .unplayed)
        XCTAssertEqual(OpenedFiles.sort(URL(fileURLWithPath: "/music/a.xspf")), .playlist)

        let wma = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.wma")))
        XCTAssertTrue(wma.playOnly)
        XCTAssertEqual(wma.kind, .other)
        let opus = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.opus")))
        XCTAssertFalse(opus.playOnly)
        XCTAssertEqual(opus.kind, .ogg)
    }

    func testCanPlayOfAPipedTrackFollowsTheDecoder() throws {
        let before = PlayQueue.decodesOgg
        defer { PlayQueue.decodesOgg = before }

        PlayQueue.decodesOgg = true
        let wma = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.wma")))
        PlayQueue.decodesOgg = false
        XCTAssertFalse(PlayQueue.canPlay(wma))
        PlayQueue.decodesOgg = true
        XCTAssertTrue(PlayQueue.canPlay(wma))

        let mp3 = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.mp3")))
        XCTAssertTrue(PlayQueue.canPlay(mp3))
        PlayQueue.decodesOgg = false
        XCTAssertTrue(PlayQueue.canPlay(mp3))
    }
}
