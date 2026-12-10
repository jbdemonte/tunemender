import XCTest
import Foundation
@testable import TuneMenderCore

final class ResumeStoreTests: XCTestCase {
    // MARK: The rules

    func testOnlyTracksOfTwentyMinutesAreResumed() {
        XCTAssertFalse(ResumeStore.shouldKeep(duration: 20 * 60 - 0.5))
        XCTAssertTrue(ResumeStore.shouldKeep(duration: 20 * 60))
        XCTAssertTrue(ResumeStore.shouldKeep(duration: 3_600))
        XCTAssertFalse(ResumeStore.shouldKeep(duration: .infinity))
        XCTAssertFalse(ResumeStore.shouldKeep(duration: .nan))
    }

    func testThePlaceToStoreIsNotNearEitherEnd() {
        let duration = 30 * 60.0
        XCTAssertNil(ResumeStore.place(toStore: 59.9, duration: duration))
        XCTAssertEqual(ResumeStore.place(toStore: 60, duration: duration) ?? 0, 60, accuracy: 1e-12)
        XCTAssertEqual(ResumeStore.place(toStore: 900, duration: duration) ?? 0, 900, accuracy: 1e-12)
        XCTAssertNil(ResumeStore.place(toStore: duration - 30, duration: duration))
        XCTAssertEqual(ResumeStore.place(toStore: duration - 30.1, duration: duration) ?? 0, duration - 30.1, accuracy: 1e-9)
        // A short track is never kept, however far into it the listener is.
        XCTAssertNil(ResumeStore.place(toStore: 300, duration: 19 * 60))
    }

    func testThePlaceToResumeIsFiveSecondsEarlier() {
        XCTAssertEqual(ResumeStore.place(toResume: 900), 895, accuracy: 1e-12)
        XCTAssertEqual(ResumeStore.place(toResume: 3), 0, accuracy: 1e-12)
        XCTAssertEqual(ResumeStore.place(toResume: 1_800, duration: 1_700), 1_695, accuracy: 1e-12)
        XCTAssertEqual(ResumeStore.place(toResume: Double.nan), 0, accuracy: 1e-12)
    }

    // MARK: The store

    func testPlacesGoRoundTheFile() throws {
        let scratch = Scratch()
        let file = ResumeStore.file(in: scratch.url)
        XCTAssertEqual(file.lastPathComponent, "resume.json")
        let store = ResumeStore(file: file)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        store.remember(1_234.5, for: "/Music/long.mp3|1234|1700000000", at: date)
        store.flush()

        let again = ResumeStore(file: file)
        let entry = try XCTUnwrap(again.place(for: "/Music/long.mp3|1234|1700000000"))
        XCTAssertEqual(entry.seconds, 1_234.5, accuracy: 1e-12)
        XCTAssertEqual(entry.date, date)
    }

    func testRememberingAPlaceNearAnEndForgetsIt() throws {
        let scratch = Scratch()
        let file = ResumeStore.file(in: scratch.url)
        let store = ResumeStore(file: file)
        let key = "/Music/long.mp3|1234|1700000000"
        XCTAssertEqual(store.remember(position: 300, duration: 1_800, for: key) ?? 0, 300, accuracy: 1e-12)
        XCTAssertNotNil(store.place(for: key))
        XCTAssertNil(store.remember(position: 1_790, duration: 1_800, for: key))
        XCTAssertNil(store.place(for: key))
    }

    func testTheOldestPlacesLeaveAtTheLimit() {
        let scratch = Scratch()
        let file = ResumeStore.file(in: scratch.url)
        let store = ResumeStore(file: file)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0...ResumeStore.limit {
            store.remember(Double(index), for: "key-\(index)", at: start.addingTimeInterval(Double(index)))
        }
        XCTAssertEqual(store.count, ResumeStore.limit)
        XCTAssertNil(store.place(for: "key-0"))
        XCTAssertNotNil(store.place(for: "key-1"))
        XCTAssertNotNil(store.place(for: "key-\(ResumeStore.limit)"))
    }

    func testOneDamagedPlaceDoesNotLoseTheOthers() throws {
        let scratch = Scratch()
        let file = ResumeStore.file(in: scratch.url)
        let text = #"{"good":{"seconds":123.5,"date":700000000},"bad":"no place","other":{"seconds":42,"date":700000001}}"#
        try Data(text.utf8).write(to: file)
        let store = ResumeStore(file: file)
        XCTAssertEqual(store.place(for: "good")?.seconds ?? 0, 123.5, accuracy: 1e-12)
        XCTAssertEqual(store.place(for: "other")?.seconds ?? 0, 42, accuracy: 1e-12)
        XCTAssertNil(store.place(for: "bad"))

        try Data("not json at all".utf8).write(to: file)
        let broken = ResumeStore(file: file)
        XCTAssertEqual(broken.count, 0)
        broken.remember(100, for: "after")
        broken.flush()
        XCTAssertEqual(ResumeStore(file: file).place(for: "after")?.seconds ?? 0, 100, accuracy: 1e-12)
    }
}
