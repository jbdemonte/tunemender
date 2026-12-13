import Foundation

/// What correcting one album would do. Building a plan never writes anything.
public struct CoverPlan: Sendable {
    public let album: Album
    /// Canonical cover to embed, or nil when the album has no usable picture.
    public let target: Data?
    public let tracksToWrite: [Track]
    public let tracksToConvert: [Track]
    /// Files whose disc number goes, and their new name when it carried that number.
    public var renumbering: [Numbering.Fix] = []
    /// The album name that tells this album from another of the same title, and the files it is written to.
    public var albumName = ""
    public var tracksToName: [Track] = []

    public var isEmpty: Bool { tracksToWrite.isEmpty && tracksToConvert.isEmpty && renumbering.isEmpty && tracksToName.isEmpty }
    /// The steps of the work: a file that gets a cover, then a name, is two of them.
    public var fileCount: Int { tracksToWrite.count + tracksToConvert.count + renumbering.count + tracksToName.count }
    /// The files changed, each counted once whatever is done to it.
    public var changedFiles: Int {
        Set((tracksToWrite + tracksToConvert + renumbering.map(\.track) + tracksToName).map(\.url)).count
    }
    /// No picture anywhere: the user has to supply one.
    public var needsManualCover: Bool { target == nil && album.has(.coverMissing) }
    public var targetInfo: ImageInfo? { target.map(ImageInspector.inspect) }
}

public struct FixReport: Sendable {
    public var written: [URL] = []
    public var converted: [URL] = []
    public var skipped: [(url: URL, reason: String)] = []
    public var failures: [(url: URL, reason: String)] = []
    public var cancelled = false
    public var volumeLost = false
    /// A folder of the drive was no longer the one the files were meant for: the rest was given up.
    public var folderChanged = false
    public var backupDirectory: URL?

    public init() {}
    public var changedCount: Int { written.count + converted.count }

    public mutating func merge(_ other: FixReport) {
        written += other.written; converted += other.converted
        skipped += other.skipped; failures += other.failures
        cancelled = cancelled || other.cancelled
        volumeLost = volumeLost || other.volumeLost
        folderChanged = folderChanged || other.folderChanged
    }
}

public enum Fixer {
    static let folderImageNames: Set<String> = ["cover", "front", "folder"]
    static let folderImageExtensions: Set<String> = ["jpg", "jpeg", "png"]

    /// A cover/front/folder image in the album folder or one of its direct subfolders.
    public static func folderImage(in folder: URL, anyPNG: Bool = false) -> URL? {
        func match(in directory: URL) -> URL? {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                let url = directory.appendingPathComponent(name)
                if folderImageExtensions.contains(url.pathExtension.lowercased()),
                   folderImageNames.contains(url.deletingPathExtension().lastPathComponent.lowercased()) {
                    return url
                }
            }
            if anyPNG, let png = names.sorted().first(where: { !$0.hasPrefix(".") && ($0 as NSString).pathExtension.lowercased() == "png" }) {
                return directory.appendingPathComponent(png)
            }
            return nil
        }
        if let found = match(in: folder) { return found }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
               let found = match(in: url) {
                return found
            }
        }
        return nil
    }

    /// Source picture, in order: the user's choice, the most common embedded picture, a folder image.
    public static func coverSource(for album: Album, chosen: Data?) -> Data? {
        if let chosen { return chosen }
        if let embedded = album.mainPictureData { return embedded }
        if let url = folderImage(in: album.folder) { return try? Data(contentsOf: url) }
        return nil
    }

    /// `name`: the album name to write, for an album that shares its title with another.
    public static func plan(for album: Album, chosen: Data? = nil, name: String? = nil) throws -> CoverPlan {
        let profile = Profile.current
        var target: Data?
        // A profile that does not embed covers leaves them alone; one that does not resize them takes them as they are.
        if profile.embedsCovers, let source = coverSource(for: album, chosen: chosen) {
            target = source
            if profile.resizesCovers { target = try CoverNormalizer.normalize(source) }
        }
        let targetHash = target.map(ImageInspector.sha256)
        let toWrite = target == nil ? [] : album.tracks.filter { track in
            track.cue == nil && track.kind.isWritable && profile.reads(track.kind)
                && !(track.pictures.count == 1 && track.pictures[0].hash == targetHash && track.pictures[0].isFrontCover)
        }
        var plan = CoverPlan(album: album, target: target, tracksToWrite: toWrite,
                             tracksToConvert: profile.convertsFormats
                                ? album.tracks.filter { $0.cue == nil && $0.kind != .retro && !profile.reads($0.kind) }
                                : [])
        if profile.renamesFiles {
            plan.renumbering = Numbering.fixes(for: album).filter {
                $0.track.cue == nil && $0.track.kind != .retro && $0.track.kind != .other
                    && ($0.track.kind.isWritable || !profile.reads($0.track.kind))
            }
        }
        if profile.completesTags, let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            plan.albumName = name
            plan.tracksToName = album.tracks.filter {
                $0.cue == nil && $0.kind != .retro && $0.kind != .other && $0.album != name
                    && ($0.kind.isWritable || !profile.reads($0.kind))
            }
        }
        return plan
    }

    /// Applies plans one file at a time. Cancellation is honoured between files only.
    /// `root`: the drive's folder the albums were read from. An album's folder must be reached from it without
    /// a link (none put in its place since), checked before each file and again before it is written.
    public static func apply(_ plans: [CoverPlan], backupRoot: URL = BackupSession.defaultRoot,
                             converter: Converter? = Converter.locate(),
                             progress: ((Int, Int) -> Void)? = nil,
                             shouldContinue: () -> Bool = { true },
                             driveThere: () -> Bool = { true },
                             root: URL? = nil) -> FixReport {
        var report = FixReport()
        let total = plans.reduce(0) { $0 + $1.fileCount }
        guard total > 0 else { return report }
        let backup: BackupSession
        do { backup = try BackupSession(root: backupRoot) } catch {
            report.failures.append((backupRoot, L("Backup failed: %@", "\(error.localizedDescription)")))
            return report
        }
        report.backupDirectory = backup.directory
        var done = 0
        // A file is reported once, whatever was done to it: its cover, then its album name, then its number.
        // By its path without extension: a converted file keeps its name and becomes an MP3.
        var reported = Set<String>()
        func key(_ url: URL) -> String { url.deletingPathExtension().path }
        /// The MP3 this job made of a file, by the file's address.
        var convertedTo: [URL: URL] = [:]
        /// Where a file of the plan is now: itself, or the MP3 this job made of it. Gone otherwise, and
        /// said: never another file that happens to bear the MP3's name.
        func current(_ original: URL) throws -> URL {
            // Converted by this job: its MP3 alone is the file now, whatever was put back at the old address.
            let file = convertedTo[original] ?? original
            guard FileManager.default.fileExists(atPath: file.path) else { throw WriteError(L("%@ not found", "\(file.lastPathComponent)")) }
            return file
        }
        /// The album's folder reached from the drive's folder without a link.
        func plain(_ folder: URL) -> Bool { root.map { Importer.plainPath(from: $0, to: folder) } ?? true }
        /// The drive gone, or swapped (the album's folder not there, and no link put in its place): said as such.
        func gone(_ folder: URL) -> Bool {
            !driveThere() || (!FileManager.default.fileExists(atPath: folder.path) && !(root.map { Importer.linkInPath(from: $0, to: folder) } ?? false))
        }
        func reachable(_ folder: URL) throws { guard plain(folder) else { throw WriteError(L("Cannot write")) } }
        /// After a file failed or was stopped: a drive gone or swapped is said as such (and ends the job),
        /// never as a failure of that file. True when the job ends here.
        func ends(_ error: Error, _ url: URL, in folder: URL) -> Bool {
            if gone(folder) { report.volumeLost = true; return true }
            // A conversion killed by the stop asked for fails like any other: it is the stop. A folder become
            // a link stops nothing: that file fails.
            if !shouldContinue() || (error is JobStopped && plain(folder)) { report.cancelled = true; return true }
            report.failures.append((url, plain(folder) ? error.localizedDescription : L("Cannot write")))
            return false
        }

        for plan in plans {
            // Asked right before each write: never through a link put in place of the album's folder.
            let goOn = { shouldContinue() && driveThere() && plain(plan.album.folder) }
            let mayClean = { driveThere() && plain(plan.album.folder) }
            for track in plan.tracksToWrite {
                // The drive first, read afresh right before the file is written: gone or swapped is said as such.
                guard !gone(plan.album.folder) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                do {
                    try reachable(plan.album.folder)
                    try writeCover(plan.target!, to: track, album: plan.album, backup: backup, goOn: goOn)
                    report.written.append(track.url)
                    reported.insert(key(track.url))
                } catch {
                    if ends(error, track.url, in: plan.album.folder) { return report }
                }
                done += 1
                progress?(done, total)
            }
            for track in plan.tracksToConvert {
                // The drive first, read afresh right before the file is written: gone or swapped is said as such.
                guard !gone(plan.album.folder) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                if let converter {
                    do {
                        try reachable(plan.album.folder)
                        if let reason = try convertInPlace(track, cover: plan.target, converter: converter, backup: backup, goOn: goOn, mayClean: mayClean) {
                            report.skipped.append((track.url, reason))
                        } else {
                            report.converted.append(track.url)
                            reported.insert(key(track.url))
                            convertedTo[track.url] = track.url.deletingPathExtension().appendingPathExtension("mp3")
                        }
                    } catch {
                        // A conversion killed because the drive left fails like any other: the drive is looked at first.
                        if ends(error, track.url, in: plan.album.folder) { return report }
                    }
                } else {
                    report.skipped.append((track.url, Converter.installHint))
                }
                done += 1
                progress?(done, total)
            }
            // Before the files change name: the album name that tells the album from another.
            for track in plan.tracksToName {
                // The drive first, read afresh right before the file is written: gone or swapped is said as such.
                guard !gone(plan.album.folder) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                do {
                    try reachable(plan.album.folder)
                    let url = try name(track, at: try current(track.url), album: plan.albumName, backup: backup, goOn: goOn)
                    if reported.insert(key(track.url)).inserted { report.written.append(url) }
                } catch {
                    if ends(error, track.url, in: plan.album.folder) { return report }
                }
                done += 1
                progress?(done, total)
            }
            // Last: the files have their final format and cover. Every new name of the album first, then
            // the disc numbers: stopped anywhere, the disc numbers still there tell the next look that the
            // album needs fixing, with the names left to give.
            /// A file written or moved: reported where it is now, once.
            func note(_ url: URL, for original: URL) {
                // Already reported where it is now (its new name, then its disc number).
                if reported.contains(key(url)), report.written.contains(where: { key($0) == key(url) }) || report.converted.contains(url) { return }
                // Converted by this job: its one entry follows it.
                if let index = report.converted.firstIndex(where: { key($0) == key(original) }) {
                    report.converted[index] = url
                    reported.insert(key(url))
                    return
                }
                if !reported.contains(key(original)) {
                    report.written.append(url)
                } else if let index = report.written.firstIndex(where: { key($0) == key(original) }) {
                    report.written[index] = url
                }
                reported.insert(key(url))
            }
            var moved: [Int: (from: URL, to: URL)] = [:]
            var unnamed = false
            for (position, fix) in plan.renumbering.enumerated() {
                // The drive first, read afresh right before the file is written: gone or swapped is said as such.
                guard !gone(plan.album.folder) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                do {
                    try reachable(plan.album.folder)
                    let from = try current(fix.track.url)
                    let url = try rename(fix, at: from, backup: backup, goOn: goOn)
                    moved[position] = (from, url)
                    // Moved: said at once, whatever comes after.
                    if url != from { note(url, for: from) }
                } catch {
                    unnamed = true
                    if ends(error, fix.track.url, in: plan.album.folder) { return report }
                }
            }
            // A name that could not be given keeps every disc number of the album: with them, the next
            // look still finds the album to fix (one disc number left alone would read as a single disc).
            for position in plan.renumbering.indices {
                guard !gone(plan.album.folder) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                if !unnamed, let place = moved[position] {
                    do {
                        try reachable(plan.album.folder)
                        if try clearDisc(at: place.to, renamed: place.to != place.from, backup: backup, goOn: goOn) { note(place.to, for: place.to) }
                    } catch {
                        if ends(error, place.to, in: plan.album.folder) { return report }
                    }
                }
                done += 1
                progress?(done, total)
            }
        }
        return report
    }

    /// Writes the album name of a file. Returns where the file is.
    /// `goOn` (in all the writers below) is asked right before the file is saved or moved, once all
    /// that comes before (reading, the journal, the backup of the pictures) is done.
    /// `url`: where the file is now (the MP3 this job made of it); the track's own address by default.
    static func name(_ track: Track, at url: URL? = nil, album: String, backup: BackupSession, goOn: () -> Bool = { true }) throws -> URL {
        let url = url ?? track.url
        guard let file = TagFile(url: url, readOnly: false) else { throw WriteError(L("Unreadable file, left untouched")) }
        try backup.record(file: url, action: "album name", oldTags: file.allProperties(), oldPictureHashes: [])
        file.setProperty("ALBUM", album)
        guard goOn() else { file.close(); throw JobStopped() }
        guard file.save() else { file.close(); throw WriteError(L("Cannot write")) }
        file.close()
        return url
    }

    /// Removes the disc number of a file and gives it its name without that number. Returns where it is now.
    /// Gives the file at the track's own address its name without the disc number, then removes the disc
    /// number. Returns where it is.
    static func renumber(_ fix: Numbering.Fix, backup: BackupSession, goOn: () -> Bool = { true }) throws -> URL {
        guard FileManager.default.fileExists(atPath: fix.track.url.path) else {
            throw WriteError(L("%@ not found", "\(fix.track.url.lastPathComponent)"))
        }
        let url = try rename(fix, at: fix.track.url, backup: backup, goOn: goOn)
        _ = try clearDisc(at: url, renamed: url != fix.track.url, backup: backup, goOn: goOn)
        return url
    }

    /// Gives the file at `url` (the track, or the MP3 this job made of it) the name of the fix, with the
    /// file's own extension. Returns where it is.
    static func rename(_ fix: Numbering.Fix, at url: URL, backup: BackupSession, goOn: () -> Bool = { true }) throws -> URL {
        var name = fix.name
        if (name as NSString).pathExtension.lowercased() != url.pathExtension.lowercased() {
            name = ((name as NSString).deletingPathExtension as NSString).appendingPathExtension(url.pathExtension) ?? name
        }
        guard name != url.lastPathComponent else { return url }
        guard TagFile(url: url, readOnly: true).map({ $0.close() }) != nil else { throw WriteError(L("Unreadable file, left untouched")) }
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw WriteError(L("%@ already exists", "\(name)"))
        }
        // The journal tells the old name from the new one.
        try backup.record(file: url, action: "rename to \(name)", oldTags: [:], oldPictureHashes: [])
        // Moved by its path: asked once more right before, the journal written.
        guard goOn() else { throw JobStopped() }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw WriteError(L("%@ already exists", "\(name)")) }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Removes the disc number of the file at `url`. True when it was there and is gone. `renamed`:
    /// the file was just given its new name, and is no longer as it was.
    static func clearDisc(at url: URL, renamed: Bool, backup: BackupSession, goOn: () -> Bool = { true }) throws -> Bool {
        guard let file = TagFile(url: url, readOnly: false) else {
            throw WriteError(renamed ? L("Cannot write") : L("Unreadable file, left untouched"))
        }
        guard !file.property("DISCNUMBER").isEmpty else { file.close(); return false }
        try backup.record(file: url, action: "renumber", oldTags: file.allProperties(), oldPictureHashes: [])
        file.setProperty("DISCNUMBER", "")
        guard goOn() else { file.close(); throw JobStopped() }
        guard file.save() else { file.close(); throw WriteError(L("Cannot write")) }
        file.close()
        return true
    }

    struct WriteError: Error, LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func writeCover(_ cover: Data, to track: Track, album: Album, backup: BackupSession, goOn: () -> Bool = { true }) throws {
        let info = ImageInspector.inspect(cover)
        let coverHash = ImageInspector.sha256(cover)
        guard let file = TagFile(url: track.url, readOnly: false) else { throw WriteError(L("Unreadable file, left untouched")) }
        let before = file.allProperties()
        // Going down to ID3v2.3 drops the frames that version lacks: only the usual tags are then compared.
        let downgraded = Profile.current.completesTags && Profile.current.id3v23 && file.id3v2Version > 3
        let length = file.lengthMilliseconds, rate = file.sampleRate
        let oldPictures = file.pictures()
        for (raw, ref) in zip(oldPictures, track.pictures) where ImageInspector.sha256(raw.data) == ref.hash {
            try backup.savePicture(raw.data, ref: ref, albumFolder: album.folder)
        }
        try backup.record(file: track.url, action: "cover", oldTags: before,
                          oldPictureHashes: oldPictures.map { ImageInspector.sha256($0.data) })
        guard goOn() else { file.close(); throw JobStopped() }
        guard file.setSinglePicture(cover, width: info.width, height: info.height), file.save() else {
            file.close()
            throw WriteError(L("Cannot write"))
        }
        file.close()

        guard let check = TagFile(url: track.url, readOnly: true) else { throw WriteError(L("File unreadable after writing")) }
        defer { check.close() }
        let pictures = check.pictures()
        guard pictures.count == 1, ImageInspector.sha256(pictures[0].data) == coverHash else {
            throw WriteError(L("The cover read back does not match"))
        }
        let after = check.allProperties()
        let unchanged = downgraded
            ? TagFile.textKeys.allSatisfy { $0 == "DATE" ? (after[$0] ?? "").prefix(4) == (before[$0] ?? "").prefix(4) : after[$0] == before[$0] }
            : after == before
        guard unchanged else { throw WriteError(L("Tags changed during writing")) }
        guard check.lengthMilliseconds == length, check.sampleRate == rate else {
            throw WriteError(L("The duration or the sample rate changed"))
        }
    }

    /// Converts a file already on the drive, in a format the player does not read. Returns a skip reason, or nil on success.
    /// The original is deleted only once the MP3 next to it has been read back.
    /// `goOn` is asked again before the drive is written to and before the original goes.
    /// `mayClean`: the hidden copy may be taken away (the drive the job began on, the folder reached without a
    /// link), asked apart from a stop: a job stopped still takes its own copy away.
    static func convertInPlace(_ track: Track, cover: Data?, converter: Converter, backup: BackupSession, goOn: () -> Bool = { true },
                               mayClean: () -> Bool = { true }) throws -> String? {
        let destination = track.url.deletingPathExtension().appendingPathExtension("mp3")
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            return L("%@ already exists", "\(destination.lastPathComponent)")
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tunemender-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let converted = temporary.appendingPathComponent(destination.lastPathComponent)
        try converter.convertToMP3(source: track.url, destination: converted, cover: cover)
        guard goOn() else { throw JobStopped() }

        try backup.record(file: track.url, action: "convert", oldTags: [:], oldPictureHashes: track.pictures.map(\.hash))
        // Copied under a hidden name and checked there: a copy cut short never takes the place of a track.
        let staging = destination.deletingLastPathComponent().appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).mp3")
        // Asked again right before the drive is written to.
        guard goOn() else { throw JobStopped() }
        var staged = Cleaner.HiddenCopy(staging)
        do {
            try FileManager.default.copyItem(at: converted, to: staging)
            staged.made()
            guard staged.isStill else { throw WriteError(L("Cannot write")) }
            guard let check = TagFile(url: staging, readOnly: true) else { throw WriteError(L("MP3 unreadable on the drive")) }
            let length = check.lengthMilliseconds
            check.close()
            guard abs(length - track.lengthMilliseconds) <= 500 else { throw WriteError(L("MP3 incomplete on the drive")) }
            guard goOn() else { throw JobStopped() }
            guard staged.isStill else { throw WriteError(L("Cannot write")) }
            try FileManager.default.moveItem(at: staging, to: destination)
        } catch {
            staged.takeAway(mayClean())
            throw error
        }
        // The original goes only on the drive the job began on.
        guard goOn() else { throw JobStopped() }
        try FileManager.default.removeItem(at: track.url)
        return nil
    }
}
