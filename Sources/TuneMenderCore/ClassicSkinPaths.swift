import Foundation

/// The comparisons of A4, computed once per path: every source turns a path into its key (with "\"
/// read as "/" and ASCII lower case) a single time, and decides whether it is an HD file by walking
/// its own folders once, whatever the number of manifests.
extension ClassicSkinPath {
    /// The key a path is compared under: "\" read as "/", ASCII letters in lower case.
    static func key(_ path: String) -> String {
        slashified(path).lowercasedASCII()
    }

    /// The HD roots of the manifests, as keys: the folder of each ("" at the top).
    static func rootKeys(of manifests: [String]) -> Set<String> {
        Set(manifests.map { key(folder(of: $0)) })
    }

    /// Whether the path whose key this is lies under `<root>/hd/` for one of the roots: one of its
    /// folders is "hd" and the folders before it are a root. Only folders count (the last
    /// component is the file's own name); a root string is made only where a folder is "hd".
    static func isHD(key: String, roots: Set<String>) -> Bool {
        guard !roots.isEmpty else { return false }
        var componentStart = key.startIndex
        while let slash = key[componentStart...].firstIndex(of: "/") {
            if key[componentStart ..< slash] == "hd" {
                let root = componentStart == key.startIndex
                    ? "" : String(key[key.startIndex ..< key.index(before: componentStart)])
                if roots.contains(root) { return true }
            }
            componentStart = key.index(after: slash)
        }
        return false
    }
}
