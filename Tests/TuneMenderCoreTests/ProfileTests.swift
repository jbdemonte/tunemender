import XCTest
@testable import TuneMenderCore

final class ProfileTests: XCTestCase {
    let scratch = Scratch()

    override func tearDown() {
        Profile.current = .standard
        super.tearDown()
    }

    func testDefaultsAreTheTestCarLimits() {
        XCTAssertEqual(Profile.current.coverMaxSide, 800)
        XCTAssertNil(Profile.current.coverMaxBytes)
        XCTAssertEqual(Profile.current.audioQuality, .high)
        XCTAssertTrue(Profile.current.convertLossless)
        XCTAssertTrue(Profile.current.convertM4A)
        XCTAssertFalse(Profile.current.shrinkMP3)
    }

    func testValuesAreKeptInRange() {
        var profile = Profile(name: "  ")
        profile.coverMaxSide = 5
        profile.coverMaxKilobytes = -3
        profile.mp3ThresholdKbps = 900
        Profile.current = profile
        XCTAssertEqual(Profile.current.name, "Profile")
        XCTAssertEqual(Profile.current.coverMaxSide, 100)
        XCTAssertEqual(Profile.current.coverMaxKilobytes, 0)
        XCTAssertEqual(Profile.current.mp3ThresholdKbps, 320)
    }

    func testSurvivesSaving() throws {
        var profile = Profile(name: "Autre voiture")
        profile.coverMaxSide = 500
        profile.audioQuality = .compact
        let copy = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(copy, profile)
    }

    func testCoverSideFollowsTheProfile() throws {
        var profile = Profile(name: "Petit écran")
        profile.coverMaxSide = 500
        Profile.current = profile
        let cover = TestImage.jpeg(600, 600)
        XCTAssertTrue(ImageInspector.inspect(cover).isTooLarge)
        let info = ImageInspector.inspect(try CoverNormalizer.normalize(cover))
        XCTAssertEqual([info.width, info.height], [500, 500])
    }

    func testCoverWeightFollowsTheProfile() throws {
        let cover = try CoverNormalizer.normalize(TestImage.jpeg(1200, 1200))
        XCTAssertGreaterThan(cover.count, 4000)
        let folder = scratch.folder("Lourd")
        let file = scratch.add("v23.mp3", to: folder)
        let tags = try XCTUnwrap(TagFile(url: file, readOnly: false))
        XCTAssertTrue(tags.setSinglePicture(cover, width: 800, height: 800) && tags.save())
        tags.close()
        XCTAssertEqual(Scanner.scanAlbum(folder)!.diagnostics.map(\.code), [])

        var profile = Profile(name: "Léger")
        profile.coverMaxKilobytes = max(1, cover.count / 2000)      // Half the current weight.
        Profile.current = profile
        let album = Scanner.scanAlbum(folder)!
        XCTAssertEqual(album.diagnostics.map(\.code), [.coverTooHeavy])
        XCTAssertEqual(album.severity, .warning)

        let lighter = try CoverNormalizer.normalize(cover)
        XCTAssertLessThanOrEqual(lighter.count, profile.coverMaxKilobytes * 1000)
        XCTAssertTrue(ImageInspector.inspect(lighter).isCanonical)
    }

    func testImportConvertsFlacOnlyWhenTheProfileAsks() {
        let source = scratch.folder("Source"), root = scratch.folder("Carte")
        let flac = scratch.add("cd.flac", to: source)
        var profile = Profile(name: "FLAC gardés")
        profile.convertLossless = false
        Profile.current = profile
        XCTAssertEqual(Importer.plan(inputs: [flac], root: root, converterAvailable: true).items.map(\.destinationName), ["cd.flac"])
        profile.convertLossless = true
        Profile.current = profile
        let plan = Importer.plan(inputs: [flac], root: root, converterAvailable: true)
        XCTAssertEqual(plan.items.map(\.destinationName), ["cd.mp3"])
        XCTAssertEqual(plan.conversionCount, 1)
        // Without ffmpeg the file is copied as it is rather than refused.
        let copied = Importer.plan(inputs: [flac], root: root, converterAvailable: false)
        XCTAssertEqual(copied.items.map(\.destinationName), ["cd.flac"])
        XCTAssertTrue(copied.unconvertible.isEmpty)
    }

    func testAnOlderProfileStillLoadsAndConvertsM4A() throws {
        let old = Data(#"{"id":"11111111-2222-3333-4444-555555555555","name":"Ancien","coverMaxSide":600,"coverMaxKilobytes":0,"convertLossless":true,"shrinkMP3":false,"mp3ThresholdKbps":250}"#.utf8)
        let profile = try JSONDecoder().decode(Profile.self, from: old)
        XCTAssertEqual(profile.coverMaxSide, 600)
        XCTAssertTrue(profile.convertLossless)
        XCTAssertTrue(profile.convertM4A)
        let card = Scratch().folder("card")
        let album = LibraryGrouper.albums(from: [LibraryTrack(path: "/lib/s/10 Surrender.m4a", size: 1, title: "Surrender", artist: "A", album: "S", trackNumber: "10")])[0]
        XCTAssertEqual(LibrarySender.plan([album], root: card, converterAvailable: true, freeBytes: 1_000).plan.items.map(\.destinationName), ["10 - Surrender.mp3"])
        XCTAssertEqual(LibrarySender.plan([album], root: card, converterAvailable: false, freeBytes: 1_000).plan.items.map(\.destinationName), ["10 - Surrender.m4a"])
    }
}
