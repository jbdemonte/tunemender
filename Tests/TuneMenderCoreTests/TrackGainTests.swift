import XCTest
import Foundation
@testable import TuneMenderCore

final class TrackGainTests: XCTestCase {
    private func assertDecibels(_ properties: [String: String], _ expected: Double,
                                accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        guard let decibels = TrackGain.decibels(from: properties) else {
            return XCTFail("no correction in \(properties)", file: file, line: line)
        }
        XCTAssertEqual(decibels, expected, accuracy: accuracy, file: file, line: line)
    }

    // MARK: ReplayGain

    func testReplayGainForms() {
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "-7.25 dB"], -7.25)
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "+1.3dB"], 1.3)
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "-6,5"], -6.5)
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "  -6.5  "], -6.5)
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "2 DB"], 2)
    }

    // MARK: R128

    func testR128IsBroughtToTheReplayGainReference() {
        assertDecibels(["R128_TRACK_GAIN": "-1280"], 0)
        assertDecibels(["R128_TRACK_GAIN": "0"], 5)
        assertDecibels(["R128_TRACK_GAIN": "-256"], 4)
    }

    // MARK: iTunNORM

    func testITunNormTakesTheLoudestOfTheTwoChannels() {
        assertDecibels(["ITUNNORM": "00000A8C 00000B10 0000C2EC 0000C2EC 00000000 00000000 00000000 00000000 00000000 00000000"],
                       -4.52, accuracy: 0.1)
        assertDecibels(["COMMENT:ITUNNORM": "000003E8 000003E8"], 0)
        assertDecibels(["ITUNNORM": "00000B10 00000A8C"], -4.52, accuracy: 0.1)
    }

    func testITunNormKeyIsFoundWhateverItsCase() {
        assertDecibels(["comment:itunnorm": "000003E8 000003E8 00000000"], 0)
        assertDecibels(["itunnorm": "000003E8 000003E8 00000000"], 0)
    }

    // MARK: Which tag wins

    func testReplayGainComesBeforeR128AndITunNorm() {
        let all = ["REPLAYGAIN_TRACK_GAIN": "-7.25 dB",
                   "R128_TRACK_GAIN": "-1280",
                   "ITUNNORM": "00000A8C 00000B10"]
        assertDecibels(all, -7.25)

        var withoutReplayGain = all
        withoutReplayGain["REPLAYGAIN_TRACK_GAIN"] = nil
        assertDecibels(withoutReplayGain, 0)

        var onlyITunNorm = withoutReplayGain
        onlyITunNorm["R128_TRACK_GAIN"] = nil
        assertDecibels(onlyITunNorm, -4.52, accuracy: 0.1)
    }

    func testKeysAreComparedWithoutCase() {
        assertDecibels(["replaygain_track_gain": "-3 dB"], -3)
        assertDecibels(["r128_track_gain": "-1280"], 0)
    }

    // MARK: What cannot be read

    func testUnreadableValuesGiveNothing() {
        XCTAssertNil(TrackGain.decibels(from: [:]))
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": ""]))
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": "loud"]))
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": "12 LUFS"]))
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": "dB"]))
        XCTAssertNil(TrackGain.decibels(from: ["R128_TRACK_GAIN": "12.5"]))
        XCTAssertNil(TrackGain.decibels(from: ["R128_TRACK_GAIN": "seven"]))
        XCTAssertNil(TrackGain.decibels(from: ["ITUNNORM": "not hex"]))
        XCTAssertNil(TrackGain.decibels(from: ["ITUNNORM": "00000A8C"]))
        XCTAssertNil(TrackGain.decibels(from: ["ITUNNORM": "00000A8C 00000B1"]))
        XCTAssertNil(TrackGain.decibels(from: ["ITUNNORM": "00000000 00000000"]))
    }

    func testAbsurdCorrectionsAreIgnored() {
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": "31 dB"]))
        XCTAssertNil(TrackGain.decibels(from: ["REPLAYGAIN_TRACK_GAIN": "-31"]))
        XCTAssertNil(TrackGain.decibels(from: ["R128_TRACK_GAIN": "7000"]))
        XCTAssertNil(TrackGain.decibels(from: ["ITUNNORM": "FFFFFFFF FFFFFFFF"]))
        // The bounds themselves are kept.
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "-30 dB"], -30)
        assertDecibels(["REPLAYGAIN_TRACK_GAIN": "+30 dB"], 30)
    }

    // MARK: The factor

    func testFactorIsACappedAttenuation() {
        XCTAssertEqual(TrackGain.factor(decibels: 0), 1, accuracy: 1e-6)
        XCTAssertEqual(TrackGain.factor(decibels: -6.02), 0.5, accuracy: 0.01)
        XCTAssertEqual(TrackGain.factor(decibels: 3), 1, accuracy: 1e-6)
        XCTAssertEqual(TrackGain.factor(decibels: -40), 0.1, accuracy: 1e-6)
    }

    func testAFileThatCannotBeReadPlaysAtFullVolume() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(TrackGain.factor(of: missing), 1)
    }
}
