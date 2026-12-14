import Foundation
import AVFoundation
import CoreMedia
import TuneMenderCore

/// A lot of files handed over by the Finder, developed once, off the main thread.
struct OpenedBatch: Sendable {
    /// Tracks to play, in order.
    var tracks: [Track] = []
    /// Playlist entries whose file does not exist.
    var missing = 0
    /// The first extension of a format the app does not play yet.
    var unplayed: String?
    /// The name of the first playlist that could not be read, was empty, or weighed more than 2 MB.
    var unreadablePlaylist: String?
    /// The name of the first CUE sheet that could not be read or named no playable file.
    var unreadableCue: String?

    var walkTruncated = false
    var tracksTruncated = false
    var playlistTruncated: String?
    var emptyFolder: String?
    var leftOut: [URL] = []
    var includesImports = false

    static func withFolderContents(_ urls: [URL]) -> FolderWalk {
        FolderWalk(urls)
    }

    static func expand(_ urls: [URL]) async -> OpenedBatch {
        await expand(withFolderContents(urls))
    }

    static func expand(_ walk: FolderWalk) async -> OpenedBatch {
        var batch = OpenedBatch()
        batch.walkTruncated = walk.walkTruncated
        batch.emptyFolder = walk.emptyFolder
        var inputs: [OpenedLot.Input] = []
        var files: [URL] = []
        var explicit = walk.explicitFiles
        func addFile(_ url: URL) {
            files.append(url)
            inputs.append(.file(url))
        }
        for url in walk.urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                batch.leftOut.append(url)
                continue
            }
            switch OpenedFiles.sort(url) {
            case .track:
                addFile(url)
            case .unplayed:
                if batch.unplayed == nil { batch.unplayed = url.pathExtension.lowercased() }
            case .other:
                batch.leftOut.append(url)
            case .cue:
                // A sheet found on a walk can name files outside the folder, just like a sheet opened directly.
                let tracks = LibraryIndex.cueTracks(at: url, covers: nil).compactMap(\.asTrack)
                if tracks.isEmpty {
                    if batch.unreadableCue == nil { batch.unreadableCue = url.lastPathComponent }
                } else {
                    inputs.append(.sheet(tracks))
                }
            case .playlist:
                // The size is checked before anything is read: 2 MB of text is not a playlist to wait for.
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size <= 2_000_000, let data = try? Data(contentsOf: url) else {
                    if batch.unreadablePlaylist == nil { batch.unreadablePlaylist = url.lastPathComponent }
                    continue
                }
                let listing = OpenedFiles.entries(ofPlaylist: OpenedFiles.text(ofPlaylist: data), at: url)
                if listing.playlistTruncated, batch.playlistTruncated == nil { batch.playlistTruncated = url.lastPathComponent }
                var kept = 0
                for entry in listing.tracks {
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                        explicit.insert(entry)
                        addFile(entry)
                        kept += 1
                    } else {
                        batch.missing += 1
                    }
                }
                if batch.unplayed == nil, let ext = listing.unplayed.first { batch.unplayed = ext }
                // Nothing kept, including an empty playlist: it is not one that can be read.
                if kept == 0, batch.unreadablePlaylist == nil { batch.unreadablePlaylist = url.lastPathComponent }
            }
        }
        // One track per file, in the order the Finder gave them; a CUE sheet already made its own.
        var byFile: [String: Track] = [:]
        for file in OpenedFiles.playable(files) {
            let made: [Track]
            if RetroMusic.extensions.contains(file.pathExtension.lowercased()) {
                made = LibraryIndex.read(files: [file], covers: nil).compactMap(\.asTrack)
            } else if OpenedFiles.videoExtensions.contains(file.pathExtension.lowercased()),
                      var placeholder = OpenedFiles.placeholder(file) {
                // In particular, keep audio-only WebM in music folders and ignore attached covers.
                if let decoder = RetroMusic.decoder, let info = try? MovieInfo.inspect(file, ffmpeg: decoder) {
                    placeholder.isVideo = info.picture != nil
                    if placeholder.isVideo && !explicit.contains(file) { continue }
                    made = [OpenedFiles.enriched(placeholder, title: nil, artist: nil, album: nil,
                                                 lengthMilliseconds: Int(info.duration * 1000), fileSize: nil)]
                } else if explicit.contains(file) { made = [placeholder] }
                else { continue }
            } else {
                made = OpenedFiles.placeholder(file).map { [$0] } ?? []
            }
            if let track = made.first { byFile[file.standardizedFileURL.path] = track }
        }
        let lot = OpenedLot(inputs, byFile: byFile)
        batch.tracks = lot.tracks
        batch.tracksTruncated = lot.tracksTruncated
        return batch
    }

    /// What the tags of one opened file say, read off the main thread.
    static func read(_ placeholder: Track) async -> Track? {
        // A format of the collection is read by TagLib, as the scanner does.
        if !placeholder.playOnly {
            return Scanner.readTrack(placeholder.url)?.track
        }
        if placeholder.isMIDI, let song = try? MIDISong(file: placeholder.url) {
            let size = try? placeholder.url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            return OpenedFiles.enriched(placeholder, title: song.title, artist: nil, album: nil,
                                        lengthMilliseconds: Int(song.duration * 1000), fileSize: size.map(Int64.init))
        }
        let asset = AVURLAsset(url: placeholder.url)
        var title: String?, artist: String?, album: String?, genre: String?
        var milliseconds: Int?
        // TagLib reads the tags of WAV and AIFF files, which the system often does not show; read-only.
        if let file = TagFile(url: placeholder.url, readOnly: true) {
            genre = file.property("GENRE")
            title = file.property("TITLE"); artist = file.property("ARTIST"); album = file.property("ALBUM")
            if file.lengthMilliseconds > 0 { milliseconds = file.lengthMilliseconds }
            file.close()
        }
        if title?.isEmpty != false || artist?.isEmpty != false, let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata {
                guard let key = item.commonKey, let value = item.stringValue else { continue }
                if key == .commonKeyTitle, title?.isEmpty != false { title = value }
                else if key == .commonKeyArtist, artist?.isEmpty != false { artist = value }
                else if key == .commonKeyAlbumName, album?.isEmpty != false { album = value }
            }
        }
        if milliseconds == nil, let duration = try? await asset.load(.duration) {
            let seconds = duration.seconds
            // An endless or unknown duration is left out: the old value stays.
            if seconds.isFinite, seconds > 0 { milliseconds = Int((seconds * 1000).rounded()) }
        }
        let size = (try? placeholder.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        var enriched = OpenedFiles.enriched(placeholder, title: title, artist: artist, album: album,
                                    lengthMilliseconds: milliseconds, fileSize: size.map { Int64($0) })
        enriched.genre = genre
        return enriched
    }
}
