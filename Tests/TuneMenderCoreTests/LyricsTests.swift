import XCTest
import Foundation
@testable import TuneMenderCore

final class LyricsTests: XCTestCase {
    // MARK: Plain text

    func testPlainTextKeepsItsLinesAndDropsEdgeBlanks() {
        let lyrics = Lyrics("First line\r\nSecond line\n\nThird line\r\n\r\n")
        XCTAssertEqual(lyrics?.synced, false)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["First line", "Second line", "", "Third line"])
        XCTAssertEqual(lyrics?.lines.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(lyrics?.lines.map(\.time), [Double?](repeating: nil, count: 4))
    }

    func testPlainTextTrimsTrailingBlanksAndCapsBlankRuns() {
        let lyrics = Lyrics("\n\nA  \nB\t\n\n\n\nC\n\n\n")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["A", "B", "", "", "C"])
    }

    func testEmptyOrBlankTextHasNoLyrics() {
        XCTAssertNil(Lyrics(""))
        XCTAssertNil(Lyrics(" \n\t\r\n   "))
        XCTAssertNil(Lyrics("[ar:Artist]\n[ti:Title]\n[offset:500]"))
    }

    func testBracketThatIsNotATimestampStaysText() {
        let lyrics = Lyrics("[Refrain]\nA line")
        XCTAssertEqual(lyrics?.synced, false)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["[Refrain]", "A line"])
        XCTAssertNil(lyrics?.line(at: 12))
    }

    func testByteOrderMarkIsDropped() {
        let lyrics = Lyrics("\u{FEFF}One\nTwo")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["One", "Two"])
    }

    // MARK: Timed text

    func testSimpleLRC() {
        let lyrics = Lyrics("[ti:Song]\n[ar:Artist]\n[00:01.00]First line\n[00:10.50]Second line")
        XCTAssertEqual(lyrics?.synced, true)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["First line", "Second line"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [1, 10.5])
        XCTAssertEqual(lyrics?.lines.map(\.id), [0, 1])
    }

    func testFractionsInTenthsHundredthsAndThousandths() {
        let lyrics = Lyrics("[00:01.5]A\n[00:02.05]B\n[00:03.005]C\n[00:04:25]D")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(lyrics?.lines[0].time ?? -1, 1.5, accuracy: 1e-9)
        XCTAssertEqual(lyrics?.lines[1].time ?? -1, 2.05, accuracy: 1e-9)
        XCTAssertEqual(lyrics?.lines[2].time ?? -1, 3.005, accuracy: 1e-9)
        XCTAssertEqual(lyrics?.lines[3].time ?? -1, 4.25, accuracy: 1e-9)
    }

    func testMinutesHaveOneToThreeDigits() {
        let lyrics = Lyrics("[1:02]A\n[123:45.6]B")
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [62, 7425.6])
    }

    func testSeveralInstantsOnOneLineGiveSeveralLines() {
        let lyrics = Lyrics("[00:10.00][00:20.00]Chorus")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["Chorus", "Chorus"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [10, 20])
    }

    func testHeaderTagsAreIgnored() {
        let lyrics = Lyrics("[ar:Artist]\n[ti:Title]\n[al:Album]\n[by:Someone]\n[re:Player]\n[ve:1.0]\n[length:03:21]\n[00:01.00]Hello")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["Hello"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [1])
    }

    func testOffsetMakesTheLyricsComeEarlier() {
        let earlier = Lyrics("[offset:500]\n[00:10.00]Line")
        XCTAssertEqual(earlier?.lines.first?.time ?? -1, 9.5, accuracy: 1e-9)
        let later = Lyrics("[offset:-500]\n[00:10.00]Line")
        XCTAssertEqual(later?.lines.first?.time ?? -1, 10.5, accuracy: 1e-9)
    }

    func testNegativeInstantsAreBroughtToZero() {
        let lyrics = Lyrics("[offset:5000]\n[00:01.00]Line")
        XCTAssertEqual(lyrics?.lines.first?.time, 0)
    }

    func testWordMarksAreRemoved() {
        let lyrics = Lyrics("[00:01.00]<00:01.00>Hello <00:01.50>world")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["Hello world"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [1])
    }

    func testLinesAreSortedByInstantWithStableTies() {
        let lyrics = Lyrics("[00:20.00]Two\n[00:10.00]A\n[00:05.00]One\n[00:10.00]B")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["One", "A", "B", "Two"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [5, 10, 10, 20])
        XCTAssertEqual(lyrics?.lines.map(\.id), [0, 1, 2, 3])
    }

    func testUntimedLinesAreDroppedWhenTheTextIsTimed() {
        let lyrics = Lyrics("[00:01.00]First\n[Refrain]\n[00:02.00]Second")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["First", "Second"])
    }

    func testEmptyTimedLineIsKeptAsSilence() {
        let lyrics = Lyrics("[00:01.00]\n[00:02.00]Hello")
        XCTAssertEqual(lyrics?.lines.map(\.text), ["", "Hello"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [1, 2])
    }

    func testOnlyTheFirstFiveThousandLinesAreKept() {
        let raw = (0..<5100).map { "[00:00.\(String(format: "%03d", $0 % 1000))]Line \($0)" }.joined(separator: "\n")
        let lyrics = Lyrics(raw)
        XCTAssertEqual(lyrics?.lines.count, 5000)
    }

    // MARK: The line being sung

    func testLineAtASecond() {
        let lyrics = Lyrics("[00:05.00]A\n[00:10.00]B\n[00:15.00]C")
        XCTAssertNil(lyrics?.line(at: 4.99))
        XCTAssertEqual(lyrics?.line(at: 5), 0)
        XCTAssertEqual(lyrics?.line(at: 7), 0)
        XCTAssertEqual(lyrics?.line(at: 10), 1)
        XCTAssertEqual(lyrics?.line(at: 14.5), 1)
        XCTAssertEqual(lyrics?.line(at: 20), 2)
    }

    func testLineAtIsNilForPlainText() {
        XCTAssertNil(Lyrics("A\nB")?.line(at: 10))
    }

    // MARK: Reading a file

    func testReadsTheNeighbouringLRCFile() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Album")
        // The music file need not exist: the LRC beside it is read all the same.
        let music = folder.appendingPathComponent("Song.mp3")
        try "[00:02.00]Hello\n[00:04.00]World".write(to: folder.appendingPathComponent("Song.lrc"),
                                                   atomically: true, encoding: .utf8)
        let lyrics = Lyrics.read(for: music)
        XCTAssertEqual(lyrics?.synced, true)
        XCTAssertEqual(lyrics?.lines.map(\.text), ["Hello", "World"])
        XCTAssertEqual(lyrics?.lines.compactMap(\.time), [2, 4])
    }

    func testReadsTheNeighbouringLRCFileInLatin1() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Album")
        let music = folder.appendingPathComponent("Song.mp3")
        let latin1 = "Café".data(using: .isoLatin1)!
        try latin1.write(to: folder.appendingPathComponent("Song.lrc"))
        XCTAssertEqual(Lyrics.read(for: music)?.lines.map(\.text), ["Café"])
    }

    func testReadsNothingWithoutTagOrLRCFile() throws {
        let scratch = Scratch()
        let folder = scratch.folder("Album")
        XCTAssertNil(Lyrics.read(for: folder.appendingPathComponent("Missing.mp3")))
        let music = folder.appendingPathComponent("Song.mp3")
        try Data("not music".utf8).write(to: music)
        XCTAssertNil(Lyrics.read(for: music))
    }
}
