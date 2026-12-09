import XCTest
import Foundation
@testable import TuneMenderCore

final class UndoTests: XCTestCase {
    // MARK: The stack

    func testUndoAndRedoWalkTheStackInOrder() {
        var stack = UndoStack<String>()
        for step in ["one", "two", "three"] { stack.push(step) }

        XCTAssertTrue(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.popUndo(), "three")
        XCTAssertEqual(stack.popUndo(), "two")
        XCTAssertTrue(stack.canRedo)
        XCTAssertEqual(stack.popRedo(), "two")
        XCTAssertEqual(stack.popRedo(), "three")
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.undone, [])
    }

    func testANewStepForgetsWhatCouldBeRedone() {
        var stack = UndoStack<Int>()
        stack.push(1)
        stack.push(2)
        XCTAssertEqual(stack.popUndo(), 2)
        XCTAssertEqual(stack.undone, [2])

        stack.push(3)
        XCTAssertEqual(stack.done, [1, 3])
        XCTAssertEqual(stack.undone, [])
        XCTAssertFalse(stack.canRedo)
    }

    func testTheOldestStepIsForgottenBeyondTheLimit() {
        var stack = UndoStack<Int>()
        for step in 0..<51 { stack.push(step) }

        XCTAssertEqual(stack.limit, 50)
        XCTAssertEqual(stack.done.count, 50)
        XCTAssertEqual(stack.done.first, 1)
        XCTAssertEqual(stack.done.last, 50)
    }

    func testForgetLeavesNeitherSideAlone() {
        var stack = UndoStack<Int>()
        for step in [1, 2, 3, 4] { stack.push(step) }
        XCTAssertEqual(stack.popUndo(), 4)
        XCTAssertEqual(stack.popUndo(), 3)

        stack.forget { $0 % 2 == 0 }
        XCTAssertEqual(stack.done, [1])
        XCTAssertEqual(stack.undone, [3])
    }

    func testPoppingAnEmptyStackGivesNothing() {
        var stack = UndoStack<Int>()
        XCTAssertNil(stack.popUndo())
        XCTAssertNil(stack.popRedo())
        XCTAssertFalse(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
    }

    // MARK: The queue put back

    private func tracks(_ names: [String]) -> [Track] {
        names.map { LibraryTrack(path: "/music/" + $0 + ".mp3", title: $0).asTrack! }
    }

    private func made(_ names: [String], first: Int = 0, shuffled: Bool = false) -> PlayQueue {
        PlayQueue(tracks(names), first: first, shuffled: shuffled)
    }

    func testRestoringAfterRemovingAnotherTrackKeepsTheCurrentOccurrence() {
        var queue = made(["A", "B", "C"], first: 1)
        let before = queue
        XCTAssertEqual(queue.remove(IndexSet(integer: 0), playing: true), .unchanged)

        XCTAssertEqual(queue.restore(before, playing: true), .unchanged)
        XCTAssertEqual(queue.tracks.map(\.title), before.tracks.map(\.title))
        XCTAssertEqual(queue.ids, before.ids)
        XCTAssertEqual(queue.index, 1)
        XCTAssertEqual(queue.currentID, before.currentID)
    }

    func testRestoringAfterClearingTheRestKeepsTheCurrentOccurrence() {
        var queue = made(["A", "B", "C", "D"], first: 2)
        let before = queue
        XCTAssertEqual(queue.clear(keepCurrent: true), .unchanged)
        XCTAssertEqual(queue.tracks.map(\.title), ["C"])

        XCTAssertEqual(queue.restore(before, playing: true), .unchanged)
        XCTAssertEqual(queue.tracks.map(\.title), before.tracks.map(\.title))
        XCTAssertEqual(queue.ids, before.ids)
        XCTAssertEqual(queue.index, 2)
        XCTAssertEqual(queue.currentID, before.currentID)
    }

    func testRestoringAnEmptiedQueueBringsItBackPrepared() {
        var queue = made(["A", "B", "C"], first: 1)
        let before = queue
        XCTAssertEqual(queue.remove(IndexSet(queue.tracks.indices), playing: true), .stop)
        XCTAssertTrue(queue.tracks.isEmpty)
        XCTAssertNil(queue.currentID)

        XCTAssertEqual(queue.restore(before, playing: true), .prepare)
        XCTAssertEqual(queue.tracks.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(queue.ids, before.ids)
        XCTAssertEqual(queue.index, 1)
        XCTAssertEqual(queue.currentID, before.currentID)
    }

    func testRestoringAfterAnInsertFollowsTheNextOccurrenceStillThere() {
        var queue = made(["A", "B", "C", "D"], first: 1)
        let before = queue
        queue.insert(tracks(["X", "Y"]), at: 2, playNext: true)
        queue.select(2)
        XCTAssertEqual(queue.currentID, queue.ids[2])

        for playing in [false, true] {
            var restored = queue
            XCTAssertEqual(restored.restore(before, playing: playing), playing ? .play : .prepare)
            XCTAssertEqual(restored.tracks.map(\.title), ["A", "B", "C", "D"])
            XCTAssertEqual(restored.ids, before.ids)
            // The first occurrence that followed the inserted one and is there is C.
            XCTAssertEqual(restored.index, 2)
            XCTAssertEqual(restored.currentID, before.ids[2])
        }
    }

    func testRestoringAfterAMoveBringsTheOrderBack() {
        var queue = made(["A", "B", "C", "D"], first: 1)
        let before = queue
        queue.move(IndexSet(integer: 0), to: 3)
        XCTAssertNotEqual(queue.tracks.map(\.title), before.tracks.map(\.title))

        XCTAssertEqual(queue.restore(before, playing: true), .unchanged)
        XCTAssertEqual(queue.tracks.map(\.title), before.tracks.map(\.title))
        XCTAssertEqual(queue.ids, before.ids)
        XCTAssertEqual(queue.index, 1)
        XCTAssertEqual(queue.currentID, before.currentID)
    }

    func testRestoringKeepsTheShuffleSettingOfTheMoment() {
        var queue = made(["A", "B", "C", "D", "E"], first: 2, shuffled: true)
        let before = queue
        queue.setShuffle(false)
        XCTAssertFalse(queue.order.shuffled)

        XCTAssertEqual(queue.restore(before, playing: true), .unchanged)
        XCTAssertFalse(queue.order.shuffled)
        XCTAssertEqual(queue.order.order.count, 5)
        XCTAssertEqual(Set(queue.order.order), Set(0..<5))
        XCTAssertEqual(queue.index, 2)
        XCTAssertEqual(queue.currentID, before.currentID)
    }

    // MARK: The favorites and the history

    private func entry(_ path: String, _ title: String = "") -> PlaylistEntry {
        PlaylistEntry(path: path, title: title, artist: "Artist", album: "Album", duration: 200_000)
    }

    func testAFavoriteGoesBackToItsPlaceAndNeverTwice() {
        var listening = Listening()
        let a = entry("/music/a.mp3", "A")
        let b = entry("/music/b.mp3", "B")
        let c = entry("/music/c.mp3", "C")
        listening.toggleFavorite(a)
        listening.toggleFavorite(b)
        listening.toggleFavorite(c)
        XCTAssertEqual(listening.favorites.map(\.path), [c.path, b.path, a.path])

        listening.removeFavorite(path: b.path)
        XCTAssertEqual(listening.favorites.map(\.path), [c.path, a.path])
        listening.insertFavorite(b, at: 1)
        XCTAssertEqual(listening.favorites.map(\.path), [c.path, b.path, a.path])

        // Already a favorite: nothing changes, wherever it is asked to go.
        listening.insertFavorite(b, at: 0)
        XCTAssertEqual(listening.favorites.map(\.path), [c.path, b.path, a.path])

        let first = entry("/music/first.mp3")
        listening.insertFavorite(first, at: -5)
        XCTAssertEqual(listening.favorites.first?.path, first.path)
        let last = entry("/music/last.mp3")
        listening.insertFavorite(last, at: 99)
        XCTAssertEqual(listening.favorites.last?.path, last.path)
        XCTAssertEqual(listening.favorites.count, 5)
    }

    func testAListenGoesBackToItsPlaceAndNeverTwice() {
        var listening = Listening()
        let a = entry("/music/a.mp3", "A")
        let b = entry("/music/b.mp3", "B")
        let c = entry("/music/c.mp3", "C")
        listening.played(a, at: Date(timeIntervalSince1970: 3_000))
        listening.played(b, at: Date(timeIntervalSince1970: 2_000))
        listening.played(c, at: Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(listening.history.map(\.entry.path), [c.path, b.path, a.path])

        let play = listening.history[1]
        listening.removePlay(id: b.id)
        XCTAssertEqual(listening.history.map(\.entry.path), [c.path, a.path])
        listening.insertPlay(play, at: 1)
        XCTAssertEqual(listening.history.map(\.entry.path), [c.path, b.path, a.path])

        // A listen of the same entry is already there: nothing changes.
        listening.insertPlay(play, at: 0)
        XCTAssertEqual(listening.history.map(\.entry.path), [c.path, b.path, a.path])
        XCTAssertEqual(listening.history.count, 3)

        let oldest = Listening.Play(entry: entry("/music/oldest.mp3"), date: Date(timeIntervalSince1970: 0))
        listening.insertPlay(oldest, at: -1)
        XCTAssertEqual(listening.history.first?.entry.path, oldest.entry.path)
        let newest = Listening.Play(entry: entry("/music/newest.mp3"), date: Date(timeIntervalSince1970: 9_000))
        listening.insertPlay(newest, at: 99)
        XCTAssertEqual(listening.history.last?.entry.path, newest.entry.path)
        XCTAssertEqual(listening.history.count, 5)
    }
}
