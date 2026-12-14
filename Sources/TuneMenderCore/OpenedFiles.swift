import Foundation

/// What TuneMender does with the files macOS hands it: it sorts them by their extension alone,
/// reads the playlists and makes provisional tracks until their tags are read.
public enum OpenedFiles {
    public enum Sort: Sendable { case track, playlist, cue, unplayed, other }

    public struct Listing: Sendable, Equatable {
        /// Entries of family `.track`, in order, as absolute file URLs.
        public var tracks: [URL]
        /// Lowercase extensions of the entries of family `.unplayed`.
        public var unplayed: [String]
        /// Entries with a link other than `file` (`http` streams), left out.
        public var ignored: Int = 0
        public var playlistTruncated = false

        public init(tracks: [URL] = [], unplayed: [String] = [], ignored: Int = 0) {
            self.tracks = tracks
            self.unplayed = unplayed
            self.ignored = ignored
        }
    }

    /// At most this many tracks from one playlist.
    private static let playlistLimit = 5_000

    private static let collectionExtensions: Set<String> = ["mp3", "m4a", "flac"]
    public static let playOnlyExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "caf", "aac", "m4b", "m4r"]
    public static let midiExtensions: Set<String> = ["mid", "midi", "kar", "rmi"]
    public static let videoExtensions: Set<String> = ["mp4", "mkv", "webm", "avi", "wmv"]
    private static let playlistExtensions: Set<String> = ["m3u", "m3u8", "pls", "xspf", "wpl", "asx"]
    /// The formats ffmpeg decodes as it plays, which macOS does not read: Ogg Vorbis, Opus and
    /// many others. They are played when ffmpeg is there.
    public static let pipedExtensions: Set<String> = Set([
        "ogg", "opus", "oga", "wma", "ape", "wv", "tta", "tak", "mpc", "mka", "webm",
        "ac3", "eac3", "dts", "dsf", "dff", "mp2", "mpa", "au", "snd", "amr", "spx", "shn",
    ]).union(RetroMusic.extensions)
    private static let unplayedExtensions: Set<String> = []

    /// The family of an URL from its extension alone (case-insensitive). Reads nothing.
    public static func sort(_ url: URL) -> Sort {
        guard url.scheme?.lowercased() == "file" else { return .other }
        let ext = url.pathExtension.lowercased()
        if collectionExtensions.contains(ext) || playOnlyExtensions.contains(ext) { return .track }
        if midiExtensions.contains(ext) || videoExtensions.contains(ext) && ext != "webm" { return .track }
        if pipedExtensions.contains(ext) { return PlayQueue.canDecode(url) ? .track : .unplayed }
        if playlistExtensions.contains(ext) { return .playlist }
        if ext == "cue" { return .cue }
        if unplayedExtensions.contains(ext) { return .unplayed }
        return .other
    }

    /// A file ffmpeg has to decode as it plays, from its extension alone.
    public static func isPiped(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return pipedExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    /// The entries of a playlist, read by its extension: the line formats (M3U, M3U8, PLS) or one of
    /// the XML ones (XSPF, WPL, ASX). Reads nothing.
    public static func entries(ofPlaylist text: String, at url: URL) -> Listing {
        switch url.pathExtension.lowercased() {
        case "xspf": return listing(fromXML: text, kind: .xspf, at: url)
        case "wpl": return listing(fromXML: text, kind: .wpl, at: url)
        case "asx": return listing(fromXML: text, kind: .asx, at: url)
        default: return listing(fromLines: text, at: url)
        }
    }

    /// The entries of an M3U, M3U8 or PLS file: one path per line, or `FileN=` lines for PLS.
    private static func listing(fromLines text: String, at url: URL) -> Listing {
        var listing = Listing()
        var lines: [(number: Int, order: Int, value: String)] = []
        let pls = url.pathExtension.lowercased() == "pls"
        for (order, line) in text.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if pls {
                guard trimmed.lowercased().hasPrefix("file"), let equals = trimmed.firstIndex(of: "=") else { continue }
                let start = trimmed.index(trimmed.startIndex, offsetBy: 4)
                guard start < equals,
                      let number = Int(String(trimmed[start..<equals]).trimmingCharacters(in: .whitespaces)) else { continue }
                let value = String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                lines.append((number, order, value))
            } else {
                guard !trimmed.hasPrefix("#") else { continue }
                lines.append((order, order, trimmed))
            }
        }
        if pls { lines.sort { ($0.number, $0.order) < ($1.number, $1.order) } }
        for line in lines {
            if listing.playlistTruncated { break }
            append(line.value, to: &listing, at: url)
        }
        return listing
    }

    /// Where the XML playlists put their paths.
    private enum XMLKind { case xspf, wpl, asx }

    private final class XMLDelegate: NSObject, XMLParserDelegate {
        let kind: XMLKind
        private(set) var values: [String] = []
        private var insideTrack = false
        private var insideEntry = false
        private var collecting = false
        private var text = ""

        init(_ kind: XMLKind) { self.kind = kind }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String]) {
            let name = elementName.lowercased()
            switch kind {
            case .xspf:
                if name == "track" { insideTrack = true }
                else if name == "location", insideTrack { collecting = true; text = "" }
            case .wpl:
                if name == "media", let source = attribute("src", attributes) { values.append(source) }
            case .asx:
                if name == "entry" { insideEntry = true }
                else if name == "ref", insideEntry, let href = attribute("href", attributes) { values.append(href) }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if collecting { text += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            switch kind {
            case .xspf:
                if name == "location", collecting {
                    values.append(text)
                    collecting = false
                    text = ""
                } else if name == "track" {
                    insideTrack = false
                    collecting = false
                    text = ""
                }
            case .asx:
                if name == "entry" { insideEntry = false }
            case .wpl: break
            }
        }

        /// An attribute whatever its case, as the XML playlists do not agree on one.
        private func attribute(_ name: String, _ attributes: [String: String]) -> String? {
            attributes.first { $0.key.lowercased() == name }?.value
        }
    }

    private static func listing(fromXML text: String, kind: XMLKind, at url: URL) -> Listing {
        // The text is already decoded: an XML declaration that names another encoding would have
        // the parser read these UTF-8 bytes as it says instead.
        var xml = text
        if xml.hasPrefix("<?xml"), let end = xml.range(of: "?>") { xml.removeSubrange(xml.startIndex..<end.upperBound) }
        let delegate = XMLDelegate(kind)
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        _ = parser.parse()
        var listing = Listing()
        for value in delegate.values {
            if listing.playlistTruncated { break }
            append(value, to: &listing, at: url)
        }
        return listing
    }

    /// One entry of a playlist, by the rules every format follows: a path relative to the playlist's
    /// folder, an absolute path or a `file://` URL. A `http` link is counted and left out.
    private static func append(_ value: String, to listing: inout Listing, at playlist: URL) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let scheme = scheme(of: text), scheme != "file" {
            listing.ignored += 1
            return
        }
        guard let entry = resolve(text, at: playlist) else { return }
        switch sort(entry) {
        case .track:
            if listing.tracks.count < playlistLimit { listing.tracks.append(entry) }
            else { listing.playlistTruncated = true }
        case .unplayed: listing.unplayed.append(entry.pathExtension.lowercased())
        case .playlist, .cue, .other: break
        }
    }

    /// The text of a playlist: UTF-8 (byte order mark removed), else Latin-1.
    public static func text(ofPlaylist data: Data) -> String {
        if var text = String(data: data, encoding: .utf8) {
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            return text
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// The tracks among `urls`, in order, without duplicates (the same standardized path).
    public static func playable(_ urls: [URL]) -> [URL] {
        var seen: Set<String> = []
        var tracks: [URL] = []
        for url in urls where sort(url) == .track {
            if seen.insert(url.standardizedFileURL.path).inserted { tracks.append(url) }
        }
        return tracks
    }

    /// A provisional track: the file name without its extension as the title, the rest empty, size 0.
    public static func placeholder(_ url: URL) -> Track? {
        guard sort(url) == .track else { return nil }
        let ext = url.pathExtension.lowercased()
        let playOnly: Bool
        let kind: AudioKind?
        if RetroMusic.extensions.contains(ext) {
            kind = .retro
            playOnly = true
        } else if ["ogg", "opus", "oga"].contains(ext) {
            kind = .ogg
            playOnly = false
        } else if pipedExtensions.contains(ext) || playOnlyExtensions.contains(ext)
                    || midiExtensions.contains(ext) || videoExtensions.contains(ext) {
            // The other formats, like the WAV: played, never written.
            kind = .other
            playOnly = true
        } else {
            kind = AudioKind.from(extension: ext)
            playOnly = false
        }
        guard let kind else { return nil }
        return Track(url: url, kind: kind, title: url.deletingPathExtension().lastPathComponent,
                     artist: "", album: "", albumArtist: "", trackNumber: "", year: "",
                     sampleRate: 0, lengthMilliseconds: 0, bitrate: 0, fileSize: 0,
                     flacHasID3v2: false, pictures: [], playOnly: playOnly,
                     isVideo: videoExtensions.contains(ext) && ext != "webm")
    }

    /// The same track (URL, kind, playOnly) with what was read; a nil or empty value keeps the old one.
    public static func enriched(_ track: Track, title: String?, artist: String?, album: String?,
                                lengthMilliseconds: Int?, fileSize: Int64?) -> Track {
        func keptText(_ value: String?, _ old: String) -> String {
            guard let value, !value.isEmpty else { return old }
            return value
        }
        func keptLength(_ value: Int?, _ old: Int) -> Int {
            guard let value, value > 0 else { return old }
            return value
        }
        func keptSize(_ value: Int64?, _ old: Int64) -> Int64 {
            guard let value, value > 0 else { return old }
            return value
        }
        return Track(retro: track.retro, cue: track.cue, genre: track.genre, url: track.url, kind: track.kind,
                     title: keptText(title, track.title), artist: keptText(artist, track.artist), album: keptText(album, track.album),
                     albumArtist: track.albumArtist, trackNumber: track.trackNumber, year: track.year,
                     sampleRate: track.sampleRate,
                     lengthMilliseconds: keptLength(lengthMilliseconds, track.lengthMilliseconds),
                     bitrate: track.bitrate, fileSize: keptSize(fileSize, track.fileSize),
                     flacHasID3v2: track.flacHasID3v2, pictures: track.pictures,
                     discNumber: track.discNumber, playOnly: track.playOnly, isVideo: track.isVideo, serverItem: track.serverItem)
    }

    // MARK: Playlist entries

    /// A scheme written as a URL (`http://…`); nil for a plain path, even one holding a colon.
    private static func scheme(of entry: String) -> String? {
        guard let colon = entry.firstIndex(of: ":") else { return nil }
        let name = entry[entry.startIndex..<colon]
        guard let first = name.first, first.isLetter,
              name.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." }),
              entry[entry.index(after: colon)...].hasPrefix("//") else { return nil }
        return name.lowercased()
    }

    /// The absolute file URL of an entry: a path relative to the playlist's folder, an absolute path,
    /// or a `file://` URL. Another scheme is let out; what it names is sorted later.
    private static func resolve(_ entry: String, at playlist: URL) -> URL? {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let scheme = scheme(of: text) {
            guard scheme == "file" else { return nil }
            if let url = URL(string: text), url.isFileURL { return url }
            let path = String(text.dropFirst("file://".count))
            return URL(fileURLWithPath: path.removingPercentEncoding ?? path)
        }
        // The backslashes of a Windows-style relative path are separators.
        let path = text.replacingOccurrences(of: "\\", with: "/")
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return playlist.deletingLastPathComponent().appendingPathComponent(path)
    }
}
