import Foundation
import XCTest
@testable import TuneMenderCore

// Stage 2a of tasks/084: the paths inside the skin (A4) and the sentence of A5 that says
// TUNEMENDER-HD.JSON joins the known names. The manifest's content does not matter here — only its
// name and its place — so every manifest below holds bytes that are not JSON at all; reading and
// parsing it is stage 2b.
final class ClassicHDSourceTests: XCTestCase {
    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicHDSourceTests-" + UUID().uuidString, isDirectory: true)

    /// The bytes of every manifest in these tests: name and place only (stage 2a).
    private let manifestBytes = Data("not JSON at all".utf8)

    override func setUpWithError() throws {
        // TUNEMENDER_TEST_DIR, when set, names the folder the tests work in: a case-sensitive
        // volume runs the tests that need two names differing only in case (they skip elsewhere).
        let parent = ProcessInfo.processInfo.environment["TUNEMENDER_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let base = parent
            .appendingPathComponent("ClassicHDSourceTests-" + UUID().uuidString, isDirectory: true)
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

    /// A sub-folder of `folder`, created with its path ("hd/4x").
    private func makeSubFolder(_ folder: URL, _ relative: String) throws -> URL {
        let url = folder.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes `data` at the path `relative` inside `folder`, creating the folders on the way.
    @discardableResult
    private func write(_ data: Data, to folder: URL, _ relative: String) throws -> URL {
        let url = folder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    /// The BMP of one sheet, as the writer makes it.
    private func sheet(_ sheet: ClassicSheet) -> Data {
        ClassicSkinWriter.bmp(ClassicStandIn.sheet(sheet))
    }

    /// Reads an archive built with `ClassicSkinWriter.zip`.
    private func read(_ data: Data, _ limits: ClassicArchiveLimits = .standard) throws -> ClassicArchive {
        try ClassicArchive(data: data, limits: limits)
    }

    private func expect(_ folder: URL, _ limits: ClassicArchiveLimits,
                        _ error: ClassicArchiveError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try ClassicFolder(folder: folder, limits: limits), file: file, line: line) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, error, file: file, line: line)
        }
    }

    // MARK: The sources: archives written by the writer, with a wrapping folder

    func testHDFilesAreFoundAtPathWhateverTheirCaseAndAreNotInTheFlatTable() throws {
        let main = sheet(.main)
        let png2 = Data("png two".utf8)
        let png4 = Data("png four".utf8)
        // A wrapping folder, one manifest in it, and one HD file per density, in two cases.
        let data = ClassicSkinWriter.zip([
            (name: "My Skin/MAIN.BMP", data: main),
            (name: "My Skin/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "My Skin/hd/2x/main.png", data: png2),
            (name: "My Skin/HD/4X/Main.PNG", data: png4),
        ])
        let archive = try read(data)

        // The HD files are out of the flat table: they never replace a Classic file and are never
        // reported, and nothing else is skipped either. The manifest at the base is a Classic file
        // like any other (only files under `hd/` are HD files).
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.ignored, [])
        XCTAssertEqual(archive.hdManifestPaths, ["My Skin/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.folder(of: "MAIN.BMP"), "My Skin")
        XCTAssertNil(archive.folder(of: "nope.bmp"))
        XCTAssertEqual(try archive.data(for: "main.bmp"), main)
        // An HD file is reachable only through data(atPath:).
        XCTAssertNil(try archive.data(for: "MAIN.PNG"))

        // Whatever the case of the query and the slashes: the stored "My Skin/hd/2x/main.png" and
        // "My Skin/HD/4X/Main.PNG", read back in several forms each.
        XCTAssertEqual(try archive.data(atPath: "my skin/hd/2x/main.png"), png2)
        XCTAssertEqual(try archive.data(atPath: "My Skin\\HD\\2x\\MAIN.png"), png2)
        XCTAssertEqual(try archive.data(atPath: "MY SKIN/Hd/2x/MAIN.PNG"), png2)
        XCTAssertEqual(try archive.data(atPath: "My Skin/hd/4x/main.png"), png4)
        XCTAssertEqual(try archive.data(atPath: "my skin\\HD\\4x\\main.png"), png4)
        XCTAssertNil(try archive.data(atPath: "My Skin/hd/2x/missing.png"))

        // A5's one sentence: the manifest is a known name, never an "ignored" line of step 6, and
        // the HD files are out of `names`, so they cannot be one either.
        let skin = try ClassicSkin.parse(archive)
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
        XCTAssertFalse(skin.report.lines.contains { $0.status == .ignored },
                       "no ignored line: the manifest is known and the HD files are out of names")
    }

    func testWithoutAManifestHDFilesAreFlattenedAsToday() throws {
        let main = sheet(.main)
        let png4 = Data("png four".utf8)
        let data = ClassicSkinWriter.zip([
            (name: "My Skin/MAIN.BMP", data: main),
            (name: "My Skin/hd/4x/main.png", data: png4),
        ])
        let archive = try read(data)

        // No manifest: nothing changes anywhere. The file is a Classic file like any other, named
        // by its last component.
        XCTAssertEqual(archive.names, ["MAIN.BMP", "MAIN.PNG"])
        XCTAssertEqual(archive.ignored, [])
        XCTAssertEqual(archive.hdManifestPaths, [])
        XCTAssertEqual(try archive.data(for: "main.png"), png4)
        // The path table exists with or without manifests: the file is found at its path.
        XCTAssertEqual(try archive.data(atPath: "my skin/hd/4x/main.png"), png4)
        XCTAssertEqual(archive.folder(of: "MAIN.PNG"), "My Skin/hd/4x")

        // And in the parse it is flattened as today: an unknown name, one ignored line.
        let skin = try ClassicSkin.parse(archive)
        XCTAssertTrue(skin.report.lines.contains {
            $0.resource == "MAIN.PNG" && $0.status == .ignored
        })
    }

    func testTwoManifestsExcludeUnderEveryRootAndOneMayBeInsideHD() throws {
        let main = sheet(.main)
        let png2 = Data("png two".utf8)
        let png4 = Data("png four".utf8)
        let data = ClassicSkinWriter.zip([
            (name: "Slate/MAIN.BMP", data: main),
            (name: "Slate/TUNEMENDER-HD.JSON", data: manifestBytes),
            // The second manifest, inside the first one's `hd`: the roots are "Slate" and
            // "Slate/hd", and the exclusion applies under each of them.
            (name: "Slate/hd/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "Slate/hd/4x/main.png", data: png4),
            (name: "Slate/hd/hd/2x/main.png", data: png2),
        ])
        let archive = try read(data)

        // Both manifests are counted, in the directory's order; the flat table holds MAIN.BMP and
        // the base's manifest (the second manifest is itself an HD file of the first root).
        XCTAssertEqual(archive.hdManifestPaths, ["Slate/TUNEMENDER-HD.JSON", "Slate/hd/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.ignored, [])
        XCTAssertEqual(try archive.data(atPath: "slate/hd/4x/main.png"), png4)
        XCTAssertEqual(try archive.data(atPath: "Slate/hd/hd/2x/main.png"), png2)

        // The memory source answers the same, from its keys: the manifest paths in the order the
        // keys sorted in ("Slate/MAIN.BMP", "Slate/TUNEMENDER-HD.JSON", "Slate/hd/4x/main.png",
        // "Slate/hd/TUNEMENDER-HD.JSON", "Slate/hd/hd/2x/main.png").
        let memory = ClassicMemorySource(files: [
            "Slate/MAIN.BMP": main,
            "Slate/TUNEMENDER-HD.JSON": manifestBytes,
            "Slate/hd/TUNEMENDER-HD.JSON": manifestBytes,
            "Slate/hd/4x/main.png": png4,
            "Slate/hd/hd/2x/main.png": png2,
        ])
        XCTAssertEqual(memory.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(memory.hdManifestPaths, ["Slate/TUNEMENDER-HD.JSON", "Slate/hd/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(memory.folder(of: "MAIN.BMP"), "Slate")
        XCTAssertEqual(try memory.data(atPath: "slate/hd/4x/main.png"), png4)
        XCTAssertEqual(try memory.data(atPath: "Slate/hd/hd/2x/main.png"), png2)
    }

    func testRootsDifferingOnlyInCaseAndAManifestInAnotherFolderThanMAINBMP() throws {
        let main = sheet(.main)
        let png2 = Data("png two".utf8)
        let png4 = Data("png four".utf8)
        // Three manifests: the first in "SLATE/inner", a folder of its own and not the one holding
        // MAIN.BMP; the other two in "Slate" and "SLATE", the same folder written in two cases.
        // The pictures and the HD files are written in yet other cases.
        let data = ClassicSkinWriter.zip([
            (name: "slate/MAIN.BMP", data: main),
            (name: "SLATE/inner/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "Slate/tunemender-hd.json", data: manifestBytes),
            (name: "SLATE/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "SLATE/hd/4x/main.png", data: png4),
            (name: "slate/inner/hd/2x/main.png", data: png2),
        ])
        let archive = try read(data)

        // The paths as written, in the directory's order; every root takes the HD files under it,
        // whatever the case of the paths — the two case-only-differing roots exclude the same file.
        XCTAssertEqual(archive.hdManifestPaths,
                       ["SLATE/inner/TUNEMENDER-HD.JSON", "Slate/tunemender-hd.json",
                        "SLATE/TUNEMENDER-HD.JSON"])
        // The three manifests are Classic files at their own bases; the flat table keeps the last
        // of the two whose normalised name collides, as the archive does; the two HD files are out.
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.folder(of: "MAIN.BMP"), "slate")
        XCTAssertEqual(try archive.data(atPath: "slate/hd/4x/main.png"), png4)
        XCTAssertEqual(try archive.data(atPath: "SLATE/Inner/hd/2x/MAIN.png"), png2)

        // The memory source, the same: keys sorted — "SLATE/..." before "Slate/..." and
        // "slate/..." (an upper-case byte is smaller); "SLATE/TUNEMENDER-HD.JSON" before
        // "SLATE/hd/..." ('T' < 'h').
        let memory = ClassicMemorySource(files: [
            "slate/MAIN.BMP": main,
            "SLATE/inner/TUNEMENDER-HD.JSON": manifestBytes,
            "Slate/tunemender-hd.json": manifestBytes,
            "SLATE/TUNEMENDER-HD.JSON": manifestBytes,
            "SLATE/hd/4x/main.png": png4,
            "slate/inner/hd/2x/main.png": png2,
        ])
        XCTAssertEqual(memory.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(memory.hdManifestPaths,
                       ["SLATE/TUNEMENDER-HD.JSON", "SLATE/inner/TUNEMENDER-HD.JSON",
                        "Slate/tunemender-hd.json"])
        XCTAssertEqual(try memory.data(atPath: "slate/hd/4x/main.png"), png4)
        XCTAssertEqual(try memory.data(atPath: "SLATE/Inner/hd/2x/MAIN.png"), png2)
    }

    func testAnUnreadableManifestStillExcludesHD() throws {
        // The manifest bytes above are not JSON: a skin that ships a manifest declares `hd/` as its
        // HD folder whatever the manifest holds. (Reading it is stage 2b.)
        let main = sheet(.main)
        let png4 = Data("png four".utf8)
        let data = ClassicSkinWriter.zip([
            (name: "Slate/MAIN.BMP", data: main),
            (name: "Slate/TUNEMENDER-HD.JSON", data: Data([0x00, 0xFF, 0xFE])),
            (name: "Slate/hd/4x/main.png", data: png4),
        ])
        let archive = try read(data)
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.hdManifestPaths, ["Slate/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try archive.data(atPath: "Slate/hd/4x/main.png"), png4)
    }

    func testTwoEntriesWithOnePathAreAmbiguous() throws {
        let png = Data("png".utf8)
        // Two entries, one path: the same one written with "/" and with "\", in two cases. A
        // manifest at the base, so both copies are HD files of the root "Slate" and out of the
        // flat table: the names are the same on both sides.
        let data = ClassicSkinWriter.zip([
            (name: "Slate/hd/4x/main.png", data: png),
            (name: "SLATE\\HD\\4X\\main.png", data: png),
            (name: "Slate/MAIN.BMP", data: sheet(.main)),
            (name: "Slate/TUNEMENDER-HD.JSON", data: manifestBytes),
        ])
        let archive = try read(data)
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertThrowsError(try archive.data(atPath: "Slate/hd/4x/main.png")) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinSourceError, .ambiguous("Slate/hd/4x/main.png"))
        }
        // The memory source, the same files as keys.
        let memory = ClassicMemorySource(files: [
            "Slate/hd/4x/main.png": png,
            "SLATE\\HD\\4X\\main.png": png,
            "Slate/MAIN.BMP": sheet(.main),
            "Slate/TUNEMENDER-HD.JSON": manifestBytes,
        ])
        XCTAssertThrowsError(try memory.data(atPath: "slate/hd/4x/main.png")) { thrown in
            XCTAssertEqual(thrown as? ClassicSkinSourceError, .ambiguous("slate/hd/4x/main.png"))
        }
        XCTAssertEqual(memory.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
    }

    func testTheTotalCountsEveryPathTableEntryWithAManifestAndOnlyTheKeptOnesWithout() throws {
        // Two entries that normalise to one name, 8 bytes each.
        let entries = [(name: "a/main.bmp", data: Data(repeating: 1, count: 8)),
                       (name: "b/main.bmp", data: Data(repeating: 2, count: 8))]
        let withoutManifest = ClassicSkinWriter.zip(entries)
        var limits = ClassicArchiveLimits()
        limits.totalBytes = 10
        // Without a manifest, exactly as today: the replaced copy does not count (the existing
        // archive test, unchanged, says the same).
        XCTAssertEqual(try read(withoutManifest, limits).entries.count, 1)
        // With one, every entry of the path table counts: 8 + 8 + 15 = 31. A ceiling of 23 is
        // exactly what the kept copy and the manifest need (8 + 15) — enough under today's rule,
        // one copy short under this one — so it tells the two rules apart.
        let withManifest = ClassicSkinWriter.zip(entries + [(name: "a/TUNEMENDER-HD.JSON", data: manifestBytes)])
        limits.totalBytes = 23
        XCTAssertThrowsError(try read(withManifest, limits)) { thrown in
            XCTAssertEqual(thrown as? ClassicArchiveError, .totalTooLarge)
        }
        // And with room for all three (8 + 8 + 15 = 31), the manifest settles the roots: nothing
        // is under "a/hd", so both MAIN.BMP stay Classic files and the later of the two is kept.
        limits.totalBytes = 31
        let archive = try read(withManifest, limits)
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try archive.data(for: "main.bmp"), Data(repeating: 2, count: 8))
        XCTAssertEqual(try archive.data(atPath: "a/main.bmp"), Data(repeating: 1, count: 8))
        XCTAssertEqual(archive.hdManifestPaths, ["a/TUNEMENDER-HD.JSON"])
    }

    func testHDPathsWithFoldersBeyondTheDepthLimitAndOtherNamesStayReachable() throws {
        // A4: the HD folder is read down to "hd/a/b/file"; a deeper folder is not an HD folder, but
        // its files are ordinary entries of the path table.
        let png = Data("png".utf8)
        let data = ClassicSkinWriter.zip([
            (name: "Slate/MAIN.BMP", data: sheet(.main)),
            (name: "Slate/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "Slate/hd/a/b/c/d/main.png", data: png),
            (name: "Slate/hd/notes.txt", data: png),
        ])
        let archive = try read(data)
        // Both HD files (the deep one and the .txt) are out of the flat table; the manifest at the
        // base is a Classic file.
        XCTAssertEqual(archive.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(archive.hdManifestPaths, ["Slate/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try archive.data(atPath: "slate/hd/notes.txt"), png)
        XCTAssertEqual(try archive.data(atPath: "Slate/hd/a/b/c/d/main.png"), png)
    }

    // MARK: ClassicFolder with an hd folder

    func testAFolderWithAManifestAndAnHDFolderIsReadAsA4Says() throws {
        let main = sheet(.main)
        let png2 = Data("png two".utf8)
        let png4 = Data("png four".utf8)
        let folder = try makeFolder("withhd")
        try write(main, to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(png2, to: folder, "hd/2x/main.png")
        try write(png4, to: folder, "hd/4x/main.png")

        let skin = try ClassicFolder(folder: folder)
        // The Classic files exactly as today (the manifest at the base is one of them); the HD
        // files after them, in path order, named by their relative path.
        XCTAssertEqual(skin.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(skin.files.map { $0.name },
                       ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/2x/main.png", "hd/4x/main.png"])
        XCTAssertEqual(skin.hdManifestPaths, ["TUNEMENDER-HD.JSON"])
        XCTAssertEqual(skin.folder(of: "MAIN.BMP"), "")
        XCTAssertNil(skin.folder(of: "nope.bmp"))
        XCTAssertEqual(try skin.data(for: "main.bmp"), main)
        // An HD file is reachable only through data(atPath:), whatever the case and the slashes.
        XCTAssertNil(try skin.data(for: "main.png"))
        XCTAssertEqual(try skin.data(atPath: "HD/4X/main.png"), png4)
        XCTAssertEqual(try skin.data(atPath: "hd\\2x\\main.png"), png2)
        XCTAssertNil(try skin.data(atPath: "hd/2x/missing.png"))
    }

    func testWithoutAManifestTheHDFolderIsNotReadAtAll() throws {
        let folder = try makeFolder("nohd")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(Data("junk".utf8), to: folder, "hd/4x/main.png")

        let skin = try ClassicFolder(folder: folder)
        // No manifest: the `hd` folder is left unread, as A4 says; the top level is flat, so the
        // file inside it is not a candidate either.
        XCTAssertEqual(skin.names, ["MAIN.BMP"])
        XCTAssertEqual(skin.hdManifestPaths, [])
        XCTAssertEqual(skin.files.map { $0.name }, ["MAIN.BMP"])
        XCTAssertNil(try skin.data(atPath: "hd/4x/main.png"))
    }

    func testALinkInsideHDIsSkipped() throws {
        let main = sheet(.main)
        let outside = try makeFolder("outside")
        let secret = Data("secret".utf8)
        try secret.write(to: outside.appendingPathComponent("main.png"))
        let folder = try makeFolder("hdlink")
        try write(main, to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("real".utf8), to: folder, "hd/4x/real.png")
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("hd/4x/link.png"),
                                                   withDestinationURL: outside.appendingPathComponent("main.png"))

        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.files.map { $0.name },
                       ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/real.png"])
        XCTAssertNil(try skin.data(atPath: "hd/4x/link.png"))
        XCTAssertNil(try skin.data(for: "main.png"))
    }

    func testAFifoIsNeverOpened() throws {
        // Only regular files are read (A4): opening a FIFO would wait for a writer forever, so one
        // at the base and one inside `hd` must be left out before anything is opened.
        let folder = try makeFolder("fifo")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("ok".utf8), to: folder, "hd/4x/ok.png")
        guard mkfifo(folder.appendingPathComponent("TEXT.BMP").path, 0o600) == 0,
              mkfifo(folder.appendingPathComponent("hd/4x/pipe.png").path, 0o600) == 0 else {
            throw XCTSkip("the volume refused a FIFO")
        }
        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.files.map { $0.name }, ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/ok.png"])
        XCTAssertNil(try skin.data(atPath: "hd/4x/pipe.png"))
    }

    func testANonASCIINameAndABackslashNameInsideHDAreSkipped() throws {
        let folder = try makeFolder("hdnames")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("ok".utf8), to: folder, "hd/4x/ok.png")
        // A non-ASCII name and a name holding a backslash: not paths this player accepts (A4). A
        // volume that refuses either name skips the test, as the case-duplication test does.
        do {
            try write(Data("no".utf8), to: folder, "hd/4x/caf\u{e9}.png")
            try write(Data("no".utf8), to: folder, "hd/4x/a\\b.png")
        } catch {
            throw XCTSkip("the volume refused one of the two names")
        }

        let skin = try ClassicFolder(folder: folder)
        // Only the acceptable name is an HD file; the two others are left out entirely.
        XCTAssertEqual(skin.files.map { $0.name },
                       ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/ok.png"])
        XCTAssertEqual(try skin.data(atPath: "hd/4x/ok.png"), Data("ok".utf8))
        XCTAssertNil(try skin.data(atPath: "hd/4x/caf\u{e9}.png"))
        XCTAssertNil(try skin.data(atPath: "hd/4x/a\\b.png"))
    }

    func testTheFolderAndListingCapsStopTheEnumeration() throws {
        // 64 folders allowed, the 65th stops it: `hd` itself counts as the first.
        let ok = try makeFolder("hdok")
        try write(sheet(.main), to: ok, "MAIN.BMP")
        try write(manifestBytes, to: ok, "TUNEMENDER-HD.JSON")
        for index in 0..<63 {
            _ = try makeSubFolder(ok, "hd/f\(index)")
        }
        // 63 + `hd` = 64 folders: exactly the cap, read fine.
        let within = try ClassicFolder(folder: ok)
        XCTAssertEqual(within.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        _ = try makeSubFolder(ok, "hd/f63")
        // The 65th folder stops the enumeration.
        expect(ok, .standard, .tooManyEntries)

        // 1 024 directory entries in all allowed, the 1 025th stops it: the entries of the opened
        // folders are counted, `hd`'s and `sub`'s alike. The standard entries limit (512) is far
        // below the 1 023 HD files here, so this part counts with a larger one.
        let many = try makeFolder("hdmany")
        try write(sheet(.main), to: many, "MAIN.BMP")
        try write(manifestBytes, to: many, "TUNEMENDER-HD.JSON")
        _ = try makeSubFolder(many, "hd/sub")
        // One file inside `sub`, so the two folders together list exactly the 1 024 allowed.
        _ = try write(Data("y".utf8), to: many, "hd/sub/one.png")
        for index in 0..<1022 {
            _ = try write(Data("x".utf8), to: many, "hd/f\(index).png")
        }
        var roomy = ClassicArchiveLimits()
        roomy.entries = 2000
        // `hd` lists 1 023 entries (1 022 files + `sub`), `hd/sub` lists 1: 1 024 in all.
        let exactly = try ClassicFolder(folder: many, limits: roomy)
        XCTAssertEqual(exactly.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(exactly.files.count, 2 + 1023)
        _ = try write(Data("x".utf8), to: many, "hd/g1022.png")
        expect(many, roomy, .tooManyEntries)
    }

    func testTheLimitsCountTheHDFilesToo() throws {
        // The main file is one byte: the sizes the directory gave let the base's files pass the
        // before-read checks, so the refusals below come from the HD file's own bounded read and
        // from the entries and total checks that the HD files join.
        let main = Data("m".utf8)
        let png = Data(repeating: 0x70, count: 21)
        let folder = try makeFolder("hdlimits")
        try write(main, to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(png, to: folder, "hd/4x/main.png")

        // The entries: two Classic (main + the manifest) + one HD = 3, so two is one too few —
        // the base's files alone would pass, and the HD file joins the count and fails it.
        var limits = ClassicArchiveLimits()
        limits.entries = 2
        expect(folder, limits, .tooManyEntries)

        // The total: 1 + 15 + 21 = 37, so 36 is one byte too few — the HD file's bytes join the
        // running total.
        limits = ClassicArchiveLimits()
        limits.totalBytes = main.count + manifestBytes.count + png.count - 1
        expect(folder, limits, .totalTooLarge)

        // One entry, one byte too few: the HD file is read with the bounded read and refused by
        // it (the base's files are 1 and 15 bytes, both within the bound).
        limits = ClassicArchiveLimits()
        limits.entryBytes = png.count - 1
        expect(folder, limits, .entryTooLarge("hd/4x/main.png"))

        // The same bound on the base's manifest: 14 bytes, and the manifest's 15 are one too many.
        limits = ClassicArchiveLimits()
        limits.entryBytes = manifestBytes.count - 1
        expect(folder, limits, .entryTooLarge("TUNEMENDER-HD.JSON"))

        // Exactly enough: read, and the manifest is one of the Classic files.
        limits = ClassicArchiveLimits()
        limits.entryBytes = png.count
        let skin = try ClassicFolder(folder: folder, limits: limits)
        XCTAssertEqual(skin.files.map { $0.name },
                       ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/main.png"])
    }

    func testAPackOfAnHDFolderGivesTheArchiveTheSameNamesAndManifests() throws {
        let main = sheet(.main)
        let png2 = Data("png two".utf8)
        let png4 = Data("png four".utf8)
        let folder = try makeFolder("roundtrip")
        try write(main, to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(png2, to: folder, "hd/2x/main.png")
        try write(png4, to: folder, "hd/4x/main.png")

        let unpacked = try ClassicFolder(folder: folder)
        // What the store packs: the Classic files, then the HD files by their relative path.
        let archive = try read(ClassicSkinWriter.zip(unpacked.files))
        XCTAssertEqual(archive.names, unpacked.names)
        XCTAssertEqual(archive.hdManifestPaths, unpacked.hdManifestPaths)
        XCTAssertEqual(archive.hdManifestPaths, ["TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try archive.data(atPath: "hd/4x/main.png"), png4)
        XCTAssertEqual(try archive.data(atPath: "hd/2x/main.png"), png2)
        // The round trip gives the archive the same answer: a manifest inside `hd/`, and two
        // manifests differing in case (below), count the same on both sides.
    }

    /// Whether the volume under the test root holds two names differing only in case side by side.
    private func volumeIsCaseSensitive() throws -> Bool {
        let probe = try makeFolder("caseprobe")
        try Data("a".utf8).write(to: probe.appendingPathComponent("probe"))
        try Data("b".utf8).write(to: probe.appendingPathComponent("PROBE"))
        return try FileManager.default.contentsOfDirectory(atPath: probe.path).count == 2
    }

    func testCaseOnlyDuplicateManifestsAreOneFileInTheFolderAsInItsPack() throws {
        // On a case-sensitive volume two manifests differing only in case sit side by side; the
        // folder keeps one, as today (the later in name order: "tunemender-hd.json"), and must
        // answer for it exactly as the archive it packs into does: one manifest, at the name it is
        // packed under, readable by path — never ambiguous on one side only.
        try XCTSkipUnless(try volumeIsCaseSensitive(), "the volume is case-insensitive")
        let folder = try makeFolder("casedup")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(Data("upper".utf8), to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("lower".utf8), to: folder, "tunemender-hd.json")
        try write(Data("png".utf8), to: folder, "hd/4x/main.png")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path)
                        .filter { $0.lowercased() == "tunemender-hd.json" }.count, 2)

        let unpacked = try ClassicFolder(folder: folder)
        XCTAssertEqual(unpacked.hdManifestPaths, ["TUNEMENDER-HD.JSON"])
        XCTAssertEqual(unpacked.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try unpacked.data(atPath: "TUNEMENDER-HD.JSON"), Data("lower".utf8))

        let archive = try read(ClassicSkinWriter.zip(unpacked.files))
        XCTAssertEqual(archive.hdManifestPaths, unpacked.hdManifestPaths)
        XCTAssertEqual(try archive.data(atPath: "TUNEMENDER-HD.JSON"), Data("lower".utf8))
        XCTAssertEqual(try archive.data(atPath: "hd/4x/main.png"), Data("png".utf8))
    }

    func testAManifestInsideHDCountsOnBothSides() throws {
        // A manifest inside `hd/` counts as well: the folder's count is the base's plus that one,
        // and the pack gives the archive the same paths and names.
        let inside = try makeFolder("manifestinsidehd")
        try write(sheet(.main), to: inside, "MAIN.BMP")
        try write(manifestBytes, to: inside, "TUNEMENDER-HD.JSON")
        try write(manifestBytes, to: inside, "hd/TUNEMENDER-HD.JSON")
        let insideUnpacked = try ClassicFolder(folder: inside)
        XCTAssertEqual(insideUnpacked.hdManifestPaths,
                       ["TUNEMENDER-HD.JSON", "hd/TUNEMENDER-HD.JSON"])
        // The HD file that is a manifest is out of the flat table like any other; the manifest at
        // the base is a Classic file.
        XCTAssertEqual(insideUnpacked.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        let insideArchive = try read(ClassicSkinWriter.zip(insideUnpacked.files))
        XCTAssertEqual(insideArchive.hdManifestPaths, insideUnpacked.hdManifestPaths)
        XCTAssertEqual(insideArchive.names, insideUnpacked.names)
    }

    func testTwoHDFoldersDifferingInCaseAreBothRead() throws {
        // "HD" and "hd" side by side on a case-sensitive volume: both are the HD folder, as two
        // such folders of an archive are; the same relative path in both is ambiguous on both
        // sides of the pack.
        try XCTSkipUnless(try volumeIsCaseSensitive(), "the volume is case-insensitive")
        let folder = try makeFolder("twohd")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("two".utf8), to: folder, "HD/2x/main.png")
        try write(Data("four".utf8), to: folder, "hd/4x/main.png")
        try write(Data("a".utf8), to: folder, "HD/8x/main.png")
        try write(Data("b".utf8), to: folder, "hd/8x/main.png")
        let unpacked = try ClassicFolder(folder: folder)
        XCTAssertEqual(try unpacked.data(atPath: "hd/2x/main.png"), Data("two".utf8))
        XCTAssertEqual(try unpacked.data(atPath: "hd/4x/main.png"), Data("four".utf8))
        XCTAssertThrowsError(try unpacked.data(atPath: "hd/8x/main.png"))
        let archive = try read(ClassicSkinWriter.zip(unpacked.files))
        XCTAssertEqual(try archive.data(atPath: "hd/2x/main.png"), Data("two".utf8))
        XCTAssertEqual(try archive.data(atPath: "hd/4x/main.png"), Data("four".utf8))
        XCTAssertThrowsError(try archive.data(atPath: "hd/8x/main.png"))
    }

    func testHiddenEntriesCountInTheCapAndTheArchivesSkippedNamesAreLeftOut() throws {
        // Hidden entries are met by the enumeration, so they count towards the 1 024 entries,
        // and are left out; Thumbs.db and desktop.ini are left out as the archive skips them.
        let folder = try makeFolder("hidden")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("png".utf8), to: folder, "hd/4x/main.png")
        try write(Data("t".utf8), to: folder, "hd/Thumbs.db")
        try write(Data("d".utf8), to: folder, "hd/4x/desktop.ini")
        try write(Data("h".utf8), to: folder, "hd/.hidden.png")
        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.files.map { $0.name }, ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/main.png"])
        XCTAssertNil(try skin.data(atPath: "hd/Thumbs.db"))
        // 1 021 more hidden files: hd now lists 4x, Thumbs.db, .hidden.png and those 1 021 (1 024),
        // and 4x lists main.png and desktop.ini: 1 026 in all, over the 1 024 allowed.
        for index in 0 ..< 1021 {
            try write(Data("h".utf8), to: folder, "hd/.h\(index)")
        }
        var roomy = ClassicArchiveLimits()
        roomy.entries = 4000
        expect(folder, roomy, .tooManyEntries)
    }

    /// Sets the system's hidden flag on a file or folder, its name unchanged (as `chflags hidden`).
    private func hide(_ url: URL) throws {
        var values = URLResourceValues()
        values.isHidden = true
        var target = url
        try target.setResourceValues(values)
    }

    func testEntriesHiddenByTheirFlagAreLeftOutAndCounted() throws {
        // Hidden by the system's flag, with an ordinary name: a file and a folder under `hd`, and a
        // file of the base. Left out like a name starting with "."; still counted in the cap.
        let folder = try makeFolder("flagged")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("png".utf8), to: folder, "hd/4x/main.png")
        try hide(try write(Data("hidden".utf8), to: folder, "hd/4x/eqmain.png"))
        try write(Data("inside".utf8), to: folder, "hd/2x/main.png")
        try hide(folder.appendingPathComponent("hd/2x", isDirectory: true))
        try hide(try write(Data("base".utf8), to: folder, "TEXT.BMP"))
        let skin = try ClassicFolder(folder: folder)
        XCTAssertEqual(skin.files.map { $0.name }, ["MAIN.BMP", "TUNEMENDER-HD.JSON", "hd/4x/main.png"])
        XCTAssertNil(try skin.data(atPath: "hd/4x/eqmain.png"))
        XCTAssertNil(try skin.data(atPath: "hd/2x/main.png"))
        XCTAssertNil(try skin.data(for: "TEXT.BMP"))
        // hd lists 4x and 2x, 4x lists main.png and eqmain.png (the hidden folder 2x is not
        // opened): 4 entries. 1 021 more flagged files in hd make 1 025, over the 1 024 allowed.
        for index in 0 ..< 1021 {
            try hide(try write(Data("h".utf8), to: folder, "hd/h\(index).png"))
        }
        var roomy = ClassicArchiveLimits()
        roomy.entries = 4000
        expect(folder, roomy, .tooManyEntries)
    }

    func testAChosenFolderThatIsALinkIsRefused() throws {
        // The store refuses a link before it reads; the folder reader refuses one too, so a folder
        // swapped for a link in between is never followed.
        let real = try makeFolder("real")
        try write(sheet(.main), to: real, "MAIN.BMP")
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        expect(link, .standard, .link("link"))
        // The real folder reads.
        XCTAssertEqual(try ClassicFolder(folder: real).names, ["MAIN.BMP"])
    }

    func testAWrappingFolderThatIsALinkIsNeverTheBase() throws {
        // The only visible entry of the chosen folder is a link to a folder holding a skin: never
        // followed, so the chosen folder holds nothing to read.
        let real = try makeFolder("elsewhere")
        try write(sheet(.main), to: real, "MAIN.BMP")
        let chosen = try makeFolder("chosen")
        try FileManager.default.createSymbolicLink(at: chosen.appendingPathComponent("Skin"),
                                                   withDestinationURL: real)
        expect(chosen, .standard, .notAnArchive)
    }

    func testAPathOfThousandsOfHDFoldersUnderNoRootIsReadInOnePass() throws {
        // A manifest in "Skin/" and, under another folder, one entry whose path holds about twenty
        // thousand "hd" folders (a ZIP name can be 65 535 bytes long). No prefix is a root: every
        // component is looked at once, without rebuilding the prefixes before it.
        let long = "Other/" + String(repeating: "hd/", count: 21_000) + "x.png"
        let roots = ClassicSkinPath.HDRoots(manifests: ["Skin/TUNEMENDER-HD.JSON"])
        let start = Date()
        XCTAssertFalse(roots.contains(key: ClassicSkinPath.key(long)))
        XCTAssertTrue(roots.contains(key: "skin/" + String(repeating: "hd/", count: 21_000) + "x.png"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "linear in the length of the path")
        // And in an archive: the long entry is a Classic file (flattened), the skin loads.
        let data = ClassicSkinWriter.zip([
            (name: "Skin/MAIN.BMP", data: sheet(.main)),
            (name: "Skin/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: long, data: Data("x".utf8)),
        ])
        let archive = try read(data)
        XCTAssertEqual(archive.hdManifestPaths, ["Skin/TUNEMENDER-HD.JSON"])
        XCTAssertTrue(archive.names.contains("X.PNG"))
    }

    func testAManifestUnderTensOfThousandsOfFoldersIsReadInOnePass() throws {
        // The manifest's own path holds 21 000 folders: its root is kept as one string, read with
        // no recursion, and every key is read once against it.
        let deep = String(repeating: "d/", count: 21_000)
        let start = Date()
        let roots = ClassicSkinPath.HDRoots(manifests: [deep + "TUNEMENDER-HD.JSON"])
        XCTAssertTrue(roots.contains(key: deep + "hd/4x/main.png"))
        XCTAssertFalse(roots.contains(key: deep + "x/hd/main.png"))
        XCTAssertFalse(roots.contains(key: String(repeating: "d/", count: 20_999) + "hd/main.png"))
        // Four hundred manifests, each under two thousand folders of its own (no prefix shared):
        // nothing is kept per folder.
        let many = (0 ..< 400).map { String(repeating: "f\($0)/", count: 2_000) + "TUNEMENDER-HD.JSON" }
        let wide = ClassicSkinPath.HDRoots(manifests: many)
        XCTAssertTrue(wide.contains(key: String(repeating: "f399/", count: 2_000) + "hd/a.png"))
        XCTAssertFalse(wide.contains(key: String(repeating: "f399/", count: 1_999) + "hd/a.png"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "linear in the bytes of the paths")
        // And in an archive: the manifest under the 21 000 folders, its HD file left out of the
        // names, MAIN.BMP at the top still the skin's.
        let data = ClassicSkinWriter.zip([
            (name: "MAIN.BMP", data: sheet(.main)),
            (name: deep + "TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: deep + "hd/4x/main.png", data: Data("png".utf8)),
        ])
        let archive = try read(data)
        XCTAssertEqual(archive.hdManifestPaths, [deep + "TUNEMENDER-HD.JSON"])
        XCTAssertFalse(archive.names.contains("MAIN.PNG"))
        XCTAssertTrue(archive.names.contains("MAIN.BMP"))
    }

    /// The same archive with the UTF-8 flag (bit 11) set on every entry, local and central.
    private func utf8Flagged(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        func le16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func le32(_ at: Int) -> Int { le16(at) | le16(at + 2) << 16 }
        var at = 0
        while le32(at) == 0x0403_4B50 {
            bytes[at + 7] |= 0x08
            at += 30 + le16(at + 26) + le16(at + 28) + le32(at + 18)
        }
        while le32(at) == 0x0201_4B50 {
            bytes[at + 9] |= 0x08
            at += 46 + le16(at + 28) + le16(at + 30) + le16(at + 32)
        }
        return Data(bytes)
    }

    func testCanonicallyEquivalentFoldersAreOneFolder() throws {
        // "café" written with "é" as one character, and with "e" and its accent: Swift compares
        // them as equal, and so must the HD rule. The HD file of the second spelling is an HD file
        // of the first's root: it never replaces the skin's MAIN.BMP, and its path finds it.
        let composed = "caf\u{00E9}"
        let decomposed = "cafe\u{0301}"
        let hd = Data("hd".utf8)
        let files: [(name: String, data: Data)] = [
            (name: composed + "/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: composed + "/MAIN.BMP", data: sheet(.main)),
            (name: decomposed + "/hd/MAIN.BMP", data: hd),
        ]
        let archive = try read(utf8Flagged(ClassicSkinWriter.zip(files)))
        XCTAssertEqual(archive.hdManifestPaths, [composed + "/TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try archive.data(for: "MAIN.BMP"), sheet(.main))
        XCTAssertEqual(try archive.data(atPath: composed + "/hd/main.bmp"), hd)
        XCTAssertEqual(try archive.data(atPath: decomposed + "/HD/MAIN.BMP"), hd)
        let roots = ClassicSkinPath.HDRoots(manifests: [decomposed + "/TUNEMENDER-HD.JSON"])
        XCTAssertTrue(roots.contains(key: ClassicSkinPath.key(composed + "/hd/x.png")))

        let memory = ClassicMemorySource(files: Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.data) }))
        XCTAssertEqual(try memory.data(for: "MAIN.BMP"), sheet(.main))
        XCTAssertEqual(try memory.data(atPath: composed + "/hd/main.bmp"), hd)
    }

    func testABaseFileNamedMacOSXStaysAClassicFile() throws {
        // `__MACOSX` is left out only when looking for a wrapping folder: a regular file of that
        // name is listed as it always was.
        let folder = try makeFolder("macosx-file")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(Data("x".utf8), to: folder, "__MACOSX")
        let unpacked = try ClassicFolder(folder: folder)
        XCTAssertTrue(unpacked.names.contains("__MACOSX"), "\(unpacked.names)")
        // A __MACOSX folder beside one folder still leaves that folder as the wrapping one.
        let wrapped = try makeFolder("macosx-folder")
        try write(sheet(.main), to: wrapped, "Skin/MAIN.BMP")
        try write(Data("x".utf8), to: wrapped, "__MACOSX/._MAIN.BMP")
        XCTAssertTrue(try ClassicFolder(folder: wrapped).names.contains("MAIN.BMP"))
    }

    func testTheRootTreeAnswersAsTheRuleSays() {
        let roots = ClassicSkinPath.HDRoots(manifests: ["TUNEMENDER-HD.JSON", "A\\B/tunemender-hd.json"])
        // Under a root's "hd" folder, in any case of the root (keys are lower-cased).
        XCTAssertTrue(roots.contains(key: "hd/4x/main.png"))
        XCTAssertTrue(roots.contains(key: "a/b/hd/main.png"))
        XCTAssertTrue(roots.contains(key: "hd/hd/main.png"))
        // A file named "hd", a folder "hd" under a folder that is not a root, "hd" as a prefix.
        XCTAssertFalse(roots.contains(key: "hd"))
        XCTAssertFalse(roots.contains(key: "a/hd/main.png"))
        XCTAssertFalse(roots.contains(key: "x/hd/main.png"))
        XCTAssertFalse(roots.contains(key: "hdx/main.png"))
        XCTAssertFalse(roots.contains(key: "a/b/main.png"))
        // No manifest: nothing is HD.
        XCTAssertFalse(ClassicSkinPath.HDRoots(manifests: []).contains(key: "hd/main.png"))
    }

    func testABaseFileNamedWithABackslashIsTheManifestItIsPackedAs() throws {
        // A file of the base whose name holds a backslash normalises to its last part, as today,
        // and is packed under that name: named "other\TUNEMENDER-HD.JSON" on disk it is the base's
        // manifest, at the path it is packed under, on both sides of the pack.
        let folder = try makeFolder("backslash")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        do {
            try manifestBytes.write(to: folder.appendingPathComponent("other\\TUNEMENDER-HD.JSON"))
        } catch {
            throw XCTSkip("the volume refused the name")
        }
        try write(Data("png".utf8), to: folder, "hd/4x/main.png")
        let unpacked = try ClassicFolder(folder: folder)
        XCTAssertEqual(unpacked.hdManifestPaths, ["TUNEMENDER-HD.JSON"])
        XCTAssertEqual(unpacked.folder(of: "TUNEMENDER-HD.JSON"), "")
        XCTAssertEqual(try unpacked.data(atPath: "TUNEMENDER-HD.JSON"), manifestBytes)
        let archive = try read(ClassicSkinWriter.zip(unpacked.files))
        XCTAssertEqual(archive.hdManifestPaths, unpacked.hdManifestPaths)
        XCTAssertEqual(archive.names, unpacked.names)
        XCTAssertEqual(try archive.data(atPath: "hd/4x/main.png"), Data("png".utf8))
    }

    func testTheMemorySourceAppliesTheArchivesNameRulesAndKeepsPathsAsWritten() throws {
        let main = sheet(.main)
        let png4 = Data("png four".utf8)
        let files: [(name: String, data: Data)] = [
            (name: "Slate\\TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "Slate\\MAIN.BMP", data: main),
            (name: "Slate\\hd\\4x\\main.png", data: png4),
            // The archive leaves these out: macOS metadata (a manifest in it is no manifest), the
            // other ignored names, and archives nested in the skin.
            (name: "__MACOSX/Slate/TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "Slate/Thumbs.db", data: Data("thumbs".utf8)),
            (name: "Slate/old.wsz", data: Data("nested".utf8)),
        ]
        let archive = try read(ClassicSkinWriter.zip(files))
        let memory = ClassicMemorySource(files: Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.data) }))
        for source in [archive as ClassicSkinSource, memory] {
            // One manifest, as written (backslashes kept); its root takes the HD file.
            XCTAssertEqual(source.hdManifestPaths, ["Slate\\TUNEMENDER-HD.JSON"], "\(type(of: source))")
            XCTAssertEqual(source.names.sorted(), ["MAIN.BMP", "TUNEMENDER-HD.JSON"], "\(type(of: source))")
            XCTAssertEqual(source.folder(of: "MAIN.BMP"), "Slate", "\(type(of: source))")
            XCTAssertEqual(try source.data(atPath: "slate/HD/4x/main.png"), png4, "\(type(of: source))")
            // The left-out files are not in the path table either.
            XCTAssertNil(try source.data(atPath: "__MACOSX/Slate/TUNEMENDER-HD.JSON"), "\(type(of: source))")
            XCTAssertNil(try source.data(atPath: "Slate/Thumbs.db"), "\(type(of: source))")
            XCTAssertNil(try source.data(atPath: "Slate/old.wsz"), "\(type(of: source))")
        }
    }

    func testAnEntryLimitOfIntMaxDoesNotOverflow() throws {
        let folder = try makeFolder("intmax")
        try write(sheet(.main), to: folder, "MAIN.BMP")
        try write(manifestBytes, to: folder, "TUNEMENDER-HD.JSON")
        try write(Data("png".utf8), to: folder, "hd/4x/main.png")
        var limits = ClassicArchiveLimits()
        limits.entryBytes = Int.max
        limits.totalBytes = Int.max
        let skin = try ClassicFolder(folder: folder, limits: limits)
        XCTAssertEqual(try skin.data(atPath: "hd/4x/main.png"), Data("png".utf8))
    }

    func testAFolderWithoutAManifestPacksIntoTheSameBytesAsBefore() throws {
        let folder = try makeFolder("byteidentity")
        let main = sheet(.main)
        let buttons = sheet(.cbuttons)
        try write(main, to: folder, "MAIN.BMP")
        try write(buttons, to: folder, "CBUTTONS.BMP")
        // A nested archive and a hidden file: skipped as today, and never packed.
        try Data("not a zip at all".utf8).write(to: folder.appendingPathComponent("old.WSZ"))
        try Data("junk".utf8).write(to: folder.appendingPathComponent(".DS_Store"))

        let unpacked = try ClassicFolder(folder: folder)
        XCTAssertEqual(unpacked.files.map { $0.name }, ["CBUTTONS.BMP", "MAIN.BMP"])
        // The bytes a folder without a manifest packs into: the same entries in name order, zipped
        // as today — no HD names, no manifest, nothing added.
        let expected = ClassicSkinWriter.zip([
            (name: "CBUTTONS.BMP", data: buttons),
            (name: "MAIN.BMP", data: main),
        ])
        XCTAssertEqual(ClassicSkinWriter.zip(unpacked.files), expected)
        // And the archive reads the pack back as the flat skin it always was.
        let archive = try read(ClassicSkinWriter.zip(unpacked.files))
        XCTAssertEqual(archive.names, ["CBUTTONS.BMP", "MAIN.BMP"])
        XCTAssertEqual(archive.hdManifestPaths, [])
    }

    func testAnHDPathRoundTripsThroughTheZipWriter() throws {
        // A4's last check: the writer writes names as given, so "hd/4x/main.png" reaches
        // `ClassicArchive` unchanged — in `names` without a manifest, out of it with one.
        let png = Data("png bytes".utf8)
        let withoutManifest = ClassicSkinWriter.zip([
            (name: "MAIN.BMP", data: sheet(.main)),
            (name: "hd/4x/main.png", data: png),
        ])
        let plain = try read(withoutManifest)
        XCTAssertEqual(plain.entries.map(\.originalName), ["MAIN.BMP", "hd/4x/main.png"])
        XCTAssertEqual(plain.names, ["MAIN.BMP", "MAIN.PNG"])
        XCTAssertEqual(try plain.data(for: "MAIN.PNG"), png)

        let withManifest = ClassicSkinWriter.zip([
            (name: "MAIN.BMP", data: sheet(.main)),
            (name: "TUNEMENDER-HD.JSON", data: manifestBytes),
            (name: "hd/4x/main.png", data: png),
        ])
        let hd = try read(withManifest)
        // The manifest at the base is a Classic file; the one HD file is out of `names`.
        XCTAssertEqual(hd.names, ["MAIN.BMP", "TUNEMENDER-HD.JSON"])
        XCTAssertEqual(try hd.data(atPath: "hd/4x/main.png"), png)
    }
}