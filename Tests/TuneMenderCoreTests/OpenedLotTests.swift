import XCTest
@testable import TuneMenderCore

final class OpenedLotTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fm = FileManager.default

    override func setUpWithError() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    @discardableResult private func file(_ path: String, _ text: String = "") throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testDepthFirstWalkAndExclusions() throws {
        let ten = try file("10.mp3"), two = try file("2/2.cue"), one = try file("2/1/1.flac")
        let other = try file("3.mp3")
        try file("8.app/hidden.mp3")
        try file("test.bundle/inside.wav")
        try file("skip.m3u")
        try file(".hidden/inside.mp3")
        try file(".song.mp3")
        let link = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("2"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("2/cycle"), withDestinationURL: root)
        XCTAssertFalse(FolderWalk.isFolder(link))
        let app = root.appendingPathComponent("8.app")
        XCTAssertFalse(FolderWalk.isFolder(app))
        XCTAssertEqual(FolderWalk([app]).urls, [app])
        // A directory enumerator can return /private/var for a temporary folder under /var.
        let ordered = FolderWalk([root]).urls.map { $0.pathComponents.suffix(3) }
        XCTAssertEqual(ordered, [one, two, other, ten].map { $0.pathComponents.suffix(3) })
    }

    func testEntryAndCandidateBudgets() throws {
        for i in 1...4 {
            try file("track\(i).mp3")
            for walk in [FolderWalk([root], entryLimit: 3), FolderWalk([root], candidateLimit: 3),
                         FolderWalk([root], entryLimit: 3, candidateLimit: 3)] {
                XCTAssertEqual(walk.urls.count, min(i, 3))
                XCTAssertEqual(walk.walkTruncated, i > 3)
            }
        }
        let flat = FolderWalk([root], entryLimit: 2)
        XCTAssertEqual(flat.entriesRead, 2)
        XCTAssertEqual(flat.urls.count, 2)
        XCTAssertTrue(flat.walkTruncated)
    }

    func testWalkCountsEntriesForSortAndSharesLimits() throws {
        let first = root.appendingPathComponent("Album.wsz"), next = root.appendingPathComponent("More")
        for i in 1...19 { try file("Album.wsz/\(i).txt") }
        try file("More/one.cue")
        XCTAssertTrue(FolderWalk.isFolder(first))
        XCTAssertEqual(FolderWalk([first]).emptyFolder, "Album.wsz")
        XCTAssertFalse(FolderWalk([first, next], entryLimit: 20).walkTruncated)
        XCTAssertTrue(FolderWalk([first, next], entryLimit: 19).walkTruncated)
        XCTAssertEqual(FolderWalk([first, next], entryLimit: 19).urls, [])
        XCTAssertTrue(FolderWalk([root], entryLimit: 2).walkTruncated)
        try file("Album.wsz/track.mp3")
        let walk = FolderWalk([first, next], candidateLimit: 1)
        XCTAssertEqual(walk.urls.map(\.lastPathComponent), ["track.mp3"])
        XCTAssertTrue(walk.walkTruncated)
        let empty = root.appendingPathComponent("Empty")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertFalse(FolderWalk([first, empty], entryLimit: 20).walkTruncated)
    }

    func testSheetsOverrideFilesAndEarlierSheetsWin() throws {
        let a = try file("a.mp3"), b = try file("b.mp3"), alias = root.appendingPathComponent("alias.mp3")
        try fm.linkItem(at: a, to: alias)
        let track = try XCTUnwrap(OpenedFiles.placeholder(a))
        let second = try XCTUnwrap(OpenedFiles.placeholder(b))
        let sheets: [OpenedLot.Input] = [.file(alias), .file(b), .file(b), .sheet([track, track]),
                                          .sheet([try XCTUnwrap(OpenedFiles.placeholder(alias))])]
        let files = [b.standardizedFileURL.path: second, alias.standardizedFileURL.path: track]
        for limit in 2...4 {
            let result = OpenedLot(sheets, byFile: files, limit: limit)
            XCTAssertEqual(result.tracks.map(\.url), Array([b, a, a].prefix(limit)))
            XCTAssertEqual(result.tracksTruncated, limit < 3)
        }
    }

    func testPlaylistTruncationBeforeDeduplicationAndBothLimits() throws {
        let a = try file("a.mp3")
        for count in [4999, 5000, 5001] {
            let listing = OpenedFiles.entries(ofPlaylist: String(repeating: "a.mp3\n", count: count),
                                              at: root.appendingPathComponent("songs.m3u"))
            XCTAssertEqual(listing.tracks.count, min(count, 5000))
            XCTAssertEqual(listing.playlistTruncated, count > 5000)
            let result = OpenedLot(listing.tracks.map(OpenedLot.Input.file),
                                   byFile: [a.standardizedFileURL.path: try XCTUnwrap(OpenedFiles.placeholder(a))], limit: 1)
            XCTAssertFalse(result.tracksTruncated)
            XCTAssertEqual(result.tracks.count, 1)
        }
        try file("b.mp3")
        try file("c.mp3")
        let walk = FolderWalk([root], candidateLimit: 2)
        let files = Dictionary(uniqueKeysWithValues: walk.urls.map { ($0.standardizedFileURL.path, OpenedFiles.placeholder($0)!) })
        let lot = OpenedLot(walk.urls.map(OpenedLot.Input.file), byFile: files, limit: 1)
        XCTAssertTrue(walk.walkTruncated && lot.tracksTruncated)
    }

    func testImportChecksTheResultingGraphWithoutWriting() throws {
        let base = try file("base.tmskin", #"{"name":"base"}"#)
        try file("child.tmskin", #"{"name":"child","based_on":"base"}"#)
        let bad = try file("bad.tmskin", "bad")
        let valid = Data(#"{"name":"valid"}"#.utf8)
        XCTAssertThrowsError(try SkinFile.validateImport(Data(#"{"name":"base","based_on":"child"}"#.utf8), at: base))
        XCTAssertThrowsError(try SkinFile.validateImport(Data(#"{"name":"base","based_on":"absent"}"#.utf8), at: base))
        XCTAssertThrowsError(try SkinFile.validateImport(valid, at: root.appendingPathComponent("night.tmskin")))
        XCTAssertThrowsError(try SkinFile.validateImport(Data(count: SkinFile.heaviestFile + 1), at: base))
        XCTAssertNoThrow(try SkinFile.validateImport(valid, at: bad))
        XCTAssertNoThrow(try SkinFile.validateImport(valid, at: base))
        XCTAssertEqual(try Data(contentsOf: bad), Data("bad".utf8))
        for i in 3..<200 { try file("\(i).tmskin", #"{"name":"skin"}"#) }
        XCTAssertThrowsError(try SkinFile.validateImport(valid, at: root.appendingPathComponent("0.tmskin")))
        XCTAssertNoThrow(try SkinFile.validateImport(valid, at: base))
    }
}
