import XCTest
@testable import TuneMenderCore

final class RetroMusicTests: XCTestCase {
    let scratch = Scratch()

    func testHeadersAndIdentityWithoutDecoder() throws {
        for cut in [0, 5, 111] {
            XCTAssertNil(RetroMusic.header(RetroFixtures.gbs.prefix(cut), ext: "gbs"))
        }
        var nsf = Data(repeating: 0, count: 128)
        nsf.replaceSubrange(0..<7, with: [78, 69, 83, 77, 26, 1, 17])
        XCTAssertEqual(RetroMusic.header(nsf, ext: "nsf")?.count, 17)
        nsf[6] = 0
        XCTAssertNil(RetroMusic.header(nsf, ext: "nsf"))
        let file = scratch.url.appendingPathComponent("two.gbs")
        try RetroFixtures.gbs.write(to: file)
        let tracks = LibraryIndex.read(files: [file], covers: nil, ffmpeg: nil)
        XCTAssertEqual(tracks.map(\.trackNumber), ["1", "2"])
        XCTAssertEqual(tracks.map(\.title), ["Pulse Garden — track 1", "Pulse Garden — track 2"])
        XCTAssertEqual(tracks[1].album, "Pulse Garden")
        XCTAssertEqual(tracks[1].artist, "Test Composer")
        XCTAssertEqual(tracks[1].genre, "Game Boy")
        XCTAssertEqual(tracks[1].retro?.facts(extension: "gbs"), "GBS · Game Boy")
        XCTAssertNotEqual(tracks[0].id, tracks[1].id)
        XCTAssertEqual(LibraryTrack.fileBytes(tracks), Int64(RetroFixtures.gbs.count))
        XCTAssertNil(tracks[0].retro?.nativeMilliseconds)
        XCTAssertFalse(RetroMusic.extensions.contains("dsf"))
        XCTAssertFalse(RetroMusic.extensions.contains("gb"))
        XCTAssertFalse(RetroMusic.canDecode("gbs", ffmpeg: nil))
        var listening = Listening()
        let entries = tracks.map(PlaylistEntry.init)
        entries.forEach { listening.toggleFavorite($0); listening.played($0, at: Date()) }
        XCTAssertEqual(listening.favorites.count, 2)
        XCTAssertEqual(listening.history.count, 2)
        let session = Session(tracks: tracks.compactMap(\.asTrack), index: 1, position: 9, albumName: "",
                              albumFolder: nil, libraryAlbumID: nil, mixed: false, finder: [file])
        let saved = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(saved.tracks.map(\.trackKey), tracks.map(\.id))
        XCTAssertEqual(saved.position, 9)
        let catalog = BrowserCatalog()
        catalog.tracks = tracks
        catalog.playlists = [Playlist(name: "two", entries: entries.reversed())]
        XCTAssertEqual(catalog.playlistRows(catalog.playlists[0].id.uuidString).rows.map(\.track.id), tracks.reversed().map(\.id))
        let items = tracks.map { M3U.Item(path: $0.path, index: $0.retro?.index) }
        XCTAssertEqual(M3U.text(items + [M3U.Item(path: file.path)], savedIn: nil).components(separatedBy: file.path).count, 2)
        XCTAssertNil(Scanner.scanAlbum(scratch.url))
        XCTAssertFalse(Cleaner.uselessFiles(under: scratch.url).contains(file))
    }

    func testDurationLimitsAndFadeEnvelope() {
        let timing = RetroTiming(nativeMilliseconds: nil, looping: true, minutes: 3, fade: 8)
        XCTAssertEqual(timing.seconds, 188)
        XCTAssertEqual(timing.output(at: 184), ["-af", "afade=t=out:st=180.0:d=8", "-ss", "184.0", "-t", "4.0"])
        XCTAssertEqual(RetroTiming(nativeMilliseconds: nil, looping: true, minutes: 0, fade: -1).seconds, 60)
        XCTAssertEqual(RetroTiming(nativeMilliseconds: nil, looping: true, minutes: 11, fade: 100).seconds, 620)
        XCTAssertEqual(RetroTiming(nativeMilliseconds: 8421, looping: false).seconds, 8.421)
    }

    func testIndex500HeaderFilesNeedsNoFFmpegProcesses() throws {
        let fake = scratch.url.appendingPathComponent("ffmpeg")
        let calls = scratch.url.appendingPathComponent("calls")
        try "#!/bin/sh\necho called >> '\(calls.path)'\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let folder = scratch.folder("collection")
        for index in 0..<500 { try RetroFixtures.gbs.write(to: folder.appendingPathComponent("\(index).gbs")) }
        let first = LibraryIndex.refresh(folders: [folder], known: [], covers: nil, ffmpeg: fake)
        XCTAssertEqual(first.readCount, 500)
        XCTAssertEqual(first.tracks.count, 1000)
        let next = LibraryIndex.refresh(folders: [folder], known: first.tracks, covers: nil, ffmpeg: fake)
        XCTAssertEqual(next.tracks.count, 1000)
        XCTAssertEqual(next.readCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: calls.path))
        XCTAssertFalse(RetroMusic.canDecode("gbs", ffmpeg: fake))
        XCTAssertFalse(RetroMusic.canDecode("xm", ffmpeg: fake))
        XCTAssertEqual(try String(contentsOf: calls, encoding: .utf8), "called\n")
    }

    func testBundledDecoderPlaybackSeekCoverAndExport() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let ffmpeg = root.appendingPathComponent("vendor/ffmpeg/ffmpeg")
        guard RetroMusic.canDecode("gbs", ffmpeg: ffmpeg), RetroMusic.canDecode("mod", ffmpeg: ffmpeg) else {
            throw XCTSkip("Bundled retro demuxers unavailable")
        }
        let collection = scratch.folder("Collection")
        let destination = scratch.folder("Export")
        let samples = ["gbs": RetroFixtures.gbs, "mod": RetroFixtures.mod, "xm": RetroFixtures.xm,
                       "nsfe": RetroFixtures.nsfe, "vgm": RetroFixtures.vgm]
        try TestImage.png(64, 64).write(to: collection.appendingPathComponent("painting.png"))
        for (ext, bytes) in samples { try bytes.write(to: collection.appendingPathComponent("test." + ext)) }
        let refresh = LibraryIndex.refresh(folders: [collection], known: [], covers: nil, ffmpeg: ffmpeg)
        XCTAssertEqual(refresh.tracks.count, 7)
        var tones: [[Float]] = []
        for track in refresh.tracks {
            let retro = try XCTUnwrap(track.retro)
            XCTAssertFalse(track.folderCoverHash.isEmpty)
            let source = try PipedSource(file: track.url, ffmpeg: ffmpeg, retro: retro)
            defer { source.close() }
            XCTAssertEqual(source.sampleRate, 44100)
            var left = [Float](repeating: 0, count: 4096), right = left
            XCTAssertEqual(try source.read(4096, left: &left, right: &right), 4096)
            XCTAssertGreaterThan(left.map(abs).max() ?? 0, 0.001)
            let ext = track.url.pathExtension
            if ext == "gbs" {
                tones.append(left)
            } else if ext == "nsfe" {
                XCTAssertEqual(track.artist, "Test author")
                XCTAssertEqual(track.album, "Small game")
                XCTAssertEqual(track.title, retro.index == 0 ? "Dawn" : "Dusk")
                XCTAssertEqual(retro.nativeMilliseconds, retro.index == 0 ? 2000 : nil)
            } else if ext == "vgm" {
                XCTAssertEqual(track.artist, "Test author")
                XCTAssertEqual(track.title, "Violet")
                XCTAssertEqual(track.genre, "Master System")
                XCTAssertEqual(retro.nativeMilliseconds, 1000)
            } else {
                XCTAssertEqual(track.title, ext == "xm" ? "Pulse Steps" : "Square Garden")
                XCTAssertEqual(retro.facts(extension: ext), ext.uppercased() + " · 4 channels")
                XCTAssertEqual(retro.timing.seconds, 7.68, accuracy: 0.1)
            }
            try source.seek(to: source.frames - 2205)
            let remaining = try source.read(4096, left: &left, right: &right)
            XCTAssertEqual(remaining, 2205, accuracy: 2)
            XCTAssertEqual(try source.read(4096, left: &left, right: &right), 0)
            if retro.isEstimated { XCTAssertLessThan(left.prefix(remaining).map(abs).max() ?? 1, 0.02) }
        }
        XCTAssertEqual(tones.count, 2)
        XCTAssertNotEqual(tones.first, tones.last)
        let albums = LibraryGrouper.albums(from: refresh.tracks)
        let plan = LibrarySender.plan(albums, root: destination, converterAvailable: true, ffmpeg: ffmpeg).plan
        XCTAssertEqual(plan.conversionCount, 7)
        let direct = Importer.plan(inputs: [collection], root: destination, converterAvailable: true, ffmpeg: ffmpeg)
        XCTAssertEqual(Set(direct.items.map(\.destination)), Set(plan.items.map(\.destination)))
        XCTAssertTrue(plan.items.contains { $0.destinationName == "02 Dusk.mp3" })
        let report = Importer.run(plan, converter: Converter(ffmpeg: ffmpeg))
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertEqual(report.converted.count, 7)
        for item in plan.items {
            let mp3 = try XCTUnwrap(TagFile(url: item.destination, readOnly: true))
            defer { mp3.close() }
            XCTAssertEqual(Double(mp3.lengthMilliseconds) / 1000, try XCTUnwrap(item.retro).timing.seconds, accuracy: 0.1)
            XCTAssertFalse(mp3.pictures().isEmpty)
            XCTAssertTrue(item.destinationName.hasSuffix(".mp3"))
        }
        // A VGM with a loop still gives its sample count for one pass in its header.
        var loop = RetroFixtures.vgm
        loop[28] = 64 - 28
        loop[32..<36] = Data([0x44, 0xac, 0, 0])
        let repeated = collection.appendingPathComponent("loop.vgm")
        try loop.write(to: repeated)
        let loopTrack = try XCTUnwrap(LibraryIndex.read(files: [repeated], covers: nil, ffmpeg: ffmpeg).first?.retro)
        XCTAssertEqual(loopTrack.nativeMilliseconds, 1000)
        let loopSource = try PipedSource(file: repeated, ffmpeg: ffmpeg, retro: loopTrack)
        defer { loopSource.close() }
        var a = [Float](repeating: 0, count: 8192), b = a
        var total = 0
        while total <= 44_100 {
            let count = try loopSource.read(a.count, left: &a, right: &b)
            if count == 0 { break }
            total += count
        }
        XCTAssertEqual(total, 44_100)
        for (ext, bytes) in samples { XCTAssertEqual(try Data(contentsOf: collection.appendingPathComponent("test." + ext)), bytes) }
    }
}
