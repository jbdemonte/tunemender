import XCTest
@testable import TuneMenderCore

final class PlayQueueTests: XCTestCase {
    private func tracks(_ names: [String]) -> [Track] {
        names.map { LibraryTrack(path: "/music/" + $0 + ".mp3", title: $0).asTrack! }
    }

    func testInsertBeforeAtAndAfterCurrent() {
        for shuffle in [false, true] {
            for at in [0, 1, 2, 3] {
                var queue = PlayQueue(tracks(["A", "B", "C"]), first: 1, shuffled: shuffle)
                let playing = queue.currentID, old = queue.ids
                let planned = queue.next(repeatAll: false)?.id
                queue.insert(tracks(["B", "D"]), at: at)
                XCTAssertEqual(queue.currentID, playing)
                XCTAssertEqual(queue.tracks[queue.index].title, "B")
                XCTAssertEqual(queue.ids.filter(Set(old).contains), old)
                XCTAssertEqual(Set(queue.ids).count, 5)
                XCTAssertEqual(queue.tracks[at + 1].title, "D")
                XCTAssertEqual(queue.next(repeatAll: false)?.id, !shuffle && at == 2 ? queue.ids[at] : planned)
            }
        }
    }

    func testNoncontiguousMovePreservesSecondOccurrenceAndReconcilesScheduledNext() throws {
        for shuffle in [false, true] {
            var queue = PlayQueue(tracks(["same", "x", "same", "y", "z"]), first: 2, shuffled: shuffle)
            let ids = queue.ids, playing = queue.currentID
            let draw = queue.order.order.map { ids[$0] }
            let scheduled = try XCTUnwrap(queue.next(repeatAll: false))
            queue.move(IndexSet([0, 2]), to: 4)
            XCTAssertEqual(queue.ids, [ids[1], ids[3], ids[0], ids[2], ids[4]])
            XCTAssertEqual(queue.currentID, playing)
            let next = try XCTUnwrap(queue.next(repeatAll: false))
            if shuffle {
                XCTAssertEqual(queue.order.order.map { queue.ids[$0] }, draw)
                XCTAssertEqual(next.id, scheduled.id)
            } else {
                XCTAssertEqual(scheduled.id, ids[3])
                XCTAssertEqual(next.id, ids[4])
            }
            queue.advance(to: next)
            XCTAssertEqual(queue.currentID, next.id)
        }
    }

    func testRemovalSkipsAllSelectedAndPreservesPlaybackIntent() {
        for shuffle in [false, true] {
            for playing in [false, true] {
                var queue = PlayQueue(tracks(["a", "b", "c", "a", "d"]), shuffled: shuffle)
                let draw = queue.order.order, expected = queue.ids[draw[3]]
                queue.select(draw[1])
                XCTAssertEqual(queue.remove(IndexSet([draw[1], draw[2]]), playing: playing), playing ? .play : .prepare)
                XCTAssertEqual(queue.currentID, expected)
                XCTAssertEqual(queue.remove(IndexSet(queue.tracks.indices), playing: playing), .stop)
                XCTAssertNil(queue.currentID)
            }
        }
    }

    func testEmptyInsertPlayNextAndBothClearModes() {
        for shuffle in [false, true] {
            var queue = PlayQueue(shuffled: shuffle)
            queue.insert(tracks(["a", "a", "b"]), at: 0)
            XCTAssertEqual(queue.index, 0)
            let first = queue.currentID
            queue.insert(tracks(["x", "y"]), at: 1, playNext: true)
            XCTAssertEqual(queue.next(repeatAll: false)?.id, queue.ids[1])
            XCTAssertEqual(queue.clear(keepCurrent: true), .unchanged)
            XCTAssertEqual(queue.ids.count, 1)
            XCTAssertEqual(queue.currentID, first)
            XCTAssertEqual(queue.clear(keepCurrent: false), .stop)
        }
    }

    func testRemovingLastPlayableRespectsRepeatAndPreviousDraw() {
        for shuffle in [false, true] {
            for repeating in [false, true] {
                var queue = PlayQueue(tracks(["a", "b", "c", "d"]), shuffled: shuffle)
                let last = queue.order.order.last!
                queue.select(last)
                let expected = queue.next(repeatAll: repeating)?.id ?? queue.ids[queue.order.order[0]]
                XCTAssertEqual(queue.remove(IndexSet(integer: last), playing: true, repeatAll: repeating), repeating ? .play : .prepare)
                XCTAssertEqual(queue.currentID, expected)
                XCTAssertEqual(queue.tracks.count, 3)
            }
        }
    }

    func testScheduledRepeatRoundSurvivesReorderAndIsAdoptedOnce() throws {
        var queue = PlayQueue(tracks(["a", "b", "c", "d", "e"]), shuffled: true)
        queue.select(queue.order.order.last!)
        let planned = try XCTUnwrap(queue.next(repeatAll: true)).id
        queue.move(IndexSet([0, 3]), to: 5)
        let updated = try XCTUnwrap(queue.next(repeatAll: true))
        XCTAssertEqual(planned, updated.id)
        queue.advance(to: updated)
        XCTAssertEqual(queue.currentID, planned)
        XCTAssertEqual(queue.index, queue.order.order.first)
    }
}
