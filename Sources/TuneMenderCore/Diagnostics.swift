import Foundation

public enum Diagnostics {
    public static func evaluate(_ album: Album) -> [Diagnostic] {
        let profile = Profile.current
        // A plain copy changes nothing, so it has nothing to point out.
        guard !profile.isPlainCopy else { return [] }
        var result: [Diagnostic] = []
        func add(_ code: DiagnosticCode, _ severity: Severity, _ message: String) {
            result.append(Diagnostic(code: code, severity: severity, message: message))
        }
        let tracks = album.tracks
        let withPicture = tracks.filter { !$0.pictures.isEmpty }
        let allPictures = tracks.flatMap(\.pictures)

        if profile.embedsCovers, !tracks.isEmpty {
            if withPicture.isEmpty {
                add(.coverMissing, .blocking, L("No cover"))
            } else if withPicture.count < tracks.count {
                add(.coverPartial, .blocking, L("Cover missing on %@", "\(counted(tracks.count - withPicture.count, "track", "tracks"))"))
            }
        }
        let tooLarge: [PictureRef] = profile.resizesCovers ? allPictures.filter(\.info.isTooLarge) : []
        if let largest = tooLarge.max(by: { $0.info.width * $0.info.height < $1.info.width * $1.info.height }) {
            add(.coverTooLarge, .blocking, L("Cover too large (%1$@×%2$@)", "\(largest.info.width)", "\(largest.info.height)"))
        }
        let tooHeavy: [PictureRef] = profile.resizesCovers ? allPictures.filter { !$0.info.isTooLarge && !Cover.fits($0.byteCount) } : []
        if let heaviest = tooHeavy.map(\.byteCount).max(), let limit = profile.coverMaxBytes {
            add(.coverTooHeavy, .warning, L("Cover too heavy (%1$@ KB, limit %2$@ KB)", "\(heaviest / 1000)", "\(limit / 1000)"))
        }
        let toConvert = profile.convertsFormats ? tracks.filter { !profile.reads($0.kind) }.count : 0
        if toConvert > 0 {
            add(.needsConversion, .blocking, L("%@ in a format the car cannot read", "\(counted(toConvert, "track", "tracks"))"))
        }

        let damaged = profile.embedsCovers && allPictures.contains { $0.info.hasEmptyAppSegment }
        if damaged {
            add(.coverDamaged, .warning, L("Cover with a faulty JPEG header: the car probably does not display it"))
        }
        if profile.embedsCovers, Set(withPicture.map { $0.pictures[0].hash }).count > 1 {
            add(.coverInconsistent, .warning, L("Covers differ between tracks"))
        }
        if profile.completesTags {
            let albumNames = Set(tracks.map(\.album))
            if albumNames.count > 1 || albumNames.contains("") {
                add(.albumTagInconsistent, .warning, L("Inconsistent album name"))
            }
            let untagged = tracks.filter { $0.title.isEmpty || $0.artist.isEmpty }.count
            if untagged > 0 {
                add(.missingTags, .warning, L("Title or artist missing on %@", "\(counted(untagged, "track", "tracks"))"))
            }
        }

        // Only where "Fix" can do something about it: a file that can be written, or one about to be converted.
        if profile.renamesFiles, Numbering.fixes(for: album).contains(where: {
            $0.track.kind != .other && ($0.track.kind.isWritable || !profile.reads($0.track.kind))
        }) {
            add(.numbering, .warning, L("Numbered as several discs by mistake"))
        }

        if profile.resizesCovers, tooLarge.isEmpty, tooHeavy.isEmpty, !damaged, withPicture.contains(where: { !$0.hasConformingCover }) {
            add(.coverNotCanonical, .info, L("Cover to normalize"))
        }
        if profile.completesTags, tracks.contains(where: \.flacHasID3v2) {
            add(.flacWithID3, .info, L("ID3 tags in a FLAC file"))
        }
        if profile.removesJunk, album.unsupportedFileCount > 0 {
            add(.unsupportedFiles, .info, L("%@ in an unsupported format", "\(counted(album.unsupportedFileCount, "file", "files"))"))
        }
        return result
    }

}

/// An album numbered straight through (every track its own number) whose files carry different disc
/// numbers: players split it and play it out of order. One disc is meant.
public enum Numbering {
    public struct Fix: Sendable {
        public let track: Track
        /// The name the file should bear; the same as now when only the tag is wrong.
        public let name: String
    }

    /// What to change, track by track. Empty when the numbering is sound.
    public static func fixes(for album: Album) -> [Fix] {
        let tracks = album.tracks
        let numbers = tracks.compactMap { LibraryGrouper.leadingNumber($0.trackNumber) }
        let discs = Set(tracks.map { LibraryGrouper.leadingNumber($0.discNumber) ?? 1 })
        // Numbered from 1 to the last without a gap: what is left of a double album (5 to 12, then 1 to 4)
        // also has a number of its own on each track, and its discs are real.
        guard tracks.count > 1, discs.count > 1, numbers.count == tracks.count, numbers.sorted() == Array(1...tracks.count) else { return [] }
        let width = (numbers.max() ?? 0) >= 100 ? 3 : 2
        var taken = Set(tracks.map { $0.url.lastPathComponent.lowercased() })
        return tracks.compactMap { track in
            let old = track.url.lastPathComponent
            var name = old
            // "2-24 - Freaks.mp3", where 24 is the number of the track: the disc goes.
            if let number = LibraryGrouper.leadingNumber(track.trackNumber),
               let match = old.range(of: #"^\d+-0*\d+(?=\D)"#, options: .regularExpression),
               Int(old[match].split(separator: "-")[1]) == number,
               // The first number is a disc of this album, not the start of a title ("10-4 Good Buddy").
               let first = Int(old[match].split(separator: "-")[0]), discs.contains(first) {
                let wanted = String(format: "%0\(width)d", number) + old[match.upperBound...]
                if !taken.contains(wanted.lowercased()) { name = wanted; taken.insert(wanted.lowercased()) }
            }
            return name == old && track.discNumber.isEmpty ? nil : Fix(track: track, name: name)
        }
    }
}
