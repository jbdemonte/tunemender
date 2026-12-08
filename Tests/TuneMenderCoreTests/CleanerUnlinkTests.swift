import XCTest
@testable import TuneMenderCore

final class CleanerUnlinkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tm-unlink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func pinned() throws -> Cleaner.Pinned { try XCTUnwrap(Cleaner.Pinned(root)) }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testAPlainFileGoesAndNothingElseDoes() throws {
        let file = root.appendingPathComponent("._track.mp3")
        try Data([1]).write(to: file)
        XCTAssertTrue(try pinned().unlinkFile(file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(try pinned().unlinkFile(file), "gone already: said, not hidden")
    }

    func testAFolderThatTookTheNameOfTheFileKeepsWhatItHolds() throws {
        let folder = root.appendingPathComponent(".DS_Store")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inside = folder.appendingPathComponent("song.mp3")
        try Data([1]).write(to: inside)
        XCTAssertFalse(try pinned().unlinkFile(folder))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    func testALinkIsLeftAndSoIsWhatItPointsTo() throws {
        let target = root.appendingPathComponent("song.mp3")
        try Data([1]).write(to: target)
        let link = root.appendingPathComponent("._song.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertFalse(try pinned().unlinkFile(link))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testLookingStopsWhenAsked() throws {
        for index in 0..<200 { try Data([1]).write(to: root.appendingPathComponent("._\(index)")) }
        XCTAssertEqual(Cleaner.junkFiles(under: root).count, 200)
        // Asked to stop once it is inside the folder, not before it opens it.
        var asked = 0
        let found = Cleaner.junkFiles(under: root, stopped: { asked += 1; return asked > 1 }).count
        XCTAssertGreaterThan(found, 0); XCTAssertLessThan(found, 200)
    }

    func testAFolderSwappedForALinkLeadsNowhere() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("tm-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let victim = outside.appendingPathComponent("._song.mp3")
        try Data([1]).write(to: victim)
        // The album folder the file was found in has become a link to somewhere else.
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Album"), withDestinationURL: outside)
        XCTAssertFalse(try pinned().unlinkFile(root.appendingPathComponent("Album/._song.mp3")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: victim.path))
        // And one level down, a real folder still works.
        let real = root.appendingPathComponent("Real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try Data([1]).write(to: real.appendingPathComponent(".DS_Store"))
        XCTAssertTrue(try pinned().unlinkFile(real.appendingPathComponent(".DS_Store")))
    }

    func testAFolderIsKnownAgainByWhatItIsNotByItsName() throws {
        let before = try XCTUnwrap(Cleaner.Pinned.identity(of: root))
        XCTAssertEqual(try pinned().identity, before)
        // The folder is moved aside, still there, and another one takes its name.
        let aside = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-aside")
        try FileManager.default.moveItem(at: root, to: aside)
        defer { try? FileManager.default.removeItem(at: aside) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertNotEqual(try XCTUnwrap(Cleaner.Pinned.identity(of: root)), before)
        XCTAssertEqual(Cleaner.Pinned.identity(of: aside), before)
    }

    func testAFolderHeldOpenIsStillItselfOnceMovedAside() throws {
        let pin = try pinned()
        try Data([1]).write(to: root.appendingPathComponent("._a"))
        let aside = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-aside")
        try FileManager.default.moveItem(at: root, to: aside)
        defer { try? FileManager.default.removeItem(at: aside) }
        // Another folder under the old name, with a file of the same name: it is not the one that goes.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("._a"))
        XCTAssertTrue(pin.unlinkFile(root.appendingPathComponent("._a")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("._a").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.appendingPathComponent("._a").path))
    }

    func testWhatIsCountedIsReadFromTheFolderHeldOpen() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Album"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("Album/._one.mp3"))
        try Data([1]).write(to: root.appendingPathComponent(".DS_Store"))
        try Data([1]).write(to: root.appendingPathComponent("Album/one.mp3"))
        let pin = try pinned()
        // Moved aside, another folder under its name: what is counted is still what the pin holds.
        let aside = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "-aside")
        try FileManager.default.moveItem(at: root, to: aside)
        defer { try? FileManager.default.removeItem(at: aside) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let found = try XCTUnwrap(pin.hiddenFiles(stopped: { false }))
        XCTAssertEqual(found.map(\.lastPathComponent).sorted(), [".DS_Store", "._one.mp3"])
        XCTAssertTrue(found.allSatisfy { pin.unlinkFile($0) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: aside.appendingPathComponent("Album/one.mp3").path))
        XCTAssertNil(pin.hiddenFiles(stopped: { true }))
    }

    func testASecondLookFindsTheSameFilesInAWideFolder() throws {
        for index in 0..<300 {
            let album = root.appendingPathComponent("Album \(index)")
            try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
            try Data([1]).write(to: album.appendingPathComponent("._a"))
        }
        let pin = try pinned()
        XCTAssertEqual(pin.hiddenFiles(stopped: { false })?.count, 300)
        XCTAssertEqual(pin.hiddenFiles(stopped: { false })?.count, 300)
    }

    func testAFileDeepDownIsFoundWithFewFoldersOpen() throws {
        var deep = root!
        for index in 0..<40 { deep = deep.appendingPathComponent("d\(index)") }
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try Data([1]).write(to: deep.appendingPathComponent(".DS_Store"))
        for index in 0..<80 { try FileManager.default.createDirectory(at: root.appendingPathComponent("w\(index)"), withIntermediateDirectories: true) }
        let pin = try pinned()
        // Room for a dozen more open folders, far fewer than the tree is wide or deep.
        var limit = rlimit(); getrlimit(RLIMIT_NOFILE, &limit)
        let before = limit
        let used = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap { Int($0) }.max()) ?? 64
        limit.rlim_cur = rlim_t(used + 12); setrlimit(RLIMIT_NOFILE, &limit)
        let found = pin.hiddenFiles(stopped: { false })
        var restored = before; setrlimit(RLIMIT_NOFILE, &restored)
        XCTAssertEqual(found?.count, 1)
    }

    func testAMusicFolderReachedThroughALinkIsNotHeld() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("tm-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("Music"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Shelf"), withDestinationURL: outside)
        XCTAssertNil(Cleaner.Pinned(root.appendingPathComponent("Shelf/Music"), on: root))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Real/Music"), withIntermediateDirectories: true)
        XCTAssertNotNil(Cleaner.Pinned(root.appendingPathComponent("Real/Music"), on: root))
        XCTAssertNotNil(Cleaner.Pinned(root, on: root))
        XCTAssertNil(Cleaner.Pinned(outside, on: root))
    }
}
