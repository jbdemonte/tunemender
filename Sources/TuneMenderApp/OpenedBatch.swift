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

    /// One entry of the lot, in the order the Finder gave it.
    private enum Input {
        case file(URL)
        case tracks([Track])
    }

    /// The files a choice names, a folder standing for the music inside it: every track and CUE
    /// sheet under it (hidden files and packages left out), in the order of their paths; the
    /// playlists of a folder are left out, as they would add their files a second time. A file
    /// chosen by itself is kept as it is. What a sheet cuts is sorted out by `expand`.
    static func withFolderContents(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
                result.append(url)
                continue
            }
            guard let walk = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            var found: [URL] = []
            for case let file as URL in walk {
                guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                switch OpenedFiles.sort(file) {
                case .track, .cue: found.append(file)
                case .playlist, .unplayed, .other: continue
                }
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            // The files a sheet cuts are left out by `expand`, which reads each sheet once.
            result += found
        }
        return result
    }

    /// Develops one lot: folders are left out, playlists are replaced by the files they name,
    /// and a CUE sheet by the tracks it describes.
    static func expand(_ urls: [URL]) async -> OpenedBatch {
        var batch = OpenedBatch()
        var inputs: [Input] = []
        var files: [URL] = []
        func addFile(_ url: URL) {
            files.append(url)
            inputs.append(.file(url))
        }
        for url in urls {
            // A folder holds nothing to play; an error while looking is not a reason to leave the file out.
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            switch OpenedFiles.sort(url) {
            case .track:
                addFile(url)
            case .unplayed:
                if batch.unplayed == nil { batch.unplayed = url.pathExtension.lowercased() }
            case .other:
                continue
            case .cue:
                // The sheet names files of its folder: they are read here, before the first one plays.
                let tracks = LibraryIndex.cueTracks(at: url, covers: nil).compactMap(\.asTrack)
                if tracks.isEmpty {
                    if batch.unreadableCue == nil { batch.unreadableCue = url.lastPathComponent }
                } else {
                    inputs.append(.tracks(tracks))
                }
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
            } else {
                made = OpenedFiles.placeholder(file).map { [$0] } ?? []
            }
            if let track = made.first { byFile[file.standardizedFileURL.path] = track }
        }
        // A CUE sheet stands for the files it cuts: such a file opened as well is left out, and so
        // are the tracks a later sheet gives of a file already cut (two editions of a sheet, or two
        // sheets that overlap). Files are compared by what they are on the disk, whatever the case
        // or the path a sheet names them by.
        var covered = Set<AnyHashable>()
        var pieces: [Input] = []
        for input in inputs {
            guard case .tracks(let list) = input else {
                pieces.append(input)
                continue
            }
            let kept = list.filter { !covered.contains(Self.identity(of: $0.url)) }
            covered.formUnion(kept.map { Self.identity(of: $0.url) })
            if !kept.isEmpty { pieces.append(.tracks(kept)) }
        }
        var result: [Track] = []
        var seen: Set<String> = []
        for input in pieces {
            switch input {
            case .file(let url):
                let path = url.standardizedFileURL.path
                guard !covered.contains(Self.identity(of: url)) else { continue }
                if seen.insert(path).inserted, let track = byFile[path] { result.append(track) }
            case .tracks(let list): result += list
            }
        }
        batch.tracks = result
        return batch
    }

    /// A file as the disk knows it: its resource identifier, the same whatever the case or the
    /// path that names it; its standardised path when the disk gives none.
    private static func identity(of url: URL) -> AnyHashable {
        if let id = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier as? NSObject {
            return AnyHashable(id)
        }
        return AnyHashable(url.standardizedFileURL.path)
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
