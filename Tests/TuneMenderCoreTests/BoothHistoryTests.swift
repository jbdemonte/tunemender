import XCTest
@testable import TuneMenderCore

final class BoothHistoryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func play(_ title: String = "Song", artist: String = "Artist", at date: Date, deck: Int = 0) -> BoothPlay {
        BoothPlay(path: "/Music/\(title).mp3", title: title, artist: artist, deck: deck, start: date)
    }

    // MARK: Evenings

    func testASilenceOfMoreThanTwoHoursBeginsAnotherEvening() {
        var history = BoothHistory()
        let first = history.begin(play(at: t0))
        _ = history.begin(play(at: t0 + 2 * 60 * 60))
        XCTAssertEqual(history.sessions.count, 1, "two hours of silence is still the same evening")

        _ = history.begin(play(at: t0 + 4 * 60 * 60 + 1))
        XCTAssertEqual(history.sessions.count, 2)
        XCTAssertEqual(history.sessions[0].plays.count, 2)
        history.finish(session: first.session, index: first.index, heard: 42, at: t0 + 200)
        XCTAssertEqual(history.sessions[0].plays[0].heard, 42)
        XCTAssertGreaterThanOrEqual(history.sessions[0].end, t0 + 200)
    }

    func testOnlyTheLastSixtyEveningsAreKept() {
        var history = BoothHistory()
        for index in 0..<70 {
            _ = history.begin(play(at: t0 + Double(index) * 3 * 60 * 60))
        }
        XCTAssertEqual(history.sessions.count, BoothHistory.limit)
        XCTAssertEqual(history.sessions.first?.start, t0 + 10 * 3 * 60 * 60)
        XCTAssertEqual(history.sessions.last?.start, t0 + 69 * 3 * 60 * 60)
    }

    func testARecordingBelongsToItsEvening() {
        var history = BoothHistory()
        let evening = history.begin(play(at: t0)).session
        let url = URL(fileURLWithPath: "/Music/Mix.m4a")
        history.attach(BoothRecording(url: url, since: t0 + 30), to: evening)
        XCTAssertEqual(history.evening(recording: url)?.recording?.since, t0 + 30)
        XCTAssertEqual(history.evening(recording: URL(fileURLWithPath: "/elsewhere.m4a")), nil)
    }

    // MARK: The track list

    func testTheTextOfAnEveningIsOneLinePerPlay() {
        let utc = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let first = calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 21, minute: 5))!
        let second = calendar.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 21, minute: 9))!
        let evening = BoothSession(start: first, plays: [
            BoothPlay(path: "/a.mp3", title: "Song", artist: "Artist", deck: 0, start: first),
            BoothPlay(path: "/b.mp3", title: "Untitled", artist: "", deck: 1, start: second),
        ])
        XCTAssertEqual(BoothExport.text(evening, timeZone: utc), "21:05  Artist — Song\n21:09  Untitled\n")
    }

    func testTheCueSheetCountsFromTheStartOfTheRecording() {
        let recording = URL(fileURLWithPath: "/Music/Mix.m4a")
        let evening = BoothSession(start: t0, plays: [
            play("First", at: t0 + 90),
            play("Second", at: t0 + 125.5),
        ], recording: BoothRecording(url: recording, since: t0))
        let cue = BoothExport.cue(evening)
        XCTAssertTrue(cue.contains("FILE \"Mix.m4a\" MP3"))
        XCTAssertTrue(cue.contains("TITLE \"First\""))
        XCTAssertTrue(cue.contains("INDEX 01 01:30:00"))
        XCTAssertTrue(cue.contains("INDEX 01 02:05:38"))
        XCTAssertEqual(cue.split(separator: "\n").filter { $0.contains("TRACK") }.count, 2)
    }

    func testCueQuotesAreMadeSafe() {
        XCTAssertEqual(BoothExport.cueClock(0), "00:00:00")
        XCTAssertEqual(BoothExport.cueClock(59.999), "01:00:00")
        let evening = BoothSession(start: t0, plays: [BoothPlay(path: "/a", title: "A \"song\"", artist: "B", deck: 0, start: t0)],
                                   recording: BoothRecording(url: URL(fileURLWithPath: "/Music/Mix.wav"), since: t0))
        XCTAssertTrue(BoothExport.cue(evening).contains("TITLE \"A 'song'\""))
    }

    func testWithoutARecordingThereIsNoCueSheet() {
        let evening = BoothSession(start: t0, plays: [play(at: t0)])
        XCTAssertEqual(BoothExport.cue(evening), "")
    }

    // MARK: Kept from one launch to the next

    func testTheEveningsComeBackFromTheirFile() throws {
        let scratch = Scratch()
        let file = scratch.url.appendingPathComponent("booth-history.json")
        let store = BoothHistoryStore(file: file)
        var history = store.load()
        _ = history.begin(play("Kept", artist: "Artist", at: t0))
        store.save(history)
        store.flush()

        let again = BoothHistoryStore(file: file).load()
        XCTAssertEqual(again, history)
        XCTAssertEqual(again.sessions.first?.plays.first?.title, "Kept")
    }
}
