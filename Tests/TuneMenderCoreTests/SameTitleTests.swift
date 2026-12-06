import XCTest
@testable import TuneMenderCore

final class SameTitleTests: XCTestCase {
    var scratch: Scratch!
    var backups: URL!

    override func setUp() { scratch = Scratch(); backups = scratch.folder("backups"); Profile.current = .standard }
    override func tearDown() { scratch = nil; Profile.current = .standard }

    /// A folder of two MP3s with a cover, tagged as given, under `root`.
    func album(_ name: String, title: String, artist: String, year: String = "2000", in root: URL) -> URL {
        let folder = root.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (fixture, file) in [("v23.mp3", "01.mp3"), ("v24.mp3", "02.mp3")] {
            let url = scratch.add(fixture, to: folder, as: file)
            embed(TestImage.canonical(), in: url)
            setTags(["ALBUM": title, "ALBUMARTIST": artist, "DATE": year], in: url)
        }
        return folder
    }

    func flagged(_ albums: [Album]) -> Set<String> {
        Set(albums.filter { $0.has(.sameTitle) }.map(\.folder.lastPathComponent))
    }

    func testSameTitleOfTwoArtistsIsPointedOutAndNamed() {
        let root = scratch.folder("drive")
        let guns = album("Guns", title: "Greatest Hits", artist: "Guns N' Roses", in: root)
        let simon = album("Simon", title: "greatest hits", artist: "Simon & Garfunkel", in: root)
        _ = album("Queen", title: "Greatest Hits II", artist: "Queen", in: root)
        let albums = Scanner.scan(root).albums
        XCTAssertEqual(flagged(albums), ["Guns", "Simon"])
        let names = SameTitle.proposals(for: albums)
        XCTAssertEqual(names[guns.resolvingSymlinksInPath()] ?? names[guns], "Greatest Hits (Guns N' Roses)")
        XCTAssertEqual(names[simon.resolvingSymlinksInPath()] ?? names[simon], "greatest hits (Simon & Garfunkel)")
        XCTAssertEqual(names.count, 2)
    }

    func testSameArtistIsToldApartByYearAndDiscsAreLeftAlone() {
        let root = scratch.folder("drive")
        _ = album("Old", title: "Live", artist: "Band", year: "1980", in: root)
        _ = album("New", title: "Live", artist: "Band", year: "1999", in: root)
        _ = album("CD1", title: "Opera (Disc 1)", artist: "Choir", year: "1990", in: root)
        _ = album("CD2", title: "Opera (Disc 2)", artist: "Choir", year: "1990", in: root)
        let albums = Scanner.scan(root).albums
        XCTAssertEqual(flagged(albums), ["Old", "New"])
        XCTAssertEqual(Set(SameTitle.proposals(for: albums).values), ["Live (1980)", "Live (1999)"])
    }

    func testNothingIsPointedOutWhenThePlayerDoesNotMerge() {
        let root = scratch.folder("drive")
        _ = album("A", title: "Best Of", artist: "One", in: root)
        _ = album("B", title: "Best Of", artist: "Two", in: root)
        var profile = Profile.standard
        profile.distinctTitles = false
        Profile.current = profile
        XCTAssertEqual(flagged(Scanner.scan(root).albums), [])
    }

    func testFixWritesTheNameAndTheCheckGoes() throws {
        let root = scratch.folder("drive")
        let one = album("A", title: "Best Of", artist: "One", in: root)
        _ = album("B", title: "Best Of", artist: "Two", in: root)
        let scanned = Scanner.scan(root).albums
        let target = scanned.first { $0.folder.lastPathComponent == "A" }!
        let plan = try Fixer.plan(for: target, name: SameTitle.proposals(for: scanned)[target.folder])
        XCTAssertEqual(plan.tracksToName.count, 2)
        let report = Fixer.apply([plan], backupRoot: backups)
        XCTAssertTrue(report.failures.isEmpty)
        // Cover and album name on the same two files: two files changed, not four.
        XCTAssertEqual(plan.changedFiles, 2)
        XCTAssertEqual(report.written.count, 2)
        XCTAssertEqual(tags(of: one.appendingPathComponent("01.mp3"))["ALBUM"], "Best Of (One)")
        XCTAssertEqual(tags(of: one.appendingPathComponent("02.mp3"))["ALBUMARTIST"], "One")
        // Told apart: neither album is pointed out any more, and nothing more is proposed.
        let after = Scanner.scan(root).albums
        XCTAssertEqual(flagged(after), [])
        XCTAssertTrue(try Fixer.plan(for: after.first { $0.folder.lastPathComponent == "A" }!, name: nil).tracksToName.isEmpty)
    }

    func testTheMarkIsTakenOffToFindTheAlbumAgain() {
        XCTAssertEqual(SameTitle.plain("Greatest Hits (Simon & Garfunkel)", artist: "Simon & Garfunkel", year: "1972"), "Greatest Hits")
        XCTAssertEqual(SameTitle.plain("Live (1980)", artist: "Band", year: "1980-05-01"), "Live")
        XCTAssertEqual(SameTitle.plain("Live (Band, 1980)", artist: "Band", year: "1980"), "Live")
        // Not a mark of ours: part of the title.
        XCTAssertEqual(SameTitle.plain("Help! (Remastered)", artist: "The Beatles", year: "1965"), "Help! (Remastered)")
        XCTAssertEqual(SameTitle.plain("(1980)", artist: "Band", year: "1980"), "(1980)")
        XCTAssertEqual(LibraryGrouper.matchKey(title: SameTitle.plain("Greatest Hits (Queen)", artist: "Queen", year: ""), artist: "Queen"),
                       LibraryGrouper.matchKey(title: "Greatest Hits", artist: "Queen"))
    }
}
