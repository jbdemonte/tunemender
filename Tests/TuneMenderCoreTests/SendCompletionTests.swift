import XCTest
@testable import TuneMenderCore

final class SendCompletionTests: XCTestCase {
    let scratch = Scratch()

    override func setUp() { Profile.current = .readingLossless }
    override func tearDown() { Profile.current = .standard }

    private func track(_ path: String, _ number: Int?, title: String = "", artist: String = "Guns", year: String = "", disc: String = "",
                       duration: Int = 0) -> LibraryTrack {
        LibraryTrack(path: path, size: 100, title: title, artist: artist, album: "Hits", trackNumber: number.map(String.init) ?? "",
                     discNumber: disc, year: year, duration: duration)
    }

    func testNamesAndTags() {
        let card = scratch.folder("card")
        var album = LibraryGrouper.albums(from: [track("/lib/h/Civil War.flac", 2), track("/lib/h/Jungle.flac", 1, title: "Welcome")])[0]
        album.genre = "Rock"
        let known = AlbumCompletion(year: "2004", titles: ["1-2": "Civil War (official)"])
        let plan = LibrarySender.plan([album], root: card, converterAvailable: false, freeBytes: 1_000_000,
                                      completions: [album.matchKey: known]).plan
        XCTAssertEqual(plan.items.map(\.destinationFolder.lastPathComponent), ["Guns - Hits (2004)", "Guns - Hits (2004)"])
        XCTAssertEqual(plan.items.map(\.destinationName), ["01 - Welcome.flac", "02 - Civil War (official).flac"])
        let second = plan.items[1]
        XCTAssertEqual(second.fill["TITLE"], "Civil War (official)")
        XCTAssertEqual(second.fill["TRACKNUMBER"], "2")
        XCTAssertEqual(second.fill["GENRE"], "Rock")
        XCTAssertEqual(second.fill["ARTIST"], "Guns")
        XCTAssertNil(second.fill["DISCNUMBER"])
        XCTAssertEqual(second.set, ["ALBUM": "Hits", "ALBUMARTIST": "Guns", "DATE": "2004"])
        // A year the file already has is left alone; nothing online → the name of the file.
        let dated = LibraryGrouper.albums(from: [track("/lib/h/03 - Guns - Patience.mp3", nil, year: "1991-09-17")])[0]
        let item = LibrarySender.plan([dated], root: card, converterAvailable: false, freeBytes: 1_000_000).plan.items[0]
        XCTAssertNil(item.set["DATE"])
        XCTAssertEqual(item.destinationName, "01 - Patience.mp3")
        XCTAssertEqual(item.destinationFolder.lastPathComponent, "Guns - Hits (1991)")
    }

    func testHundredTracksAndDiscs() {
        let card = scratch.folder("card")
        let many = LibraryGrouper.albums(from: (1...100).map { (n: Int) in track("/lib/m/\(n).mp3", n, title: "T\(n)") })[0]
        let names = LibrarySender.plan([many], root: card, converterAvailable: false, freeBytes: 1_000_000).plan.items.map(\.destinationName)
        XCTAssertEqual(names.first, "001 - T1.mp3")
        XCTAssertEqual(names.sorted(), names)
        let double = LibraryGrouper.albums(from: [track("/lib/d/CD1/a.mp3", 1, title: "Un"), track("/lib/d/CD2/a.mp3", 1, title: "Deux")])[0]
        let items = LibrarySender.plan([double], root: card, converterAvailable: false, freeBytes: 1_000_000).plan.items
        XCTAssertEqual(items.map(\.destinationName), ["1-01 - Un.mp3", "2-01 - Deux.mp3"])
        XCTAssertEqual(items.map { $0.fill["DISCNUMBER"] }, ["1", "2"])
        XCTAssertEqual(LibrarySender.plan([double], root: card, converterAvailable: false, freeBytes: 1_000_000, separator: ". ").plan.items.map(\.destinationName),
                       ["1-01. Un.mp3", "2-01. Deux.mp3"])
        // Same number and title twice: both are sent.
        let twins = LibraryGrouper.albums(from: [track("/lib/t/a.mp3", 1, title: "Un"), track("/lib/t/b.mp3", 1, title: "Un")])[0]
        XCTAssertEqual(LibrarySender.plan([twins], root: card, converterAvailable: false, freeBytes: 1_000_000).plan.items.map(\.destinationName),
                       ["01 - Un.mp3", "01 - Un (2).mp3"])
    }

    func testCompilationFolderAndAlbumArtist() {
        let card = scratch.folder("card")
        let tracks = (1...6).map { LibraryTrack(path: "/lib/c/\($0).mp3", size: 1, title: "T\($0)", artist: "A\($0)", album: "Été",
                                                albumArtist: "Various Artists", trackNumber: String($0)) }
        let album = LibraryGrouper.albums(from: tracks)[0]
        let item = LibrarySender.plan([album], root: card, converterAvailable: false, freeBytes: 1_000_000).plan.items[0]
        XCTAssertEqual(item.destinationFolder.lastPathComponent, "Été")
        XCTAssertEqual(item.fill["ALBUMARTIST"], "Various Artists")
        XCTAssertNil(item.set["ALBUMARTIST"])
        XCTAssertNil(item.fill["ARTIST"])
    }

    func testTheCopyIsCompletedAndTheSourceUntouched() throws {
        let library = scratch.folder("library"), card = scratch.folder("card"), pictures = scratch.folder("pictures")
        let folder = library.appendingPathComponent("Vrac")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = scratch.add("v23.mp3", to: folder, as: "Ma chanson.mp3")
        // The fixture is stripped of what the test wants to see filled.
        let edit = try XCTUnwrap(TagFile(url: source, readOnly: false))
        for key in ["TITLE", "TRACKNUMBER", "GENRE", "DATE", "ALBUMARTIST"] { edit.setProperty(key, "") }
        edit.setProperty("ALBUM", "Essai"); edit.setProperty("ARTIST", "Moi")
        _ = edit.setPictures([])
        XCTAssertTrue(edit.save()); edit.close()
        let before = try Data(contentsOf: source)

        var album = LibraryGrouper.albums(from: LibraryIndex.refresh(folders: [library], known: [], covers: nil).tracks)[0]
        album.genre = "Pop"
        XCTAssertEqual(SendCompletion.needs(album), .init(titles: 1, year: true, cover: true))
        let picture = TestImage.jpeg(600, 600)
        let known = AlbumCompletion(year: "1999", titles: ["1-1": "Le vrai titre"], pictureHash: SendCompletion.keepPicture(picture, in: pictures))
        let plan = LibrarySender.plan([album], root: card, converterAvailable: false, completions: [album.matchKey: known],
                                      picture: { SendCompletion.picture($0, in: pictures) }).plan
        let report = Importer.run(plan, converter: nil)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        let copy = card.appendingPathComponent("Moi - Essai (1999)/01 - Le vrai titre.mp3")
        let file = try XCTUnwrap(TagFile(url: copy, readOnly: true))
        XCTAssertEqual(file.property("TITLE"), "Le vrai titre")
        XCTAssertEqual(file.property("TRACKNUMBER"), "1")
        XCTAssertEqual(file.property("ALBUMARTIST"), "Moi")
        XCTAssertEqual(file.property("DATE"), "1999")
        XCTAssertEqual(file.property("GENRE"), "Pop")
        XCTAssertEqual(file.pictures().count, 1)
        file.close()
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertEqual(SendCompletion.summary(album, known: known).gains, ["1 title found online", "year 1999 found online", "cover found online"])
        XCTAssertEqual(SendCompletion.summary(album, known: nil).lacks, ["year", "cover"])
        XCTAssertEqual(SendCompletion.summary(album, known: nil).gains, ["1 title taken from the file name"])
    }

    func testOnlineSearchTrustsCloseReleasesWithTheSameTrackCount() async throws {
        let pictures = scratch.folder("pictures")
        let album = LibraryGrouper.albums(from: [track("/lib/h/a.flac", 1, duration: 200_000), track("/lib/h/b.flac", 2, duration: 300_000)])[0]
        let http = FakeHTTP()
        for query in CoverSearch.queries(album: "Hits", artist: "Guns") {
            http.responses[CoverSearch.searchURL(query: query).absoluteString] = (Data(#"{"releases": []}"#.utf8), 200)
        }
        func answer(_ releases: String) {
            http.responses[CoverSearch.searchURL(album: "Hits", artist: "Guns").absoluteString] = (Data("{\"releases\": [\(releases)]}".utf8), 200)
        }
        http.responses[CoverSearch.detailsURL("r2").absoluteString] = (Data("""
        {"id": "r2", "title": "Hits", "date": "2004", "media": [{"position": 1, "tracks": [
          {"position": 1, "title": "Welcome to the Jungle", "length": 201000}, {"position": 2, "title": "Civil War", "length": 298500}]}]}
        """.utf8), 200)
        // Same name, same track count, another record: the lengths give it away.
        http.responses[CoverSearch.detailsURL("r9").absoluteString] = (Data("""
        {"id": "r9", "title": "Hits", "media": [{"position": 1, "tracks": [
          {"position": 1, "title": "Autre", "length": 201000}, {"position": 2, "title": "Chose", "length": 240000}]}]}
        """.utf8), 200)
        http.responses["https://coverartarchive.org/release/r2/front-500"] = (Data("image".utf8), 200)
        let search = CoverSearch(http: http, minimumInterval: 0, sleep: { _ in })
        let needs = SendCompletion.needs(album)

        // A weak match, and a close one with another track count: no titles; the year of the close one.
        answer(#"{"id": "r0", "score": 50, "date": "1980", "track-count": 2}, {"id": "r1", "score": 100, "date": "1999", "track-count": 14}"#)
        var found = try await SendCompletion.fetch(album, needs: needs, search: search, pictures: pictures)
        XCTAssertEqual(found, AlbumCompletion(year: "1999"))

        answer(#"{"id": "r1", "score": 100, "date": "1999", "track-count": 14}, {"id": "r9", "score": 100, "track-count": 2}, {"id": "r2", "score": 95, "date": "2004-03-23", "track-count": 2}"#)
        // A new search: the first one remembers its answers.
        found = try await SendCompletion.fetch(album, needs: needs, search: CoverSearch(http: http, minimumInterval: 0, sleep: { _ in }), pictures: pictures)
        XCTAssertEqual(found.year, "2004")
        XCTAssertEqual(found.titles, ["1-1": "Welcome to the Jungle", "1-2": "Civil War"])
        XCTAssertEqual(SendCompletion.picture(found.pictureHash, in: pictures), Data("image".utf8))

        // The cache round-trips.
        let store = scratch.folder("store")
        SendCompletion.save([album.matchKey: found], in: store)
        XCTAssertEqual(SendCompletion.load(in: store), [album.matchKey: found])

        // The network fails: the error comes up, the caller sends with what it has.
        final class Down: HTTPClient, @unchecked Sendable {
            func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) { throw URLError(.notConnectedToInternet) }
        }
        do {
            _ = try await SendCompletion.fetch(album, needs: needs, search: CoverSearch(http: Down()), pictures: pictures)
            XCTFail("should throw")
        } catch {}
    }

    func testM4AIsConvertedToMP3WithItsCover() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        Profile.current = .standard      // MP3 only: the rest is converted.
        let library = scratch.folder("library"), card = scratch.folder("card")
        let folder = library.appendingPathComponent("Surrender")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = scratch.add("aac.m4a", to: folder, as: "10 Surrender.m4a")
        let picture = TestImage.canonical(600)
        let edit = try XCTUnwrap(TagFile(url: source, readOnly: false))
        edit.setProperty("ALBUM", "Surrender"); edit.setProperty("ARTIST", "Chemical"); edit.setProperty("TITLE", "Surrender")
        edit.setProperty("TRACKNUMBER", "10")
        XCTAssertTrue(edit.setSinglePicture(picture, width: 600, height: 600) && edit.save())
        edit.close()
        let album = LibraryGrouper.albums(from: LibraryIndex.refresh(folders: [library], known: [], covers: nil).tracks)[0]
        let plan = LibrarySender.plan([album], root: card, converterAvailable: true).plan
        XCTAssertEqual(plan.items.map(\.needsConversion), [true])
        let report = Importer.run(plan, converter: converter)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        let copy = try XCTUnwrap(TagFile(url: plan.items[0].destination, readOnly: true))
        XCTAssertEqual(plan.items[0].destinationName, "10 - Surrender.mp3")
        XCTAssertEqual(copy.property("TITLE"), "Surrender")
        XCTAssertEqual(copy.pictures().count, 1)
        copy.close()
    }

    /// Acceptance: FLAC files without titles nor cover, numbered by tag, arrive in order, titled, with a cover,
    /// and the card finds nothing to say about the album.
    func testAnUntitledFlacAlbumArrivesClean() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        Profile.current = .standard      // MP3 only: the rest is converted.
        let library = scratch.folder("library"), card = scratch.folder("card"), pictures = scratch.folder("pictures")
        let folder = library.appendingPathComponent("Hits")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Alphabetical order is the reverse of the album's.
        for (name, number) in [("Zebra.flac", "1"), ("Alpha.flac", "2")] {
            let file = try XCTUnwrap(TagFile(url: scratch.add("cd.flac", to: folder, as: name), readOnly: false))
            for key in ["TITLE", "DATE", "GENRE", "ALBUMARTIST", "DISCNUMBER"] { file.setProperty(key, "") }
            file.setProperty("ALBUM", "Hits"); file.setProperty("ARTIST", "Guns"); file.setProperty("TRACKNUMBER", number)
            _ = file.setPictures([])
            XCTAssertTrue(file.save()); file.close()
        }
        var album = LibraryGrouper.albums(from: LibraryIndex.refresh(folders: [library], known: [], covers: nil).tracks)[0]
        album.genre = "Rock"
        let known = AlbumCompletion(year: "2004", pictureHash: SendCompletion.keepPicture(TestImage.jpeg(600, 600), in: pictures))
        let plan = LibrarySender.plan([album], root: card, converterAvailable: true, completions: [album.matchKey: known],
                                      picture: { SendCompletion.picture($0, in: pictures) }).plan
        let report = Importer.run(plan, converter: converter)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        let sent = try XCTUnwrap(Scanner.scan(card).albums.first)
        XCTAssertEqual(sent.folder.lastPathComponent, "Guns - Hits (2004)")
        XCTAssertEqual(sent.tracks.map(\.url.lastPathComponent).sorted(), ["01 - Zebra.mp3", "02 - Alpha.mp3"])
        XCTAssertEqual(sent.tracks.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }.map(\.title), ["Zebra", "Alpha"])
        XCTAssertEqual(sent.diagnostics.map { "\($0)" }, [])
    }
}
