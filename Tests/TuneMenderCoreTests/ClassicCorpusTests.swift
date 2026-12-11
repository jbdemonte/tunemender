import XCTest
@testable import TuneMenderCore

/// Real Classic skins, read from a folder on this Mac and never kept in the repository: their
/// authors did not allow redistribution. Skipped unless `TUNEMENDER_CLASSIC_CORPUS` names a folder
/// of `.wsz` files.
final class ClassicCorpusTests: XCTestCase {
    private func corpus() throws -> [URL] {
        guard let path = ProcessInfo.processInfo.environment["TUNEMENDER_CLASSIC_CORPUS"], !path.isEmpty else {
            throw XCTSkip("TUNEMENDER_CLASSIC_CORPUS is not set")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["wsz", "zip"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw XCTSkip("no .wsz file in \(path)") }
        return files
    }

    func testEveryArchiveOpensAndEveryEntryReadsBack() throws {
        for url in try corpus() {
            let archive = try ClassicArchive(data: Data(contentsOf: url))
            XCTAssertFalse(archive.entries.isEmpty, url.lastPathComponent)
            for entry in archive.entries {
                let data = try archive.data(for: entry.name)
                XCTAssertEqual(data?.count, entry.size, "\(url.lastPathComponent) \(entry.name)")
            }
        }
    }
}
