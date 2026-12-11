import Foundation

/// What a given car stereo accepts and how music should be encoded for it.
/// The scan, the fixes, the import and the space saver all follow the current profile.
public struct Profile: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    /// Largest side of an embedded cover, in pixels.
    public var coverMaxSide = 800
    /// Largest weight of an embedded cover, in kilobytes; 0 means no limit.
    public var coverMaxKilobytes = 0
    /// MP3 quality used whenever something is converted.
    public var audioQuality = Compressor.Quality.k192
    /// The formats the player reads besides MP3. Anything else is converted to MP3 on its way to the drive,
    /// and pointed out when it is already there.
    public var reads: Set<AudioKind> = [.mp3]
    /// Write the tags of MP3 files in ID3v2.3, the version the most players read.
    public var id3v23 = false
    /// Encode again the MP3 above `mp3ThresholdKbps` when importing, and offer it when freeing space.
    public var shrinkMP3 = false
    public var mp3ThresholdKbps = 256
    /// "Fix everything" also writes again the covers that are already displayed, in the safest format.
    public var normalizeAllCovers = false
    /// The player merges the albums that bear the same title: they are pointed out, and told apart by "Fix".
    public var distinctTitles = true
    /// Convert what the player does not read (`reads`) to MP3, and point it out.
    public var convertsFormats = true
    /// Keep covers within `coverMaxSide` and `coverMaxKilobytes`, and point out those that exceed them.
    public var resizesCovers = true
    /// Put the album's cover into every file, and point out an absent or differing one.
    public var embedsCovers = true
    /// Complete and make tags consistent, in ID3v2.3 when asked, and tell albums of the same title apart.
    public var completesTags = true
    /// Rename folders and files ("01 - Title.mp3") on the drive.
    public var renamesFiles = true
    /// Point out unwanted files, and offer to clean them up.
    public var removesJunk = true

    public init(name: String) { self.name = name }

    /// A profile saved by an earlier version lacks the newer settings: they take their default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? L("Profile")
        coverMaxSide = try values.decodeIfPresent(Int.self, forKey: .coverMaxSide) ?? 800
        coverMaxKilobytes = try values.decodeIfPresent(Int.self, forKey: .coverMaxKilobytes) ?? 0
        audioQuality = try values.decodeIfPresent(Compressor.Quality.self, forKey: .audioQuality) ?? .k192
        if let known = try values.decodeIfPresent(Set<AudioKind>.self, forKey: .reads) {
            reads = known.union([.mp3])
        } else {
            // Saved before the profile listed formats: it said which ones to convert.
            let old = try decoder.container(keyedBy: OldKeys.self)
            if try old.decodeIfPresent(Bool.self, forKey: .convertLossless) == false { reads.insert(.flac) }
            if try old.decodeIfPresent(Bool.self, forKey: .convertM4A) == false { reads.insert(.m4a) }
        }
        id3v23 = try values.decodeIfPresent(Bool.self, forKey: .id3v23) ?? false
        shrinkMP3 = try values.decodeIfPresent(Bool.self, forKey: .shrinkMP3) ?? false
        mp3ThresholdKbps = try values.decodeIfPresent(Int.self, forKey: .mp3ThresholdKbps) ?? 256
        normalizeAllCovers = try values.decodeIfPresent(Bool.self, forKey: .normalizeAllCovers) ?? false
        distinctTitles = try values.decodeIfPresent(Bool.self, forKey: .distinctTitles) ?? true
        convertsFormats = try values.decodeIfPresent(Bool.self, forKey: .convertsFormats) ?? true
        resizesCovers = try values.decodeIfPresent(Bool.self, forKey: .resizesCovers) ?? true
        embedsCovers = try values.decodeIfPresent(Bool.self, forKey: .embedsCovers) ?? true
        completesTags = try values.decodeIfPresent(Bool.self, forKey: .completesTags) ?? true
        renamesFiles = try values.decodeIfPresent(Bool.self, forKey: .renamesFiles) ?? true
        removesJunk = try values.decodeIfPresent(Bool.self, forKey: .removesJunk) ?? true
    }

    private enum OldKeys: String, CodingKey { case convertLossless, convertM4A }

    /// MP3 is read by everything. Console music and the other read-only formats are converted.
    /// A profile that does not convert formats reads everything that can be read.
    public func reads(_ kind: AudioKind) -> Bool {
        guard kind != .retro && kind != .other else { return false }
        return !convertsFormats || kind == .mp3 || reads.contains(kind)
    }

    /// Ready-made profiles offered when one is created.
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case everywhere, recent, portable
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .everywhere: return L("Plays everywhere")
            case .recent: return L("Recent car stereo")
            case .portable: return L("Portable player")
            }
        }

        public var summary: String {
            switch self {
            case .everywhere: return L("MP3 only, covers of 500 px, ID3v2.3 tags.")
            case .recent: return L("FLAC and M4A kept, covers of 800 px.")
            case .portable: return L("Nothing converted, large covers.")
            }
        }

        public var profile: Profile {
            var profile = Profile(name: title)
            switch self {
            case .everywhere: profile.coverMaxSide = 500; profile.id3v23 = true
            case .recent: profile.reads = [.mp3, .flac, .m4a]
            case .portable: profile.reads = Set(AudioKind.driveFormats); profile.coverMaxSide = 1200
            }
            return profile
        }
    }

    /// Whether an MP3 of this bitrate is encoded again, lighter. Never at or below the bitrate produced: nothing would be gained.
    public func shrinks(_ bitrate: Int) -> Bool { shrinkMP3 && bitrate >= mp3ThresholdKbps && bitrate > audioQuality.kbps }

    public var coverMaxBytes: Int? { coverMaxKilobytes > 0 ? coverMaxKilobytes * 1000 : nil }

    /// Limits measured on the test car: covers up to 800 px are displayed. Everything but MP3 is converted.
    public static let standard = Profile(name: L("Standard"))

    /// The profile of a drive that is copied as it is. Not one of the profiles the user can change.
    public static let plainCopyID = UUID(uuidString: "00000054-0000-4000-8000-000000000054")!
    public static let plainCopy: Profile = {
        var profile = Profile(name: L("Plain copy"))
        profile.id = plainCopyID
        profile.reads = Set(AudioKind.driveFormats)
        profile.convertsFormats = false
        profile.resizesCovers = false
        profile.embedsCovers = false
        profile.completesTags = false
        profile.renamesFiles = false
        profile.removesJunk = false
        profile.shrinkMP3 = false
        return profile
    }()

    public var isPlainCopy: Bool { id == Profile.plainCopyID }

    /// Keeps the values inside what the rest of the code can work with.
    public var sanitized: Profile {
        var copy = self
        copy.coverMaxSide = min(max(coverMaxSide, 100), 4000)
        copy.coverMaxKilobytes = min(max(coverMaxKilobytes, 0), 100_000)
        copy.mp3ThresholdKbps = min(max(mp3ThresholdKbps, 96), 320)
        copy.reads.insert(.mp3)
        if copy.name.trimmingCharacters(in: .whitespaces).isEmpty { copy.name = L("Profile") }
        return copy
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = Profile.standard

    /// The profile of one job, for as long as it runs: albums sent to a drive that is not the open one follow
    /// the player of that drive. Set with `Profile.$forTask.withValue`; seen by the task only.
    @TaskLocal public static var forTask: Profile?

    /// The profile in force for the whole process.
    public static var current: Profile {
        get {
            if let forTask { return forTask }
            lock.lock(); defer { lock.unlock() }; return stored
        }
        set { lock.lock(); stored = newValue.sanitized; lock.unlock() }
    }
}
