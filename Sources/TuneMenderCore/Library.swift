import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A library is the user's music collection, on the Mac or on a mounted share. It is only ever read:
// albums are recognised from the tags, then copied to the card.

/// What the index keeps about one audio file.
public struct LibraryTrack: Codable, Sendable, Identifiable, Equatable {
    public var id: String { cue.map { CueTrack.key(path, $0.index) } ?? RetroTrack.key(path, retro?.index) }
    public var playbackID: URL { cue.map { CueTrack.identity(url, $0.index) } ?? RetroTrack.identity(url, retro?.index) }
    public var retro: RetroTrack?
    /// A track inside one file, named by a CUE sheet.
    public var cue: CueTrack?
    public var playbackMilliseconds: Int { cue?.milliseconds ?? retro?.playbackMilliseconds ?? duration }
    public var path: String
    public var size: Int64
    /// Modification date, seconds since 1970.
    public var modified: Double
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var trackNumber: String
    public var discNumber: String
    public var year: String
    public var compilation: Bool
    /// MusicBrainz release id, when a tagger wrote one.
    public var releaseID: String
    public var duration: Int
    public var bitrate: Int
    /// SHA-256 of the embedded cover, or "".
    public var coverHash: String
    public var coverWidth: Int
    public var coverHeight: Int
    /// SHA-256 of a cover image lying in the folder, or "".
    public var folderCoverHash: String
    /// The genre tag as written; nil for a file indexed before genres were read, which is read again.
    public var genre: String?
    /// The composer tag as written; nil for an index made before composers were read. The file is not
    /// read again for it alone: the value comes with the next reading of the file.
    public var composer: String?
    /// A format whose tags and duration ffmpeg must read later: indexed before, read when it is there.
    public var needsProbe: Bool?

    public init(path: String, size: Int64 = 0, modified: Double = 0, title: String = "", artist: String = "",
                album: String = "", albumArtist: String = "", trackNumber: String = "", discNumber: String = "",
                year: String = "", compilation: Bool = false, releaseID: String = "", duration: Int = 0, bitrate: Int = 0,
                coverHash: String = "", coverWidth: Int = 0, coverHeight: Int = 0, folderCoverHash: String = "",
                genre: String? = "", composer: String? = "", retro: RetroTrack? = nil, cue: CueTrack? = nil, needsProbe: Bool? = nil) {
        self.path = path; self.size = size; self.modified = modified; self.title = title; self.artist = artist
        self.album = album; self.albumArtist = albumArtist; self.trackNumber = trackNumber; self.discNumber = discNumber
        self.year = year; self.compilation = compilation; self.releaseID = releaseID; self.duration = duration
        self.bitrate = bitrate; self.coverHash = coverHash; self.coverWidth = coverWidth; self.coverHeight = coverHeight
        self.folderCoverHash = folderCoverHash
        self.genre = genre
        self.composer = composer
        self.retro = retro
        self.cue = cue
        self.needsProbe = needsProbe
    }

    /// Said to be a file: left to find out, the system asks the disk, and on a network share every track of a
    /// list then costs a trip there, on whatever thread asked.
    public var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public var fileName: String { (path as NSString).lastPathComponent }
    public var kind: AudioKind? { AudioKind.from(extension: (path as NSString).pathExtension) }

    /// Count a console file once even when several of its songs appear in a list.
    public static func fileBytes(_ tracks: [LibraryTrack]) -> Int64 {
        var counted = Set<String>()
        return tracks.reduce(0) { sum, track in
            if (track.retro?.index != nil || track.cue != nil) && !counted.insert(track.path).inserted { return sum }
            return sum + track.size
        }
    }

    /// The folder that stands for the album: the parent when the file sits in a disc folder.
    public var albumRoot: String {
        let folder = self.folder
        return LibraryGrouper.isDiscFolder((folder as NSString).lastPathComponent) ? (folder as NSString).deletingLastPathComponent : folder
    }

    /// Disc number from the tag, else from a disc folder, else 1.
    public var disc: Int {
        if let number = LibraryGrouper.leadingNumber(discNumber), number > 0 { return number }
        return LibraryGrouper.discNumber(inFolder: (folder as NSString).lastPathComponent) ?? 1
    }

    public var number: Int? { LibraryGrouper.leadingNumber(trackNumber) }
}

/// One album recognised in a library; its files may come from several folders.
public struct LibraryAlbum: Identifiable, Sendable {
    public let id: String
    public var title: String
    public var artist: String
    public var year: String
    public var isCompilation: Bool
    /// By disc, track number, then file name.
    public var tracks: [LibraryTrack]
    /// Why the grouping deserves a look; empty when it is sure.
    public var reasons: [String]
    /// Grouped by the user's own choice.
    public var manual: Bool
    public var root: String
    /// SHA-256 of a cover fetched online and kept in the app's cache, for an album whose files have none.
    public var onlineCoverHash = ""
    /// Family of genres (see `Genres`), its precise genre if any, and whether it was deduced from the artist.
    public var genre = Genres.none
    public var genreDetail = ""
    public var genreDeduced = false

    public var isSure: Bool { reasons.isEmpty }
    public var folders: [String] { Array(Set(tracks.map(\.folder))).sorted() }
    public var bytes: Int64 { LibraryTrack.fileBytes(tracks) }
    public var duration: Int { tracks.reduce(0) { $0 + $1.playbackMilliseconds } }
    /// Disc numbers found on some files were set aside: the album is numbered straight through.
    public var strayDiscs = false
    public var discs: [Int] { Array(Set(tracks.map(\.disc))).sorted() }
    public var newest: Double { tracks.map(\.modified).max() ?? 0 }

    /// The cover most tracks carry, else the image of the folder, else the one fetched online. "" if there is none.
    public var coverHash: String { ownCoverHash.isEmpty ? onlineCoverHash : ownCoverHash }

    /// The cover found in the files or their folder. "" if there is none.
    public var ownCoverHash: String {
        func majority(_ values: [String]) -> String {
            var counts: [String: Int] = [:]
            for value in values where !value.isEmpty { counts[value, default: 0] += 1 }
            return counts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? ""
        }
        let embedded = majority(tracks.map(\.coverHash))
        return embedded.isEmpty ? majority(tracks.map(\.folderCoverHash)) : embedded
    }

    /// Same album on the card? Compared without case, accents or punctuation.
    public var matchKey: String { LibraryGrouper.matchKey(title: title, artist: artist) }
}

/// The user's corrections to the grouping, kept by the app and never written to the files.
public struct LibraryOverrides: Codable, Sendable, Equatable {
    /// Album folders whose every track forms one album.
    public var merged: Set<String> = []
    /// Album folders always split by album tag.
    public var split: Set<String> = []
    /// Sets of album ids joined into one album.
    public var joined: [[String]] = []
    public init() {}
}

public enum LibraryGrouper {
    /// Shown and compared in the language of the application; what is written in files is "Various Artists".
    public static let variousArtists = L("Various artists")
    static let variousNames: Set<String> = ["various artists", "various", "va", "v a", "divers", "divers interpretes",
                                            "compilation", "compilations", "varios artistas", "artistes divers", "multi interpretes"]

    // MARK: Text helpers

    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    /// "Album (Disc 2)", "Album [CD1]", "Album - Disque 3" → "Album".
    public static func stripDisc(_ title: String) -> String {
        let pattern = #"\s*[\(\[\-–—,:]?\s*\b(cd|disc|disk|disque)\s*\.?\s*\d+\s*[\)\]]?\s*$"#
        let stripped = title.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        return stripped.trimmingCharacters(in: .whitespaces).isEmpty ? title : stripped.trimmingCharacters(in: .whitespaces)
    }

    public static func normalize(_ title: String) -> String { fold(stripDisc(title)) }

    public static func matchKey(title: String, artist: String) -> String {
        // Asked for every album at every redraw of a list: worked out once per title and artist.
        let asked = title + "\u{1}" + artist
        keyLock.lock()
        if let known = keys[asked] { keyLock.unlock(); return known }
        keyLock.unlock()
        let key = normalize(title) + "|" + fold(artist)
        keyLock.lock()
        if keys.count > 20_000 { keys.removeAll() }
        keys[asked] = key
        keyLock.unlock()
        return key
    }

    private static let keyLock = NSLock()
    nonisolated(unsafe) private static var keys: [String: String] = [:]

    /// "CD1", "Disc 2", "Disque 3 - Bonus", "Album [Disc1] (1979)", as Picard does; not "Vol. 2".
    public static func isDiscFolder(_ name: String) -> Bool { discNumber(inFolder: name) != nil }

    static func discNumber(inFolder name: String) -> Int? {
        guard let range = name.range(of: #"\b(cd|dvd|disc|disk|disque)\s*[-_.]?\s*\d+\b"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return firstNumber(in: String(name[range]))
    }

    /// "2004-05-01", "07-07-2020" → the four-digit year, or "".
    static func yearOnly(_ date: String) -> String {
        guard let range = date.range(of: #"(19|20)\d\d"#, options: .regularExpression) else { return "" }
        return String(date[range])
    }

    /// Numbered 1…n without holes on each disc: what a whole album looks like. Unnumbered tracks cannot tell.
    static func looksComplete(_ tracks: [LibraryTrack]) -> Bool {
        let numbers = tracks.compactMap(\.number)
        if numbers.isEmpty { return tracks.count >= 5 }
        guard numbers.count == tracks.count, tracks.count >= 3 else { return false }
        for (_, disc) in Dictionary(grouping: tracks, by: \.disc) {
            let list = disc.compactMap(\.number)
            if Set(list).count != list.count || list.max() != list.count { return false }
        }
        return true
    }

    static func leadingNumber(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    static func firstNumber(in text: String) -> Int? {
        guard let range = text.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(text[range])
    }

    /// "X feat. Y" → "X".
    public static func primaryArtist(_ artist: String) -> String {
        let pattern = #"\s*(\(|\[)?\s*\b(feat\.?|ft\.?|featuring|avec|with)\b.*$|\s*[;,/].*$"#
        let primary = artist.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        return primary.trimmingCharacters(in: .whitespaces).isEmpty ? artist : primary.trimmingCharacters(in: .whitespaces)
    }

    static func majority(_ values: [String]) -> String {
        var counts: [String: Int] = [:]
        for value in values where !value.isEmpty { counts[value, default: 0] += 1 }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    /// As Picard does for files without tags: "Artist - Album (2001)" → artist, album and year; a plain
    /// folder name is the album and its parent folder the artist.
    static func titleFromFolder(_ root: String, artist: String) -> (title: String, year: String, artist: String) {
        var guessed = ""
        var name = (root as NSString).lastPathComponent
        var year = ""
        if let range = name.range(of: #"\s*[\(\[]((19|20)\d\d)[\)\]]\s*$"#, options: .regularExpression) {
            year = String(name[range]).filter(\.isNumber)
            name = String(name[..<range.lowerBound])
        }
        if let dash = name.range(of: " - ") {
            let left = fold(String(name[..<dash.lowerBound]))
            let parent = fold(((root as NSString).deletingLastPathComponent as NSString).lastPathComponent)
            if !left.isEmpty, artist.isEmpty || left == fold(artist) || left == parent {
                guessed = String(name[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
                name = String(name[dash.upperBound...])
            }
        } else {
            guessed = ((root as NSString).deletingLastPathComponent as NSString).lastPathComponent
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? (root as NSString).lastPathComponent : name, year, guessed)
    }

    /// The artist of at least half the tracks, "feat." aside.
    static func dominantArtist(_ tracks: [LibraryTrack]) -> String? {
        let names = tracks.map(\.artist).filter { !$0.isEmpty }.map(primaryArtist)
        guard let top = Dictionary(grouping: names, by: fold).max(by: { $0.value.count < $1.value.count }),
              top.value.count * 2 >= tracks.count, tracks.count > 1 else { return nil }
        return majority(top.value)
    }

    // MARK: Grouping

    private struct Draft {
        var id: String
        var root: String
        var tracks: [LibraryTrack]
        /// Named after the folder rather than the tags.
        var folderNamed = false
        var reasons: [String] = []
        var manual = false
    }

    public static func albums(from tracks: [LibraryTrack], overrides: LibraryOverrides = LibraryOverrides()) -> [LibraryAlbum] {
        var drafts: [Draft] = []

        // 1. A tagger's release id beats everything.
        var rest: [LibraryTrack] = []
        var byRelease: [String: [LibraryTrack]] = [:]
        for track in tracks {
            if track.releaseID.isEmpty || overrides.merged.contains(track.albumRoot) { rest.append(track) }
            else { byRelease[track.releaseID, default: []].append(track) }
        }
        for (release, list) in byRelease {
            drafts.append(Draft(id: "mb:" + release, root: majority(list.map(\.albumRoot)), tracks: list))
        }

        // 2–4. Inside one album folder, by album tag.
        for (root, list) in Dictionary(grouping: rest, by: \.albumRoot) {
            if overrides.merged.contains(root) {
                drafts.append(Draft(id: "dir:" + root, root: root, tracks: list, folderNamed: majority(list.map { normalize($0.album) }).isEmpty
                                    || Set(list.map { normalize($0.album) }).count > 1, manual: true))
                continue
            }
            let byTitle = Dictionary(grouping: list) { normalize($0.album) }
            let titled = byTitle.filter { !$0.key.isEmpty }
            let titledCount = titled.values.reduce(0) { $0 + $1.count }
            let completeCount = titled.values.filter(looksComplete).reduce(0) { $0 + $1.count }
            if !overrides.split.contains(root), titled.count > 1, titledCount >= 6, completeCount * 2 < titledCount {
                // 3. A best-of or a compilation whose tracks kept the tag of their own album: mostly pieces of albums.
                drafts.append(Draft(id: "dir:" + root, root: root, tracks: list, folderNamed: true,
                                    reasons: [L("Folder gathered into one album: its tracks have different album tags")]))
                continue
            }
            for (title, group) in titled {
                drafts.append(Draft(id: root + "|" + title, root: root, tracks: group, manual: overrides.split.contains(root)))
            }
            if let untitled = byTitle[""] {
                drafts.append(Draft(id: "dir:" + root, root: root, tracks: untitled, folderNamed: true,
                                    reasons: [L("No album tag: the name comes from the folder")]))
            }
        }

        // The user's joins.
        for ids in overrides.joined {
            let indices = drafts.indices.filter { ids.contains(drafts[$0].id) }
            guard indices.count > 1, let first = indices.first(where: { drafts[$0].id == ids.first }) ?? indices.first else { continue }
            var joined = drafts[first]
            for index in indices where index != first { joined.tracks += drafts[index].tracks }
            joined.manual = true
            drafts[first] = joined
            for index in indices.reversed() where index != first { drafts.remove(at: index) }
        }

        let perRoot = Dictionary(grouping: drafts, by: \.root).mapValues(\.count)
        var albums = drafts.map { build($0, alone: perRoot[$0.root] == 1) }
        // Same title and artist twice in the library.
        let counts = Dictionary(grouping: albums.indices, by: { albums[$0].matchKey })
        for (_, indices) in counts where indices.count > 1 {
            for index in indices where !albums[index].manual { albums[index].reasons.append(L("Possible duplicate: another album has this title and this artist")) }
        }
        return albums.sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
    }

    /// `alone`: the only album of its folder, whose grouping the track numbers cannot put in doubt.
    private static func build(_ draft: Draft, alone: Bool) -> LibraryAlbum {
        var tracks = draft.tracks
        var stray = false
        // Disc numbers left on a few files of an album numbered straight through (1 to 100, two of them
        // marked "disc 2") are noise: every track has its own number, so this is one disc.
        let numbers = tracks.compactMap(\.number)
        // From 1 to the last without a gap: the rest of a double album keeps its discs.
        if Set(tracks.map(\.disc)).count > 1, numbers.count == tracks.count, numbers.sorted() == Array(1...max(tracks.count, 1)),
           Set(tracks.map(\.folder)).count == 1 {
            for index in tracks.indices { tracks[index].discNumber = "" }
            stray = true
        }
        tracks.sort {
            ($0.disc, $0.number ?? Int.max, $0.path) < ($1.disc, $1.number ?? Int.max, $1.path)
        }
        // 5–6. Artist, and whether it is a compilation.
        // The album artist counts when most tracks agree on it, and never for a folder gathered from several albums.
        var albumArtist = majority(tracks.map(\.albumArtist))
        if draft.folderNamed || tracks.filter({ $0.albumArtist == albumArtist }).count * 2 <= tracks.count { albumArtist = "" }
        let artists = Set(tracks.map(\.artist).filter { !$0.isEmpty })
        let primaries = Set(artists.map { fold(primaryArtist($0)) })
        let flagged = tracks.filter(\.compilation).count * 2 > tracks.count
        var artist = albumArtist
        var compilation = flagged || variousNames.contains(fold(albumArtist))
        if compilation {
            artist = variousArtists
        } else if artist.isEmpty {
            if artists.count == 1 { artist = artists.first! }
            else if primaries.count == 1, let any = artists.map(primaryArtist).min(by: { $0.count < $1.count }) { artist = any }
            else if let main = dominantArtist(tracks) { artist = main }
            else if primaries.count >= 4 { compilation = true; artist = variousArtists }
            else if !artists.isEmpty { artist = variousArtists }
        }

        var title = stripDisc(majority(tracks.map(\.album)))
        var year = yearOnly(majority(tracks.map { yearOnly($0.year) }))
        if draft.folderNamed || title.isEmpty {
            let named = titleFromFolder(draft.root, artist: compilation ? "" : artist)
            title = named.title
            // The years of the tracks are those of their own albums.
            if !named.year.isEmpty || draft.folderNamed && Set(tracks.map { yearOnly($0.year) }).count > 1 { year = named.year }
            // No artist in any tag: the folder names say it, except under a "_Compilations" kind of folder.
            if artist.isEmpty, !named.artist.isEmpty, !draft.root.split(separator: "/").contains(where: { $0.hasPrefix("_") }) { artist = named.artist }
        }

        var reasons = draft.reasons
        if tracks.count == 1, !alone { reasons.append(L("Only one track")) }
        for disc in Set(tracks.map(\.disc)) where !alone {
            let numbers = tracks.filter { $0.disc == disc }.compactMap(\.number)
            guard numbers.count == tracks.filter({ $0.disc == disc }).count, numbers.count > 1 else { continue }
            if Set(numbers).count != numbers.count { reasons.append(L("Duplicate track numbers")); break }
            if (numbers.max() ?? 0) != numbers.count { reasons.append(L("Incomplete track numbers: partial album?")); break }
        }
        if draft.manual || tracks.allSatisfy({ $0.kind == .retro }) { reasons = [] }
        var album = LibraryAlbum(id: draft.id, title: title, artist: artist, year: year, isCompilation: compilation,
                            tracks: tracks, reasons: reasons, manual: draft.manual, root: draft.root)
        album.strayDiscs = stray
        return album
    }
}

/// The saved result of reading a library, so that the network is not walked again at each launch.
public enum LibraryIndex {
    /// Every format the collection indexes: the writable ones, Ogg and Opus, the formats played from
    /// the Finder (WAV, AIFF…), those ffmpeg decodes, and console music.
    static let extensions: Set<String> = Set(["mp3", "flac", "m4a", "ogg", "opus"])
        .union(OpenedFiles.playOnlyExtensions).union(OpenedFiles.pipedExtensions).union(RetroMusic.extensions)

    public static var supportDirectory: URL {
        #if DEBUG
        // Trials while developing keep their data away from the real one.
        if let folder = ProcessInfo.processInfo.environment["TUNEMENDER_DATA"]
            ?? Bundle.main.object(forInfoDictionaryKey: "TuneMenderDataFolder") as? String { return URL(fileURLWithPath: folder, isDirectory: true) }
        #endif
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TuneMender", isDirectory: true)
    }

    public static var coverDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("TuneMender/covers", isDirectory: true)
    }

    public static func file(for id: UUID, in directory: URL = supportDirectory) -> URL {
        directory.appendingPathComponent("library-\(id.uuidString).json")
    }

    public static func load(_ id: UUID, in directory: URL = supportDirectory) -> [LibraryTrack] {
        guard let data = try? Data(contentsOf: file(for: id, in: directory)) else { return [] }
        return (try? JSONDecoder().decode([LibraryTrack].self, from: data)) ?? []
    }

    public static func save(_ tracks: [LibraryTrack], id: UUID, in directory: URL = supportDirectory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(tracks) { try? data.write(to: file(for: id, in: directory), options: .atomic) }
    }

    public static func remove(_ id: UUID, in directory: URL = supportDirectory) {
        try? FileManager.default.removeItem(at: file(for: id, in: directory))
    }

    public struct Refresh: Sendable {
        public var tracks: [LibraryTrack]
        /// Files actually opened this time.
        public var readCount: Int
        public var cancelled: Bool
        /// Folders that could not be read (volume not mounted, or gone during the pass): what the index
        /// knew of them is kept as it was.
        public var unreachable: [String] = []
    }

    /// Where a pass stands, for the screen: sent a few times a second at most, so that showing it costs nothing.
    public struct Status: Sendable {
        /// False while the folders are still being listed.
        public var reading = false
        /// Audio files found (listing) or handled so far (reading), and their total once known.
        public var done = 0
        public var total = 0
        /// Folder being listed or read, relative to the library.
        public var folder = ""
        /// Last track read.
        public var artist = ""
        public var album = ""
        public var coverHash = ""
        /// Totals of what is known so far.
        public var albums = 0
        public var artists = 0
        public var bytes: Int64 = 0
        public var seconds = 0
        /// Seconds left, once the pace is known.
        public var remaining: Double?
        /// Files read per second.
        public var rate: Double?
        /// Last stage: folders searched for a cover image, for the tracks that embed none.
        public var coverFoldersDone = 0
        public var coverFoldersTotal = 0

        public init() {}
    }

    /// Walks the folders and reads only the files that are new or whose size or date changed.
    /// Reads, never writes, in `folders`. A cancelled pass keeps what is known of the files not reached.
    /// `trustsEmpty`: a folder found without music is believed (a folder inside a location that is there);
    /// otherwise it is taken for a lost mount point and what was known of it is kept.
    public static func refresh(folders: [URL], known: [LibraryTrack], covers: URL? = coverDirectory, trustsEmpty: Bool = false, ffmpeg: URL? = RetroMusic.decoder,
                               progress: ((Int, Int) -> Void)? = nil, status: ((Status) -> Void)? = nil,
                               shouldContinue: () -> Bool = { true }) -> Refresh {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var files: [(url: URL, size: Int64, modified: Double)] = []
        /// CUE sheets met on the way: they name audio files of their folder.
        var cueSheets: [URL] = []
        // The walk may give the canonical form of a path ("/private/var" for "/var").
        let prefixes = folders.flatMap { [$0.path, (try? $0.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath ?? $0.path] }
            .map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        func relative(_ path: String) -> String {
            for prefix in prefixes where path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
            return path
        }
        var state = Status()
        var lastSent = 0.0
        /// At most seven times a second.
        func send(force: Bool = false) {
            guard let status else { return }
            let now = Date().timeIntervalSinceReferenceDate
            guard force || now - lastSent > 0.15 else { return }
            lastSent = now
            status(state)
        }
        for folder in folders {
            guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                guard shouldContinue() else { return Refresh(tracks: known, readCount: 0, cancelled: true) }
                let candidate = url.pathExtension.lowercased()
                guard candidate == "cue" || extensions.contains(candidate) else { continue }
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                // The walk may answer with the canonical form of the folder ("/private/tmp" for "/tmp"): every path is
                // kept under the folder as it was given, so that an index can be matched to its place.
                var url = url
                let given = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
                if !url.path.hasPrefix(given), let real = (try? folder.resourceValues(forKeys: [.canonicalPathKey]))?.canonicalPath {
                    let prefix = real.hasSuffix("/") ? real : real + "/"
                    if url.path.hasPrefix(prefix) { url = URL(fileURLWithPath: given + url.path.dropFirst(prefix.count), isDirectory: false) }
                }
                let ext = url.pathExtension.lowercased()
                if ext == "cue" { cueSheets.append(url); continue }
                guard extensions.contains(ext) else { continue }
                files.append((url, Int64(values.fileSize ?? 0), values.contentModificationDate?.timeIntervalSince1970 ?? 0))
                if status != nil {
                    state.done = files.count
                    state.bytes += files[files.count - 1].size
                    state.folder = relative(url.deletingLastPathComponent().path)
                    send()
                }
            }
        }
        // A folder that is not there, or that shows no music where the index knew some (an empty mount point
        // left behind by a lost share), is not read: forgetting an index must be asked for, never guessed.
        func isUnder(_ path: String, _ position: Int) -> Bool { path.hasPrefix(prefixes[position * 2]) || path.hasPrefix(prefixes[position * 2 + 1]) }
        var unreachable: [Int] = []
        for (position, folder) in folders.enumerated() {
            let missing = !FileManager.default.fileExists(atPath: folder.path)
            let empty = !trustsEmpty && !files.contains { isUnder($0.url.path, position) } && known.contains { isUnder($0.path, position) }
            if missing || empty { unreachable.append(position) }
        }
        let kept = known.filter { track in unreachable.contains { isUnder(track.path, $0) } }
        let old = Dictionary(grouping: known, by: \.path)
        // A sheet names an audio file of its folder, with its own extension or another one. The first
        // sheet by name wins when several name the same file; sheets with one track are left alone.
        var cueTargets: [String: (sheet: CueSheet, file: CueSheet.File)] = [:]
        if !cueSheets.isEmpty {
            let audioFiles = files.map(\.url)
            for cue in cueSheets.sorted(by: { ($0.lastPathComponent.lowercased(), $0.path) < ($1.lastPathComponent.lowercased(), $1.path) }) {
                guard let sheet = CueSheet.sheet(at: cue) else { continue }
                for file in sheet.files where file.tracks.count >= 2 {
                    guard let target = cueFile(named: file.name, at: cue.deletingLastPathComponent(), among: audioFiles),
                          cueTargets[target.path] == nil else { continue }
                    cueTargets[target.path] = (sheet, file)
                }
            }
        }
        if let covers { try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true) }

        // Unchanged files come from the index; the others are read, several at a time: over a network
        // share the wait is in the round trips, not in the Mac.
        var result: [[LibraryTrack]] = Array(repeating: [], count: files.count)
        var toRead: [Int] = []
        var seen: Set<String> = []
        for (index, file) in files.enumerated() where seen.insert(file.url.path).inserted {
            // A track read without an ffmpeg is read again once one is there to probe it.
            let ext = file.url.pathExtension.lowercased()
            let waiting = old[file.url.path]?.contains { $0.retro?.needsProbe == true || $0.needsProbe == true } ?? false
            let probeNow = old[file.url.path]?.contains { $0.retro?.needsProbe == true } == true
                ? RetroMusic.canDecode(ext, ffmpeg: ffmpeg) : ffmpeg != nil
            // A file that was indexed as the tracks of a sheet is read again once the sheet is gone.
            let wasCue = old[file.url.path]?.contains { $0.cue != nil } ?? false
            if let group = old[file.url.path], let same = group.first, same.size == file.size,
               abs(same.modified - file.modified) < 1, same.genre != nil,
               !(waiting && probeNow), !(wasCue && cueTargets[file.url.path] == nil) {
                result[index] = group
            }
            else { toRead.append(index) }
        }
        let lock = NSLock()
        var done = files.count - toRead.count
        // Counters: what the index already holds, then each file as it is read.
        var albumKeys: Set<String> = [], artistKeys: Set<String> = []
        var countedFiles = Set<String>()
        var milliseconds: Int64 = 0
        func count(_ track: LibraryTrack) {
            albumKeys.insert(track.albumRoot + "\u{1}" + LibraryGrouper.normalize(track.album))
            let artist = track.albumArtist.isEmpty ? track.artist : track.albumArtist
            if !artist.isEmpty { artistKeys.insert(LibraryGrouper.fold(artist)) }
            if countedFiles.insert(track.path).inserted { state.bytes += track.size }
            // Durations are kept in milliseconds.
            milliseconds += Int64(track.playbackMilliseconds)
            state.seconds = Int(milliseconds / 1000)
        }
        let started = Date().timeIntervalSinceReferenceDate
        if status != nil {
            state = Status()
            state.reading = true
            state.total = files.count
            for group in result { group.forEach(count) }
            state.done = done
            state.albums = albumKeys.count
            state.artists = artistKeys.count
            send(force: true)
        }
        var cancelled = false
        var readCount = 0
        let check = shouldContinue
        withoutActuallyEscaping(check) { check in
            result.withUnsafeMutableBufferPointer { buffer in
                let slots = UnsafeMutablePointer<[LibraryTrack]>(buffer.baseAddress!)
                DispatchQueue.concurrentPerform(iterations: toRead.count) { position in
                    lock.lock()
                    if !cancelled, !check() { cancelled = true }
                    let stop = cancelled
                    lock.unlock()
                    if stop { return }
                    let index = toRead[position]
                    let entry = read(files[index].url, size: files[index].size, modified: files[index].modified, covers: covers, ffmpeg: ffmpeg)
                    lock.lock()
                    slots[index] = entry
                    if !entry.isEmpty { readCount += 1 }
                    done += 1
                    progress?(done, files.count)
                    if status != nil {
                        entry.forEach(count)
                        if let entry = entry.first {
                            state.artist = entry.albumArtist.isEmpty ? entry.artist : entry.albumArtist
                            state.album = entry.album
                            if !entry.coverHash.isEmpty { state.coverHash = entry.coverHash }
                            state.folder = relative(entry.albumRoot)
                        }
                        state.done = done
                        state.albums = albumKeys.count
                        state.artists = artistKeys.count
                        let read = done - (files.count - toRead.count)
                        let elapsed = Date().timeIntervalSinceReferenceDate - started
                        let paced = read >= 40 && elapsed > 3
                        state.rate = paced ? Double(read) / elapsed : nil
                        state.remaining = paced ? elapsed / Double(read) * Double(files.count - done) : nil
                        send(force: done == files.count)
                    }
                    lock.unlock()
                }
            }
        }

        // A file known before that cannot be read this time (a network hiccup, a file being copied)
        // keeps what was known of it: it will be read again at the next pass.
        for index in toRead where result[index].isEmpty { result[index] = old[files[index].url.path] ?? [] }
        var tracks = result.flatMap { $0 }
        // A volume that went away while it was read: the files it no longer answers for are not gone.
        let lost = folders.indices.filter { !unreachable.contains($0) && !FileManager.default.fileExists(atPath: folders[$0].path) }
        if cancelled || !lost.isEmpty {
            // Keep what was known of the files not reached.
            let reached = Set(tracks.map(\.path))
            tracks += known.filter { !reached.contains($0.path) }
            return Refresh(tracks: tracks, readCount: readCount, cancelled: true, unreachable: (unreachable + lost).map { folders[$0].path })
        }
        tracks += kept
        // One audio file named by a sheet with several tracks becomes those tracks, and is not kept as one.
        tracks = cueVirtualTracks(tracks, targets: cueTargets)
        // Tracks without an embedded cover may have an image in their folder.
        var folderCovers: [String: String] = [:]
        let retroFolders = Set(tracks.lazy.filter { $0.retro != nil }.map(\.folder))
        let fresh = Set(toRead.map { files[$0].url.path })
        if status != nil {
            state.coverFoldersTotal = Set(tracks.filter { $0.coverHash.isEmpty && fresh.contains($0.path) }.map(\.folder)).count
            state.rate = nil
            state.remaining = nil
            if state.coverFoldersTotal > 0 { send(force: true) }
        }
        for index in tracks.indices where tracks[index].coverHash.isEmpty && fresh.contains(tracks[index].path) {
            let folder = tracks[index].folder
            if folderCovers[folder] == nil {
                if status != nil {
                    state.coverFoldersDone = folderCovers.count
                    state.folder = relative(folder)
                    send()
                }
                var hash = ""
                if let image = Fixer.folderImage(in: URL(fileURLWithPath: folder), anyPNG: retroFolders.contains(folder))
                    ?? Fixer.folderImage(in: URL(fileURLWithPath: tracks[index].albumRoot), anyPNG: retroFolders.contains(folder)),
                   let data = try? Data(contentsOf: image) {
                    hash = ImageInspector.sha256(data)
                    if let covers { writeThumbnail(data, hash: hash, in: covers) }
                }
                folderCovers[folder] = hash
            }
            tracks[index].folderCoverHash = folderCovers[folder] ?? ""
        }
        return Refresh(tracks: tracks, readCount: readCount, cancelled: false, unreachable: unreachable.map { folders[$0].path })
    }

    /// Reads the given files, and nothing else, as the collection would: an album of a drive to copy to another.
    public static func read(files: [URL], covers: URL? = coverDirectory, ffmpeg: URL? = RetroMusic.decoder) -> [LibraryTrack] {
        files.flatMap { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return read(url, size: Int64(values?.fileSize ?? 0), modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0, covers: covers, ffmpeg: ffmpeg)
        }
    }

    /// The file a sheet names: the path as written, else the file of the same name with another
    /// indexable extension (a sheet that says `.wav` for the `.flac` that is there).
    static func cueFile(named name: String, at folder: URL, among files: [URL]) -> URL? {
        let clean = name.replacingOccurrences(of: "\\", with: "/")
        let wanted = URL(fileURLWithPath: clean, relativeTo: folder).standardizedFileURL
        if let exact = files.first(where: { $0.standardizedFileURL.path == wanted.path }) { return exact }
        let directory = wanted.deletingLastPathComponent().standardizedFileURL.path
        let stem = wanted.deletingPathExtension().lastPathComponent.lowercased()
        return files.first {
            $0.deletingLastPathComponent().standardizedFileURL.path == directory
                && $0.deletingPathExtension().lastPathComponent.lowercased() == stem
        }
    }

    /// The tracks a sheet describes, built from what the index knows of their file. `fileDuration`
    /// is the length of the whole file; the last track ends there.
    static func cueTracks(base: LibraryTrack, sheet: CueSheet, file: CueSheet.File, fileDuration: Int? = nil) -> [LibraryTrack] {
        let fileDuration = fileDuration ?? base.duration
        return file.tracks.enumerated().map { position, item in
            let start = max(0, item.start)
            let end = max(start, item.end ?? max(fileDuration, start))
            var track = base
            track.retro = nil
            track.cue = CueTrack(index: position + 1, start: start, end: end)
            track.title = item.title
            track.artist = item.performer.isEmpty ? (sheet.performer.isEmpty ? base.artist : sheet.performer) : item.performer
            track.album = sheet.title.isEmpty ? base.album : sheet.title
            track.albumArtist = sheet.performer.isEmpty ? base.albumArtist : sheet.performer
            track.trackNumber = String(item.number)
            track.year = sheet.date
            if !sheet.genre.isEmpty { track.genre = sheet.genre }
            track.duration = max(0, end - start)
            return track
        }
    }

    /// The tracks of a sheet, each file read as the collection reads it. Used for a sheet opened
    /// from the Finder: no collection has indexed its file beforehand.
    public static func cueTracks(at cue: URL, covers: URL? = coverDirectory, ffmpeg: URL? = RetroMusic.decoder) -> [LibraryTrack] {
        guard let sheet = CueSheet.sheet(at: cue) else { return [] }
        let folder = cue.deletingLastPathComponent()
        let resolved: [(file: CueSheet.File, url: URL)] = sheet.files.filter { !$0.tracks.isEmpty }.compactMap { file in
            let clean = file.name.replacingOccurrences(of: "\\", with: "/")
            let url = URL(fileURLWithPath: clean, relativeTo: folder).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path) { return (file, url) }
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            let directory = url.deletingLastPathComponent()
            let siblings = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])) ?? []
            guard let found = siblings.first(where: {
                extensions.contains($0.pathExtension.lowercased())
                    && $0.deletingPathExtension().lastPathComponent.lowercased() == stem
            }) else { return nil }
            return (file, found)
        }
        let bases = Dictionary(grouping: read(files: resolved.map(\.url), covers: covers, ffmpeg: ffmpeg), by: \.path)
        var result: [LibraryTrack] = []
        for entry in resolved {
            guard let base = bases[entry.url.path]?.first else { continue }
            result += cueTracks(base: base, sheet: sheet, file: entry.file)
        }
        return result
    }

    private static func cueVirtualTracks(_ tracks: [LibraryTrack], targets: [String: (sheet: CueSheet, file: CueSheet.File)]) -> [LibraryTrack] {
        guard !targets.isEmpty else { return tracks }
        let groups = Dictionary(grouping: tracks, by: \.path)
        var replaced = Set<String>()
        return tracks.flatMap { track -> [LibraryTrack] in
            guard let target = targets[track.path] else { return [track] }
            guard replaced.insert(track.path).inserted else { return [] }
            // A file already described by its sheet keeps the end of its last track.
            let group = groups[track.path] ?? [track]
            let duration = group.map { $0.cue?.end ?? $0.duration }.max() ?? track.duration
            return cueTracks(base: track, sheet: target.sheet, file: target.file, fileDuration: duration)
        }
    }

    /// Formats macOS reads itself: their tags and duration are read by AVFoundation, completed by
    /// TagLib where it knows the container. Never written.
    static let avFoundationExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "caf", "aac", "m4b", "m4r"]

    /// Opens one file once, read-only, and keeps what the index needs.
    static func read(_ url: URL, size: Int64, modified: Double, covers: URL?, ffmpeg: URL?) -> [LibraryTrack] {
        let ext = url.pathExtension.lowercased()
        if RetroMusic.extensions.contains(ext) {
            return RetroMusic.tracks(url, size: size, modified: modified, ffmpeg: ffmpeg)
        }
        guard let kind = AudioKind.from(extension: ext) else { return [] }
        if kind == .other {
            return otherTracks(url, size: size, modified: modified, ffmpeg: ffmpeg)
        }
        guard let file = TagFile(url: url, readOnly: true) else { return [] }
        defer { file.close() }
        var entry = LibraryTrack(path: url.path, size: size, modified: modified, title: file.property("TITLE"), artist: file.property("ARTIST"),
                                 album: file.property("ALBUM"), albumArtist: file.property("ALBUMARTIST"),
                                 trackNumber: file.property("TRACKNUMBER"), discNumber: file.property("DISCNUMBER"),
                                 year: file.property("DATE"),
                                 compilation: ["1", "true", "yes"].contains(file.property("COMPILATION").lowercased()),
                                 releaseID: file.property("MUSICBRAINZ_ALBUMID"),
                                 duration: file.lengthMilliseconds, bitrate: file.bitrate)
        entry.genre = file.property("GENRE")
        entry.composer = file.property("COMPOSER")
        if let picture = file.pictures().first {
            let info = ImageInspector.inspect(picture.data)
            entry.coverHash = ImageInspector.sha256(picture.data)
            entry.coverWidth = info.width
            entry.coverHeight = info.height
            if let covers { writeThumbnail(picture.data, hash: entry.coverHash, in: covers) }
        }
        return [entry]
    }

    /// A format of the collection macOS does not write: the tags and duration come from AVFoundation
    /// when it reads the file, else from ffmpeg. Without ffmpeg the track is kept with its file name
    /// and `needsProbe`, to be read again when one is there.
    static func otherTracks(_ url: URL, size: Int64, modified: Double, ffmpeg: URL?) -> [LibraryTrack] {
        let ext = url.pathExtension.lowercased()
        if avFoundationExtensions.contains(ext), let entry = readWithAVFoundation(url, size: size, modified: modified) {
            return [entry]
        }
        guard let ffmpeg else {
            // A WebM must be proved to be audio before it enters the music index.
            if ext == "webm" { return [] }
            return [LibraryTrack(path: url.path, size: size, modified: modified,
                                 title: url.deletingPathExtension().lastPathComponent,
                                 genre: "", needsProbe: true)]
        }
        guard let info = try? PipedSource.probe(url, ffmpeg: ffmpeg) else { return [] }
        // A Matroska file that carries moving pictures is not a track of the collection.
        if ["mka", "webm"].contains(ext), info.hasVideo { return [] }
        func tag(_ keys: String...) -> String {
            for key in keys {
                if let value = info.tags[key], !value.isEmpty { return value }
            }
            return ""
        }
        let title = tag("title").isEmpty ? url.deletingPathExtension().lastPathComponent : tag("title")
        let duration = info.duration > 0 ? Int((info.duration * 1000).rounded()) : 0
        return [LibraryTrack(path: url.path, size: size, modified: modified, title: title,
                             artist: tag("artist"), album: tag("album"),
                             albumArtist: tag("album_artist", "albumartist"),
                             trackNumber: tag("track"), discNumber: tag("disc"),
                             year: tag("date"), duration: duration, bitrate: info.bitrate,
                             genre: tag("genre"), composer: tag("composer"))]
    }

    /// What AVFoundation says of a WAV, AIFF, CAF, AAC or M4B file: its duration and the tags it
    /// exposes. TagLib is asked first for the containers it knows, which keep more of them.
    static func readWithAVFoundation(_ url: URL, size: Int64, modified: Double) -> LibraryTrack? {
        var entry: LibraryTrack?
        if let file = TagFile(url: url, readOnly: true) {
            var item = LibraryTrack(path: url.path, size: size, modified: modified,
                                    title: file.property("TITLE"), artist: file.property("ARTIST"),
                                    album: file.property("ALBUM"), albumArtist: file.property("ALBUMARTIST"),
                                    trackNumber: file.property("TRACKNUMBER"), discNumber: file.property("DISCNUMBER"),
                                    year: file.property("DATE"),
                                    compilation: ["1", "true", "yes"].contains(file.property("COMPILATION").lowercased()),
                                    releaseID: file.property("MUSICBRAINZ_ALBUMID"),
                                    duration: file.lengthMilliseconds, bitrate: file.bitrate)
            item.genre = file.property("GENRE")
            item.composer = file.property("COMPOSER")
            file.close()
            entry = item
        }
        let asset = AVURLAsset(url: url)
        let common = asset.commonMetadata
        func text(_ key: AVMetadataKey) -> String {
            for item in common where item.commonKey == key {
                if let value = item.stringValue, !value.isEmpty { return value }
                if let value = item.numberValue?.stringValue, !value.isEmpty { return value }
            }
            return ""
        }
        if entry == nil || entry!.title.isEmpty || entry!.artist.isEmpty || entry!.album.isEmpty || entry!.duration == 0 {
            var item = entry ?? LibraryTrack(path: url.path, size: size, modified: modified, genre: "")
            if item.title.isEmpty { item.title = text(.commonKeyTitle) }
            if item.artist.isEmpty { item.artist = text(.commonKeyArtist) }
            if item.album.isEmpty { item.album = text(.commonKeyAlbumName) }
            let seconds = asset.duration.seconds
            if item.duration == 0, seconds.isFinite, seconds > 0 { item.duration = Int((seconds * 1000).rounded()) }
            entry = item
        }
        // Nothing read: the file is not one AVFoundation understands, and ffmpeg may.
        guard let entry, entry.duration > 0 || !entry.title.isEmpty || !entry.artist.isEmpty
                || !entry.album.isEmpty || !entry.trackNumber.isEmpty else { return nil }
        // A file without a title is shown by its name, as the other formats are.
        if entry.title.isEmpty {
            var named = entry
            named.title = url.deletingPathExtension().lastPathComponent
            return named
        }
        return entry
    }

    public static func thumbnailURL(_ hash: String, in directory: URL = coverDirectory) -> URL {
        directory.appendingPathComponent(hash + ".jpg")
    }

    /// A 320 px JPEG of the cover, written once per distinct picture.
    public static func writeThumbnail(_ data: Data, hash: String, in directory: URL) {
        let url = thumbnailURL(hash, in: directory)
        guard !FileManager.default.fileExists(atPath: url.path),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 320]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }
}

/// Covers fetched online for albums that have none, by album (title and artist). Kept on the Mac, never in a library.
/// An empty value means "searched, nothing found": the album is not asked for again by the batch search.
public enum LibraryOnlineCovers {
    static func file(in directory: URL) -> URL { directory.appendingPathComponent("online-covers.json") }

    public static func load(in directory: URL = LibraryIndex.supportDirectory) -> [String: String] {
        guard let data = try? Data(contentsOf: file(in: directory)) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    public static func save(_ covers: [String: String], in directory: URL = LibraryIndex.supportDirectory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(covers) { try? data.write(to: file(in: directory), options: .atomic) }
    }

    /// Keeps the picture as a thumbnail in the cover cache and returns its hash, or nil if it is not an image.
    public static func keep(_ picture: Data, in covers: URL = LibraryIndex.coverDirectory) -> String? {
        let hash = ImageInspector.sha256(picture)
        try? FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
        LibraryIndex.writeThumbnail(picture, hash: hash, in: covers)
        return FileManager.default.fileExists(atPath: LibraryIndex.thumbnailURL(hash, in: covers).path) ? hash : nil
    }

    /// The names to search an album by: no artist for a compilation.
    public static func query(for album: LibraryAlbum) -> (album: String, artist: String) {
        (LibraryGrouper.stripDisc(album.title), album.isCompilation || album.artist == LibraryGrouper.variousArtists ? "" : album.artist)
    }
}

/// Turns library albums into an import plan: one folder per album on the card.
public enum LibrarySender {
    /// "Artist - Album (2001)"; a compilation is "Album (2001)".
    public static func folderName(for album: LibraryAlbum, year: String = "") -> String {
        let various = album.isCompilation || album.artist == LibraryGrouper.variousArtists
        var name = album.artist.isEmpty || various ? album.title : "\(album.artist) - \(album.title)"
        let year = album.year.count == 4 ? album.year : year
        if year.count == 4 { name += " (\(year))" }
        return FATName.sanitize(name)
    }

    /// The name of the album's folder in the collection, kept as it is by a profile that does not rename.
    static func albumFolderName(for album: LibraryAlbum) -> String {
        FATName.sanitize((album.root as NSString).lastPathComponent)
    }

    /// The folders between the album's own folder and a track, kept as they are: "Disc 2", for one.
    static func folders(of track: LibraryTrack, under albumRoot: String) -> [String] {
        let base = albumRoot.hasSuffix("/") ? albumRoot : albumRoot + "/"
        guard track.folder.hasPrefix(base) else { return [] }
        return track.folder.dropFirst(base.count).split(separator: "/").map { FATName.sanitize(String($0)) }
    }

    /// What stands between the number and the title in the names of the files sent: "01 - Titre.mp3".
    public static let defaultSeparator = " - "
    /// The choices offered in the settings, with an example each.
    public static let separators: [(value: String, example: String)] = [
        (" - ", L("01 - Title.mp3")), (" ", L("01 Title.mp3")), (". ", L("01. Title.mp3")), ("_", L("01_Title.mp3")), ("-", L("01-Title.mp3")),
    ]

    public struct Result: Sendable {
        public var plan: ImportPlan
        /// Albums left out because the card already has them.
        public var alreadyThere: [LibraryAlbum]
    }

    /// `existing` holds the match keys of the albums already on the card; `completions`, by match key, what was found
    /// online for the albums that lack something. Reads nothing but the kept pictures, writes nothing.
    /// `own`, by album id: the folder an album was given on this drive before; it goes back there.
    public static func plan(_ albums: [LibraryAlbum], root: URL, existing: Set<String> = [], converterAvailable: Bool,
                            ffmpeg: URL? = RetroMusic.decoder, freeBytes: Int64? = nil, completions: [String: AlbumCompletion] = [:],
                            separator: String = LibrarySender.defaultSeparator, reserved: Set<String> = [], own: [String: String] = [:],
                            picture: (String) -> Data? = { SendCompletion.picture($0) }) -> Result {
        var plan = ImportPlan(root: root)
        plan.freeBytes = freeBytes ?? Importer.freeSpace(at: root)
        var skipped: [LibraryAlbum] = []
        let profile = Profile.current
        // Two albums whose names come to the same folder ("Live" twice, two editions) each get their own.
        // `reserved`: the folders, in lower case, that albums planned earlier were given.
        var folders = reserved
        for album in albums {
            if existing.contains(album.matchKey) { skipped.append(album); continue }
            let known = completions[album.matchKey]
            let year = album.year.count == 4 ? album.year : (known?.year ?? "")
            // A profile that does not rename keeps the album's own folder name and the folders inside it.
            let wanted = profile.renamesFiles ? folderName(for: album, year: year) : albumFolderName(for: album)
            var folderName = wanted
            if let given = own[album.id], folders.insert(given.lowercased()).inserted {
                folderName = given
            } else {
                var edition = 2
                while !folders.insert(folderName.lowercased()).inserted, edition < 1000 {
                    folderName = FATName.sanitize("\(wanted.prefix(180)) (\(edition))")
                    edition += 1
                }
            }
            let folder = root.appendingPathComponent(folderName, isDirectory: true)
            if profile.embedsCovers, album.ownCoverHash.isEmpty, let data = picture(known?.pictureHash ?? "") { plan.covers[folder.path] = data }
            let positions = SendCompletion.positions(album)
            let various = album.isCompilation || album.artist == LibraryGrouper.variousArtists
            let multi = album.discs.count > 1
            // The same width for every file of the album: "007" sorts with "100".
            let wide = positions.values.contains { $0.number >= 100 }
            var taken: Set<String> = []
            func takenKey(_ folder: URL, _ name: String) -> String { folder.standardizedFileURL.path.lowercased() + "/" + name.lowercased() }
            for track in album.tracks {
                guard let kind = track.kind else { plan.ignoredCount += 1; continue }
                if kind == .retro && !RetroMusic.canDecode(track.url.pathExtension, ffmpeg: ffmpeg) {
                    plan.unconvertible.append(track.url)
                    continue
                }
                // A track of a CUE sheet is a passage of a file: it always becomes an MP3 of its own.
                // A profile that does not convert formats converts nothing, whatever the format.
                var needsConversion = profile.convertsFormats && (track.cue != nil || !profile.reads(kind))
                if needsConversion && !converterAvailable { plan.unconvertible.append(track.url); continue }
                if converterAvailable, kind == .mp3, profile.shrinks(track.bitrate) { needsConversion = true }

                let position = positions[track.id] ?? (track.disc, track.number ?? 1)
                var title = track.title.trimmingCharacters(in: .whitespaces)
                if title.isEmpty { title = known?.titles[SendCompletion.key(disc: position.disc, number: position.number)] ?? "" }
                if title.isEmpty { title = TitleGuess.title(fileName: track.fileName, artist: track.artist.isEmpty ? album.artist : track.artist) }
                if title.isEmpty { title = (track.fileName as NSString).deletingPathExtension }

                // A profile that does not rename keeps the file's name and its folder in the collection.
                var trackFolder = folder
                var name: String
                if profile.renamesFiles {
                    // "02" sorts before "11": two digits at least, three for a disc of a hundred tracks.
                    let width = wide ? 3 : 2
                    let number = String(format: "%0\(width)d", position.number)
                    let separator = kind == .retro ? " " : separator
                    let ext = needsConversion ? "mp3" : (track.fileName as NSString).pathExtension
                    name = FATName.sanitize("\(multi ? "\(position.disc)-" : "")\(number)\(separator)\(title).\(ext)")
                    // Two files with the same number and title are both sent: the second says so in its name.
                    // The mark goes after a title cut short enough to keep it: a long name is cut at its end.
                    var copy = 2
                    while taken.contains(takenKey(trackFolder, name)), copy < 1000 {
                        name = FATName.sanitize("\(multi ? "\(position.disc)-" : "")\(number)\(separator)\(title.prefix(150)) (\(copy)).\(ext)")
                        copy += 1
                    }
                    taken.insert(takenKey(trackFolder, name))
                } else {
                    for part in LibrarySender.folders(of: track, under: album.root) {
                        trackFolder = trackFolder.appendingPathComponent(part, isDirectory: true)
                    }
                    // A file that is converted becomes an MP3: its extension has to say so.
                    name = FATName.sanitize(needsConversion ? (track.fileName as NSString).deletingPathExtension + ".mp3" : track.fileName)
                    guard taken.insert(takenKey(trackFolder, name)).inserted else {
                        // The tracks of one long file cut by a cue sheet are that one file: it is sent once.
                        if track.cue == nil { plan.conflicts.append(track.url) }
                        continue
                    }
                }
                let destination = trackFolder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: destination.path) {
                    plan.conflicts.append(track.url)
                    continue
                }
                // A converted file takes the room of its MP3, not of its source (a WAV is huge).
                if needsConversion, kind == .other || track.cue != nil {
                    plan.totalBytes += Int64(Double(track.duration) / 1000 * Double(Profile.current.audioQuality.kbps) * 125) + 150_000
                } else {
                    plan.totalBytes += track.retro?.estimatedMP3Bytes ?? track.size
                }
                var item = ImportPlan.Item(source: track.url, destinationFolder: trackFolder, destinationName: name,
                                           needsConversion: needsConversion, originFolder: URL(fileURLWithPath: track.folder, isDirectory: true))
                item.retro = track.retro
                item.cue = track.cue
                // A profile that does not complete tags sends them as they are.
                if profile.completesTags {
                    item.fill["TITLE"] = title
                    item.fill["TRACKNUMBER"] = String(position.number)
                    if multi { item.fill["DISCNUMBER"] = String(position.disc) }
                    // One disc: a disc number left on a few files must not split the album on the player.
                    else if album.strayDiscs { item.set["DISCNUMBER"] = "" }
                    if !album.artist.isEmpty, !various { item.fill["ARTIST"] = album.artist }
                    if !album.genre.isEmpty, album.genre != Genres.none { item.fill["GENRE"] = album.genre }
                    if !album.title.isEmpty { item.set["ALBUM"] = album.title }
                    // The flag players use to keep a compilation as one album.
                    if various { item.fill["ALBUMARTIST"] = "Various Artists"; item.set["COMPILATION"] = "1" }
                    else if !album.artist.isEmpty { item.set["ALBUMARTIST"] = album.artist }
                    // A full date that starts with the right year is left as it is.
                    if year.count == 4, !track.year.hasPrefix(year) { item.set["DATE"] = year }
                }
                plan.items.append(item)
            }
        }
        return Result(plan: plan, alreadyThere: skipped)
    }
}

extension LibraryTrack {
    /// The same file as the player and the card views know tracks. Nil for a format the app does not handle.
    public var asTrack: Track? {
        guard let kind else { return nil }
        return Track(retro: retro, cue: cue, genre: genre, url: url, kind: kind, title: title, artist: artist, album: album, albumArtist: albumArtist,
                     trackNumber: trackNumber, year: year, sampleRate: 0, lengthMilliseconds: duration,
                     bitrate: bitrate, fileSize: size, flacHasID3v2: false, pictures: [],
                     playOnly: kind == .retro || kind == .other)
    }
}
