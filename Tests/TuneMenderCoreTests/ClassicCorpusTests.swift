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
        var failures: [String] = []
        let files = try corpus()
        for url in files {
            do {
                let archive = try ClassicArchive(data: Data(contentsOf: url))
                if archive.entries.isEmpty { failures.append("\(url.lastPathComponent): no entry") }
                for entry in archive.entries where try archive.data(for: entry.name)?.count != entry.size {
                    failures.append("\(url.lastPathComponent): \(entry.name) reads back wrong")
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error)")
            }
        }
        print("Classic corpus, archives: \(files.count - failures.count) of \(files.count) read")
        XCTAssertEqual(failures, [])
    }
}
