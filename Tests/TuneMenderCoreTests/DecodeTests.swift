import XCTest
@testable import TuneMenderCore

final class DecodeTests: XCTestCase {
    private let scratch = Scratch()

    private var vorbis: URL {
        Bundle.module.url(forResource: "Fixtures/vorbis.ogg", withExtension: nil)!
    }

    func testDecodesForPlaybackWithoutTouchingTheSource() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let source = vorbis
        let before = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let folder = scratch.folder("decoded")
        let file = try converter.decodeForPlayback(source: source, into: folder, name: "track-1", cancelled: { false })
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        XCTAssertGreaterThan(size, 0)
        XCTAssertEqual(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, before)
    }

    func testCancelledDecodeThrowsAndLeavesNothing() throws {
        guard let converter = Converter.locate() else { throw XCTSkip("ffmpeg absent") }
        let folder = scratch.folder("cancelled")
        XCTAssertThrowsError(try converter.decodeForPlayback(source: vorbis, into: folder, name: "track-1",
                                                             cancelled: { true })) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
