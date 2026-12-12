import Foundation

/// The comparisons of A4, computed once per path: every source turns a path into its key (with "\"
/// read as "/" and ASCII lower case) a single time, and decides whether it is an HD file by reading
/// that key once, whatever the number of manifests and the length of their paths or of the key.
extension ClassicSkinPath {
    /// The key a path is compared under: "\" read as "/", ASCII letters in lower case, then in
    /// Unicode's canonical composed form (NFC). Two spellings Swift compares as equal ("é" written
    /// as one character or as "e" and its accent) then have the same bytes too, so a lookup by
    /// `String` and a comparison of bytes (`HDRoots`) always agree.
    static func key(_ path: String) -> String {
        let lower = slashified(path).lowercasedASCII()
        return lower.utf8.allSatisfy { $0 < 0x80 } ? lower : lower.precomposedStringWithCanonicalMapping
    }

    /// The HD roots of a source's manifests: for each, the key of `<root>/hd/` ("hd/" at the top),
    /// filed under its hash. A path is an HD file when one of its prefixes that ends a folder named
    /// "hd" is one of them. Nothing but these prefixes is kept (one string per manifest, never one
    /// object per folder), and nothing recurses: a manifest under tens of thousands of folders costs
    /// its own path's bytes. The hash is Swift's, seeded per process, so an archive cannot be made
    /// to collide on purpose; a collision only costs one comparison.
    struct HDRoots {
        private var prefixes: [Int: [[UInt8]]] = [:]
        /// No manifest: no file is an HD file.
        let isEmpty: Bool

        /// The roots of these manifest paths (as written).
        init(manifests: [String]) {
            isEmpty = manifests.isEmpty
            for manifest in manifests {
                let root = ClassicSkinPath.key(ClassicSkinPath.folder(of: manifest))
                let prefix = Array((root.isEmpty ? "hd/" : root + "/hd/").utf8)
                var hasher = Hasher()
                for byte in prefix { hasher.combine(byte) }
                prefixes[hasher.finalize(), default: []].append(prefix)
            }
        }

        /// Whether the path whose key this is lies under `<root>/hd/` for one of the roots. Only
        /// folders count (the last component is the file's own name). The key is read once: its
        /// hash is carried along, and at the end of every folder named "hd" the prefix read so far
        /// is looked up.
        func contains(key: String) -> Bool {
            guard !isEmpty else { return false }
            let bytes = Array(key.utf8)
            var hasher = Hasher()
            var componentStart = 0
            for index in bytes.indices {
                let byte = bytes[index]
                hasher.combine(byte)
                guard byte == UInt8(ascii: "/") else { continue }
                if index - componentStart == 2, bytes[componentStart] == UInt8(ascii: "h"),
                   bytes[componentStart + 1] == UInt8(ascii: "d") {
                    var copy = hasher
                    if let found = prefixes[copy.finalize()],
                       found.contains(where: { $0.count == index + 1 && $0[...] == bytes[...index] }) {
                        return true
                    }
                }
                componentStart = index + 1
            }
            return false
        }
    }
}
