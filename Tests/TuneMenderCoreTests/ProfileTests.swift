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

    func testAnOlderProfileTurnsEveryStepOn() throws {
        let old = Data(#"{"id":"11111111-2222-3333-4444-555555555555","name":"Ancien","coverMaxSide":600,"convertLossless":true}"#.utf8)
        let profile = try JSONDecoder().decode(Profile.self, from: old)
        XCTAssertTrue(profile.convertsFormats)
        XCTAssertTrue(profile.resizesCovers)
        XCTAssertTrue(profile.embedsCovers)
        XCTAssertTrue(profile.completesTags)
        XCTAssertTrue(profile.renamesFiles)
        XCTAssertTrue(profile.removesJunk)
        XCTAssertFalse(profile.shrinkMP3)
    }

    func testPlainCopyIsFixedAndNotEditable() {
        let plain = Profile.plainCopy
        XCTAssertTrue(plain.isPlainCopy)
        XCTAssertEqual(plain.name, "Plain copy")
        XCTAssertEqual(plain.reads, Set(AudioKind.driveFormats))
        XCTAssertFalse(plain.convertsFormats)
        XCTAssertFalse(plain.resizesCovers)
        XCTAssertFalse(plain.embedsCovers)
        XCTAssertFalse(plain.completesTags)
        XCTAssertFalse(plain.renamesFiles)
        XCTAssertFalse(plain.removesJunk)
        XCTAssertFalse(plain.shrinkMP3)
    }

    /// A switch turned off takes its diagnostic away.
    func testAProfileThatDoesNotConvertFormatsPointsNothingOut() throws {
        let folder = scratch.folder("Formats")
        embed(TestImage.canonical(), in: scratch.add("v23.mp3", to: folder))
        embed(TestImage.canonical(), in: scratch.add("cd.flac", to: folder))
        Profile.current = .standard
        XCTAssertTrue(Scanner.scanAlbum(folder)!.has(.needsConversion))

        var profile = Profile(name: "Sans conversion")
        profile.convertsFormats = false
        Profile.current = profile
        let album = Scanner.scanAlbum(folder)!
        XCTAssertFalse(album.has(.needsConversion))
        XCTAssertTrue(try Fixer.plan(for: album).tracksToConvert.isEmpty)
    }

    func testAProfileThatDoesNotResizeCoversPointsNothingOut() {
        let folder = scratch.folder("Covers")
        embed(TestImage.jpeg(953, 953), in: scratch.add("v23.mp3", to: folder))
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scanAlbum(folder)!.has(.coverTooLarge))

        var profile = Profile.readingLossless
        profile.resizesCovers = false
        Profile.current = profile
        let album = Scanner.scanAlbum(folder)!
        XCTAssertFalse(album.has(.coverTooLarge))
        XCTAssertFalse(album.has(.coverTooHeavy))
        XCTAssertFalse(album.has(.coverNotCanonical))
    }

    func testAProfileThatDoesNotEmbedCoversPointsNothingOut() {
        let missing = scratch.folder("Sans pochette")
        scratch.add("v23.mp3", to: missing)
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scanAlbum(missing)!.has(.coverMissing))

        var profile = Profile.readingLossless
        profile.embedsCovers = false
        Profile.current = profile
        XCTAssertFalse(Scanner.scanAlbum(missing)!.has(.coverMissing))

        let mixed = scratch.folder("Pochettes différentes")
        embed(TestImage.canonical(seed: 1), in: scratch.add("v23.mp3", to: mixed, as: "01.mp3"))
        embed(TestImage.canonical(seed: 2), in: scratch.add("v24.mp3", to: mixed, as: "02.mp3"))
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scanAlbum(mixed)!.has(.coverInconsistent))
        Profile.current = profile
        XCTAssertFalse(Scanner.scanAlbum(mixed)!.has(.coverInconsistent))
    }

    func testAProfileThatDoesNotCompleteTagsPointsNothingOut() {
        let folder = scratch.folder("Tags")
        for name in ["01.mp3", "02.mp3"] {
            let url = scratch.add(name == "01.mp3" ? "v23.mp3" : "v24.mp3", to: folder, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TITLE": "", "ARTIST": "", "ALBUM": name == "01.mp3" ? "" : "Album"], in: url)
        }
        Profile.current = .readingLossless
        let before = Scanner.scanAlbum(folder)!
        XCTAssertTrue(before.has(.missingTags))
        XCTAssertTrue(before.has(.albumTagInconsistent))

        var profile = Profile.readingLossless
        profile.completesTags = false
        Profile.current = profile
        let after = Scanner.scanAlbum(folder)!
        XCTAssertFalse(after.has(.missingTags))
        XCTAssertFalse(after.has(.albumTagInconsistent))
    }

    func testAProfileThatDoesNotCompleteTagsDoesNotPointOutSameTitles() {
        let root = scratch.folder("SameTitle")
        for (name, artist) in [("A", "Artiste"), ("B", "Autre")] {
            let folder = scratch.folder("SameTitle/" + name)
            let url = scratch.add("v23.mp3", to: folder)
            embed(TestImage.canonical(), in: url)
            setTags(["ALBUM": "Album", "ARTIST": artist, "ALBUMARTIST": artist], in: url)
        }
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scan(root).albums.contains { $0.has(.sameTitle) })

        var profile = Profile.readingLossless
        profile.completesTags = false
        Profile.current = profile
        XCTAssertFalse(Scanner.scan(root).albums.contains { $0.has(.sameTitle) })
    }

    func testAProfileThatDoesNotRenameFilesKeepsTheNumbering() throws {
        let folder = scratch.folder("Numbers")
        let first = scratch.add("v23.mp3", to: folder, as: "01.mp3")
        let second = scratch.add("v24.mp3", to: folder, as: "02.mp3")
        for (url, number) in [(first, "1"), (second, "2")] {
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": number], in: url)
        }
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scanAlbum(folder)!.has(.numbering))

        var profile = Profile.readingLossless
        profile.renamesFiles = false
        Profile.current = profile
        let album = Scanner.scanAlbum(folder)!
        XCTAssertFalse(album.has(.numbering))
        XCTAssertTrue(try Fixer.plan(for: album).renumbering.isEmpty)
    }

    func testAProfileThatDoesNotRemoveJunkPointsNothingOut() {
        let folder = scratch.folder("Junk")
        embed(TestImage.canonical(), in: scratch.add("v23.mp3", to: folder))
        try! Data("x".utf8).write(to: folder.appendingPathComponent("notes.wav"))
        Profile.current = .readingLossless
        XCTAssertTrue(Scanner.scanAlbum(folder)!.has(.unsupportedFiles))

        var profile = Profile.readingLossless
        profile.removesJunk = false
        Profile.current = profile
        XCTAssertFalse(Scanner.scanAlbum(folder)!.has(.unsupportedFiles))
    }

    func testPlainCopySendsFilesAsTheyAre() {
        Profile.current = .plainCopy
        let folder = "/collection/Mon Album"
        let tracks = [
            LibraryTrack(path: folder + "/01 - Un.flac", size: 1234, title: "Un", artist: "Artiste",
                         album: "Mon Album", albumArtist: "Artiste", trackNumber: "1"),
            LibraryTrack(path: folder + "/02.flac", size: 5678, title: "Deux", artist: "Artiste",
                         album: "Mon Album", albumArtist: "Artiste", trackNumber: "2"),
        ]
        let album = LibraryGrouper.albums(from: tracks)[0]
        let card = scratch.folder("Card")
        let plan = LibrarySender.plan([album], root: card, converterAvailable: true, freeBytes: 1_000_000).plan
        XCTAssertEqual(plan.items.map(\.destinationName), ["01 - Un.flac", "02.flac"])
        XCTAssertEqual(plan.items.map(\.destinationFolder.lastPathComponent), ["Mon Album", "Mon Album"])
        XCTAssertFalse(plan.items.contains(where: \.needsConversion))
        XCTAssertTrue(plan.items.allSatisfy { $0.fill.isEmpty && $0.set.isEmpty })
        XCTAssertEqual(plan.totalBytes, Int64(1234 + 5678))
    }

    func testPlainCopyPointsNothingOut() {
        let folder = scratch.folder("Plain")
        scratch.add("v23.mp3", to: folder)
        try! Data("x".utf8).write(to: folder.appendingPathComponent("notes.wav"))
        Profile.current = .plainCopy
        let album = Scanner.scanAlbum(folder)!
        XCTAssertEqual(album.diagnostics, [])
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
