import Foundation
import XCTest
@testable import TuneMenderCore

final class LibraryDecadeTests: XCTestCase {
    private func album(_ title: String, year: String, artist: String = "A") -> LibraryAlbum {
        let track = LibraryTrack(path: "/lib/\(title)/01.mp3", title: "One", artist: artist, album: title, year: year)
        return LibraryAlbum(id: title, title: title, artist: artist, year: year, isCompilation: false,
                            tracks: [track], reasons: [], manual: false, root: "/lib/\(title)")
    }

    func testDecadesGoFromTheMostRecentToThoseWithoutAYear() {
        let albums = [album("A", year: "1999"), album("B", year: "1990"), album("C", year: "2003"),
                      album("D", year: ""), album("E", year: "18xx"), album("F", year: "2899")]
        let decades = LibraryBrowse.decades(from: albums)
        XCTAssertEqual(decades.map(\.decade), [2000, 1990, nil])
        XCTAssertEqual(decades.map(\.count), [1, 2, 3])
        XCTAssertEqual(decades.map(\.name), ["2000s", "1990s", "No year"])
    }

    func testTheYearIsTheFirstFourDigitsWhenTheyAreValid() {
        XCTAssertEqual(LibraryBrowse.year(of: album("A", year: "1975-03-01")), 1975)
        XCTAssertEqual(LibraryBrowse.decade(of: album("A", year: "1975-03-01")), 1970)
        XCTAssertEqual(LibraryBrowse.year(of: album("A", year: " 1982")), 1982)
        XCTAssertNil(LibraryBrowse.year(of: album("A", year: "75")))
        XCTAssertNil(LibraryBrowse.year(of: album("A", year: "abcd")))
        XCTAssertNil(LibraryBrowse.year(of: album("A", year: "1899")))
        let next = Calendar.current.component(.year, from: Date()) + 1
        XCTAssertEqual(LibraryBrowse.year(of: album("A", year: "\(next)")), next)
        XCTAssertNil(LibraryBrowse.year(of: album("A", year: "\(next + 1)")))
    }

    func testAlbumsWithoutAYearAreLastAndSortedByTitle() {
        let albums = [album("Z", year: "1999"), album("B", year: ""), album("A", year: "abcd"), album("C", year: "1990")]
        XCTAssertEqual(LibraryBrowse.decades(from: albums).map(\.decade), [1990, nil])
        XCTAssertEqual(LibraryBrowse.albums(in: nil, from: albums).map(\.title), ["A", "B"])
    }

    func testAlbumsOfADecadeAreSortedByYearThenTitle() {
        let albums = [album("Z", year: "1999"), album("C", year: "1990"), album("B", year: "1990"), album("X", year: "2003")]
        XCTAssertEqual(LibraryBrowse.albums(in: 1990, from: albums).map(\.title), ["B", "C", "Z"])
        XCTAssertEqual(LibraryBrowse.albums(in: 2000, from: albums).map(\.title), ["X"])
    }
}

final class LibraryFolderTests: XCTestCase {
    private func album(_ root: String, _ title: String, artist: String = "A") -> LibraryAlbum {
        let track = LibraryTrack(path: root + "/01.mp3", title: "One", artist: artist, album: title)
        return LibraryAlbum(id: root, title: title, artist: artist, year: "", isCompilation: false,
                            tracks: [track], reasons: [], manual: false, root: root)
    }

    private func albums() -> [LibraryAlbum] {
        [album("/lib/Music/Rock/70s/A", "A"), album("/lib/Music/Rock/70s/B", "B"),
         album("/lib/Music/Rock/80s/C", "C"), album("/lib/Music/Jazz/D", "D"),
         album("/lib/Music/Classical/Bach/E", "E")]
    }

    func testTreeFollowsTheFoldersAndCountsEveryAlbumBelow() {
        let source = LibraryFolders.Source(id: "music", name: "Music", path: "/lib/Music")
        let trees = LibraryFolders.tree(albums: albums(), sources: [source])
        XCTAssertEqual(trees.count, 1)
        XCTAssertEqual(trees[0].sourceName, "Music")
        XCTAssertEqual(trees[0].count, 5)
        XCTAssertEqual(trees[0].folders.map(\.name), ["Classical / Bach", "Jazz", "Rock"])
        XCTAssertEqual(trees[0].folders.map(\.count), [1, 1, 3])
        let rock = trees[0].folders.first { $0.name == "Rock" }
        XCTAssertEqual(rock?.folders.map(\.name) ?? [], ["70s", "80s"])
        XCTAssertEqual(rock?.folders.first { $0.name == "70s" }?.albums.count, 2)
        XCTAssertEqual(rock?.count, 3)
    }

    func testFoldersWithOneChildAndNoAlbumAreFoldedTogether() {
        let source = LibraryFolders.Source(id: "music", name: "Music", path: "/lib/Music")
        let trees = LibraryFolders.tree(albums: [album("/lib/Music/A/B/C/D", "D")], sources: [source])
        XCTAssertEqual(trees[0].folders.map(\.name), ["A / B / C"])
        XCTAssertEqual(trees[0].folders.first?.path, "/lib/Music/A/B/C")
        XCTAssertEqual(trees[0].folders.first?.count, 1)
        XCTAssertNil(LibraryFolders.parent(of: "/lib/Music/A/B/C", in: trees))
    }

    func testTwoSourcesKeepTheirAlbumsApart() {
        let albums = albums() + [album("/mnt/Other/Live/F", "F")]
        let sources = [LibraryFolders.Source(id: "one", name: "Music", path: "/lib/Music"),
                       LibraryFolders.Source(id: "two", name: "Other", path: "/mnt/Other/")]
        let trees = LibraryFolders.tree(albums: albums, sources: sources)
        XCTAssertEqual(trees.map(\.sourceID), ["one", "two"])
        XCTAssertEqual(trees.map(\.sourceName), ["Music", "Other"])
        XCTAssertEqual(trees.map(\.count), [5, 1])
        XCTAssertEqual(trees[1].folders.map(\.name), ["Live"])
    }

    func testAnAlbumAtTheSourceRootIsShownAsAFolder() {
        let source = LibraryFolders.Source(id: "music", name: "Music", path: "/lib/Music")
        let trees = LibraryFolders.tree(albums: [album("/lib/Music", "Root")], sources: [source])
        XCTAssertEqual(trees[0].folders.map(\.name), ["Music"])
        XCTAssertEqual(trees[0].folders.first?.path, "/lib/Music")
    }

    func testAlbumsUnderAFolderIncludeItsSubfolders() {
        let albums = albums()
        XCTAssertEqual(LibraryFolders.albums(under: "/lib/Music/Rock", from: albums).map(\.title), ["A", "B", "C"])
        XCTAssertEqual(LibraryFolders.albums(under: "/lib/Music/Rock/70s", from: albums).map(\.title), ["A", "B"])
    }

    func testParentAndFolderLookupsFollowTheShownTree() {
        let source = LibraryFolders.Source(id: "music", name: "Music", path: "/lib/Music")
        let trees = LibraryFolders.tree(albums: albums(), sources: [source])
        XCTAssertEqual(LibraryFolders.parent(of: "/lib/Music/Rock/70s", in: trees)?.name, "Rock")
        XCTAssertNil(LibraryFolders.parent(of: "/lib/Music/Rock", in: trees))
        XCTAssertEqual(LibraryFolders.folder(at: "/lib/Music/Classical/Bach", in: trees)?.name, "Classical / Bach")
        XCTAssertEqual(LibraryFolders.tree(containing: "/lib/Music/Rock/70s", in: trees)?.sourceID, "music")
    }
}

final class LibraryComposerTests: XCTestCase {
    private func album(_ id: String, _ composers: [String?]) -> LibraryAlbum {
        let tracks = composers.enumerated().map { index, composer in
            LibraryTrack(path: "/lib/\(id)/\(index).mp3", title: "T\(index)", artist: "A", album: id, composer: composer)
        }
        return LibraryAlbum(id: id, title: id, artist: "A", year: "", isCompilation: false,
                            tracks: tracks, reasons: [], manual: false, root: "/lib/\(id)")
    }

    private func albums() -> [LibraryAlbum] {
        [album("One", ["Bach; Mozart"]), album("Two", ["Mozart / Haydn"]),
         album("Three", ["Bach"]), album("Four", [nil, ""])]
    }

    func testComposerTagsAreSplitAndEachComposerCountsTheAlbumOnce() {
        let composers = LibraryBrowse.composers(from: albums())
        XCTAssertEqual(composers.map(\.name), ["Bach", "Haydn", "Mozart"])
        XCTAssertEqual(composers.map(\.count), [2, 1, 2])
        XCTAssertEqual(composers.first { $0.name == "Bach" }?.albums ?? [], ["One", "Three"])
        XCTAssertEqual(composers.first { $0.name == "Mozart" }?.albums ?? [], ["One", "Two"])
    }

    func testComposerKeyIsTheArtistKey() {
        XCTAssertEqual(LibraryBrowse.composerKey("Bach"), LibraryBrowse.artistKey("Bach"))
        XCTAssertEqual(LibraryBrowse.composers(from: albums()).first { $0.name == "Bach" }?.key, LibraryBrowse.artistKey("Bach"))
        XCTAssertEqual(LibraryBrowse.composerKey("The Bach"), "bach")
        XCTAssertEqual(LibraryBrowse.composerNames("Bach / Mozart"), ["Bach", "Mozart"])
        XCTAssertEqual(LibraryBrowse.composerNames("Bach; Mozart"), ["Bach", "Mozart"])
        XCTAssertEqual(LibraryBrowse.composerNames(""), [])
    }

    func testAlbumsByComposer() {
        let albums = albums()
        XCTAssertEqual(LibraryBrowse.albums(by: "Mozart", from: albums).map(\.id), ["One", "Two"])
        XCTAssertEqual(LibraryBrowse.albums(by: "Bach", from: albums).map(\.id), ["One", "Three"])
        XCTAssertTrue(LibraryBrowse.albums(by: "Nobody", from: albums).isEmpty)
    }

    func testSearchFindsAComposer() {
        let albums = albums()
        let index = LibrarySearchIndex(albums: albums, artists: LibraryBrowse.artists(from: albums))
        XCTAssertEqual(index.find("Mozart").albums.map(\.id).sorted(), ["One", "Two"])
        XCTAssertFalse(index.find("Mozart").tracks.isEmpty)
    }

    func testAnIndexWithoutTheComposerFieldStillDecodes() throws {
        let track = LibraryTrack(path: "/lib/a.mp3", title: "A", composer: "Bach")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(track)) as? [String: Any])
        XCTAssertEqual(object["composer"] as? String, "Bach")
        object.removeValue(forKey: "composer")
        let data = try JSONSerialization.data(withJSONObject: object)
        let old = try JSONDecoder().decode(LibraryTrack.self, from: data)
        XCTAssertNil(old.composer)
    }
}
