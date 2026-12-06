import Foundation

/// Takes over what the application kept under its former name, once: indexes, fetched covers, backups, settings.
public enum Legacy {
    public static let formerName = "FormerApp"

    /// Moves `<parent>/<former name>` to `<parent>/TuneMender` when only the former exists.
    /// Returns true when a folder was moved; on failure the former folder is left as it is.
    @discardableResult
    public static func adoptFolder(in parent: URL, from former: String = formerName, to current: String = "TuneMender") -> Bool {
        let old = parent.appendingPathComponent(former, isDirectory: true)
        let new = parent.appendingPathComponent(current, isDirectory: true)
        let files = FileManager.default
        guard files.fileExists(atPath: old.path), !files.fileExists(atPath: new.path) else { return false }
        return (try? files.moveItem(at: old, to: new)) != nil
    }

    /// Copies every setting of the former domain into the current one when the current one holds none.
    /// The former domain is left in place.
    @discardableResult
    public static func adoptSettings(from former: String, into defaults: UserDefaults, domain: String) -> Bool {
        guard let old = defaults.persistentDomain(forName: former), !old.isEmpty else { return false }
        guard (defaults.persistentDomain(forName: domain) ?? [:]).isEmpty else { return false }
        defaults.setPersistentDomain(old, forName: domain)
        return true
    }

    /// Run first thing at launch, before anything reads a setting or an index.
    public static func adopt() {
        let files = FileManager.default
        adoptFolder(in: files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        adoptFolder(in: files.urls(for: .cachesDirectory, in: .userDomainMask)[0])
        // The bundled application had an identifier; the bare binary used its own name.
        let bundled = Bundle.main.bundleIdentifier
        let domain = bundled ?? ProcessInfo.processInfo.processName
        adoptSettings(from: bundled == nil ? "FormerAppApp" : "local.formerapp", into: .standard, domain: domain)
    }
}
