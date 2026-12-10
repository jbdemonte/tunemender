import XCTest
@testable import TuneMenderCore

final class BoothTrackFileTests: XCTestCase {
    private func track(path: String = "/Music/one.mp3") -> LibraryTrack {
        LibraryTrack(path: path, size: 1_234, modified: 1_700_000_000.9)
    }

    // MARK: The sheet

    func testARecordGoesRoundTheFileWithAllItsFields() throws {
        var record = BoothTrackFile()
        record.grid = BeatGrid(bpm: 128, first: 0.125)
        record.beatChecked = true
        record.key = KeyFinder.Result(key: MusicalKey(9, minor: true), confidence: 0.72)
        record.gainDB = -4.5
        record.cue = 12.25
        record.marks[2] = BoothTrackFile.Mark(31.5, name: "Break")
        record.loop = BoothTrackFile.Loop(start: 64, beats: 8)
        record.note = "Peak time"
        record.colour = 4

        let data = try JSONEncoder().encode(record)
        let read = try JSONDecoder().decode(BoothTrackFile.self, from: data)
        XCTAssertEqual(read, record)
    }

    func testTheSameKeyAsTheTempoCacheHasAlwaysUsed() {
        XCTAssertEqual(BoothTrackFile.id(track()), "/Music/one.mp3|1234|1700000000")
    }

    // MARK: Bounds

    func testThePromisedLimitsAreKept() {
        var record = BoothTrackFile()
        record.note = "one\ntwo\nthree"
        record.colour = 9
        record.gainDB = 40
        record.cue = -2
        record.loop = BoothTrackFile.Loop(start: 10, beats: 99)
        record.marks = (0..<12).map { BoothTrackFile.Mark(Double($0), name: "a mark whose name is far too long") as BoothTrackFile.Mark? }
        record.normalize()

        XCTAssertEqual(record.note, "one two three")
        XCTAssertEqual(record.colour, 6)
        XCTAssertEqual(record.gainDB, 12)
        XCTAssertEqual(record.cue, 0)
        XCTAssertEqual(record.loop?.beats, 32)
        XCTAssertEqual(record.marks.count, 8)
        XCTAssertEqual(record.marks[7]?.name.count, 24)

        record.note = String(repeating: "x", count: 100)
        record.colour = -3
        record.gainDB = -40
        record.cue = .nan
        record.loop = BoothTrackFile.Loop(start: -1, beats: 4)
        record.normalize()
        XCTAssertEqual(record.note.count, 80)
        XCTAssertEqual(record.colour, 0)
        XCTAssertEqual(record.gainDB, -12)
        XCTAssertNil(record.cue)
        XCTAssertNil(record.loop)
    }

    func testAnUnknownKeyStaysAnAnswer() throws {
        var record = BoothTrackFile()
        record.key = KeyFinder.Result(key: nil, confidence: 0.02)
        let read = try JSONDecoder().decode(BoothTrackFile.self, from: JSONEncoder().encode(record))
        XCTAssertNotNil(read.key)
        XCTAssertNil(read.key?.key)
    }

    // MARK: The store

    func testALegacyBeatsFileIsReadWithoutLosingItsTempos() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("beats.json")
        let legacy = #"{"\/Music\/one.mp3|1234|1700000000":{"bpm":128,"first":0.25}}"#
        try Data(legacy.utf8).write(to: file)

        let store = BoothTrackStore(file: file)
        let key = BoothTrackFile.id(track())
        let sheet = try XCTUnwrap(store.record(key))
        XCTAssertEqual(sheet.grid?.bpm, 128)
        XCTAssertEqual(sheet.grid?.first ?? -1, 0.25, accuracy: 1e-12)
        XCTAssertTrue(sheet.beatChecked)
    }

    func testOneDamagedSheetDoesNotLoseTheOthers() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("beats.json")
        let text = #"{"good":{"bpm":120,"first":0.1},"bad":"not a sheet"}"#
        try Data(text.utf8).write(to: file)
        let store = BoothTrackStore(file: file)
        XCTAssertEqual(store.record("good")?.grid?.bpm, 120)
        XCTAssertNil(store.record("bad"))
    }

    func testEditsMergeAndSurviveARelaunch() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("beats.json")
        let key = BoothTrackFile.id(track())
        let store = BoothTrackStore(file: file)
        let before = store.revision

        store.update(key) { $0.grid = BeatGrid(bpm: 124, first: 0.2); $0.beatChecked = true }
        store.update(key) { $0.cue = 3.5 }
        store.update(key) { $0.marks[0] = BoothTrackFile.Mark(9, name: "Intro") }
        store.update(key) { $0.note = "Warm up"; $0.colour = 2 }
        XCTAssertEqual(store.revision, before + 4)
        store.flush()

        let again = BoothTrackStore(file: file)
        let sheet = try XCTUnwrap(again.record(key))
        XCTAssertEqual(sheet.grid?.bpm, 124)
        XCTAssertEqual(sheet.cue, 3.5)
        XCTAssertEqual(sheet.marks[0]?.name, "Intro")
        XCTAssertEqual(sheet.note, "Warm up")
        XCTAssertEqual(sheet.colour, 2)
    }

    /// Section 0: a tempo corrected by hand is kept exactly as an analysed one.
    func testACorrectedGridIsKeptForTheNextLaunch() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("beats.json")
        let key = BoothTrackFile.id(track())
        let store = BoothTrackStore(file: file)
        store.update(key) { $0.grid = BeatGrid(bpm: 100, first: 0) }
        store.update(key) { $0.grid = BeatGrid(bpm: 200, first: 0.25) }
        store.flush()

        let again = BoothTrackStore(file: file)
        XCTAssertEqual(again.record(key)?.grid?.bpm, 200)
        XCTAssertEqual(again.record(key)?.grid?.first ?? -1, 0.25, accuracy: 1e-12)
    }

    func testWritingTwiceKeepsTheLaterEdit() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("beats.json")
        let key = BoothTrackFile.id(track())
        let store = BoothTrackStore(file: file)
        for value in 0..<20 { store.update(key) { $0.gainDB = Double(value) / 2 } }
        store.flush()
        XCTAssertEqual(BoothTrackStore(file: file).record(key)?.gainDB, 9.5)
    }
}
