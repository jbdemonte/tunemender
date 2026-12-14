import Foundation

/// A feed is a build-time opt-in. The local test channel cannot contact
/// GitHub and a release cannot accept a local development feed.
public struct UpdatePolicy: Sendable {
    public let feed: URL
    public let build: Int
    public let local: Bool

    public init?(info: [String: Any], allowLocal: Bool = false) {
        guard let mode = info["TMUpdateMode"] as? String,
              mode == "public" || (allowLocal && mode == "local"),
              let source = info["SUFeedURL"] as? String, let feed = URL(string: source),
              let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let version = info["CFBundleVersion"] as? String,
              let build = Int(version), build > 0, String(build) == version,
              info["SURequireSignedFeed"] as? Bool == true,
              info["SURequireFeedBundleIdentifier"] as? Bool == true,
              info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
              info["SUSignedFeedFailureExpirationInterval"] as? Int == 0,
              info["SUEnableAutomaticChecks"] as? Bool == false,
              info["SUAutomaticallyUpdate"] as? Bool == false,
              info["SUAllowsAutomaticUpdates"] as? Bool == false else { return nil }
        local = mode == "local"
        self.feed = feed
        self.build = build
        guard allowed(feed), feed.lastPathComponent == "appcast.xml" else { return nil }
        if local {
            guard feed.path == "/appcast.xml" else { return nil }
        } else {
            guard feed.pathComponents.suffix(3) == ["latest", "download", "appcast.xml"] else { return nil }
        }
    }

    private func allowed(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        if local {
            return url.scheme == "http" && url.host == "127.0.0.1" && url.port == feed.port && url.port != nil
        }
        let parts = url.pathComponents
        return url.scheme == "https" && url.host == "github.com" && url.port == nil &&
            parts.count == 7 && parts[3] == "releases" && ["latest", "download"].contains(parts[4]) &&
            parts[1...2] == feed.pathComponents[1...2]
    }

    public func accepts(version: String, archive: URL?, minimumSystem: String?,
                        running: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        guard let candidate = Int(version), candidate > build, version == String(candidate),
              let archive, archive.pathExtension == "zip", allowed(archive),
              local || archive.pathComponents[4] == "download",
              let minimumSystem else { return false }
        let components = minimumSystem.components(separatedBy: ".")
        guard (1...3).contains(components.count) else { return false }
        let required = components.compactMap(Int.init)
        guard required.count == components.count && required.allSatisfy({ $0 >= 0 }) else { return false }
        return ![running.majorVersion, running.minorVersion, running.patchVersion].lexicographicallyPrecedes(required)
    }
}
