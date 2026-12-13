import XCTest
@testable import TuneMenderCore

final class ImportTests: XCTestCase {
    var scratch: Scratch!
    var card: URL!
    var inbox: URL!

    override func setUp() {
        scratch = Scratch()
        card = scratch.folder("card")
        inbox = scratch.folder("inbox")
        // The app itself may be sending to a card while the tests run: its work folder is not ours.
        alreadyThere = Set(allTemporary())
        Profile.current = .readingLossless
    }
    override func tearDown() { scratch = nil; Profile.current = .standard }

    func converter() throws -> Converter {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg with libmp3lame not installed") }
        return converter
    }

    private var alreadyThere: Set<String> = []

    private func allTemporary() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("tunemender-import-") || ($0.hasPrefix("tunemender-") && !$0.hasPrefix("tunemender-tests-")) }
    }

    /// What the test left behind in the temporary folder.
    func temporaryLeftovers() -> [String] { allTemporary().filter { !alreadyThere.contains($0) } }

    // MARK: Conversion

    func testConvertsOggKeepingTagsAndCover() throws {
        let converter = try converter()
        let source = scratch.add("vorbis.ogg", to: inbox)
        embed(TestImage.jpeg(1000, 1000), in: source)
        let output = scratch.url.appendingPathComponent("out.mp3")
        try converter.convertToMP3(source: source, destination: output, cover: nil)

        let track = try XCTUnwrap(Scanner.readTrack(output)?.track)
        XCTAssertEqual(track.kind, .mp3)
        XCTAssertEqual([track.title, track.artist, track.album, track.albumArtist, track.trackNumber, track.year],
                       ["Titre", "Artiste", "Album", "Groupe", "3", "2020"])
        XCTAssertEqual(Double(track.lengthMilliseconds), 1000, accuracy: 300)
        XCTAssertTrue(track.hasConformingCover)
        XCTAssertEqual(track.pictures[0].info.width, 800)
    }

    func testConvertsOpus() throws {
        let converter = try converter()
        let output = scratch.url.appendingPathComponent("out.mp3")
        try converter.convertToMP3(source: scratch.add("voice.opus", to: inbox), destination: output, cover: TestImage.canonical())
        let track = try XCTUnwrap(Scanner.readTrack(output)?.track)
        XCTAssertEqual(track.title, "Titre")
        XCTAssertTrue(track.hasConformingCover)
    }

    /// The album's folder replaced by a link once the hidden copy is made, a file of the same name where it
    /// leads: nothing is published there, and that file is left alone.
    func testAHiddenCopyIsNeverTakenAwayThroughALink() throws {
        let converter = try converter()
        let card = scratch.folder("card")
        let album = card.appendingPathComponent("Linked", isDirectory: true)
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: false)
        let url = scratch.add("vorbis.ogg", to: album, as: "01 - A.ogg")
        embed(TestImage.canonical(), in: url)
        let plan = try Fixer.plan(for: Scanner.scanAlbum(album)!)
        XCTAssertEqual(plan.tracksToConvert.count, 1)
        let elsewhere = scratch.folder("elsewhere"), moved = scratch.folder("moved").appendingPathComponent("Linked")
        var hidden = ""
        let report = Fixer.apply([plan], backupRoot: scratch.folder("backups"), converter: converter, shouldContinue: {
            if hidden.isEmpty, let part = (try? FileManager.default.contentsOfDirectory(atPath: album.path))?.first(where: { $0.hasPrefix(Cleaner.stagingPrefix) }) {
                hidden = part
                try? FileManager.default.moveItem(at: album, to: moved)
                try? FileManager.default.createSymbolicLink(at: album, withDestinationURL: elsewhere)
                try? Data("mine".utf8).write(to: elsewhere.appendingPathComponent(part))
            }
            return true
        }, root: card)
        XCTAssertFalse(hidden.isEmpty)
        XCTAssertTrue(report.converted.isEmpty)
        XCTAssertFalse(report.volumeLost)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [hidden])
        XCTAssertEqual(try String(contentsOf: elsewhere.appendingPathComponent(hidden), encoding: .utf8), "mine")
    }

    func testAConvertedTrackRenamedIsReportedWhereItIsNow() throws {
        let converter = try converter()
        let album = scratch.folder("card/Two discs")
        for (name, number, disc) in [("1-01 - A.ogg", "1", "1"), ("2-02 - B.ogg", "2", "2")] {
            let url = scratch.add("vorbis.ogg", to: album, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
        }
        let plan = try Fixer.plan(for: Scanner.scanAlbum(album)!)
        XCTAssertEqual(plan.tracksToConvert.count, 2)
        XCTAssertEqual(plan.renumbering.count, 2)
        let report = Fixer.apply([plan], backupRoot: scratch.folder("backups"), converter: converter)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        // Converted, then renamed: one entry each, at the address of the file now.
        XCTAssertEqual(report.converted.map(\.lastPathComponent).sorted(), ["01 - A.mp3", "02 - B.mp3"])
        XCTAssertEqual(report.written, [])
        for url in report.converted { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path) }
        XCTAssertEqual(Scanner.scanAlbum(album)!.tracks.map(\.url.lastPathComponent), ["01 - A.mp3", "02 - B.mp3"])
    }

    func testAFilePutBackWhereAConvertedOneWasIsLeftAlone() throws {
        let converter = try converter()
        let album = scratch.folder("card/Put back")
        var originals: [URL] = []
        for (name, number, disc) in [("1-01 - A.ogg", "1", "1"), ("2-02 - B.ogg", "2", "2")] {
            let url = scratch.add("vorbis.ogg", to: album, as: name)
            embed(TestImage.canonical(), in: url)
            setTags(["TRACKNUMBER": number, "DISCNUMBER": disc], in: url)
            originals.append(url)
        }
        let plan = try Fixer.plan(for: Scanner.scanAlbum(album)!)
        XCTAssertEqual(plan.tracksToConvert.count, 2)
        // Once A is converted, another file appears at its old address: not the file this job made.
        var stranger: Data?
        let report = Fixer.apply([plan], backupRoot: scratch.folder("backups"), converter: converter, progress: { _, _ in
            let mp3 = originals[0].deletingPathExtension().appendingPathExtension("mp3")
            if stranger == nil, FileManager.default.fileExists(atPath: mp3.path), !FileManager.default.fileExists(atPath: originals[0].path) {
                self.scratch.add("vorbis.ogg", to: album, as: originals[0].lastPathComponent)
                stranger = try? Data(contentsOf: originals[0])
            }
        })
        XCTAssertNotNil(stranger)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertEqual(try Data(contentsOf: originals[0]), stranger)
        XCTAssertTrue(FileManager.default.fileExists(atPath: album.appendingPathComponent("01 - A.mp3").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: album.appendingPathComponent("02 - B.mp3").path))
    }

    func testFixConvertsOggOnCardAndDeletesOriginalAfterCheck() throws {
        let converter = try converter()
        let album = scratch.folder("card/Album")
        let ogg = scratch.add("vorbis.ogg", to: album, as: "01.ogg")
        embed(TestImage.canonical(), in: ogg)
        let plan = try Fixer.plan(for: Scanner.scanAlbum(album)!)
        XCTAssertEqual(plan.tracksToConvert.count, 1)
        let report = Fixer.apply([plan], backupRoot: scratch.folder("backups"), converter: converter)
        XCTAssertEqual(report.converted.count, 1)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ogg.path))
        let fixed = Scanner.scanAlbum(album)!
        XCTAssertEqual(fixed.tracks.map(\.url.lastPathComponent), ["01.mp3"])
        XCTAssertEqual(fixed.diagnostics, [])
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testAConversionOnTheDriveStopsBeforeTouchingAnotherDrive() throws {
        // Asked again after the conversion on the Mac, right before the copy, before the MP3 takes its
        // name and before the original goes: a "no" at any of them leaves the original where it is,
        // and no hidden copy behind.
        let converter = try converter()
        for stopAt in [2, 3, 4, 5] {
            let album = scratch.folder("card/Album\(stopAt)")
            let ogg = scratch.add("vorbis.ogg", to: album, as: "01.ogg")
            let original = try Data(contentsOf: ogg)
            let plan = try Fixer.plan(for: Scanner.scanAlbum(album)!)
            var looks = 0
            let report = Fixer.apply([plan], backupRoot: scratch.folder("backups"), converter: converter,
                                     shouldContinue: { looks += 1; return looks < stopAt })
            XCTAssertTrue(report.cancelled, "stopped at \(stopAt)")
            XCTAssertEqual(report.converted, [], "stopped at \(stopAt)")
            XCTAssertEqual(try Data(contentsOf: ogg), original, "stopped at \(stopAt)")
            // Stopped once the MP3 had its place: it stays beside the original, which is never removed.
            XCTAssertEqual(Cleaner.entryNames(of: album), stopAt == 5 ? ["01.mp3", "01.ogg"] : ["01.ogg"], "stopped at \(stopAt)")
        }
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testConversionSkipsWhenNameIsTaken() throws {
        let converter = try converter()
        let album = scratch.folder("card/Album")
        let ogg = scratch.add("vorbis.ogg", to: album, as: "01.ogg")
        let existing = scratch.add("v23.mp3", to: album, as: "01.mp3")
        let before = try Data(contentsOf: existing)
        let report = Fixer.apply([try Fixer.plan(for: Scanner.scanAlbum(album)!)], backupRoot: scratch.folder("backups"), converter: converter)
        XCTAssertEqual(report.converted.count, 0)
        XCTAssertTrue(report.skipped.contains { $0.url == ogg })
        XCTAssertTrue(FileManager.default.fileExists(atPath: ogg.path))
        XCTAssertEqual(try Data(contentsOf: existing), before)
    }

    func testWithoutFfmpegOggStaysAndIsExplained() throws {
        let album = scratch.folder("card/Album")
        let ogg = scratch.add("vorbis.ogg", to: album)
        let report = Fixer.apply([try Fixer.plan(for: Scanner.scanAlbum(album)!)], backupRoot: scratch.folder("backups"), converter: nil)
        XCTAssertEqual(report.skipped.map(\.reason), [Converter.installHint])
        XCTAssertTrue(FileManager.default.fileExists(atPath: ogg.path))
    }

    // MARK: Import

    func testDroppedFolderKeepsItsName() throws {
        let source = scratch.folder("inbox/Mon Album")
        let files = [scratch.add("v23.mp3", to: source, as: "01.mp3"), scratch.add("cd.flac", to: source, as: "02.flac")]
        try Data("x".utf8).write(to: source.appendingPathComponent("notes.txt"))
        try TestImage.jpeg(1200, 1200).write(to: source.appendingPathComponent("cover.jpg"))
        let originals = try files.map { try Data(contentsOf: $0) }

        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: false)
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertEqual(plan.ignoredCount, 2)
        XCTAssertEqual(plan.newFolders.map(\.lastPathComponent), ["Mon Album"])
        let report = Importer.run(plan, converter: nil)
        XCTAssertTrue(report.failures.isEmpty, "\(report.failures)")

        let album = try XCTUnwrap(Scanner.scanAlbum(card.appendingPathComponent("Mon Album")))
        XCTAssertEqual(album.tracks.count, 2)
        XCTAssertEqual(album.diagnostics, [])                       // Folder image embedded, already normalized.
        XCTAssertEqual(album.tracks[0].pictures[0].info.width, 800)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, originals)   // Originals untouched.
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testNothingReachesADriveThatIsNoLongerTheOne() throws {
        let source = scratch.folder("inbox/Swapped")
        scratch.add("v23.mp3", to: source, as: "01.mp3"); scratch.add("v24.mp3", to: source, as: "02.mp3")
        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: false)
        XCTAssertEqual(plan.items.count, 2)
        // The drive is the one when the file is taken, another one once the file is ready on the Mac.
        var looks = 0
        let report = Importer.run(plan, converter: nil, driveThere: { looks += 1; return looks < 2 })
        XCTAssertTrue(report.volumeLost)
        XCTAssertFalse(report.cancelled, "said as a drive gone, not as a stop")
        XCTAssertEqual(report.written, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: card.appendingPathComponent("Swapped").path))
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testAFileThatComesWhileTheCopyIsMadeIsNeverReplacedNorDeleted() throws {
        // Copied under a hidden name, then given its name only if that name is still free: a file
        // that came meanwhile (another card in its place, another program) stays as it is.
        let source = scratch.folder("inbox/Intruder")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: false)
        let destination = try XCTUnwrap(plan.items.first?.destination)
        var looks = 0
        let report = Importer.run(plan, converter: nil, shouldContinue: {
            looks += 1
            // Asked once by the loop, once before the copy, once before the file takes its name.
            if looks == 3 { try? Data("someone else's".utf8).write(to: destination) }
            return true
        })
        XCTAssertEqual(try Data(contentsOf: destination), Data("someone else's".utf8))
        XCTAssertEqual(report.written, [])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(Cleaner.entryNames(of: destination.deletingLastPathComponent()), [destination.lastPathComponent], "no hidden copy left")
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testAFileThatFailsAsTheDriveLeavesIsNotCountedAsAFailure() throws {
        // The last file fails (a copy cut short, a conversion killed) and the drive is gone by then:
        // the loss of the drive is said, not a failure of that file.
        let source = scratch.folder("inbox/Last")
        let file = scratch.add("v23.mp3", to: source, as: "01.mp3")
        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: false)
        try FileManager.default.removeItem(at: file)
        var looks = 0
        let lost = Importer.run(plan, converter: nil, driveThere: { looks += 1; return looks == 1 })
        XCTAssertTrue(lost.volumeLost)
        XCTAssertEqual(lost.failures.count, 0)
        // A stop asked for as the file failed (a conversion killed by the stop): the stop is said.
        var asks = 0
        let stopped = Importer.run(plan, converter: nil, shouldContinue: { asks += 1; return asks == 1 })
        XCTAssertTrue(stopped.cancelled)
        XCTAssertFalse(stopped.volumeLost)
        XCTAssertEqual(stopped.failures.count, 0)
        // The drive still there and no stop: the same file is a failure of its own.
        let failed = Importer.run(plan, converter: nil)
        XCTAssertFalse(failed.volumeLost)
        XCTAssertEqual(failed.failures.count, 1)
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testAStopWhileAFileIsPreparedWritesNothing() throws {
        let source = scratch.folder("inbox/Stopped")
        scratch.add("v23.mp3", to: source, as: "01.mp3")
        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: false)
        var looks = 0
        let report = Importer.run(plan, converter: nil, shouldContinue: { looks += 1; return looks < 2 })
        XCTAssertTrue(report.cancelled)
        XCTAssertFalse(report.volumeLost)
        XCTAssertFalse(FileManager.default.fileExists(atPath: card.appendingPathComponent("Stopped").path))
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testNestedFoldersBecomeSeparateAlbums() {
        let cd1 = scratch.folder("inbox/Box/CD1"), cd2 = scratch.folder("inbox/Box/CD2")
        scratch.add("v23.mp3", to: cd1)
        scratch.add("v24.mp3", to: cd2)
        let plan = Importer.plan(inputs: [inbox.appendingPathComponent("Box")], root: card, converterAvailable: false)
        XCTAssertEqual(Set(plan.items.map(\.destinationFolder.lastPathComponent)), ["CD1", "CD2"])
    }

    func testLooseFilesAreGroupedByAlbumTag() {
        let a = scratch.add("v23.mp3", to: inbox, as: "a.mp3"), b = scratch.add("cd.flac", to: inbox, as: "b.flac")
        let c = scratch.add("v24.mp3", to: inbox, as: "c.mp3"), d = scratch.add("aac.m4a", to: inbox, as: "d.m4a")
        setTags(["ALBUM": "AC/DC: Live?", "ALBUMARTIST": ""], in: c)
        setTags(["ALBUM": ""], in: d)
        let plan = Importer.plan(inputs: [a, b, c, d], root: card, converterAvailable: false)
        XCTAssertEqual(plan.items.map(\.destinationFolder.lastPathComponent),
                       ["Groupe - Album", "Groupe - Album", "Artiste - AC_DC_ Live_", "Unknown Album"])
        let report = Importer.run(plan, converter: nil)
        XCTAssertEqual(report.written.count, 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: card.appendingPathComponent("Unknown Album/d.m4a").path))
    }

    func testExistingFileIsNeverOverwritten() throws {
        let existingFolder = scratch.folder("card/Unknown Album")
        let existing = existingFolder.appendingPathComponent("a.mp3")
        try Data("keep me".utf8).write(to: existing)
        let a = scratch.add("v23.mp3", to: inbox, as: "a.mp3"), b = scratch.add("v24.mp3", to: inbox, as: "b.mp3")
        for url in [a, b] { setTags(["ALBUM": ""], in: url) }
        let plan = Importer.plan(inputs: [a, b], root: card, converterAvailable: false)
        XCTAssertEqual(plan.conflicts, [a])
        XCTAssertEqual(plan.newFolders, [])
        let report = Importer.run(plan, converter: nil)
        XCTAssertEqual(report.written.map(\.lastPathComponent), ["b.mp3"])
        XCTAssertEqual(report.skipped.map(\.url), [a])
        XCTAssertEqual(try Data(contentsOf: existing), Data("keep me".utf8))
    }

    func testRefusesWhenSpaceIsShort() {
        let a = scratch.add("v23.mp3", to: inbox)
        let plan = Importer.plan(inputs: [a], root: card, converterAvailable: false, freeBytes: 10)
        XCTAssertFalse(plan.hasEnoughSpace)
        let report = Importer.run(plan, converter: nil)
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertEqual(try! FileManager.default.contentsOfDirectory(atPath: card.path), [])
    }

    func testOggIsRefusedWithoutConverter() {
        let ogg = scratch.add("vorbis.ogg", to: inbox)
        let plan = Importer.plan(inputs: [ogg], root: card, converterAvailable: false)
        XCTAssertEqual(plan.items.count, 0)
        XCTAssertEqual(plan.unconvertible, [ogg])
    }

    func testImportConvertsOgg() throws {
        let converter = try converter()
        let source = scratch.folder("inbox/Ogg Album")
        let ogg = scratch.add("vorbis.ogg", to: source, as: "01.ogg")
        embed(TestImage.canonical(), in: ogg)
        let original = try Data(contentsOf: ogg)
        let plan = Importer.plan(inputs: [source], root: card, converterAvailable: true)
        XCTAssertEqual(plan.conversionCount, 1)
        XCTAssertEqual(plan.items[0].destinationName, "01.mp3")
        let report = Importer.run(plan, converter: converter)
        XCTAssertEqual(report.converted.count, 1)
        let album = try XCTUnwrap(Scanner.scanAlbum(card.appendingPathComponent("Ogg Album")))
        XCTAssertEqual(album.tracks.map(\.url.lastPathComponent), ["01.mp3"])
        XCTAssertEqual(album.diagnostics, [])
        XCTAssertEqual(try Data(contentsOf: ogg), original)
        XCTAssertEqual(temporaryLeftovers(), [])
    }

    func testAlbumWithoutPictureArrivesAsCoverMissing() throws {
        let source = scratch.folder("inbox/Nu")
        scratch.add("v23.mp3", to: source)
        _ = Importer.run(Importer.plan(inputs: [source], root: card, converterAvailable: false), converter: nil)
        let album = try XCTUnwrap(Scanner.scanAlbum(card.appendingPathComponent("Nu")))
        XCTAssertTrue(album.has(.coverMissing))
    }
}
