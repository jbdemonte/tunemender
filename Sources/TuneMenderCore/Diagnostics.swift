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
                add(.coverMissing, .blocking, "Pas de pochette")
            } else if withPicture.count < tracks.count {
                add(.coverPartial, .blocking, "Pochette absente sur \(plural(tracks.count - withPicture.count, "piste"))")
            }
        }
        let tooLarge = allPictures.filter(\.info.isTooLarge)
        if let largest = tooLarge.max(by: { $0.info.width * $0.info.height < $1.info.width * $1.info.height }) {
            add(.coverTooLarge, .blocking, "Pochette trop grande (\(largest.info.width)×\(largest.info.height))")
        }
        let tooHeavy = allPictures.filter { !$0.info.isTooLarge && !Cover.fits($0.byteCount) }
        if let heaviest = tooHeavy.map(\.byteCount).max(), let limit = Profile.current.coverMaxBytes {
            add(.coverTooHeavy, .warning, "Pochette trop lourde (\(heaviest / 1000) Ko, limite \(limit / 1000) Ko)")
        }
        let toConvert = tracks.filter { $0.kind == .ogg }.count
        if toConvert > 0 {
            add(.needsConversion, .blocking, "\(plural(toConvert, "piste")) dans un format que la voiture ne lit pas")
        }

        let damaged = allPictures.contains { $0.info.hasEmptyAppSegment }
        if damaged {
            add(.coverDamaged, .warning, "Pochette avec un en-tête JPEG défectueux : la voiture ne l'affiche probablement pas")
        }
        if Set(withPicture.map { $0.pictures[0].hash }).count > 1 {
            add(.coverInconsistent, .warning, "Pochettes différentes selon les pistes")
        }
        let albumNames = Set(tracks.map(\.album))
        if albumNames.count > 1 || albumNames.contains("") {
            add(.albumTagInconsistent, .warning, "Nom d'album incohérent")
        }
        let untagged = tracks.filter { $0.title.isEmpty || $0.artist.isEmpty }.count
        if untagged > 0 {
            add(.missingTags, .warning, "Titre ou artiste manquant sur \(plural(untagged, "piste"))")
        }

        if tooLarge.isEmpty, tooHeavy.isEmpty, !damaged, withPicture.contains(where: { !$0.hasConformingCover }) {
            add(.coverNotCanonical, .info, "Pochette à normaliser")
        }
        if tracks.contains(where: \.flacHasID3v2) {
            add(.flacWithID3, .info, "Tags ID3 dans un fichier FLAC")
        }
        if album.unsupportedFileCount > 0 {
            add(.unsupportedFiles, .info, "\(plural(album.unsupportedFileCount, "fichier")) d'un format non géré")
        }
        return result
    }

    static func plural(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count > 1 ? "s" : "")"
    }
}
