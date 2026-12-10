import XCTest
@testable import TuneMenderCore

/// A generator that gives the same numbers at every run.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

final class PlaylistTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tm-playlists-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func track(_ path: String, _ title: String, artist: String = "A", album: String = "B", duration: Int = 200_000) -> LibraryTrack {
        LibraryTrack(path: path, title: title, artist: artist, album: album, duration: duration)
    }

    func testPlaylistsAreKeptAndReadAgain() throws {
        var store = PlaylistStore()
        let first = store.add(named: "Evening", entries: [PlaylistEntry(track("/m/a.mp3", "One")), PlaylistEntry(track("/m/b.mp3", "Two"))])
        store.add(named: "Morning")
        let file = folder.appendingPathComponent("playlists.json")
        try store.save(to: file)
        let read = PlaylistStore.load(from: file)
        XCTAssertEqual(read, store)
        XCTAssertEqual(read.playlists.first?.id, first.id)
        XCTAssertEqual(read.playlists.first?.entries.map(\.title), ["One", "Two"])
        XCTAssertEqual(read.playlists.first?.duration, 400_000)
    }

    func testAFileThatCannotBeReadIsPutAsideNotWrittenOver() throws {
        let file = folder.appendingPathComponent("playlists.json")
        try Data("{ not json".utf8).write(to: file)
        let read = PlaylistStore.load(from: file)
        XCTAssertTrue(read.playlists.isEmpty)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(left.count, 1)
        XCTAssertTrue(left[0].contains("unreadable"), "\(left)")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(left[0]), encoding: .utf8), "{ not json")
    }

    func testTwoPlaylistsNeverShareAName() {
        var store = PlaylistStore()
        let first = store.add(named: "Mix"), second = store.add(named: "mix"), third = store.add(named: "Mix")
        XCTAssertEqual([first.name, second.name, third.name], ["Mix", "mix 2", "Mix 3"])
        store.rename(second.id, to: "Mix")
        XCTAssertEqual(store.playlists[1].name, "Mix 2")
        // Its own name is free for itself.
        store.rename(first.id, to: "Mix")
        XCTAssertEqual(store.playlists[0].name, "Mix")
        XCTAssertEqual(store.add(named: "  ").name, "Playlist")
    }

    func testOrderRemovalAndCopy() {
        var store = PlaylistStore()
        let list = store.add(named: "L", entries: ["a", "b", "c", "d"].map { PlaylistEntry(track("/m/\($0).mp3", $0)) })
        store.move(in: list.id, from: 0, to: 3)
        XCTAssertEqual(store.playlists[0].entries.map(\.title), ["b", "c", "a", "d"])
        store.move(in: list.id, from: 3, to: 0)
        XCTAssertEqual(store.playlists[0].entries.map(\.title), ["d", "b", "c", "a"])
        store.removeEntries([store.playlists[0].entries[1].id], from: list.id)
        XCTAssertEqual(store.playlists[0].entries.map(\.title), ["d", "c", "a"])
        let copy = store.duplicate(list.id)
        XCTAssertEqual(copy?.name, "L 2")
        XCTAssertEqual(copy?.entries.map(\.title), ["d", "c", "a"])
        XCTAssertTrue(Set(copy!.entries.map(\.id)).isDisjoint(with: store.playlists[0].entries.map(\.id)))
        store.remove(list.id)
        XCTAssertEqual(store.playlists.map(\.name), ["L 2"])
    }

    func testACueEntryKeepsItsPlaceInTheFile() throws {
        let cue = CueTrack(index: 2, start: 60_000, end: 90_000)
        let track = LibraryTrack(path: "/m/a.flac", title: "Two", artist: "A", album: "B", duration: 30_000, cue: cue)
        let entry = PlaylistEntry(track)
        XCTAssertEqual(entry.cue, cue)
        XCTAssertEqual(entry.trackKey, track.id)
        XCTAssertEqual(entry.playbackMilliseconds, 30_000)
        let back = try JSONDecoder().decode(PlaylistEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(back, entry)
        // A file found again under another name is the same passage of the same file.
        XCTAssertEqual(PlaylistStore.resolve(entry, byPath: [:], all: [track])?.id, track.id)
        XCTAssertNil(PlaylistStore.resolve(entry, byPath: [:], all: []))
    }

    func testAMovedFileIsFoundByWhatItSaysAndAMissingOneIsKept() {
        let entry = PlaylistEntry(track("/old/one.mp3", "One"))
        let moved = track("/new/01 One.mp3", "One", duration: 200_900)
        let other = track("/new/two.mp3", "Two")
        let index = Dictionary(uniqueKeysWithValues: [moved, other].map { ($0.path, $0) })
        XCTAssertEqual(PlaylistStore.resolve(entry, byPath: index, all: [moved, other])?.path, "/new/01 One.mp3")
        // Two files say the same: none is taken for the other.
        let twin = track("/new/copy.mp3", "One")
        XCTAssertNil(PlaylistStore.resolve(entry, byPath: index, all: [moved, other, twin]))
        // Nothing says the same: the entry stays, shown as not found by whoever lists it.
        XCTAssertNil(PlaylistStore.resolve(entry, byPath: [:], all: [other]))
        // The file where it was wins over everything.
        let there = track("/old/one.mp3", "Renamed")
        XCTAssertEqual(PlaylistStore.resolve(entry, byPath: ["/old/one.mp3": there], all: [there, moved])?.title, "Renamed")
    }
}

final class PlayOrderTests: XCTestCase {
    func testStraightOrderEndsUnlessRepeated() {
        var order = PlayOrder(count: 3)
        XCTAssertEqual(order.next(after: 0, again: .off) { _ in true }, 1)
        XCTAssertNil(order.next(after: 2, again: .off) { _ in true })
        XCTAssertEqual(order.next(after: 2, again: .all) { _ in true }, 0)
        XCTAssertEqual(order.previous(before: 2) { _ in true }, 1)
        XCTAssertNil(order.previous(before: 0) { _ in true })
        XCTAssertTrue(order.hasNext(after: 2, again: .all) { _ in true })
        XCTAssertFalse(order.hasNext(after: 2, again: .off) { _ in true })
        // What cannot be played is stepped over.
        XCTAssertEqual(order.next(after: 0, again: .off) { $0 != 1 }, 2)
        XCTAssertNil(order.next(after: 0, again: .all) { _ in false })
    }

    func testEveryTrackIsPlayedOnceBeforeAnyComesBack() {
        var generator = Seeded(state: 7)
        var order = PlayOrder(count: 20, shuffled: true, first: 5, using: &generator)
        XCTAssertEqual(order.order.first, 5, "the track being played stays first")
        XCTAssertNotEqual(order.order, Array(0..<20))
        var played = [5], current = 5
        while let next = order.next(after: current, again: .off, using: &generator, playable: { _ in true }) { played.append(next); current = next }
        XCTAssertEqual(played.sorted(), Array(0..<20))
        // Repeated: a new round, which does not start with what has just been played.
        let again = order.next(after: current, again: .all, using: &generator) { _ in true }
        XCTAssertNotNil(again)
        XCTAssertNotEqual(again, current)
        XCTAssertEqual(order.order.sorted(), Array(0..<20))
    }

    func testPreviousAndNextAgreeWhenShuffled() {
        var generator = Seeded(state: 3)
        var order = PlayOrder(count: 8, shuffled: true, first: nil, using: &generator)
        let first = order.order[0]
        let second = order.next(after: first, again: .off, using: &generator) { _ in true }!
        XCTAssertEqual(order.previous(before: second) { _ in true }, first)
        order.straighten()
        XCTAssertEqual(order.order, Array(0..<8))
        XCTAssertFalse(order.shuffled)
    }

    func testOneTrackAndNone() {
        var one = PlayOrder(count: 1, shuffled: true)
        XCTAssertNil(one.next(after: 0, again: .off) { _ in true })
        XCTAssertEqual(one.next(after: 0, again: .all) { _ in true }, 0)
        var none = PlayOrder(count: 0, shuffled: true)
        XCTAssertNil(none.next(after: 0, again: .all) { _ in true })
        XCTAssertFalse(none.hasNext(after: 0, again: .all) { _ in true })
    }

    func testTheOrderFollowsTheListAsItChanges() {
        // Straight: whatever is done, the order is the list.
        var straight = PlayOrder(count: 3)
        straight.inserted(at: 1, count: 2, after: 0)
        XCTAssertEqual(straight.order, [0, 1, 2, 3, 4])
        straight.removed(at: 2)
        XCTAssertEqual(straight.order, [0, 1, 2, 3])
        straight.moved(from: 0, to: 4)
        XCTAssertEqual(straight.order, [0, 1, 2, 3])

        var generator = Seeded(state: 11)
        var order = PlayOrder(count: 5, shuffled: true, first: 2, using: &generator)
        // Played next: right after the current track, wherever it sits in the list.
        order.inserted(at: 3, count: 2, after: 2)
        XCTAssertEqual(Array(order.order.prefix(3)), [2, 3, 4])
        XCTAssertEqual(order.order.sorted(), Array(0..<7))
        // Added at the end: played last.
        order.inserted(at: 7, count: 1)
        XCTAssertEqual(order.order.last, 7)
        // Taken out: the others keep their turn.
        let before = order.order
        order.removed(at: 3)
        XCTAssertEqual(order.order, before.filter { $0 != 3 }.map { $0 > 3 ? $0 - 1 : $0 })
        // Moved in the list: each track keeps its turn under its new place.
        let turn = order.order
        order.moved(from: 0, to: 7)
        XCTAssertEqual(order.order, turn.map { $0 == 0 ? 6 : $0 - 1 })
    }

    func testMovingInAList() {
        XCTAssertEqual(PlayOrder.moved(["a", "b", "c"], from: 0, to: 2), ["b", "a", "c"])
        XCTAssertEqual(PlayOrder.moved(["a", "b", "c"], from: 2, to: 0), ["c", "a", "b"])
        XCTAssertEqual(PlayOrder.moved(["a", "b", "c"], from: 1, to: 1), ["a", "b", "c"])
        XCTAssertEqual(PlayOrder.moved(["a", "b", "c"], from: 1, to: 2), ["a", "b", "c"])
        XCTAssertEqual(PlayOrder.moved(["a", "b", "c"], from: 5, to: 0), ["a", "b", "c"])
    }
}
