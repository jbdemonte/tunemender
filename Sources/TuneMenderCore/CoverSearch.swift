import Foundation

/// Minimal HTTP access, so tests can answer without a network.
public protocol HTTPClient: Sendable {
    /// Returns the body and the HTTP status code.
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int)
}

public struct URLSessionHTTPClient: HTTPClient {
    public init() {}
    public func get(_ url: URL, headers: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

public struct CoverCandidate: Identifiable, Sendable {
    public var id: String { "\(kind)/\(mbid)" }
    /// "release" or "release-group": the Cover Art Archive path the picture comes from.
    public let kind: String
    public let mbid: String
    public let title: String
    public let artist: String
    public let year: String
    public let country: String
    public let trackCount: Int
    public let thumbnail: Data
}

public enum CoverSearchError: Error, LocalizedError {
    case http(Int)
    case badResponse
    case noPicture

    public var errorDescription: String? {
        switch self {
        case .http(503): return L("MusicBrainz is temporarily unavailable")
        case .http(let code): return L("The service answered %@", "\(code)")
        case .badResponse: return L("Unreadable answer")
        case .noPicture: return L("Image not found")
        }
    }
}

/// Finds album covers the way MusicBrainz Picard does: MusicBrainz for the release, Cover Art Archive for the picture.
/// Only the album and artist names leave the machine, and only when the user asks.
public actor CoverSearch {
    public static let appVersion = "0.1"
    static let variousArtists: Set<String> = ["various", "various artists", "va", "divers"]

    private let http: HTTPClient
    private let userAgent: String
    private let minimumInterval: TimeInterval
    private let now: @Sendable () -> TimeInterval
    private let sleep: @Sendable (TimeInterval) async -> Void

    /// `contact` (a URL or address chosen by the user) is appended to the User-Agent when not empty.
    public init(http: HTTPClient = URLSessionHTTPClient(), contact: String = "",
                minimumInterval: TimeInterval = 1.0,
                now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSinceReferenceDate },
                sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.http = http
        self.userAgent = CoverSearch.userAgent(contact: contact)
        self.minimumInterval = minimumInterval
        self.now = now
        self.sleep = sleep
    }

    public static func userAgent(contact: String) -> String {
        let trimmed = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "TuneMender/\(appVersion)" : "TuneMender/\(appVersion) ( \(trimmed) )"
    }

    static func escapeLucene(_ text: String) -> String {
        let special = Set("+-&|!(){}[]^\"~*?:\\/")
        return String(text.flatMap { special.contains($0) ? ["\\", $0] : [$0] })
    }

    /// Lucene query; compilations are searched by title alone.
    public static func query(album: String, artist: String) -> String {
        let release = "release:\"\(escapeLucene(album.trimmingCharacters(in: .whitespaces)))\""
        let trimmedArtist = artist.trimmingCharacters(in: .whitespaces)
        if trimmedArtist.isEmpty || variousArtists.contains(trimmedArtist.lowercased()) { return release }
        return "\(release) AND artist:\"\(escapeLucene(trimmedArtist))\""
    }

    /// Queries to try in turn, from exact to loose, until one gives a cover:
    /// the exact names, then the title without the artist's name ("Cabrel 77-87" is filed as "77-87"),
    /// then any release sharing words with the title.
    public static func queries(album: String, artist: String) -> [String] {
        var result = [query(album: album, artist: artist)]
        let words = album.split(whereSeparator: \.isWhitespace).map(String.init)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespaces)
        let named = !trimmedArtist.isEmpty && !variousArtists.contains(trimmedArtist.lowercased())
        let artistWords = named ? trimmedArtist.split(whereSeparator: \.isWhitespace).map(String.init) : []
        let lowered = Set(artistWords.map { $0.lowercased() })
        let stripped = words.filter { !lowered.contains($0.lowercased()) }
        if !stripped.isEmpty, stripped.count < words.count {
            result.append(query(album: stripped.joined(separator: " "), artist: artist))
        }
        if words.count > 1 || named {
            var loose = "release:(\(words.map(escapeLucene).joined(separator: " ")))"
            if named { loose += " AND artist:(\(artistWords.map(escapeLucene).joined(separator: " ")))" }
            result.append(loose)
        }
        return result
    }

    public static func searchURL(album: String, artist: String) -> URL {
        searchURL(query: query(album: album, artist: artist))
    }

    public static func searchURL(query: String) -> URL {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/")!
        components.queryItems = [
            URLQueryItem(name: "fmt", value: "json"), URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "query", value: query),
        ]
        return components.url!
    }

    struct Release: Decodable {
        struct Credit: Decodable { let name: String?; let joinphrase: String? }
        struct Group: Decodable { let id: String }
        let id: String
        let title: String?
        let date: String?
        let country: String?
        let trackCount: Int?
        let artistCredit: [Credit]?
        let releaseGroup: Group?
        /// How well the release matches the query, out of 100.
        let score: Int?

        enum CodingKeys: String, CodingKey {
            case id, title, date, country, score
            case trackCount = "track-count", artistCredit = "artist-credit", releaseGroup = "release-group"
        }
    }
    struct SearchResponse: Decodable { let releases: [Release] }

    /// MusicBrainz allows one request a second, counted from the end of the previous one.
    /// It also answers 503 "busy" to about one request in two when its limit shared by all applications is
    /// reached (measured: `X-RateLimit-Zone: global`, `Retry-After: 1`), whatever our own pace. Such a refusal
    /// costs nothing: ask again after a second, then a little longer, eight times at most (16 s in all).
    /// Answers are kept: the same search asked twice in a row goes out once.
    private var answers: [URL: Data] = [:]

    /// Several searches may run at once (covers in the background, an album being sent): each request books
    /// the next free second before waiting, so that together they never go faster than one a second.
    private var nextSlot: TimeInterval = 0
    private func waitForTurn() async {
        let time = now()
        let slot = max(time, nextSlot)
        nextSlot = slot + minimumInterval
        if slot > time { await sleep(slot - time) }
    }

    private func musicBrainz(_ url: URL) async throws -> Data {
        if let known = answers[url] { return known }
        var status = 0
        for attempt in 0..<9 {
            if attempt > 0 { await sleep(Double((attempt + 1) / 2)) }
            await waitForTurn()
            let (data, code) = try await http.get(url, headers: ["User-Agent": userAgent, "Accept": "application/json"])
            if code == 200 {
                if answers.count > 200 { answers.removeAll() }
                answers[url] = data
                return data
            }
            status = code
            if code != 503 { break }
        }
        throw CoverSearchError.http(status)
    }

    private func coverArt(_ kind: String, _ mbid: String, _ size: String) async throws -> Data? {
        let url = URL(string: "https://coverartarchive.org/\(kind)/\(mbid)/\(size)")!
        let (data, status) = try await http.get(url, headers: ["User-Agent": userAgent])
        if status == 404 { return nil }
        guard status == 200 else { throw CoverSearchError.http(status) }
        return data
    }

    /// Releases matching the names that have a front cover, with their thumbnails.
    public func search(album: String, artist: String) async throws -> [CoverCandidate] {
        for query in CoverSearch.queries(album: album, artist: artist) {
            let found = try await search(query: query)
            if !found.isEmpty { return found }
        }
        return []
    }

    private func search(query: String) async throws -> [CoverCandidate] {
        let data = try await musicBrainz(CoverSearch.searchURL(query: query))
        guard let response = try? JSONDecoder().decode(SearchResponse.self, from: data) else {
            throw CoverSearchError.badResponse
        }
        func candidate(_ release: Release, kind: String, mbid: String, thumbnail: Data) -> CoverCandidate {
            CoverCandidate(kind: kind, mbid: mbid, title: release.title ?? "",
                           artist: (release.artistCredit ?? []).compactMap(\.name).joined(separator: ", "),
                           year: String((release.date ?? "").prefix(4)), country: release.country ?? "",
                           trackCount: release.trackCount ?? 0, thumbnail: thumbnail)
        }
        var result: [CoverCandidate] = []
        for release in response.releases {
            if let thumbnail = try await coverArt("release", release.id, "front-250") {
                result.append(candidate(release, kind: "release", mbid: release.id, thumbnail: thumbnail))
            }
        }
        if result.isEmpty {
            var seen: Set<String> = []
            for release in response.releases {
                guard let group = release.releaseGroup?.id, seen.insert(group).inserted else { continue }
                if let thumbnail = try await coverArt("release-group", group, "front-250") {
                    result.append(candidate(release, kind: "release-group", mbid: group, thumbnail: thumbnail))
                }
            }
        }
        return result
    }

    /// For a whole library, without anyone to choose: the front cover of the best-matching release, 500 px,
    /// or nil. Only releases MusicBrainz scores at least `minimumScore` out of 100 are trusted.
    public func bestCover(album: String, artist: String, minimumScore: Int = 90) async throws -> Data? {
        for query in CoverSearch.queries(album: album, artist: artist) {
            let data = try await musicBrainz(CoverSearch.searchURL(query: query))
            guard let response = try? JSONDecoder().decode(SearchResponse.self, from: data) else { throw CoverSearchError.badResponse }
            let trusted = response.releases.filter { ($0.score ?? 100) >= minimumScore }.prefix(5)
            for release in trusted {
                if let picture = try await coverArt("release", release.id, "front-500") { return picture }
            }
            var seen: Set<String> = []
            for release in trusted {
                guard let group = release.releaseGroup?.id, seen.insert(group).inserted else { continue }
                if let picture = try await coverArt("release-group", group, "front-500") { return picture }
            }
        }
        return nil
    }

    /// The full picture of a candidate: 1200 px if the archive has it, else the original.
    public func download(_ candidate: CoverCandidate) async throws -> Data {
        if let data = try await coverArt(candidate.kind, candidate.mbid, "front-1200") { return data }
        if let data = try await coverArt(candidate.kind, candidate.mbid, "front") { return data }
        throw CoverSearchError.noPicture
    }

    // MARK: Text tags

    /// Releases matching the names, with or without a cover, from exact to loose like `search`.
    public func releases(album: String, artist: String) async throws -> [ReleaseSummary] {
        for query in CoverSearch.queries(album: album, artist: artist) {
            let data = try await musicBrainz(CoverSearch.searchURL(query: query))
            guard let response = try? JSONDecoder().decode(SearchResponse.self, from: data) else {
                throw CoverSearchError.badResponse
            }
            if !response.releases.isEmpty {
                return response.releases.map {
                    ReleaseSummary(mbid: $0.id, title: $0.title ?? "", artist: CoverSearch.join($0.artistCredit),
                                   year: String(($0.date ?? "").prefix(4)), country: $0.country ?? "", trackCount: $0.trackCount ?? 0,
                                   score: $0.score ?? 100)
                }
            }
        }
        return []
    }

    static func join(_ credits: [Release.Credit]?) -> String {
        (credits ?? []).map { ($0.name ?? "") + ($0.joinphrase ?? "") }.joined()
    }

    struct DetailsResponse: Decodable {
        struct Medium: Decodable {
            struct Item: Decodable {
                let position: Int?
                let title: String?
                let length: Int?
                let artistCredit: [Release.Credit]?
                enum CodingKeys: String, CodingKey { case position, title, length, artistCredit = "artist-credit" }
            }
            let position: Int?
            let tracks: [Item]?
        }
        let id: String
        let title: String?
        let date: String?
        let artistCredit: [Release.Credit]?
        let media: [Medium]?
        enum CodingKeys: String, CodingKey { case id, title, date, media, artistCredit = "artist-credit" }
    }

    public static func detailsURL(_ mbid: String) -> URL {
        URL(string: "https://musicbrainz.org/ws/2/release/\(mbid)?inc=recordings+artist-credits&fmt=json")!
    }

    /// The official track list of a release.
    public func details(_ mbid: String) async throws -> ReleaseDetails {
        let data = try await musicBrainz(CoverSearch.detailsURL(mbid))
        guard let response = try? JSONDecoder().decode(DetailsResponse.self, from: data) else {
            throw CoverSearchError.badResponse
        }
        let albumArtist = CoverSearch.join(response.artistCredit)
        var tracks: [ReleaseTrack] = []
        for (index, medium) in (response.media ?? []).enumerated() {
            for (offset, item) in (medium.tracks ?? []).enumerated() {
                let artist = CoverSearch.join(item.artistCredit)
                tracks.append(ReleaseTrack(disc: medium.position ?? index + 1, position: item.position ?? offset + 1,
                                           title: item.title ?? "", artist: artist.isEmpty ? albumArtist : artist,
                                           lengthMilliseconds: item.length ?? 0))
            }
        }
        return ReleaseDetails(mbid: response.id, title: response.title ?? "", artist: albumArtist,
                              year: String((response.date ?? "").prefix(4)), tracks: tracks)
    }
}

public struct ReleaseSummary: Identifiable, Sendable {
    public var id: String { mbid }
    public let mbid: String
    public let title: String
    public let artist: String
    public let year: String
    public let country: String
    public let trackCount: Int
    /// How well the release matches the query, out of 100.
    public var score = 100
}

public struct ReleaseTrack: Equatable, Sendable {
    public let disc: Int
    public let position: Int
    public let title: String
    public let artist: String
    public let lengthMilliseconds: Int

    public init(disc: Int, position: Int, title: String, artist: String, lengthMilliseconds: Int) {
        self.disc = disc; self.position = position; self.title = title; self.artist = artist
        self.lengthMilliseconds = lengthMilliseconds
    }
}

public struct ReleaseDetails: Equatable, Sendable {
    public let mbid: String
    public let title: String
    public let artist: String
    public let year: String
    public let tracks: [ReleaseTrack]

    public init(mbid: String, title: String, artist: String, year: String, tracks: [ReleaseTrack]) {
        self.mbid = mbid; self.title = title; self.artist = artist; self.year = year; self.tracks = tracks
    }

    /// Pairs the files of a folder with the official tracks.
    /// The disc is the one with as many tracks as the folder and the closest durations; without such a disc,
    /// all discs are taken in a row. Files are paired by their track number when the numbers are 1…n, else in order.
    public func match(_ files: [Track]) -> [URL: ReleaseTrack] {
        guard !files.isEmpty else { return [:] }
        let numbers = files.map { Int($0.trackNumber.prefix { $0.isNumber }) ?? 0 }
        let numbered = Set(numbers) == Set(1...files.count)
        let ordered = numbered ? zip(files, numbers).sorted { $0.1 < $1.1 }.map(\.0) : files

        let discs = Dictionary(grouping: tracks, by: \.disc).values
            .map { $0.sorted { $0.position < $1.position } }
            .filter { $0.count == files.count }
        func distance(_ disc: [ReleaseTrack]) -> Int {
            zip(ordered, disc).reduce(0) { total, pair in
                let (file, track) = pair
                guard file.lengthMilliseconds > 0, track.lengthMilliseconds > 0 else { return total + 5_000 }
                return total + abs(file.lengthMilliseconds - track.lengthMilliseconds)
            }
        }
        let chosen = discs.min { distance($0) < distance($1) }
            ?? tracks.sorted { ($0.disc, $0.position) < ($1.disc, $1.position) }
        var result: [URL: ReleaseTrack] = [:]
        for (file, track) in zip(ordered, chosen) { result[file.url] = track }
        return result
    }
}
