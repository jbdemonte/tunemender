import XCTest
@testable import TuneMenderCore

final class LibraryGrouperTests: XCTestCase {
    private func track(_ path: String, album: String = "", artist: String = "A", albumArtist: String = "", number: Int = 0,
                       disc: String = "", release: String = "", compilation: Bool = false) -> LibraryTrack {
        LibraryTrack(path: "/lib/" + path, size: 1000, title: (path as NSString).lastPathComponent, artist: artist, album: album,
                     albumArtist: albumArtist, trackNumber: number > 0 ? String(number) : "", discNumber: disc,
                     compilation: compilation, releaseID: release)
    }

    private func full(_ folder: String, album: String, artist: String = "A", count: Int = 10) -> [LibraryTrack] {
        (1...count).map { track("\(folder)/\($0).mp3", album: album, artist: artist, number: $0) }
    }

    func testSimpleAlbumIsSure() {
        let albums = LibraryGrouper.albums(from: full("A/Disque", album: "Disque"))
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Disque")
        XCTAssertEqual(albums[0].artist, "A")
        XCTAssertTrue(albums[0].isSure, "\(albums[0].reasons)")
        XCTAssertFalse(albums[0].isCompilation)
    }

    func testOneFolderTwoAlbums() {
        let albums = LibraryGrouper.albums(from: full("A", album: "Un") + full("A", album: "Deux").map {
            var copy = $0; copy.path = copy.path.replacingOccurrences(of: ".mp3", with: "b.mp3"); return copy
        })
        XCTAssertEqual(albums.map(\.title).sorted(), ["Deux", "Un"])
    }

    func testDiscFoldersJoin() {
        let one = (1...3).map { track("A/Live/CD1/\($0).mp3", album: "Live (Disc 1)", number: $0) }
        let two = (1...3).map { track("A/Live/Disc 2/\($0).mp3", album: "Live [CD2]", number: $0) }
        let albums = LibraryGrouper.albums(from: two + one)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Live")
        XCTAssertEqual(albums[0].discs, [1, 2])
        XCTAssertEqual(albums[0].tracks.map(\.path).first, "/lib/A/Live/CD1/1.mp3")
        XCTAssertEqual(albums[0].tracks.map(\.path).last, "/lib/A/Live/Disc 2/3.mp3")
        XCTAssertTrue(albums[0].isSure, "\(albums[0].reasons)")
        XCTAssertFalse(LibraryGrouper.isDiscFolder("Vol. 2"))
    }

    func testSameTitleElsewhereStaysApart() {
        let albums = LibraryGrouper.albums(from: full("A/Best", album: "Best Of") + full("B/Best", album: "Best Of", artist: "B")
                                           + full("A/Best again", album: "Best Of"))
        XCTAssertEqual(albums.count, 3)
        XCTAssertEqual(albums.filter { $0.reasons.contains { $0.hasPrefix("Possible duplicate") } }.map(\.artist), ["A", "A"])
    }

    func testCompilationWithCommonAlbumTag() {
        let tracks = (1...12).map { track("_Compilations/Hits/\($0).mp3", album: "Hits", artist: "Artiste \($0)", number: $0) }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertTrue(albums[0].isCompilation)
        XCTAssertEqual(albums[0].artist, LibraryGrouper.variousArtists)
        XCTAssertTrue(albums[0].isSure)
    }

    func testScatteredFolderBecomesOneAlbum() {
        var tracks = (1...18).map { track("_Compilations/Soirée (2019)/\($0).mp3", album: "Album \($0)", artist: "Artiste \($0)") }
        tracks += (19...20).map { track("_Compilations/Soirée (2019)/\($0).mp3", album: "Album 1", artist: "Artiste 1") }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Soirée")
        XCTAssertEqual(albums[0].year, "2019")
        XCTAssertEqual(albums[0].tracks.count, 20)
        XCTAssertFalse(albums[0].isSure)
        XCTAssertTrue(albums[0].isCompilation)
    }

    func testArtistFolderWithAlbumsAndSinglesIsNotMerged() {
        var tracks: [LibraryTrack] = []
        for name in ["Un", "Deux", "Trois"] {
            tracks += (1...10).map { track("A/\(name)-\($0).mp3", album: name, number: $0) }
        }
        tracks += [track("A/s1.mp3", album: "Single 1"), track("A/s2.mp3", album: "Single 2")]
        XCTAssertEqual(LibraryGrouper.albums(from: tracks).count, 5)
    }

    func testNoAlbumTagUsesFolderName() {
        let tracks = (1...4).map { track("Tryo/Tryo - Mamagubida (1998)/\($0).mp3", artist: "Tryo", number: $0) }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].title, "Mamagubida")
        XCTAssertEqual(albums[0].year, "1998")
        XCTAssertFalse(albums[0].isSure)
    }

    func testUntaggedFilesTakeArtistFromFolders() {
        var albums = LibraryGrouper.albums(from: (1...3).map { track("Brel - Olympia (1964)/\($0).mp3", artist: "") })
        XCTAssertEqual([albums[0].artist, albums[0].title, albums[0].year], ["Brel", "Olympia", "1964"])
        albums = LibraryGrouper.albums(from: (1...3).map { track("Brel/Olympia/DVD 1/\($0).mp3", artist: "") })
        XCTAssertEqual([albums[0].artist, albums[0].title], ["Brel", "Olympia"])
    }

    func testReleaseIDJoinsFolders() {
        let tracks = (1...2).map { track("x/\($0).mp3", album: "Un", number: $0, release: "abc") }
            + (3...4).map { track("y/\($0).mp3", album: "Un (bonus)", number: $0, release: "abc") }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].tracks.count, 4)
    }

    func testFeaturingIsNotACompilation() {
        let artists = ["X", "X feat. Y", "X ft. Z", "X featuring W", "X, V", "X"]
        let tracks = artists.enumerated().map { track("X/Album/\($0.offset + 1).mp3", album: "Album", artist: $0.element, number: $0.offset + 1) }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums[0].artist, "X")
        XCTAssertFalse(albums[0].isCompilation)
    }

    func testVariousArtistsTagAndFlag() {
        let tagged = full("c/One", album: "One", count: 3).map { var copy = $0; copy.albumArtist = "Various Artists"; return copy }
        let flagged = (1...3).map { track("c/Two/\($0).mp3", album: "Two", artist: "B\($0)", number: $0, compilation: true) }
        let albums = LibraryGrouper.albums(from: tagged + flagged)
        XCTAssertEqual(albums.map(\.isCompilation), [true, true])
    }

    func testManualOverrides() {
        var tracks = (1...18).map { track("mix/\($0).mp3", album: "Album \($0)", artist: "Artiste \($0)") }
        var overrides = LibraryOverrides()
        overrides.split = ["/lib/mix"]
        XCTAssertEqual(LibraryGrouper.albums(from: tracks, overrides: overrides).count, 18)

        tracks = full("A", album: "Un") + [track("A/x.mp3", album: "Deux")]
        overrides = LibraryOverrides()
        overrides.merged = ["/lib/A"]
        let merged = LibraryGrouper.albums(from: tracks, overrides: overrides)
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(merged[0].isSure)

        overrides = LibraryOverrides()
        let apart = LibraryGrouper.albums(from: full("A/1", album: "Un") + full("B/2", album: "Deux"))
        overrides.joined = [apart.map(\.id)]
        let joined = LibraryGrouper.albums(from: full("A/1", album: "Un") + full("B/2", album: "Deux"), overrides: overrides)
        XCTAssertEqual(joined.count, 1)
        XCTAssertEqual(joined[0].tracks.count, 20)
        XCTAssertEqual(joined[0].id, apart[0].id)
    }

    func testTrackNumberReasons() {
        // Alone in its folder, an album is not put in doubt by its numbering.
        var tracks = full("A/Un", album: "Un", count: 4)
        tracks[3].trackNumber = "9"
        XCTAssertTrue(LibraryGrouper.albums(from: tracks)[0].isSure)
        // Next to complete albums, it is.
        let others = full("A/Un", album: "Deux") + full("A/Un", album: "Trois")
        func reasons(_ list: [LibraryTrack]) -> [String] { LibraryGrouper.albums(from: list + others).first { $0.title == "Un" }!.reasons }
        XCTAssertTrue(reasons(tracks).contains { $0.contains("Incomplete track numbers") })
        tracks[3].trackNumber = "1"
        XCTAssertTrue(reasons(tracks).contains { $0.contains("Duplicate track numbers") })
        XCTAssertTrue(reasons([track("A/Un/solo.mp3", album: "Un", number: 1)]).contains("Only one track"))
        XCTAssertTrue(LibraryGrouper.albums(from: [track("s/one.mp3", album: "Solo", number: 1)])[0].isSure)
    }

    func testBestOfFolderBecomesOneAlbum() {
        // An artist's "Essentials": a few tracks of each album, each with its own album tag, album artist and year.
        var tracks: [LibraryTrack] = []
        for (album, numbers) in [("Un", [2, 5, 9, 11]), ("Deux", [1, 4, 7]), ("Trois", [3, 6]), ("Quatre", [8])] {
            tracks += numbers.map {
                var item = track("Nina/Nina - Essentials (2023)/\(album)-\($0).mp3", album: album, artist: $0 == 8 ? "Nina feat. Bob" : "Nina", albumArtist: album, number: $0)
                item.year = album == "Un" ? "1965" : "1970"
                return item
            }
        }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual([albums[0].title, albums[0].artist, albums[0].year], ["Essentials", "Nina", "2023"])
        XCTAssertFalse(albums[0].isCompilation)
    }

    func testAlbumArtistPerTrackIsNotTrusted() {
        let tracks = (1...10).map { track("c/Top/\($0).mp3", album: "Top", artist: "Artiste \($0)", albumArtist: "Artiste \($0)", number: $0) }
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums[0].artist, LibraryGrouper.variousArtists)
        XCTAssertTrue(albums[0].isCompilation)
    }

    func testOnlineCoverOnlyFillsAMissingCover() throws {
        var bare = LibraryGrouper.albums(from: [track("a/Un/1.mp3", album: "Un", number: 1)])[0]
        XCTAssertEqual(bare.coverHash, "")
        bare.onlineCoverHash = "web"
        XCTAssertEqual(bare.coverHash, "web")
        var own = track("a/Deux/1.mp3", album: "Deux", number: 1)
        own.coverHash = "fichier"
        var covered = LibraryGrouper.albums(from: [own])[0]
        covered.onlineCoverHash = "web"
        XCTAssertEqual(covered.coverHash, "fichier")

        let scratch = Scratch()
        let store = scratch.folder("store"), covers = scratch.folder("covers")
        XCTAssertEqual(LibraryOnlineCovers.load(in: store), [:])
        LibraryOnlineCovers.save(["un|a": "web", "deux|b": ""], in: store)
        XCTAssertEqual(LibraryOnlineCovers.load(in: store), ["un|a": "web", "deux|b": ""])
        XCTAssertNil(LibraryOnlineCovers.keep(Data("pas une image".utf8), in: covers))

        var compilation = bare
        compilation.title = "Hits (Disc 2)"
        compilation.isCompilation = true
        XCTAssertEqual(LibraryOnlineCovers.query(for: compilation).artist, "")
        XCTAssertEqual(LibraryOnlineCovers.query(for: compilation).album, "Hits")
    }

    func testDiscFolderNamesAndYears() {
        XCTAssertTrue(LibraryGrouper.isDiscFolder("80s Chartbusters Ultimate Collection CD3"))
        XCTAssertEqual(LibraryGrouper.discNumber(inFolder: "Pink Floyd - The Wall [Disc2] (1979)"), 2)
        XCTAssertFalse(LibraryGrouper.isDiscFolder("Vol. 2"))
        XCTAssertFalse(LibraryGrouper.isDiscFolder("Discovery 2001"))
        XCTAssertEqual(LibraryGrouper.yearOnly("07-07-2020"), "2020")
        let wall = (1...3).map { track("PF/PF - The Wall [Disc1] (1979)/\($0).mp3", album: "The Wall", number: $0) }
            + (1...3).map { track("PF/PF - The Wall [Disc2] (1979)/\($0).mp3", album: "The Wall", number: $0) }
        let albums = LibraryGrouper.albums(from: wall)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums[0].discs, [1, 2])
    }
}

final class LibraryIndexTests: XCTestCase {
    let scratch = Scratch()

    /// Names, sizes and dates of everything under a folder.
    private func snapshot(_ folder: URL) -> [String] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(url.path) \(values?.fileSize ?? 0) \(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }.sorted()
    }

    /// An album of a drive copied to another: only its own files are read, and loose files that mix albums
    /// are sorted out by album tag.
    func testLooseFilesAreReadByAlbumTag() throws {
        let card = scratch.folder("card"), covers = scratch.folder("covers")
        let inside = card.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        var loose: [URL] = []
        for (name, album) in [("a.mp3", "First"), ("b.mp3", "First"), ("c.mp3", "Second")] {
            let url = scratch.add("v23.mp3", to: card, as: name)
            let file = try XCTUnwrap(TagFile(url: url, readOnly: false))
            file.setProperty("ALBUM", album)
            file.setProperty("ARTIST", "Someone")
            XCTAssertTrue(file.save())
            file.close()
            loose.append(url)
        }
        scratch.add("v23.mp3", to: inside, as: "d.mp3")
        let before = snapshot(card)

        let tracks = LibraryIndex.read(files: loose, covers: covers)
        XCTAssertEqual(tracks.map(\.fileName).sorted(), ["a.mp3", "b.mp3", "c.mp3"])
        let albums = LibraryGrouper.albums(from: tracks)
        XCTAssertEqual(albums.map(\.title).sorted(), ["First", "Second"])
        XCTAssertEqual(albums.first { $0.title == "First" }?.tracks.count, 2)
        // Reading changes nothing on the drive it reads from.
        XCTAssertEqual(snapshot(card), before)
    }

    func testMissingOrEmptiedFolderKeepsItsIndex() throws {
        let library = scratch.folder("library"), other = scratch.folder("other"), covers = scratch.folder("covers")
        let album = library.appendingPathComponent("Artiste/Album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        scratch.add("v23.mp3", to: album, as: "01.mp3")
        scratch.add("cd.flac", to: other, as: "02.flac")
        let known = LibraryIndex.refresh(folders: [library, other], known: [], covers: covers).tracks
        XCTAssertEqual(known.count, 2)

        // The volume is mounted but shows nothing: an empty mount point, not an emptied collection.
        try FileManager.default.removeItem(at: library.appendingPathComponent("Artiste"))
        var pass = LibraryIndex.refresh(folders: [library, other], known: known, covers: covers)
        XCTAssertEqual(pass.tracks.map(\.fileName).sorted(), ["01.mp3", "02.flac"])
        XCTAssertEqual(pass.unreachable.count, 1)

        // The volume is not mounted at all.
        try FileManager.default.removeItem(at: library)
        pass = LibraryIndex.refresh(folders: [library, other], known: known, covers: covers)
        XCTAssertEqual(pass.tracks.map(\.fileName).sorted(), ["01.mp3", "02.flac"])
        XCTAssertEqual(pass.unreachable.count, 1)

        // A file removed from a folder that still has music is forgotten as before.
        let more = scratch.folder("more")
        scratch.add("v23.mp3", to: more, as: "a.mp3")
        let gone = scratch.add("v23.mp3", to: more, as: "b.mp3")
        let two = LibraryIndex.refresh(folders: [more], known: [], covers: covers).tracks
        try FileManager.default.removeItem(at: gone)
        XCTAssertEqual(LibraryIndex.refresh(folders: [more], known: two, covers: covers).tracks.map(\.fileName), ["a.mp3"])
    }

    /// One folder inside a location that is there, read again alone: found empty, its music is forgotten.
    func testAnEmptiedFolderReadAloneIsForgotten() throws {
        let library = scratch.folder("library"), covers = scratch.folder("covers")
        let album = scratch.folder("library/Artiste/Album")
        scratch.add("v23.mp3", to: album, as: "01.mp3")
        let known = LibraryIndex.refresh(folders: [library], known: [], covers: covers).tracks
        try FileManager.default.removeItem(at: album.appendingPathComponent("01.mp3"))
        let artist = library.appendingPathComponent("Artiste")
        let pass = LibraryIndex.refresh(folders: [artist], known: known, covers: covers, trustsEmpty: true)
        XCTAssertTrue(pass.tracks.isEmpty)
        XCTAssertTrue(pass.unreachable.isEmpty)
        // A folder that is not there at all is still not believed.
        try FileManager.default.removeItem(at: artist)
        XCTAssertEqual(LibraryIndex.refresh(folders: [artist], known: known, covers: covers, trustsEmpty: true).tracks.count, 1)
    }

    /// A drive must never share a file with the collection: same folder, inside it, around it, or through a link.
    func testOverlapOfTwoFolders() throws {
        let music = scratch.folder("Music"), rock = scratch.folder("Music/Rock"), other = scratch.folder("Music2")
        XCTAssertTrue(MusicSource.overlap(music, music))
        XCTAssertTrue(MusicSource.overlap(music, rock))
        XCTAssertTrue(MusicSource.overlap(rock, music))
        XCTAssertFalse(MusicSource.overlap(music, other))
        let link = scratch.url.appendingPathComponent("ForCar")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: rock)
        XCTAssertTrue(MusicSource.overlap(link, music))
    }

    func testStatusFollowsThePass() throws {
        let library = scratch.folder("library"), covers = scratch.folder("covers")
        let album = library.appendingPathComponent("Artiste/Album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        scratch.add("v23.mp3", to: album, as: "01.mp3")
        scratch.add("cd.flac", to: album, as: "02.flac")
        var seen: [LibraryIndex.Status] = []
        let result = LibraryIndex.refresh(folders: [library], known: [], covers: covers, status: { seen.append($0) })
        let last = try XCTUnwrap(seen.last)
        XCTAssertFalse(try XCTUnwrap(seen.first).reading && seen.count > 2, "the listing is reported first")
        XCTAssertTrue(last.reading)
        XCTAssertEqual([last.done, last.total], [2, 2])
        XCTAssertEqual(last.bytes, result.tracks.reduce(0) { $0 + $1.size })
        XCTAssertGreaterThanOrEqual(last.albums, 1)
        XCTAssertEqual(last.folder, "Artiste/Album")
        XCTAssertEqual(last.seconds, result.tracks.reduce(0) { $0 + $1.duration } / 1000, "durations are in milliseconds")
        XCTAssertGreaterThan(result.tracks.reduce(0) { $0 + $1.duration }, 0)
        // A second pass reads nothing and still gives the totals.
        seen = []
        _ = LibraryIndex.refresh(folders: [library], known: result.tracks, covers: covers, status: { seen.append($0) })
        XCTAssertEqual(seen.last?.done, 2)
        XCTAssertEqual(seen.last?.bytes, last.bytes)
    }

    func testRefreshReadsOnlyWhatChanged() throws {
        let library = scratch.folder("library"), covers = scratch.folder("covers"), store = scratch.folder("store")
        let album = library.appendingPathComponent("Artiste/Album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        let first = scratch.add("v23.mp3", to: album, as: "01.mp3")
        scratch.add("cd.flac", to: album, as: "02.flac")
        try Data("x".utf8).write(to: album.appendingPathComponent("notes.nfo"))
        let before = snapshot(library)

        let initial = LibraryIndex.refresh(folders: [library], known: [], covers: covers)
        XCTAssertEqual(initial.tracks.map(\.fileName).sorted(), ["01.mp3", "02.flac"])
        XCTAssertEqual(initial.readCount, 2)
        XCTAssertFalse(initial.cancelled)
        XCTAssertEqual(snapshot(library), before, "the library must not change")

        let id = UUID()
        LibraryIndex.save(initial.tracks, id: id, in: store)
        let reloaded = LibraryIndex.load(id, in: store)
        XCTAssertEqual(reloaded, initial.tracks)

        let again = LibraryIndex.refresh(folders: [library], known: reloaded, covers: covers)
        XCTAssertEqual(again.readCount, 0)
        XCTAssertEqual(again.tracks.count, 2)

        // One file changes, one disappears, one arrives.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)], ofItemAtPath: first.path)
        try FileManager.default.removeItem(at: album.appendingPathComponent("02.flac"))
        scratch.add("v24.mp3", to: album, as: "03.mp3")
        let third = LibraryIndex.refresh(folders: [library], known: again.tracks, covers: covers)
        XCTAssertEqual(third.readCount, 2)
        XCTAssertEqual(third.tracks.map(\.fileName).sorted(), ["01.mp3", "03.mp3"])

        // A cancelled pass keeps what it knew.
        let cancelled = LibraryIndex.refresh(folders: [library], known: third.tracks, covers: covers, shouldContinue: { false })
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertEqual(cancelled.tracks.count, 2)
    }

    func testSendPlan() throws {
        let card = scratch.folder("card")
        func track(_ path: String, _ number: Int, disc: String = "", title: String = "") -> LibraryTrack {
            LibraryTrack(path: path, size: 100, title: title, artist: "Tryo", album: "Live", trackNumber: String(number), discNumber: disc, year: "2004-05-01")
        }
        // Always "NN Title": the number first, on two digits, the title from the tag or else from the name.
        let bare = LibraryGrouper.albums(from: [track("/lib/b/Welcome.mp3", 1, title: "Welcome to the Jungle"), track("/lib/b/Ain't It Fun.flac", 12)])[0]
        let named = LibrarySender.plan([bare], root: card, converterAvailable: true, freeBytes: 1_000_000).plan
        XCTAssertEqual(named.items.map(\.destinationName), ["01 - Welcome to the Jungle.mp3", "12 - Ain't It Fun.mp3"])
        XCTAssertEqual(named.items.map { $0.fill["TITLE"] }, ["Welcome to the Jungle", "Ain't It Fun"])
        let lone = LibraryGrouper.albums(from: [track("/lib/c/1 un.mp3", 1), track("/lib/c/11 onze.mp3", 11)])[0]
        XCTAssertEqual(LibrarySender.plan([lone], root: card, converterAvailable: true, freeBytes: 1_000_000).plan.items.map(\.destinationName),
                       ["01 - Un.mp3", "11 - Onze.mp3"])
        let single = LibraryGrouper.albums(from: [track("/lib/a/01 un.mp3", 1), track("/lib/a/02 deux.ogg", 2)])[0]
        XCTAssertEqual(LibrarySender.folderName(for: single), "Tryo - Live (2004)")
        var result = LibrarySender.plan([single], root: card, converterAvailable: true, freeBytes: 1_000_000)
        XCTAssertEqual(result.plan.items.map(\.destinationName), ["01 - Un.mp3", "02 - Deux.mp3"])
        XCTAssertEqual(result.plan.items.map(\.needsConversion), [false, true])
        XCTAssertEqual(Set(result.plan.items.map(\.destinationFolder.lastPathComponent)), ["Tryo - Live (2004)"])

        result = LibrarySender.plan([single], root: card, converterAvailable: false, freeBytes: 1_000_000)
        XCTAssertEqual(result.plan.unconvertible.count, 1)

        result = LibrarySender.plan([single], root: card, existing: [LibraryGrouper.matchKey(title: "LIVE", artist: "tryo")],
                                    converterAvailable: true, freeBytes: 1_000_000)
        XCTAssertTrue(result.plan.items.isEmpty)
        XCTAssertEqual(result.alreadyThere.count, 1)

        let double = LibraryGrouper.albums(from: [track("/lib/b/CD1/01.mp3", 1, title: "Un"), track("/lib/b/CD2/01.mp3", 1, title: "Deux")])[0]
        result = LibrarySender.plan([double], root: card, converterAvailable: true, freeBytes: 1_000_000)
        XCTAssertEqual(result.plan.items.map(\.destinationName), ["1-01 - Un.mp3", "2-01 - Deux.mp3"])
    }

    /// Two files with the same number and the same very long title: both get a name, the plan ends.
    func testSendPlanNamesTwinsWithALongTitle() throws {
        let card = scratch.folder("card")
        let long = String(repeating: "Symphonie ", count: 26)
        let twins = (1...2).map { LibraryTrack(path: "/lib/a/\($0).mp3", size: 100, title: long, artist: "Tryo", album: "Live", trackNumber: "1") }
        let names = LibrarySender.plan(LibraryGrouper.albums(from: twins), root: card, converterAvailable: true, freeBytes: 1_000_000)
            .plan.items.map(\.destinationName)
        XCTAssertEqual(names.count, 2)
        XCTAssertEqual(Set(names.map { $0.lowercased() }).count, 2)
        XCTAssertTrue(names[1].hasSuffix(" (2).mp3"), names[1])
    }

    /// A hundred tracks numbered straight through, two of them marked "disc 2": one disc, three digits.
    func testStrayDiscNumbersDoNotSplitAnAlbum() throws {
        let card = scratch.folder("card")
        let tracks = (1...100).map { number in
            LibraryTrack(path: "/lib/top/\(number).mp3", size: 100, title: "T\(number)", artist: "A\(number)", album: "Top 100",
                         trackNumber: "\(number)/100", discNumber: number == 24 ? "2" : (number == 8 ? "" : "1"))
        }
        let album = LibraryGrouper.albums(from: tracks)[0]
        XCTAssertEqual(album.discs, [1])
        XCTAssertEqual(album.tracks.map(\.number), Array(1...100))
        let items = LibrarySender.plan([album], root: card, converterAvailable: true, freeBytes: 1_000_000).plan.items
        XCTAssertEqual(items[6].destinationName, "007 - T7.mp3")
        XCTAssertEqual(items[23].destinationName, "024 - T24.mp3")
        XCTAssertEqual(items[99].destinationName, "100 - T100.mp3")
        XCTAssertEqual(items[23].set["DISCNUMBER"], "")
    }

    /// Two albums whose names come to the same folder are not poured into one.
    func testSendPlanGivesEachAlbumItsFolder() throws {
        let card = scratch.folder("card")
        func album(_ root: String, _ title: String) -> LibraryAlbum {
            LibraryGrouper.albums(from: [LibraryTrack(path: "\(root)/01.mp3", size: 100, title: "Un", artist: "Tryo", album: title, trackNumber: "1")])[0]
        }
        let plan = LibrarySender.plan([album("/lib/a", "Live?"), album("/lib/b", "Live*")], root: card, converterAvailable: true, freeBytes: 1_000_000).plan
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertEqual(Set(plan.items.map(\.destinationFolder.lastPathComponent)).count, 2)
        // Planned one at a time, as the queue does: the folder given to the first is kept for it.
        let first = LibrarySender.plan([album("/lib/a", "Live?")], root: card, converterAvailable: true, freeBytes: 1_000_000).plan
        let taken = Set(first.items.map { $0.destinationFolder.lastPathComponent.lowercased() })
        let second = LibrarySender.plan([album("/lib/b", "Live*")], root: card, converterAvailable: true, freeBytes: 1_000_000, reserved: taken).plan
        XCTAssertFalse(taken.contains(second.items[0].destinationFolder.lastPathComponent.lowercased()))
    }

    /// An album sent again (cut short before) goes back to the folder it was given, even with its plain name
    /// free; never into a folder given to another album, such as another edition of the same title.
    func testSendPlanSendsAnAlbumBackToItsOwnFolder() throws {
        let card = scratch.folder("card")
        func edition(_ root: String, _ count: Int) -> LibraryAlbum {
            LibraryGrouper.albums(from: (1...count).map {
                LibraryTrack(path: "\(root)/\($0).mp3", size: 100, title: "T\($0)", artist: "Tryo", album: "Live", trackNumber: "\($0)")
            })[0]
        }
        let first = edition("/lib/a", 10), second = edition("/lib/b", 12)
        func folders(_ plan: ImportPlan) -> Set<String> { Set(plan.items.map(\.destinationFolder.lastPathComponent)) }
        let plain = try XCTUnwrap(folders(LibrarySender.plan([first], root: card, converterAvailable: true, freeBytes: 1_000_000).plan).first)
        let given = "\(plain) (2)"
        // The first edition holds the plain name: the second goes back to its own.
        let back = LibrarySender.plan([second], root: card, converterAvailable: true, freeBytes: 1_000_000,
                                      reserved: [plain.lowercased()], own: [second.id: given]).plan
        XCTAssertEqual(folders(back), [given])
        // The plain name free now: still its own folder.
        let alone = LibrarySender.plan([second], root: card, converterAvailable: true, freeBytes: 1_000_000, own: [second.id: given]).plan
        XCTAssertEqual(folders(alone), [given])
        // A folder given to another album is never taken.
        let clash = LibrarySender.plan([second], root: card, converterAvailable: true, freeBytes: 1_000_000,
                                       reserved: [given.lowercased()], own: [second.id: given]).plan
        XCTAssertFalse(folders(clash).contains(given))
        // Only the album it was given to goes there.
        let other = LibrarySender.plan([first], root: card, converterAvailable: true, freeBytes: 1_000_000, own: [second.id: given]).plan
        XCTAssertEqual(folders(other), [plain])
    }

    /// Two editions of one title on a drive: each is counted in its own folder, whatever the order they
    /// were sent in, and one never makes the other look complete.
    func testTwoEditionsOnADriveAreCountedApart() throws {
        let card = scratch.folder("drive")
        func put(_ folder: String, _ count: Int) -> URL {
            let url = scratch.folder("drive/\(folder)")
            for number in 1...count {
                let file = scratch.add("v23.mp3", to: url, as: "\(number).mp3")
                setTags(["TITLE": "T\(number)", "ARTIST": "Tryo", "ALBUM": "Live", "TRACKNUMBER": "\(number)"], in: file)
            }
            return url
        }
        _ = put("Live", 3)          // the longer edition, sent first
        _ = put("Live (2)", 1)      // the shorter, cut short
        let albums = Scanner.scan(card).albums
        XCTAssertEqual(albums.count, 2)
        let holdings = DriveHoldings(albums, root: card, renamed: [:])
        let key = DriveHoldings.keys(albums[0], renamed: [:])[0]
        XCTAssertEqual(DriveHoldings.keys(albums[1], renamed: [:])[0], key)
        // By its own folder: one of its two tracks.
        XCTAssertEqual(holdings.tracks(of: key, own: "Live (2)", others: ["live"]), 1)
        // Not recorded: the other edition's folder, given to it, does not count.
        XCTAssertEqual(holdings.tracks(of: key, own: nil, others: ["live"]), 1)
        XCTAssertEqual(holdings.tracks(of: key, own: nil, others: ["live", "live (2)"]), 0)
        // Its folder gone: nothing of it there.
        XCTAssertEqual(holdings.tracks(of: key, own: "Gone", others: ["live"]), 0)
        // Nothing known of either: as before, the album of that title.
        XCTAssertEqual(holdings.tracks(of: key, own: nil, others: []), 3)
    }

    /// A folder given to an album is known again only while it is that very folder: not one made since
    /// under its name, nor a link.
    func testAFolderGivenIsKnownByWhenItWasMade() throws {
        let card = scratch.folder("drive")
        let live = scratch.folder("drive/Live")
        let first = try DriveFolders.look(card)
        let mark = try XCTUnwrap(first.mark("Live"))
        XCTAssertEqual(first.folder(marked: mark), "Live")
        // Deleted, then made again under the same name at once.
        let made = try XCTUnwrap(try live.resourceValues(forKeys: [.creationDateKey]).creationDate)
        try FileManager.default.removeItem(at: live)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        let again = try DriveFolders.look(card)
        XCTAssertNil(again.folder(marked: mark))
        XCTAssertTrue(again.names.contains("live"))
        XCTAssertTrue(again.lost(mark))
        // Even given the very date the first one was made: it is another folder.
        try FileManager.default.setAttributes([.creationDate: made], ofItemAtPath: live.path)
        XCTAssertNil(try DriveFolders.look(card).folder(marked: mark))
        // A link under its name is never a folder of its own.
        try FileManager.default.removeItem(at: live)
        try FileManager.default.createSymbolicLink(at: live, withDestinationURL: scratch.folder("elsewhere"))
        let linked = try DriveFolders.look(card)
        XCTAssertNil(linked.mark("Live"))
        XCTAssertTrue(linked.names.contains("live"))
        // A top that cannot be read is said, not taken as empty.
        XCTAssertThrowsError(try DriveFolders.look(card.appendingPathComponent("missing")))
    }

    /// What could not be told is neither taken for the folder given before nor as gone; what is known to be
    /// something else is.
    func testAFolderNotToldApartIsNeitherKeptNorForgotten() {
        var top = DriveFolders()
        top.note("Live", as: .folder("1#7"))
        let mark = top.mark("Live")!
        XCTAssertEqual(top.folder(marked: mark), "Live")
        XCTAssertFalse(top.lost(mark))
        // Its properties could not be read, or the disk does not tell folders apart.
        top.note("Live", as: .unsure)
        XCTAssertNil(top.folder(marked: mark))
        XCTAssertNil(top.mark("Live"))
        XCTAssertFalse(top.lost(mark))
        XCTAssertTrue(top.names.contains("live"))
        // Another folder, a file or a link in its place, or nothing: gone.
        top.note("Live", as: .folder("1#8"))
        XCTAssertTrue(top.lost(mark))
        top.note("Live", as: .other)
        XCTAssertTrue(top.lost(mark))
        XCTAssertTrue(top.names.contains("live"))
        top.note("Live", as: .gone)
        XCTAssertTrue(top.lost(mark))
        XCTAssertFalse(top.names.contains("live"))
    }

    /// An album completed in its folder replaces what was known of that folder: never counted twice, and still
    /// found by its key.
    func testAFolderCompletedIsCountedOnce() {
        var held = DriveHoldings()
        held.add(.init(keys: ["k"], folder: "live", tracks: 1, title: "live"))
        held.add(.init(keys: ["other"], folder: "big", tracks: 6, title: "big"))
        held.replace(.init(keys: ["k"], folder: "live", tracks: 3, title: "live"))
        XCTAssertEqual(held.inFolders["live"], 3)
        XCTAssertEqual(held.tracks(of: "k", own: nil, others: []), 3)
        XCTAssertEqual(held.tracks(of: "k", own: "Live", others: []), 3)
        XCTAssertEqual(held.tracks(of: "other", own: nil, others: []), 6)
        XCTAssertEqual(held.tracks(of: "k", own: nil, others: ["live"]), 0)
        // A second edition of the key, in a folder of its own.
        held.add(.init(keys: ["k"], folder: "live (2)", tracks: 2))
        XCTAssertEqual(held.tracks(of: "k", own: nil, isOthers: { $0 == "live" }), 2)
        XCTAssertEqual(held.titles["live"], ["k"])
        // Sent again under a name of its own: the folder bears that title only.
        held.replace(.init(keys: ["k2", "k"], folder: "live", tracks: 3, title: "live (tryo)"))
        XCTAssertNil(held.titles["live"])
        XCTAssertEqual(held.titles["live (tryo)"], ["k2"])
        XCTAssertEqual(held.titles["big"], ["other"])
        XCTAssertEqual(held.tracks(of: "k", own: nil, others: []), 3)
    }

    /// The badges of a large collection are worked out at once: each album looks only at the folders of its key.
    func testTheStateOfManyAlbumsIsQuickToWorkOut() {
        var held = DriveHoldings()
        var owners: [String: String] = [:]
        for index in 0..<1_000 {
            held.add(.init(keys: ["key\(index)"], folder: "folder \(index)", tracks: 10))
            owners["folder \(index)"] = "album\(index)"
        }
        let started = Date()
        var complete = 0
        for index in 0..<10_000 {
            let id = "album\(index)"
            let there = held.tracks(of: "key\(index % 2_000)", own: nil, isOthers: { owners[$0].map { $0 != id } ?? false })
            if there >= 10 { complete += 1 }
        }
        let took = Date().timeIntervalSince(started)
        print("states of 10000 albums against 1000 folders: \(Int(took * 1000)) ms")
        XCTAssertEqual(complete, 1_000)
        XCTAssertLessThan(took, 0.5)
    }

    /// The album's folder replaced while a file is being prepared: nothing goes into the folder in its place.
    func testAFolderReplacedWhileAFileIsPreparedGetsNothing() throws {
        let card = scratch.folder("drive")
        let source = scratch.folder("lib/Album")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        scratch.add("v23.mp3", to: source, as: "02.mp3")
        let folder = card.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let made = try XCTUnwrap(DriveFolders.pin(folder))
        var plan = ImportPlan(root: card)
        plan.freeBytes = 1_000_000_000
        plan.items = ["01.mp3", "02.mp3"].map {
            ImportPlan.Item(source: source.appendingPathComponent($0), destinationFolder: folder, destinationName: $0,
                            needsConversion: false, originFolder: source)
        }
        var asked = 0
        let report = Importer.run(plan, converter: nil, shouldContinue: {
            asked += 1
            // Once the first file is ready on the Mac: another folder takes the album's place.
            if asked == 2 {
                try? FileManager.default.removeItem(at: folder)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
            return true
        }, anchors: [folder.standardizedFileURL.path: made])
        XCTAssertTrue(report.folderChanged)
        XCTAssertEqual(report.changedCount, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        // Left alone, the same plan goes in.
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let again = try XCTUnwrap(DriveFolders.pin(folder))
        let done = Importer.run(plan, converter: nil, anchors: [folder.standardizedFileURL.path: again])
        XCTAssertEqual(done.changedCount, 2)
    }

    /// The folder moved away once the file is copied there under its hidden name: the file is not given its
    /// name, and nothing of the same name in the folder now at that place is taken away.
    func testAHiddenCopyIsTakenAwayOnlyWhereItWasMade() throws {
        let card = scratch.folder("drive")
        let source = scratch.folder("lib/Album")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        let folder = card.appendingPathComponent("Album", isDirectory: true), moved = card.appendingPathComponent("Moved", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var plan = ImportPlan(root: card)
        plan.freeBytes = 1_000_000_000
        plan.items = [ImportPlan.Item(source: source.appendingPathComponent("01.mp3"), destinationFolder: folder, destinationName: "01.mp3",
                                      needsConversion: false, originFolder: source)]
        var asked = 0, hidden = ""
        let report = Importer.run(plan, converter: nil, shouldContinue: {
            asked += 1
            // The copy is there under its hidden name: the folder goes elsewhere, another takes its place with
            // a file of that very name.
            if let part = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first(where: { $0.hasPrefix(Cleaner.stagingPrefix) }) {
                hidden = part
                try? FileManager.default.moveItem(at: folder, to: moved)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try? Data("mine".utf8).write(to: folder.appendingPathComponent(part))
            }
            return true
        }, anchors: [folder.standardizedFileURL.path: try XCTUnwrap(DriveFolders.pin(folder))])
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(report.folderChanged)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(hidden), encoding: .utf8), "mine")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("01.mp3").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.appendingPathComponent("01.mp3").path))
    }

    /// The destination itself replaced by a link: nothing goes where it leads.
    func testADestinationReplacedByALinkGetsNothing() throws {
        let place = scratch.folder("card/Music"), elsewhere = scratch.folder("elsewhere")
        let source = scratch.folder("lib/Album")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        var plan = ImportPlan(root: place)
        plan.freeBytes = 1_000_000_000
        plan.items = [ImportPlan.Item(source: source.appendingPathComponent("01.mp3"), destinationFolder: place.appendingPathComponent("Album"),
                                      destinationName: "01.mp3", needsConversion: false, originFolder: source)]
        let pin = try XCTUnwrap(DriveFolders.pin(place))
        try FileManager.default.removeItem(at: place)
        try FileManager.default.createSymbolicLink(at: place, withDestinationURL: elsewhere)
        XCTAssertNil(DriveFolders.pin(place))
        XCTAssertFalse(Importer.plainPath(from: place, to: place.appendingPathComponent("Album")))
        let report = Importer.run(plan, converter: nil, rootPin: pin)
        XCTAssertTrue(report.folderChanged)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
        // Even without the pin, no file goes through the link.
        XCTAssertEqual(Importer.run(plan, converter: nil).changedCount, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
    }

    /// An import goes into the folders it found when it was planned, and makes the new ones itself: a folder
    /// put in place of one, or made under a new one's name meanwhile, gets nothing.
    func testAnImportKeepsToTheFoldersItWasPlannedFor() throws {
        let card = scratch.folder("drive")
        let existing = card.appendingPathComponent("Old", isDirectory: true), fresh = card.appendingPathComponent("New", isDirectory: true)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
        var plan = ImportPlan(root: card)
        plan.items = [existing, fresh].map {
            ImportPlan.Item(source: card.appendingPathComponent("x.mp3"), destinationFolder: $0, destinationName: "01.mp3",
                            needsConversion: false, originFolder: card)
        }
        plan.rootPin = DriveFolders.pin(card)
        plan.tops = [existing.standardizedFileURL.path: try XCTUnwrap(DriveFolders.pin(existing))]
        // As planned: the new folder is made, both are pinned.
        guard case .ready(let anchors, let made) = Importer.readyTops(plan, driveThere: { true }) else { return XCTFail("not ready") }
        XCTAssertEqual(anchors.count, 2)
        XCTAssertEqual(made.map(\.url.lastPathComponent), ["New"])
        // Left empty, it is taken away again.
        Importer.takeAwayEmpty(made)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
        // The new one is there already (someone made it): refused.
        try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: false)
        guard case .changed = Importer.readyTops(plan, driveThere: { true }) else { return XCTFail("taken") }
        try FileManager.default.removeItem(at: fresh)
        // Stopped once the new folder is made (it comes first): it is taken away again.
        var asked = 0
        guard case .stopped = Importer.readyTops(plan, driveThere: { true }, shouldContinue: {
            asked += 1
            return !FileManager.default.fileExists(atPath: fresh.path)
        }) else { return XCTFail("not stopped") }
        // Before each folder, then once more when it gives up (a stop is said after a drive gone).
        XCTAssertEqual(asked, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
        // The drive went: said as such.
        guard case .gone = Importer.readyTops(plan, driveThere: { false }) else { return XCTFail("not gone") }
        // The one found was replaced: refused, the new one made for it taken away again.
        try FileManager.default.removeItem(at: existing)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
        guard case .changed = Importer.readyTops(plan, driveThere: { true }) else { return XCTFail("replaced") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
        // A destination that could not be told apart when planned: refused, nothing made where it leads.
        var unknown = plan
        unknown.rootPin = nil
        guard case .changed = Importer.readyTops(unknown, driveThere: { true }) else { return XCTFail("root unknown") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
    }

    /// A folder read twice is the same; another put in its place with the very same files is not.
    func testAFolderPutInPlaceWithTheSameFilesIsAnotherFolder() throws {
        let drive = scratch.folder("pins")
        let folder = drive.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data(repeating: 7, count: 1000).write(to: folder.appendingPathComponent("01.mp3"))
        let first = try XCTUnwrap(DriveFolders.pin(folder))
        XCTAssertEqual(DriveFolders.pin(folder), first)
        let copy = drive.appendingPathComponent("Album.new", isDirectory: true)
        try FileManager.default.copyItem(at: folder, to: copy)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: copy, to: folder)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["01.mp3"])
        XCTAssertNotEqual(DriveFolders.pin(folder), first)
    }

    /// The drive gone while a folder is made: said as gone, never as a folder changed.
    func testAnImportPreparedWhileTheDriveGoesIsSaidGone() throws {
        let card = scratch.folder("card/Music")
        var plan = ImportPlan(root: card)
        plan.items = [ImportPlan.Item(source: card.appendingPathComponent("x.mp3"), destinationFolder: card.appendingPathComponent("New"),
                                      destinationName: "01.mp3", needsConversion: false, originFolder: card)]
        plan.rootPin = DriveFolders.pin(card)
        // There when asked first, gone right after (the folder could not be made, as on a drive pulled out).
        try FileManager.default.createDirectory(at: card.appendingPathComponent("New"), withIntermediateDirectories: false)
        var asked = 0
        guard case .gone = Importer.readyTops(plan, driveThere: { asked += 1; return asked == 1 }) else { return XCTFail("not said gone") }
    }

    /// The destination replaced by a link once planned: no folder is made where it leads.
    func testAnImportMakesNoFolderThroughALinkedDestination() throws {
        let card = scratch.folder("card/Music"), elsewhere = scratch.folder("elsewhere")
        var plan = ImportPlan(root: card)
        plan.items = [ImportPlan.Item(source: card.appendingPathComponent("x.mp3"), destinationFolder: card.appendingPathComponent("New"),
                                      destinationName: "01.mp3", needsConversion: false, originFolder: card)]
        plan.rootPin = DriveFolders.pin(card)
        try FileManager.default.removeItem(at: card)
        try FileManager.default.createSymbolicLink(at: card, withDestinationURL: elsewhere)
        guard case .changed = Importer.readyTops(plan, driveThere: { true }) else { return XCTFail("made through a link") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
    }

    /// The hidden copy itself replaced before it takes its name (its folder untouched): nothing is published,
    /// and the file put in its place is left alone.
    func testAHiddenCopyReplacedIsNeitherPublishedNorTakenAway() throws {
        let card = scratch.folder("drive")
        let source = scratch.folder("lib/Album")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        let folder = card.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var plan = ImportPlan(root: card)
        plan.freeBytes = 1_000_000_000
        plan.items = [ImportPlan.Item(source: source.appendingPathComponent("01.mp3"), destinationFolder: folder, destinationName: "01.mp3",
                                      needsConversion: false, originFolder: source)]
        var hidden = ""
        let report = Importer.run(plan, converter: nil, shouldContinue: {
            if hidden.isEmpty, let part = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first(where: { $0.hasPrefix(Cleaner.stagingPrefix) }) {
                hidden = part
                let url = folder.appendingPathComponent(part)
                try? FileManager.default.removeItem(at: url)
                try? Data("mine".utf8).write(to: url)
            }
            return true
        }, anchors: [folder.standardizedFileURL.path: try XCTUnwrap(DriveFolders.pin(folder))])
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertEqual(report.changedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("01.mp3").path))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(hidden), encoding: .utf8), "mine")
    }

    /// What is read back after a copy is reached without a link only.
    func testAPathThroughALinkIsNotPlain() throws {
        let card = scratch.folder("drive"), elsewhere = scratch.folder("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Disc 1"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: card.appendingPathComponent("Live"), withDestinationURL: elsewhere)
        XCTAssertFalse(Importer.plainPath(from: card, to: card.appendingPathComponent("Live/Disc 1")))
        let real = card.appendingPathComponent("Big/Disc 1")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        XCTAssertTrue(Importer.plainPath(from: card, to: real))
        XCTAssertFalse(Importer.plainPath(from: card, to: card.appendingPathComponent("Missing")))
    }

    /// A link put in the way of a copy (the album's folder, or a disc folder in it) never takes the file elsewhere.
    func testACopyNeverGoesThroughALink() throws {
        let card = scratch.folder("drive"), elsewhere = scratch.folder("elsewhere")
        let source = scratch.folder("lib/Album")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        try FileManager.default.createSymbolicLink(at: card.appendingPathComponent("Album"), withDestinationURL: elsewhere)
        var plan = ImportPlan(root: card)
        plan.freeBytes = 1_000_000_000
        plan.items = [ImportPlan.Item(source: source.appendingPathComponent("01.mp3"),
                                      destinationFolder: card.appendingPathComponent("Album/Disc 1", isDirectory: true),
                                      destinationName: "01.mp3", needsConversion: false, originFolder: source)]
        let report = Importer.run(plan, converter: nil)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
    }

    func testSendingLeavesTheLibraryUntouched() throws {
        let library = scratch.folder("library"), card = scratch.folder("card")
        let album = library.appendingPathComponent("Album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        scratch.add("v23.mp3", to: album, as: "01.mp3")
        scratch.add("v24.mp3", to: album, as: "02.mp3")
        let before = snapshot(library)
        let tracks = LibraryIndex.refresh(folders: [library], known: [], covers: nil).tracks
        let albums = LibraryGrouper.albums(from: tracks)
        let result = LibrarySender.plan(albums, root: card, converterAvailable: false)
        let report = Importer.run(result.plan, converter: nil)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertEqual(report.written.count, 2)
        XCTAssertEqual(snapshot(library), before)
        XCTAssertEqual(Scanner.scan(card).albums.count, 1)
    }
}
