import Foundation

/// Text tag changes for one album. Nil means "leave as is".
public struct AlbumEdit: Sendable {
    public struct TrackEdit: Sendable {
        public var title: String?
        public var artist: String?
        public var trackNumber: String?
        public init(title: String? = nil, artist: String? = nil, trackNumber: String? = nil) {
            self.title = title; self.artist = artist; self.trackNumber = trackNumber
        }
    }

    public var album: String?
    public var albumArtist: String?
    public var year: String?
    public var tracks: [URL: TrackEdit] = [:]

    public init(album: String? = nil, albumArtist: String? = nil, year: String? = nil, tracks: [URL: TrackEdit] = [:]) {
        self.album = album; self.albumArtist = albumArtist; self.year = year; self.tracks = tracks
    }
}

public enum TagEditor {
    /// The values an edit would give a track, trimmed, limited to those that differ from the current ones.
    static func changes(for track: Track, edit: AlbumEdit) -> [String: String] {
        let trackEdit = edit.tracks[track.url]
        let wanted: [(String, String?, String)] = [
            ("ALBUM", edit.album, track.album), ("ALBUMARTIST", edit.albumArtist, track.albumArtist),
            ("DATE", edit.year, track.year), ("TITLE", trackEdit?.title, track.title),
            ("ARTIST", trackEdit?.artist, track.artist), ("TRACKNUMBER", trackEdit?.trackNumber, track.trackNumber),
        ]
        var result: [String: String] = [:]
        for (key, new, current) in wanted {
            guard let trimmed = new?.trimmingCharacters(in: .whitespacesAndNewlines), trimmed != current else { continue }
            result[key] = trimmed
        }
        return result
    }

    /// Number of files an edit would rewrite.
    public static func affectedTracks(in album: Album, edit: AlbumEdit) -> [Track] {
        album.tracks.filter { $0.kind.isWritable && !changes(for: $0, edit: edit).isEmpty }
    }

    /// `root`: the drive the album was read from; a file reached from it through a link is left alone.
    public static func apply(_ edit: AlbumEdit, to album: Album, backupRoot: URL = BackupSession.defaultRoot,
                             root: URL? = nil, shouldContinue: () -> Bool = { true },
                             driveThere: () -> Bool = { true }) -> FixReport {
        var report = FixReport()
        let tracks = affectedTracks(in: album, edit: edit)
        guard !tracks.isEmpty else { return report }
        let backup: BackupSession
        do { backup = try BackupSession(root: backupRoot) } catch {
            report.failures.append((backupRoot, L("Backup failed: %@", "\(error.localizedDescription)")))
            return report
        }
        report.backupDirectory = backup.directory
        for track in tracks {
            // The drive first, read afresh right before the file is written: gone or swapped is said as such.
            guard driveThere(), FileManager.default.fileExists(atPath: album.folder.path) else { report.volumeLost = true; break }
            guard shouldContinue() else { report.cancelled = true; break }
            // A file reached through a link put in the way since the drive was read is not the drive's.
            if let root, !Importer.plainPath(from: root, to: track.url.deletingLastPathComponent()) {
                report.failures.append((track.url, L("Cannot write")))
                continue
            }
            do {
                try write(changes(for: track, edit: edit), to: track, backup: backup, goOn: { shouldContinue() && driveThere() })
                report.written.append(track.url)
            } catch {
                // A drive gone or swapped is said as such, never as a failure of that file.
                if !driveThere() || !FileManager.default.fileExists(atPath: album.folder.path) { report.volumeLost = true; break }
                if error is JobStopped || !shouldContinue() { report.cancelled = true; break }
                report.failures.append((track.url, error.localizedDescription))
            }
        }
        return report
    }

    /// `goOn` is asked right before the file is saved, once the journal is written.
    static func write(_ changes: [String: String], to track: Track, backup: BackupSession, goOn: () -> Bool = { true }) throws {
        guard let file = TagFile(url: track.url, readOnly: false) else { throw Fixer.WriteError(L("Unreadable file, left untouched")) }
        let before = file.allProperties()
        // Going down to ID3v2.3 drops the frames that version lacks: only the usual tags are then compared.
        let downgraded = Profile.current.completesTags && Profile.current.id3v23 && file.id3v2Version > 3
        let pictureHashes = file.pictures().map { ImageInspector.sha256($0.data) }
        let length = file.lengthMilliseconds
        try backup.record(file: track.url, action: "tags", oldTags: before, oldPictureHashes: pictureHashes)
        var expected = before
        for (key, value) in changes {
            file.setProperty(key, value)
            expected[key] = value.isEmpty ? nil : value
        }
        guard goOn() else { file.close(); throw JobStopped() }
        guard file.save() else { file.close(); throw Fixer.WriteError(L("Cannot write")) }
        file.close()

        guard let check = TagFile(url: track.url, readOnly: true) else { throw Fixer.WriteError(L("File unreadable after writing")) }
        defer { check.close() }
        let after = check.allProperties()
        let matches = downgraded
            ? Set(TagFile.textKeys).union(changes.keys).allSatisfy { key in
                key == "DATE" && changes[key] == nil ? (after[key] ?? "").prefix(4) == (expected[key] ?? "").prefix(4) : after[key] == expected[key] }
            : after == expected
        guard matches else { throw Fixer.WriteError(L("The tags read back do not match")) }
        guard check.pictures().map({ ImageInspector.sha256($0.data) }) == pictureHashes, check.lengthMilliseconds == length else {
            throw Fixer.WriteError(L("The cover or the duration changed"))
        }
    }
}

/// Guesses a track title from its file name, for tracks that have none.
public enum TitleGuess {
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// "03-mes_souliers_sont_rouges-le_marechal.flac" by "Mes souliers sont rouges" gives "Le marechal".
    public static func title(fileName: String, artist: String) -> String {
        let separators = CharacterSet(charactersIn: " -._")
        var name = (fileName as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        if let range = name.range(of: #"^\s*\d{1,3}(?=[\s.\-]|$)"#, options: .regularExpression) { name.removeSubrange(range) }
        name = name.trimmingCharacters(in: separators)
        let artistName = artist.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        if !artistName.isEmpty, name.count > artistName.count, fold(String(name.prefix(artistName.count))) == fold(artistName) {
            let rest = name.dropFirst(artistName.count)
            if let first = rest.unicodeScalars.first, separators.contains(first) {
                name = String(rest).trimmingCharacters(in: separators)
            }
        }
        if name == name.lowercased(), let first = name.first { name = first.uppercased() + name.dropFirst() }
        return name
    }
}
