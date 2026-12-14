import Foundation

/// A single request shares both budgets across all its folders. Files explicitly
/// selected by the user are passed through, including playlists and unsupported types.
public struct FolderWalk: Sendable {
    public private(set) var urls: [URL] = []
    public private(set) var walkTruncated = false
    public private(set) var emptyFolder: String?
    public private(set) var entriesRead = 0
    public private(set) var explicitFiles = Set<URL>()

    public static func isFolder(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        else { return false }
        return values.isDirectory == true && values.isPackage != true && values.isSymbolicLink != true
    }

    public init(_ selection: [URL], entryLimit: Int = 100_000, candidateLimit: Int = 20_000) {
        var candidates = 0
        for root in selection {
            guard Self.isFolder(root) else { urls.append(root); explicitFiles.insert(root); continue }
            let start = candidates
            var stack = [root]
            while let next = stack.popLast() {
                if Self.isFolder(next) {
                    // List just this directory. When the budget is spent, nextObject
                    // supplies the one look-ahead needed to distinguish N from N+1.
                    guard let listing = FileManager.default.enumerator(at: next, includingPropertiesForKeys: nil,
                        options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants]) else { continue }
                    var children: [URL] = []
                    while let item = listing.nextObject() as? URL {
                        guard entriesRead < entryLimit else { walkTruncated = true; break }
                        entriesRead += 1
                        guard let attrs = try? item.resourceValues(forKeys: [.isHiddenKey, .isSymbolicLinkKey]),
                              attrs.isHidden != true, attrs.isSymbolicLink != true else { continue }
                        children.append(item)
                    }
                    children.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    stack.append(contentsOf: children.reversed())
                } else if (try? next.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    switch OpenedFiles.sort(next) {
                    case .track, .cue:
                        let ext = next.pathExtension.lowercased()
                        if OpenedFiles.videoExtensions.contains(ext), ext != "webm" { continue }
                        guard candidates < candidateLimit else { walkTruncated = true; stack.removeAll(); continue }
                        candidates += 1
                        urls.append(next)
                    default: break
                    }
                }
            }
            if start == candidates, !walkTruncated, emptyFolder == nil { emptyFolder = root.lastPathComponent }
        }
    }
}

/// Assemble after reading *all* sheets. A late sheet can suppress an earlier whole
/// file, even one in a playlist. Apply the track cap only after these exclusions.
public struct OpenedLot {
    public enum Input {
        case file(URL)
        case sheet([Track])
    }
    public private(set) var tracks: [Track] = []
    public private(set) var tracksTruncated = false

    public init(_ inputs: [Input], byFile: [String: Track], limit: Int = 5_000) {
        var covered = Set<AnyHashable>()
        var pieces: [Input] = []
        for input in inputs {
            guard case .sheet(let list) = input else {
                pieces.append(input)
                continue
            }
            let kept = list.filter { !covered.contains(Self.identity(of: $0.url)) }
            covered.formUnion(kept.map { Self.identity(of: $0.url) })
            if !kept.isEmpty { pieces.append(.sheet(kept)) }
        }
        var seen = Set<String>()
        for input in pieces {
            let group: [Track]
            switch input {
            case .file(let url):
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted, let track = byFile[path],
                      !covered.contains(Self.identity(of: url)) else { continue }
                group = [track]
            case .sheet(let list): group = list
            }
            for track in group {
                guard tracks.count < limit else { tracksTruncated = true; return }
                tracks.append(track)
            }
        }
    }

    private static func identity(of url: URL) -> AnyHashable {
        if let id = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject {
            return AnyHashable(id)
        }
        return AnyHashable(url.standardizedFileURL.path)
    }
}
