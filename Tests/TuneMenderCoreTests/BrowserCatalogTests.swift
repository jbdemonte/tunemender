import XCTest
@testable import TuneMenderCore

final class BrowserCatalogTests: XCTestCase {
    func testArtistGridIncludesWholeGuestAlbumsWhileBoothListsOnlyGuestTracks() throws {
        let home = LibraryTrack(path: "/home/1.mp3", title: "Home", artist: "Nina", album: "Zoo", genre: "Jazz")
        let guest = LibraryTrack(path: "/set/2.mp3", title: "Guest", artist: "Nina", album: "A Set", trackNumber: "2", compilation: true, genre: "Rock")
        let other = LibraryTrack(path: "/set/1.mp3", title: "Other", artist: "Max", album: "A Set", trackNumber: "1", compilation: true, genre: "Rock")
        let catalog = BrowserCatalog()
        catalog.tracks = [home, guest, other]
        var albums = LibraryGrouper.albums(from: catalog.tracks)
        Genres.assign(&albums)
        catalog.albums = albums.sorted { $0.title > $1.title }
        catalog.artists = LibraryBrowse.artists(from: albums)
        let artist = try XCTUnwrap(catalog.groups(in: .artists).first { $0.name == "Nina" })
        let grid = catalog.albums(in: .artists, group: artist.id, orderedByTitle: true)
        XCTAssertEqual(grid.map(\.title), ["A Set", "Zoo"])
        XCTAssertEqual(grid.first?.tracks.map(\.path), [other.path, guest.path])
        XCTAssertEqual(catalog.tracks(in: .artists, group: artist.id).map(\.path), [home.path, guest.path])
        XCTAssertEqual(catalog.groups(in: .genres).map(\.name), ["Rock", "Jazz"])
        XCTAssertEqual(catalog.albums(in: .genres, group: "Jazz", orderedByTitle: true).map(\.title), ["Zoo"])
        XCTAssertEqual(catalog.tracks(in: .genres, group: "Rock").map(\.path), [other.path, guest.path])
    }

    func testPlaylistRowsKeepOrderAndOccurrenceIDsAcrossMovesAndUnavailableFiles() {
        var track = LibraryTrack(path: "/new/nina.mp3", title: "Song", artist: "Nina", album: "Live")
        let second = LibraryTrack(path: "/new/other.mp3", title: "Other")
        let catalog = BrowserCatalog()
        catalog.tracks = [second, track]
        track.path = "/old/nina.mp3"
        let first = PlaylistEntry(track), repeatTrack = PlaylistEntry(track), middle = PlaylistEntry(second)
        let missing = PlaylistEntry(path: "/gone.mp3")
        var playlist = Playlist(name: "Set", entries: [first, missing, middle, repeatTrack])
        let id = playlist.id.uuidString
        catalog.playlists = [playlist]
        XCTAssertEqual(catalog.groups(in: .playlists).map(\.id), [id])
        XCTAssertEqual(catalog.playlistRows(id).missing, 1)
        XCTAssertEqual(catalog.playlistRows(id).rows.map(\.id), [first, middle, repeatTrack].map { $0.id.uuidString })
        let pool = catalog.tracks(in: .playlists, group: id)
        XCTAssertEqual(pool.map(\.path), ["/new/nina.mp3", second.path, "/new/nina.mp3"])
        XCTAssertEqual(catalog.matching(pool, words: []).map(\.path), ["/new/nina.mp3", second.path])
        playlist.entries.swapAt(0, 3)
        catalog.playlists = [playlist]
        XCTAssertEqual(catalog.playlistRows(id).rows.first?.id, repeatTrack.id.uuidString)
        catalog.tracks = [second]
        XCTAssertEqual(catalog.playlistRows(id).rows.map(\.id), [middle.id.uuidString])
        catalog.tracks = []
        XCTAssertEqual(catalog.playlistRows(id).missing, 4)
        XCTAssertTrue(catalog.playlistRows(id).rows.isEmpty)
    }

    func testFoldedSearchUsesAllWordsAndUpdatesWhenTracksChange() {
        let catalog = BrowserCatalog()
        var track = LibraryTrack(path: "/set/disc.mp3", title: "Été", artist: "Nina", album: "Soir")
        catalog.tracks = [track, track]
        func hits(_ text: String) -> [String] {
            catalog.matching(catalog.tracks, words: BrowserCatalog.plain(text).split(separator: " ")).map(\.path)
        }
        XCTAssertEqual(hits("soir ETE disc NÍNA"), [track.path])
        track.title = "Hiver"
        catalog.tracks = [track]
        XCTAssertEqual(hits("été"), [])
        XCTAssertEqual(hits("HIVER disc"), [track.path])
    }

    func testLongPlaylistAndAlbumRemainCompleteWhenTheTableIsLimited() throws {
        let catalog = BrowserCatalog()
        catalog.tracks = (0...BrowserCatalog.rowLimit).map {
            LibraryTrack(path: "/music/\($0).mp3", title: "Track \($0)", artist: "Artist", album: "Long")
        }
        catalog.albums = LibraryGrouper.albums(from: catalog.tracks)
        let album = try XCTUnwrap(catalog.albums.first)
        let list = Playlist(name: "Long", entries: catalog.tracks.map(PlaylistEntry.init))
        catalog.playlists = [list]
        XCTAssertEqual(catalog.playlistRows(list.id.uuidString).rows.count, 1501)
        XCTAssertEqual(catalog.tracks(in: .albums, group: album.id).count, 1501)
        XCTAssertEqual(catalog.matching(catalog.tracks, words: [], limit: BrowserCatalog.rowLimit).count, 1500)
    }
}
