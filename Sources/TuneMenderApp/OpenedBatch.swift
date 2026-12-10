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

    /// Develops one lot: folders are left out, playlists are replaced by the files they name.
    static func expand(_ urls: [URL]) async -> OpenedBatch {
        var batch = OpenedBatch()
        var tracks: [URL] = []
        for url in urls {
            // A folder holds nothing to play; an error while looking is not a reason to leave the file out.
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            switch OpenedFiles.sort(url) {
            case .track:
                tracks.append(url)
            case .unplayed:
                if batch.unplayed == nil { batch.unplayed = url.pathExtension.lowercased() }
            case .other:
                continue
            case .playlist:
                // The size is checked before anything is read: 2 MB of text is not a playlist to wait for.
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard size <= 2_000_000, let data = try? Data(contentsOf: url) else {
                    if batch.unreadablePlaylist == nil { batch.unreadablePlaylist = url.lastPathComponent }
                    continue
                }
                let listing = OpenedFiles.entries(ofPlaylist: OpenedFiles.text(ofPlaylist: data), at: url)
                var kept = 0
                for entry in listing.tracks {
                    var isDirectory: ObjCBool = false
                    if FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                        tracks.append(entry)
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
        batch.tracks = OpenedFiles.playable(tracks).flatMap { file -> [Track] in
            if RetroMusic.extensions.contains(file.pathExtension.lowercased()) {
                return LibraryIndex.read(files: [file], covers: nil).compactMap(\.asTrack)
            }
            return OpenedFiles.placeholder(file).map { [$0] } ?? []
        }
        return batch
    }

    /// What the tags of one opened file say, read off the main thread.
    static func read(_ placeholder: Track) async -> Track? {
        // A format of the collection is read by TagLib, as the scanner does.
        if !placeholder.playOnly {
            return Scanner.readTrack(placeholder.url)?.track
        }
        let asset = AVURLAsset(url: placeholder.url)
        var title: String?, artist: String?, album: String?
        var milliseconds: Int?
        // TagLib reads the tags of WAV and AIFF files, which the system often does not show; read-only.
        if let file = TagFile(url: placeholder.url, readOnly: true) {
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
        return OpenedFiles.enriched(placeholder, title: title, artist: artist, album: album,
                                    lengthMilliseconds: milliseconds, fileSize: size.map { Int64($0) })
    }
}
