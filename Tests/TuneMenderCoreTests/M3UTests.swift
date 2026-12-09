import XCTest
@testable import TuneMenderCore

final class M3UTests: XCTestCase {
    func testHeaderAndEntries() {
        let items = [
            M3U.Item(path: "/Music/one.mp3", title: "One", artist: "The Artist", seconds: 245),
            M3U.Item(path: "/Music/two.flac", title: "Deux", seconds: 0),
            M3U.Item(path: "/Music/three.mp3", seconds: 61),
        ]
        let expected = [
            "#EXTM3U",
            "#EXTINF:245,The Artist - One",
            "/Music/one.mp3",
            "#EXTINF:0,Deux",
            "/Music/two.flac",
            "#EXTINF:61,",
            "/Music/three.mp3",
            "",
        ].joined(separator: "\n")
        XCTAssertEqual(M3U.text(items, savedIn: nil), expected)
    }

    func testAnArtistWithoutATitleStaysAlone() {
        let item = M3U.Item(path: "/Music/a.mp3", artist: "The Artist")
        XCTAssertTrue(M3U.text([item], savedIn: nil).contains("#EXTINF:0,The Artist\n"))
    }

    func testNewlinesInATitleOrAnArtistBecomeSpaces() {
        let item = M3U.Item(path: "/Music/a.mp3", title: "One\nTwo\r\nThree", artist: "Art\rIst", seconds: 12)
        XCTAssertTrue(M3U.text([item], savedIn: nil).contains("#EXTINF:12,Art Ist - One Two Three\n"))
    }

    func testPathsInTheFolderAreRelativeAndOthersAbsolute() {
        let folder = URL(fileURLWithPath: "/Music/Lists")
        let items = [
            M3U.Item(path: "/Music/Lists/a.mp3"),
            M3U.Item(path: "/Music/Lists/Sub/b.flac"),
            M3U.Item(path: "/Music/Other/c.mp3"),
            // A sibling folder with the same beginning is not in the folder.
            M3U.Item(path: "/Music2/d.mp3"),
        ]
        let expected = [
            "#EXTM3U",
            "#EXTINF:0,",
            "a.mp3",
            "#EXTINF:0,",
            "Sub/b.flac",
            "#EXTINF:0,",
            "/Music/Other/c.mp3",
            "#EXTINF:0,",
            "/Music2/d.mp3",
            "",
        ].joined(separator: "\n")
        XCTAssertEqual(M3U.text(items, savedIn: folder), expected)
    }

    func testWithoutAFolderEveryPathIsAbsolute() {
        let text = M3U.text([M3U.Item(path: "/Music/Lists/a.mp3")], savedIn: nil)
        XCTAssertTrue(text.contains("\n/Music/Lists/a.mp3\n"))
    }

    func testRoundTripThroughTheReaderKeepsPathsOrderAndAccents() {
        let root = URL(fileURLWithPath: "/Volumes/Music")
        let list = root.appendingPathComponent("road.m3u8")
        let files = [
            root.appendingPathComponent("Café crème.mp3"),
            root.appendingPathComponent("Sous-dossier/Été.flac"),
            root.appendingPathComponent("Simple.mp3"),
        ]
        let text = M3U.text(files.map { M3U.Item(path: $0.standardizedFileURL.path) }, savedIn: root)
        // Relative and plain: not absolute, not percent-encoded.
        XCTAssertTrue(text.contains("\nCafé crème.mp3\n"))
        let listing = OpenedFiles.entries(ofPlaylist: text, at: list)
        XCTAssertEqual(listing.tracks.map { $0.standardizedFileURL.path }, files.map { $0.standardizedFileURL.path })
    }
}
