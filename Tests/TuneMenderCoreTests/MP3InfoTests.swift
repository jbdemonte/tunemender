import XCTest
@testable import TuneMenderCore

/// File Info reads and writes ID3v1 and ID3v2 separately. Every test works on a copy in a
/// temporary folder: no fixture and no collection file is ever written.
final class MP3InfoTests: XCTestCase {
    let scratch = Scratch()

    private func copy(_ fixture: String, named name: String? = nil) -> URL {
        scratch.add(fixture, to: scratch.folder(UUID().uuidString), as: name)
    }

    private func snapshot(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws -> MP3InfoSnapshot {
        guard let read = Scanner.readTrack(url) else {
            XCTFail("cannot read \(url.lastPathComponent)", file: file, line: line)
            throw MP3InfoError.unreadable
        }
        return try MP3Info.read(read.track)
    }

    private func backups() -> URL { scratch.folder("Backups") }

    private func bytes(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }

    // MARK: Reading

    func testTheTwoVersionsAreReadOnTheirOwn() throws {
        let v1 = try snapshot(copy("v1.mp3"))
        XCTAssertTrue(v1.isMP3)
        XCTAssertTrue(v1.id3v1Present)
        XCTAssertFalse(v1.id3v2Present)
        XCTAssertEqual(v1.id3v2Version, 0)
        XCTAssertEqual(v1.value(.title, in: .id3v1), "Titre")
        XCTAssertEqual(v1.value(.artist, in: .id3v1), "Artiste")
        XCTAssertEqual(v1.value(.title, in: .id3v2), "")
        XCTAssertEqual(v1.value(.albumArtist, in: .id3v1), "")

        let v23 = try snapshot(copy("v23.mp3"))
        XCTAssertTrue(v23.id3v2Present)
        XCTAssertEqual(v23.id3v2Version, 3)
        XCTAssertEqual(v23.value(.title, in: .id3v2), "Titre")
        XCTAssertFalse(v23.id3v2Version == 4)

        let v24 = try snapshot(copy("v24.mp3"))
        XCTAssertTrue(v24.id3v2Present)
        XCTAssertEqual(v24.id3v2Version, 4)
        XCTAssertEqual(v24.value(.title, in: .id3v2), "Titre")
    }

    func testFilePropertiesComeFromTheAudioNotTheTags() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        XCTAssertGreaterThan(before.lengthMilliseconds, 0)
        XCTAssertGreaterThan(before.sampleRate, 0)
        XCTAssertEqual(before.fileSize, Int64(bytes(url).count))
        XCTAssertEqual(try MP3Info.audioDigest(of: url), before.audioDigest)

        let edit = MP3InfoEdit(id3v2: [.title: "Another title"])
        var options = MP3InfoWriteOptions(backupRoot: backups())
        options.shouldContinue = { true }
        _ = try MP3Info.writeOriginal(edit, snapshot: before, options: options)

        let after = try snapshot(url)
        XCTAssertEqual(after.audioDigest, before.audioDigest)
        XCTAssertEqual(after.lengthMilliseconds, before.lengthMilliseconds)
        XCTAssertEqual(after.sampleRate, before.sampleRate)
        XCTAssertEqual(after.bitrate, before.bitrate)
        XCTAssertEqual(after.value(.title, in: .id3v2), "Another title")
    }

    // MARK: Writing one version

    func testWritingID3v1LeavesID3v2FramesAndCoverArtAlone() throws {
        let url = copy("v23.mp3")
        embed(TestImage.canonical(seed: 3), in: url)
        let tagged = TagFile(url: url, readOnly: false)!
        tagged.setProperty("TXXX:TUNEMENDER_KEEP", "keep me")
        XCTAssertTrue(tagged.save())
        tagged.close()

        let before = try snapshot(url)
        XCTAssertTrue(before.frames.contains { $0.frameID == "TXXX" })
        let v2Before = before.id3v2
        let framesBefore = before.frames.map { "\($0.frameID)\u{1F}\($0.text)" }.sorted()
        let picturesBefore = before.pictures.map(\.hash)

        let edit = MP3InfoEdit(id3v1: [.title: "Old title", .artist: "Old artist", .comment: "A comment"])
        let receipt = try MP3Info.writeOriginal(edit, snapshot: before, options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertFalse(receipt.isCopy)
        XCTAssertTrue(receipt.backup.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)

        let after = try snapshot(url)
        XCTAssertTrue(after.id3v1Present)
        XCTAssertEqual(after.value(.title, in: .id3v1), "Old title")
        XCTAssertEqual(after.value(.artist, in: .id3v1), "Old artist")
        XCTAssertEqual(after.value(.comment, in: .id3v1), "A comment")
        XCTAssertEqual(after.id3v2, v2Before)
        XCTAssertEqual(after.frames.map { "\($0.frameID)\u{1F}\($0.text)" }.sorted(), framesBefore)
        XCTAssertEqual(after.pictures.map(\.hash), picturesBefore)
        XCTAssertEqual(after.audioDigest, before.audioDigest)
    }

    func testWritingID3v2LeavesID3v1AloneAndKeepsUnknownFrames() throws {
        let url = copy("v23.mp3")
        embed(TestImage.canonical(seed: 4), in: url)
        let tagged = TagFile(url: url, readOnly: false)!
        tagged.setProperty("TXXX:TUNEMENDER_KEEP", "keep me")
        XCTAssertTrue(tagged.save())
        tagged.close()
        let before = try snapshot(url)
        XCTAssertTrue(before.frames.contains { $0.frameID == "TXXX" })
        let v1Before = before.id3v1
        let picturesBefore = before.pictures.map(\.hash)
        let editedFrames: Set<String> = ["TIT2", "COMM"]
        let keptFrames = before.frames.filter { !editedFrames.contains($0.frameID) }
            .map { "\($0.frameID)\u{1F}\($0.text)" }.sorted()

        let edit = MP3InfoEdit(id3v2: [.title: "New title", .comment: "New comment"])
        _ = try MP3Info.writeOriginal(edit, snapshot: before, options: MP3InfoWriteOptions(backupRoot: backups()))

        let after = try snapshot(url)
        XCTAssertEqual(after.id3v1, v1Before)
        XCTAssertEqual(after.value(.title, in: .id3v2), "New title")
        XCTAssertEqual(after.value(.comment, in: .id3v2), "New comment")
        XCTAssertEqual(after.pictures.map(\.hash), picturesBefore)
        XCTAssertEqual(after.frames.filter { !editedFrames.contains($0.frameID) }
            .map { "\($0.frameID)\u{1F}\($0.text)" }.sorted(), keptFrames)
        XCTAssertEqual(after.audioDigest, before.audioDigest)
    }

    func testCreatingID3v2LeavesID3v1Independent() throws {
        let url = copy("v1.mp3")
        let before = try snapshot(url)
        let edit = MP3InfoEdit(id3v2: [.title: "From v2"])
        _ = try MP3Info.writeOriginal(edit, snapshot: before, options: MP3InfoWriteOptions(backupRoot: backups()))

        let after = try snapshot(url)
        XCTAssertTrue(after.id3v1Present)
        XCTAssertTrue(after.id3v2Present)
        XCTAssertEqual(after.id3v2Version, 3)
        XCTAssertEqual(after.value(.title, in: .id3v1), "Titre")
        XCTAssertEqual(after.value(.artist, in: .id3v1), "Artiste")
        XCTAssertEqual(after.value(.title, in: .id3v2), "From v2")
        XCTAssertEqual(after.value(.artist, in: .id3v2), "")
        XCTAssertEqual(after.audioDigest, before.audioDigest)
    }

    func testTheID3v2VersionIsPreserved() throws {
        let v23 = copy("v23.mp3")
        let before23 = try snapshot(v23)
        _ = try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "A"]), snapshot: before23,
                                      options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertEqual(try snapshot(v23).id3v2Version, 3)

        let v24 = copy("v24.mp3")
        let before24 = try snapshot(v24)
        _ = try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "B"]), snapshot: before24,
                                      options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertEqual(try snapshot(v24).id3v2Version, 4)
    }

    // MARK: Save a Copy

    func testSaveACopyLeavesTheOriginalExactlyAsItWas() throws {
        let source = copy("v23.mp3")
        embed(TestImage.canonical(seed: 5), in: source)
        let before = try snapshot(source)
        let sourceBytes = bytes(source)
        let destination = scratch.folder("Copies").appendingPathComponent("Copy.mp3")

        let edit = MP3InfoEdit(id3v2: [.title: "Copy title", .trackNumber: "7"])
        let receipt = try MP3Info.saveCopy(edit, snapshot: before, to: destination,
                                           options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertTrue(receipt.isCopy)
        XCTAssertNil(receipt.backup)

        XCTAssertEqual(bytes(source), sourceBytes)
        XCTAssertEqual(try snapshot(source).identity, before.identity)
        XCTAssertEqual(try snapshot(source).value(.title, in: .id3v2), before.value(.title, in: .id3v2))

        let copied = try snapshot(destination)
        XCTAssertEqual(copied.value(.title, in: .id3v2), "Copy title")
        XCTAssertEqual(copied.value(.trackNumber, in: .id3v2), "7")
        XCTAssertEqual(copied.id3v2Version, before.id3v2Version)
        XCTAssertEqual(copied.pictures.map(\.hash), before.pictures.map(\.hash))
        XCTAssertEqual(copied.audioDigest, before.audioDigest)
    }

    func testSaveACopyCannotReplaceAnotherFile() throws {
        let before = try snapshot(copy("v23.mp3"))
        let destination = copy("v24.mp3")
        let original = bytes(destination)
        XCTAssertThrowsError(try MP3Info.saveCopy(MP3InfoEdit(id3v2: [.title: "Replaced"]), snapshot: before, to: destination))
        XCTAssertEqual(bytes(destination), original)
    }

    func testCommentKeepsTechnicalFields() throws {
        let url = copy("v23.mp3")
        let file = try XCTUnwrap(TagFile(url: url, readOnly: false))
        file.setProperty("COMMENT:ITUNNORM", "0000025A 0000025A")
        XCTAssertTrue(file.save())
        file.close()
        let before = try snapshot(url)
        let technical = try XCTUnwrap(before.frames.first { $0.frameID == "COMM" && $0.text.contains("0000025A") })
        let receipt = try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.comment: "note"]), snapshot: before,
                                               options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertTrue(receipt.after.frames.contains { $0.digest == technical.digest })
    }

    func testSaveACopyRefusesTheSourceItself() throws {
        let source = copy("v23.mp3")
        let before = try snapshot(source)
        XCTAssertThrowsError(try MP3Info.saveCopy(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before, to: source,
                                                  options: MP3InfoWriteOptions(backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .destination)
        }
    }

    // MARK: Refusals

    func testAChangedFileIsRefused() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let replacement = bytes(scratch.add("v24.mp3", to: scratch.folder("Replacement")))
        try replacement.write(to: url)

        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before,
                                                       options: MP3InfoWriteOptions(backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .changed)
        }
        XCTAssertEqual(bytes(url), replacement)
    }

    func testAPlayingFileAndACueSegmentAreRefused() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let original = bytes(url)

        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before,
                                                       options: MP3InfoWriteOptions(isPlaying: true, backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .playing)
        }
        XCTAssertEqual(bytes(url), original)

        var cueTrack = before.track
        cueTrack.cue = CueTrack(index: 1, start: 0, end: 1_000)
        let cue = try MP3Info.read(cueTrack)
        XCTAssertEqual(cue.editBlock(isPlaying: false), .cueSegment)
        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: cue,
                                                       options: MP3InfoWriteOptions(backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .cueSegment)
        }
        XCTAssertEqual(bytes(url), original)
    }

    func testALinkIsNeverWritten() throws {
        let source = copy("v23.mp3")
        let link = scratch.folder("Links").appendingPathComponent("Linked.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let before = try snapshot(link)
        XCTAssertTrue(before.isLink)
        let original = bytes(source)
        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before,
                                                       options: MP3InfoWriteOptions(backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .link)
        }
        XCTAssertEqual(bytes(source), original)
    }

    func testAReadOnlyFileIsRefused() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        let original = bytes(url)
        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before,
                                                       options: MP3InfoWriteOptions(backupRoot: backups()))) {
            XCTAssertEqual($0 as? MP3InfoError, .notWritable)
        }
        XCTAssertEqual(bytes(url), original)
    }

    func testABackupFailureWritesNothing() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let original = bytes(url)
        let blocked = scratch.url.appendingPathComponent("not-a-folder")
        try Data("x".utf8).write(to: blocked)

        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before,
                                                       options: MP3InfoWriteOptions(backupRoot: blocked))) {
            XCTAssertEqual($0 as? MP3InfoError, .backupFailed)
        }
        XCTAssertEqual(bytes(url), original)
    }

    func testCancellationWritesNothing() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let original = bytes(url)
        var options = MP3InfoWriteOptions(backupRoot: backups())
        options.shouldContinue = { false }
        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before, options: options)) {
            XCTAssertEqual($0 as? MP3InfoError, .cancelled)
        }
        XCTAssertEqual(bytes(url), original)
    }

    /// Cancelled once the backup is made, before the staged copy reaches the original.
    func testCancellationAfterTheBackupLeavesNoStagedFile() throws {
        let url = copy("v23.mp3")
        let folder = url.deletingLastPathComponent()
        let before = try snapshot(url)
        let original = bytes(url)
        var calls = 0
        var options = MP3InfoWriteOptions(backupRoot: backups())
        options.shouldContinue = {
            calls += 1
            return calls == 1
        }
        XCTAssertThrowsError(try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "x"]), snapshot: before, options: options)) {
            XCTAssertEqual($0 as? MP3InfoError, .cancelled)
        }
        XCTAssertEqual(bytes(url), original)
        XCTAssertTrue(Cleaner.junkFiles(under: folder).isEmpty)
    }

    // MARK: ID3v1 widths

    func testID3v1TruncationIsWarnedAndApplied() throws {
        let url = copy("v1.mp3")
        let before = try snapshot(url)
        let long = String(repeating: "A", count: 40)
        let edit = MP3InfoEdit(id3v1: [.title: long])
        let warnings = MP3Info.warnings(for: edit, in: before)
        XCTAssertTrue(warnings.contains { $0.contains("30") }, "\(warnings)")

        _ = try MP3Info.writeOriginal(edit, snapshot: before, options: MP3InfoWriteOptions(backupRoot: backups()))
        let after = try snapshot(url)
        XCTAssertEqual(after.value(.title, in: .id3v1), String(long.prefix(30)))
    }

    func testID3v1LossyTextIsWarned() throws {
        let url = copy("v1.mp3")
        let before = try snapshot(url)
        let warnings = MP3Info.warnings(for: MP3InfoEdit(id3v1: [.artist: "Artist 🎷"]), in: before)
        XCTAssertTrue(warnings.contains { $0.contains("Latin-1") }, "\(warnings)")
    }

    // MARK: Undo

    func testUndoPutsTheOriginalBytesBack() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let originalBytes = bytes(url)
        let receipt = try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "Changed"]), snapshot: before,
                                                options: MP3InfoWriteOptions(backupRoot: backups()))
        XCTAssertEqual(try snapshot(url).value(.title, in: .id3v2), "Changed")

        let restored = try MP3Info.undo(receipt)
        XCTAssertEqual(restored.value(.title, in: .id3v2), before.value(.title, in: .id3v2))
        XCTAssertEqual(restored.id3v1, before.id3v1)
        XCTAssertEqual(restored.frames.map { "\($0.frameID)\u{1F}\($0.text)" }.sorted(),
                       before.frames.map { "\($0.frameID)\u{1F}\($0.text)" }.sorted())
        XCTAssertEqual(restored.audioDigest, before.audioDigest)
        XCTAssertEqual(bytes(url), originalBytes)
    }

    func testUndoIsRefusedWhenTheFileChangedAgain() throws {
        let url = copy("v23.mp3")
        let before = try snapshot(url)
        let receipt = try MP3Info.writeOriginal(MP3InfoEdit(id3v2: [.title: "Changed"]), snapshot: before,
                                                options: MP3InfoWriteOptions(backupRoot: backups()))
        let replacement = bytes(scratch.add("v24.mp3", to: scratch.folder("Other")))
        try replacement.write(to: url)
        XCTAssertThrowsError(try MP3Info.undo(receipt)) {
            XCTAssertEqual($0 as? MP3InfoError, .changed)
        }
        XCTAssertEqual(bytes(url), replacement)
    }
}