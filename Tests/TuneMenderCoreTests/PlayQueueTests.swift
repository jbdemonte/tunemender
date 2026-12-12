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

    func testCanPlayAcceptsAFileOpenedOnlyToBePlayed() throws {
        let ogg = try XCTUnwrap(LibraryTrack(path: "/music/a.ogg").asTrack)
        XCTAssertFalse(PlayQueue.canPlay(ogg))
        let wav = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.wav")))
        XCTAssertTrue(PlayQueue.canPlay(wav))
    }

    func testCanPlayOggWhenFfmpegDecodesIt() throws {
        defer { PlayQueue.decodesOgg = false }
        let ogg = try XCTUnwrap(LibraryTrack(path: "/music/a.ogg").asTrack)
        PlayQueue.decodesOgg = false
        XCTAssertFalse(PlayQueue.canPlay(ogg))
        PlayQueue.decodesOgg = true
        XCTAssertTrue(PlayQueue.canPlay(ogg))
        // A file opened only to be played still needs no decoder of ours.
        let wav = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/a.wav")))
        XCTAssertTrue(PlayQueue.canPlay(wav))
    }

    func testArrangeReversesAndKeepsTheCurrentOccurrence() {
        for shuffle in [false, true] {
            var queue = PlayQueue(tracks(["a", "b", "c", "d"]), first: 2, shuffled: shuffle)
            let oldIDs = queue.ids
            let playing = queue.currentID
            queue.arrange([3, 2, 1, 0])
            XCTAssertEqual(queue.tracks.map(\.title), ["d", "c", "b", "a"])
            XCTAssertEqual(queue.index, 1)
            XCTAssertEqual(queue.currentID, playing)
            // Identities follow their tracks: the one that was current (old place 2) is now at
            // place 1, and the whole set is the same.
            XCTAssertEqual(queue.ids[1], oldIDs[2])
            XCTAssertEqual(Set(queue.ids), Set(oldIDs))
            // The same file twice: the occurrence being played is the one kept current, and it is
            // the one that moved with its track.
            var doubled = PlayQueue(tracks(["same", "x", "same", "y"]), first: 2, shuffled: shuffle)
            let sameIDs = doubled.ids
            let samePlaying = doubled.currentID
            doubled.arrange([2, 0, 3, 1])
            XCTAssertEqual(doubled.tracks.map(\.title), ["same", "same", "y", "x"])
            XCTAssertEqual(doubled.index, 0)
            XCTAssertEqual(doubled.currentID, samePlaying)
            XCTAssertEqual(doubled.ids, [sameIDs[2], sameIDs[0], sameIDs[3], sameIDs[1]])
        }
    }

    func testArrangeKeepsTheShuffleOrderConsistent() {
        for shuffle in [false, true] {
            var queue = PlayQueue(tracks(["a", "b", "c", "d", "e"]), first: 1, shuffled: shuffle)
            let draw = queue.order.order.map { queue.ids[$0] }
            let scheduled = queue.next(repeatAll: false)?.id
            queue.arrange([4, 3, 2, 1, 0])
            XCTAssertEqual(queue.tracks.map(\.title), ["e", "d", "c", "b", "a"])
            XCTAssertEqual(queue.index, 3)
            if shuffle {
                // The draw keeps naming the same occurrences, in the same order.
                XCTAssertEqual(queue.order.order.map { queue.ids[$0] }, draw)
                XCTAssertEqual(queue.next(repeatAll: false)?.id, scheduled)
            } else {
                // Straight: the order is the list itself, so it reversed with it.
                XCTAssertEqual(queue.order.order, [0, 1, 2, 3, 4])
            }
        }
    }

    func testArrangeIgnoresAnythingThatIsNotAPermutation() {
        for shuffle in [false, true] {
            var queue = PlayQueue(tracks(["a", "b", "c", "d"]), first: 2, shuffled: shuffle)
            let titles = queue.tracks.map(\.title)
            let ids = queue.ids
            let order = queue.order.order
            // The wrong count.
            queue.arrange([3, 2, 1])
            queue.arrange([3, 2, 1, 0, 0])
            // A duplicate index (and with it a missing one).
            queue.arrange([0, 0, 2, 3])
            // Out of range.
            queue.arrange([0, 1, 2, 4])
            queue.arrange([0, 1, 2, -1])
            XCTAssertEqual(queue.tracks.map(\.title), titles)
            XCTAssertEqual(queue.ids, ids)
            XCTAssertEqual(queue.index, 2)
            XCTAssertEqual(queue.order.order, order)
            // An empty queue arranges only an empty list.
            var empty = PlayQueue(shuffled: shuffle)
            empty.arrange([0])
            XCTAssertTrue(empty.tracks.isEmpty)
            empty.arrange([])
            XCTAssertTrue(empty.tracks.isEmpty)
            XCTAssertEqual(empty.index, 0)
        }
    }

    func testRefreshUpdatesEveryOccurrenceKeepingIdentifiersOrderAndIndex() throws {
        let same = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/same.mp3")))
        let other = try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/other.mp3")))
        var queue = PlayQueue([same, other, same], first: 2)
        let ids = queue.ids, order = queue.order.order, index = queue.index

        let refreshed = OpenedFiles.enriched(same, title: "Title", artist: "Artist", album: nil,
                                             lengthMilliseconds: 12_000, fileSize: 999)
        queue.refresh(refreshed)
        XCTAssertEqual(queue.ids, ids)
        XCTAssertEqual(queue.order.order, order)
        XCTAssertEqual(queue.index, index)
        let occurrences = queue.tracks.filter { $0.url == same.url }
        XCTAssertEqual(occurrences.count, 2)
        XCTAssertTrue(occurrences.allSatisfy {
            $0.title == "Title" && $0.artist == "Artist" && $0.lengthMilliseconds == 12_000 && $0.fileSize == 999
        })
        XCTAssertEqual(queue.tracks[1].title, "other")
        XCTAssertEqual(queue.tracks[1].lengthMilliseconds, 0)

        // A file the queue does not hold changes nothing.
        let before = queue.tracks.map(\.title)
        let absent = OpenedFiles.enriched(try XCTUnwrap(OpenedFiles.placeholder(URL(fileURLWithPath: "/music/absent.mp3"))),
                                          title: "Absent", artist: nil, album: nil, lengthMilliseconds: nil, fileSize: nil)
        queue.refresh(absent)
        XCTAssertEqual(queue.tracks.map(\.title), before)
        XCTAssertEqual(queue.ids, ids)
        XCTAssertEqual(queue.index, index)
    }
}
