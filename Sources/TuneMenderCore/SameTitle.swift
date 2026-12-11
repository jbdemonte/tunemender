import Foundation

/// Two albums of a drive with the same album tag: some players, cars among them, go by that tag alone
/// and play them as one album, tracks mixed. Each is told apart by a name of its own, on the drive only.
public enum SameTitle {
    /// The name each album sharing its title should take, by album folder. Folders with the same title, the
    /// same artist and the same year are the discs or the copies of one album: nothing is proposed for them.
    public static func proposals(for albums: [Album]) -> [URL: String] {
        var groups: [String: [Album]] = [:]
        for album in albums {
            let title = album.majority(\.album)
            guard !title.isEmpty else { continue }
            groups[LibraryGrouper.normalize(title), default: []].append(album)
        }
        var result: [URL: String] = [:]
        for group in groups.values where group.count > 1 {
            let artists = group.map { LibraryGrouper.fold($0.displayArtist) }
            let years = group.map { String($0.year.prefix(4)) }
            for (index, album) in group.enumerated() {
                let title = LibraryGrouper.stripDisc(album.majority(\.album))
                let artist = album.displayArtist.isEmpty ? album.folder.lastPathComponent : album.displayArtist
                if artists.filter({ $0 == artists[index] }).count == 1 {
                    result[album.folder] = "\(title) (\(artist))"
                } else if !years[index].isEmpty,
                          group.indices.filter({ artists[$0] == artists[index] && years[$0] == years[index] }).count == 1 {
                    result[album.folder] = Set(artists).count == 1 ? "\(title) (\(years[index]))" : "\(title) (\(artist), \(years[index]))"
                }
            }
        }
        return result
    }

    /// The albums with the check put on those that share their title, and taken off the others.
    public static func marked(_ albums: [Album]) -> [Album] {
        let profile = Profile.current
        let named = profile.distinctTitles && profile.completesTags ? proposals(for: albums) : [:]
        return albums.map { album in
            var copy = album
            copy.diagnostics.removeAll { $0.code == .sameTitle }
            if named[album.folder] != nil {
                copy.diagnostics.append(Diagnostic(code: .sameTitle, severity: .warning,
                                                   message: L("Same title as another album: some cars merge them")))
            }
            return copy
        }
    }

    /// The title without the mark that tells it apart, when it ends with one: "(artist)", "(year)" or
    /// "(artist, year)". The title itself otherwise.
    public static func plain(_ title: String, artist: String, year: String) -> String {
        guard title.hasSuffix(")"), let open = title.range(of: " (", options: .backwards) else { return title }
        let base = String(title[..<open.lowerBound]).trimmingCharacters(in: .whitespaces)
        let inside = LibraryGrouper.fold(String(title[open.upperBound...].dropLast()))
        let year = String(year.prefix(4))
        let marks = [artist, year, "\(artist), \(year)"].filter { !$0.isEmpty }.map(LibraryGrouper.fold)
        return !base.isEmpty && !inside.isEmpty && marks.contains(inside) ? base : title
    }
}
