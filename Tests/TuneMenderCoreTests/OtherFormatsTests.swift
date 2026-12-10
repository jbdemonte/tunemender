import XCTest
@testable import TuneMenderCore

/// The formats of the collection macOS does not write: WAV, AIFF, WMA, WavPack, DSD… They are
/// indexed, left untouched, and converted only on their way to a drive.
final class OtherFormatsTests: XCTestCase {
    let scratch = Scratch()

    private func fakeFFmpeg(output: String) throws -> (ffmpeg: URL, calls: URL) {
        let ffmpeg = scratch.url.appendingPathComponent("ffmpeg")
        let calls = scratch.url.appendingPathComponent("calls")
        let quoted = calls.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = "#!/bin/sh\necho called >> '\(quoted)'\ncat >&2 <<'PROBE'\n\(output)\nPROBE\nexit 1\n"
        try script.write(to: ffmpeg, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffmpeg.path)
        return (ffmpeg, calls)
    }

    private func probeText(title: String, video: Bool = false) -> String {
        var lines = [
            "Input #0, wavpack, from 'x.wv':",
            "  Metadata:",
            "    title           : \(title)",
            "    artist          : Probe Artist",
            "    album           : Probe Album",
            "    album_artist    : Probe Album Artist",
            "    track           : 3/12",
            "    disc            : 2/2",
            "    date            : 1999",
            "    genre           : Rock",
            "  Duration: 00:01:02.50, start: 0.000000, bitrate: 256 kb/s",
        ]
        if video {
            lines += ["  Stream #0:0: Video: h264 (High), yuv420p, 1920x1080, 30 fps",
                      "  Stream #0:1: Audio: aac (LC), 44100 Hz, stereo, fltp, 128 kb/s"]
        } else {
            lines.append("  Stream #0:0: Audio: wavpack, 44100 Hz, stereo, s32p")
        }
        return lines.joined(separator: "\n")
    }

    func testOtherKindIsReadOnly() {
        XCTAssertEqual(AudioKind.from(extension: "wav"), .other)
        XCTAssertEqual(AudioKind.from(extension: "AIFF"), .other)
        XCTAssertEqual(AudioKind.from(extension: "dsf"), .other)
        XCTAssertEqual(AudioKind.from(extension: "wma"), .other)
        // Ogg is Ogg, whatever the older extension: it keeps its own kind.
        XCTAssertEqual(AudioKind.from(extension: "oga"), .ogg)
        XCTAssertEqual(AudioKind.from(extension: "cue"), nil)
        XCTAssertFalse(AudioKind.other.isWritable)
        XCTAssertFalse(AudioKind.driveFormats.contains(.other))
        XCTAssertFalse(Profile.standard.reads(.other))
        XCTAssertEqual(AudioKind.other.label, "Other audio formats")
    }

    func testTheCollectionIndexesEveryFormatItPlays() {
        for ext in ["mp3", "flac", "m4a", "ogg", "opus", "wav", "wave", "aif", "aiff", "aifc", "caf", "aac",
                    "m4b", "m4r", "wma", "ape", "wv", "tta", "tak", "mpc", "mka", "webm", "ac3", "eac3",
                    "dts", "dsf", "dff", "mp2", "mpa", "au", "snd", "amr", "spx", "shn", "oga", "gbs", "mod"] {
            XCTAssertTrue(LibraryIndex.extensions.contains(ext), ext)
        }
        XCTAssertFalse(LibraryIndex.extensions.contains("cue"))
        XCTAssertFalse(LibraryIndex.extensions.contains("txt"))
    }

    /// Without ffmpeg the file is in the index under its name, and is read again once a probe is possible.
    func testAFileWaitsForItsProbe() throws {
        let folder = scratch.folder("library")
        let file = folder.appendingPathComponent("Unknown Song.wv")
        try Data().write(to: file)
        let first = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: nil)
        let waiting = try XCTUnwrap(first.tracks.first)
        XCTAssertEqual(first.tracks.count, 1)
        XCTAssertEqual(waiting.kind, .other)
        XCTAssertEqual(waiting.title, "Unknown Song")
        XCTAssertEqual(waiting.needsProbe, true)
        XCTAssertEqual(waiting.genre, "")

        // No ffmpeg still: nothing is read again.
        let calm = LibraryIndex.refresh(folders: [folder], known: first.tracks, covers: nil, ffmpeg: nil)
        XCTAssertEqual(calm.readCount, 0)
        XCTAssertEqual(calm.tracks.first?.needsProbe, true)

        // An ffmpeg appears: the file is probed, once.
        let fake = try fakeFFmpeg(output: probeText(title: "Probe Title"))
        let probed = LibraryIndex.refresh(folders: [folder], known: first.tracks, covers: nil, ffmpeg: fake.ffmpeg)
        let track = try XCTUnwrap(probed.tracks.first)
        XCTAssertEqual(probed.readCount, 1)
        XCTAssertEqual(track.title, "Probe Title")
        XCTAssertNil(track.needsProbe)
        XCTAssertEqual(try String(contentsOf: fake.calls, encoding: .utf8), "called\n")
    }

    func testProbeReadsTheContainerTagsAndDurationOnce() throws {
        let folder = scratch.folder("library")
        let file = folder.appendingPathComponent("song.wv")
        try Data().write(to: file)
        let fake = try fakeFFmpeg(output: probeText(title: "Probe Title"))
        let first = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: fake.ffmpeg)
        let track = try XCTUnwrap(first.tracks.first)
        XCTAssertEqual(track.kind, .other)
        XCTAssertEqual(track.title, "Probe Title")
        XCTAssertEqual(track.artist, "Probe Artist")
        XCTAssertEqual(track.album, "Probe Album")
        XCTAssertEqual(track.albumArtist, "Probe Album Artist")
        XCTAssertEqual(track.trackNumber, "3/12")
        XCTAssertEqual(track.discNumber, "2/2")
        XCTAssertEqual(track.year, "1999")
        XCTAssertEqual(track.genre, "Rock")
        XCTAssertEqual(track.duration, 62_500)
        XCTAssertEqual(track.bitrate, 256)
        XCTAssertEqual(try String(contentsOf: fake.calls, encoding: .utf8), "called\n")

        // Same size and date: the index is kept and ffmpeg is not run again.
        let again = LibraryIndex.refresh(folders: [folder], known: first.tracks, covers: nil, ffmpeg: fake.ffmpeg)
        XCTAssertEqual(again.readCount, 0)
        XCTAssertEqual(again.tracks.map(\.title), ["Probe Title"])
        XCTAssertEqual(try String(contentsOf: fake.calls, encoding: .utf8), "called\n")
    }

    func testMatroskaWithMovingPicturesIsIgnored() throws {
        let folder = scratch.folder("library")
        let file = folder.appendingPathComponent("film.mka")
        try Data().write(to: file)
        let fake = try fakeFFmpeg(output: probeText(title: "A film", video: true))
        let tracks = LibraryIndex.read(files: [file], covers: nil, ffmpeg: fake.ffmpeg)
        XCTAssertTrue(tracks.isEmpty)
    }

    /// A WAV is read by macOS itself: duration and folder cover, without any ffmpeg.
    func testWAVIsIndexedByAVFoundation() throws {
        let folder = scratch.folder("library")
        let file = folder.appendingPathComponent("First Song.wav")
        try Self.silenceWAV(seconds: 1).write(to: file)
        try TestImage.jpeg(64, 64).write(to: folder.appendingPathComponent("cover.jpg"))
        let covers = scratch.folder("covers")
        let result = LibraryIndex.refresh(folders: [folder], known: [], covers: covers, ffmpeg: nil)
        let track = try XCTUnwrap(result.tracks.first)
        XCTAssertEqual(result.tracks.count, 1)
        XCTAssertEqual(track.kind, .other)
        XCTAssertEqual(Double(track.duration), 1_000, accuracy: 50)
        XCTAssertNil(track.needsProbe)
        XCTAssertFalse(track.folderCoverHash.isEmpty)
    }

    /// A format the profile does not read is converted to MP3 on the way to a drive; without ffmpeg
    /// it is refused and said, never copied as it is.
    func testOtherFormatsAreConvertedOnTheWayToADrive() {
        let tracks = [LibraryTrack(path: "/lib/a/First Song.wav", size: 1_000, title: "First Song", artist: "A",
                                   album: "Album", trackNumber: "1")]
        let album = LibraryGrouper.albums(from: tracks)[0]
        let card = scratch.folder("card")
        let plan = LibrarySender.plan([album], root: card, converterAvailable: true, freeBytes: 1_000_000).plan
        XCTAssertEqual(plan.items.count, 1)
        XCTAssertTrue(plan.items[0].needsConversion)
        XCTAssertEqual(plan.items[0].destinationName, "01 - First Song.mp3")

        let refused = LibrarySender.plan([album], root: scratch.folder("card2"), converterAvailable: false, freeBytes: 1_000_000).plan
        XCTAssertTrue(refused.items.isEmpty)
        XCTAssertEqual(refused.unconvertible.count, 1)
    }

    /// Correction leaves a format it cannot write alone, without an error or a proposed change.
    func testFixingSkipsOtherFormats() {
        func track(_ name: String, number: Int, disc: String) -> Track {
            Track(url: URL(fileURLWithPath: "/lib/a/" + name), kind: .other, title: name, artist: "A",
                  album: "Album", albumArtist: "A", trackNumber: "\(number)", year: "",
                  sampleRate: 44_100, lengthMilliseconds: 1_000, bitrate: 0, fileSize: 1_000,
                  flacHasID3v2: false, pictures: [], discNumber: disc)
        }
        let album = Album(folder: URL(fileURLWithPath: "/lib/a"),
                          tracks: [track("One.wav", number: 1, disc: "1"), track("Two.wav", number: 2, disc: "2")],
                          unreadable: [], unsupportedFileCount: 0, pictureData: [:])
        // The numbering is one the app fixes on a drive: it must propose nothing here.
        XCTAssertFalse(Numbering.fixes(for: album).isEmpty)
        let plan = try! Fixer.plan(for: album, chosen: nil, name: "Other")
        XCTAssertTrue(plan.tracksToWrite.isEmpty)
        XCTAssertTrue(plan.renumbering.isEmpty)
        XCTAssertTrue(plan.tracksToName.isEmpty)
    }

    /// A one-second silence in a stereo 16-bit WAV.
    static func silenceWAV(seconds: Double, rate: Int = 44_100) -> Data {
        let frames = Int((Double(rate) * seconds).rounded())
        let bytes = frames * 4
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func le32(_ value: Int) { var v = UInt32(value).littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func le16(_ value: Int) { var v = UInt16(value).littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        text("RIFF"); le32(36 + bytes); text("WAVE")
        text("fmt "); le32(16); le16(1); le16(2); le32(rate); le32(rate * 4); le16(4); le16(16)
        text("data"); le32(bytes)
        data.append(Data(count: bytes))
        return data
    }
}
