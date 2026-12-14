import XCTest
@testable import TuneMenderCore

final class UpdatePolicyTests: XCTestCase {
    private let releases = "https://github.com/example/downloads/releases"
    private var configuration: [String: Any] {
        ["TMUpdateMode": "public", "SUFeedURL": releases + "/latest/download/appcast.xml",
         "SUPublicEDKey": Data(repeating: 1, count: 32).base64EncodedString(), "CFBundleVersion": "181",
         "SURequireSignedFeed": true, "SURequireFeedBundleIdentifier": true, "SUVerifyUpdateBeforeExtraction": true,
         "SUSignedFeedFailureExpirationInterval": 0, "SUEnableAutomaticChecks": false,
         "SUAutomaticallyUpdate": false, "SUAllowsAutomaticUpdates": false]
    }

    func testUnconfiguredAndPartialBuildsStayOffline() throws {
        XCTAssertNil(UpdatePolicy(info: [:]))
        for key in configuration.keys {
            var broken = configuration
            broken.removeValue(forKey: key)
            XCTAssertNil(UpdatePolicy(info: broken), key)
        }
        for url in ["http://github.com/example/downloads/releases/latest/download/appcast.xml",
                    "https://github.com/a.xml", "https://example.org/appcast.xml",
                    releases + "/latest/download/appcast.xml?token=forbidden",
                    releases + "/download/v1/appcast.xml"] {
            var broken = configuration
            broken["SUFeedURL"] = url
            XCTAssertNil(UpdatePolicy(info: broken))
        }
    }

    func testBuildNumberArchiveOriginAndSystemVersion() throws {
        let policy = try XCTUnwrap(UpdatePolicy(info: configuration))
        func accepts(_ version: String = "182", minimum: String = "14.1", origin: String? = nil) -> Bool {
            policy.accepts(version: version, archive: URL(string: (origin ?? releases) + "/download/v1/A.zip"),
                           minimumSystem: minimum, running: OperatingSystemVersion(majorVersion: 14, minorVersion: 1, patchVersion: 1))
        }
        XCTAssertTrue(accepts())
        for version in ["181", "0", "180", "+182", "0182", "18446744073709551615", "2.0"] {
            XCTAssertFalse(accepts(version))
        }
        for os in ["14.1.2", "14.2", "15", "14.a", "14.-1"] { XCTAssertFalse(accepts(minimum: os)) }
        XCTAssertFalse(accepts(origin: "https://github.com/a/b/releases"))
        XCTAssertFalse(accepts(origin: "http://127.0.0.1:8000"))
    }

    func testLocalFeedRequiresExplicitTestBuildAndMatchingPort() throws {
        var local = configuration
        local["TMUpdateMode"] = "local"
        local["SUFeedURL"] = "http://127.0.0.1:8000/appcast.xml"
        XCTAssertNil(UpdatePolicy(info: local))
        let policy = try XCTUnwrap(UpdatePolicy(info: local, allowLocal: true))
        XCTAssertTrue(policy.accepts(version: "182", archive: URL(string: "http://127.0.0.1:8000/A.zip"), minimumSystem: "14"))
        XCTAssertFalse(policy.accepts(version: "182", archive: URL(string: "http://127.0.0.1:8001/A.zip"), minimumSystem: "14"))
    }
}
