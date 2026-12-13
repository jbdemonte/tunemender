import Foundation

/// Copies dropped music onto the card, converting and normalizing on the Mac first.
public struct ImportPlan: Sendable {
    public struct Item: Sendable {
        public let source: URL
        public let destinationFolder: URL
        public let destinationName: String
        public let needsConversion: Bool
        /// Folder the file was found in, searched for a cover image if the files carry none.
        public let originFolder: URL
        public var retro: RetroTrack?
        /// The passage of a file a CUE sheet names, when this item is one of its tracks.
        public var cue: CueTrack?
        /// Tags written in the copy when it has none: the source is never touched.
        public var fill: [String: String] = [:]
        /// Tags the copy must carry, written when they differ.
        public var set: [String: String] = [:]

        public var destination: URL { destinationFolder.appendingPathComponent(destinationName) }
    }

    public var root: URL
    public var items: [Item] = []
    /// Files that already exist at their destination; never overwritten.
    public var conflicts: [URL] = []
    public var ignoredCount = 0
    /// Files in a format the player does not read, refused because ffmpeg is missing.
    public var unconvertible: [URL] = []
    public var totalBytes: Int64 = 0
    public var freeBytes: Int64 = 0
    /// A cover for the folders whose files and source folder have none, by destination folder path.
    public var covers: [String: Data] = [:]

    public var newFolders: [URL] {
        Array(Set(items.map(\.destinationFolder))).filter { !FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }
    public var conversionCount: Int { items.filter(\.needsConversion).count }
    public var hasEnoughSpace: Bool { totalBytes <= freeBytes }
}

public enum Importer {
    static let acceptedExtensions: Set<String> = Set(["mp3", "flac", "m4a", "ogg", "opus"]).union(RetroMusic.extensions)

    /// Free space on the volume holding `url`.
    public static func freeSpace(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    /// Builds the plan. Reads the dropped files; writes nothing.
    public static func plan(inputs: [URL], root: URL, converterAvailable: Bool,
                            ffmpeg: URL? = RetroMusic.decoder, freeBytes: Int64? = nil) -> ImportPlan {
        var plan = ImportPlan(root: root)
        plan.freeBytes = freeBytes ?? freeSpace(at: root)
        var taken: Set<String> = []
        var retroFiles: [URL] = []

        func add(_ source: URL, folderName: String) {
            let ext = source.pathExtension.lowercased()
            if RetroMusic.extensions.contains(ext) {
                guard converterAvailable && RetroMusic.canDecode(ext, ffmpeg: ffmpeg) else {
                    plan.unconvertible.append(source)
                    return
                }
                retroFiles.append(source)
                return
            }
            let kind = AudioKind.from(extension: ext)
            let profile = Profile.current
            // What the player does not read is converted; without ffmpeg it is refused, and said.
            var needsConversion = profile.convertsFormats && (kind.map { !profile.reads($0) } ?? false)
            if needsConversion && !converterAvailable { plan.unconvertible.append(source); return }
            // The profile may also ask for lighter MP3; without ffmpeg they are copied as they are.
            if converterAvailable, kind == .mp3, profile.shrinkMP3,
               let bitrate = Scanner.readTrack(source)?.track.bitrate, profile.shrinks(bitrate) {
                needsConversion = true
            }
            let folder = root.appendingPathComponent(FATName.sanitize(folderName), isDirectory: true)
            var name = FATName.sanitize(source.lastPathComponent)
            if needsConversion { name = (name as NSString).deletingPathExtension + ".mp3" }
            let destination = folder.appendingPathComponent(name)
            // FAT is case-insensitive: compare lowercased paths.
            if FileManager.default.fileExists(atPath: destination.path) || !taken.insert(destination.path.lowercased()).inserted {
                plan.conflicts.append(source)
                return
            }
            let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            plan.totalBytes += Int64(size)
            plan.items.append(.init(source: source, destinationFolder: folder, destinationName: name,
                                    needsConversion: needsConversion, originFolder: source.deletingLastPathComponent()))
        }

        for input in inputs {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let enumerator = FileManager.default.enumerator(at: input, includingPropertiesForKeys: [.isRegularFileKey],
                                                                options: [.skipsHiddenFiles])
                let files = (enumerator?.allObjects as? [URL] ?? []).sorted { $0.path < $1.path }
                for file in files {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    if acceptedExtensions.contains(file.pathExtension.lowercased()) {
                        add(file, folderName: file.deletingLastPathComponent().lastPathComponent)
                    } else {
                        plan.ignoredCount += 1
                    }
                }
            } else if acceptedExtensions.contains(input.pathExtension.lowercased()) {
                add(input, folderName: looseFolderName(for: input))
            } else {
                plan.ignoredCount += 1
            }
        }
        if !retroFiles.isEmpty {
            let tracks = LibraryIndex.read(files: retroFiles, covers: nil, ffmpeg: ffmpeg)
            let albums = LibraryGrouper.albums(from: tracks)
            let retro = LibrarySender.plan(albums, root: root, converterAvailable: converterAvailable,
                                          ffmpeg: ffmpeg, freeBytes: plan.freeBytes).plan
            plan.conflicts += retro.conflicts
            plan.unconvertible += retro.unconvertible
            for item in retro.items {
                if taken.insert(item.destination.path.lowercased()).inserted {
                    plan.items.append(item)
                    plan.totalBytes += item.retro?.estimatedMP3Bytes ?? 0
                } else { plan.conflicts.append(item.source) }
            }
        }
        return plan
    }

    /// "<album artist or artist> - <album>" from the tags, or "Unknown Album".
    static func looseFolderName(for file: URL) -> String {
        guard let (track, _) = Scanner.readTrack(file), !track.album.isEmpty else { return "Unknown Album" }
        let artist = track.albumArtist.isEmpty ? track.artist : track.albumArtist
        return artist.isEmpty ? track.album : "\(artist) - \(track.album)"
    }

    /// The canonical cover for one destination folder: the most common picture in the files,
    /// else a cover image next to them. Nil if there is none.
    static func cover(for items: [ImportPlan.Item]) -> Data? {
        var counts: [String: (data: Data, count: Int)] = [:]
        for item in items where item.retro == nil {
            guard let file = TagFile(url: item.source, readOnly: true) else { continue }
            if let first = file.pictures().first?.data {
                counts[ImageInspector.sha256(first), default: (first, 0)].count += 1
            }
            file.close()
        }
        var source = counts.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }?.value.data
        if source == nil {
            let anyPNG = items.contains { $0.retro != nil }
            for folder in Set(items.map(\.originFolder)).sorted(by: { $0.path < $1.path }) {
                if let image = Fixer.folderImage(in: folder, anyPNG: anyPNG), let data = try? Data(contentsOf: image) { source = data; break }
            }
        }
        guard let source else { return nil }
        // A profile that does not resize covers takes the picture as it is.
        if Profile.current.resizesCovers { return try? CoverNormalizer.normalize(source) }
        return source
    }

    /// The cover as the profile wants it embedded: resized when it asks for it.
    static func preparedCover(_ data: Data) -> Data {
        guard Profile.current.resizesCovers else { return data }
        return (try? CoverNormalizer.normalize(data)) ?? data
    }

    /// Runs the import. Every file is prepared in a temporary folder on the Mac; only the result reaches the card.
    /// `anchors`: the folders of the top the plan writes into, by path, with what tells each apart
    /// (`DriveFolders.seen`). Each is checked again before anything goes into it: one replaced meanwhile gets
    /// nothing, and the rest of its files are given up (`folderChanged`).
    public static func run(_ plan: ImportPlan, converter: Converter?,
                           progress: ((Int, Int) -> Void)? = nil,
                           shouldContinue: () -> Bool = { true },
                           driveThere: () -> Bool = { true },
                           anchors: [String: String] = [:]) -> FixReport {
        var report = FixReport()
        for conflict in plan.conflicts { report.skipped.append((conflict, L("A file with the same name already exists"))) }
        for file in plan.unconvertible { report.skipped.append((file, Converter.installHint)) }
        guard plan.hasEnoughSpace else {
            report.failures.append((plan.root, L("Not enough space on the destination")))
            return report
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tunemender-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do { try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true) } catch {
            report.failures.append((temporary, error.localizedDescription))
            return report
        }

        let groups = Dictionary(grouping: plan.items, by: \.destinationFolder)
        var done = 0
        for folder in groups.keys.sorted(by: { $0.path < $1.path }) {
            let items = groups[folder]!
            // A profile that does not embed covers sends the files as they are.
            let cover: Data? = Profile.current.embedsCovers
                ? (cover(for: items) ?? plan.covers[folder.path].map(preparedCover))
                : nil
            for item in items {
                // The drive first (gone, or another one in its place): said as such, never as a stop.
                guard driveThere(), FileManager.default.fileExists(atPath: plan.root.path) else { report.volumeLost = true; return report }
                guard shouldContinue() else { report.cancelled = true; return report }
                let anchor = Importer.anchor(of: item.destinationFolder, root: plan.root, anchors: anchors)
                do {
                    try importOne(item, cover: cover, converter: converter, temporary: temporary, root: plan.root, anchor: anchor,
                                  goOn: { shouldContinue() && driveThere() })
                    if item.needsConversion { report.converted.append(item.destination) } else { report.written.append(item.destination) }
                } catch {
                    // A drive gone or swapped (a conversion killed, a copy cut short) is said as such, never
                    // as a failure of that file.
                    if !driveThere() || !FileManager.default.fileExists(atPath: plan.root.path) { report.volumeLost = true; return report }
                    // A conversion killed by the stop asked for fails like any other: it is the stop.
                    if error is JobStopped || !shouldContinue() { report.cancelled = true; return report }
                    report.failures.append((item.source, error.localizedDescription))
                    // Its folder is no longer the one it was given: nothing more goes there.
                    if error is FolderChanged { report.folderChanged = true; return report }
                }
                done += 1
                progress?(done, plan.items.count)
            }
        }
        return report
    }

    /// Said when the folder of the top a file goes to is no longer the one it was given.
    public struct FolderChanged: LocalizedError {
        public var errorDescription: String? { L("Cannot write") }
    }

    /// The folder of the top `folder` lies in, with what told it apart when the plan was made.
    static func anchor(of folder: URL, root: URL, anchors: [String: String]) -> (url: URL, made: String)? {
        let base = root.standardizedFileURL.pathComponents, path = folder.standardizedFileURL.pathComponents
        guard path.count > base.count, Array(path.prefix(base.count)) == base else { return nil }
        let top = root.standardizedFileURL.appendingPathComponent(path[base.count], isDirectory: true)
        return anchors[top.path].map { (top, $0) }
    }

    /// True when every folder from `root` down to `folder` is there, a real folder (no link), and could be
    /// read. Nothing is read where this is false.
    public static func plainPath(from root: URL, to folder: URL) -> Bool {
        (try? refuseLinks(from: root, to: folder, allMade: true)) != nil
    }

    /// Throws when a folder between `root` and `folder` is a link (or not a folder), could not be looked at,
    /// or when `folder` is not under `root`. A folder not made yet ends the look, unless `allMade`.
    static func refuseLinks(from root: URL, to folder: URL, allMade: Bool = false) throws {
        let base = root.standardizedFileURL.pathComponents, path = folder.standardizedFileURL.pathComponents
        guard path.count >= base.count, Array(path.prefix(base.count)) == base else { throw Fixer.WriteError(L("Cannot write")) }
        var step = root.standardizedFileURL
        for part in path.dropFirst(base.count) {
            step.appendPathComponent(part)
            var info = stat()
            guard lstat(step.path, &info) == 0 else {
                if errno == ENOENT, !allMade { return }   // not made yet: nor below
                throw Fixer.WriteError(L("Cannot write"))
            }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw Fixer.WriteError(L("Cannot write")) }
        }
    }

    /// `goOn` is asked again once the file is ready on the Mac, before anything reaches the drive.
    /// `root`: where the plan sends; no folder between it and the file may be a link (one put there would
    /// send the file elsewhere).
    /// `anchor`: the folder of the top the file goes into, as it was when the plan was made: checked again
    /// before anything is made in it, and before the file takes its name there.
    static func importOne(_ item: ImportPlan.Item, cover: Data?, converter: Converter?, temporary: URL, root: URL? = nil,
                          anchor: (url: URL, made: String)? = nil, goOn: () -> Bool = { true }) throws {
        let still = { () throws in
            if let anchor, DriveFolders.seen(anchor.url) != .folder(anchor.made) { throw FolderChanged() }
        }
        let staged = temporary.appendingPathComponent("\(UUID().uuidString)-\(item.destinationName)")
        defer { try? FileManager.default.removeItem(at: staged) }
        if item.needsConversion {
            guard let converter else { throw Fixer.WriteError(Converter.installHint) }
            try converter.convertToMP3(source: item.source, destination: staged, cover: cover, retro: item.retro, cue: item.cue)
        } else {
            try FileManager.default.copyItem(at: item.source, to: staged)
            if let cover {
                let coverHash = ImageInspector.sha256(cover)
                guard let file = TagFile(url: staged, readOnly: false) else { throw Fixer.WriteError(L("Unreadable file")) }
                let pictures = file.pictures()
                let alreadyThere = pictures.count == 1 && ImageInspector.sha256(pictures[0].data) == coverHash
                    && (pictures[0].type.isEmpty || pictures[0].type == "Front Cover")
                if !alreadyThere {
                    let info = ImageInspector.inspect(cover)
                    guard file.setSinglePicture(cover, width: info.width, height: info.height), file.save() else {
                        file.close()
                        throw Fixer.WriteError(L("Cannot embed the cover"))
                    }
                }
                file.close()
            }
        }
        if !item.fill.isEmpty || !item.set.isEmpty {
            guard let file = TagFile(url: staged, readOnly: false) else { throw Fixer.WriteError(L("Unreadable file")) }
            var changed = false
            for (key, value) in item.fill where file.property(key).trimmingCharacters(in: .whitespaces).isEmpty {
                file.setProperty(key, value); changed = true
            }
            for (key, value) in item.set where file.property(key) != value {
                file.setProperty(key, value); changed = true
            }
            let saved = !changed || file.save()
            file.close()
            guard saved else { throw Fixer.WriteError(L("Cannot write the tags")) }
        }
        guard let prepared = TagFile(url: staged, readOnly: true) else { throw Fixer.WriteError(L("Prepared file unreadable")) }
        let length = prepared.lengthMilliseconds
        prepared.close()

        guard goOn() else { throw JobStopped() }
        guard !FileManager.default.fileExists(atPath: item.destination.path) else {
            throw Fixer.WriteError(L("A file with the same name already exists"))
        }
        try still()
        if let root { try refuseLinks(from: root, to: item.destinationFolder) }
        try FileManager.default.createDirectory(at: item.destinationFolder, withIntermediateDirectories: true)
        if let root { try refuseLinks(from: root, to: item.destinationFolder, allMade: true) }
        try still()
        // Copied under a hidden name of its own and checked there; only then given its name, never over
        // a file that came meanwhile. What fails takes away only that hidden copy.
        let hidden = item.destinationFolder.appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).\(item.destination.pathExtension)")
        do {
            try FileManager.default.copyItem(at: staged, to: hidden)
            guard let check = TagFile(url: hidden, readOnly: true) else { throw Fixer.WriteError(L("Unreadable copy")) }
            let copiedLength = check.lengthMilliseconds
            check.close()
            let stagedSize = try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize
            let copiedSize = try hidden.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard copiedLength == length, stagedSize == copiedSize else { throw Fixer.WriteError(L("Incomplete copy")) }
            guard goOn() else { throw JobStopped() }
            try still()
            if let root { try refuseLinks(from: root, to: item.destinationFolder, allMade: true) }
            // A move never replaces what is there: a file of that name that came meanwhile stays.
            guard !FileManager.default.fileExists(atPath: item.destination.path) else {
                throw Fixer.WriteError(L("A file with the same name already exists"))
            }
            try FileManager.default.moveItem(at: hidden, to: item.destination)
        } catch {
            try? FileManager.default.removeItem(at: hidden)
            throw error
        }
    }
}
