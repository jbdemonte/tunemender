import XCTest
import Foundation
@testable import TuneMenderCore

final class SessionTests: XCTestCase {
    private func track(_ name: String, playOnly: Bool = false, lengthMilliseconds: Int = 180_000) -> Track {
        Track(url: URL(fileURLWithPath: "/music/\(name)"), kind: playOnly ? .m4a : .mp3,
              title: name, artist: "Artist \(name)", album: "Album", albumArtist: "Album Artist",
              trackNumber: "3", year: "2001", sampleRate: 44_100,
              lengthMilliseconds: lengthMilliseconds, bitrate: 320, fileSize: 1_234_567,
              flacHasID3v2: true, pictures: [], discNumber: "2", playOnly: playOnly)
    }

    private func session(_ tracks: [Track], index: Int, position: Double = 0) -> Session {
        Session(tracks: tracks, index: index, position: position, albumName: "The Album",
                albumFolder: URL(fileURLWithPath: "/music/album", isDirectory: true),
                libraryAlbumID: "library-1", mixed: true, finder: [])
    }

    // MARK: Saving and loading

    func testSaveAndLoadBringBackEveryField() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = Session.file(in: folder)
        XCTAssertEqual(file.lastPathComponent, "session.json")

        let tracks = [track("a.mp3"), track("b.mp3", playOnly: true), track("c.flac", lengthMilliseconds: 42_000)]
        let finder: Set<URL> = [URL(fileURLWithPath: "/finder/x.wav"), URL(fileURLWithPath: "/finder/y.aiff")]
        let saved = Session(tracks: tracks, index: 1, position: 42.5, albumName: "The Album",
                            albumFolder: folder, libraryAlbumID: "library-1", mixed: true, finder: finder)
        try saved.save(to: file)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, 1)

        let loaded = try XCTUnwrap(Session.load(from: file))
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.index, 1)
        XCTAssertEqual(loaded.position, 42.5)
        XCTAssertEqual(loaded.albumName, "The Album")
        XCTAssertEqual(loaded.albumFolder, folder.path)
        XCTAssertEqual(loaded.libraryAlbumID, "library-1")
        XCTAssertTrue(loaded.mixed)
        XCTAssertEqual(Set(loaded.finderPaths), Set(finder.map(\.path)))

        let returned = loaded.tracks
        XCTAssertEqual(returned.count, tracks.count)
        XCTAssertEqual(returned.map(\.url.path), tracks.map(\.url.path))
        XCTAssertEqual(returned.map { $0.kind.rawValue }, tracks.map { $0.kind.rawValue })
        XCTAssertEqual(returned.map(\.title), tracks.map(\.title))
        XCTAssertEqual(returned.map(\.artist), tracks.map(\.artist))
        XCTAssertEqual(returned.map(\.album), tracks.map(\.album))
        XCTAssertEqual(returned.map(\.albumArtist), tracks.map(\.albumArtist))
        XCTAssertEqual(returned.map(\.trackNumber), tracks.map(\.trackNumber))
        XCTAssertEqual(returned.map(\.discNumber), tracks.map(\.discNumber))
        XCTAssertEqual(returned.map(\.year), tracks.map(\.year))
        XCTAssertEqual(returned.map(\.sampleRate), tracks.map(\.sampleRate))
        XCTAssertEqual(returned.map(\.lengthMilliseconds), tracks.map(\.lengthMilliseconds))
        XCTAssertEqual(returned.map(\.bitrate), tracks.map(\.bitrate))
        XCTAssertEqual(returned.map(\.fileSize), tracks.map(\.fileSize))
        XCTAssertEqual(returned.map(\.flacHasID3v2), tracks.map(\.flacHasID3v2))
        XCTAssertEqual(returned.map(\.playOnly), [false, true, false])
        XCTAssertTrue(returned.allSatisfy { $0.pictures.isEmpty })
    }

    func testLoadRejectsAbsentUnreadableAndOtherVersions() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = Session.file(in: folder)

        XCTAssertNil(Session.load(from: file))

        try Data("not a session".utf8).write(to: file)
        XCTAssertNil(Session.load(from: file))

        let other = #"{"version":2,"entries":[],"index":0,"position":0,"albumName":"","mixed":false,"finderPaths":[]}"#
        try Data(other.utf8).write(to: file)
        XCTAssertNil(Session.load(from: file))
    }

    func testLoadIgnoresAnEntryWhoseKindIsUnknown() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = Session.file(in: folder)
        try session([track("a.mp3"), track("b.mp3")], index: 1).save(to: file)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var entries = try XCTUnwrap(object["entries"] as? [[String: Any]])
        entries[0]["kind"] = "wma"
        object["entries"] = entries
        try JSONSerialization.data(withJSONObject: object).write(to: file)

        let loaded = try XCTUnwrap(Session.load(from: file))
        XCTAssertEqual(loaded.tracks.map(\.url.lastPathComponent), ["b.mp3"])
        XCTAssertEqual(loaded.index, 0)
    }

    func testLoadClampsTheStoredPosition() throws {
        let scratch = Scratch()
        let folder = scratch.folder("data")
        let file = Session.file(in: folder)
        try session([track("a.mp3", lengthMilliseconds: 180_000)], index: 0, position: 10).save(to: file)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        object["position"] = 179.0
        try JSONSerialization.data(withJSONObject: object).write(to: file)

        let loaded = try XCTUnwrap(Session.load(from: file))
        XCTAssertEqual(loaded.position, 0)
    }

    // MARK: Keeping what still exists

    func testKeepingWithNothingMissingLeavesTheSessionUnchanged() throws {
        let saved = session([track("a"), track("b"), track("c")], index: 1, position: 33)
        let kept = try XCTUnwrap(saved.keeping { _ in true })
        XCTAssertEqual(kept, saved)
        XCTAssertEqual(kept.index, 1)
        XCTAssertEqual(kept.position, 33)
    }

    func testKeepingWhenATrackBeforeTheCurrentOneIsGoneMovesTheIndexBack() throws {
        let saved = session([track("a"), track("b"), track("c"), track("d")], index: 2, position: 40)
        let kept = try XCTUnwrap(saved.keeping { $0.lastPathComponent != "b" })
        XCTAssertEqual(kept.tracks.map(\.url.lastPathComponent), ["a", "c", "d"])
        XCTAssertEqual(kept.index, 1)
        XCTAssertEqual(kept.position, 40)
    }

    func testKeepingWhenTheCurrentTrackIsGoneTakesTheNextOneAtZero() throws {
        let saved = session([track("a"), track("b"), track("c"), track("d")], index: 2, position: 40)
        let kept = try XCTUnwrap(saved.keeping { $0.lastPathComponent != "c" })
        XCTAssertEqual(kept.tracks.map(\.url.lastPathComponent), ["a", "b", "d"])
        XCTAssertEqual(kept.index, 2)
        XCTAssertEqual(kept.tracks[kept.index].url.lastPathComponent, "d")
        XCTAssertEqual(kept.position, 0)
    }

    func testKeepingWhenTheCurrentAndTheFollowingOnesAreGoneTakesTheFirst() throws {
        let saved = session([track("a"), track("b"), track("c"), track("d")], index: 2, position: 40)
        let kept = try XCTUnwrap(saved.keeping { ["a", "b"].contains($0.lastPathComponent) })
        XCTAssertEqual(kept.tracks.map(\.url.lastPathComponent), ["a", "b"])
        XCTAssertEqual(kept.index, 0)
        XCTAssertEqual(kept.tracks[kept.index].url.lastPathComponent, "a")
        XCTAssertEqual(kept.position, 0)
    }

    func testKeepingWhenEverythingIsGoneLeavesNothing() {
        let saved = session([track("a"), track("b")], index: 1, position: 40)
        XCTAssertNil(saved.keeping { _ in false })
    }

    // MARK: Position

    func testPositionIsClampedAndFiveSecondsFromTheEndItStartsOver() {
        let long = track("a", lengthMilliseconds: 180_000)
        func start(_ position: Double) -> Double {
            session([long], index: 0, position: position).position
        }
        XCTAssertEqual(start(42.5), 42.5)
        XCTAssertEqual(start(-3), 0)
        XCTAssertEqual(start(1_000), 0)
        XCTAssertEqual(start(176), 0)
        XCTAssertEqual(start(170), 170)
    }

    func testACueTrackKeepsItsPassageAndItsOwnLength() throws {
        let scratch = Scratch()
        let cue = CueTrack(index: 2, start: 60_000, end: 90_000)
        let passage = Track(retro: nil, cue: cue, url: URL(fileURLWithPath: "/music/Album.flac"), kind: .flac,
                            title: "Two", artist: "A", album: "Album", albumArtist: "A", trackNumber: "2",
                            year: "", sampleRate: 44_100, lengthMilliseconds: 30_000, bitrate: 0, fileSize: 1,
                            flacHasID3v2: false, pictures: [])
        let folder = scratch.folder("data"), file = Session.file(in: folder)
        try session([passage], index: 0, position: 20).save(to: file)
        let loaded = try XCTUnwrap(Session.load(from: file))
        XCTAssertEqual(loaded.tracks.first?.cue, cue)
        XCTAssertEqual(loaded.position, 20)
        // The length of the passage is the one that clamps, not the length of its file.
        XCTAssertEqual(session([passage], index: 0, position: 28).position, 0)
        XCTAssertEqual(session([passage], index: 0, position: 12).position, 12)
    }

    func testAnUnknownLengthKeepsNoPosition() {
        let unknown = track("a", lengthMilliseconds: 0)
        XCTAssertEqual(session([unknown], index: 0, position: 42).position, 0)
    }

    func testKeepingTheCurrentTrackKeepsItsClampedPosition() throws {
        let saved = session([track("a", lengthMilliseconds: 180_000), track("b")], index: 0, position: 170)
        let kept = try XCTUnwrap(saved.keeping { $0.lastPathComponent != "b" })
        XCTAssertEqual(kept.index, 0)
        XCTAssertEqual(kept.position, 170)
    }
}
