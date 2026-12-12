import Foundation
import XCTest
@testable import TuneMenderCore

final class ClassicFolderTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicFolderTests-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClassicFolderTests-" + UUID().uuidString, isDirectory: true)
        root = base
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: The fixtures

    /// A new empty folder under the test root.
    private func makeFolder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The BMP of one sheet, as the writer makes it.
    private func sheet(_ sheet: ClassicSheet) -> Data {
        ClassicSkinWriter.bmp(ClassicStandIn.sheet(sheet))
    }

    /// A file of `size` bytes that takes no room on disk: the directory reports the size, and the
    /// reader must refuse it from that size alone, without reading a byte.
    private func sparse(_ url: URL, size: Int) throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(size))
        try handle.close()
    }

    private func expect(_ folder: URL, _ limits: ClassicArchiveLimits,
                        _ error: ClassicArchiveError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ClassicFolder(folder: folder, limits: limits), file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, error, file: file, line: line)
        }
    }

    // MARK: Reading a folder

    func testAFlatFolderOfSheetsParsesAsTheSameSkinAsTheSameFilesZipped() throws {
        let folder = try makeFolder("flat")
        var files = [(name: String, data: Data)]()
        for sheetCase in ClassicSheet.allCases {
            let data = sheet(sheetCase)
            try data.write(to: folder.appendingPathComponent(sheetCase.fileName))
            files.append((name: sheetCase.fileName, data: data))
        }

        let unpacked = try ClassicFolder(folder: folder)
        let fromFolder = try ClassicSkin.parse(unpacked)
        // The same files, zipped in name order: the store does exactly this before it keeps them.
        let fromArchive = try ClassicSkin.parse(
            try ClassicArchive(data: ClassicSkinWriter.zip(files.sorted { $0.name < $1.name })))

        XCTAssertEqual(Set(unpacked.names), Set(files.map { $0.name }))
        XCTAssertEqual(unpacked.files.map { $0.name }, unpacked.names)
        XCTAssertEqual(fromFolder.sheets, fromArchive.sheets)
        XCTAssertEqual(fromFolder.playlist, fromArchive.playlist)
        XCTAssertEqual(fromFolder.visualizer, fromArchive.visualizer)
        XCTAssertEqual(fromFolder.regions, fromArchive.regions)
        XCTAssertEqual(fromFolder.report, fromArchive.report)
        XCTAssertEqual(fromFolder.report.status, .compatible)
        XCTAssertEqual(fromFolder.sheets.count, ClassicSheet.allCases.count)
    }

    func testASingleWrappingFolderIsUsed() throws {
        let outer = try makeFolder("wrapped")
        let inner = try makeFolder("wrapped/My Skin")
        let data = sheet(.main)
        try data.write(to: inner.appendingPathComponent("MAIN.BMP"))

        let folder = try ClassicFolder(folder: outer)
        XCTAssertEqual(folder.names, ["MAIN.BMP"])
        XCTAssertEqual(folder.files.map { $0.name }, ["MAIN.BMP"])
        XCTAssertEqual(try folder.data(for: "main.bmp"), data)

        // The skin itself reads back from the wrapping folder.
        let skin = try ClassicSkin.parse(folder)
        XCTAssertEqual(skin.sheets[.main]?.width, ClassicStandIn.standardSize(of: .main).width)
    }

    func testFilesAndAFolderAtTheTopLevelUseOnlyTheFiles() throws {
        // Not a wrapping folder: the sub-folder is skipped, a skin is flat.
        let outer = try makeFolder("mixed")
        let inner = try makeFolder("mixed/Sub")
        let data = sheet(.main)
        try data.write(to: outer.appendingPathComponent("MAIN.BMP"))
        try data.write(to: inner.appendingPathComponent("CBUTTONS.BMP"))

        let folder = try ClassicFolder(folder: outer)
        XCTAssertEqual(folder.names, ["MAIN.BMP"])
    }

    func testMixedCaseNamesAreNormalised() throws {
        let folder = try makeFolder("case")
        let data = sheet(.main)
        try data.write(to: folder.appendingPathComponent("Main.Bmp"))

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["MAIN.BMP"])
        XCTAssertEqual(skin.files.map { $0.name }, ["MAIN.BMP"])
        XCTAssertEqual(try skin.data(for: "MAIN.BMP"), data)
        XCTAssertEqual(try skin.data(for: "main.bmp"), data)
        XCTAssertNil(try skin.data(for: "nope.bmp"))
    }

    func testOfTwoFilesWithTheSameNormalisedNameTheLaterOneInNameOrderWins() throws {
        let folder = try makeFolder("collide")
        let lower = sheet(.main)
        let upper = sheet(.cbuttons)
        // Two names that differ only by case normalise to the same name. A case-insensitive volume
        // holds only one of the two, and the test is then skipped.
        try lower.write(to: folder.appendingPathComponent("A-main.bmp"))
        try upper.write(to: folder.appendingPathComponent("A-MAIN.BMP"))
        let listed = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        try XCTSkipIf(listed.count != 2, "the volume is case-insensitive")

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["A-MAIN.BMP"])
        // "A-main.bmp" sorts after "A-MAIN.BMP" (the upper-case name is smaller byte for byte),
        // so the copy under the lower-case name is the one kept.
        XCTAssertEqual(try skin.data(for: "a-main.bmp"), lower)
    }

    func testASymbolicLinkIsNeverFollowed() throws {
        let folder = try makeFolder("link")
        let outside = try makeFolder("outside")
        let secret = sheet(.main)
        try secret.write(to: outside.appendingPathComponent("MAIN.BMP"))
        let real = sheet(.cbuttons)
        try real.write(to: folder.appendingPathComponent("CBUTTONS.BMP"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("MAIN.BMP"),
                                                   withDestinationURL: outside.appendingPathComponent("MAIN.BMP"))

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["CBUTTONS.BMP"])
        XCTAssertNil(try skin.data(for: "main.bmp"))
    }

    func testASymbolicLinkFolderIsNeverFollowed() throws {
        let folder = try makeFolder("linkfolder")
        let outside = try makeFolder("outside")
        let secret = sheet(.main)
        try secret.write(to: outside.appendingPathComponent("MAIN.BMP"))
        let real = sheet(.cbuttons)
        try real.write(to: folder.appendingPathComponent("CBUTTONS.BMP"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Sub"),
                                                   withDestinationURL: outside)

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["CBUTTONS.BMP"])
    }

    func testHiddenFilesAndMacOSXAreSkipped() throws {
        let folder = try makeFolder("hidden")
        let macosx = try makeFolder("hidden/__MACOSX")
        let data = sheet(.main)
        try data.write(to: folder.appendingPathComponent("MAIN.BMP"))
        try Data("junk".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        try Data("junk".utf8).write(to: folder.appendingPathComponent("._MAIN.BMP"))
        try Data("junk".utf8).write(to: macosx.appendingPathComponent("._MAIN.BMP"))

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["MAIN.BMP"])
        XCTAssertEqual(try skin.data(for: "main.bmp"), data)
    }

    func testANestedArchiveIsSkippedUnopened() throws {
        let folder = try makeFolder("nested")
        let real = sheet(.main)
        try real.write(to: folder.appendingPathComponent("MAIN.BMP"))
        // Not even a ZIP: a name that says archive is enough, and nothing is opened.
        try Data("not a zip at all".utf8).write(to: folder.appendingPathComponent("old.WSZ"))
        try Data("not a zip at all".utf8).write(to: folder.appendingPathComponent("inner.zip"))
        try Data("not a zip at all".utf8).write(to: folder.appendingPathComponent("wal.WAL"))

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.names, ["MAIN.BMP"])
        XCTAssertNil(try skin.data(for: "old.wsz"))
    }

    func testAnEmptyFolderIsNotASkin() throws {
        let folder = try makeFolder("empty")
        expect(folder, .standard, .notAnArchive)
    }

    func testAFolderHoldingOnlyAFolderIsNotASkin() throws {
        let outer = try makeFolder("onlyfolder")
        _ = try makeFolder("onlyfolder/Sub")
        expect(outer, .standard, .notAnArchive)
    }

    // MARK: The limits

    func testMoreFilesThanTheLimitAreRefused() throws {
        let folder = try makeFolder("many")
        let data = sheet(.main)
        try data.write(to: folder.appendingPathComponent("A.BMP"))
        try data.write(to: folder.appendingPathComponent("B.BMP"))
        try data.write(to: folder.appendingPathComponent("C.BMP"))

        var limits = ClassicArchiveLimits()
        limits.entries = 2
        expect(folder, limits, .tooManyEntries)
    }

    func testAFileOverTheLimitIsRefusedFromItsSizeAlone() throws {
        let folder = try makeFolder("big")
        let url = folder.appendingPathComponent("HUGE.BMP")
        try sparse(url, size: 1024)

        var limits = ClassicArchiveLimits()
        limits.entryBytes = 16
        expect(folder, limits, .entryTooLarge("HUGE.BMP"))
    }

    func testTheSumOfTheSizesIsChecked() throws {
        let folder = try makeFolder("total")
        let data = sheet(.main)
        try data.write(to: folder.appendingPathComponent("A.BMP"))
        try data.write(to: folder.appendingPathComponent("B.BMP"))

        var limits = ClassicArchiveLimits()
        limits.totalBytes = data.count + 1
        expect(folder, limits, .totalTooLarge)
    }

    // MARK: The report

    private func report() -> ClassicSkinReport {
        ClassicSkinReport(lines: [
            ClassicSkinReport.Line(resource: "MAIN.BMP", status: .provided, detail: ""),
            ClassicSkinReport.Line(resource: "TITLEBAR.BMP", status: .missing, detail: ""),
            ClassicSkinReport.Line(resource: "GEN.BMP", status: .ignored, detail: "not used by this version"),
        ], status: .compatibleWithFallback)
    }

    func testTheReportAsTextStartsWithTheStatusWords() {
        let text = report().text(statusWords: "Compatible, with stand-ins")
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[0], "Compatible, with stand-ins")
        XCTAssertEqual(lines[1], "MAIN.BMP — provided")
        XCTAssertEqual(lines[2], "TITLEBAR.BMP — missing")
        XCTAssertEqual(lines[3], "GEN.BMP — ignored — not used by this version")
    }

    func testTheReportAsJSONHoldsTheKeysAndTheLinesInOrder() throws {
        let data = report().json(id: "0123456789abcdef.wsz")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["format"] as? String, "classic")
        XCTAssertEqual(object["version"] as? Int, ClassicSkin.readerVersion)
        XCTAssertEqual(object["id"] as? String, "0123456789abcdef.wsz")
        XCTAssertEqual(object["status"] as? String, "compatibleWithFallback")

        let resources = try XCTUnwrap(object["resources"] as? [[String: Any]])
        XCTAssertEqual(resources.count, 3)
        XCTAssertEqual(resources.map { $0["name"] as? String },
                       ["MAIN.BMP", "TITLEBAR.BMP", "GEN.BMP"])
        XCTAssertEqual(resources.map { $0["status"] as? String }, ["provided", "missing", "ignored"])
        XCTAssertEqual(resources.map { $0["detail"] as? String },
                       ["", "", "not used by this version"])
        // Pretty-printed: not one line.
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\n"))
    }

    func testTheReportJSONHasANullIdWhenThereIsNone() throws {
        let data = report().json(id: nil)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let id = try XCTUnwrap(object["id"], "the id key is there")
        XCTAssertTrue(id is NSNull)
    }

    func testTheReaderVersionIsTwo() {
        // 2 since task 084: the reader that knows the HD pictures.
        XCTAssertEqual(ClassicSkin.readerVersion, 2)
    }
}