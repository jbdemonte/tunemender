import Foundation
import XCTest
@testable import TuneMenderCore

// Stage 6 of tasks/084 (B3): the report's JSON with the "in_use" object, and the guarantee that a
// report without one serialises to exactly the bytes the report JSON has always had.
//
// The expected values below are the ones the fixtures state by hand — no value is read back from
// the code under test.
final class ClassicHDInUseTests: XCTestCase {

    // MARK: The fixtures

    private func report() -> ClassicSkinReport {
        ClassicSkinReport(lines: [
            ClassicSkinReport.Line(resource: "MAIN.BMP", status: .provided, detail: ""),
            ClassicSkinReport.Line(resource: "TITLEBAR.BMP", status: .missing, detail: ""),
        ], status: .compatibleWithFallback)
    }

    /// The costs the IHDR alone gives for an RGBA8 picture, as in ClassicHDPreparationTests: the
    /// stride is width × 4, the inflated size is height × (1 + stride), the decoded size is
    /// 4 × width × height.
    private func pngInfo(width: Int, height: Int) -> ClassicPNGInfo {
        let stride = width * 4
        return ClassicPNGInfo(width: width, height: height, colourType: 6, depth: 8,
                              inflatedBytes: height * (1 + stride),
                              decodedBytes: 4 * width * height)
    }

    private func candidate(density: Int, path: String, logicalWidth: Int, logicalHeight: Int)
        -> ClassicHDCandidate {
        return ClassicHDCandidate(density: density, path: path, logicalWidth: logicalWidth,
                                  logicalHeight: logicalHeight, quality: .unknown,
                                  info: pngInfo(width: logicalWidth * density,
                                                height: logicalHeight * density),
                                  png: Data())
    }

    /// Two choices: MAIN got a picture at 4 from "hd/4x/main.png" after a failure at 2; TITLEBAR
    /// got no picture at all, after two failures.
    private func inUse() -> ClassicHDInUse {
        return ClassicHDInUse(
            asked: 4.0, wanted: 4, composed: 4, budgetLimited: false,
            choices: [
                ClassicHDChoice(
                    sheet: .main,
                    used: candidate(density: 4, path: "hd/4x/main.png",
                                    logicalWidth: 275, logicalHeight: 116),
                    failures: [
                        ClassicHDFailure(path: "hd/2x/main.png", density: 2,
                                         detail: "too large for the budget",
                                         shownDetail: "trop grand pour le budget"),
                    ]),
                ClassicHDChoice(
                    sheet: .titlebar, used: nil,
                    failures: [
                        ClassicHDFailure(path: "hd/4x/titlebar.png", density: 4,
                                         detail: "not a PNG", shownDetail: "pas un PNG"),
                        ClassicHDFailure(path: "hd/1x/titlebar.png", density: 1,
                                         detail: "missing from the manifest",
                                         shownDetail: "absent du manifeste"),
                    ]),
            ])
    }

    // MARK: Without "in_use"

    func testJSONWithNoInUseIsTheSameBytesAsThePlainReport() throws {
        // The bytes the report JSON wrote before stage 6, by hand: sorted keys, pretty-printed.
        let report = self.report()
        func expected(id: String) -> String {
            """
            {
              "format" : "classic",
              "id" : \(id),
              "resources" : [
                {
                  "detail" : "",
                  "name" : "MAIN.BMP",
                  "status" : "provided"
                },
                {
                  "detail" : "",
                  "name" : "TITLEBAR.BMP",
                  "status" : "missing"
                }
              ],
              "status" : "compatibleWithFallback",
              "version" : 2
            }
            """
        }
        let plain = report.json(id: "0123456789abcdef.wsz")
        let shared = report.json(id: "0123456789abcdef.wsz", inUse: nil)
        XCTAssertEqual(String(decoding: plain, as: UTF8.self), expected(id: "\"0123456789abcdef.wsz\""))
        XCTAssertEqual(plain, shared, "byte for byte: no new key when there is nothing to say")

        // And with no id at all.
        XCTAssertEqual(String(decoding: report.json(id: nil, inUse: nil), as: UTF8.self), expected(id: "null"))
        XCTAssertEqual(report.json(id: nil), report.json(id: nil, inUse: nil))

        // The object itself carries no "in_use" key.
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: shared) as? [String: Any])
        XCTAssertNil(object["in_use"])
        XCTAssertEqual(object["format"] as? String, "classic")
        XCTAssertEqual(object["version"] as? Int, ClassicSkin.readerVersion)
    }

    // MARK: With "in_use"

    func testJSONWithInUseHoldsEveryKeyAndValue() throws {
        let report = self.report()
        let data = report.json(id: "0123456789abcdef.wsz", inUse: self.inUse())
        XCTAssertFalse(data.isEmpty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        // The report's own keys are untouched.
        XCTAssertEqual(object["format"] as? String, "classic")
        XCTAssertEqual(object["version"] as? Int, ClassicSkin.readerVersion)
        XCTAssertEqual(object["id"] as? String, "0123456789abcdef.wsz")
        XCTAssertEqual(object["status"] as? String, "compatibleWithFallback")
        let resources = try XCTUnwrap(object["resources"] as? [[String: Any]])
        XCTAssertEqual(resources.count, 2)

        // The "in_use" object.
        let inUse = try XCTUnwrap(object["in_use"] as? [String: Any])
        XCTAssertEqual(inUse["asked"] as? Double, 4.0)
        XCTAssertEqual(inUse["wanted"] as? Int, 4)
        XCTAssertEqual(inUse["composed"] as? Int, 4)
        XCTAssertEqual(inUse["budget_limited"] as? Bool, false)

        let sheets = try XCTUnwrap(inUse["sheets"] as? [[String: Any]])
        XCTAssertEqual(sheets.count, 2, "the sheets follow the choices' order")

        // MAIN: a picture used at 4, one failure tried before it.
        let main = try XCTUnwrap(sheets.first)
        XCTAssertEqual(main["name"] as? String, "MAIN.BMP")
        XCTAssertEqual(main["used_path"] as? String, "hd/4x/main.png")
        XCTAssertEqual(main["used_density"] as? Int, 4)
        let mainFailures = try XCTUnwrap(main["failures"] as? [[String: Any]])
        XCTAssertEqual(mainFailures.count, 1)
        XCTAssertEqual(mainFailures[0]["path"] as? String, "hd/2x/main.png")
        XCTAssertEqual(mainFailures[0]["density"] as? Int, 2)
        XCTAssertEqual(mainFailures[0]["detail"] as? String, "too large for the budget",
                       "the English detail, like the resources'")

        // TITLEBAR: no picture used — both nulls are JSON nulls — and two failures.
        let titlebar = try XCTUnwrap(sheets[1])
        XCTAssertEqual(titlebar["name"] as? String, "TITLEBAR.BMP")
        let usedPath = try XCTUnwrap(titlebar["used_path"], "the key is there")
        XCTAssertTrue(usedPath is NSNull)
        let usedDensity = try XCTUnwrap(titlebar["used_density"], "the key is there")
        XCTAssertTrue(usedDensity is NSNull)
        let titlebarFailures = try XCTUnwrap(titlebar["failures"] as? [[String: Any]])
        XCTAssertEqual(titlebarFailures.count, 2)
        XCTAssertEqual(titlebarFailures[0]["path"] as? String, "hd/4x/titlebar.png")
        XCTAssertEqual(titlebarFailures[0]["density"] as? Int, 4)
        XCTAssertEqual(titlebarFailures[0]["detail"] as? String, "not a PNG")
        XCTAssertEqual(titlebarFailures[1]["path"] as? String, "hd/1x/titlebar.png")
        XCTAssertEqual(titlebarFailures[1]["density"] as? Int, 1)
        XCTAssertEqual(titlebarFailures[1]["detail"] as? String, "missing from the manifest")
    }

    func testJSONWithAnEmptyInUseStillCarriesTheKey() throws {
        // An empty choice list is not the same as no "in_use" at all: the key stays, with empty
        // sheets.
        let empty = ClassicHDInUse(asked: 1.0, wanted: 1, composed: 1, budgetLimited: false,
                                   choices: [])
        let data = self.report().json(id: nil, inUse: empty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let inUse = try XCTUnwrap(object["in_use"] as? [String: Any])
        XCTAssertEqual(inUse["asked"] as? Double, 1.0)
        XCTAssertEqual(inUse["wanted"] as? Int, 1)
        XCTAssertEqual(inUse["composed"] as? Int, 1)
        XCTAssertEqual(inUse["budget_limited"] as? Bool, false)
        let sheets = try XCTUnwrap(inUse["sheets"] as? [[String: Any]])
        XCTAssertTrue(sheets.isEmpty)
        let id = try XCTUnwrap(object["id"], "the id key is there")
        XCTAssertTrue(id is NSNull)
    }
}