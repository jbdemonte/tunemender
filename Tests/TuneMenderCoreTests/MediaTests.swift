import AVFoundation
import XCTest
@testable import TuneMenderCore

final class MediaTests: XCTestCase {
    let scratch = Scratch()

    private func song(program: UInt8 = 10, delay: [UInt8] = [0x83,96]) -> Data {
        // 480 ticks per beat. Half a second of glockenspiel, then one second
        // at 60 bpm on the GM percussion channel, followed by the release.
        let header: [UInt8] = [0x4d,0x54,0x68,0x64,0,0,0,6,0,0,0,1,1,224,0x4d,0x54,0x72,0x6b]
        var events: [UInt8] = [0,0xff,3,4,0x54,0x75,0x6e,0x65,0,0xff,0x51,3,7,0xa1,0x20,0,0xc0,program,0,0x90,60,90]
        events += delay
        events += [0x80,60,0,0,0xff,0x51,3,0xf,0x42,0x40,0,0x99,38,95,0x83,96,0x89,38,0,0,0xff,47,0]
        return Data(header + [0,0,0,UInt8(events.count)] + events)
    }

    func testMIDITempoRIFFAndBounds() throws {
        let data = song()
        var container = Data("RIFF".utf8)
        container += Data([UInt8(12 + data.count + data.count % 2),0,0,0])
        container += Data("RMIDdata".utf8)
        container += Data([UInt8(data.count),0,0,0])
        container += data
        if data.count % 2 == 1 { container.append(0) }
        for smf in [data, container] {
            let item = try MIDISong(data: smf)
            XCTAssertEqual(item.duration, 3, accuracy: 0.001)
            XCTAssertEqual(item.title, "Tune")
            XCTAssertEqual(item.bytes, data)
            XCTAssertThrowsError(try MIDISong(data: Data(smf.dropLast(2))))
        }
        XCTAssertThrowsError(try MIDISong(data: song(delay: [0xff,0xff,0xff,0x7f])))
        XCTAssertThrowsError(try MIDISong(data: song(delay: [0xff,0xff,0xff,0xff,0])))
        XCTAssertThrowsError(try MIDISong(data: Data(repeating: 0, count: MIDISong.maxBytes + 1)))
    }

    func testCancelledMIDIJobLeavesNoRender() async throws {
        let directory = scratch.folder("cancelled")
        let cache = MIDICache(directory: directory)
        let url = scratch.url.appendingPathComponent("cancelled.mid")
        try song().write(to: url)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await cache.render(url)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled render succeeded")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testGMRenderingReuseEvictionAndSeek() async throws {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_DLSSynth,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &desc) != nil else { throw XCTSkip("macOS General MIDI unavailable") }
        let cache = MIDICache(directory: scratch.folder("synth"), limit: 620_000)
        let file = scratch.url.appendingPathComponent("song.mid")
        try song().write(to: file)
        let first = try await cache.render(file)
        let second = try await cache.render(file)
        XCTAssertEqual(first, second)
        let source = try AudioSource(url: first)
        XCTAssertEqual(source.frames, 132_300)
        XCTAssertEqual(source.channels, 2)
        var left = [Float](repeating: 0, count: 16_384), right = left
        for offset in [0, 22_050] {
            try source.seek(to: Int64(offset))
            XCTAssertEqual(try source.read(16_384, left: &left, right: &right), 16_384)
            XCTAssertGreaterThan(left.max() ?? 0, 0.0001)
        }
        source.close()
        try song(program: 24).write(to: file)
        let third = try await cache.render(file)
        XCTAssertNotEqual(first, third)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: file), song(program: 24))
    }

    func testOpenedMediaSessionAndMusicFolders() throws {
        let names = ["a.mid", "b.mp4", "c.mp3", "d.KAR", "e.rmi", "f.MIDI", "g.mkv", "h.avi", "i.wmv"]
        let files = names.map { scratch.url.appendingPathComponent($0) }
        for file in files { try Data().write(to: file) }
        let tracks = files.compactMap(OpenedFiles.placeholder)
        XCTAssertEqual(tracks.map(\.url), files)
        XCTAssertEqual(tracks.filter(\.isMIDI).count, 4)
        XCTAssertEqual(tracks.filter(\.isVideo).count, 4)
        XCTAssertTrue(tracks.filter { $0.isMIDI || $0.isVideo }.allSatisfy(\.playOnly))
        XCTAssertEqual(FolderWalk([scratch.url]).urls.count, 5)
        let session = Session(tracks: tracks, index: 1, position: 0, albumName: "", albumFolder: nil,
                              libraryAlbumID: nil, mixed: true, finder: Set(files))
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.tracks.map(\.url), files)
        XCTAssertEqual(restored.tracks.map(\.isVideo), tracks.map(\.isVideo))
        XCTAssertNil(restored.entries[2].isVideo)
    }

    func testProbeIDsAndArtwork() {
        let report = """
          Duration: 00:30:01.25, start: 0.000000
          Stream #0:0: Video: mjpeg, 128x128 (attached pic)
          Stream #0:1[0x1](eng): Audio: aac
          Stream #0:2[0x2](eng): Audio: aac (default)
              title : Commentary
          Stream #0:5: Audio: alac
          Stream #0:7: Subtitle: mov_text
        """
        let probe = MovieInfo.parse(report)
        XCTAssertNil(probe.picture)
        XCTAssertEqual(probe.duration, 1801.25)
        XCTAssertEqual(probe.audio.map(\.id), [1,2,5])
        XCTAssertEqual(probe.audio.map(\.language), ["eng","eng",nil])
        XCTAssertTrue(probe.audio[1].preferred)
        XCTAssertEqual(probe.audio[1].label(number: 2), "2 · Commentary · eng · aac")
        XCTAssertEqual(probe.subtitles.first?.id, 7)
        XCTAssertEqual(MovieInfo.parse(report + "\n  Stream #0:9: Video: vp9").picture?.id, 9)
    }

    func testCaptions() throws {
        for encoding in [String.Encoding.utf8, .utf16, .windowsCP1252] {
            let sample = "1\r\n00:00:01,750 --> 00:00:03,000\r\n<i>Déjà</i>\r\nvu"
            let data = try XCTUnwrap(sample.data(using: encoding))
            let captions = try MovieCaptions(data)
            XCTAssertNil(captions.text(at: 2, offset: 0.5))
            XCTAssertEqual(captions.text(at: 2.25, offset: 0.5), "Déjà\nvu")
            XCTAssertNil(captions.text(at: 3.5, offset: 0.5))
        }
        let vtt = Data("\u{FEFF}WEBVTT\n\n00:01.750 --> 00:03.200 align:left\nBlue &amp; gold".utf8)
        XCTAssertEqual(try MovieCaptions(vtt).text(at: 1.5, offset: -0.5), "Blue & gold")
        XCTAssertThrowsError(try MovieCaptions(Data("no timing".utf8)))
        XCTAssertThrowsError(try MovieCaptions(Data(count: MovieCaptions.maxBytes + 1)))
    }

    func testHalfHourClock() {
        for rate: Double in [24, 24_000.0 / 1001, 25, 30_000.0 / 1001, 30, 50, 60] {
            for index in stride(from: 0, through: Int(1800 * rate), by: 11) {
                let audio = Double(Int64(Double(index) / rate * 48_000)) / 48_000
                let time = MovieFrames.time(start: 0, frame: Int(audio * 30))
                XCTAssertLessThanOrEqual(abs(audio - time), 1 / 30.0 + 1e-8)
            }
        }
    }

    func testGeneratedMovies() async throws {
        guard let path = ProcessInfo.processInfo.environment["TUNEMENDER_MEDIA_FIXTURES"] else {
            throw XCTSkip("Run scripts/test-media.sh to generate the movie fixtures")
        }
        let directory = URL(fileURLWithPath: path)
        let binary = URL(fileURLWithPath: "vendor/ffmpeg/ffmpeg")
        func clip(_ name: String) -> URL { directory.appendingPathComponent(name) }
        XCTAssertNil(try MovieInfo.inspect(clip("music.webm"), ffmpeg: binary).picture)
        for name in ["test.mp4", "test.mkv", "test.avi", "test.webm", "test.wmv", "portrait.mp4"] {
            let file = clip(name)
            let info = try MovieInfo.inspect(file, ffmpeg: binary)
            let portrait = name == "portrait.mp4"
            XCTAssertEqual(info.audio.count, portrait ? 0 : 3)
            for id in portrait ? [0] : info.audio.map(\.id) {
                let sound = try await MovieSound(file: file, ffmpeg: binary, audioID: id)
                XCTAssertFalse(sound.unsupported)
                var left = [Float](repeating: 0, count: 48_000), right = left
                try sound.source.seek(to: 48_000)
                XCTAssertEqual(try sound.source.read(48_000, left: &left, right: &right), 48_000)
                // Exclude AAC decoder priming and count cycles in the remaining 900 ms.
                let cycles = zip(left.dropFirst(4800), left.dropFirst(4801)).filter { $0 < 0 && $1 >= 0 }.count
                XCTAssertEqual(cycles, portrait ? 0 : (id == 2 ? 792 : 396), accuracy: 2)
                sound.source.close()
            }
            if ["test.mp4", "test.mkv", "test.webm"].contains(name) {
                let stream = try XCTUnwrap(info.subtitles.first)
                let subs = try MovieInfo.captions(file, ffmpeg: binary, stream: stream.id)
                XCTAssertEqual(subs.text(at: 1, offset: 0), "Blue & gold")
            }
            let frames = await MovieFrames(file: file, ffmpeg: binary, stream: try XCTUnwrap(info.picture).id)
            for time in [0.0, 0.2, 1.73, 2.4, 1.1] {
                let frame = try await frames.frame(at: time)
                XCTAssertEqual(frame?.seconds ?? -1, time, accuracy: 0.05)
                XCTAssertEqual(frame?.image.width, portrait ? 192 : 352)
                XCTAssertEqual(frame?.image.height, portrait ? 352 : 192)
            }
            await frames.close()
        }
        // A 29.97 Hz, 30-minute black clip turns white at 1,800 seconds.
        let movie = await MovieFrames(file: clip("drift.mkv"), ffmpeg: binary, stream: 0)
        for time in [1799.0, 1799.4, 1799.8, 1799.97, 1800.04] {
            let frame = try await movie.frame(at: time)
            let data = try XCTUnwrap(frame?.image.dataProvider?.data)
            XCTAssertEqual(CFDataGetBytePtr(data)[0], time < 1800 ? 0 : 255)
        }
        await movie.close()
    }
}
