import Foundation
import XCTest
@testable import TuneMenderCore

/// tasks/084 A8's prototype tests: they run when `TUNEMENDER_HD_PROTOTYPE` names the prototype
/// `.wsz` (`Classic-Blue-Slate-HD.wsz` — manifest v1, `resource_scale` 4, fourteen sheets at 4×
/// plus mb.bmp, TITLEBAR.PNG and TEXT.PNG redrawn and the rest exact 4× enlargements; the file is
/// not in the repo). Skipped, the way `ClassicCorpusTests` skips without
/// `TUNEMENDER_CLASSIC_CORPUS`, when the variable is unset or empty.
///
/// The fixture `Fixtures/hd-prototype-report-before-084.txt` was recorded before stage 2, from
/// dadf292, by the old reader (A8: "the lead records two references with the code as it is").
/// Two kinds of its lines are excluded from the comparison, as A8 asks and as documented in
/// `testTheClassicLinesMatchTheFixtureRecordedBeforeStage2`: `TUNEMENDER-HD.JSON | ignored` (the
/// old reader listed the manifest as an ignored file; the new reader knows the name and gives it
/// the manifest's own provided HD line instead) and the flattened PNGs' `| ignored |` lines (the
/// old reader flattened `hd/4x/*.png` into ignored files; the new reader leaves the HD files out
/// of the flat table, so they must not appear at all, which the test checks). The first two
/// lines of the fixture, `reader 1` and `status compatible`, are headers, not report lines: the
/// reader number is the old build's (this build's is `ClassicSkin.readerVersion`, whatever the
/// lead sets it to), and the status is compared against the new report's own.
final class ClassicHDPrototypeTests: XCTestCase {

    /// The prototype's fourteen BMP sizes, in `ClassicSheet.allCases` order without NUMS_EX (the
    /// prototype has none): the manifest's logical sizes, which are the BMP sizes (PLAYPAUS is the
    /// prototype's own 42 × 9, the rest the standard sizes the fixture lists).
    private static let prototypeSizes: [(ClassicSheet, Int, Int)] = [
        (.balance, 68, 433), (.cbuttons, 136, 36), (.main, 275, 116), (.monoster, 58, 24),
        (.numbers, 99, 13), (.playpaus, 42, 9), (.pledit, 280, 186), (.eqEx, 275, 56),
        (.eqmain, 275, 315), (.posbar, 307, 10), (.shufrep, 92, 85), (.titlebar, 344, 87),
        (.volume, 68, 433), (.text, 155, 74),
    ]

    // MARK: The inputs

    /// The prototype `.wsz`, or a skip when `TUNEMENDER_HD_PROTOTYPE` is not set.
    private func prototype() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["TUNEMENDER_HD_PROTOTYPE"],
              !path.isEmpty else {
            throw XCTSkip("TUNEMENDER_HD_PROTOTYPE is not set")
        }
        return URL(fileURLWithPath: path)
    }

    /// The prototype parsed from the archive the environment variable names.
    private func parsedPrototype() throws -> ClassicSkin {
        let url = try prototype()
        return try ClassicSkin.parse(ClassicArchive(data: Data(contentsOf: url)))
    }

    /// The fixture's lines, one per entry, blank lines dropped (the file ends with a newline).
    private func fixtureLines() throws -> [String] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/hd-prototype-report-before-084.txt",
                                                  withExtension: nil), "no prototype fixture")
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.components(separatedBy: .newlines).filter { !$0.isEmpty }
    }

    // MARK: The report's two halves

    /// A report line as the fixture records it: `RESOURCE | status | detail` (the detail is the
    /// English one, empty included — the fixture's empty details leave the trailing "| ").
    private func rendered(_ line: ClassicSkinReport.Line) -> String {
        "\(line.resource) | \(line.status.rawValue) | \(line.detail)"
    }

    /// The resource part of a fixture line: what stands before the first " | ".
    private func fixtureResource(_ line: String) -> String {
        line.components(separatedBy: " | ").first ?? line
    }

    /// Whether a fixture line is one A8 excludes from the comparison: the manifest the old reader
    /// listed as an ignored file, or a flattened PNG it listed as an ignored file.
    private func excludedResource(_ resource: String) -> Bool {
        resource == ClassicSkinPath.manifestName || resource.uppercasedASCII().hasSuffix(".PNG")
    }

    /// Whether a report line is one of the HD lines (A5: the manifest's own line, the manifest's
    /// notes, the variants) rather than a Classic line.
    private func isHDLine(_ resource: String) -> Bool {
        resource == ClassicSkinPath.manifestName || ClassicSkinPath.slashified(resource).hasPrefix("hd/")
    }

    /// The HD lines the prototype's report must hold, in the report's order (A3): the manifest's
    /// own line, the note for mb.bmp (its place in the document: last, after every sheet entry;
    /// a version 1 entry is named by its valid path, hd/4x/mb.png),
    /// then the fourteen variants sheet by sheet in `ClassicSheet.allCases` order. Version 1 has
    /// no quality field, so every detail is plain "SHEET.BMP at 4×" — the redrawn TITLEBAR and
    /// TEXT are described by their pixels, not by the manifest.
    private func expectedHDLines() -> [ClassicSkinReport.Line] {
        var lines = [ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .provided,
                                            detail: "HD pictures, version 1")]
        lines.append(ClassicSkinReport.Line(resource: "hd/4x/mb.png", status: .ignored,
                                            detail: "not used by this version"))
        for (sheet, _, _) in Self.prototypeSizes {
            lines.append(ClassicSkinReport.Line(
                resource: "hd/4x/\(String(sheet.fileName.dropLast(4)).lowercasedASCII()).png",
                status: .provided, detail: "\(sheet.fileName) at 4\u{00D7}"))
        }
        return lines
    }

    // MARK: The tests

    /// A8: "14 provided candidates at 4× after `parse` (MB.BMP ignored, the prototype has no
    /// NUMS_EX)".
    func testParseKeepsFourteenCandidatesAtFour() throws {
        let skin = try parsedPrototype()

        // A5: the status is computed before the HD step and HD never changes it; `density` stays 1
        // and `hdSheets` stays empty (A6 prepares those).
        XCTAssertEqual(skin.report.status.rawValue, "compatible")
        XCTAssertEqual(skin.density, 1)
        XCTAssertTrue(skin.hdSheets.isEmpty)

        // The fourteen candidates: one per sheet the prototype has, all at 4×, none for NUMS_EX.
        let hd = try XCTUnwrap(skin.hd)
        XCTAssertEqual(hd.version, 1)
        XCTAssertEqual(hd.largestDensity, 4)
        XCTAssertEqual(hd.candidates.count, 14)
        XCTAssertNil(hd.candidates[.numsEx], "the prototype has no NUMS_EX")
        for (sheet, width, height) in Self.prototypeSizes {
            let candidates = try XCTUnwrap(hd.candidates[sheet], "\(sheet.fileName) has no candidate")
            XCTAssertEqual(candidates.count, 1)
            let candidate = candidates[0]
            XCTAssertEqual(candidate.density, 4)
            XCTAssertEqual(candidate.path, "hd/4x/\(String(sheet.fileName.dropLast(4)).lowercasedASCII()).png")
            XCTAssertEqual(candidate.logicalWidth, width)
            XCTAssertEqual(candidate.logicalHeight, height)
            XCTAssertEqual(candidate.quality, .unknown, "version 1 has no quality field")
            XCTAssertEqual(candidate.info.width, width * 4)
            XCTAssertEqual(candidate.info.height, height * 4)
            XCTAssertFalse(candidate.png.isEmpty)
        }

        // MB.BMP: an ignored Classic line (it is one of the unused bitmaps) and the manifest's
        // note for the mb.bmp asset; NUMS_EX is the alias of NUMBERS, as the fixture records.
        XCTAssertEqual(skin.report.lines.first { $0.resource == "MB.BMP" },
                       ClassicSkinReport.Line(resource: "MB.BMP", status: .ignored,
                                              detail: "not used by this version"))
        XCTAssertEqual(skin.report.lines.first { $0.resource == "NUMS_EX.BMP" },
                       ClassicSkinReport.Line(resource: "NUMS_EX.BMP", status: .alias,
                                              detail: "NUMBERS.BMP"))

        // The HD lines, last in the report, exactly the ones above.
        let hdLines = skin.report.lines.filter { isHDLine($0.resource) }
        XCTAssertEqual(hdLines.map(\.resource), expectedHDLines().map(\.resource))
        XCTAssertEqual(hdLines, expectedHDLines())
    }

    /// A8: "14 after `withStandIns()` (PLAYPAUS completed, its candidate kept)".
    func testWithStandInsCompletesPlaypausAndKeepsItsCandidate() throws {
        let skin = try parsedPrototype()
        let filled = skin.withStandIns()

        // The prototype has NUMBERS, so NUMS_EX is left absent (digitsPresent): fourteen sheets,
        // and the fourteen candidates survive (a completed sheet keeps its candidates; BALANCE is
        // present, so it keeps its own).
        XCTAssertEqual(filled.sheets.count, 14)
        XCTAssertNil(filled.sheets[.numsEx])
        XCTAssertEqual(filled.hd?.candidates.count, 14)

        // PLAYPAUS: the prototype's 42 × 9 is too short for its sprites, so the stand-in completes
        // it to the standard 48 × 9 with the skin's own sheet over its top-left corner — and the
        // candidate stays, covering the sheet it came with.
        let playpaus = try XCTUnwrap(filled.sheets[.playpaus])
        XCTAssertEqual(playpaus.width, 48)
        XCTAssertEqual(playpaus.height, 9)
        let kept = try XCTUnwrap(filled.hd?.candidates[.playpaus])
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept[0].density, 4)
        XCTAssertEqual(kept[0].path, "hd/4x/playpaus.png")
        XCTAssertEqual(kept[0].logicalWidth, 42)
        XCTAssertEqual(kept[0].logicalHeight, 9)

        // The report is kept as it is (A5: `withStandIns` does not touch it).
        XCTAssertEqual(filled.report, skin.report)
    }

    /// A8: "the Classic lines compared with the fixture recorded before stage 2". The fixture's
    /// headers and its two excluded kinds of line are dropped (the class comment says which and
    /// why); what is left must match the new reader's Classic lines in the same order, and every
    /// other line of the new report must be one of the HD lines checked above.
    func testTheClassicLinesMatchTheFixtureRecordedBeforeStage2() throws {
        let skin = try parsedPrototype()
        let fixture = try fixtureLines()

        // The headers, then the report lines to compare.
        XCTAssertEqual(fixture.first, "reader 1", "the fixture is the old reader's")
        guard fixture.count > 1 else { XCTFail("the fixture is too short"); return }
        let statusLine = fixture[1]
        XCTAssertTrue(statusLine.hasPrefix("status "), "expected a status line, got \(statusLine)")
        XCTAssertEqual(statusLine, "status \(skin.report.status.rawValue)")

        // Both excluded kinds are present in the fixture, or the exclusion would hide a mistake.
        XCTAssertTrue(fixture.contains { fixtureResource($0) == ClassicSkinPath.manifestName },
                      "the fixture has no TUNEMENDER-HD.JSON line")
        XCTAssertTrue(fixture.contains { fixtureResource($0).uppercasedASCII().hasSuffix(".PNG") },
                      "the fixture has no flattened PNG line")

        // The report part of the fixture ends at its "sheets after stand-ins" marker.
        let marker = "sheets after stand-ins 14"
        guard let markerIndex = fixture.firstIndex(of: marker) else {
            XCTFail("the fixture has no \(marker) line"); return
        }
        // The new report: the Classic lines, then the HD lines, never interleaved. The flattened
        // PNGs are gone from it (the HD files are out of the flat table), so nothing is excluded
        // on this side: its Classic part must be the fixture's lines less the excluded ones.
        let lines = skin.report.lines
        let firstHD = lines.firstIndex { isHDLine($0.resource) } ?? lines.count
        let classic = Array(lines[..<firstHD])
        let hd = Array(lines[firstHD...])
        XCTAssertFalse(classic.contains { isHDLine($0.resource) })
        XCTAssertTrue(hd.allSatisfy { isHDLine($0.resource) }, "an HD line is followed by a Classic one")
        XCTAssertFalse(lines.contains { !isHDLine($0.resource) && $0.resource.uppercasedASCII().hasSuffix(".PNG") },
                       "a flattened PNG is back among the Classic lines")
        let expected = Array(fixture[2 ..< markerIndex].filter { !excludedResource(fixtureResource($0)) })
        XCTAssertEqual(classic.map(rendered), expected)
        XCTAssertEqual(hd, expectedHDLines())

        // And the sheets after the stand-ins: the fixture's tail, line for line (NUMS_EX is left
        // absent: the prototype has NUMBERS).
        let filled = skin.withStandIns()
        XCTAssertEqual(filled.sheets.count, 14)
        let sizes = Array(fixture[(markerIndex + 1)...])
        XCTAssertEqual(sizes.count, 14)
        var renderedSizes = [String]()
        for sheet in ClassicSheet.allCases {
            guard let bitmap = filled.sheets[sheet] else { continue }
            renderedSizes.append("\(sheet.fileName) \(bitmap.width)x\(bitmap.height)")
        }
        XCTAssertEqual(renderedSizes, sizes)
    }

    /// Prepared at 4, every sheet with a candidate uses its 4× picture, nothing fails, every HD sheet
    /// is its sheet × 4, and TEXT and TITLEBAR differ from their expanded BMPs (the HD pictures
    /// really are drawn into them).
    func testPreparedAtFourEverySheetUsesFour() throws {
        let skin = try parsedPrototype().withStandIns()
        let hd = try XCTUnwrap(skin.hd)
        let density = ClassicHDDensity(asked: 4, composed: 4, budgetLimited: false, playlistArea: 0)
        let preparation = try skin.prepared(density: density)
        XCTAssertEqual(preparation.skin.density, 4)
        XCTAssertEqual(preparation.density, density)
        XCTAssertEqual(preparation.choices.count, hd.candidates.count)
        XCTAssertEqual(preparation.choices.count, 14)
        var bytes = 0
        for choice in preparation.choices {
            XCTAssertEqual(choice.used?.density, 4, "\(choice.sheet.fileName)")
            XCTAssertEqual(choice.failures, [], "\(choice.sheet.fileName)")
            let sheet = try XCTUnwrap(skin.sheets[choice.sheet])
            let picture = try XCTUnwrap(preparation.skin.hdSheets[choice.sheet])
            XCTAssertEqual(picture.width, sheet.width * 4, "\(choice.sheet.fileName)")
            XCTAssertEqual(picture.height, sheet.height * 4, "\(choice.sheet.fileName)")
            bytes += picture.pixels.count
        }
        XCTAssertEqual(preparation.preparedBytes, bytes)
        for sheet in [ClassicSheet.text, .titlebar] {
            let bmp = try XCTUnwrap(skin.sheets[sheet])
            let picture = try XCTUnwrap(preparation.skin.hdSheets[sheet])
            XCTAssertNotEqual(picture, try ClassicHD.expand(bmp, by: 4), "\(sheet.fileName)")
        }
    }
}