import XCTest
import Foundation
@testable import TuneMenderCore

final class ListeningTests: XCTestCase {
    private func entry(_ path: String, _ title: String = "", id: UUID = UUID()) -> PlaylistEntry {
        PlaylistEntry(id: id, path: path, title: title, artist: "Artist", album: "Album", duration: 200_000)
    }

    func testTogglingAFavoritePutsItFirstAndTakesItOut() {
        var listening = Listening()
        let first = entry("/music/a.mp3", "A")
        let second = entry("/music/b.mp3", "B")

        XCTAssertFalse(listening.isFavorite(first.path))
        XCTAssertTrue(listening.toggleFavorite(first))
        XCTAssertTrue(listening.toggleFavorite(second))
        XCTAssertEqual(listening.favorites.map(\.path), [second.path, first.path])
        XCTAssertTrue(listening.isFavorite(first.path))

        XCTAssertFalse(listening.toggleFavorite(first))
        XCTAssertEqual(listening.favorites.map(\.path), [second.path])
        XCTAssertFalse(listening.isFavorite(first.path))

        listening.removeFavorite(path: second.path)
        XCTAssertTrue(listening.favorites.isEmpty)
        XCTAssertFalse(listening.isFavorite(second.path))
    }

    func testTwoListensOfTheSameTrackInARowAreOneLineWithTheLatestDate() {
        var listening = Listening()
        let track = entry("/music/a.mp3", "A")
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let second = Date(timeIntervalSince1970: 1_700_000_100)

        listening.played(track, at: first)
        listening.played(track, at: second)

        XCTAssertEqual(listening.history.count, 1)
        XCTAssertEqual(listening.history[0].date, second)
        XCTAssertEqual(listening.history[0].entry.id, track.id)
    }

    func testAThenBThenAAgainIsThreeLines() {
        var listening = Listening()
        let a = entry("/music/a.mp3", "A")
        let b = entry("/music/b.mp3", "B")

        listening.played(a, at: Date(timeIntervalSince1970: 1_700_000_000))
        listening.played(b, at: Date(timeIntervalSince1970: 1_700_000_100))
        let again = entry("/music/a.mp3", "A")
        listening.played(again, at: Date(timeIntervalSince1970: 1_700_000_200))

        XCTAssertEqual(listening.history.count, 3)
        XCTAssertEqual(listening.history.map(\.entry.path), [a.path, b.path, a.path])
        XCTAssertEqual(listening.history[0].entry.id, again.id)
        XCTAssertEqual(Set(listening.history.map(\.entry.id)).count, 3)
    }

    func testHistoryKeepsTheLastFiveHundred() {
        var listening = Listening()
        for index in 0..<(Listening.historyLimit + 20) {
            listening.played(entry("/music/\(index).mp3", "\(index)"), at: Date(timeIntervalSince1970: Double(index)))
        }

        XCTAssertEqual(listening.history.count, Listening.historyLimit)
        XCTAssertEqual(listening.history.first?.entry.path, "/music/519.mp3")
        XCTAssertEqual(listening.history.last?.entry.path, "/music/20.mp3")
    }

    func testRemoveAPlayAndClearTheHistory() {
        var listening = Listening()
        let first = entry("/music/a.mp3", "A")
        let second = entry("/music/b.mp3", "B")
        listening.played(first, at: Date(timeIntervalSince1970: 1_700_000_000))
        listening.played(second, at: Date(timeIntervalSince1970: 1_700_000_100))

        listening.removePlay(id: first.id)
        XCTAssertEqual(listening.history.map(\.entry.path), [second.path])

        listening.clearHistory()
        XCTAssertTrue(listening.history.isEmpty)
    }

    func testSaveAndLoadBringBothListsBack() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = folder.appendingPathComponent("listening.json")
        var listening = Listening()
        let favorite = entry("/music/a.mp3", "A")
        let other = entry("/music/b.mp3", "B")
        listening.toggleFavorite(favorite)
        listening.toggleFavorite(other)
        listening.played(favorite, at: Date(timeIntervalSince1970: 1_700_000_000))
        listening.played(other, at: Date(timeIntervalSince1970: 1_700_000_100))

        try listening.save(to: file)
        XCTAssertEqual(Listening.load(from: file), listening)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)
    }

    func testAnAbsentUnreadableOrOtherVersionFileIsEmptyAndLeftAlone() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = folder.appendingPathComponent("listening.json")

        XCTAssertEqual(Listening.load(from: file), Listening())

        try Data("not a listening file".utf8).write(to: file)
        XCTAssertEqual(Listening.load(from: file), Listening())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        try Data(#"{"version":2,"favorites":[],"history":[]}"#.utf8).write(to: file)
        XCTAssertEqual(Listening.load(from: file), Listening())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testTheListsAsPlaylistsHaveTheirOwnIdsAndKeepTheOrder() {
        var listening = Listening()
        let a = entry("/music/a.mp3", "A")
        let b = entry("/music/b.mp3", "B")
        listening.toggleFavorite(a)
        listening.toggleFavorite(b)
        listening.played(a, at: Date(timeIntervalSince1970: 1_700_000_000))
        listening.played(b, at: Date(timeIntervalSince1970: 1_700_000_100))

        let favorites = listening.favoritesList(named: "Favorites")
        XCTAssertEqual(favorites.id, Listening.favoritesID)
        XCTAssertEqual(favorites.name, "Favorites")
        XCTAssertEqual(favorites.entries.map(\.path), [b.path, a.path])

        let history = listening.historyList(named: "History")
        XCTAssertEqual(history.id, Listening.historyID)
        XCTAssertEqual(history.name, "History")
        XCTAssertEqual(history.entries.map(\.path), [b.path, a.path])
    }

    func testCountingAListen() {
        XCTAssertFalse(Listening.counts(heard: 119, of: 240))
        XCTAssertTrue(Listening.counts(heard: 120, of: 240))
        XCTAssertTrue(Listening.counts(heard: 240, of: 1000))
        XCTAssertFalse(Listening.counts(heard: 239, of: 1000))
        // An unknown length: half a minute.
        XCTAssertFalse(Listening.counts(heard: 29, of: 0))
        XCTAssertTrue(Listening.counts(heard: 30, of: 0))
        XCTAssertFalse(Listening.counts(heard: 29, of: -1))
        XCTAssertTrue(Listening.counts(heard: 30, of: -1))
    }
}
