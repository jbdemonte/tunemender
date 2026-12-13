import Foundation

/// Frees space on the card: FLAC and OGG become MP3, and heavy MP3 are encoded again, lighter.
/// The originals are deleted once the new file has been read back from the card; they are not saved.
/// Raised when a job is stopped between preparing a file on the Mac and writing it to the drive
/// (stopped by hand, or its drive taken out or swapped): nothing more was written there.
public struct JobStopped: Error { public init() {} }

public enum Compressor {
    /// The constant bitrate of the MP3s produced, one of those MP3 files are usually made at.
    public enum Quality: Int, CaseIterable, Codable, Sendable {
        case k128 = 128, k192 = 192, k256 = 256, k320 = 320

        /// Profiles saved before held a LAME variable-bitrate level: 2 (about 190 kbit/s), 4 (165) or 5 (130).
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(Int.self)
            self = Quality(rawValue: raw) ?? (raw == 5 ? .k128 : .k192)
        }

        /// In kbit/s.
        public var kbps: Int { rawValue }
        /// MP3 below this bitrate are left alone: encoding them again would gain little and cost quality.
        /// It is the next usual bitrate; nothing is above the highest.
        public var mp3ThresholdKbps: Int? {
            switch self {
            case .k128: return 192
            case .k192: return 256
            case .k256: return 320
            case .k320: return nil
            }
        }
    }

    public struct Options: Sendable {
        public var quality: Quality
        public var convertLossless: Bool
        public var shrinkMP3: Bool
        /// Overrides the quality's threshold; for tests.
        public var mp3ThresholdKbps: Int?
        public var convertM4A = false

        public init(quality: Quality = .k192, convertLossless: Bool = true, shrinkMP3: Bool = true, mp3ThresholdKbps: Int? = nil,
                    convertM4A: Bool = false) {
            self.convertM4A = convertM4A
            self.quality = quality; self.convertLossless = convertLossless
            self.shrinkMP3 = shrinkMP3; self.mp3ThresholdKbps = mp3ThresholdKbps
        }
    }

    public struct Item: Sendable {
        public let track: Track
        public let albumFolder: URL
        public let estimatedSize: Int64
    }

    public struct Result: Sendable {
        public var report = FixReport()
        public var bytesBefore: Int64 = 0
        public var bytesAfter: Int64 = 0
        public var touchedFolders: Set<URL> = []
        public var bytesFreed: Int64 { max(0, bytesBefore - bytesAfter) }
    }

    /// Size the MP3 of a track should have: its duration at the average bitrate, plus room for tags and cover.
    public static func estimatedSize(_ track: Track, quality: Quality) -> Int64 {
        Int64(track.lengthMilliseconds) * Int64(quality.kbps) / 8 + 150_000
    }

    /// The tracks worth converting. A track whose MP3 would not be at least a tenth smaller is left alone.
    public static func candidates(in albums: [Album], options: Options) -> [Item] {
        var items: [Item] = []
        for album in albums {
            for track in album.tracks {
                let wanted: Bool
                switch track.kind {
                case .flac, .ogg: wanted = options.convertLossless
                case .mp3:
                    let threshold = options.mp3ThresholdKbps ?? options.quality.mp3ThresholdKbps
                    wanted = options.shrinkMP3 && threshold.map { track.bitrate >= $0 && track.bitrate > options.quality.kbps } ?? false
                case .retro, .other: wanted = false
                case .m4a: wanted = options.convertM4A
                }
                let estimate = estimatedSize(track, quality: options.quality)
                if wanted, track.lengthMilliseconds > 0, estimate * 10 <= track.fileSize * 9 {
                    items.append(Item(track: track, albumFolder: album.folder, estimatedSize: estimate))
                }
            }
        }
        return items
    }

    static func freeBytes(at url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }

    /// Converts one track. Returns a skip reason, or nil on success.
    /// The new MP3 is built on the Mac, copied next to the original under a temporary name, read back,
    /// and only then does the original go; a file that would not be smaller is left alone.
    /// `goOn` is asked again right before anything is written to the drive and before the original is
    /// replaced: a job stopped, or a drive swapped for another, leaves the drive as it was.
    /// `mayClean`: the hidden copy may be taken away (the drive the job began on, the folder reached without a
    /// link), asked apart from a stop.
    static func convert(_ item: Item, converter: Converter, quality: Quality, goOn: () -> Bool = { true },
                        mayClean: () -> Bool = { true }) throws -> String? {
        let source = item.track.url
        // "x.MP3" is the same file as "x.mp3" on a drive: it is replaced under its own name.
        let isMP3 = source.pathExtension.lowercased() == "mp3"
        let destination = isMP3 ? source : source.deletingPathExtension().appendingPathExtension("mp3")
        let replacesItself = isMP3
        if !replacesItself, FileManager.default.fileExists(atPath: destination.path) {
            return L("%@ already exists", "\(destination.lastPathComponent)")
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tunemender-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let converted = temporary.appendingPathComponent(destination.lastPathComponent)
        try converter.convertToMP3(source: source, destination: converted, cover: nil, bitrate: quality.kbps)

        let newSize = Int64((try? converted.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        guard newSize > 0, newSize < item.track.fileSize else { return L("the MP3 would not be smaller") }
        if let free = freeBytes(at: source.deletingLastPathComponent()), free < newSize + 1_000_000 {
            return L("not enough room left on the drive for the temporary copy")
        }
        let staging = source.deletingLastPathComponent().appendingPathComponent(Cleaner.stagingPrefix + "\(UUID().uuidString.prefix(8)).mp3")
        guard goOn() else { throw JobStopped() }
        var staged = Cleaner.HiddenCopy(staging)
        do {
            try FileManager.default.copyItem(at: converted, to: staging)
            staged.made()
            guard staged.isStill else { throw Fixer.WriteError(L("Cannot write")) }
            guard let check = TagFile(url: staging, readOnly: true) else { throw Fixer.WriteError(L("MP3 unreadable on the drive")) }
            let length = check.lengthMilliseconds
            check.close()
            guard abs(length - item.track.lengthMilliseconds) <= 500 else { throw Fixer.WriteError(L("MP3 incomplete on the drive")) }
        } catch {
            staged.takeAway(mayClean())
            throw error
        }
        // The original goes only once the new file has its place, and only on the drive the job began on.
        guard goOn() else { staged.takeAway(mayClean()); throw JobStopped() }
        guard staged.isStill else { staged.takeAway(mayClean()); throw Fixer.WriteError(L("Cannot write")) }
        if replacesItself {
            _ = try FileManager.default.replaceItemAt(source, withItemAt: staging)
        } else {
            try FileManager.default.moveItem(at: staging, to: destination)
            guard goOn() else { throw JobStopped() }
            try FileManager.default.removeItem(at: source)
        }
        return nil
    }

    /// `root`: the drive's folder the albums were read from. An album's folder must be reached from it without
    /// a link (none put in its place since), checked before each file and again before each write.
    public static func run(_ items: [Item], converter: Converter, quality: Quality,
                           progress: ((Int, Int) -> Void)? = nil,
                           shouldContinue: () -> Bool = { true },
                           driveThere: () -> Bool = { true },
                           root: URL? = nil) -> Result {
        var result = Result()
        let plain = { (folder: URL) in root.map { Importer.plainPath(from: $0, to: folder) } ?? true }
        // The drive gone, or swapped (the album's folder not there, and no link put in its place).
        func gone(_ folder: URL) -> Bool {
            !driveThere() || (!FileManager.default.fileExists(atPath: folder.path) && !(root.map { Importer.linkInPath(from: $0, to: folder) } ?? false))
        }
        for (index, item) in items.enumerated() {
            // The drive first (gone, or another one in its place): said as such, not as a stop.
            guard !gone(item.albumFolder) else { result.report.volumeLost = true; break }
            guard shouldContinue() else { result.report.cancelled = true; break }
            let url = item.track.url
            do {
                guard plain(item.albumFolder) else { throw Fixer.WriteError(L("Cannot write")) }
                // `driveThere` is read afresh right before each write: never a look of a moment ago.
                if let reason = try convert(item, converter: converter, quality: quality,
                                            goOn: { shouldContinue() && driveThere() && plain(item.albumFolder) },
                                            mayClean: { driveThere() && plain(item.albumFolder) }) {
                    result.report.skipped.append((url, reason))
                } else {
                    let output = url.deletingPathExtension().appendingPathExtension("mp3")
                    result.report.converted.append(url)
                    result.bytesBefore += item.track.fileSize
                    result.bytesAfter += Int64((try? output.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                    result.touchedFolders.insert(item.albumFolder)
                }
            } catch {
                // A drive gone or swapped (a conversion killed, a copy cut short) is said as such, never as
                // a failure of that file.
                if gone(item.albumFolder) { result.report.volumeLost = true; break }
                // A conversion killed by the stop asked for fails like any other: it is the stop. A folder
                // become a link stops nothing: that file fails.
                if !shouldContinue() || (error is JobStopped && plain(item.albumFolder)) { result.report.cancelled = true; break }
                result.report.failures.append((url, plain(item.albumFolder) ? error.localizedDescription : L("Cannot write")))
            }
            progress?(index + 1, items.count)
        }
        return result
    }
}

/// Removes an album from the card.
public enum Remover {
    /// Deletes the files directly in the album's folder, then the folder and its parents if they are left empty,
    /// never going above `root`. An album whose tracks sit at the root loses only its tracks.
    /// Returns the bytes freed.
    /// With `pinned` (a folder opened on the drive, `root` or above it), every file and folder is reached
    /// from it only: never on another drive mounted in its place since. `goOn` is asked before each.
    @discardableResult
    public static func delete(_ album: Album, root: URL, pinned: Cleaner.Pinned? = nil, goOn: () -> Bool = { true }) throws -> Int64 {
        let manager = FileManager.default
        let folder = album.folder.standardizedFileURL, top = root.standardizedFileURL
        var freed: Int64 = 0
        func remove(_ url: URL) throws {
            guard goOn() else { throw JobStopped() }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if let pinned {
                guard pinned.unlinkFile(url) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } else {
                try manager.removeItem(at: url)
            }
            freed += size
        }
        func removeFolder(_ url: URL) throws {
            guard goOn() else { throw JobStopped() }
            if let pinned {
                guard pinned.removeEmptyFolder(url) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            } else {
                try manager.removeItem(at: url)
            }
        }
        if folder.path == top.path {
            for track in album.tracks { try remove(track.url) }
            return freed
        }
        guard folder.path.hasPrefix(top.path + "/") else { throw Fixer.WriteError(L("Folder outside the drive")) }
        for name in Cleaner.entryNames(of: folder) {
            let url = folder.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue { try remove(url) }
        }
        var current = folder
        while current.path != top.path, current.path.hasPrefix(top.path + "/"),
              manager.fileExists(atPath: current.path), Cleaner.entryNames(of: current).isEmpty {
            try removeFolder(current)
            current = current.deletingLastPathComponent().standardizedFileURL
        }
        return freed
    }
}
