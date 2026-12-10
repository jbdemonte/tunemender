import Foundation

/// An extended M3U playlist, as other players and car stereos read it: one `#EXTINF` line and the
/// path of the file, per track.
public enum M3U {
    public struct Item: Equatable, Sendable {
        /// Absolute path of the file.
        public var path: String
        public var title: String
        public var artist: String
        /// Length of the track in seconds; 0 when unknown.
        public var seconds: Int
        /// The place of the track inside a multi-track file (a console song, a CUE track); nil otherwise.
        public var index: Int?

        public init(path: String, title: String = "", artist: String = "", seconds: Int = 0, index: Int? = nil) {
            self.index = index
            self.path = path; self.title = title; self.artist = artist; self.seconds = seconds
        }
    }

    /// The text of an extended M3U file. A path in `folder` — where the file is to be written — or
    /// below it is written relative to that folder; the others stay absolute.
    public static func text(_ items: [Item], savedIn folder: URL?) -> String {
        // The prefix ends with a slash: `/Music2` is not in `/Music`. Paths are written as they are,
        // with accents and spaces, never encoded.
        let base = folder.map { url -> String in
            let path = url.standardizedFileURL.path
            return path.hasSuffix("/") ? path : path + "/"
        }
        var lines = ["#EXTM3U"]
        let multiSongFiles = Set(items.lazy.filter { $0.index != nil }.map(\.path))
        var emitted = Set<String>()
        for item in items {
            if multiSongFiles.contains(item.path) && !emitted.insert(item.path).inserted { continue }
            let title = onOneLine(item.title), artist = onOneLine(item.artist)
            let name = [artist, title].filter { !$0.isEmpty }.joined(separator: " - ")
            lines.append("#EXTINF:\(item.seconds),\(name)")
            if let base, item.path.hasPrefix(base) {
                lines.append(String(item.path.dropFirst(base.count)))
            } else {
                lines.append(item.path)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A title or an artist on one line: what it holds on several becomes spaces.
    private static func onOneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
