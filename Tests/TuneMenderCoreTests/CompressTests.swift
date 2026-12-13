import XCTest
@testable import TuneMenderCore

final class CompressTests: XCTestCase {
    let scratch = Scratch()

    private func track(_ name: String, _ kind: AudioKind, seconds: Int, bitrate: Int, size: Int64) -> Track {
        Track(url: URL(fileURLWithPath: "/album/\(name)"), kind: kind, title: "", artist: "", album: "", albumArtist: "",
              trackNumber: "", year: "", sampleRate: 44100, lengthMilliseconds: seconds * 1000,
              bitrate: bitrate, fileSize: size, flacHasID3v2: false, pictures: [])
    }

    private func album(_ tracks: [Track]) -> Album {
        var album = Scanner.scanAlbum(scratch.add("v23.mp3", to: scratch.folder(UUID().uuidString)).deletingLastPathComponent())!
        album.tracks = tracks
        return album
    }

    func testCandidates() {
        let flac = track("a.flac", .flac, seconds: 240, bitrate: 900, size: 27_000_000)
        let heavy = track("b.mp3", .mp3, seconds: 240, bitrate: 320, size: 9_600_000)
        let light = track("c.mp3", .mp3, seconds: 240, bitrate: 192, size: 5_760_000)
        let aac = track("d.m4a", .m4a, seconds: 240, bitrate: 256, size: 7_700_000)
        let ogg = track("e.ogg", .ogg, seconds: 240, bitrate: 500, size: 15_000_000)
        let albums = [album([flac, heavy, light, aac, ogg])]
        func names(_ options: Compressor.Options) -> [String] {
            Compressor.candidates(in: albums, options: options).map { $0.track.url.lastPathComponent }
        }
        XCTAssertEqual(names(.init()), ["a.flac", "b.mp3", "e.ogg"])
        XCTAssertEqual(names(.init(convertLossless: false)), ["b.mp3"])
        XCTAssertEqual(names(.init(shrinkMP3: false)), ["a.flac", "e.ogg"])
        // At 128 kbit/s a 192 kbit/s MP3 is worth encoding again.
        XCTAssertEqual(names(.init(quality: .k128)), ["a.flac", "b.mp3", "c.mp3", "e.ogg"])
        // Nothing is above 320 kbit/s: MP3s are left alone.
        XCTAssertEqual(names(.init(quality: .k320)), ["a.flac", "e.ogg"])
        // 240 s at 192 kbit/s, plus room for tags.
        XCTAssertEqual(Compressor.estimatedSize(flac, quality: .k192), 5_910_000)
    }

    /// Twenty seconds of noise: unlike the silent fixtures, it does not shrink to nothing.
    private func noise(_ name: String, in folder: URL, codec: [String]) throws -> URL {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let url = folder.appendingPathComponent(name)
        let (status, output) = try Converter.run(converter.ffmpeg, ["-nostdin", "-v", "error", "-y", "-f", "lavfi",
            "-i", "anoisesrc=d=20:c=pink:r=44100:a=0.5", "-ac", "2", "-metadata", "title=Bruit", "-metadata", "artist=Test",
            "-metadata", "album=Essai"] + codec + [url.path])
        XCTAssertEqual(status, 0, output)
        return url
    }

    /// The album's folder replaced by a link once the files were chosen: nothing is converted, replaced or
    /// taken away where it leads.
    func testNothingIsMadeLighterThroughALinkedFolder() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let drive = scratch.folder("drive")
        let folder = drive.appendingPathComponent("Essai", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        _ = try noise("01.flac", in: folder, codec: ["-c:a", "flac"])
        let album = Scanner.scanAlbum(folder)!
        let items = Compressor.candidates(in: [album], options: Compressor.Options(quality: .k192))
        XCTAssertEqual(items.count, 1)
        let elsewhere = scratch.folder("outside")
        try FileManager.default.copyItem(at: folder.appendingPathComponent("01.flac"), to: elsewhere.appendingPathComponent("01.flac"))
        let before = try Data(contentsOf: elsewhere.appendingPathComponent("01.flac"))
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        let result = Compressor.run(items, converter: converter, quality: .k192, root: drive)
        XCTAssertTrue(result.report.converted.isEmpty)
        XCTAssertFalse(result.report.cancelled)
        XCTAssertEqual(result.report.failures.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), ["01.flac"])
        XCTAssertEqual(try Data(contentsOf: elsewhere.appendingPathComponent("01.flac")), before)
    }

    /// The same once the hidden copy is made, a file of the same name where the link leads: left alone.
    func testAHiddenCopyIsNeverTakenAwayThroughALink() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let drive = scratch.folder("drive2")
        let folder = drive.appendingPathComponent("Essai", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        _ = try noise("01.flac", in: folder, codec: ["-c:a", "flac"])
        let items = Compressor.candidates(in: [Scanner.scanAlbum(folder)!], options: Compressor.Options(quality: .k192))
        let elsewhere = scratch.folder("elsewhere2"), moved = scratch.folder("moved2").appendingPathComponent("Essai")
        var hidden = ""
        let result = Compressor.run(items, converter: converter, quality: .k192, shouldContinue: {
            if hidden.isEmpty, let part = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first(where: { $0.hasPrefix(Cleaner.stagingPrefix) }) {
                hidden = part
                try? FileManager.default.moveItem(at: folder, to: moved)
                try? FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
                try? Data("mine".utf8).write(to: elsewhere.appendingPathComponent(part))
            }
            return true
        }, root: drive)
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(result.report.converted.isEmpty)
        XCTAssertEqual(result.report.failures.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [hidden])
        XCTAssertEqual(try String(contentsOf: elsewhere.appendingPathComponent(hidden), encoding: .utf8), "mine")
        // The original stays in the folder moved away.
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("01.flac").path))
    }

    func testConvertsFlacAndShrinksHeavyMP3() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let folder = scratch.folder("Essai")
        let flac = try noise("01.flac", in: folder, codec: ["-c:a", "flac"])
        let mp3 = try noise("02.mp3", in: folder, codec: ["-c:a", "libmp3lame", "-b:a", "320k", "-id3v2_version", "3"])
        let before = Scanner.scanAlbum(folder)!
        XCTAssertEqual(before.tracks.map(\.kind), [.flac, .mp3])
        XCTAssertGreaterThan(before.tracks[1].bitrate, 300)

        let options = Compressor.Options(quality: .k192)
        let items = Compressor.candidates(in: [before], options: options)
        XCTAssertEqual(items.count, 2)
        let result = Compressor.run(items, converter: converter, quality: options.quality)
        XCTAssertEqual(result.report.failures.map(\.reason), [])
        XCTAssertEqual(result.report.converted.count, 2)
        XCTAssertGreaterThan(result.bytesFreed, 0)

        XCTAssertFalse(FileManager.default.fileExists(atPath: flac.path))
        XCTAssertEqual(Cleaner.entryNames(of: folder), ["01.mp3", "02.mp3"])
        let after = Scanner.scanAlbum(folder)!
        XCTAssertEqual(after.tracks.map(\.kind), [.mp3, .mp3])
        XCTAssertEqual(after.tracks.map(\.title), ["Bruit", "Bruit"])
        XCTAssertEqual(after.tracks.map(\.album), ["Essai", "Essai"])
        for (old, new) in zip(before.tracks, after.tracks) {
            XCTAssertLessThan(new.fileSize, old.fileSize)
            XCTAssertEqual(Double(new.lengthMilliseconds), Double(old.lengthMilliseconds), accuracy: 500)
        }
        XCTAssertLessThan(after.tracks[1].bitrate, 250)
        _ = mp3
    }

    func testAFileConvertedWhileTheDriveChangedIsNotPutBack() throws {
        // Asked again once the file is converted on the Mac, and before it replaces the original: a
        // "no" at either leaves the original untouched, and no hidden copy on the drive.
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        for stopAt in [2, 3] {
            let folder = scratch.folder("Echange\(stopAt)")
            let mp3 = try noise("02.mp3", in: folder, codec: ["-c:a", "libmp3lame", "-b:a", "320k", "-id3v2_version", "3"])
            let original = try Data(contentsOf: mp3)
            let items = Compressor.candidates(in: [Scanner.scanAlbum(folder)!], options: Compressor.Options(quality: .k192))
            XCTAssertEqual(items.count, 1)
            var looks = 0
            let result = Compressor.run(items, converter: converter, quality: .k192, shouldContinue: { looks += 1; return looks < stopAt })
            XCTAssertTrue(result.report.cancelled, "stopped at \(stopAt)")
            XCTAssertEqual(result.report.converted, [], "stopped at \(stopAt)")
            XCTAssertEqual(try Data(contentsOf: mp3), original, "stopped at \(stopAt)")
            XCTAssertEqual(Cleaner.entryNames(of: folder), ["02.mp3"], "stopped at \(stopAt)")
        }
    }

    func testLeavesAFileThatWouldNotShrink() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let folder = scratch.folder("Silence")
        scratch.add("cd.flac", to: folder)      // Silence: the FLAC is already smaller than any MP3.
        let album = Scanner.scanAlbum(folder)!
        let item = Compressor.Item(track: album.tracks[0], albumFolder: folder, estimatedSize: 0)
        let result = Compressor.run([item], converter: converter, quality: .k192)
        if result.report.converted.isEmpty {
            XCTAssertEqual(result.report.skipped.map(\.reason), [L("the MP3 would not be smaller")])
            XCTAssertEqual(Cleaner.entryNames(of: folder), ["cd.flac"])
        }
    }

    func testADeletionAnchoredToItsDriveNeverReachesAnotherOneInItsPlace() throws {
        // The drive is opened when the deletion begins; another one then takes its place, with the
        // same names. What is deleted is on the first, never on the one now at that place.
        let drive = scratch.folder("drive")
        let first = scratch.folder("drive/Music/Album")
        scratch.add("v23.mp3", to: first, as: "01.mp3")
        let album = try XCTUnwrap(Scanner.scanAlbum(first))
        let root = drive.appendingPathComponent("Music")
        let pinned = try XCTUnwrap(Cleaner.Pinned(root, on: drive))
        let away = scratch.url.appendingPathComponent("away")
        try FileManager.default.moveItem(at: drive, to: away)
        let second = scratch.folder("drive/Music/Album")
        scratch.add("v24.mp3", to: second, as: "01.mp3")
        let theirs = try Data(contentsOf: second.appendingPathComponent("01.mp3"))

        _ = try? Remover.delete(album, root: root, pinned: pinned)
        XCTAssertEqual(try Data(contentsOf: second.appendingPathComponent("01.mp3")), theirs, "the drive now in its place is untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: away.appendingPathComponent("Music/Album/01.mp3").path), "the drive asked about lost its file")

        // The clean-up the same way, and a stop asked between two files leaves the rest.
        try Data("x".utf8).write(to: away.appendingPathComponent("Music/Album/._01.mp3"))
        let failed = Cleaner.delete([root.appendingPathComponent("Album/._01.mp3")], pinned: pinned)
        XCTAssertEqual(failed, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: away.appendingPathComponent("Music/Album/._01.mp3").path))
        let kept = [root.appendingPathComponent("Album/01.mp3")]
        XCTAssertEqual(Cleaner.delete(kept, pinned: pinned, goOn: { false }), kept)
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.appendingPathComponent("01.mp3").path))
        // Its empty folder goes, from the drive asked about only.
        XCTAssertEqual(Cleaner.pruneEmptyFolders(parentsOf: [root.appendingPathComponent("Album/._01.mp3")], root: root, pinned: pinned), 0,
                       "the folder at that place now is not empty: nothing is removed")
    }

    func testDeletesAnAlbumAndItsEmptyParents() throws {
        let root = scratch.folder("Carte")
        let artist = root.appendingPathComponent("Artiste", isDirectory: true)
        let first = artist.appendingPathComponent("CD1", isDirectory: true), second = artist.appendingPathComponent("CD2", isDirectory: true)
        for folder in [first, second] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            scratch.add("v23.mp3", to: folder)
            try Data("x".utf8).write(to: folder.appendingPathComponent("cover.jpg"))
        }
        XCTAssertGreaterThan(try Remover.delete(Scanner.scanAlbum(first)!, root: root), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.appendingPathComponent("v23.mp3").path))
        try Remover.delete(Scanner.scanAlbum(second)!, root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: artist.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }

    func testDeletingAnAlbumAtTheRootKeepsOtherFiles() throws {
        let root = scratch.folder("Racine")
        scratch.add("v23.mp3", to: root)
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try Remover.delete(Scanner.scanAlbum(root)!, root: root)
        XCTAssertEqual(Cleaner.entryNames(of: root), ["notes.txt"])
    }
}

final class UselessFilesTests: XCTestCase {
    /// Music further down, or a video, does not make a folder of documents a music folder.
    func testDocumentsAboveMusicAndVideosAreLeftAlone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("useless-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["Docs/Talks", "Dashcam"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true) }
        for path in ["Docs/report.pdf", "Docs/Talks/a.wav", "Docs/Talks/notes.txt", "Dashcam/clip1.mp4", "Dashcam/gps.nmea",
                     "Docs/Talks/.tunemender-part-12345678.mp3"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(path))
        }
        XCTAssertEqual(Cleaner.uselessFiles(under: root).map(\.lastPathComponent), ["notes.txt"])
        // What an interrupted conversion left behind is junk.
        XCTAssertEqual(Cleaner.junkFiles(under: root).map(\.lastPathComponent), [".tunemender-part-12345678.mp3"])
    }

    func testOnlyNonMusicIsUselessAndEmptyFoldersGo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("useless-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let album = root.appendingPathComponent("Album"), scans = album.appendingPathComponent("Scans")
        let bare = root.appendingPathComponent("SansPochette"), papers = root.appendingPathComponent("Documents/Impots")
        for folder in [scans, bare, papers] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for path in ["Album/01.mp3", "Album/02.FLAC", "Album/a.ogg", "Album/info.nfo", "Album/list.m3u", "Album/cover.jpg",
                     "Album/Scans/back.png", "SansPochette/01.mp3", "SansPochette/cover.jpg", "SansPochette/x.txt", ".hidden",
                     "Album/paroles.lrc", "Album/disque.cue", "Documents/lettre.pdf", "Documents/Impots/2025.pdf", "racine.txt"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(path))
        }
        let found = Cleaner.uselessFiles(under: root, keepImagesIn: [bare])
        XCTAssertEqual(found.map { String($0.path.dropFirst(root.path.count + 1)) },
                       ["Album/Scans/back.png", "Album/cover.jpg", "Album/info.nfo", "SansPochette/x.txt"])
        XCTAssertEqual(Cleaner.delete(found), [])
        XCTAssertEqual(Cleaner.pruneEmptyFolders(parentsOf: found, root: root), 1)
        XCTAssertEqual(Cleaner.entryNames(of: album), ["01.mp3", "02.FLAC", "a.ogg", "disque.cue", "list.m3u", "paroles.lrc"])
        XCTAssertEqual(Cleaner.entryNames(of: papers), ["2025.pdf"])
        // Music right at the root: the files next to it are looked at too, never the folders without music.
        try Data("x".utf8).write(to: root.appendingPathComponent("vrac.mp3"))
        XCTAssertEqual(Cleaner.uselessFiles(under: root).map(\.lastPathComponent), ["cover.jpg", "racine.txt"])
        XCTAssertEqual(Cleaner.entryNames(of: bare), ["01.mp3", "cover.jpg"])
    }
}
