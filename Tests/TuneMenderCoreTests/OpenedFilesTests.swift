import XCTest
@testable import TuneMenderCore

final class OpenedFilesTests: XCTestCase {
    let scratch = Scratch()
    private func file(_ path: String) -> URL { URL(fileURLWithPath: path) }

    private func read(_ url: URL) throws -> OpenedFiles.Listing {
        let data = try Data(contentsOf: url)
        return OpenedFiles.entries(ofPlaylist: OpenedFiles.text(ofPlaylist: data), at: url)
    }

    func testSortUsesTheExtensionAlone() {
        for name in ["a.mp3", "a.MP3", "a.m4a", "a.flac", "a.wav", "a.wave", "a.aif", "a.aiff", "a.aifc", "a.caf", "a.aac", "a.m4b", "a.m4r"] {
            XCTAssertEqual(OpenedFiles.sort(file("/music/" + name)), .track, name)
        }
        for name in ["a.m3u", "a.m3u8", "a.pls", "a.M3U", "a.xspf", "a.XSPF", "a.wpl", "a.asx"] {
            XCTAssertEqual(OpenedFiles.sort(file("/music/" + name)), .playlist, name)
        }
        for name in ["a.ogg", "a.opus", "a.oga", "a.wma", "a.ape", "a.wv", "a.dsf", "a.dff", "a.mka"] {
            XCTAssertEqual(OpenedFiles.sort(file("/music/" + name)), .unplayed, name)
        }
        // A CUE sheet names its tracks: it is opened, not left as an unplayed format.
        XCTAssertEqual(OpenedFiles.sort(file("/music/a.cue")), .cue)
        XCTAssertEqual(OpenedFiles.sort(file("/music/a.CUE")), .cue)
        XCTAssertEqual(OpenedFiles.sort(file("/music/a.txt")), .other)
        XCTAssertEqual(OpenedFiles.sort(URL(string: "https://example.com/a.mp3")!), .other)
    }

    func testOggSortAndPlaceholderFollowTheDecoder() throws {
        defer { PlayQueue.decodesOgg = false }
        PlayQueue.decodesOgg = false
        for name in ["x.ogg", "x.opus", "x.oga"] {
            XCTAssertEqual(OpenedFiles.sort(file("/music/" + name)), .unplayed, name)
            XCTAssertNil(OpenedFiles.placeholder(file("/music/" + name)), name)
        }
        PlayQueue.decodesOgg = true
        for name in ["x.ogg", "x.opus", "x.oga"] {
            XCTAssertEqual(OpenedFiles.sort(file("/music/" + name)), .track, name)
            let track = try XCTUnwrap(OpenedFiles.placeholder(file("/music/" + name)), name)
            XCTAssertEqual(track.kind, .ogg, name)
            XCTAssertFalse(track.playOnly, name)
            XCTAssertEqual(track.title, "x", name)
        }
    }

    func testPlayableKeepsOrderAndDropsDuplicates() {
        let a = file("/music/a.mp3"), b = file("/music/b.wav"), other = file("/music/c.txt")
        XCTAssertEqual(OpenedFiles.playable([a, b, other, a]).map(\.path), [a.path, b.path])
        XCTAssertEqual(OpenedFiles.playable([]), [])
        // The same file reached through a standardized path is the same track.
        XCTAssertEqual(OpenedFiles.playable([a, file("/music/sub/../a.mp3")]).map(\.path), [a.path])
    }

    func testPlaceholder() throws {
        let wav = try XCTUnwrap(OpenedFiles.placeholder(file("/music/My Song.wav")))
        XCTAssertEqual(wav.title, "My Song")
        XCTAssertTrue(wav.playOnly)
        XCTAssertEqual(wav.kind, .other)
        XCTAssertEqual(wav.fileSize, 0)
        XCTAssertEqual(wav.lengthMilliseconds, 0)

        let mp3 = try XCTUnwrap(OpenedFiles.placeholder(file("/music/My Song.mp3")))
        XCTAssertEqual(mp3.title, "My Song")
        XCTAssertFalse(mp3.playOnly)
        XCTAssertEqual(mp3.kind, .mp3)

        XCTAssertNil(OpenedFiles.placeholder(file("/music/a.txt")))
        XCTAssertNil(OpenedFiles.placeholder(file("/music/a.ogg")))
    }

    func testEnrichedKeepsURLKindAndPlayOnly() throws {
        let base = try XCTUnwrap(OpenedFiles.placeholder(file("/music/a.wav")))
        let enriched = OpenedFiles.enriched(base, title: "Title", artist: "Artist", album: "Album",
                                            lengthMilliseconds: 1_234, fileSize: 42)
        XCTAssertEqual(enriched.url, base.url)
        XCTAssertEqual(enriched.kind, .other)
        XCTAssertTrue(enriched.playOnly)
        XCTAssertEqual(enriched.title, "Title")
        XCTAssertEqual(enriched.artist, "Artist")
        XCTAssertEqual(enriched.album, "Album")
        XCTAssertEqual(enriched.lengthMilliseconds, 1_234)
        XCTAssertEqual(enriched.fileSize, 42)

        let kept = OpenedFiles.enriched(enriched, title: "", artist: nil, album: nil,
                                        lengthMilliseconds: nil, fileSize: nil)
        XCTAssertEqual(kept.title, "Title")
        XCTAssertEqual(kept.artist, "Artist")
        XCTAssertEqual(kept.lengthMilliseconds, 1_234)
        XCTAssertEqual(kept.fileSize, 42)
        XCTAssertTrue(kept.playOnly)
    }

    func testPlaylistTextRemovesUTF8BOMAndFallsBackToLatin1() {
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data("café".utf8)
        XCTAssertEqual(OpenedFiles.text(ofPlaylist: bom), "café")
        // "café" in Latin-1: the last byte is not valid UTF-8.
        XCTAssertEqual(OpenedFiles.text(ofPlaylist: Data([0x63, 0x61, 0x66, 0xE9])), "café")
    }

    func testM3UEntriesResolveAndDiscardWhatCannotBePlayed() {
        let base = URL(fileURLWithPath: "/Music/Lists/road.m3u")
        let text = """
        #EXTM3U
        #EXTINF:123,Artist - Title
        /Volumes/Card/abs.mp3
        relative.flac
        sub\\windows.mp3
        file:///Volumes/Card/space%20song.m4a
        later.OGG
        http://example.com/x.mp3
        nested.m3u8
        https://example.com/y.mp3
        """
        let listing = OpenedFiles.entries(ofPlaylist: text, at: base)
        XCTAssertEqual(listing.tracks.map(\.path), [
            "/Volumes/Card/abs.mp3",
            "/Music/Lists/relative.flac",
            "/Music/Lists/sub/windows.mp3",
            "/Volumes/Card/space song.m4a",
        ])
        XCTAssertEqual(listing.unplayed, ["ogg"])
    }

    func testM3UUnderstandsLFCRLFAndCR() {
        let base = URL(fileURLWithPath: "/Music/list.m3u")
        let listing = OpenedFiles.entries(ofPlaylist: "a.mp3\r\n\r\nb.mp3\r#EXTM3U\rc.mp3", at: base)
        XCTAssertEqual(listing.tracks.map(\.lastPathComponent), ["a.mp3", "b.mp3", "c.mp3"])
    }

    func testPLSReadsFileNInOrder() {
        let base = URL(fileURLWithPath: "/Music/list.pls")
        let text = "[playlist]\nFile2=second.mp3\nFile1=first.mp3\nNumberOfEntries=2\n"
        let listing = OpenedFiles.entries(ofPlaylist: text, at: base)
        XCTAssertEqual(listing.tracks.map(\.lastPathComponent), ["first.mp3", "second.mp3"])
    }

    func testEntriesStopAtFiveThousandTracks() {
        let text = (0..<6_000).map { "track\($0).mp3" }.joined(separator: "\n")
        let listing = OpenedFiles.entries(ofPlaylist: text, at: URL(fileURLWithPath: "/Music/big.m3u"))
        XCTAssertEqual(listing.tracks.count, 5_000)
    }

    /// XSPF, WPL and ASX follow the path rules of M3U: relative to the playlist, file URLs,
    /// Windows separators; an http link is counted and left out.
    func testXSPFImport() throws {
        let folder = scratch.folder("Lists")
        let list = folder.appendingPathComponent("road.xspf")
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <playlist version="1" xmlns="http://xspf.org/ns/0/">
          <trackList>
            <track><location>a.mp3</location></track>
            <track><location>sub\\b.flac</location></track>
            <track><location>file:///Volumes/Card/space%20song.m4a</location></track>
            <track><location>http://example.com/live.mp3</location></track>
            <track><location> later.OGG </location></track>
          </trackList>
        </playlist>
        """
        try Data(text.utf8).write(to: list)
        let listing = try read(list)
        XCTAssertEqual(listing.tracks.map(\.path), [
            folder.appendingPathComponent("a.mp3").path,
            folder.appendingPathComponent("sub/b.flac").path,
            "/Volumes/Card/space song.m4a",
        ])
        XCTAssertEqual(listing.unplayed, ["ogg"])
        XCTAssertEqual(listing.ignored, 1)
    }

    func testWPLImport() throws {
        let folder = scratch.folder("Lists")
        let list = folder.appendingPathComponent("road.wpl")
        let text = """
        <?xml version="1.0" encoding="UTF-8"?>
        <WPL version="1.0"><BODY><SEQ>
          <media src="a.mp3"/>
          <MEDIA SRC="file:///Music/b.wav"/>
          <Media src="https://radio.example/x"/>
        </SEQ></BODY></WPL>
        """
        try Data(text.utf8).write(to: list)
        let listing = try read(list)
        XCTAssertEqual(listing.tracks.map(\.path), [
            folder.appendingPathComponent("a.mp3").path,
            "/Music/b.wav",
        ])
        XCTAssertEqual(listing.ignored, 1)
    }

    func testASXImportIgnoresTheCaseOfItsTagsAndOfItsAttributes() throws {
        let folder = scratch.folder("Lists")
        let list = folder.appendingPathComponent("road.asx")
        let text = """
        <ASX version="3.0">
          <ENTRY><REF HREF="a.mp3"/></ENTRY>
          <Entry><Ref Href="sub\\b.flac"/></Entry>
          <entry><ref href="http://stream.example/live"/></entry>
        </ASX>
        """
        try Data(text.utf8).write(to: list)
        let listing = try read(list)
        XCTAssertEqual(listing.tracks.map(\.path), [
            folder.appendingPathComponent("a.mp3").path,
            folder.appendingPathComponent("sub/b.flac").path,
        ])
        XCTAssertEqual(listing.ignored, 1)
    }

    func testMalformedXMLPlaylistReadsNoTrack() {
        let list = URL(fileURLWithPath: "/Music/broken.xspf")
        XCTAssertEqual(OpenedFiles.entries(ofPlaylist: "<playlist><track><location>a.mp3", at: list).tracks, [])
    }

    func testXMLLinksAndEntriesFollowTheSameLimit() {
        let locations = (0..<6_000).map { "<track><location>t\($0).mp3</location></track>" }.joined()
        let listing = OpenedFiles.entries(ofPlaylist: "<playlist>\(locations)</playlist>", at: URL(fileURLWithPath: "/Music/big.xspf"))
        XCTAssertEqual(listing.tracks.count, 5_000)
    }
}
