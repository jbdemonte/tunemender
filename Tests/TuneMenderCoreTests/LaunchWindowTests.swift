import XCTest
import TuneMenderCore

final class LaunchWindowTests: XCTestCase {
    func testChoice() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(LaunchWindow.load(defaults))
        defaults.set("other", forKey: "launchWindow")
        XCTAssertNil(LaunchWindow.load(defaults))
        for mode in [LaunchWindow.miniPlayer, .main] {
            mode.save(defaults)
            XCTAssertEqual(LaunchWindow.load(defaults), mode)
            XCTAssertEqual(defaults.string(forKey: "launchWindow"), mode.rawValue)
        }
    }
}
