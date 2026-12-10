import XCTest
@testable import TuneMenderCore

/// A folder with one audio file and a CUE sheet: the file enters the collection as the tracks of the sheet.
final class CueCollectionTests: XCTestCase {
    let scratch = Scratch()

    override func setUp() {
        super.setUp()
        Profile.current = .standard
    }

    override func tearDown() {
        Profile.current = .standard
        super.tearDown()
    }

    private func write(_ text: String, as name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func base(_ file: URL) throws -> LibraryTrack {
        try XCTUnwrap(LibraryIndex.read(files: [file], covers: nil, ffmpeg: nil).first)
    }

    func testOneFileBecomesTheTracksOfItsSheet() throws {
        let folder = scratch.folder("Album")
        let file = scratch.add("v23.mp3", to: folder, as: "Album.mp3")
        let whole = try base(file)
        try write("""
        TITLE "Sheet Album"
        PERFORMER "Sheet Artist"
        REM DATE 2001
        REM GENRE Jazz
        FILE "Album.mp3" MP3
          TRACK 01 AUDIO
            TITLE "One"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Two"
            PERFORMER "Guest"
            INDEX 01 00:00:18
          TRACK 03 AUDIO
            TITLE "Three"
            INDEX 01 00:00:56
        """, as: "Album.cue", in: folder)

        let result = LibraryIndex.refresh(folders: [folder], known: [whole], covers: nil, ffmpeg: nil)
        XCTAssertEqual(result.tracks.count, 3)
        XCTAssertEqual(result.tracks.map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(result.tracks.map(\.artist), ["Sheet Artist", "Guest", "Sheet Artist"])
        XCTAssertEqual(Set(result.tracks.map(\.album)), ["Sheet Album"])
        XCTAssertEqual(Set(result.tracks.map(\.albumArtist)), ["Sheet Artist"])
        XCTAssertEqual(result.tracks.map(\.trackNumber), ["1", "2", "3"])
        XCTAssertEqual(Set(result.tracks.map(\.year)), ["2001"])
        XCTAssertEqual(Set(result.tracks.map(\.genre)), ["Jazz"])
        XCTAssertEqual(result.tracks.compactMap { $0.cue?.start }, [0, 240, 747])
        XCTAssertEqual(result.tracks.compactMap { $0.cue?.end }, [240, 747, whole.duration])
        XCTAssertEqual(result.tracks.map(\.duration), [240, 507, whole.duration - 747])
        XCTAssertEqual(result.tracks.map(\.playbackMilliseconds), result.tracks.map(\.duration))
        XCTAssertEqual(Set(result.tracks.map(\.id)).count, 3)
        XCTAssertEqual(LibraryTrack.fileBytes(result.tracks), whole.size)
        // The sheet says nothing of a disc: all the tracks are one album.
        let albums = LibraryGrouper.albums(from: result.tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual([albums[0].title, albums[0].artist, albums[0].year], ["Sheet Album", "Sheet Artist", "2001"])
        XCTAssertEqual(albums[0].tracks.count, 3)
    }

    func testTheSheetMayNameAnotherExtensionThatIsThere() throws {
        let folder = scratch.folder("Album")
        scratch.add("cd.flac", to: folder, as: "Album.flac")
        try write("""
        FILE "Album.wav" WAVE
          TRACK 01 AUDIO
            TITLE "First"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Second"
            INDEX 01 00:00:18
        """, as: "Album.cue", in: folder)
        let result = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: nil)
        XCTAssertEqual(result.tracks.count, 2)
        XCTAssertEqual(result.tracks.map(\.title), ["First", "Second"])
        XCTAssertEqual(result.tracks.first?.fileName, "Album.flac")
        XCTAssertEqual(result.tracks.first?.kind, AudioKind.flac)
    }

    func testAMissingFileLeavesTheSheetAside() throws {
        let folder = scratch.folder("Album")
        scratch.add("v23.mp3", to: folder, as: "Other.mp3")
        let cue = try write("""
        FILE "Missing.mp3" MP3
          TRACK 01 AUDIO
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            INDEX 01 00:00:01
        """, as: "Album.cue", in: folder)
        let result = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: nil)
        XCTAssertEqual(result.tracks.count, 1)
        XCTAssertEqual(result.tracks[0].fileName, "Other.mp3")
        XCTAssertNil(result.tracks[0].cue)
        XCTAssertTrue(LibraryIndex.cueTracks(at: cue, covers: nil, ffmpeg: nil).isEmpty)
    }

    func testASheetWithOneTrackDoesNotReplaceItsFile() throws {
        let folder = scratch.folder("Album")
        let file = scratch.add("v23.mp3", to: folder, as: "Album.mp3")
        let whole = try base(file)
        try write("""
        FILE "Album.mp3" MP3
          TRACK 01 AUDIO
            TITLE "Only"
            INDEX 01 00:00:00
        """, as: "Album.cue", in: folder)
        let result = LibraryIndex.refresh(folders: [folder], known: [whole], covers: nil, ffmpeg: nil)
        XCTAssertEqual(result.tracks.count, 1)
        XCTAssertNil(result.tracks[0].cue)
        XCTAssertEqual(result.tracks[0].title, whole.title)
    }

    func testTheFirstSheetByNameWins() throws {
        let folder = scratch.folder("Album")
        scratch.add("v23.mp3", to: folder, as: "Song.mp3")
        try write("""
        FILE "Song.mp3" MP3
          TRACK 01 AUDIO
            TITLE "Alpha One"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Alpha Two"
            INDEX 01 00:00:18
        """, as: "A.cue", in: folder)
        try write("""
        FILE "Song.mp3" MP3
          TRACK 01 AUDIO
            TITLE "Beta One"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Beta Two"
            INDEX 01 00:00:18
        """, as: "B.cue", in: folder)
        let result = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: nil)
        XCTAssertEqual(result.tracks.map(\.title), ["Alpha One", "Alpha Two"])
    }

    func testRemovingTheSheetGivesTheFileBack() throws {
        let folder = scratch.folder("Album")
        scratch.add("v23.mp3", to: folder, as: "Song.mp3")
        let cue = try write("""
        FILE "Song.mp3" MP3
          TRACK 01 AUDIO
            TITLE "One"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Two"
            INDEX 01 00:00:18
        """, as: "Song.cue", in: folder)
        let first = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: nil)
        XCTAssertEqual(first.tracks.count, 2)
        try FileManager.default.removeItem(at: cue)
        let calm = LibraryIndex.refresh(folders: [folder], known: first.tracks, covers: nil, ffmpeg: nil)
        XCTAssertEqual(calm.tracks.count, 1)
        XCTAssertNil(calm.tracks[0].cue)
        XCTAssertEqual(calm.readCount, 1)
    }

    func testASheetOpenedFromTheFinderGivesItsTracks() throws {
        let folder = scratch.folder("Album")
        scratch.add("v23.mp3", to: folder, as: "Song.mp3")
        let cue = try write("""
        TITLE "From the Finder"
        FILE "Song.mp3" MP3
          TRACK 01 AUDIO
            TITLE "One"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Two"
            INDEX 01 00:00:18
        """, as: "Song.cue", in: folder)
        let tracks = LibraryIndex.cueTracks(at: cue, covers: nil, ffmpeg: nil)
        XCTAssertEqual(tracks.map(\.title), ["One", "Two"])
        XCTAssertEqual(tracks.map(\.album), ["From the Finder", "From the Finder"])
        let played = try XCTUnwrap(tracks.first?.asTrack)
        XCTAssertEqual(played.cue?.index, 1)
        let file = folder.appendingPathComponent("Song.mp3")
        XCTAssertEqual(played.id, CueTrack.identity(file, 1))
        XCTAssertFalse(played.playOnly)
    }

    func testATrackInsideAFileKeepsItsIdentityApart() {
        let path = "/Music/Album.flac"
        let first = LibraryTrack(path: path, size: 100, duration: 60_000, cue: CueTrack(index: 1, start: 0, end: 60_000))
        let second = LibraryTrack(path: path, size: 100, duration: 30_000, cue: CueTrack(index: 2, start: 60_000, end: 90_000))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.playbackID, second.playbackID)
        XCTAssertEqual(second.playbackMilliseconds, 30_000)
        XCTAssertEqual(first.playbackMilliseconds, 60_000)
    }

    func testEachCueTrackBecomesOneMP3OnTheWayToADrive() {
        let path = "/lib/Album.flac"
        let tracks = [
            LibraryTrack(path: path, size: 10_000_000, title: "One", artist: "Sheet Artist", album: "Album",
                         albumArtist: "Sheet Artist", trackNumber: "1", duration: 60_000, genre: "Rock",
                         cue: CueTrack(index: 1, start: 0, end: 60_000)),
            LibraryTrack(path: path, size: 10_000_000, title: "Two", artist: "Sheet Artist", album: "Album",
                         albumArtist: "Sheet Artist", trackNumber: "2", duration: 60_000, genre: "Rock",
                         cue: CueTrack(index: 2, start: 60_000, end: 120_000)),
        ]
        let album = LibraryGrouper.albums(from: tracks)[0]
        let plan = LibrarySender.plan([album], root: scratch.folder("card"), converterAvailable: true,
                                      freeBytes: 1_000_000_000).plan
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertTrue(plan.items.allSatisfy(\.needsConversion))
        XCTAssertEqual(plan.items.compactMap { $0.cue?.index }, [1, 2])
        XCTAssertEqual(plan.items.map(\.destinationName), ["01 - One.mp3", "02 - Two.mp3"])
        // The room taken is that of the MP3s, not of the file they come from.
        XCTAssertGreaterThan(plan.totalBytes, 0)
        XCTAssertLessThan(plan.totalBytes, 10_000_000)

        let refused = LibrarySender.plan([album], root: scratch.folder("card2"), converterAvailable: false,
                                         freeBytes: 1_000_000_000).plan
        XCTAssertTrue(refused.items.isEmpty)
        XCTAssertEqual(refused.unconvertible.count, 2)
    }

    func testFixingLeavesCueTracksAside() throws {
        func track(_ name: String, kind: AudioKind, cue: CueTrack?, number: String, disc: String) -> Track {
            Track(retro: nil, cue: cue, url: URL(fileURLWithPath: "/lib/Album/" + name), kind: kind, title: name,
                  artist: "A", album: "Album", albumArtist: "A", trackNumber: number, year: "",
                  sampleRate: 44_100, lengthMilliseconds: 60_000, bitrate: 0, fileSize: 1_000,
                  flacHasID3v2: false, pictures: [], discNumber: disc)
        }
        let cueMP3 = track("One.mp3", kind: .mp3, cue: CueTrack(index: 1, start: 0, end: 60_000), number: "1", disc: "1")
        let cueFLAC = track("Two.flac", kind: .flac, cue: CueTrack(index: 2, start: 60_000, end: 120_000), number: "2", disc: "1")
        let plainMP3 = track("Three.mp3", kind: .mp3, cue: nil, number: "3", disc: "1")
        let plainFLAC = track("Four.flac", kind: .flac, cue: nil, number: "4", disc: "1")
        let album = Album(folder: URL(fileURLWithPath: "/lib/Album"), tracks: [cueMP3, cueFLAC, plainMP3, plainFLAC],
                          unreadable: [], unsupportedFileCount: 0, pictureData: [:])
        let plan = try Fixer.plan(for: album, chosen: TestImage.canonical(), name: "Other")
        XCTAssertEqual(plan.tracksToWrite.map(\.url), [plainMP3.url])
        XCTAssertEqual(plan.tracksToConvert.map(\.url), [plainFLAC.url])
        XCTAssertEqual(plan.tracksToName.map(\.url), [plainMP3.url, plainFLAC.url])
        XCTAssertFalse(plan.renumbering.contains { $0.track.cue != nil })
    }
}
