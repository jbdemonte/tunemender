import XCTest
@testable import TuneMenderCore

/// Answers from a table; unknown URLs are 404. Records what was asked.
final class FakeHTTP: HTTPClient, @unchecked Sendable {
    var responses: [String: (Data, Int)] = [:]
    private(set) var requests: [(url: URL, headers: [String: String])] = []

    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        requests.append((url, headers))
        return responses[url.absoluteString] ?? (Data(), 404)
    }
}

/// A clock that only moves when asked to sleep.
final class FakeClock: @unchecked Sendable {
    var time: TimeInterval = 100
    var sleeps: [TimeInterval] = []
}

final class CoverSearchTests: XCTestCase {
    let releasesJSON = Data("""
    {"releases": [
      {"id": "r1", "title": "Cabrel 77-87", "date": "1987-10-05", "country": "FR", "track-count": 14,
       "artist-credit": [{"name": "Francis Cabrel"}], "release-group": {"id": "g1"}},
      {"id": "r2", "title": "Cabrel 77-87", "date": "1990", "track-count": 15,
       "artist-credit": [{"name": "Francis Cabrel"}], "release-group": {"id": "g1"}},
      {"id": "r3", "title": "Autre", "release-group": {"id": "g2"}}
    ]}
    """.utf8)

    func makeSearch(_ http: FakeHTTP, contact: String = "", clock: FakeClock = FakeClock()) -> CoverSearch {
        CoverSearch(http: http, contact: contact, now: { clock.time },
                    sleep: { clock.sleeps.append($0); clock.time += $0 })
    }

    func testBestCoverTrustsOnlyCloseMatches() async throws {
        let json = Data("""
        {"releases": [
          {"id": "r1", "score": 100, "title": "Olympia", "release-group": {"id": "g1"}},
          {"id": "r2", "score": 95, "title": "Olympia", "release-group": {"id": "g1"}},
          {"id": "r3", "score": 60, "title": "Autre chose", "release-group": {"id": "g3"}}
        ]}
        """.utf8)
        let http = FakeHTTP()
        // The looser queries tried after the exact one find nothing.
        for query in CoverSearch.queries(album: "Olympia", artist: "Brel") {
            http.responses[CoverSearch.searchURL(query: query).absoluteString] = (Data(#"{"releases": []}"#.utf8), 200)
        }
        http.responses[CoverSearch.searchURL(album: "Olympia", artist: "Brel").absoluteString] = (json, 200)
        // Only the weak match has a picture: nothing is taken.
        http.responses["https://coverartarchive.org/release/r3/front-500"] = (Data("faux".utf8), 200)
        var found = try await makeSearch(http).bestCover(album: "Olympia", artist: "Brel")
        XCTAssertNil(found)
        XCTAssertFalse(http.requests.contains { $0.url.absoluteString.contains("r3") })
        // The second close match has one.
        http.responses["https://coverartarchive.org/release/r2/front-500"] = (Data("bon".utf8), 200)
        found = try await makeSearch(http).bestCover(album: "Olympia", artist: "Brel")
        XCTAssertEqual(found, Data("bon".utf8))
        // Else the picture of the release group.
        http.responses["https://coverartarchive.org/release/r2/front-500"] = nil
        http.responses["https://coverartarchive.org/release-group/g1/front-500"] = (Data("groupe".utf8), 200)
        found = try await makeSearch(http).bestCover(album: "Olympia", artist: "Brel")
        XCTAssertEqual(found, Data("groupe".utf8))
    }

    func testQueries() {
        XCTAssertEqual(CoverSearch.query(album: "Cabrel 77-87", artist: "Francis Cabrel"),
                       #"release:"Cabrel 77\-87" AND artist:"Francis Cabrel""#)
        for various in ["", "Various", "various artists", "VA", "Divers"] {
            XCTAssertEqual(CoverSearch.query(album: "Hits", artist: various), #"release:"Hits""#)
        }
        XCTAssertEqual(CoverSearch.query(album: #"What? "Yes" (Deluxe)"#, artist: "AC/DC"),
                       #"release:"What\? \"Yes\" \(Deluxe\)" AND artist:"AC\/DC""#)
        let url = CoverSearch.searchURL(album: "A & B", artist: "")
        XCTAssertEqual(url.host, "musicbrainz.org")
        XCTAssertTrue(url.absoluteString.hasPrefix("https://musicbrainz.org/ws/2/release/?"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "query" }?.value, #"release:"A \& B""#)
        XCTAssertEqual(items.first { $0.name == "fmt" }?.value, "json")
        XCTAssertEqual(items.first { $0.name == "limit" }?.value, "10")
    }

    func testUserAgentWithAndWithoutContact() async throws {
        XCTAssertEqual(CoverSearch.userAgent(contact: "  "), "TuneMender/0.1")
        XCTAssertEqual(CoverSearch.userAgent(contact: "https://example.org"), "TuneMender/0.1 ( https://example.org )")
        let http = FakeHTTP()
        http.responses[CoverSearch.searchURL(album: "X", artist: "").absoluteString] = (Data(#"{"releases": []}"#.utf8), 200)
        _ = try await makeSearch(http, contact: "moi").search(album: "X", artist: "")
        XCTAssertEqual(http.requests[0].headers["User-Agent"], "TuneMender/0.1 ( moi )")
    }

    func testKeepsOnlyReleasesWithAPicture() async throws {
        let http = FakeHTTP()
        http.responses[CoverSearch.searchURL(album: "Cabrel 77-87", artist: "Francis Cabrel").absoluteString] = (releasesJSON, 200)
        http.responses["https://coverartarchive.org/release/r2/front-250"] = (Data("thumb".utf8), 200)
        let results = try await makeSearch(http).search(album: "Cabrel 77-87", artist: "Francis Cabrel")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].mbid, "r2")
        XCTAssertEqual(results[0].kind, "release")
        XCTAssertEqual(results[0].title, "Cabrel 77-87")
        XCTAssertEqual(results[0].artist, "Francis Cabrel")
        XCTAssertEqual(results[0].year, "1990")
        XCTAssertEqual(results[0].trackCount, 15)
        XCTAssertEqual(results[0].thumbnail, Data("thumb".utf8))
    }

    func testQueriesGoFromExactToLoose() {
        XCTAssertEqual(CoverSearch.queries(album: "Cabrel 77-87", artist: "Francis Cabrel"), [
            #"release:"Cabrel 77\-87" AND artist:"Francis Cabrel""#,
            #"release:"77\-87" AND artist:"Francis Cabrel""#,
            #"release:(Cabrel 77\-87) AND artist:(Francis Cabrel)"#,
        ])
        XCTAssertEqual(CoverSearch.queries(album: "X", artist: ""), [#"release:"X""#])
        XCTAssertEqual(CoverSearch.queries(album: "Best Of", artist: "Various"), [#"release:"Best Of""#, "release:(Best Of)"])
    }

    func testTriesTheTitleWithoutTheArtistName() async throws {
        let http = FakeHTTP()
        let queries = CoverSearch.queries(album: "Cabrel 77-87", artist: "Francis Cabrel")
        http.responses[CoverSearch.searchURL(query: queries[0]).absoluteString] = (Data(#"{"releases": []}"#.utf8), 200)
        http.responses[CoverSearch.searchURL(query: queries[1]).absoluteString] = (releasesJSON, 200)
        http.responses["https://coverartarchive.org/release/r1/front-250"] = (Data("thumb".utf8), 200)
        let results = try await makeSearch(http).search(album: "Cabrel 77-87", artist: "Francis Cabrel")
        XCTAssertEqual(results.map(\.mbid), ["r1"])
    }

    func testFallsBackToReleaseGroups() async throws {
        let http = FakeHTTP()
        http.responses[CoverSearch.searchURL(album: "Cabrel 77-87", artist: "").absoluteString] = (releasesJSON, 200)
        http.responses["https://coverartarchive.org/release-group/g1/front-250"] = (Data("group".utf8), 200)
        let results = try await makeSearch(http).search(album: "Cabrel 77-87", artist: "")
        XCTAssertEqual(results.map(\.id), ["release-group/g1"])
        // g1 is asked once although two releases share it.
        XCTAssertEqual(http.requests.filter { $0.url.path.contains("release-group/g1") }.count, 1)
    }

    func testDownloadPrefers1200ThenOriginal() async throws {
        let candidate = CoverCandidate(kind: "release", mbid: "r1", title: "", artist: "", year: "", country: "", trackCount: 0, thumbnail: Data())
        let http = FakeHTTP()
        http.responses["https://coverartarchive.org/release/r1/front"] = (Data("full".utf8), 200)
        let fullOnly = try await makeSearch(http).download(candidate)
        XCTAssertEqual(fullOnly, Data("full".utf8))
        http.responses["https://coverartarchive.org/release/r1/front-1200"] = (Data("1200".utf8), 200)
        let preferred = try await makeSearch(http).download(candidate)
        XCTAssertEqual(preferred, Data("1200".utf8))
    }

    func testErrors() async {
        let http = FakeHTTP()
        let url = CoverSearch.searchURL(album: "X", artist: "").absoluteString
        http.responses[url] = (Data(), 503)
        do { _ = try await makeSearch(http).search(album: "X", artist: ""); XCTFail("expected an error") } catch {
            XCTAssertEqual(error.localizedDescription, "MusicBrainz est momentanément indisponible")
        }
        http.responses[url] = (Data("not json".utf8), 200)
        do { _ = try await makeSearch(http).search(album: "X", artist: ""); XCTFail("expected an error") } catch {
            XCTAssertEqual(error.localizedDescription, "Réponse illisible")
        }
    }

    func testRetriesWhenMusicBrainzAnswers503() async throws {
        final class Flaky: HTTPClient, @unchecked Sendable {
            var calls = 0
            func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
                calls += 1
                return calls == 1 ? (Data(), 503) : (Data(#"{"releases": []}"#.utf8), 200)
            }
        }
        let http = Flaky(), clock = FakeClock()
        let search = CoverSearch(http: http, now: { clock.time }, sleep: { clock.sleeps.append($0); clock.time += $0 })
        let results = try await search.search(album: "X", artist: "")
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(http.calls, 2)
        XCTAssertEqual(clock.sleeps, [1.0])
    }

    func testAtMostOneMusicBrainzRequestPerSecond() async throws {
        let http = FakeHTTP(), clock = FakeClock()
        for name in ["X", "Y", "Z"] {
            http.responses[CoverSearch.searchURL(album: name, artist: "").absoluteString] = (Data(#"{"releases": []}"#.utf8), 200)
        }
        let search = makeSearch(http, clock: clock)
        _ = try await search.search(album: "X", artist: "")
        XCTAssertEqual(clock.sleeps, [])
        clock.time += 0.25
        _ = try await search.search(album: "Y", artist: "")
        XCTAssertEqual(clock.sleeps.count, 1)
        XCTAssertEqual(clock.sleeps.first ?? 0, 0.75, accuracy: 0.001)
        clock.time += 5
        _ = try await search.search(album: "Z", artist: "")
        XCTAssertEqual(clock.sleeps.count, 1)
        // The same search again is answered from memory: nothing goes out.
        let sent = http.requests.count
        _ = try await search.search(album: "X", artist: "")
        XCTAssertEqual(http.requests.count, sent)
    }

    func testReadsTheOfficialTrackList() async throws {
        let http = FakeHTTP()
        http.responses[CoverSearch.detailsURL("r1").absoluteString] = (Data("""
        {"id": "r1", "title": "Duos", "date": "1999-03-01", "artist-credit": [{"name": "Various Artists", "joinphrase": ""}],
         "media": [
          {"position": 1, "tracks": [
            {"position": 1, "title": "Un", "length": 180000, "artist-credit": [{"name": "A", "joinphrase": " & "}, {"name": "B"}]},
            {"position": 2, "title": "Deux", "length": null}]},
          {"position": 2, "tracks": [{"position": 1, "title": "Trois", "length": 200000, "artist-credit": [{"name": "C"}]}]}
         ]}
        """.utf8), 200)
        let details = try await makeSearch(http).details("r1")
        XCTAssertEqual(details.title, "Duos")
        XCTAssertEqual(details.year, "1999")
        XCTAssertEqual(details.tracks, [
            ReleaseTrack(disc: 1, position: 1, title: "Un", artist: "A & B", lengthMilliseconds: 180000),
            ReleaseTrack(disc: 1, position: 2, title: "Deux", artist: "Various Artists", lengthMilliseconds: 0),
            ReleaseTrack(disc: 2, position: 1, title: "Trois", artist: "C", lengthMilliseconds: 200000),
        ])
    }

    func testReleasesAreListedWithoutACover() async throws {
        let http = FakeHTTP()
        http.responses[CoverSearch.searchURL(album: "Cabrel 77-87", artist: "").absoluteString] = (releasesJSON, 200)
        let found = try await makeSearch(http).releases(album: "Cabrel 77-87", artist: "")
        XCTAssertEqual(found.map(\.mbid), ["r1", "r2", "r3"])
        XCTAssertEqual(found[0].trackCount, 14)
    }

    private func file(_ name: String, number: String, length: Int) -> Track {
        Track(url: URL(fileURLWithPath: "/album/\(name)"), kind: .mp3, title: "", artist: "", album: "", albumArtist: "",
              trackNumber: number, year: "", sampleRate: 44100, lengthMilliseconds: length, flacHasID3v2: false, pictures: [])
    }

    func testMatchPicksTheDiscWithTheClosestDurations() {
        func track(_ disc: Int, _ position: Int, _ title: String, _ length: Int) -> ReleaseTrack {
            ReleaseTrack(disc: disc, position: position, title: title, artist: "", lengthMilliseconds: length)
        }
        let details = ReleaseDetails(mbid: "r", title: "", artist: "", year: "", tracks: [
            track(1, 1, "A1", 100_000), track(1, 2, "A2", 200_000),
            track(2, 1, "B1", 300_000), track(2, 2, "B2", 150_000),
        ])
        // Listed out of order: the track numbers decide.
        let second = [file("x.mp3", number: "2/2", length: 151_000), file("y.mp3", number: "1/2", length: 299_000)]
        let matched = details.match(second)
        XCTAssertEqual(matched[second[0].url]?.title, "B2")
        XCTAssertEqual(matched[second[1].url]?.title, "B1")
        // No usable numbers and no disc of that size: every disc in a row, files in order.
        let three = [file("a.mp3", number: "", length: 0), file("b.mp3", number: "", length: 0), file("c.mp3", number: "", length: 0)]
        XCTAssertEqual(three.map { details.match(three)[$0.url]?.title }, ["A1", "A2", "B1"])
    }
}
