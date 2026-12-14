import Foundation

public struct ScanResult: Sendable {
    public var albums: [Album]
    public init(albums: [Album]) { self.albums = albums }
}

public enum Scanner {
    /// Reads one audio file without ever opening it for writing.
    /// Returns the track and the bytes of its pictures keyed by hash.
    public static func readTrack(_ url: URL) -> (track: Track, pictures: [String: Data])? {
        guard let kind = AudioKind.from(extension: url.pathExtension), kind != .retro, kind != .other,
              let file = TagFile(url: url, readOnly: true) else { return nil }
        defer { file.close() }
        var data: [String: Data] = [:]
        let refs = file.pictures().map { raw -> PictureRef in
            let hash = ImageInspector.sha256(raw.data)
            data[hash] = raw.data
            return PictureRef(hash: hash, mime: raw.mime, type: raw.type,
                              info: ImageInspector.inspect(raw.data), byteCount: raw.data.count)
        }
        var track = Track(url: url, kind: kind,
                          title: file.property("TITLE"), artist: file.property("ARTIST"),
                          album: file.property("ALBUM"), albumArtist: file.property("ALBUMARTIST"),
                          trackNumber: file.property("TRACKNUMBER"), year: file.property("DATE"),
                          sampleRate: file.sampleRate, lengthMilliseconds: file.lengthMilliseconds,
                          bitrate: file.bitrate,
                          fileSize: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0),
                          flacHasID3v2: file.flacHasID3v2, pictures: refs)
        track.genre = file.property("GENRE")
        track.discNumber = file.property("DISCNUMBER")
        return (track, data)
    }

    /// Scans one folder as an album. Returns nil if it directly holds no supported audio file.
    public static func scanAlbum(_ folder: URL) -> Album? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var album = Album(folder: folder, tracks: [], unreadable: [], unsupportedFileCount: 0, pictureData: [:])
        var hasAudio = false
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard !isLink(url), FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let ext = url.pathExtension.lowercased()
            if AudioKind.unsupportedExtensions.contains(ext) { album.unsupportedFileCount += 1; continue }
            guard let kind = AudioKind.from(extension: ext), kind != .retro, kind != .other else { continue }
            hasAudio = true
            if let (track, pictures) = readTrack(url) {
                album.tracks.append(track)
                album.pictureData.merge(pictures) { old, _ in old }
            } else {
                album.unreadable.append(url)
            }
        }
        guard hasAudio else { return nil }
        album.diagnostics = Diagnostics.evaluate(album)
        return album
    }

    /// A symbolic link. What is fixed, cleaned or deleted under a folder stays in that folder: a link may
    /// lead anywhere, to the collection for one, so links are neither followed nor taken for music.
    public static func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    /// Every folder under `root` (root included) that is not hidden nor reached through a link.
    public static func albumFolders(under root: URL) -> [URL] {
        var folders = [root]
        var index = 0
        while index < folders.count {
            let folder = folders[index]
            index += 1
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                if !isLink(url), FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    folders.append(url)
                }
            }
        }
        return folders
    }

    /// Read-only scan. `progress` receives (done, total) folders; return false from `shouldContinue` to cancel.
    public static func scan(_ root: URL, progress: ((Int, Int) -> Void)? = nil,
                            shouldContinue: () -> Bool = { true }) -> ScanResult {
        let folders = albumFolders(under: root)
        var albums: [Album] = []
        for (index, folder) in folders.enumerated() {
            guard shouldContinue() else { break }
            if let album = scanAlbum(folder) { albums.append(album) }
            progress?(index + 1, folders.count)
        }
        return ScanResult(albums: SameTitle.marked(albums))
    }
}
