import XCTest
@testable import TuneMenderCore

final class CleanerUnlinkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tm-unlink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testAPlainFileGoesAndNothingElseDoes() throws {
        let file = root.appendingPathComponent("._track.mp3")
        try Data([1]).write(to: file)
        XCTAssertTrue(Cleaner.unlinkFile(file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(Cleaner.unlinkFile(file), "gone already: said, not hidden")
    }

    func testAFolderThatTookTheNameOfTheFileKeepsWhatItHolds() throws {
        let folder = root.appendingPathComponent(".DS_Store")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inside = folder.appendingPathComponent("song.mp3")
        try Data([1]).write(to: inside)
        XCTAssertFalse(Cleaner.unlinkFile(folder))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    func testALinkIsLeftAndSoIsWhatItPointsTo() throws {
        let target = root.appendingPathComponent("song.mp3")
        try Data([1]).write(to: target)
        let link = root.appendingPathComponent("._song.mp3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertFalse(Cleaner.unlinkFile(link))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testLookingStopsWhenAsked() throws {
        for index in 0..<200 { try Data([1]).write(to: root.appendingPathComponent("._\(index)")) }
        XCTAssertEqual(Cleaner.junkFiles(under: root).count, 200)
        XCTAssertLessThan(Cleaner.junkFiles(under: root, stopped: { true }).count, 200)
    }
}
