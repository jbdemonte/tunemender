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
        XCTAssertEqual(Profile.current.audioQuality, .k192)
        XCTAssertEqual(Profile.current.reads, [.mp3])
        XCTAssertFalse(Profile.current.id3v23)
        XCTAssertFalse(Profile.current.shrinkMP3)
    }

    /// Albums sent to a drive that is not the open one follow its player, for that job only.
    func testProfileOfOneTask() {
        var other = Profile(name: "Other")
        other.coverMaxSide = 300
        Profile.$forTask.withValue(other) { XCTAssertEqual(Profile.current.coverMaxSide, 300) }
        XCTAssertEqual(Profile.current.coverMaxSide, 800)
        Profile.$forTask.withValue(nil) { XCTAssertEqual(Profile.current.coverMaxSide, 800) }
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
        profile.audioQuality = .k128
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
        profile.reads = [.mp3, .flac]
        Profile.current = profile
        XCTAssertEqual(Importer.plan(inputs: [flac], root: root, converterAvailable: true).items.map(\.destinationName), ["cd.flac"])
        profile.reads = [.mp3]
        Profile.current = profile
        let plan = Importer.plan(inputs: [flac], root: root, converterAvailable: true)
        XCTAssertEqual(plan.items.map(\.destinationName), ["cd.mp3"])
        XCTAssertEqual(plan.conversionCount, 1)
        // Without ffmpeg a file the player does not read is refused, and listed.
        let refused = Importer.plan(inputs: [flac], root: root, converterAvailable: false)
        XCTAssertTrue(refused.items.isEmpty)
        XCTAssertEqual(refused.unconvertible, [flac])
    }

    func testAnOlderProfileStillLoadsAndConvertsM4A() throws {
        let old = Data(#"{"id":"11111111-2222-3333-4444-555555555555","name":"Ancien","coverMaxSide":600,"coverMaxKilobytes":0,"convertLossless":true,"shrinkMP3":false,"mp3ThresholdKbps":250}"#.utf8)
        let profile = try JSONDecoder().decode(Profile.self, from: old)
        XCTAssertEqual(profile.coverMaxSide, 600)
        XCTAssertEqual(profile.reads, [.mp3])
        // The quality was a LAME level: 2 and 4 become 192 kbit/s, 5 becomes 128.
        func quality(_ raw: Int) throws -> Compressor.Quality {
            try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"Q","audioQuality":\#(raw)}"#.utf8)).audioQuality
        }
        XCTAssertEqual(try [2, 4, 5, 256].map(quality), [.k192, .k192, .k128, .k256])
        // An MP3 is encoded again from the threshold, and never at or below the bitrate produced.
        var shrinking = Profile(name: "Petit"); shrinking.shrinkMP3 = true; shrinking.mp3ThresholdKbps = 192
        XCTAssertEqual([128, 192, 256, 320].map(shrinking.shrinks), [false, false, true, true])
        let kept = Data(#"{"name":"Garde","convertLossless":false,"convertM4A":false}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: kept).reads, [.mp3, .flac, .m4a])
        let again = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(Profile.Preset.recent.profile))
        XCTAssertEqual(again.reads, [.mp3, .flac, .m4a])
        let card = Scratch().folder("card")
        let album = LibraryGrouper.albums(from: [LibraryTrack(path: "/lib/s/10 Surrender.m4a", size: 1, title: "Surrender", artist: "A", album: "S", trackNumber: "10")])[0]
        XCTAssertEqual(LibrarySender.plan([album], root: card, converterAvailable: true, freeBytes: 1_000).plan.items.map(\.destinationName), ["10 - Surrender.mp3"])
        let refused = LibrarySender.plan([album], root: card, converterAvailable: false, freeBytes: 1_000).plan
        XCTAssertTrue(refused.items.isEmpty)
        XCTAssertEqual(refused.unconvertible.count, 1)
    }

    func testAFormatThePlayerDoesNotReadIsPointedOutOnTheDrive() {
        let folder = scratch.folder("Album")
        scratch.add("cd.flac", to: folder)
        XCTAssertTrue(Scanner.scanAlbum(folder)!.has(.needsConversion))
        XCTAssertEqual(try Fixer.plan(for: Scanner.scanAlbum(folder)!).tracksToConvert.count, 1)
        Profile.current = Profile.Preset.recent.profile
        XCTAssertFalse(Scanner.scanAlbum(folder)!.has(.needsConversion))
        XCTAssertTrue(try Fixer.plan(for: Scanner.scanAlbum(folder)!).tracksToConvert.isEmpty)
    }

    func testPresets() {
        XCTAssertTrue(Profile.Preset.everywhere.profile.id3v23)
        XCTAssertEqual(Profile.Preset.everywhere.profile.coverMaxSide, 500)
        XCTAssertEqual(Profile.Preset.portable.profile.reads, Set(AudioKind.driveFormats))
    }

    func testALongNameKeepsItsExtension() {
        let name = FATName.sanitize(String(repeating: "a", count: 250) + ".mp3")
        XCTAssertEqual(name.count, 200)
        XCTAssertTrue(name.hasSuffix(".mp3"))
        XCTAssertEqual(FATName.sanitize("court.flac"), "court.flac")
        XCTAssertEqual(FATName.sanitize(String(repeating: "b", count: 250)).count, 200)
    }

    func testID3v23IsWrittenWhenTheProfileAsks() throws {
        let folder = scratch.folder("Album")
        let url = scratch.add("v24.mp3", to: folder)
        func version() -> Int { let file = TagFile(url: url, readOnly: true)!; defer { file.close() }; return file.id3v2Version }
        XCTAssertEqual(version(), 4)
        setTags(["TITLE": "Quatre"], in: url)
        XCTAssertEqual(version(), 4)
        var profile = Profile(name: "2.3")
        profile.id3v23 = true
        Profile.current = profile
        let album = Scanner.scanAlbum(folder)!
        var edit = AlbumEdit()
        edit.album = "Trois"
        let report = TagEditor.apply(edit, to: album, backupRoot: scratch.folder("backup"))
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertEqual(version(), 3)
        XCTAssertEqual(tags(of: url)["ALBUM"], "Trois")
        XCTAssertEqual(tags(of: url)["TITLE"], "Quatre")
    }

    /// A stand-in for ffmpeg: says its version, and lists the MP3 encoder or not.
    private func fakeFFmpeg(_ name: String, version: String, encodesMP3: Bool = true) throws -> URL {
        let url = scratch.folder("ffmpeg").appendingPathComponent(name)
        let script = "#!/bin/sh\ncase \"$*\" in *-encoders*) echo ' A....D \(encodesMP3 ? "libmp3lame" : "aac")' ;; *) echo 'ffmpeg version \(version) Copyright' ;; esac\n"
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func testFFmpegChosenThenShippedThenInstalled() throws {
        let chosen = try fakeFFmpeg("chosen", version: "1.0")
        let shipped = try fakeFFmpeg("shipped", version: "9.1")
        let installed = try fakeFFmpeg("installed", version: "3.0")

        var found = try XCTUnwrap(Converter.locate(preferred: chosen.path, bundled: shipped, system: [installed.path]))
        XCTAssertEqual(found.origin, .chosen)
        XCTAssertEqual(found.version, "1.0")

        found = try XCTUnwrap(Converter.locate(preferred: "", bundled: shipped, system: [installed.path]))
        XCTAssertEqual(found.origin, .bundled)
        XCTAssertEqual(found.version, "9.1")
        XCTAssertEqual(found.ffmpeg.path, shipped.path)

        found = try XCTUnwrap(Converter.locate(preferred: "", bundled: nil, system: [installed.path]))
        XCTAssertEqual(found.origin, .system)

        XCTAssertNil(Converter.locate(preferred: "", bundled: nil, system: []))
    }

    func testFFmpegThatCannotEncodeMP3IsPassedOver() throws {
        let chosen = try fakeFFmpeg("chosen", version: "1.0", encodesMP3: false)
        let shipped = try fakeFFmpeg("shipped", version: "9.1")
        let found = try XCTUnwrap(Converter.locate(preferred: chosen.path, bundled: shipped, system: []))
        XCTAssertEqual(found.origin, .bundled)
        // A path that leads nowhere is passed over too.
        XCTAssertEqual(Converter.locate(preferred: "/nowhere/ffmpeg", bundled: shipped, system: [])?.origin, .bundled)
    }
}
