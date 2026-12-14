import XCTest
@testable import TuneMenderCore

final class PlayerControlsTests: XCTestCase {
    func testControlConflictsAndUnbinding() {
        let defaults: [GlobalKey?] = GlobalKey.defaults.map { $0.1 }
        XCTAssertEqual(Set(GlobalKey.defaults.map(\.0)), Set(TransportAction.allCases))
        for i in defaults.indices {
            XCTAssertTrue(GlobalKey.accepts(defaults[i], at: i, in: defaults))
            XCTAssertTrue(GlobalKey.accepts(nil, at: i, in: defaults))
            XCTAssertFalse(GlobalKey.accepts(defaults[(i + 1) % defaults.count], at: i, in: defaults))
        }
        XCTAssertTrue(GlobalKey.accepts(.init(7, shifted: true), at: 1, in: defaults))
        XCTAssertFalse(GlobalKey.accepts(.init(999), at: 1, in: defaults))
    }

    func testBookmarkRoundTripAndRelinkingKeepsSubtrack() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let path = folder.appendingPathComponent("bookmarks.json")
        var a = try XCTUnwrap(OpenedFiles.placeholder(folder.appendingPathComponent("missing.mp3")))
        a.cue = CueTrack(index: 1, start: 0, end: 12345)
        var b = a
        b.cue = CueTrack(index: 2, start: 12345, end: 40000)
        let first = MusicBookmark(a)
        let second = MusicBookmark(b)
        XCTAssertNotEqual(first.key, second.key)
        let link = try XCTUnwrap(MusicBookmark(link: "https://example.org/music"))
        let items = [second, first, link]
        try MusicBookmark.save(items, to: path)
        var read = try MusicBookmark.load(from: path)
        XCTAssertEqual(read, items)
        XCTAssertFalse(read[0].relink(to: path))
        XCTAssertTrue(read[0].relink(to: folder.appendingPathComponent("new.mp3")))
        XCTAssertEqual(read[0].item?.track.cue, b.cue)
        XCTAssertNotEqual(read[0].key, second.key)
        for invalid in ["file:///tmp", "ftp://example.org", "https://", "https://u:p@example.org"] {
            XCTAssertNil(MusicBookmark(link: invalid))
        }
    }
}
