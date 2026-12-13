import XCTest
@testable import TuneMenderCore

final class AlbumTests: XCTestCase {
    var scratch: Scratch!
    var backups: URL!

    override func setUp() {
        scratch = Scratch()
        backups = scratch.folder("backups")
        // These tests are about covers and tags, on a player that reads FLAC and M4A.
        Profile.current = .readingLossless
    }
    override func tearDown() { scratch = nil; Profile.current = .standard }

    /// An album of two MP3s carrying `cover` (nil: no picture).
    func makeAlbum(_ name: String = "Album", cover: Data? = TestImage.canonical()) -> URL {
        let folder = scratch.folder(name)
        for (fixture, file) in [("v23.mp3", "01.mp3"), ("v24.mp3", "02.mp3")] {
            let url = scratch.add(fixture, to: folder, as: file)
            if let cover { embed(cover, in: url) }
        }
        return folder
    }

    func scan(_ folder: URL) -> Album { Scanner.scanAlbum(folder)! }

    // MARK: Reading

    func testReadsTagsAndProperties() {
        let folder = scratch.folder("A")
        for fixture in ["v23.mp3", "v24.mp3", "cd.flac", "aac.m4a"] {
            let track = Scanner.readTrack(scratch.add(fixture, to: folder))!.track
            XCTAssertEqual(track.title, "Titre", fixture)
            XCTAssertEqual(track.artist, "Artiste", fixture)
            XCTAssertEqual(track.album, "Album", fixture)
            XCTAssertEqual(track.albumArtist, "Groupe", fixture)
            XCTAssertEqual(track.trackNumber, "3", fixture)
            XCTAssertEqual(track.year, "2020", fixture)
            XCTAssertEqual(track.sampleRate, 44100, fixture)
            XCTAssertEqual(Double(track.lengthMilliseconds), 1000, accuracy: 120, fixture)
        }
    }

    func testFolderWithoutAudioIsNotAnAlbum() {
        let folder = scratch.folder("Empty")
        try! Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        XCTAssertNil(Scanner.scanAlbum(folder))
    }

    func testScanFindsNestedAlbumsAndSkipsHidden() {
        let root = scratch.folder("card")
        let outer = root.appendingPathComponent("Box"), cd1 = outer.appendingPathComponent("CD1")
        let hidden = root.appendingPathComponent(".Trashes")
        for folder in [cd1, hidden] { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        scratch.add("v23.mp3", to: cd1)
        scratch.add("v23.mp3", to: hidden)
        scratch.add("v23.mp3", to: cd1, as: "._v23.mp3")
        let albums = Scanner.scan(root).albums
        XCTAssertEqual(albums.map(\.folder.lastPathComponent), ["CD1"])
        XCTAssertEqual(albums[0].tracks.count, 1)
    }

    func testScanDoesNotWrite() {
        let folder = makeAlbum()
        let file = folder.appendingPathComponent("01.mp3")
        let before = (try! Data(contentsOf: file), modificationDate(file))
        _ = Scanner.scan(scratch.url)
        XCTAssertEqual(try! Data(contentsOf: file), before.0)
        XCTAssertEqual(modificationDate(file), before.1)
    }

    // MARK: Diagnostics

    func testConformingAlbumIsOK() {
        let album = scan(makeAlbum())
        XCTAssertEqual(album.diagnostics, [])
        XCTAssertEqual(album.severity, .ok)
    }

    func testCoverMissing() {
        let album = scan(makeAlbum(cover: nil))
        XCTAssertEqual(codes(album), [.coverMissing])
        XCTAssertEqual(album.severity, .blocking)
    }

    func testCoverTooLarge() {
        let album = scan(makeAlbum(cover: TestImage.jpeg(953, 953)))
        XCTAssertEqual(codes(album), [.coverTooLarge])
        XCTAssertEqual(album.diagnostics[0].message, "Cover too large (953×953)")
    }

    func testCoverPartial() {
        let folder = makeAlbum()
        scratch.add("cd.flac", to: folder, as: "03.flac")
        let album = scan(folder)
        XCTAssertEqual(codes(album), [.coverPartial])
        XCTAssertEqual(album.diagnostics[0].message, "Cover missing on 1 track")
    }

    func testNeedsConversion() {
        let folder = makeAlbum()
        embed(TestImage.canonical(), in: scratch.add("vorbis.ogg", to: folder))
        let album = scan(folder)
        XCTAssertEqual(codes(album), [.needsConversion])
        XCTAssertEqual(album.severity, .blocking)
    }

    /// The car plays 192 kHz FLAC without trouble: it is not reported.
    func testHiResAudioIsFine() {
        let folder = scratch.folder("HiRes")
        embed(TestImage.canonical(), in: scratch.add("hires.flac", to: folder))
        XCTAssertEqual(codes(scan(folder)), [])
    }

    func testCoverWithAnEmptySegmentIsAWarning() {
        let folder = scratch.folder("Damaged")
        embed(TestImage.withoutJFIF(TestImage.canonical(), emptySegment: true), in: scratch.add("cd.flac", to: folder))
        let album = scan(folder)
        XCTAssertEqual(codes(album), [.coverDamaged])
        XCTAssertEqual(album.severity, .warning)
        // An Exif header alone is displayed by the car: only worth normalizing.
        let other = scratch.folder("Exif")
        embed(TestImage.withoutJFIF(TestImage.canonical(), emptySegment: false), in: scratch.add("cd.flac", to: other))
        XCTAssertEqual(codes(scan(other)), [.coverNotCanonical])
    }

    func testCoverInconsistent() {
        let folder = makeAlbum()
        embed(TestImage.canonical(seed: 10), in: folder.appendingPathComponent("02.mp3"))
        XCTAssertEqual(codes(scan(folder)), [.coverInconsistent])
    }

    func testAlbumTagInconsistent() {
        let folder = makeAlbum()
        setTags(["ALBUM": "Autre"], in: folder.appendingPathComponent("02.mp3"))
        XCTAssertEqual(codes(scan(folder)), [.albumTagInconsistent])
    }

    func testMissingTags() {
        let folder = makeAlbum()
        setTags(["TITLE": ""], in: folder.appendingPathComponent("02.mp3"))
        let album = scan(folder)
        XCTAssertEqual(codes(album), [.missingTags])
        XCTAssertEqual(album.diagnostics[0].message, "Title or artist missing on 1 track")
    }

    func testCoverNotCanonical() {
        for cover in [TestImage.jpeg(300, 300, progressive: true), TestImage.png(300, 300),
                      TestImage.withoutJFIF(TestImage.canonical(), emptySegment: false)] {
            let album = scan(makeAlbum(UUID().uuidString, cover: cover))
            XCTAssertEqual(codes(album), [.coverNotCanonical])
            XCTAssertEqual(album.severity, .info)
        }
    }

    func testWrongPictureTypeAndTwoPicturesAreNotCanonical() {
        let wrongType = makeAlbum("Type")
        embed(TestImage.canonical(), type: "Other", in: wrongType.appendingPathComponent("01.mp3"))
        XCTAssertEqual(codes(scan(wrongType)), [.coverNotCanonical])

        let two = makeAlbum("Two")
        let cover = RawPicture(data: TestImage.canonical(), mime: "image/jpeg", type: "Front Cover")
        embed([cover, cover], in: two.appendingPathComponent("01.mp3"))
        XCTAssertEqual(codes(scan(two)), [.coverNotCanonical])
    }

    func testFlacWithID3AndUnsupportedFiles() {
        let folder = scratch.folder("Mixed")
        embed(TestImage.canonical(), in: scratch.add("id3prefix.flac", to: folder))
        try! Data("x".utf8).write(to: folder.appendingPathComponent("old.wma"))
        let album = scan(folder)
        XCTAssertEqual(codes(album), [.flacWithID3, .unsupportedFiles])
        XCTAssertEqual(album.unsupportedFileCount, 1)
    }

    // MARK: Cover source

    func testSourcePrefersUserChoice() throws {
        let album = scan(makeAlbum())
        let chosen = TestImage.canonical(seed: 20)
        XCTAssertEqual(try Fixer.plan(for: album, chosen: chosen).target, chosen)
    }

    func testSourceUsesMostCommonEmbeddedPicture() throws {
        let folder = makeAlbum()
        let other = TestImage.canonical(seed: 30)
        embed(other, in: folder.appendingPathComponent("02.mp3"))
        embed(other, in: scratch.add("cd.flac", to: folder, as: "03.flac"))
        XCTAssertEqual(try Fixer.plan(for: scan(folder)).target, other)
    }

    func testSourceFallsBackToFolderImage() throws {
        let folder = makeAlbum(cover: nil)
        let covers = folder.appendingPathComponent("Covers")
        try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        try TestImage.jpeg(1000, 1000).write(to: covers.appendingPathComponent("Front.JPG"))
        let plan = try Fixer.plan(for: scan(folder))
        XCTAssertEqual(plan.targetInfo?.width, 800)
        XCTAssertEqual(plan.tracksToWrite.count, 2)
        XCTAssertFalse(plan.needsManualCover)
    }

    func testNoSourceMeansManualCover() throws {
        let plan = try Fixer.plan(for: scan(makeAlbum(cover: nil)))
        XCTAssertNil(plan.target)
        XCTAssertTrue(plan.isEmpty)
        XCTAssertTrue(plan.needsManualCover)
    }

    // MARK: Writing

    /// An old rip with ID3v1 tags only: the ID3v2 tag made for the picture must not hide them.
    func testCoverOnAnID3v1OnlyFileKeepsItsTags() throws {
        let folder = scratch.folder("Old")
        let url = scratch.add("v1.mp3", to: folder)
        let before = tags(of: url)
        XCTAssertEqual(before["TITLE"], "Titre")
        XCTAssertEqual(before["ARTIST"], "Artiste")
        embed(TestImage.canonical(), in: url)
        XCTAssertEqual(tags(of: url), before)
        XCTAssertEqual(scan(folder).tracks[0].pictures.count, 1)
    }

    /// Tracks numbered straight through, with different disc numbers on some: "Fix" makes it one disc,
    /// in the tags and in the names. A real double album is left alone.
    func testFixRemovesStrayDiscNumbers() throws {
        let folder = scratch.folder("Top")
        for (name, number, disc) in [("1-01 - A.mp3", "1/3", "1"), ("2-02 - B.mp3", "2/3", "2"), ("1-03 - C.mp3", "3/3", "")] {
            let url = scratch.add("v23.mp3", to: folder, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        let album = scan(folder)
        XCTAssertTrue(album.has(.numbering))
        let plan = try Fixer.plan(for: album)
        XCTAssertEqual(plan.renumbering.map(\.name), ["01 - A.mp3", "03 - C.mp3", "02 - B.mp3"])
        let report = Fixer.apply([plan], backupRoot: backups, converter: nil)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        let fixed = scan(folder)
        XCTAssertEqual(fixed.tracks.map(\.url.lastPathComponent), ["01 - A.mp3", "02 - B.mp3", "03 - C.mp3"])
        XCTAssertEqual(fixed.tracks.map(\.discNumber), ["", "", ""])
        XCTAssertEqual(fixed.tracks.map(\.title), ["Titre", "Titre", "Titre"])
        XCTAssertFalse(fixed.has(.numbering))

        let double = scratch.folder("Double")
        for (name, number, disc) in [("1-01 - A.mp3", "1", "1"), ("2-01 - B.mp3", "1", "2")] {
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: scratch.add("v23.mp3", to: double, as: name))
        }
        XCTAssertFalse(scan(double).has(.numbering))

        // What is left of a double album: each track has its own number, yet the discs are real.
        let rest = scratch.folder("Rest")
        for (name, number, disc) in [("1-05 - A.mp3", "5", "1"), ("1-06 - B.mp3", "6", "1"), ("2-01 - C.mp3", "1", "2")] {
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: scratch.add("v23.mp3", to: rest, as: name))
        }
        XCTAssertFalse(scan(rest).has(.numbering))

        // "10-4 Good Buddy": the title starts with a number, 10 is no disc of the album.
        let title = scratch.folder("Title")
        for (name, number, disc) in [("10-4 Good Buddy.mp3", "4", "1"), ("01 A.mp3", "1", "1"), ("02 B.mp3", "2", "2"), ("03 C.mp3", "3", "1")] {
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: scratch.add("v23.mp3", to: title, as: name))
        }
        XCTAssertTrue(Numbering.fixes(for: scan(title)).allSatisfy { $0.name == $0.track.url.lastPathComponent })
    }

    func testAStopRightBeforeAFileChangesLeavesItAsItWas() throws {
        // Asked once all that comes before is done (reading, the journal, the backup of the pictures),
        // right before the file is saved or moved.
        let folder = scratch.folder("Stops")
        let url = scratch.add("v23.mp3", to: folder, as: "1-01 - A.mp3")
        embed(TestImage.canonical(), in: url)
        setTags(["TRACKNUMBER": "1/2", "DISCNUMBER": "1"], in: url)
        setTags(["TRACKNUMBER": "2/2", "DISCNUMBER": "2"], in: scratch.add("v24.mp3", to: folder, as: "2-02 - B.mp3"))
        let album = scan(folder)
        let backup = try BackupSession(root: backups)
        let before = tags(of: url)
        let pictures = TagFile(url: url, readOnly: true).map { file in defer { file.close() }; return file.pictures().map(\.data) }

        let fix = try XCTUnwrap(Numbering.fixes(for: album).first { $0.track.url == url })
        XCTAssertThrowsError(try Fixer.renumber(fix, backup: backup, goOn: { false })) { XCTAssertTrue($0 is JobStopped) }
        XCTAssertThrowsError(try Fixer.name(album.tracks[0], album: "Other", backup: backup, goOn: { false })) { XCTAssertTrue($0 is JobStopped) }
        XCTAssertThrowsError(try Fixer.writeCover(TestImage.jpeg(500, 500), to: album.tracks[0], album: album, backup: backup, goOn: { false }))
        XCTAssertThrowsError(try TagEditor.write(["TITLE": "Other"], to: album.tracks[0], backup: backup, goOn: { false }))
        XCTAssertEqual(tags(of: url), before)
        XCTAssertEqual(TagFile(url: url, readOnly: true).map { file in defer { file.close() }; return file.pictures().map(\.data) }, pictures)

        // The new name first, after the journal; then the stop comes right before the disc number goes:
        // the disc number left still tells the next look that the album needs fixing.
        var looks = 0
        XCTAssertThrowsError(try Fixer.renumber(fix, backup: backup, goOn: { looks += 1; return looks == 1 })) { XCTAssertTrue($0 is JobStopped) }
        let renamed = folder.appendingPathComponent(fix.name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(tags(of: renamed)["DISCNUMBER"], "1")
    }

    func testARenumberingStoppedAmongTheNamesIsFinishedTheNextTime() throws {
        // A track without its disc number among them: once the others lose theirs, the album would look
        // sound with "2-03 - C.mp3" left. Every name is given before any disc number goes.
        let folder = scratch.folder("Halfway")
        for (name, number, disc) in [("1-01 - A.mp3", "1", "1"), ("2-02 - B.mp3", "2", "2"), ("2-03 - C.mp3", "3", "")] {
            let url = scratch.add("v23.mp3", to: folder, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        let plan = try Fixer.plan(for: scan(folder))
        XCTAssertEqual(plan.renumbering.map(\.name), ["01 - A.mp3", "02 - B.mp3", "03 - C.mp3"])
        // Stopped once B has lost its disc number (a track at a time, C would keep its old name for good).
        let b = folder.appendingPathComponent("02 - B.mp3")
        let stopped = Fixer.apply([plan], backupRoot: backups, converter: nil, shouldContinue: {
            !(FileManager.default.fileExists(atPath: b.path) && self.tags(of: b)["DISCNUMBER"] == nil)
        })
        XCTAssertTrue(stopped.cancelled)
        // Every name was given first, and is reported where the file is now.
        XCTAssertEqual(stopped.written.map(\.lastPathComponent).sorted(), ["01 - A.mp3", "02 - B.mp3", "03 - C.mp3"])
        XCTAssertEqual(Cleaner.entryNames(of: folder).filter { $0.hasSuffix(".mp3") }, ["01 - A.mp3", "02 - B.mp3", "03 - C.mp3"])
        // Looked at again and fixed again: nothing is left behind.
        _ = Fixer.apply([try Fixer.plan(for: scan(folder))], backupRoot: backups, converter: nil)
        let fixed = scan(folder)
        XCTAssertEqual(fixed.tracks.map(\.url.lastPathComponent), ["01 - A.mp3", "02 - B.mp3", "03 - C.mp3"])
        XCTAssertEqual(fixed.tracks.map(\.discNumber), ["", "", ""])
        XCTAssertFalse(fixed.has(.numbering))
        // Each file reported once, where it is.
        let whole = Fixer.apply([try Fixer.plan(for: scan(makeRenumberable("Whole")))], backupRoot: backups, converter: nil)
        XCTAssertEqual(whole.written.map(\.lastPathComponent).sorted(), ["01 - A.mp3", "02 - B.mp3"])
    }

    func testARenameThatFailsKeepsEveryDiscNumberOfTheAlbum() throws {
        // One disc number left alone would read as a single disc: "1-01 - A.mp3" would never be found again.
        let folder = makeRenumberable("Blocked")
        let plan = try Fixer.plan(for: scan(folder))
        let blocker = folder.appendingPathComponent("01 - A.mp3")
        try Data("x".utf8).write(to: blocker)
        let first = Fixer.apply([plan], backupRoot: backups, converter: nil)
        XCTAssertEqual(first.failures.count, 1)
        XCTAssertEqual(tags(of: folder.appendingPathComponent("1-01 - A.mp3"))["DISCNUMBER"], "1")
        XCTAssertEqual(tags(of: folder.appendingPathComponent("02 - B.mp3"))["DISCNUMBER"], "2")
        // The way cleared: found again and finished.
        try FileManager.default.removeItem(at: blocker)
        let again = scan(folder)
        XCTAssertTrue(again.has(.numbering))
        _ = Fixer.apply([try Fixer.plan(for: again)], backupRoot: backups, converter: nil)
        let fixed = scan(folder)
        XCTAssertEqual(fixed.tracks.map(\.url.lastPathComponent), ["01 - A.mp3", "02 - B.mp3"])
        XCTAssertEqual(fixed.tracks.map(\.discNumber), ["", ""])
    }

    func testAFileGoneSinceTheLookIsNotTakenForAnMP3OfItsName() throws {
        let folder = scratch.folder("Vanished")
        for (name, number, disc) in [("1-01 - A.flac", "1", "1"), ("2-02 - B.flac", "2", "2")] {
            let url = scratch.add("cd.flac", to: folder, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        let plan = try Fixer.plan(for: scan(folder))
        XCTAssertEqual(plan.renumbering.count, 2)
        // B goes, and an MP3 of its name takes its place: not the file of the plan, and not converted by this job.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("2-02 - B.flac"))
        let stranger = scratch.add("v23.mp3", to: folder, as: "2-02 - B.mp3")
        setTags(["TRACKNUMBER": "2", "DISCNUMBER": "2"], in: stranger)
        let before = try Data(contentsOf: stranger)
        let report = Fixer.apply([plan], backupRoot: backups, converter: nil)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try Data(contentsOf: stranger), before)
        XCTAssertEqual(tags(of: folder.appendingPathComponent("01 - A.flac"))["DISCNUMBER"], "1")
    }

    private func makeRenumberable(_ name: String) -> URL {
        let folder = scratch.folder(name)
        for (file, number, disc) in [("1-01 - A.mp3", "1", "1"), ("2-02 - B.mp3", "2", "2")] {
            let url = scratch.add("v23.mp3", to: folder, as: file)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        return folder
    }

    func testARenumberingStoppedOnTheLastDiscIsFinishedTheNextTime() throws {
        let folder = scratch.folder("Resumed")
        for (name, number, disc) in [("1-01 - A.mp3", "1/2", "1"), ("2-02 - B.mp3", "2/2", "2")] {
            let url = scratch.add("v23.mp3", to: folder, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        let fixes = Numbering.fixes(for: scan(folder))
        XCTAssertEqual(fixes.map(\.name), ["01 - A.mp3", "02 - B.mp3"])
        let backup = try BackupSession(root: backups)
        _ = try Fixer.renumber(fixes[0], backup: backup)
        // The last track of the last disc, stopped between its new name and its disc number.
        var looks = 0
        XCTAssertThrowsError(try Fixer.renumber(fixes[1], backup: backup, goOn: { looks += 1; return looks == 1 }))
        // Looked at again: still to fix, and fixed in full this time.
        let again = scan(folder)
        XCTAssertTrue(again.has(.numbering))
        let report = Fixer.apply([try Fixer.plan(for: again)], backupRoot: backups, converter: nil)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        let fixed = scan(folder)
        XCTAssertEqual(fixed.tracks.map(\.url.lastPathComponent), ["01 - A.mp3", "02 - B.mp3"])
        XCTAssertEqual(fixed.tracks.map(\.discNumber), ["", ""])
        XCTAssertFalse(fixed.has(.numbering))
    }

    func testADriveThatLeavesRightBeforeAWriteIsSaidAsSuchNotAsAFailure() throws {
        let folder = makeAlbum("Leaves", cover: TestImage.jpeg(1200, 1200))
        let album = scan(folder)
        let before = album.tracks.map { tags(of: $0.url) }
        var looks = 0
        // There when the loop looks, gone when the file is about to be written.
        let report = Fixer.apply([try Fixer.plan(for: album)], backupRoot: backups, converter: nil,
                                 driveThere: { looks += 1; return looks == 1 })
        XCTAssertTrue(report.volumeLost)
        XCTAssertFalse(report.cancelled)
        XCTAssertEqual(report.failures.count, 0, "\(report.failures)")
        XCTAssertEqual(report.written, [])
        XCTAssertEqual(album.tracks.map { tags(of: $0.url) }, before)

        // The same for an edit: there for the loop, gone right before the save (the second look).
        var editLooks = 0
        let edited = TagEditor.apply(AlbumEdit(album: "Renamed"), to: album, backupRoot: backups, driveThere: { editLooks += 1; return editLooks == 1 })
        XCTAssertTrue(edited.volumeLost)
        XCTAssertEqual(edited.failures.count, 0)
        XCTAssertGreaterThanOrEqual(editLooks, 2, "the look right before the save was reached")
        XCTAssertEqual(album.tracks.map { tags(of: $0.url) }, before)
    }

    /// Links may lead to the collection: what is behind them is neither scanned nor offered for cleaning.
    func testLinksAreNotFollowed() throws {
        let root = scratch.folder("Drive")
        scratch.add("v23.mp3", to: scratch.folder("Drive/Album"))
        let elsewhere = scratch.folder("Collection/Kept")
        let outside = scratch.add("v24.mp3", to: elsewhere)
        try Data("notes".utf8).write(to: elsewhere.appendingPathComponent("notes.txt"))
        try Data().write(to: elsewhere.appendingPathComponent("._v24.mp3"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Linked"), withDestinationURL: elsewhere)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Album/02.mp3"), withDestinationURL: outside)

        let albums = Scanner.scan(root).albums
        XCTAssertEqual(albums.map(\.folder.lastPathComponent), ["Album"])
        XCTAssertEqual(albums[0].tracks.map(\.url.lastPathComponent), ["v23.mp3"])
        XCTAssertTrue(Cleaner.uselessFiles(under: root).isEmpty)
        XCTAssertTrue(Cleaner.junkFiles(under: root).isEmpty)
    }

    func testFixWritesOneConformingCoverAndKeepsEverythingElse() throws {
        let folder = scratch.folder("All")
        var before: [URL: [String: String]] = [:]
        for fixture in ["v23.mp3", "v24.mp3", "cd.flac", "aac.m4a", "id3prefix.flac"] {
            let url = scratch.add(fixture, to: folder)
            embed(TestImage.jpeg(1200, 1200), in: url)
            before[url] = tags(of: url)
        }
        let album = scan(folder)
        XCTAssertTrue(album.has(.coverTooLarge))
        let report = Fixer.apply([try Fixer.plan(for: album)], backupRoot: backups, converter: nil)
        XCTAssertEqual(report.written.count, 5)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")

        let fixed = scan(folder)
        XCTAssertFalse(fixed.has(.coverTooLarge))
        XCTAssertFalse(fixed.has(.coverNotCanonical))
        XCTAssertEqual(Set(fixed.tracks.flatMap(\.pictures).map(\.hash)).count, 1)
        for track in fixed.tracks {
            XCTAssertTrue(track.hasConformingCover, track.url.lastPathComponent)
            XCTAssertEqual(track.pictures[0].info.width, 800)
            XCTAssertEqual(tags(of: track.url), before[track.url], track.url.lastPathComponent)
            XCTAssertEqual(Double(track.lengthMilliseconds), 1000, accuracy: 120)
        }
    }

    func testFixKeepsID3Version() throws {
        let folder = makeAlbum(cover: TestImage.jpeg(900, 900))
        _ = Fixer.apply([try Fixer.plan(for: scan(folder))], backupRoot: backups, converter: nil)
        func version(_ name: String) -> UInt8 { [UInt8](try! Data(contentsOf: folder.appendingPathComponent(name)))[3] }
        XCTAssertEqual(version("01.mp3"), 3)
        XCTAssertEqual(version("02.mp3"), 4)
    }

    func testFixReducesTwoPicturesToOne() throws {
        let folder = makeAlbum()
        let file = folder.appendingPathComponent("01.mp3")
        let cover = RawPicture(data: TestImage.canonical(), mime: "image/jpeg", type: "Front Cover")
        embed([cover, RawPicture(data: TestImage.png(50, 50), mime: "image/png", type: "Back Cover")], in: file)
        XCTAssertEqual(pictures(of: file).count, 2)
        let plan = try Fixer.plan(for: scan(folder))
        XCTAssertEqual(plan.tracksToWrite.map(\.url.lastPathComponent), ["01.mp3"])
        _ = Fixer.apply([plan], backupRoot: backups, converter: nil)
        XCTAssertEqual(pictures(of: file).count, 1)
        XCTAssertEqual(scan(folder).diagnostics, [])
    }

    func testConformingTracksAreNotRewritten() throws {
        let folder = makeAlbum()
        let untouched = folder.appendingPathComponent("01.mp3")
        let date = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: untouched.path)
        scratch.add("cd.flac", to: folder, as: "03.flac")           // No picture: the only file to write.
        let plan = try Fixer.plan(for: scan(folder))
        XCTAssertEqual(plan.tracksToWrite.map(\.url.lastPathComponent), ["03.flac"])
        let report = Fixer.apply([plan], backupRoot: backups, converter: nil)
        XCTAssertEqual(report.written.count, 1)
        XCTAssertEqual(modificationDate(untouched), date)
        XCTAssertEqual(scan(folder).diagnostics, [])
    }

    func testBackupKeepsOriginalPictureAndJournal() throws {
        let original = TestImage.jpeg(1000, 1000)
        let folder = makeAlbum(cover: original)
        let report = Fixer.apply([try Fixer.plan(for: scan(folder))], backupRoot: backups, converter: nil)
        let directory = try XCTUnwrap(report.backupDirectory)
        let saved = directory.appendingPathComponent("Album/\(ImageInspector.sha256(original)).jpg")
        XCTAssertEqual(try Data(contentsOf: saved), original)
        let journal = try JSONDecoder().decode([BackupSession.Entry].self,
                                               from: Data(contentsOf: directory.appendingPathComponent("journal.json")))
        XCTAssertEqual(journal.count, 2)
        XCTAssertEqual(journal[0].oldPictureHashes, [ImageInspector.sha256(original)])
        XCTAssertEqual(journal[0].oldTags["TITLE"], "Titre")
        XCTAssertTrue(journal[0].file.hasSuffix("01.mp3"))
    }

    func testCancelStopsBetweenFiles() throws {
        let folder = makeAlbum(cover: TestImage.jpeg(900, 900))
        var calls = 0
        // Asked before each file and right before it is saved: the first file goes, the second does not.
        let report = Fixer.apply([try Fixer.plan(for: scan(folder))], backupRoot: backups, converter: nil,
                                 shouldContinue: { calls += 1; return calls <= 2 })
        XCTAssertTrue(report.cancelled)
        XCTAssertEqual(report.written.count, 1)
    }

    func testUnreadableFileIsReportedAndLeftAlone() {
        let folder = makeAlbum()
        let broken = folder.appendingPathComponent("03.flac")
        let bytes = Data("not audio at all".utf8)
        try! bytes.write(to: broken)
        let album = scan(folder)
        XCTAssertEqual(album.unreadable.map(\.lastPathComponent), ["03.flac"])
        XCTAssertEqual(try! Data(contentsOf: broken), bytes)
    }

    // MARK: Tag editing

    /// The album's folder replaced by a link since the drive was read: the files where it leads are left alone.
    func testTagsAreNeverWrittenThroughALink() throws {
        let drive = scratch.folder("drive")
        let folder = drive.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        scratch.add("v23.mp3", to: folder, as: "01.mp3")
        let album = scan(folder)
        let elsewhere = scratch.folder("elsewhere")
        scratch.add("v23.mp3", to: elsewhere, as: "01.mp3")
        let before = try Data(contentsOf: elsewhere.appendingPathComponent("01.mp3"))
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        let report = TagEditor.apply(AlbumEdit(album: "Renamed"), to: album, backupRoot: backups, root: drive)
        XCTAssertEqual(report.written, [])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try Data(contentsOf: elsewhere.appendingPathComponent("01.mp3")), before)
    }

    /// A track itself replaced by a link: the file it leads to is left alone.
    func testTagsAreNeverWrittenThroughALinkedTrack() throws {
        let folder = makeAlbum("Linked")
        let album = scan(folder)
        let elsewhere = scratch.folder("outside")
        let target = scratch.add("v23.mp3", to: elsewhere, as: "other.mp3")
        let before = try Data(contentsOf: target)
        let first = album.tracks[0].url
        try FileManager.default.removeItem(at: first)
        try FileManager.default.createSymbolicLink(at: first, withDestinationURL: target)
        let report = TagEditor.apply(AlbumEdit(album: "Renamed"), to: album, backupRoot: backups, root: folder.deletingLastPathComponent())
        XCTAssertFalse(report.written.contains(first))
        XCTAssertTrue(report.failures.contains { $0.url == first })
        XCTAssertEqual(try Data(contentsOf: target), before)
        XCTAssertNil(TagFile(url: first, readOnly: false))
    }

    /// An album's folder replaced by a link once the fix was planned: nothing is written where it leads.
    func testAFixNeverWritesThroughALinkedFolder() throws {
        // An album whose cover is not yet the canonical one: the fix writes every track.
        let folder = makeAlbum("Linked", cover: TestImage.jpeg(1000, 1000))
        let album = scan(folder)
        let plan = try Fixer.plan(for: album)
        XCTAssertFalse(plan.tracksToWrite.isEmpty)
        let elsewhere = scratch.folder("outside")
        for track in album.tracks { try FileManager.default.copyItem(at: track.url, to: elsewhere.appendingPathComponent(track.url.lastPathComponent)) }
        let before = try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).sorted().map { try Data(contentsOf: elsewhere.appendingPathComponent($0)) }
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        let report = Fixer.apply([plan], backupRoot: backups, converter: nil, root: folder.deletingLastPathComponent())
        XCTAssertTrue(report.written.isEmpty)
        XCTAssertFalse(report.cancelled)
        XCTAssertEqual(report.failures.count, plan.tracksToWrite.count)
        let after = try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).sorted().map { try Data(contentsOf: elsewhere.appendingPathComponent($0)) }
        XCTAssertEqual(after, before)
    }

    /// An album's folder replaced by a link that leads nowhere: its files fail, the drive is not said gone,
    /// and the next album is fixed.
    func testALinkLeadingNowhereIsNotADriveGone() throws {
        let first = makeAlbum("Card/One", cover: TestImage.jpeg(1000, 1000))
        let second = makeAlbum("Card/Two", cover: TestImage.jpeg(1000, 1000))
        let plans = [try Fixer.plan(for: scan(first)), try Fixer.plan(for: scan(second))]
        XCTAssertFalse(plans[0].tracksToWrite.isEmpty)
        try FileManager.default.removeItem(at: first)
        try FileManager.default.createSymbolicLink(at: first, withDestinationURL: first.deletingLastPathComponent().appendingPathComponent("nowhere"))
        let report = Fixer.apply(plans, backupRoot: backups, converter: nil, root: first.deletingLastPathComponent())
        XCTAssertFalse(report.volumeLost)
        XCTAssertEqual(report.failures.count, plans[0].tracksToWrite.count)
        XCTAssertEqual(Set(report.written), Set(plans[1].tracksToWrite.map(\.url)))
    }

    func testAlbumEditAppliesToEveryTrackAndTrims() {
        let folder = makeAlbum()
        let album = scan(folder)
        let first = album.tracks[0].url
        var edit = AlbumEdit(album: "  Nouveau nom ", albumArtist: "Groupe", year: "1999")
        edit.tracks[first] = .init(title: " Un titre  ", trackNumber: "7")
        XCTAssertEqual(TagEditor.affectedTracks(in: album, edit: edit).count, 2)
        let report = TagEditor.apply(edit, to: album, backupRoot: backups)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")

        let edited = scan(folder)
        XCTAssertEqual(edited.tracks.map(\.album), ["Nouveau nom", "Nouveau nom"])
        XCTAssertEqual(edited.tracks.map(\.year), ["1999", "1999"])
        XCTAssertEqual(edited.tracks.map(\.albumArtist), ["Groupe", "Groupe"])
        XCTAssertEqual(edited.tracks[0].title, "Un titre")
        XCTAssertEqual(edited.tracks[0].trackNumber, "7")
        XCTAssertEqual(edited.tracks[1].title, "Titre")
        XCTAssertEqual(edited.tracks.map(\.artist), ["Artiste", "Artiste"])
        XCTAssertTrue(edited.tracks.allSatisfy(\.hasConformingCover))
    }

    func testEditWithoutChangeWritesNothing() {
        let album = scan(makeAlbum())
        let report = TagEditor.apply(AlbumEdit(album: "Album "), to: album, backupRoot: backups)
        XCTAssertEqual(report.written.count, 0)
        XCTAssertNil(report.backupDirectory)
    }

    func testEditWorksOnFlacAndM4A() {
        let folder = scratch.folder("Formats")
        scratch.add("cd.flac", to: folder)
        scratch.add("aac.m4a", to: folder)
        let report = TagEditor.apply(AlbumEdit(album: "Renommé"), to: scan(folder), backupRoot: backups)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertEqual(scan(folder).tracks.map(\.album), ["Renommé", "Renommé"])
    }

    // MARK: Cleaning

    func testCleanerRemovesOnlyMacJunk() {
        let root = scratch.folder("card")
        let album = root.appendingPathComponent("Album"), spotlight = root.appendingPathComponent(".Spotlight-V100")
        for folder in [album, spotlight] { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let keep = scratch.add("v23.mp3", to: album, as: "x.mp3")
        let junk = [album.appendingPathComponent("._x.mp3"), album.appendingPathComponent(".DS_Store"), root.appendingPathComponent(".DS_Store")]
        let index = spotlight.appendingPathComponent("._store")
        for url in junk + [index] { try! Data("j".utf8).write(to: url) }

        let found = Cleaner.junkFiles(under: root)
        XCTAssertEqual(Set(found.map(\.path)), Set(junk.map(\.path)))
        XCTAssertEqual(Cleaner.delete(found), [])
        for url in junk { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: index.path))
    }

    func testTitleGuessedFromFileName() {
        let artist = "Mes souliers sont rouges"
        XCTAssertEqual(TitleGuess.title(fileName: "03-mes_souliers_sont_rouges-le_marechal.flac", artist: artist), "Le marechal")
        XCTAssertEqual(TitleGuess.title(fileName: "07 - Été 42.mp3", artist: ""), "Été 42")
        XCTAssertEqual(TitleGuess.title(fileName: "12. Artist - Song Title.m4a", artist: "artist"), "Song Title")
        XCTAssertEqual(TitleGuess.title(fileName: "1979.mp3", artist: ""), "1979")
        XCTAssertEqual(TitleGuess.title(fileName: "Artistic Licence.mp3", artist: "Artist"), "Artistic Licence")
    }
}
