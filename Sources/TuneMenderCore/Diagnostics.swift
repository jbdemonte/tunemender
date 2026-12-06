import Foundation

public enum Diagnostics {
    public static func evaluate(_ album: Album) -> [Diagnostic] {
        var result: [Diagnostic] = []
        func add(_ code: DiagnosticCode, _ severity: Severity, _ message: String) {
            result.append(Diagnostic(code: code, severity: severity, message: message))
        }
        let tracks = album.tracks
        let withPicture = tracks.filter { !$0.pictures.isEmpty }
        let allPictures = tracks.flatMap(\.pictures)

        if !tracks.isEmpty {
            if withPicture.isEmpty {
                add(.coverMissing, .blocking, L("No cover"))
            } else if withPicture.count < tracks.count {
                add(.coverPartial, .blocking, L("Cover missing on %@", "\(counted(tracks.count - withPicture.count, "track", "tracks"))"))
            }
        }
        let tooLarge = allPictures.filter(\.info.isTooLarge)
        if let largest = tooLarge.max(by: { $0.info.width * $0.info.height < $1.info.width * $1.info.height }) {
            add(.coverTooLarge, .blocking, L("Cover too large (%1$@×%2$@)", "\(largest.info.width)", "\(largest.info.height)"))
        }
        let tooHeavy = allPictures.filter { !$0.info.isTooLarge && !Cover.fits($0.byteCount) }
        if let heaviest = tooHeavy.map(\.byteCount).max(), let limit = Profile.current.coverMaxBytes {
            add(.coverTooHeavy, .warning, L("Cover too heavy (%1$@ KB, limit %2$@ KB)", "\(heaviest / 1000)", "\(limit / 1000)"))
        }
        let profile = Profile.current
        let toConvert = tracks.filter { !profile.reads($0.kind) }.count
        if toConvert > 0 {
            add(.needsConversion, .blocking, L("%@ in a format the car cannot read", "\(counted(toConvert, "track", "tracks"))"))
        }

        let damaged = allPictures.contains { $0.info.hasEmptyAppSegment }
        if damaged {
            add(.coverDamaged, .warning, L("Cover with a faulty JPEG header: the car probably does not display it"))
        }
        if Set(withPicture.map { $0.pictures[0].hash }).count > 1 {
            add(.coverInconsistent, .warning, L("Covers differ between tracks"))
        }
        let albumNames = Set(tracks.map(\.album))
        if albumNames.count > 1 || albumNames.contains("") {
            add(.albumTagInconsistent, .warning, L("Inconsistent album name"))
        }
        let untagged = tracks.filter { $0.title.isEmpty || $0.artist.isEmpty }.count
        if untagged > 0 {
            add(.missingTags, .warning, L("Title or artist missing on %@", "\(counted(untagged, "track", "tracks"))"))
        }

        if tooLarge.isEmpty, tooHeavy.isEmpty, !damaged, withPicture.contains(where: { !$0.hasConformingCover }) {
            add(.coverNotCanonical, .info, L("Cover to normalize"))
        }
        if tracks.contains(where: \.flacHasID3v2) {
            add(.flacWithID3, .info, L("ID3 tags in a FLAC file"))
        }
        if album.unsupportedFileCount > 0 {
            add(.unsupportedFiles, .info, L("%@ in an unsupported format", "\(counted(album.unsupportedFileCount, "file", "files"))"))
        }
        return result
    }

}
