import Foundation
import XCTest
@testable import TuneMenderCore

// Stage 2b of tasks/084: the manifest reader (A3), the HD step of `ClassicSkin.parse` (A5) and
// the candidates `withStandIns()` keeps. Every expected line below is computed from the rules of
// A3/A5 and the inputs written in the test; the wordings are the ones the source writes, with
// their \u{...} escapes (curly quotes, the multiplication sign, the ellipsis).
final class ClassicHDTests: XCTestCase {

    private var root = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClassicHDTests-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        // TUNEMENDER_TEST_DIR, when set, names the folder the tests work in — the convention of
        // ClassicHDSourceTests. Only the folder-source test writes files into it.
        let parent = ProcessInfo.processInfo.environment["TUNEMENDER_TEST_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        root = parent.appendingPathComponent("ClassicHDTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: The fixtures

    /// The bytes of one sheet at its standard size.
    private func sheet(_ sheet: ClassicSheet) -> Data {
        ClassicSkinWriter.bmp(ClassicStandIn.sheet(sheet))
    }

    /// A complete skin in memory: every sheet a stand-in BMP, `extra` added (paths as given),
    /// `replacing` over the sheet it names and `omitting` leaving the skin without.
    private func skinFiles(_ extra: [String: Data] = [:], replacing: [String: Data] = [:],
                           omitting: Set<ClassicSheet> = []) -> [String: Data] {
        var files = [String: Data]()
        for s in ClassicSheet.allCases where !omitting.contains(s) {
            files[s.fileName] = sheet(s)
        }
        for (key, value) in replacing { files[key] = value }
        for (key, value) in extra { files[key] = value }
        return files
    }

    /// A full skin parsed from memory, with the files `extra` and the replacements.
    private func parse(_ extra: [String: Data] = [:], replacing: [String: Data] = [:],
                       omitting: Set<ClassicSheet> = []) throws -> ClassicSkin {
        try ClassicSkin.parse(ClassicMemorySource(files: skinFiles(extra, replacing: replacing,
                                                                   omitting: omitting)))
    }

    /// The one line whose resource is `resource`, or nil.
    private func line(_ skin: ClassicSkin, _ resource: String) -> ClassicSkinReport.Line? {
        skin.report.lines.first { $0.resource == resource }
    }

    /// The lines whose resource is `resource`, in report order.
    private func lines(_ skin: ClassicSkin, _ resource: String) -> [ClassicSkinReport.Line] {
        skin.report.lines.filter { $0.resource == resource }
    }

    /// A manifest's bytes.
    private func manifest(_ text: String) -> Data { Data(text.utf8) }

    /// Reads a manifest directly (A3's rules, without the skin around them).
    private func readManifest(_ text: String) -> ClassicHDManifest.Read {
        ClassicHDManifest.read(manifest(text))
    }

    /// The one line a manifest is set aside with, checked; the variants and the notes must be
    /// empty with it.
    private func expectSetAside(_ read: ClassicHDManifest.Read, _ status: ClassicResourceStatus,
                                _ detail: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let setAside = read.setAside else {
            XCTFail("expected a set-aside line, got none", file: file, line: line)
            return
        }
        XCTAssertEqual(setAside.resource, ClassicSkinPath.manifestName, file: file, line: line)
        XCTAssertEqual(setAside.status, status, file: file, line: line)
        XCTAssertEqual(setAside.detail, detail, file: file, line: line)
        XCTAssertTrue(read.variants.isEmpty, "a set-aside manifest keeps no variant", file: file, line: line)
        XCTAssertTrue(read.notes.isEmpty, "a set-aside manifest gives no note", file: file, line: line)
    }

    /// A whole, valid version 2 entry for `main.bmp`, for the tests about other fields: with it
    /// the assets block itself gives no line (an empty `"assets": {}` gives "no picture in it").
    private let validMainEntry = #"{"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/main.png"}}}"#

    /// A whole, valid version 1 entry for `main.bmp`.
    private let validMainEntryV1 = #"{"path": "hd/4x/main.png", "logical_size": [20, 10]}"#

    /// The notes of a v1 (or v2) manifest whose `main.bmp` entry holds `entryJSON`.
    private func entryNotes(_ entryJSON: String, version: Int = 1) -> [ClassicSkinReport.Line] {
        let text = version == 1
            ? "{\"version\": 1, \"resource_scale\": 4, \"assets\": {\"main.bmp\": \(entryJSON)}}"
            : "{\"version\": 2, \"assets\": {\"main.bmp\": \(entryJSON)}}"
        return readManifest(text).notes
    }

    /// A JSON string for `jsonString`, every control character escaped the way the JSON grammar
    /// wants.
    private func jsonString(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }

    /// A v1 manifest with one entry whose `path` is `path`, and what reading kept.
    private func pathOutcome(_ path: String) -> (variants: [ClassicHDManifest.Variant],
                                                  notes: [ClassicSkinReport.Line]) {
        let text = "{\"version\": 1, \"resource_scale\": 4, \"assets\": "
            + "{\"main.bmp\": {\"path\": \(jsonString(path)), \"logical_size\": [20, 10]}}}"
        let read = readManifest(text)
        return (read.variants, read.notes)
    }

    // MARK: A3 — the whole manifest

    func testThePrototypeFormVersionOne() throws {
        // The prototype's exact form: version 1, resource_scale 4, every asset a `path` and a
        // `logical_size`; the 14 sheets of the prototype (it has no NUMS_EX) and MB.BMP, which
        // names no sheet. The logical sizes are the prototype's BMP sizes (PLAYPAUS 42 × 9, the
        // rest the standard sizes of the fixture).
        let sizes: [(String, Int, Int)] = [
            ("balance.bmp", 68, 433), ("cbuttons.bmp", 136, 36), ("main.bmp", 275, 116),
            ("monoster.bmp", 58, 24), ("numbers.bmp", 99, 13), ("playpaus.bmp", 42, 9),
            ("pledit.bmp", 280, 186), ("eq_ex.bmp", 275, 56), ("eqmain.bmp", 275, 315),
            ("posbar.bmp", 307, 10), ("shufrep.bmp", 92, 85), ("titlebar.bmp", 344, 87),
            ("volume.bmp", 68, 433), ("text.bmp", 155, 74), ("mb.bmp", 30, 14),
        ]
        var assets = [String]()
        for (key, width, height) in sizes {
            assets.append("\(jsonString(key)): {\"path\": \"hd/4x/\(String(key.dropLast(4))).png\", "
                + "\"logical_size\": [\(width), \(height)]}")
        }
        let text = "{\"version\": 1, \"resource_scale\": 4, \"assets\": {" + assets.joined(separator: ", ") + "}}"
        let read = readManifest(text)

        XCTAssertNil(read.setAside)
        XCTAssertEqual(read.version, 1)
        // The 14 sheet variants, in document order; MB.BMP names no sheet.
        XCTAssertEqual(read.variants.count, 14)
        for (index, variant) in read.variants.enumerated() {
            let (key, width, height) = sizes[index]
            let sheet = ClassicSheet.allCases.first { $0.fileName.lowercasedASCII() == key.lowercasedASCII() }
            XCTAssertEqual(variant.key, key)
            XCTAssertEqual(variant.sheet, sheet)
            XCTAssertEqual(variant.density, 4)
            XCTAssertEqual(variant.path, "hd/4x/\(String(key.dropLast(4))).png")
            XCTAssertEqual(variant.quality, .unknown, "version 1 has no quality field")
            XCTAssertEqual(variant.logicalWidth, width)
            XCTAssertEqual(variant.logicalHeight, height)
        }
        // One note, at MB.BMP's place in the document: last, after every sheet entry. A version 1
        // entry is its one variant, so the line names its valid path (A3).
        XCTAssertEqual(read.notes, [ClassicSkinReport.Line(resource: "hd/4x/mb.png", status: .ignored,
                                                           detail: "not used by this version")])
    }

    func testVersionTwoKeepsEveryDensityAndQuality() throws {
        let text = #"""
        {"version": 2, "assets": {
          "main.bmp": {"logical_size": [20, 10], "variants": {
            "2": {"path": "hd/2x/main.png", "quality": "redrawn"},
            "4": {"path": "hd/4x/main.png"},
            "8": {"path": "hd/8x/main.png", "quality": "mixed"}}},
          "volume.bmp": {"logical_size": [68, 433], "variants": {
            "4": {"path": "hd/4x/volume.png", "quality": "upscaled"},
            "2": {"path": "hd/2x/volume.png", "quality": "unknown"}}}}}
        """#
        let read = readManifest(text)

        XCTAssertNil(read.setAside)
        XCTAssertEqual(read.version, 2)
        XCTAssertTrue(read.notes.isEmpty)
        // The variants in document order, whatever the densities' order in the file.
        XCTAssertEqual(read.variants.count, 5)
        XCTAssertEqual(read.variants.map(\.density), [2, 4, 8, 4, 2])
        XCTAssertEqual(read.variants.map(\.quality), [.redrawn, .unknown, .mixed, .upscaled, .unknown])
        XCTAssertEqual(read.variants.map(\.path),
                       ["hd/2x/main.png", "hd/4x/main.png", "hd/8x/main.png",
                        "hd/4x/volume.png", "hd/2x/volume.png"])
        XCTAssertEqual(read.variants.first?.logicalWidth, 20)
        XCTAssertEqual(read.variants.first?.logicalHeight, 10)
        XCTAssertEqual(read.variants.last?.sheet, .volume)
    }

    func testTheWholeManifestIsSetAside() throws {
        // Over 256 KiB: the size is checked before the parse, so any bytes answer.
        expectSetAside(ClassicHDManifest.read(Data(repeating: 0x20, count: 256 * 1024 + 1)),
                       .invalid, "too large")
        // Not JSON at all.
        expectSetAside(readManifest("not JSON at all"), .invalid, "not a valid description")
        // Too deep: a valid manifest whose unknown field nests 31 arrays reaches 32 containers
        // (the root counted) and is read, with one remark; 32 arrays reach 33 and set it aside.
        func nested(_ arrays: Int) -> String {
            "{\"version\": 2, \"assets\": {}, \"deep\": " + String(repeating: "[", count: arrays)
                + String(repeating: "]", count: arrays) + "}"
        }
        let deepest = readManifest(nested(31))
        XCTAssertNil(deepest.setAside)
        XCTAssertEqual(deepest.notes.map(\.detail), ["no picture in it", "unknown field \u{201C}deep\u{201D}"])
        expectSetAside(readManifest(nested(32)), .invalid, "not a valid description")
        // A duplicate key, at the root.
        expectSetAside(readManifest("{\"version\": 1, \"version\": 2, \"assets\": {}}"),
                       .invalid, "not a valid description")
        // The root is not an object: an array, then a scalar.
        expectSetAside(readManifest("[1, 2]"), .invalid, "not a valid description")
        expectSetAside(readManifest("42"), .invalid, "not a valid description")
    }

    func testTheVersionRules() throws {
        expectSetAside(readManifest("{\"assets\": {}}"),
                       .invalid, "\u{201C}version\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": \"one\", \"assets\": {}}"),
                       .invalid, "\u{201C}version\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": null, \"assets\": {}}"),
                       .invalid, "\u{201C}version\u{201D} is missing or not valid")
        // A fraction is not an integer here.
        expectSetAside(readManifest("{\"version\": 2.0, \"assets\": {}}"),
                       .invalid, "\u{201C}version\u{201D} is missing or not valid")
        // Another integer than 1 or 2: ignored, not unreadable.
        expectSetAside(readManifest("{\"version\": 3, \"assets\": {}}"),
                       .ignored, "a version this player does not read: 3")
        expectSetAside(readManifest("{\"version\": 0, \"assets\": {}}"),
                       .ignored, "a version this player does not read: 0")
    }

    func testTheResourceScaleAndAssetsRules() throws {
        // Version 1: `resource_scale` missing, another integer, another type or null sets the
        // whole manifest aside.
        expectSetAside(readManifest("{\"version\": 1, \"assets\": {}}"),
                       .invalid, "\u{201C}resource_scale\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 1, \"resource_scale\": 3, \"assets\": {}}"),
                       .invalid, "\u{201C}resource_scale\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 1, \"resource_scale\": \"4\", \"assets\": {}}"),
                       .invalid, "\u{201C}resource_scale\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 1, \"resource_scale\": null, \"assets\": {}}"),
                       .invalid, "\u{201C}resource_scale\u{201D} is missing or not valid")
        // Version 2 has no `resource_scale` rule: 2, 4 and 8 come from the variant keys.
        let v2 = readManifest("{\"version\": 2, \"assets\": {}}")
        XCTAssertNil(v2.setAside)
        // `assets` missing, null or not an object: both versions.
        expectSetAside(readManifest("{\"version\": 2}"),
                       .invalid, "\u{201C}assets\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 2, \"assets\": null}"),
                       .invalid, "\u{201C}assets\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 2, \"assets\": []}"),
                       .invalid, "\u{201C}assets\u{201D} is missing or not valid")
        expectSetAside(readManifest("{\"version\": 1, \"resource_scale\": 4, \"assets\": 7}"),
                       .invalid, "\u{201C}assets\u{201D} is missing or not valid")
    }

    // MARK: A3 — the asset keys

    func testTheAssetKeysNameSheetsWhateverTheirCase() throws {
        let text = #"""
        {"version": 2, "assets": {
          "Main.Bmp": {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/main.png"}}}}}
        """#
        let read = readManifest(text)
        XCTAssertEqual(read.variants.count, 1)
        XCTAssertEqual(read.variants.first?.sheet, .main)
        XCTAssertEqual(read.variants.first?.key, "Main.Bmp", "the key as written is kept beside the variant")
        XCTAssertTrue(read.notes.isEmpty)
    }

    func testAKeyNamingNoSheetIsIgnored() throws {
        let read = readManifest(#"""
        {"version": 2, "assets": {"mb.bmp": {"logical_size": [30, 14], "variants": {"4": {"path": "hd/4x/mb.png"}}}}}
        """#)
        XCTAssertTrue(read.variants.isEmpty)
        XCTAssertEqual(read.notes, [ClassicSkinReport.Line(resource: "mb.bmp", status: .ignored,
                                                           detail: "not used by this version")])
    }

    func testASheetNamedThreeTimesIsSetAsideEachTime() throws {
        let text = #"""
        {"version": 2, "assets": {
          "main.bmp": {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/a.png"}}},
          "MAIN.BMP": {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/b.png"}}},
          "Main.Bmp": {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/c.png"}}}}}
        """#
        let read = readManifest(text)
        XCTAssertTrue(read.variants.isEmpty, "all three are set aside")
        // One unreadable line each, at each key's place in the document.
        XCTAssertEqual(read.notes.map(\.resource), ["main.bmp", "MAIN.BMP", "Main.Bmp"])
        for note in read.notes {
            XCTAssertEqual(note.status, .invalid)
            XCTAssertEqual(note.detail, "named more than once")
        }
    }

    // MARK: A3 — the entries

    func testVersionOneEntryRules() throws {
        // An entry that is not an object: the version's first required field is named.
        XCTAssertEqual(entryNotes("\"hd/4x/main.png\""),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        // `path` missing, null or of another type.
        XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10]}"),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        XCTAssertEqual(entryNotes("{\"path\": null, \"logical_size\": [20, 10]}"),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        XCTAssertEqual(entryNotes("{\"path\": 4, \"logical_size\": [20, 10]}"),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        // `logical_size` missing, null, not an array of two integers, or out of 1…4096. A
        // version 1 entry is its one variant: its lines name its path when that path is valid,
        // else the asset key.
        // An empty entry: one line, for the first required field of version 1 (`path`).
        XCTAssertEqual(entryNotes("{}"),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        for size in ["{\"path\": \"hd/4x/main.png\"}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": null}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": [20]}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": [20, 10, 5]}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": [20.5, 10]}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": [0, 10]}",
                     "{\"path\": \"hd/4x/main.png\", \"logical_size\": [20, 4097]}"] {
            XCTAssertEqual(entryNotes(size),
                           [ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                                   detail: "\u{201C}logical_size\u{201D} is missing or not valid")],
                           "for \(size)")
        }
        // A whole entry: kept, no line.
        XCTAssertEqual(entryNotes("{\"path\": \"hd/4x/main.png\", \"logical_size\": [20, 10]}"), [])
    }

    func testVersionTwoEntryRules() throws {
        // An entry that is not an object: the version's first required field is named.
        XCTAssertEqual(entryNotes("5", version: 2),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}logical_size\u{201D} is missing or not valid")])
        // `variants` missing, null or not an object.
        for variants in ["{\"logical_size\": [20, 10]}", "{\"logical_size\": [20, 10], \"variants\": null}",
                         "{\"logical_size\": [20, 10], \"variants\": []}"] {
            XCTAssertEqual(entryNotes(variants, version: 2),
                           [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                                   detail: "\u{201C}variants\u{201D} is missing or not valid")],
                           "for \(variants)")
        }
        // An empty `variants` object is not a non-empty one.
        XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {}}", version: 2),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}variants\u{201D} is missing or not valid")])
        // A variant that is not an object: `path` is named.
        XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"4\": 5}}", version: 2),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        // `path` missing, null or of another type.
        // (No valid path: the asset key is named.)
        for variant in ["{}", "{\"path\": null}", "{\"path\": 4}"] {
            XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"4\": \(variant)}}",
                                      version: 2),
                           [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                                   detail: "\u{201C}path\u{201D} is missing or not valid")],
                           "for \(variant)")
        }
        // A whole variant: kept, no line.
        XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"4\": "
                                  + "{\"path\": \"hd/4x/main.png\"}}}", version: 2), [])
    }

    func testAUnknownDensityKeyGivesALineAndTheOthersAreKept() throws {
        let notes = entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"3\": "
                                  + "{\"path\": \"hd/3x/main.png\"}, \"4\": {\"path\": \"hd/4x/main.png\"}}}",
                               version: 2)
        // The variant's path is valid: the line names it (A3).
        XCTAssertEqual(notes, [ClassicSkinReport.Line(resource: "hd/3x/main.png", status: .invalid,
                                                      detail: "a density this player does not use: 3")])
        let read = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": {\"logical_size\": [20, 10], "
            + "\"variants\": {\"3\": {\"path\": \"hd/3x/main.png\"}, \"4\": {\"path\": \"hd/4x/main.png\"}}}}}")
        XCTAssertEqual(read.variants.map(\.density), [4], "the valid variant is kept beside the line")
    }

    func testTheQualityRules() throws {
        // Another word, a wrong type, or null: that variant is unreadable, `quality` is named.
        // Only leaving the field out means "no quality"; a field of another type is an error.
        for quality in ["\"sharpened\"", "4", "null", "true"] {
            XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"4\": "
                                      + "{\"path\": \"hd/4x/main.png\", \"quality\": \(quality)}}}", version: 2),
                           [ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                                   detail: "\u{201C}quality\u{201D} is missing or not valid")],
                           "for \(quality)")
        }
        // The four words are kept; "unknown" written is the same as absent.
        for (word, expected) in [("redrawn", ClassicHDQuality.redrawn), ("upscaled", .upscaled),
                                 ("mixed", .mixed), ("unknown", .unknown)] {
            let read = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": {\"logical_size\": [20, 10], "
                + "\"variants\": {\"4\": {\"path\": \"hd/4x/main.png\", \"quality\": \"\(word)\"}}}}}")
            XCTAssertEqual(read.variants.first?.quality, expected, "for \(word)")
            XCTAssertTrue(read.notes.isEmpty)
        }
    }

    func testThePathRules() throws {
        // The paths the rules accept.
        for kept in ["hd/4x/main.png", "HD/4X/MAIN.PNG", "hd/a/b/main.png", "hd/main.png",
                     "hd/4x/my main.png", "hd/4x/main.png.png"] {
            let outcome = pathOutcome(kept)
            XCTAssertEqual(outcome.variants.count, 1, "\(kept) is accepted")
            XCTAssertTrue(outcome.notes.isEmpty, "\(kept) gives no line")
            XCTAssertEqual(outcome.variants.first?.path, kept, "the path as written")
        }
        // The paths the rules refuse: one line each, naming the asset key, never the refused path.
        let refused: [String] = [
            "4x/main.png",            // the first component is not "hd"
            "xhd/4x/main.png",
            "hd/4x/main.bmp",         // the last component ends ".bmp"
            "hd/4x/main.pngx",
            "hd/4x/main.png ",        // a space is printable but the name no longer ends ".png"
            "hd//4x/main.png",        // an empty component
            "hd/./4x/main.png",       // "."
            "hd/../4x/main.png",      // ".."
            "hd/4x\\main.png",        // a backslash
            "hd:/4x/main.png",        // a colon
            "hd/a/b/c/main.png",      // five components (at most four: hd/a/b/file.png)
            "hd/a/b/c/d/main.png",    // six
            "hd/4x/ma\nin.png",       // a control character
            "hd/4x/café.png",         // a non-ASCII scalar
        ]
        for path in refused {
            let outcome = pathOutcome(path)
            XCTAssertTrue(outcome.variants.isEmpty, "\(path) is refused")
            XCTAssertEqual(outcome.notes,
                           [ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                                   detail: "a path this player does not accept")],
                           "for \(path)")
        }
        // The length bounds: 255 characters are accepted, 256 refused.
        let long = "hd/" + String(repeating: "a", count: 248) + ".png"   // 3 + 248 + 4 = 255
        XCTAssertEqual(long.count, 255)
        XCTAssertEqual(pathOutcome(long).variants.count, 1)
        let tooLong = "hd/" + String(repeating: "a", count: 249) + ".png"
        XCTAssertEqual(tooLong.count, 256)
        XCTAssertTrue(pathOutcome(tooLong).variants.isEmpty)
        // An empty path.
        XCTAssertTrue(pathOutcome("").variants.isEmpty)
    }

    func testUnknownFieldsEverywhere() throws {
        // At the root, in a version 2 manifest: `metadata` and `vectors` are known there whatever
        // their type, `resource_scale` belongs to version 1 only (an unknown field in version 2),
        // and anything else is unknown in both versions.
        let v2 = readManifest("""
        {"version": 2, "resource_scale": 4, "extra": 1, "assets": {"main.bmp": \(validMainEntry)}, \
        "metadata": {}, "vectors": {}}
        """)
        XCTAssertEqual(v2.notes.map(\.detail),
                       ["unknown field \u{201C}resource_scale\u{201D}", "unknown field \u{201C}extra\u{201D}"],
                       "in document order")
        for note in v2.notes {
            XCTAssertEqual(note.resource, ClassicSkinPath.manifestName)
            XCTAssertEqual(note.status, .ignored)
        }
        // The same at the root of a version 1 manifest, where `metadata` and `vectors` are the
        // unknown ones (`resource_scale` is known there).
        let v1 = readManifest("""
        {"version": 1, "resource_scale": 4, "metadata": {}, "assets": {"main.bmp": \(validMainEntryV1)}}
        """)
        XCTAssertEqual(v1.notes.map(\.detail), ["unknown field \u{201C}metadata\u{201D}"])
        // In an entry, where it stands; the required field missing comes at the end of the entry.
        XCTAssertEqual(entryNotes("{\"colour\": 1}"),
                       [ClassicSkinReport.Line(resource: "main.bmp", status: .ignored,
                                               detail: "unknown field \u{201C}colour\u{201D}"),
                        ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                               detail: "\u{201C}path\u{201D} is missing or not valid")])
        // In a variant.
        XCTAssertEqual(entryNotes("{\"logical_size\": [20, 10], \"variants\": {\"4\": "
                                  + "{\"path\": \"hd/4x/main.png\", \"tint\": 2}}}", version: 2),
                       [ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .ignored,
                                               detail: "unknown field \u{201C}tint\u{201D}")])
        // In metadata: an unknown key of the object.
        let meta = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": \(validMainEntry)}, "
            + "\"metadata\": {\"name\": \"x\", \"year\": 2}}")
        XCTAssertEqual(meta.notes.map(\.detail), ["unknown field \u{201C}year\u{201D}"])
    }

    // MARK: A3 — metadata and vectors

    func testTheMetadataRules() throws {
        // Not an object: one ignored line.
        for metadata in ["[]", "null", "5", "\"x\"", "true"] {
            let read = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": \(validMainEntry)}, "
                + "\"metadata\": \(metadata)}")
            XCTAssertEqual(read.notes,
                           [ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                   detail: "\u{201C}metadata\u{201D} is missing or not valid")],
                           "for \(metadata)")
        }
        // A field over its length or of another type: one ignored line each, in the file's order.
        let longName = String(repeating: "n", count: 129)
        let longDescription = String(repeating: "d", count: 513)
        let read = readManifest("""
        {"version": 2, "assets": {"main.bmp": \(validMainEntry)}, "metadata": {"name": \(jsonString(longName)), "author": 5, \
        "license": "See credits", "description": \(jsonString(longDescription))}}
        """)
        XCTAssertEqual(read.notes.map(\.detail),
                       ["\u{201C}name\u{201D} is too long or not text",
                        "\u{201C}author\u{201D} is too long or not text",
                        "\u{201C}description\u{201D} is too long or not text"])
        for note in read.notes {
            XCTAssertEqual(note.resource, ClassicSkinPath.manifestName)
            XCTAssertEqual(note.status, .ignored)
        }
        // The bounds themselves: 128 and 512 characters are kept, no line.
        let exact = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": \(validMainEntry)}, "
            + "\"metadata\": {\"name\": \(jsonString(String(repeating: "n", count: 128))), "
            + "\"description\": \(jsonString(String(repeating: "d", count: 512)))}}")
        XCTAssertTrue(exact.notes.isEmpty)
        // A metadata object that is fine gives no line either.
        let fine = readManifest("""
        {"version": 2, "assets": {"main.bmp": \(validMainEntry)}, "metadata": {"name": "Example HD", "author": "Artist", \
        "license": "See credits", "description": "A picture skin."}}
        """)
        XCTAssertTrue(fine.notes.isEmpty)
    }

    func testTheVectorRules() throws {
        // Not an object: one ignored line.
        for vectors in ["[]", "null", "5"] {
            let read = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": \(validMainEntry)}, "
                + "\"vectors\": \(vectors)}")
            XCTAssertEqual(read.notes,
                           [ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                   detail: "\u{201C}vectors\u{201D} is missing or not valid")],
                           "for \(vectors)")
        }
        // An empty object: no line (the note of `assets: {}` is separate).
        let empty = readManifest("{\"version\": 2, \"assets\": {}, \"vectors\": {}}")
        XCTAssertEqual(empty.notes.map(\.detail), ["no picture in it"])
        // A non-empty object: one ignored line, whatever it holds.
        let full = readManifest("{\"version\": 2, \"assets\": {}, \"vectors\": {\"main\": {}}}")
        XCTAssertEqual(full.notes.map(\.detail), ["no picture in it",
                                                  "vector pictures are not used by this version"])
    }

    func testEmptyAssetsIsAccepted() throws {
        let alone = readManifest("{\"version\": 2, \"assets\": {}}")
        XCTAssertNil(alone.setAside)
        XCTAssertEqual(alone.notes, [ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName,
                                                            status: .ignored, detail: "no picture in it")])
        XCTAssertTrue(alone.variants.isEmpty)
        // Version 1 the same.
        let v1 = readManifest("{\"version\": 1, \"resource_scale\": 4, \"assets\": {}}")
        XCTAssertNil(v1.setAside)
        XCTAssertEqual(v1.notes.map(\.detail), ["no picture in it"])
    }

    // MARK: A3 — the cap and the cleaning

    func testTheFortyEightLineCap() throws {
        // 48 asset keys naming no sheet: 48 lines, no cap line.
        var assets = [String]()
        for index in 0 ..< 48 {
            assets.append("\(jsonString("x\(index).bmp")): {}")
        }
        let exact = readManifest("{\"version\": 2, \"assets\": {" + assets.joined(separator: ", ") + "}}")
        XCTAssertEqual(exact.notes.count, 48)
        XCTAssertFalse(exact.notes.contains { $0.detail.hasPrefix("remarks not shown") })
        // One key more: the first 48 lines, then one "remarks not shown: 1" on the manifest.
        assets.append("\(jsonString("x48.bmp")): {}")
        let over = readManifest("{\"version\": 2, \"assets\": {" + assets.joined(separator: ", ") + "}}")
        XCTAssertEqual(over.notes.count, 49, "the first 48 lines and the cap line")
        XCTAssertEqual(over.notes.last,
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                              detail: "remarks not shown: 1"))
        XCTAssertEqual(over.notes.prefix(48).map(\.resource), (0 ..< 48).map { "x\($0).bmp" },
                       "the first 48 lines are the first 48 keys, in document order")
        // The notes and the set-aside entries' lines share the cap: 47 "not used" lines and one
        // bad `logical_size` entry make 48 lines with no cap line; one more key makes 49 with
        // "remarks not shown: 1".
        var mixed = [String]()
        for index in 0 ..< 47 {
            mixed.append("\(jsonString("x\(index).bmp")): {}")
        }
        mixed.append("\"main.bmp\": {\"logical_size\": [0, 10]}")
        let shared = readManifest("{\"version\": 2, \"assets\": {" + mixed.joined(separator: ", ") + "}}")
        XCTAssertEqual(shared.notes.count, 48)   // 47 + 1: exactly at the cap, nothing dropped
        XCTAssertEqual(shared.notes.last?.detail, "\u{201C}logical_size\u{201D} is missing or not valid")
        mixed.append("\(jsonString("x47.bmp")): {}")
        let overMixed = readManifest("{\"version\": 2, \"assets\": {" + mixed.joined(separator: ", ") + "}}")
        XCTAssertEqual(overMixed.notes.count, 49)
        XCTAssertEqual(overMixed.notes.last?.detail, "remarks not shown: 1")
        XCTAssertEqual(overMixed.notes.last?.shownDetail, "remarks not shown: 1")
    }

    func testTheRemarksFollowTheDocumentInsideEntriesAndVariants() throws {
        // A density "3" before an unknown field of the entry: the density's line first.
        let entry = entryNotes("""
        {"logical_size": [20, 10], "variants": {"3": {"path": "hd/3x/main.png"}}, "extra": true}
        """, version: 2)
        XCTAssertEqual(entry.map(\.detail), ["a density this player does not use: 3",
                                             "unknown field \u{201C}extra\u{201D}"])
        // In a variant: `quality: null` before an unknown field, then the reverse.
        let variant = entryNotes("""
        {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/main.png", "quality": null, "tint": 1}}}
        """, version: 2)
        XCTAssertEqual(variant.map(\.detail), ["\u{201C}quality\u{201D} is missing or not valid",
                                               "unknown field \u{201C}tint\u{201D}"])
        let reversed = entryNotes("""
        {"logical_size": [20, 10], "variants": {"4": {"tint": 1, "path": "hd/4x/main.png", "quality": null}}}
        """, version: 2)
        XCTAssertEqual(reversed.map(\.detail), ["unknown field \u{201C}tint\u{201D}",
                                                "\u{201C}quality\u{201D} is missing or not valid"])
        // Both lines name the variant's valid path.
        XCTAssertEqual(Set(reversed.map(\.resource)), ["hd/4x/main.png"])
        // A required field missing is named at the end of its object, after the unknown fields.
        let missing = entryNotes("{\"variants\": {\"4\": {\"path\": \"hd/4x/main.png\"}}, \"zz\": 1}", version: 2)
        XCTAssertEqual(missing.map(\.detail), ["unknown field \u{201C}zz\u{201D}",
                                               "\u{201C}logical_size\u{201D} is missing or not valid"])
        // An entry or a variant set aside gives one unreadable line, for its first defect.
        let twice = entryNotes("{\"path\": 4, \"logical_size\": null}")
        XCTAssertEqual(twice.map(\.detail), ["\u{201C}path\u{201D} is missing or not valid"])
    }

    func testUnknownFieldsAreReportedInEntriesSetAside() throws {
        // `logical_size` null sets the entry aside; the variant's unknown field is still a line.
        let read = readManifest("""
        {"version": 2, "assets": {"main.bmp": {"logical_size": null, "variants": {
          "4": {"path": "hd/4x/main.png", "tint": true}}}}}
        """)
        XCTAssertTrue(read.variants.isEmpty)
        XCTAssertEqual(read.notes, [
            ClassicSkinReport.Line(resource: "main.bmp", status: .invalid,
                                   detail: "\u{201C}logical_size\u{201D} is missing or not valid"),
            ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .ignored,
                                   detail: "unknown field \u{201C}tint\u{201D}"),
        ])
        // An entry whose key names no sheet, and a sheet named twice: their own line, then only
        // their unknown fields (their content is not checked: they are not used).
        let unused = readManifest("""
        {"version": 2, "assets": {"mb.bmp": {"logical_size": "no", "odd": 1},
          "main.bmp": {"logical_size": [20, 10], "variants": {"4": {"path": "hd/4x/a.png"}}},
          "MAIN.BMP": {"variants": {"4": {"path": "hd/4x/b.png", "tint": 2}}}}}
        """)
        XCTAssertEqual(unused.notes.map(\.resource), ["mb.bmp", "mb.bmp", "main.bmp", "MAIN.BMP", "hd/4x/b.png"])
        XCTAssertEqual(unused.notes.map(\.detail), [
            "not used by this version", "unknown field \u{201C}odd\u{201D}",
            "named more than once", "named more than once", "unknown field \u{201C}tint\u{201D}",
        ])
        XCTAssertTrue(unused.variants.isEmpty)
    }

    func testAVersionOneEntryIsNamedByItsValidPathEverywhere() throws {
        // Two keys naming MAIN.BMP, each with a valid path, and a key naming no sheet: every line
        // names the entry's valid path; an entry whose path is not valid names its key.
        let read = readManifest("""
        {"version": 1, "resource_scale": 4, "assets": {
          "main.bmp": {"path": "hd/4x/a.png", "logical_size": [20, 10]},
          "MAIN.BMP": {"path": "nope/b.png", "logical_size": [20, 10]},
          "mb.bmp": {"path": "hd/4x/mb.png", "logical_size": [20, 10], "tint": 1}}}
        """)
        XCTAssertEqual(read.notes.map(\.resource), ["hd/4x/a.png", "MAIN.BMP", "hd/4x/mb.png", "hd/4x/mb.png"])
        XCTAssertEqual(read.notes.map(\.detail), ["named more than once", "named more than once",
                                                  "not used by this version", "unknown field \u{201C}tint\u{201D}"])
    }

    func testTheCapBuildsNoTextBeyondItsLines() throws {
        // Twenty thousand unknown fields at the root: 48 lines and the count of the others.
        var fields = ["\"version\": 2", "\"assets\": {}"]
        for index in 0 ..< 20_000 { fields.append("\"f\(index)\": 0") }
        let text = "{" + fields.joined(separator: ", ") + "}"
        XCTAssertLessThan(text.utf8.count, 256 * 1024)
        let read = readManifest(text)
        XCTAssertEqual(read.notes.count, 49)
        // In document order: `assets` (empty) stands before the unknown fields.
        XCTAssertEqual(read.notes.prefix(2).map(\.detail), ["no picture in it", "unknown field \u{201C}f0\u{201D}"])
        // 20 000 unknown fields and the "no picture in it" note: 20 001 remarks, 48 shown.
        XCTAssertEqual(read.notes.last?.detail, "remarks not shown: 19953")
    }

    func testTheCollectorBuildsOnlyTheLinesItKeeps() {
        // Called directly with a builder that counts: thousands of remarks build 48 lines.
        var remarks = ClassicHDManifest.Remarks()
        var built = 0
        func line() -> ClassicSkinReport.Line {
            built += 1
            return ClassicSkinReport.Line(resource: "r", status: .ignored, detail: "d")
        }
        for _ in 0 ..< 5_000 { remarks.add(line()) }
        XCTAssertEqual(built, ClassicHDManifest.remarkCap)
        XCTAssertEqual(remarks.lines.count, 48)
        XCTAssertEqual(remarks.dropped, 5_000 - 48)
    }

    func testLineSeparatorsAndDirectionControlsAreCleaned() throws {
        for scalar in ["\u{2028}", "\u{2029}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202E}",
                       "\u{2066}", "\u{2069}", "\u{061C}"] {
            let key = "a" + scalar + "b.bmp"
            let read = readManifest("{\"version\": 2, \"assets\": {\(jsonString(key)): {}}}")
            XCTAssertEqual(read.notes.first?.resource, "a?b.bmp", "for U+\(String(scalar.unicodeScalars.first!.value, radix: 16))")
        }
    }

    func testEveryPNGErrorHasItsWords() {
        let cases: [(ClassicPNGError, String)] = [
            (.tooLarge, "too large"),
            (.notAPNG, "not a PNG picture"),
            (.badSize, "picture dimensions that are invalid or too large"),
            (.truncated, "the file is cut short"),
            (.badChecksum, "the picture is damaged"),
            (.badData, "the picture is damaged"),
            (.unsupported("interlaced"), "an interlaced PNG, which this player does not read"),
            (.unsupported("animated"), "an animated PNG, which this player does not read"),
            (.unsupported("preset dictionary"), "PNG compression this player does not read"),
            (.unsupported("chunk abCD"), "a PNG part \u{201C}abCD\u{201D} this player does not read"),
            (.unsupported("colour type 3, 16 bits"),
             "PNG colour type 3 at 16 bits, which this player does not read"),
            (.unsupported("something else"), "a kind of PNG this player does not read"),
        ]
        for (error, words) in cases {
            XCTAssertEqual(ClassicSkin.shownReason(error), words, "for \(error)")
        }
        XCTAssertEqual(ClassicSkin.shownReason(ClassicSkinSourceError.ambiguous("x")), "two files have this name")
    }

    func testAFileNamedByTwoVariantsIsReadOnceEvenWhenItFails() throws {
        // Two sheets whose variants name one missing file: two lines, one read.
        final class Counting: ClassicSkinSource {
            let inner: ClassicMemorySource
            var reads = [String: Int]()
            init(_ inner: ClassicMemorySource) { self.inner = inner }
            var names: [String] { inner.names }
            func data(for name: String) throws -> Data? { try inner.data(for: name) }
            func folder(of name: String) -> String? { inner.folder(of: name) }
            var hdManifestPaths: [String] { inner.hdManifestPaths }
            func data(atPath path: String) throws -> Data? {
                reads[ClassicSkinPath.key(path), default: 0] += 1
                return try inner.data(atPath: path)
            }
        }
        let text = """
        {"version": 2, "assets": {
          "main.bmp": {"logical_size": [275, 116], "variants": {"4": {"path": "hd/4x/same.png"}}},
          "eqmain.bmp": {"logical_size": [275, 315], "variants": {"4": {"path": "hd/4x/same.png"}}}}}
        """
        let source = Counting(ClassicMemorySource(files: skinFiles(["TUNEMENDER-HD.JSON": manifest(text)])))
        let skin = try ClassicSkin.parse(source)
        // Both logical sizes are the BMPs' own: both variants reach the read, and both get its line.
        XCTAssertEqual(lines(skin, "hd/4x/same.png").map(\.detail), ["missing from the skin", "missing from the skin"])
        XCTAssertEqual(source.reads["hd/4x/same.png"], 1)
    }

    func testTheShownTextsAreCleaned() throws {
        // A key with a control character: every control character becomes "?", and the text is
        // shown cleaned (the resource and the wording both).
        let control = "a\u{0001}b\u{007F}c"
        let read = readManifest("{\"version\": 2, \"assets\": {\(jsonString(control)): {}}}")
        XCTAssertEqual(read.notes, [ClassicSkinReport.Line(resource: "a?b?c", status: .ignored,
                                                           detail: "not used by this version")])
        // A key over 64 characters: cut to 63 and the ellipsis.
        let long = String(repeating: "k", count: 70) + ".bmp"
        let cut = readManifest("{\"version\": 2, \"assets\": {\(jsonString(long)): {}}}")
        XCTAssertEqual(cut.notes.first?.resource, String(repeating: "k", count: 63) + "\u{2026}")
        XCTAssertEqual(cut.notes.first?.resource.count, 64)
        // A density key is cleaned before it is shown too.
        let oddDensity = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": {\"logical_size\": [20, 10], "
            + "\"variants\": {\(jsonString("2\u{0001}")): {\"path\": \"hd/4x/main.png\"}}}}}")
        XCTAssertEqual(oddDensity.notes,
                       [ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                               detail: "a density this player does not use: 2?")])
        // A field name is cleaned too: an over-long unknown field at the root. (A whole `main.bmp`
        // entry, so the only line is the unknown field's.)
        let longField = String(repeating: "f", count: 70)
        let field = readManifest("{\"version\": 2, \"assets\": {\"main.bmp\": \(validMainEntry)}, "
            + "\(jsonString(longField)): 1}")
        XCTAssertEqual(field.notes.first?.detail,
                       "unknown field \u{201C}" + String(repeating: "f", count: 63) + "\u{2026}\u{201D}")
    }

    // MARK: A5 — the report

    func testTheReportOrderAndTheHDLines() throws {
        // A v2 manifest: its own line, then the notes in document order, then the variants sheet
        // by sheet in ClassicSheet.allCases order, each in ascending density.
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let png2 = png(width: 40, height: 20)
        let png4 = png(width: 80, height: 40)
        let png8 = png(width: 160, height: 80)
        let text = #"""
        {"version": 2, "assets": {
          "main.bmp": {"logical_size": [20, 10], "variants": {
            "8": {"path": "hd/8x/main.png"}, "4": {"path": "hd/4x/main.png"},
            "2": {"path": "hd/2x/main.png"}}},
          "mb.bmp": {"logical_size": [30, 14], "variants": {"4": {"path": "hd/4x/mb.png"}}}}}
        """#
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/2x/main.png": png2, "hd/4x/main.png": png4, "hd/8x/main.png": png8])

        // The Classic lines first: the 15 sheets in allCases order, then the three text files.
        var classic = [ClassicSkinReport.Line]()
        for s in ClassicSheet.allCases {
            classic.append(ClassicSkinReport.Line(resource: s.fileName, status: .provided, detail: ""))
        }
        for name in ["PLEDIT.TXT", "VISCOLOR.TXT", "REGION.TXT"] {
            classic.append(ClassicSkinReport.Line(resource: name, status: .missing, detail: ""))
        }
        XCTAssertEqual(Array(skin.report.lines.prefix(classic.count)), classic)
        // Then the HD lines: the manifest's own, then the notes (main.bmp's entry is whole and
        // gives none; mb.bmp's note stands where mb.bmp stands), then the variants in ascending
        // density whatever their order in the file.
        let hdLines = [
            ClassicHDManifest.ownLine(version: 2),
            ClassicSkinReport.Line(resource: "mb.bmp", status: .ignored, detail: "not used by this version"),
            ClassicSkinReport.Line(resource: "hd/2x/main.png", status: .provided, detail: "MAIN.BMP at 2\u{00D7}"),
            ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .provided, detail: "MAIN.BMP at 4\u{00D7}"),
            ClassicSkinReport.Line(resource: "hd/8x/main.png", status: .provided, detail: "MAIN.BMP at 8\u{00D7}"),
        ]
        XCTAssertEqual(Array(skin.report.lines.dropFirst(classic.count)), hdLines)
        // The words of the own line and of the provided lines.
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName)?.shownDetail, "HD pictures, version 2")
        XCTAssertEqual(line(skin, "hd/4x/main.png")?.shownDetail, "MAIN.BMP at 4\u{00D7}")
        // The candidates: three, ascending, on .main only.
        XCTAssertEqual(skin.hd?.candidates[.main]?.map(\.density), [2, 4, 8])
        XCTAssertEqual(skin.hd?.candidates.count, 1)
        XCTAssertEqual(skin.hd?.largestDensity, 8)
        XCTAssertEqual(skin.hd?.version, 2)
        // density stays 1 and hdSheets stays empty: A6 prepares those.
        XCTAssertEqual(skin.density, 1)
        XCTAssertTrue(skin.hdSheets.isEmpty)
    }

    func testHDNeverChangesTheStatus() throws {
        let withHD = try parse(["TUNEMENDER-HD.JSON": manifest(#"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [275, 116], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#)])
        let without = try parse()
        XCTAssertEqual(withHD.report.status, .compatible)
        XCTAssertEqual(without.report.status, .compatible)
        XCTAssertEqual(withHD.report.status, without.report.status)
        // An ignored note line does not change it either.
        let withNote = try parse(["TUNEMENDER-HD.JSON": manifest(#"""
        {"version": 2, "assets": {"mb.bmp": {"logical_size": [30, 14], "variants": {
          "4": {"path": "hd/4x/mb.png"}}}}}
        """#)])
        XCTAssertEqual(withNote.report.status, .compatible)
        XCTAssertNil(withNote.hd, "the only asset names no sheet: no candidate, no HD")
    }

    func testTheReportJSONHoldsTheLines() throws {
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(#"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [275, 116], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#)])
        // The variant's PNG is not in the skin: its line is unreadable, and the JSON keeps it.
        let data = skin.report.json(id: "0123456789abcdef.wsz")
        XCTAssertFalse(data.isEmpty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["format"] as? String, "classic")
        XCTAssertEqual(object["version"] as? Int, ClassicSkin.readerVersion,
                       "whatever the lead sets it to (2 with this stage)")
        XCTAssertEqual(object["id"] as? String, "0123456789abcdef.wsz")
        XCTAssertEqual(object["status"] as? String, skin.report.status.rawValue)
        let resources = try XCTUnwrap(object["resources"] as? [[String: Any]])
        XCTAssertEqual(resources.count, skin.report.lines.count)
        for (index, resource) in resources.enumerated() {
            let expected = skin.report.lines[index]
            XCTAssertEqual(resource["name"] as? String, expected.resource)
            XCTAssertEqual(resource["status"] as? String, expected.status.rawValue)
            XCTAssertEqual(resource["detail"] as? String, expected.detail,
                           "the JSON keeps the English detail, not the shown one")
        }
        // The HD lines are in there, in order, after the Classic ones.
        XCTAssertTrue(resources.contains { $0["name"] as? String == ClassicSkinPath.manifestName
                                            && $0["status"] as? String == "provided"
                                            && $0["detail"] as? String == "HD pictures, version 2" })
        XCTAssertTrue(resources.contains { $0["name"] as? String == "hd/4x/main.png"
                                            && $0["status"] as? String == "invalid"
                                            && $0["detail"] as? String == "missing from the skin" })
    }

    func testNoManifestNothingChanges() throws {
        let skin = try parse()
        XCTAssertNil(skin.hd)
        XCTAssertEqual(skin.density, 1)
        XCTAssertTrue(skin.hdSheets.isEmpty)
        XCTAssertFalse(skin.report.lines.contains { $0.resource == ClassicSkinPath.manifestName })
    }

    // MARK: A5 — the manifest's place

    func testAManifestWithoutMainsPicturesIsIgnored() throws {
        // No MAIN.BMP in the skin at all (CBUTTONS stands for it): one ignored line, no HD.
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png(width: 80, height: 40)], omitting: [.main])
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName),
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                              detail: "not beside the skin's pictures"))
        XCTAssertNil(skin.hd)
    }

    func testAManifestInAnotherFolderThanMainsPicturesIsIgnored() throws {
        // The archive: MAIN.BMP in "Slate", the manifest in "Blue/HD". The manifest's folder is
        // not the skin's pictures' folder: one ignored line, no HD, and the PNG (an HD file of the
        // manifest's root) is out of the ignored names.
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [275, 116], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let data = ClassicSkinWriter.zip([
            (name: "Slate/MAIN.BMP", data: sheet(.main)),
            (name: "Blue/HD/TUNEMENDER-HD.JSON", data: manifest(text)),
            (name: "Blue/HD/hd/4x/main.png", data: png(width: 1100, height: 464)),
        ])
        let skin = try ClassicSkin.parse(try ClassicArchive(data: data))
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName),
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                              detail: "not beside the skin's pictures"))
        XCTAssertNil(skin.hd)
        XCTAssertFalse(skin.report.lines.contains { $0.resource == "MAIN.PNG" },
                       "the HD file is not an ignored name either")
    }

    func testAMoreThanOneManifestIsIgnored() throws {
        // Two manifests, one of them in `hd/`: HD is not read, one ignored line.
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png(width: 80, height: 40)])
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName),
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                              detail: "more than one HD description"))
        XCTAssertNil(skin.hd)
        // The status is untouched: every required sheet is there (MAIN.BMP is the custom one) and
        // an ignored line never changes it.
        XCTAssertEqual(skin.report.status, .compatible)
    }

    func testAnUnreadableManifestIsALineNotAFailure() throws {
        // The bytes are not JSON at all: the whole manifest is set aside with one line, and the
        // skin loads as it would without any manifest.
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest("not JSON at all")])
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName),
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .invalid,
                                              detail: "not a valid description"))
        XCTAssertNil(skin.hd)
        XCTAssertEqual(skin.report.status, .compatible)
        // A version this player does not read: the same, ignored.
        let ignored = try parse(["TUNEMENDER-HD.JSON": manifest("{\"version\": 7, \"assets\": {}}")])
        XCTAssertEqual(line(ignored, ClassicSkinPath.manifestName),
                       ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                              detail: "a version this player does not read: 7"))
        XCTAssertNil(ignored.hd)
    }

    // MARK: A5 — the variants

    func testAVariantWhoseSheetIsNotInTheSkinIsIgnored() throws {
        // MONOSTER is left out of the skin: the variant is ignored, its line names the variant's
        // path, and no candidate is left — `hd` is nil.
        let text = #"""
        {"version": 2, "assets": {"monoster.bmp": {"logical_size": [58, 24], "variants": {
          "4": {"path": "hd/4x/monoster.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/monoster.png": png(width: 232, height: 96)], omitting: [.monoster])
        XCTAssertEqual(line(skin, "hd/4x/monoster.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/monoster.png", status: .ignored,
                                              detail: "its sheet MONOSTER.BMP is not in the skin"))
        XCTAssertNil(skin.hd)
        // The stand-in replaces the sheet and there is still no candidate.
        XCTAssertNil(skin.withStandIns().hd)
    }

    func testASheetFromAnotherFolderIsIgnored() throws {
        // The archive: the manifest and MAIN.BMP in "Slate", VOLUME.BMP in "Other". The variant's
        // sheet is not in the manifest's folder: one ignored line, no candidate.
        let volume = ClassicBitmap(width: 16, height: 16, pixels: [UInt8](repeating: 0, count: 4 * 16 * 16))
        let text = "{\"version\": 2, \"assets\": {\"volume.bmp\": {\"logical_size\": [16, 16], "
            + "\"variants\": {\"2\": {\"path\": \"hd/2x/volume.png\"}}}}}"
        let data = ClassicSkinWriter.zip([
            (name: "Slate/MAIN.BMP", data: sheet(.main)),
            (name: "Slate/TUNEMENDER-HD.JSON", data: manifest(text)),
            (name: "Slate/hd/2x/volume.png", data: png(width: 32, height: 32)),
            (name: "Other/VOLUME.BMP", data: ClassicSkinWriter.bmp(volume)),
        ])
        let skin = try ClassicSkin.parse(try ClassicArchive(data: data))
        XCTAssertEqual(line(skin, "hd/2x/volume.png"),
                       ClassicSkinReport.Line(resource: "hd/2x/volume.png", status: .ignored,
                                              detail: "not beside the skin's pictures"))
        XCTAssertNil(skin.hd)
    }

    func testAVariantWhoseLogicalSizeIsNotTheBMPsIsUnreadable() throws {
        // MAIN is the custom 20 × 10; the manifest says 68 × 433 (the size of BALANCE).
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [68, 433], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png(width: 80, height: 40)])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "68 \u{00D7} 433 instead of 20 \u{00D7} 10, "
                                                    + "the size of MAIN.BMP"))
        XCTAssertNil(skin.hd)
    }

    func testAVariantWhosePngIsNotTheLogicalSizeTimesTheDensityIsUnreadable() throws {
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        // The PNG is 100 × 50, not 80 × 40.
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png(width: 100, height: 50)])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "100 \u{00D7} 50 pixels instead of 80 \u{00D7} 40"))
        XCTAssertNil(skin.hd)
    }

    func testAVariantWhosePngIsMissingIsUnreadable() throws {
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text)])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "missing from the skin"))
        XCTAssertNil(skin.hd)
    }

    func testANotAPngVariantIsALine() throws {
        // The bytes of the variant are not a PNG at all: one unreadable line, the error's own
        // description as the detail and the L word as the shown text.
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": Data("hello".utf8)])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "\(ClassicPNGError.notAPNG)",
                                              shownDetail: "not a PNG picture"))
        // `Line`'s equality leaves `shownDetail` out: checked on its own.
        XCTAssertEqual(line(skin, "hd/4x/main.png")?.shownDetail, "not a PNG picture")
        XCTAssertNil(skin.hd)
    }

    func testTwoFilesWithTheVariantPathAreUnreadable() throws {
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let png = png(width: 80, height: 40)
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        // The same path in two cases: the source throws ambiguous, the line says so, no candidate.
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png, "HD/4X/MAIN.PNG": png])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "two files have this name"))
        XCTAssertNil(skin.hd)
    }

    func testTheQualityWordsInReport() throws {
        // All four quality words on provided lines: every variant's PNG is in the skin at its
        // logical size times the density, and the logical sizes are the stand-ins' own (volume
        // 68×433, posbar 307×10, shufrep 92×85) beside the custom 20×10 MAIN.BMP.
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {
          "main.bmp": {"logical_size": [20, 10], "variants": {
            "4": {"path": "hd/4x/main.png", "quality": "redrawn"}}},
          "volume.bmp": {"logical_size": [68, 433], "variants": {
            "4": {"path": "hd/4x/volume.png", "quality": "upscaled"}}},
          "posbar.bmp": {"logical_size": [307, 10], "variants": {
            "4": {"path": "hd/4x/posbar.png", "quality": "mixed"}}},
          "shufrep.bmp": {"logical_size": [92, 85], "variants": {
            "4": {"path": "hd/4x/shufrep.png", "quality": "unknown"}}}}}
        """#
        let skin = try parse(["MAIN.BMP": ClassicSkinWriter.bmp(main),
                              "TUNEMENDER-HD.JSON": manifest(text),
                              "hd/4x/main.png": png(width: 80, height: 40),
                              "hd/4x/volume.png": png(width: 272, height: 1732),
                              "hd/4x/posbar.png": png(width: 1228, height: 40),
                              "hd/4x/shufrep.png": png(width: 368, height: 340)])
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .provided,
                                              detail: "MAIN.BMP at 4\u{00D7}, redrawn"))
        XCTAssertEqual(line(skin, "hd/4x/volume.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/volume.png", status: .provided,
                                              detail: "VOLUME.BMP at 4\u{00D7}, enlarged"))
        XCTAssertEqual(line(skin, "hd/4x/posbar.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/posbar.png", status: .provided,
                                              detail: "POSBAR.BMP at 4\u{00D7}, partly redrawn"))
        XCTAssertEqual(line(skin, "hd/4x/shufrep.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/shufrep.png", status: .provided,
                                              detail: "SHUFREP.BMP at 4\u{00D7}"))
        // The shown texts carry the same words through L.
        XCTAssertEqual(line(skin, "hd/4x/volume.png")?.shownDetail, "VOLUME.BMP at 4\u{00D7}, enlarged")
        XCTAssertEqual(line(skin, "hd/4x/shufrep.png")?.shownDetail, "SHUFREP.BMP at 4\u{00D7}")
        // One candidate per sheet, four sheets.
        XCTAssertEqual(skin.hd?.candidates[.main]?.first?.quality, .redrawn)
        XCTAssertEqual(skin.hd?.candidates.count, 4)
        XCTAssertEqual(skin.hd?.largestDensity, 4)
    }

    // MARK: A5 — the sources

    func testAManifestInAFolderSourceIsRead() throws {
        // The same skin as a folder: the round trip gives the same candidates.
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        try ClassicSkinWriter.bmp(main).write(to: root.appendingPathComponent("MAIN.BMP"))
        let hdFolder = root.appendingPathComponent("hd/4x", isDirectory: true)
        try FileManager.default.createDirectory(at: hdFolder, withIntermediateDirectories: true)
        try manifest(text).write(to: root.appendingPathComponent("TUNEMENDER-HD.JSON"))
        try png(width: 80, height: 40).write(to: hdFolder.appendingPathComponent("main.png"))

        let folder = try ClassicFolder(folder: root)
        let skin = try ClassicSkin.parse(folder)
        XCTAssertEqual(skin.hd?.candidates[.main]?.count, 1)
        XCTAssertEqual(skin.hd?.candidates[.main]?.first?.path, "hd/4x/main.png")
        XCTAssertEqual(line(skin, "hd/4x/main.png")?.detail, "MAIN.BMP at 4\u{00D7}")
        // The round trip of A8: the folder packed by the writer and read back as an archive gives
        // the same candidates, status and report lines.
        let packed = try ClassicSkin.parse(try ClassicArchive(data: ClassicSkinWriter.zip(folder.files)))
        XCTAssertEqual(packed.hd, skin.hd)
        XCTAssertEqual(packed.report.status, skin.report.status)
        XCTAssertEqual(packed.report.lines, skin.report.lines)
        XCTAssertEqual(packed.report.lines.map(\.shownDetail), skin.report.lines.map(\.shownDetail))
    }

    func testACRCErrorInAnHDEntryIsALineAndTheSkinLoads() throws {
        // The archive: MAIN.BMP, the manifest and the PNG; the central directory's CRC of the PNG
        // is broken. The skin loads, the variant is one unreadable line ("damaged in the archive"),
        // and no candidate is left.
        let main = ClassicBitmap(width: 20, height: 10, pixels: [UInt8](repeating: 0, count: 4 * 20 * 10))
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let data = ClassicSkinWriter.zip([
            (name: "MAIN.BMP", data: ClassicSkinWriter.bmp(main)),
            (name: "TUNEMENDER-HD.JSON", data: manifest(text)),
            (name: "hd/4x/main.png", data: png(width: 80, height: 40)),
        ])
        let broken = corruptingCentralCRC(of: data, named: "hd/4x/main.png")
        let skin = try ClassicSkin.parse(try ClassicArchive(data: broken))
        XCTAssertEqual(line(skin, "hd/4x/main.png"),
                       ClassicSkinReport.Line(resource: "hd/4x/main.png", status: .invalid,
                                              detail: "\(ClassicArchiveError.badChecksum("MAIN.PNG"))",
                                              shownDetail: "damaged in the archive"))
        XCTAssertEqual(line(skin, "hd/4x/main.png")?.shownDetail, "damaged in the archive")
        XCTAssertNil(skin.hd)
        // The skin loads: MAIN.BMP is provided and the status is the one without HD pictures.
        XCTAssertEqual(line(skin, "MAIN.BMP")?.status, .provided)
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
    }

    func testACRCErrorInTheManifestItselfIsALineAndTheSkinLoads() throws {
        // The same, with the manifest's central CRC broken: step 3's source error is one line.
        let text = #"""
        {"version": 2, "assets": {"main.bmp": {"logical_size": [20, 10], "variants": {
          "4": {"path": "hd/4x/main.png"}}}}}
        """#
        let data = ClassicSkinWriter.zip([
            (name: "MAIN.BMP", data: sheet(.main)),
            (name: "TUNEMENDER-HD.JSON", data: manifest(text)),
            (name: "hd/4x/main.png", data: png(width: 1100, height: 464)),
        ])
        let broken = corruptingCentralCRC(of: data, named: "TUNEMENDER-HD.JSON")
        let skin = try ClassicSkin.parse(try ClassicArchive(data: broken))
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName)?.status, .invalid)
        XCTAssertEqual(line(skin, ClassicSkinPath.manifestName)?.shownDetail, "damaged in the archive")
        XCTAssertNil(skin.hd)
        XCTAssertEqual(skin.report.status, .compatibleWithFallback)
    }

    // MARK: A5 — withStandIns

    func testACompletedSheetKeepsItsCandidate() throws {
        // PLAYPAUS at 42 × 9 (too short for its sprites: the stand-in completes it to the standard
        // size). Its candidate covers the BMP's area and is kept.
        let playpaus = ClassicBitmap(width: 42, height: 9, pixels: [UInt8](repeating: 0, count: 4 * 42 * 9))
        let text = #"""
        {"version": 2, "assets": {"playpaus.bmp": {"logical_size": [42, 9], "variants": {
          "4": {"path": "hd/4x/playpaus.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text),
                              "PLAYPAUS.BMP": ClassicSkinWriter.bmp(playpaus),
                              "hd/4x/playpaus.png": png(width: 168, height: 36)])
        // The candidate is there before the stand-ins: the sheet decoded from its own BMP.
        XCTAssertEqual(skin.hd?.candidates[.playpaus]?.count, 1)

        let filled = skin.withStandIns()
        // The sheet is completed to the stand-in's size.
        let standard = ClassicStandIn.standardSize(of: .playpaus)
        XCTAssertEqual(filled.sheets[.playpaus]?.width, standard.width)
        XCTAssertEqual(filled.sheets[.playpaus]?.height, standard.height)
        // The candidate is kept, as it was.
        XCTAssertEqual(filled.hd?.candidates[.playpaus]?.count, 1)
        XCTAssertEqual(filled.hd?.candidates[.playpaus]?.first, skin.hd?.candidates[.playpaus]?.first)
        XCTAssertEqual(filled.hd?.candidates[.playpaus]?.first?.logicalWidth, 42)
        XCTAssertEqual(filled.hd?.candidates[.playpaus]?.first?.logicalHeight, 9)
        XCTAssertEqual(filled.hd?.candidates[.playpaus]?.first?.density, 4)
        XCTAssertEqual(filled.hd?.version, 2)
        // The other sheets are stand-ins: they never had candidates.
        XCTAssertEqual(filled.hd?.candidates.count, 1)
    }

    func testBalanceFromVolumeGetsVolumeCandidates() throws {
        // A skin without BALANCE.BMP and with a small VOLUME.BMP (16 × 16) whose 2× picture is in
        // the manifest. BALANCE is taken from VOLUME and completed; it gets VOLUME's candidates,
        // and VOLUME keeps its own.
        let volume = ClassicBitmap(width: 16, height: 16, pixels: [UInt8](repeating: 0, count: 4 * 16 * 16))
        let text = #"""
        {"version": 2, "assets": {"volume.bmp": {"logical_size": [16, 16], "variants": {
          "2": {"path": "hd/2x/volume.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text),
                              "VOLUME.BMP": ClassicSkinWriter.bmp(volume),
                              "hd/2x/volume.png": png(width: 32, height: 32)],
                             omitting: [.balance])
        XCTAssertEqual(skin.hd?.candidates[.volume]?.count, 1)
        XCTAssertNil(skin.hd?.candidates[.balance])

        let filled = skin.withStandIns()
        // BALANCE is the stand-in's balance completed over the small volume: its size is the
        // standard one, and it carries VOLUME's candidate.
        let balanceSize = ClassicStandIn.standardSize(of: .balance)
        XCTAssertEqual(filled.sheets[.balance]?.width, balanceSize.width)
        XCTAssertEqual(filled.sheets[.balance]?.height, balanceSize.height)
        XCTAssertEqual(filled.hd?.candidates[.balance]?.count, 1)
        XCTAssertEqual(filled.hd?.candidates[.balance]?.first, skin.hd?.candidates[.volume]?.first)
        // VOLUME is completed too and keeps its own candidate.
        XCTAssertEqual(filled.hd?.candidates[.volume]?.count, 1)
        XCTAssertEqual(filled.hd?.candidates.count, 2)
    }

    func testANumberSheetKeepsItsOwnCandidate() throws {
        // NUMBERS is present with a candidate, NUMS_EX is not: the digits rule leaves both alone
        // and each keeps its own.
        let numbers = ClassicBitmap(width: 99, height: 13,
                                    pixels: [UInt8](repeating: 0, count: 4 * 99 * 13))
        let text = #"""
        {"version": 2, "assets": {"numbers.bmp": {"logical_size": [99, 13], "variants": {
          "4": {"path": "hd/4x/numbers.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text),
                              "NUMBERS.BMP": ClassicSkinWriter.bmp(numbers),
                              "hd/4x/numbers.png": png(width: 396, height: 52)])
        XCTAssertEqual(skin.hd?.candidates[.numbers]?.count, 1)
        let filled = skin.withStandIns()
        XCTAssertEqual(filled.hd?.candidates[.numbers]?.count, 1)
        XCTAssertNil(filled.hd?.candidates[.numsEx])
        XCTAssertEqual(filled.hd?.candidates.count, 1)
    }

    func testNoCandidateLeftGivesNoHDPictures() throws {
        // Every asset names no sheet or a sheet the stand-in replaces: no candidate anywhere,
        // `hd` nil from the parse, and nil after the stand-ins too.
        let text = #"""
        {"version": 2, "assets": {
          "mb.bmp": {"logical_size": [30, 14], "variants": {"4": {"path": "hd/4x/mb.png"}}},
          "monoster.bmp": {"logical_size": [58, 24], "variants": {
            "4": {"path": "hd/4x/monoster.png"}}}}}
        """#
        let skin = try parse(["TUNEMENDER-HD.JSON": manifest(text)], omitting: [.monoster])
        XCTAssertNil(skin.hd)
        XCTAssertNil(skin.withStandIns().hd)
    }

    // MARK: A small PNG writer (as ClassicPNGTests' PNGBuilder, reduced to what the HD tests
    // need): one RGBA8 picture, stored deflate blocks, the zlib header, the Adler-32 and the
    // CRC-32 of every chunk.

    /// An RGBA8 PNG of exactly `width` × `height`, every pixel transparent black.
    private func png(width: Int, height: Int) -> Data {
        var out = [UInt8](repeating: 0, count: 0)
        out.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = [UInt8]()
        appendBE32(&ihdr, UInt32(width))
        appendBE32(&ihdr, UInt32(height))
        ihdr.append(8)   // depth
        ihdr.append(6)   // colour type 6: truecolour with alpha
        ihdr.append(0)   // compression: deflate
        ihdr.append(0)   // filter: adaptive
        ihdr.append(0)   // interlace: none
        out.append(contentsOf: chunk("IHDR", ihdr))
        // The image: one filter byte (0: none) per row, then width × 4 zero bytes.
        var raw = [UInt8]()
        raw.reserveCapacity(height * (1 + width * 4))
        for _ in 0 ..< height {
            raw.append(0)
            raw.append(contentsOf: [UInt8](repeating: 0, count: width * 4))
        }
        out.append(contentsOf: chunk("IDAT", zlib(raw)))
        out.append(contentsOf: chunk("IEND", []))
        return Data(out)
    }

    /// A zlib stream: the header 0x78 0x9C, the bytes in stored deflate blocks (at most 65 535
    /// each, the last one final), then the Adler-32, big-endian.
    private func zlib(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x9C]
        var start = 0
        while true {
            let end = min(start + 65_535, raw.count)
            let final = end == raw.count
            let len = UInt16(truncatingIfNeeded: end - start)
            out.append(final ? 0x01 : 0x00)
            out.append(UInt8(truncatingIfNeeded: len))
            out.append(UInt8(truncatingIfNeeded: len >> 8))
            out.append(UInt8(truncatingIfNeeded: ~len))
            out.append(UInt8(truncatingIfNeeded: (~len) >> 8))
            out.append(contentsOf: raw[start ..< end])
            start = end
            if final { break }
        }
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in raw {
            a = (a + UInt32(byte)) % 65_521
            b = (b + a) % 65_521
        }
        let adler = (b << 16) | a
        out.append(UInt8(truncatingIfNeeded: adler >> 24))
        out.append(UInt8(truncatingIfNeeded: adler >> 16))
        out.append(UInt8(truncatingIfNeeded: adler >> 8))
        out.append(UInt8(truncatingIfNeeded: adler))
        return out
    }

    /// One chunk: the length, the type, the data, then the CRC-32 over the type and the data.
    /// Every multi-byte integer of a PNG is big-endian (the deflate blocks and the Adler-32 of
    /// `zlib` follow their own specs: LEN/NLEN little-endian, the Adler-32 big-endian).
    private func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        appendBE32(&out, UInt32(data.count))
        let typeBytes = [UInt8](type.utf8)
        out.append(contentsOf: typeBytes)
        out.append(contentsOf: data)
        appendBE32(&out, crc32(typeBytes + data))
        return out
    }

    private func appendBE32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8(truncatingIfNeeded: value >> 24))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value))
    }

    /// The standard reflected CRC-32, the polynomial 0xEDB88320 (the same as `ClassicArchive`'s).
    private func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = Self.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static let crcTable: [UInt32] = {
        (0 ..< 256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0 ..< 8 {
                value = (value & 1) == 1 ? 0xEDB88320 ^ (value >> 1) : value >> 1
            }
            return value
        }
    }()

    /// The bytes of an archive written by `ClassicSkinWriter.zip` whose central directory's CRC of
    /// the entry `named` is wrong (the reader checks the central directory's, not the local one).
    private func corruptingCentralCRC(of data: Data, named: String) -> Data {
        var bytes = [UInt8](data)
        let nameBytes = [UInt8](named.utf8)
        var index = 0
        while index + 46 <= bytes.count {
            // The central directory signature 0x02014b50, little-endian.
            if bytes[index] == 0x50, bytes[index + 1] == 0x4B, bytes[index + 2] == 0x01,
               bytes[index + 3] == 0x02 {
                let nameLength = Int(bytes[index + 28]) | (Int(bytes[index + 29]) << 8)
                if index + 46 + nameLength <= bytes.count,
                   Array(bytes[(index + 46)..<(index + 46 + nameLength)]) == nameBytes {
                    // The CRC-32 at the header's +16: a value the picture does not carry.
                    bytes[index + 16] = 0xDE
                    bytes[index + 17] = 0xAD
                    bytes[index + 18] = 0xBE
                    bytes[index + 19] = 0xEF
                    return Data(bytes)
                }
            }
            index += 1
        }
        XCTFail("the archive has no central directory entry named \(named)")
        return data
    }
}