import Foundation

/// Genre tags as people write them, tidied into a handful of families.
public enum Genres {
    /// The families, by their English name, with the French name earlier versions saved.
    static let names: [(english: String, french: String)] = [
        ("Rock", "Rock"), ("Pop", "Pop"), ("Hip-hop / Rap", "Hip-hop / Rap"), ("Electronic", "Électro"), ("Jazz", "Jazz"),
        ("Classical", "Classique"), ("Soul / Funk / R&B", "Soul / Funk / R&B"), ("Reggae", "Reggae"), ("Metal", "Metal"),
        ("French chanson", "Chanson française"), ("Soundtracks", "Musiques de film"), ("Blues", "Blues"), ("Country / Folk", "Country / Folk"),
        ("World music", "Musiques du monde"), ("Latin", "Latino"), ("Children", "Enfants"), ("Other", "Autres"), ("No genre", "Sans genre"),
    ]
    /// Shown, compared and written in the language of the application.
    public static let none = L("No genre")
    public static let other = L("Other")
    public static let families = [L("Rock"), L("Pop"), L("Hip-hop / Rap"), L("Electronic"), L("Jazz"), L("Classical"), L("Soul / Funk / R&B"),
                                  L("Reggae"), L("Metal"), L("French chanson"), L("Soundtracks"), L("Blues"), L("Country / Folk"),
                                  L("World music"), L("Latin"), L("Children"), other]

    /// What is saved for a family chosen by hand: its English name, whatever the language shown.
    public static func saved(_ family: String) -> String { names.first { L($0.english) == family }?.english ?? family }
    /// The family a saved value names: English names, and the French ones of earlier versions.
    public static func shown(_ saved: String) -> String {
        names.first { $0.english == saved || $0.french == saved }.map { L($0.english) } ?? saved
    }

    /// Family and the beginnings of words that send a genre there. The first family that matches wins.
    static let keywords: [(family: String, words: [String])] = [
        (L("Children"), ["kids", "jeunesse", "enfant", "children", "comptine", "berceuse", "lullab"]),
        (L("Soundtracks"), ["soundtrack", "film", "score", "ost", "bande originale", "game", "musical", "tv", "anime", "disney"]),
        (L("Classical"), ["classi", "opera", "baroque", "symphon", "orchestr", "chamber", "concerto", "choral"]),
        (L("Metal"), ["metal", "thrash", "doom", "grindcore", "metalcore"]),
        (L("Hip-hop / Rap"), ["hip hop", "hiphop", "rap", "trap", "gangsta", "grime"]),
        (L("French chanson"), ["chanson", "francais", "french", "variete", "francophone"]),
        (L("Soul / Funk / R&B"), ["soul", "funk", "r&b", "rnb", "r n b", "rhythm", "motown", "disco", "gospel"]),
        (L("Electronic"), ["dubstep", "drum & bass", "drum n bass"]),
        (L("Reggae"), ["reggae", "ska", "dancehall", "ragga", "dub"]),
        (L("Jazz"), ["jazz", "swing", "bossa", "bebop", "big band"]),
        (L("Blues"), ["blues"]),
        (L("Electronic"), ["electro", "electronic", "house", "techno", "dance", "eurodance", "trance", "edm", "dubstep", "drum", "ambient", "downtempo",
                     "chill", "lounge", "synth", "club", "breakbeat", "idm", "jungle", "hardstyle", "minimal"]),
        (L("Latin"), ["latin", "salsa", "reggaeton", "bachata", "tango", "samba", "flamenco", "cumbia", "merengue"]),
        (L("Country / Folk"), ["country", "folk", "bluegrass", "americana", "singer"]),
        (L("World music"), ["world", "celt", "africa", "afro", "arab", "orient", "rai", "india", "balkan", "ethni", "tradition", "klezmer"]),
        (L("Rock"), ["rock", "punk", "grunge", "indie", "alternati", "new wave", "britpop", "psychedel", "prog", "emo", "shoegaze", "rockabilly"]),
        (L("Pop"), ["pop", "top 40", "easy listening", "vocal", "adult contemporary", "schlager"]),
    ]

    /// Values that mean nothing.
    static let empty: Set<String> = ["", "0", "other", "unknown", "misc", "miscellaneous", "none", "genre", "undefined", "default", "n a"]
    /// Written with a slash, yet one genre.
    static let whole: Set<String> = ["r&b soul", "hip hop rap", "pop rock", "soul funk", "rock metal", "drum & bass", "drum n bass", "singer songwriter"]

    /// The ID3v1 numbers still found in old files.
    static let id3 = ["Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop", "Jazz", "Metal", "New Age", "Oldies",
                      "Other", "Pop", "R&B", "Rap", "Reggae", "Rock", "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks",
                      "Soundtrack", "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance", "Classical", "Instrumental",
                      "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise", "Alternative Rock", "Bass", "Soul", "Punk", "Space",
                      "Meditative", "Instrumental Pop", "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic",
                      "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta", "Top 40", "Christian Rap", "Pop/Funk",
                      "Jungle", "Native American", "Cabaret", "New Wave", "Psychedelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal",
                      "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"]

    /// Lower case, no accents, letters, digits and "&" only.
    static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "&" ? Character($0) : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    /// The genres a tag names, tidied: "Pop, Rock; (17)" → ["Pop", "Rock"].
    public static func clean(_ tag: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        func add(_ value: String) {
            var text = value.trimmingCharacters(in: .whitespaces)
            // "(17)", "17", "(17)Rock".
            if let match = text.range(of: #"^\(?\d{1,3}\)?"#, options: .regularExpression) {
                let digits = text[match].filter(\.isNumber)
                let rest = text[match.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { text = rest }
                else if let number = Int(digits), number > 0, number < id3.count { text = id3[number] }
                else { return }
            }
            let key = fold(text)
            guard !empty.contains(key), seen.insert(key).inserted else { return }
            result.append(text.first?.isLowercase == true && text == text.lowercased() || text == text.uppercased() && text.count > 4
                          ? text.lowercased().capitalized : text)
        }
        for part in tag.split(whereSeparator: { ";,|".contains($0) }) {
            let piece = String(part)
            if whole.contains(fold(piece)) || !piece.contains("/") { add(piece) }
            else { piece.split(separator: "/").forEach { add(String($0)) } }
        }
        return result
    }

    public static func family(_ genre: String) -> String {
        let text = " " + fold(genre)
        guard text.count > 1 else { return none }
        for entry in keywords where entry.words.contains(where: { text.contains(" " + $0) }) { return entry.family }
        return other
    }

    /// Family and precise genre of a set of tracks: the first genre of each track counts double.
    public static func of(_ tracks: [LibraryTrack]) -> (family: String, detail: String) {
        var weights: [String: Int] = [:]
        var details: [String: [String: Int]] = [:]
        for track in tracks {
            for (position, genre) in clean(track.genre ?? "").enumerated() {
                let group = family(genre)
                weights[group, default: 0] += position == 0 ? 2 : 1
                details[group, default: [:]][genre, default: 0] += 1
            }
        }
        // "Other" only when nothing better is named.
        let named = weights.filter { $0.key != other }
        guard let best = (named.isEmpty ? weights : named).max(by: { ($0.value, -order($0.key)) < ($1.value, -order($1.key)) })?.key else { return (none, "") }
        let detail = details[best]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
        return (best, fold(detail) == fold(best) ? "" : detail)
    }

    public static func order(_ family: String) -> Int { families.firstIndex(of: family) ?? families.count }

    /// Gives each album its genre: its tags, else the choice made by hand, else what its artist's other albums are.
    public static func assign(_ albums: inout [LibraryAlbum], manual: [String: String] = [:]) {
        var byArtist: [String: [String: Int]] = [:]
        for index in albums.indices {
            let found = of(albums[index].tracks)
            albums[index].genre = found.family
            albums[index].genreDetail = found.detail
            albums[index].genreDeduced = false
            if let chosen = manual[albums[index].matchKey], !chosen.isEmpty {
                albums[index].genre = chosen
                albums[index].genreDetail = ""
            }
            if albums[index].genre != none, !albums[index].isCompilation {
                byArtist[LibraryBrowse.artistKey(albums[index].artist), default: [:]][albums[index].genre, default: 0] += 1
            }
        }
        for index in albums.indices where albums[index].genre == none && !albums[index].isCompilation {
            let key = LibraryBrowse.artistKey(albums[index].artist)
            guard !key.isEmpty, let usual = byArtist[key]?.max(by: { ($0.value, -order($0.key)) < ($1.value, -order($1.key)) })?.key else { continue }
            albums[index].genre = usual
            albums[index].genreDeduced = true
        }
    }
}

/// An artist of the collection: their own albums, and the others they have a track on.
public struct LibraryArtist: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var albums: [String]
    public var appearsOn: [String]
    /// Covers of their albums, the most recent first, for a mosaic.
    public var covers: [String]
}

/// A decade of albums, or the albums whose year is unknown.
public struct LibraryDecade: Identifiable, Sendable, Equatable {
    /// 1970, 1980…; nil for the albums without a valid year.
    public let decade: Int?
    public let count: Int

    public init(decade: Int?, count: Int) {
        self.decade = decade
        self.count = count
    }

    public var id: String { decade.map { String($0) } ?? "" }
    /// "1970s", "No year".
    public var name: String { LibraryBrowse.decadeName(decade) }
}

/// A composer of the collection, with the albums that have at least one of their tracks.
public struct LibraryComposer: Identifiable, Sendable, Equatable {
    /// The key names the composer, as `artistKey` does.
    public let id: String
    public var name: String
    public var albums: [String]

    public init(id: String, name: String, albums: [String]) {
        self.id = id
        self.name = name
        self.albums = albums
    }

    public var key: String { id }
    public var count: Int { albums.count }
}

public struct LibraryHit: Identifiable, Sendable {
    public var id: String { track.id }
    public let albumID: String
    public let albumTitle: String
    public let track: LibraryTrack
}

public struct LibraryFound: Sendable {
    public var artists: [LibraryArtist] = []
    public var albums: [LibraryAlbum] = []
    public var tracks: [LibraryHit] = []
    public var isEmpty: Bool { artists.isEmpty && albums.isEmpty && tracks.isEmpty }
}

public enum LibraryBrowse {
    /// "The Offspring" = "Offspring", "AC DC" = "AC/DC", "Adèle" = "Adele".
    public static func artistKey(_ name: String) -> String {
        var words = LibraryGrouper.fold(name).split(separator: " ").map(String.init)
        if words.count > 1, ["the", "les", "le", "la"].contains(words[0]) { words.removeFirst() }
        return words.joined()
    }

    public static func isVarious(_ album: LibraryAlbum) -> Bool {
        album.isCompilation || album.artist.isEmpty || album.artist == LibraryGrouper.variousArtists
    }

    /// The four-digit year of an album, between 1900 and next year; nil when it has none.
    public static func year(of album: LibraryAlbum) -> Int? {
        let text = album.year.trimmingCharacters(in: .whitespaces)
        let digits = text.prefix(4)
        guard digits.count == 4, digits.allSatisfy(\.isNumber), let year = Int(digits) else { return nil }
        let last = Calendar.current.component(.year, from: Date()) + 1
        return year >= 1900 && year <= last ? year : nil
    }

    /// The decade of an album: 1975 → 1970.
    public static func decade(of album: LibraryAlbum) -> Int? {
        year(of: album).map { $0 / 10 * 10 }
    }

    /// "1970s", or "No year".
    public static func decadeName(_ decade: Int?) -> String {
        decade.map { L("%@s", "\($0)") } ?? L("No year")
    }

    /// The decades of the collection, the most recent first, then those without a year.
    public static func decades(from albums: [LibraryAlbum]) -> [LibraryDecade] {
        var counts: [Int: Int] = [:]
        var without = 0
        for album in albums {
            if let decade = decade(of: album) { counts[decade, default: 0] += 1 }
            else { without += 1 }
        }
        var result = counts.keys.sorted(by: >).map { LibraryDecade(decade: $0, count: counts[$0] ?? 0) }
        if without > 0 { result.append(LibraryDecade(decade: nil, count: without)) }
        return result
    }

    /// The albums of a decade, oldest year first, then by title. `nil` gathers those without a year.
    public static func albums(in decade: Int?, from albums: [LibraryAlbum]) -> [LibraryAlbum] {
        albums.filter { self.decade(of: $0) == decade }.sorted { first, second in
            let one = year(of: first) ?? Int.max
            let other = year(of: second) ?? Int.max
            if one != other { return one < other }
            let order = first.title.localizedStandardCompare(second.title)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    /// The names written in a composer tag: "Bach; Mozart" and "Bach / Mozart" give two.
    public static func composerNames(_ tag: String) -> [String] {
        tag.split(whereSeparator: { $0 == ";" || $0 == "/" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The key of a composer, as an artist is keyed.
    public static func composerKey(_ name: String) -> String { artistKey(name) }

    /// Composers with at least one album, by name; a tag naming several counts for each.
    public static func composers(from albums: [LibraryAlbum]) -> [LibraryComposer] {
        var spellings: [String: [String: Int]] = [:]
        var own: [String: [String]] = [:]
        // The same tag comes back on every track of an album: it is split and keyed once.
        var read: [String: [(name: String, key: String)]] = [:]
        for album in albums {
            var seen: Set<String> = []
            for track in album.tracks {
                guard let tag = track.composer, !tag.isEmpty else { continue }
                let names: [(name: String, key: String)]
                if let known = read[tag] { names = known }
                else {
                    names = composerNames(tag).map { ($0, composerKey($0)) }
                    read[tag] = names
                }
                for (name, key) in names {
                    guard !key.isEmpty, seen.insert(key).inserted else { continue }
                    spellings[key, default: [:]][name, default: 0] += 1
                    own[key, default: []].append(album.id)
                }
            }
        }
        return own.map { key, ids in
            let name = spellings[key]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? key
            return LibraryComposer(id: key, name: name, albums: ids)
        }
        .sorted { first, second in
            let order = first.name.localizedStandardCompare(second.name)
            return order == .orderedSame ? first.id < second.id : order == .orderedAscending
        }
    }

    /// The albums with at least one track of the composer, by artist, year, then title.
    public static func albums(by composer: String, from albums: [LibraryAlbum]) -> [LibraryAlbum] {
        let key = composerKey(composer)
        return albums.filter { album in
            album.tracks.contains { track in
                composerNames(track.composer ?? "").contains { composerKey($0) == key }
            }
        }
        .sorted { first, second in
            let artist = first.artist.localizedStandardCompare(second.artist)
            if artist != .orderedSame { return artist == .orderedAscending }
            if first.year != second.year { return first.year < second.year }
            let title = first.title.localizedStandardCompare(second.title)
            return title == .orderedSame ? first.id < second.id : title == .orderedAscending
        }
    }

    /// Artists who have at least one album of their own, by name.
    public static func artists(from albums: [LibraryAlbum]) -> [LibraryArtist] {
        var names: [String: [String: Int]] = [:]
        var own: [String: [LibraryAlbum]] = [:]
        var guest: [String: [String]] = [:]
        for album in albums {
            let owner = isVarious(album) ? "" : artistKey(album.artist)
            if !owner.isEmpty {
                names[owner, default: [:]][album.artist, default: 0] += 1
                own[owner, default: []].append(album)
            }
            for key in Set(album.tracks.map { artistKey(LibraryGrouper.primaryArtist($0.artist)) }) where !key.isEmpty && key != owner {
                guest[key, default: []].append(album.id)
            }
        }
        return own.map { key, list in
            let sorted = list.sorted { ($0.year, $0.title) > ($1.year, $1.title) }
            let name = names[key]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? key
            var covers: [String] = []
            for hash in sorted.map(\.coverHash) where !hash.isEmpty && !covers.contains(hash) { covers.append(hash) }
            return LibraryArtist(id: key, name: name, albums: sorted.map(\.id), appearsOn: guest[key] ?? [], covers: covers)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Everything searchable, folded once, so that each keystroke only compares strings.
public struct LibrarySearchIndex: Sendable {
    let artists: [(text: String, artist: LibraryArtist)]
    let albums: [(text: String, album: LibraryAlbum)]
    let tracks: [(text: String, hit: LibraryHit)]

    public init(albums: [LibraryAlbum] = [], artists: [LibraryArtist] = []) {
        self.artists = artists.map { (LibraryGrouper.fold($0.name) + " " + $0.id, $0) }
        self.albums = albums.map { album in
            let composers = album.tracks.compactMap(\.composer).filter { !$0.isEmpty }
            let text = ([album.title, album.artist, album.year, album.genre, album.genreDetail] + composers).joined(separator: " ")
            return (LibraryGrouper.fold(text), album)
        }
        self.tracks = albums.flatMap { album in
            album.tracks.map { (LibraryGrouper.fold($0.title + " " + $0.artist + " " + ($0.composer ?? "")), LibraryHit(albumID: album.id, albumTitle: album.title, track: $0)) }
        }
    }

    /// Every word typed must be found; `limit` caps the titles.
    public func find(_ query: String, limit: Int = 60) -> LibraryFound {
        let words = LibraryGrouper.fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return LibraryFound() }
        func matches(_ text: String) -> Bool { words.allSatisfy { text.contains($0) } }
        var found = LibraryFound()
        found.artists = artists.filter { matches($0.text) }.map(\.artist)
        found.albums = albums.filter { matches($0.text) }.map(\.album)
        for entry in tracks where matches(entry.text) {
            found.tracks.append(entry.hit)
            if found.tracks.count >= limit { break }
        }
        return found
    }
}

/// Deletes an album from the collection, at the user's explicit request: the only thing the app ever
/// changes on the media that hold the music.
public enum LibraryRemover {
    public struct Outcome: Sendable {
        public var freed: Int64 = 0
        /// Paths of the tracks that are gone.
        public var removed: [String] = []
        /// How many went to the trash of their volume rather than being erased.
        public var trashed = 0
        public var failures: [String] = []

        public init() {}
    }

    /// What may be cleared along with the last tracks of a folder.
    static let leftovers: Set<String> = ["nfo", "m3u", "m3u8", "cue", "log", "txt", "sfv", "url", "ini", "db", "pls", "md5", "accurip", "ffp"]

    /// Removes the album's tracks lying under `root`, then each of its folders left without music or
    /// subfolder (with the covers and notes it still holds), never `root` itself.
    public static func delete(_ album: LibraryAlbum, root: URL, useTrash: Bool = true) -> Outcome {
        let manager = FileManager.default
        let top = root.standardizedFileURL.path
        var outcome = Outcome()
        var files = Set<String>()
        for track in album.tracks where files.insert(track.path).inserted {
            let url = URL(fileURLWithPath: track.path, isDirectory: false)
            guard url.standardizedFileURL.path.hasPrefix(top + "/") else { outcome.failures.append(L("%@: outside the location", "\(track.fileName)")); continue }
            do {
                if useTrash, (try? manager.trashItem(at: url, resultingItemURL: nil)) != nil { outcome.trashed += 1 }
                else { try manager.removeItem(at: url) }
                outcome.freed += track.size
                outcome.removed.append(track.path)
            } catch {
                outcome.failures.append("\(track.fileName) : \(error.localizedDescription)")
            }
        }
        // Deepest folders first, then their parents as they empty.
        var folders = Set(album.tracks.map(\.folder))
        for folder in folders { folders.insert(URL(fileURLWithPath: folder, isDirectory: true).deletingLastPathComponent().path) }
        for folder in folders.sorted(by: { $0.count > $1.count }) {
            let path = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL.path
            guard path.hasPrefix(top + "/"), let names = try? manager.contentsOfDirectory(atPath: path) else { continue }
            var isDirectory: ObjCBool = false
            let clearable = names.allSatisfy { name in
                guard manager.fileExists(atPath: path + "/" + name, isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
                let kind = (name as NSString).pathExtension.lowercased()
                return name.hasPrefix(".") || Cleaner.imageExtensions.contains(kind) || leftovers.contains(kind)
            }
            if clearable { try? manager.removeItem(atPath: path) }
        }
        return outcome
    }
}
