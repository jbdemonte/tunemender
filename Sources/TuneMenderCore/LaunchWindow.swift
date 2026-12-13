import Foundation

public enum LaunchWindow: String, Sendable {
    case main, miniPlayer

    public static func load(_ defaults: UserDefaults) -> Self? {
        defaults.string(forKey: "launchWindow").flatMap(Self.init(rawValue:))
    }

    public func save(_ defaults: UserDefaults) {
        defaults.set(rawValue, forKey: "launchWindow")
    }
}
