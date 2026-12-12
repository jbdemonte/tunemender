import Foundation

/// The comparisons of A4, computed once per path: every source turns a path into its key (with "\"
/// read as "/" and ASCII lower case) a single time, and decides whether it is an HD file by walking
/// its folders once against a tree of the roots, whatever the number of manifests and the length of
/// the path.
extension ClassicSkinPath {
    /// The key a path is compared under: "\" read as "/", ASCII letters in lower case.
    static func key(_ path: String) -> String {
        slashified(path).lowercasedASCII()
    }

    /// The HD roots of a source's manifests: the folder of each ("" at the top), as keys, kept as a
    /// tree of folder components. A path is an HD file when one of its folders is "hd" and the
    /// folders before it are a root.
    struct HDRoots {
        /// One folder of the tree: whether the folders down to it are a root, and the folders
        /// under it, by component.
        private struct Node {
            var isRoot = false
            var children: [Substring: Node] = [:]
        }

        private var top = Node()
        /// No manifest: no file is an HD file.
        let isEmpty: Bool

        /// The roots of these manifest paths (as written).
        init(manifests: [String]) {
            isEmpty = manifests.isEmpty
            for manifest in manifests {
                let root = ClassicSkinPath.key(ClassicSkinPath.folder(of: manifest))
                let components = root.isEmpty ? [] : root.split(separator: "/", omittingEmptySubsequences: false)
                Self.insert(components[...], into: &top)
            }
        }

        private static func insert(_ components: ArraySlice<Substring>, into node: inout Node) {
            guard let first = components.first else {
                node.isRoot = true
                return
            }
            insert(components.dropFirst(), into: &node.children[first, default: Node()])
        }

        /// Whether the path whose key this is lies under `<root>/hd/` for one of the roots. Only
        /// folders count (the last component is the file's own name). Each component is looked at
        /// once: the walk follows the tree and stops where the path leaves it.
        func contains(key: String) -> Bool {
            guard !isEmpty else { return false }
            var folders = key.split(separator: "/", omittingEmptySubsequences: false)
            folders.removeLast()   // the file's own name
            var node = top
            for folder in folders {
                if node.isRoot && folder == "hd" { return true }
                guard let next = node.children[folder] else { return false }
                node = next
            }
            return false
        }
    }
}
