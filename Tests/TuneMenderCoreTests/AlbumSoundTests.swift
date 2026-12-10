import XCTest
import Foundation
@testable import TuneMenderCore

final class AlbumSoundTests: XCTestCase {
    private func track(_ path: String, album: String) -> Track {
        Track(url: URL(fileURLWithPath: path), kind: .mp3, title: "", artist: "", album: album, albumArtist: "",
              trackNumber: "", year: "", sampleRate: 44_100, lengthMilliseconds: 300_000,
              bitrate: 0, fileSize: 0, flacHasID3v2: false, pictures: [], discNumber: "", playOnly: false)
    }

    // MARK: The store

    func testSettingsGoRoundTheFile() throws {
        let scratch = Scratch()
        let file = AlbumSound.file(in: scratch.url)
        XCTAssertEqual(file.lastPathComponent, "album-sound.json")
        let store = AlbumSound(file: file)
        let first = Equaliser(enabled: true, gains: Equaliser.Preset.jazz.gains, preamp: -2)
        let second = Equaliser(enabled: false, gains: Equaliser.Preset.vocal.gains)
        store.set(first, for: "album-one")
        store.set(second, for: "album-two")
        store.flush()

        let again = AlbumSound(file: file)
        XCTAssertEqual(again.equaliser(for: "album-one"), Optional(first))
        XCTAssertEqual(again.equaliser(for: "album-two"), Optional(second))
        XCTAssertNil(again.equaliser(for: "album-three"))
        XCTAssertEqual(again.count, 2)
    }

    func testTheOldestSettingsLeaveAtTheLimit() {
        let scratch = Scratch()
        let file = AlbumSound.file(in: scratch.url)
        let store = AlbumSound(file: file)
        for index in 0...AlbumSound.limit {
            store.set(Equaliser(gains: Equaliser.Preset.flat.gains, preamp: Double(index % 5)), for: "key-\(index)")
        }
        XCTAssertEqual(store.count, AlbumSound.limit)
        XCTAssertNil(store.equaliser(for: "key-0"))
        XCTAssertNotNil(store.equaliser(for: "key-1"))
        XCTAssertNotNil(store.equaliser(for: "key-\(AlbumSound.limit)"))
    }

    func testADamagedEntryDoesNotLoseTheOthers() throws {
        let scratch = Scratch()
        let file = AlbumSound.file(in: scratch.url)
        let good = #"{"enabled":true,"gains":[1,2,3,4,5,6,7,8,9,10],"preamp":-2}"#
        try Data(#"{"good":\#(good),"bad":"not an equaliser","worse":4}"#.utf8).write(to: file)
        let store = AlbumSound(file: file)
        XCTAssertEqual(store.equaliser(for: "good"),
                       Optional(Equaliser(enabled: true, gains: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10], preamp: -2)))
        XCTAssertNil(store.equaliser(for: "bad"))
        XCTAssertNil(store.equaliser(for: "worse"))

        try Data("not json at all".utf8).write(to: file)
        let broken = AlbumSound(file: file)
        XCTAssertEqual(broken.count, 0)
        broken.set(Equaliser(enabled: true, gains: Equaliser.Preset.bass.gains), for: "after")
        broken.flush()
        XCTAssertEqual(AlbumSound(file: file).equaliser(for: "after")?.preset, Optional(Equaliser.Preset.bass))
    }

    func testAnAlbumIsForgotten() {
        let scratch = Scratch()
        let file = AlbumSound.file(in: scratch.url)
        let store = AlbumSound(file: file)
        store.set(Equaliser(enabled: true, gains: Equaliser.Preset.rock.gains), for: "album")
        XCTAssertNotNil(store.equaliser(for: "album"))
        store.forget("album")
        XCTAssertNil(store.equaliser(for: "album"))
        XCTAssertEqual(store.count, 0)
        store.flush()
        XCTAssertNil(AlbumSound(file: file).equaliser(for: "album"))
    }

    // MARK: The key

    func testTheAlbumKeyIsTheOneTheCollectionUses() throws {
        let root = "/Music/Artist/Record"
        let first = track(root + "/CD1/01.mp3", album: "Record (Disc 2)")
        XCTAssertEqual(first.albumKey, Optional(root + "\u{1}" + LibraryGrouper.normalize("Record (Disc 2)")))
        // The same album, in another disc folder, keeps the same key.
        XCTAssertEqual(track(root + "/CD2/02.mp3", album: "Record (Disc 2)").albumKey, first.albumKey)
    }

    func testATrackWithoutAnAlbumHasNoKey() {
        XCTAssertNil(track("/Music/one.mp3", album: "").albumKey)
        XCTAssertNil(track("/Music/one.mp3", album: "   ").albumKey)
    }
}
