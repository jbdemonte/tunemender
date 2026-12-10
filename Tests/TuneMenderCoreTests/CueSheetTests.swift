import XCTest
@testable import TuneMenderCore

final class CueSheetTests: XCTestCase {
    func testOneFileAndItsTracks() throws {
        let text = """
        TITLE "Album"
        PERFORMER "Artist"
        REM DATE 1999
        REM GENRE "Rock"
        FILE "Album.wav" WAVE
          TRACK 01 AUDIO
            TITLE "First"
            PERFORMER "Guest"
            INDEX 00 00:00:00
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Second"
            INDEX 01 01:02:03
        """
        let sheet = try XCTUnwrap(CueSheet.parse(text: text))
        XCTAssertEqual([sheet.title, sheet.performer, sheet.date, sheet.genre], ["Album", "Artist", "1999", "Rock"])
        XCTAssertEqual(sheet.files.count, 1)
        let file = sheet.files[0]
        XCTAssertEqual(file.name, "Album.wav")
        XCTAssertEqual(file.type, "WAVE")
        XCTAssertEqual(file.tracks.count, 2)
        XCTAssertEqual(file.tracks[0].number, 1)
        XCTAssertEqual(file.tracks[0].title, "First")
        XCTAssertEqual(file.tracks[0].performer, "Guest")
        XCTAssertEqual(file.tracks[0].start, 0)
        XCTAssertEqual(file.tracks[0].end, 62_040)
        XCTAssertEqual(file.tracks[1].start, 62_040)
        XCTAssertNil(file.tracks[1].end)
        // 75 frames a second: 3 frames are 40 ms.
        XCTAssertEqual(CueSheet.milliseconds("01:02:03"), 62_040)
        XCTAssertNil(CueSheet.milliseconds("01:02:75"))
        XCTAssertNil(CueSheet.milliseconds("01:60:00"))
    }

    func testINDEX00IsTheGapAndIsIgnored() throws {
        let text = """
        FILE "x.flac" FLAC
          TRACK 01 AUDIO
            INDEX 00 00:00:00
            INDEX 01 00:00:05
          TRACK 02 AUDIO
            INDEX 01 00:00:10
        """
        let sheet = try XCTUnwrap(CueSheet.parse(text: text))
        XCTAssertEqual(sheet.files[0].tracks.map(\.start), [67, 133])
        XCTAssertEqual(sheet.files[0].tracks[0].end, 133)
        XCTAssertNil(sheet.files[0].tracks[1].end)
    }

    func testSeveralFilesKeepTheirOwnTracks() throws {
        let text = """
        FILE "one.flac" FLAC
          TRACK 01 AUDIO
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            INDEX 01 00:02:00
        FILE "two.mp3" MP3
          TRACK 01 AUDIO
            TITLE "Only"
            INDEX 01 00:00:00
        """
        let sheet = try XCTUnwrap(CueSheet.parse(text: text))
        XCTAssertEqual(sheet.files.map(\.name), ["one.flac", "two.mp3"])
        XCTAssertEqual(sheet.files.map(\.type), ["FLAC", "MP3"])
        XCTAssertEqual(sheet.files.map { $0.tracks.count }, [2, 1])
        XCTAssertEqual(sheet.files[0].tracks[1].start, 2_000)
        XCTAssertNil(sheet.files[0].tracks[1].end)
        XCTAssertEqual(sheet.files[1].tracks[0].title, "Only")
    }

    func testQuotesAreOptionalAndUnknownLinesAreIgnored() throws {
        let text = """
        CATALOG 0000000000000
        FILE Album.mp3 MP3
          TRACK 01 AUDIO
            TITLE Without quotes
            FLAGS DCP
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            INDEX 01 00:01:00
        """
        let sheet = try XCTUnwrap(CueSheet.parse(text: text))
        XCTAssertEqual(sheet.files[0].name, "Album.mp3")
        XCTAssertEqual(sheet.files[0].tracks[0].title, "Without quotes")
        XCTAssertEqual(sheet.files[0].tracks.count, 2)
    }

    func testUTF8WithOrWithoutBOMAndWindows1252() throws {
        let body = """
        TITLE "Café"
        FILE "x.flac" FLAC
          TRACK 01 AUDIO
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            INDEX 01 00:01:00
        """
        let plain = try XCTUnwrap(CueSheet.parse(Data(body.utf8)))
        XCTAssertEqual(plain.title, "Café")
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data(body.utf8)
        let marked = try XCTUnwrap(CueSheet.parse(bom))
        XCTAssertEqual(marked.title, "Café")

        // "Café" in Windows-1252: the last byte cannot start a UTF-8 sequence.
        var latin = Data("TITLE \"Caf".utf8)
        latin.append(0xE9)
        latin.append(contentsOf: Data("\"\nFILE \"x.flac\" FLAC\n  TRACK 01 AUDIO\n    INDEX 01 00:00:00\n  TRACK 02 AUDIO\n    INDEX 01 00:01:00\n".utf8))
        let decoded = try XCTUnwrap(CueSheet.parse(latin))
        XCTAssertEqual(decoded.title, "Café")
    }

    func testASheetWithoutAValidTrackIsNil() {
        XCTAssertNil(CueSheet.parse(text: "TITLE \"Nothing\"\n"))
        XCTAssertNil(CueSheet.parse(text: "FILE \"x.flac\" FLAC\n  TRACK 01 AUDIO\n    TITLE \"No index\"\n"))
        // INDEX 00 alone does not place a track.
        XCTAssertNil(CueSheet.parse(text: "FILE \"x.flac\" FLAC\n  TRACK 01 AUDIO\n    INDEX 00 00:00:00\n"))
        // Nor does a track that is not audio.
        XCTAssertNil(CueSheet.parse(text: "FILE \"x.bin\" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n"))
    }

    func testEveryValidTrackIsKeptAndSortedByItsStart() throws {
        let text = """
        FILE "x.flac" FLAC
          TRACK 02 AUDIO
            TITLE "Second"
            INDEX 01 00:02:00
          TRACK 01 AUDIO
            TITLE "First"
            INDEX 01 00:00:00
        """
        let sheet = try XCTUnwrap(CueSheet.parse(text: text))
        XCTAssertEqual(sheet.files[0].tracks.map(\.title), ["First", "Second"])
        XCTAssertEqual(sheet.files[0].tracks.map(\.number), [1, 2])
    }

    func testTheIdentityOfATrackInsideAFile() {
        let file = URL(fileURLWithPath: "/Music/Album.flac")
        XCTAssertEqual(CueTrack.key(file.path, 2), "2:/Music/Album.flac")
        XCTAssertEqual(CueTrack.key(file.path, nil), file.path)
        XCTAssertEqual(CueTrack.identity(file, 2).absoluteString, "file:///Music/Album.flac#track=2")
        XCTAssertEqual(CueTrack.identity(file, nil), file)
        XCTAssertEqual(CueTrack(index: 2, start: 1_000, end: 2_500).milliseconds, 1_500)
    }
}
