import Foundation

/// What was found online for an album that lacks titles, a year or a cover. Kept so that an album is searched once.
public struct AlbumCompletion: Codable, Sendable, Equatable {
    public var year = ""
    /// Official titles by "disc-number".
    public var titles: [String: String] = [:]
    /// SHA-256 of the full front cover kept in `SendCompletion.pictureDirectory`, or "".
    public var pictureHash = ""

    public init(year: String = "", titles: [String: String] = [:], pictureHash: String = "") {
        self.year = year; self.titles = titles; self.pictureHash = pictureHash
    }
}

/// Completes the copies sent to the card. Nothing here touches the collection.
public enum SendCompletion {
    public struct Needs: Sendable, Equatable {
        public var titles = 0
        public var year = false
        public var cover = false
        public var isEmpty: Bool { titles == 0 && !year && !cover }
        public init(titles: Int = 0, year: Bool = false, cover: Bool = false) {
            self.titles = titles; self.year = year; self.cover = cover
        }
    }

    /// What the files of the album do not say themselves.
    public static func needs(_ album: LibraryAlbum) -> Needs {
        Needs(titles: album.tracks.filter { $0.title.trimmingCharacters(in: .whitespaces).isEmpty }.count,
              year: album.year.count != 4, cover: album.ownCoverHash.isEmpty)
    }

    public static func key(disc: Int, number: Int) -> String { "\(disc)-\(number)" }

    /// Position of every track: its tags, else its rank on its disc.
    public static func positions(_ album: LibraryAlbum) -> [String: (disc: Int, number: Int)] {
        var result: [String: (disc: Int, number: Int)] = [:]
        for disc in album.discs {
            for (index, track) in album.tracks.filter({ $0.disc == disc }).enumerated() {
                result[track.id] = (disc, track.number ?? index + 1)
            }
        }
        return result
    }

    // MARK: Cache

    static func file(in directory: URL) -> URL { directory.appendingPathComponent("online-info.json") }

    public static func load(in directory: URL = LibraryIndex.supportDirectory) -> [String: AlbumCompletion] {
        guard let data = try? Data(contentsOf: file(in: directory)) else { return [:] }
        return (try? JSONDecoder().decode([String: AlbumCompletion].self, from: data)) ?? [:]
    }

    public static func save(_ known: [String: AlbumCompletion], in directory: URL = LibraryIndex.supportDirectory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(known) { try? data.write(to: file(in: directory), options: .atomic) }
    }

    public static var pictureDirectory: URL { LibraryIndex.supportDirectory.appendingPathComponent("online-pictures", isDirectory: true) }

    /// Keeps a full picture and returns its hash.
    @discardableResult
    public static func keepPicture(_ data: Data, in directory: URL = pictureDirectory) -> String {
        let hash = ImageInspector.sha256(data)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(hash), options: .atomic)
        return hash
    }

    /// True when the picture is kept, without reading it.
    public static func hasPicture(_ hash: String, in directory: URL = pictureDirectory) -> Bool {
        !hash.isEmpty && FileManager.default.fileExists(atPath: directory.appendingPathComponent(hash).path)
    }

    public static func picture(_ hash: String, in directory: URL = pictureDirectory) -> Data? {
        hash.isEmpty ? nil : try? Data(contentsOf: directory.appendingPathComponent(hash))
    }

    // MARK: Online

    /// Asks MusicBrainz for what the album lacks. Only the album title and artist are sent.
    /// A release is trusted when it scores at least `minimumScore`; titles also need the same number of tracks.
    public static func fetch(_ album: LibraryAlbum, needs: Needs, search: CoverSearch, minimumScore: Int = 90,
                             pictures: URL = pictureDirectory) async throws -> AlbumCompletion {
        var found = AlbumCompletion()
        let names = LibraryOnlineCovers.query(for: album)
        if needs.titles > 0 || needs.year {
            let trusted = try await search.releases(album: names.album, artist: names.artist).filter { $0.score >= minimumScore }
            let same = trusted.filter { $0.trackCount == album.tracks.count }
            // Several editions come back: the year most of them agree on, those with our track count first.
            func commonYear(_ list: [ReleaseSummary]) -> String? {
                let years = Dictionary(grouping: list.map(\.year).filter { $0.count == 4 }, by: { $0 })
                return years.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
            }
            if needs.year { found.year = commonYear(same) ?? commonYear(trusted) ?? "" }
            if needs.titles > 0 {
                // Another compilation may have the same name and track count: the track lengths must agree.
                for release in same.prefix(4) {
                    let details = try await search.details(release.mbid)
                    if let titles = titles(of: details, fitting: album) { found.titles = titles; break }
                }
            }
        }
        if needs.cover, let picture = try await search.bestCover(album: names.album, artist: names.artist, minimumScore: minimumScore) {
            found.pictureHash = keepPicture(picture, in: pictures)
        }
        return found
    }

    /// The titles of the release by "disc-number", if it is the same record as the album: as many tracks, and
    /// every track whose length is known on both sides within `tolerance` — at least half of them must be comparable.
    static func titles(of details: ReleaseDetails, fitting album: LibraryAlbum, tolerance: Int = 5_000) -> [String: String]? {
        guard details.tracks.count == album.tracks.count else { return nil }
        var official: [String: ReleaseTrack] = [:]
        for track in details.tracks { official[key(disc: track.disc, number: track.position)] = track }
        let positions = positions(album)
        var compared = 0
        for track in album.tracks {
            guard let position = positions[track.id], let match = official[key(disc: position.disc, number: position.number)] else { return nil }
            guard track.duration > 0, match.lengthMilliseconds > 0 else { continue }
            if abs(track.duration - match.lengthMilliseconds) > tolerance { return nil }
            compared += 1
        }
        guard compared * 2 >= album.tracks.count else { return nil }
        return official.mapValues(\.title).filter { !$0.value.isEmpty }
    }

    // MARK: Summary

    /// What the copy gains and what it will still lack, in words, for the summary before sending.
    public static func summary(_ album: LibraryAlbum, known: AlbumCompletion?) -> (gains: [String], lacks: [String]) {
        let needs = needs(album)
        var gains: [String] = [], lacks: [String] = []
        if needs.titles > 0 {
            let positions = positions(album)
            let online = album.tracks.filter { track in
                guard track.title.trimmingCharacters(in: .whitespaces).isEmpty, let position = positions[track.id] else { return false }
                return known?.titles[key(disc: position.disc, number: position.number)] != nil
            }.count
            if online > 0 { gains.append(online == 1 ? L("1 title found online") : L("%@ titles found online", "\(online)")) }
            let named = needs.titles - online
            if named > 0 { gains.append(named == 1 ? L("1 title taken from the file name") : L("%@ titles taken from the file names", "\(named)")) }
        }
        if needs.year {
            if let year = known?.year, year.count == 4 { gains.append(L("year %@ found online", "\(year)")) } else { lacks.append(L("year")) }
        }
        if needs.cover {
            if let hash = known?.pictureHash, !hash.isEmpty { gains.append(L("cover found online")) } else { lacks.append(L("cover")) }
        }
        return (gains, lacks)
    }
}
