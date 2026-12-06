import XCTest
@testable import TuneMenderCore

final class MusicSourceTests: XCTestCase {
    let scratch = Scratch()

    func volume(_ path: String, uuid: String? = nil, remount: String? = nil, name: String = "", capacity: Int64 = 0) -> MountedVolume {
        MountedVolume(url: URL(fileURLWithPath: path), uuid: uuid, remount: remount.flatMap(URL.init(string:)), name: name, capacity: capacity)
    }

    func testIdentities() {
        XCTAssertEqual(volume("/Volumes/SD", uuid: "ABC").identity, MediaIdentity(kind: "volume", value: "ABC"))
        XCTAssertEqual(volume("/Volumes/Music", remount: "smb://moi:secret@NAS.local/Music/").identity,
                       MediaIdentity(kind: "network", value: "smb://nas.local/Music"))
        XCTAssertEqual(volume("/Volumes/Vieux", name: "Vieux", capacity: 500).identity, MediaIdentity(kind: "named", value: "Vieux|500"))
        XCTAssertEqual(volume("/", uuid: "ROOT").identity.kind, "mac")
        // Two shares of one host are two media.
        XCTAssertNotEqual(volume("/Volumes/A", remount: "smb://u@nas/Music").identity, volume("/Volumes/B", remount: "smb://u@nas/Films").identity)
    }

    func testPlaceIsFoundUnderAnotherMountPoint() {
        let before = [volume("/"), volume("/Volumes/Music", remount: "smb://moi@nas/Music", name: "Music")]
        let place = MusicSource.make(folder: URL(fileURLWithPath: "/Volumes/Music/Rock/Live"), volumes: before)!
        XCTAssertEqual(place.subpath, "Rock/Live")
        XCTAssertEqual(place.remount, "smb://nas/Music")
        XCTAssertEqual(place.label, "Music › Rock/Live")
        let after = [volume("/"), volume("/Volumes/Music", uuid: "AUTRE"), volume("/Volumes/Music-1", remount: "smb://moi@nas/Music")]
        XCTAssertEqual(place.root(in: after, exists: { _ in true })?.path, "/Volumes/Music-1/Rock/Live")
        XCTAssertNil(place.root(in: [volume("/")], exists: { _ in true }), "medium away")
        XCTAssertNil(place.root(in: after, exists: { _ in false }), "folder gone")
        // A folder of the Mac belongs to the startup disk, the whole share has an empty path.
        XCTAssertEqual(MusicSource.make(folder: URL(fileURLWithPath: "/Users/x/Music"), volumes: before)?.media.kind, "mac")
        XCTAssertEqual(MusicSource.make(folder: URL(fileURLWithPath: "/Volumes/Music"), volumes: before)?.subpath, "")
    }

    func testIndexFollowsTheMountPoint() {
        let store = scratch.folder("store"), id = UUID()
        let tracks = [LibraryTrack(path: "/Volumes/Music/A/B/1.mp3", size: 5, genre: "Rock"), LibraryTrack(path: "/Volumes/Music/A/2.mp3"),
                      LibraryTrack(path: "/Volumes/Music-2/x.mp3")]
        SourceIndex.save(tracks, id: id, root: URL(fileURLWithPath: "/Volumes/Music"), in: store)
        XCTAssertEqual(SourceIndex.count(id, in: store), 2, "only what lies under the root")
        let moved = SourceIndex.load(id, root: URL(fileURLWithPath: "/Volumes/Music-1"), in: store)
        XCTAssertEqual(moved.map(\.path), ["/Volumes/Music-1/A/B/1.mp3", "/Volumes/Music-1/A/2.mp3"])
        XCTAssertEqual(moved[0].genre, "Rock")
        XCTAssertEqual(moved[0].size, 5)
        SourceIndex.remove(id, in: store)
        XCTAssertEqual(SourceIndex.count(id, in: store), 0)
    }

    func testIndexReadThroughASymlinkedPathIsSavedUnderItsPlace() throws {
        // "/var/…" is "/private/var/…": the tracks must still be found under the root as it was given.
        let library = scratch.folder("library"), covers = scratch.folder("covers"), store = scratch.folder("store")
        scratch.add("v23.mp3", to: library, as: "01.mp3")
        let given = URL(fileURLWithPath: library.path.replacingOccurrences(of: "/private/var/", with: "/var/"))
        let tracks = LibraryIndex.refresh(folders: [given], known: [], covers: covers).tracks
        XCTAssertEqual(tracks.count, 1)
        let id = UUID()
        SourceIndex.save(tracks, id: id, root: given, in: store)
        XCTAssertEqual(SourceIndex.load(id, root: given, in: store).map(\.fileName), ["01.mp3"])
    }

    func testCorrectionsSurviveANewMountPoint() {
        let id = UUID()
        var overrides = LibraryOverrides()
        overrides.merged = ["/Volumes/Music/A/Best of", "/Volumes/Music"]
        overrides.split = ["/Autre/part"]
        overrides.joined = [["dir:/Volumes/Music/A/Un", "/Volumes/Music/A/Deux|titre", "mb:123"]]
        let packed = PortablePaths.pack(overrides, roots: [id: URL(fileURLWithPath: "/Volumes/Music")])
        XCTAssertFalse(packed.merged.contains { $0.contains("/Volumes/Music") })
        XCTAssertEqual(packed.split, ["/Autre/part"])
        let back = PortablePaths.unpack(packed, roots: [id: URL(fileURLWithPath: "/Volumes/Music-1")])
        XCTAssertEqual(back.merged, ["/Volumes/Music-1/A/Best of", "/Volumes/Music-1"])
        XCTAssertEqual(back.joined, [["dir:/Volumes/Music-1/A/Un", "/Volumes/Music-1/A/Deux|titre", "mb:123"]])
        // Medium away: kept as written.
        XCTAssertEqual(PortablePaths.unpack(packed, roots: [:]), packed)
    }

    func testFilesIndexedBeforeGenresAreReadAgain() throws {
        let library = scratch.folder("library"), covers = scratch.folder("covers")
        scratch.add("v23.mp3", to: library, as: "01.mp3")
        var known = LibraryIndex.refresh(folders: [library], known: [], covers: covers).tracks
        XCTAssertNotNil(known[0].genre)
        XCTAssertEqual(LibraryIndex.refresh(folders: [library], known: known, covers: covers).readCount, 0)
        known[0].genre = nil
        // An old index decodes without the field.
        let old = try JSONDecoder().decode([LibraryTrack].self, from: JSONEncoder().encode(known))
        XCTAssertNil(old[0].genre)
        XCTAssertEqual(LibraryIndex.refresh(folders: [library], known: old, covers: covers).readCount, 1)
    }
}

final class LibraryRemoverTests: XCTestCase {
    let scratch = Scratch()

    func testDeleteRemovesTheAlbumAndWhatItLeavesBehind() throws {
        let root = scratch.folder("music"), covers = scratch.folder("covers")
        let cd1 = root.appendingPathComponent("Artiste/Album/CD1"), cd2 = root.appendingPathComponent("Artiste/Album/CD2")
        let other = root.appendingPathComponent("Artiste/Autre"), mixed = root.appendingPathComponent("Artiste")
        for folder in [cd1, cd2, other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        scratch.add("v23.mp3", to: cd1, as: "01.mp3")
        scratch.add("v23.mp3", to: cd2, as: "01.mp3")
        scratch.add("v23.mp3", to: other, as: "01.mp3")
        scratch.add("v23.mp3", to: mixed, as: "single.mp3")
        try Data("x".utf8).write(to: cd1.appendingPathComponent("cover.jpg"))
        try Data("x".utf8).write(to: cd2.deletingLastPathComponent().appendingPathComponent("album.nfo"))
        try Data("x".utf8).write(to: other.appendingPathComponent("livret.pdf"))

        let tracks = LibraryIndex.refresh(folders: [root], known: [], covers: covers).tracks
        func album(_ part: String) -> LibraryAlbum {
            var one = LibraryGrouper.albums(from: tracks)[0]
            one.tracks = tracks.filter { $0.path.contains(part) }
            return one
        }
        // Two discs: both folders and their parent go, with the cover and the note; the artist's folder stays.
        var outcome = LibraryRemover.delete(album("/Album/"), root: root, useTrash: false)
        XCTAssertEqual(outcome.removed.count, 2)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertGreaterThan(outcome.freed, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Artiste/Album").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: mixed.appendingPathComponent("single.mp3").path))
        // A folder that still holds something else than covers and notes is kept.
        outcome = LibraryRemover.delete(album("/Autre/"), root: root, useTrash: false)
        XCTAssertEqual(outcome.removed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.appendingPathComponent("livret.pdf").path))
        // Nothing outside the place is touched, and the place itself is never removed.
        outcome = LibraryRemover.delete(album("single"), root: other, useTrash: false)
        XCTAssertEqual(outcome.removed.count, 0)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mixed.appendingPathComponent("single.mp3").path))
        outcome = LibraryRemover.delete(album("single"), root: mixed, useTrash: false)
        XCTAssertEqual(outcome.removed.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mixed.path))
    }
}

final class GenresTests: XCTestCase {
    func testTagsFoundInTheRealCollection() {
        let expected: [(String, String)] = [
            ("Rock", "Rock"), ("pop", "Pop"), ("Hard Rock", "Rock"), ("Alternative Rock", "Rock"), ("Grunge", "Rock"), ("Rock / Metal", "Metal"),
            ("Pop/Rock", "Rock"), ("Pop, Rock, Soul", "Pop"), ("Pop, Folk", "Pop"), ("Pop/R'n'b", "Pop"),
            ("Dance", "Électro"), ("Electronic", "Électro"), ("Melodic House & Techno", "Électro"), ("Eurodance, Disco, Dance", "Électro"),
            ("R&B", "Soul / Funk / R&B"), ("R&B/Soul", "Soul / Funk / R&B"), ("Funk", "Soul / Funk / R&B"),
            ("Rap Français", "Hip-hop / Rap"), ("Hip-Hop / Rap", "Hip-hop / Rap"), ("Hip-Hop/Rap", "Hip-hop / Rap"),
            ("Kids", "Enfants"), ("Jeunesse", "Enfants"), ("French Chanson", "Chanson française"), ("Soundtrack", "Musiques de film"),
            ("Latin Music", "Latino"), ("World", "Musiques du monde"), ("Celtic, Folk", "Musiques du monde"), ("Folk", "Country / Folk"),
            ("POP;CONTEMPORARY SOUL;SOUL & FUNK;FILMS/GAMES;FILM SCORES;SOUL", "Soul / Funk / R&B"),
            ("Bossa Nova", "Jazz"), ("Dubstep", "Électro"), ("Dub", "Reggae"), ("Trap", "Hip-hop / Rap"), ("Polka", "Autres"),
            ("(17)", "Rock"), ("17", "Rock"), ("(9)Metal", "Metal"),
        ]
        for (tag, family) in expected {
            XCTAssertEqual(Genres.of([LibraryTrack(path: "/x.mp3", genre: tag)]).family, family, tag)
        }
        for nothing in ["", "0", "Other", "unknown", " ; "] {
            XCTAssertEqual(Genres.of([LibraryTrack(path: "/x.mp3", genre: nothing)]).family, Genres.none, nothing)
        }
        XCTAssertEqual(Genres.clean("Pop, Rock; pop / (17)"), ["Pop", "Rock"])
        XCTAssertEqual(Genres.clean("R&B/Soul"), ["R&B/Soul"])
        XCTAssertEqual(Genres.clean("CONTEMPORARY SOUL"), ["Contemporary Soul"])
        for family in Genres.keywords.map(\.family) { XCTAssertTrue(Genres.families.contains(family), family) }
    }

    func album(_ title: String, artist: String, genres: [String], compilation: Bool = false) -> LibraryAlbum {
        let tracks = genres.enumerated().map {
            LibraryTrack(path: "/lib/\(artist)/\(title)/\($0.offset + 1).mp3", title: "t\($0.offset)", artist: compilation ? "X\($0.offset)" : artist,
                         album: title, trackNumber: "\($0.offset + 1)", compilation: compilation, genre: $0.element)
        }
        return LibraryGrouper.albums(from: tracks)[0]
    }

    func testAlbumGenreDeductionAndChoiceByHand() {
        var albums = [album("Un", artist: "Nina", genres: ["Jazz", "Jazz", "Vocal Jazz", "Blues"]),
                      album("Deux", artist: "Nina", genres: ["", "", ""]),
                      album("Trois", artist: "Inconnu", genres: ["", ""]),
                      album("Hits", artist: "VA", genres: ["", "", "", "", ""], compilation: true),
                      album("Quatre", artist: "nina", genres: ["Soul"])]
        Genres.assign(&albums)
        XCTAssertEqual([albums[0].genre, albums[0].genreDetail], ["Jazz", "Vocal Jazz"].prefix(1) + [albums[0].genreDetail])
        XCTAssertEqual(albums[0].genre, "Jazz")
        XCTAssertFalse(albums[0].genreDeduced)
        XCTAssertEqual(albums[1].genre, "Jazz", "the artist's other albums say it")
        XCTAssertTrue(albums[1].genreDeduced)
        XCTAssertEqual(albums[2].genre, Genres.none)
        XCTAssertEqual(albums[3].genre, Genres.none, "nothing is deduced for a compilation")
        Genres.assign(&albums, manual: [albums[2].matchKey: "Reggae", albums[0].matchKey: "Blues"])
        XCTAssertEqual(albums[2].genre, "Reggae")
        XCTAssertEqual(albums[0].genre, "Blues")
        XCTAssertFalse(albums[2].genreDeduced)
    }

    func testArtistsAndSearch() {
        XCTAssertEqual(LibraryBrowse.artistKey("AC DC"), LibraryBrowse.artistKey("AC/DC"))
        XCTAssertEqual(LibraryBrowse.artistKey("The Offspring"), LibraryBrowse.artistKey("Offspring"))
        XCTAssertEqual(LibraryBrowse.artistKey("Adèle"), LibraryBrowse.artistKey("Adele"))
        XCTAssertNotEqual(LibraryBrowse.artistKey("The The"), "")

        var feat = album("Homework", artist: "Daft Punk", genres: ["House", "House"])
        feat.tracks[1].artist = "Daft Punk feat. Nina"
        var compilation = album("Hits", artist: "VA", genres: ["Pop", "Pop", "Pop", "Pop"], compilation: true)
        compilation.tracks[0].artist = "Nina"
        compilation.tracks[1].artist = "daft punk"
        var albums = [feat, album("Olympia", artist: "Nina", genres: ["Jazz"]), album("Essentials", artist: "NINA", genres: ["Jazz"]), compilation]
        albums[1].year = "1964"; albums[2].year = "2020"
        Genres.assign(&albums)
        let artists = LibraryBrowse.artists(from: albums)
        XCTAssertEqual(artists.map(\.name).count, 2, "the compilation is nobody's album")
        let nina = artists.first { $0.id == LibraryBrowse.artistKey("Nina") }!
        XCTAssertEqual(nina.albums, [albums[2].id, albums[1].id], "the most recent first")
        XCTAssertEqual(nina.appearsOn, [compilation.id], "a featuring is the main artist's track")
        XCTAssertEqual(artists.first { $0.name == "Daft Punk" }?.appearsOn, [compilation.id])

        let index = LibrarySearchIndex(albums: albums, artists: artists)
        XCTAssertEqual(index.find("daft homework").albums.map(\.title), ["Homework"])
        XCTAssertEqual(index.find("NINÀ").artists.map(\.id), [nina.id])
        XCTAssertEqual(Set(index.find("jazz").albums.map(\.title)), ["Olympia", "Essentials"], "genres are searched")
        XCTAssertEqual(index.find("t0 nina").tracks.map(\.albumTitle).sorted(), ["Essentials", "Hits", "Olympia"])
        XCTAssertTrue(index.find("  ").isEmpty)
        XCTAssertEqual(index.find("t", limit: 3).tracks.count, 3)
    }
}

final class LegacyTests: XCTestCase {
    let scratch = Scratch()

    func testTheFormerFolderIsTakenOverOnce() throws {
        let parent = scratch.folder("support")
        // Nothing there: nothing happens.
        XCTAssertFalse(Legacy.adoptFolder(in: parent))
        let old = parent.appendingPathComponent("FormerApp/backups")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("index".utf8).write(to: parent.appendingPathComponent("FormerApp/source-1.json"))
        XCTAssertTrue(Legacy.adoptFolder(in: parent))
        XCTAssertEqual(try Data(contentsOf: parent.appendingPathComponent("TuneMender/source-1.json")), Data("index".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: parent.appendingPathComponent("TuneMender/backups").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: parent.appendingPathComponent("FormerApp").path))
        // Both there: neither is touched.
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("FormerApp"), withIntermediateDirectories: true)
        XCTAssertFalse(Legacy.adoptFolder(in: parent))
        XCTAssertTrue(FileManager.default.fileExists(atPath: parent.appendingPathComponent("FormerApp").path))
    }

    func testSettingsAreCopiedIntoAnEmptyDomainOnly() throws {
        let former = "tunemender-tests-old-\(UUID().uuidString)", current = "tunemender-tests-new-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer { defaults.removePersistentDomain(forName: former); defaults.removePersistentDomain(forName: current) }
        XCTAssertFalse(Legacy.adoptSettings(from: former, into: defaults, domain: current))
        defaults.setPersistentDomain(["sendNameSeparator": " - ", "collectionUnified": true], forName: former)
        XCTAssertTrue(Legacy.adoptSettings(from: former, into: defaults, domain: current))
        XCTAssertEqual(defaults.persistentDomain(forName: current)?["sendNameSeparator"] as? String, " - ")
        XCTAssertNotNil(defaults.persistentDomain(forName: former))
        // Already filled: left as it is.
        defaults.setPersistentDomain(["sendNameSeparator": "_"], forName: current)
        XCTAssertFalse(Legacy.adoptSettings(from: former, into: defaults, domain: current))
        XCTAssertEqual(defaults.persistentDomain(forName: current)?["sendNameSeparator"] as? String, "_")
    }
}
