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
    public var audioQuality = Compressor.Quality.high
    /// Convert FLAC to MP3 when importing, and offer it when freeing space.
    /// On by default, like M4A: it is not known for sure that the car reads them.
    public var convertLossless = true
    /// Encode again the MP3 above `mp3ThresholdKbps` when importing, and offer it when freeing space.
    public var shrinkMP3 = false
    public var mp3ThresholdKbps = 250
    /// Convert M4A (AAC or Apple Lossless) to MP3 when importing, and offer it when freeing space.
    /// On by default: it is not known whether the car reads them.
    public var convertM4A = true
    /// "Fix everything" also writes again the covers that are already displayed, in the safest format.
    public var normalizeAllCovers = false

    public init(name: String) { self.name = name }

    /// A profile saved by an earlier version lacks the newer settings: they take their default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? L("Profile")
        coverMaxSide = try values.decodeIfPresent(Int.self, forKey: .coverMaxSide) ?? 800
        coverMaxKilobytes = try values.decodeIfPresent(Int.self, forKey: .coverMaxKilobytes) ?? 0
        audioQuality = try values.decodeIfPresent(Compressor.Quality.self, forKey: .audioQuality) ?? .high
        convertLossless = try values.decodeIfPresent(Bool.self, forKey: .convertLossless) ?? false
        shrinkMP3 = try values.decodeIfPresent(Bool.self, forKey: .shrinkMP3) ?? false
        mp3ThresholdKbps = try values.decodeIfPresent(Int.self, forKey: .mp3ThresholdKbps) ?? 250
        convertM4A = try values.decodeIfPresent(Bool.self, forKey: .convertM4A) ?? true
        normalizeAllCovers = try values.decodeIfPresent(Bool.self, forKey: .normalizeAllCovers) ?? false
    }

    public var coverMaxBytes: Int? { coverMaxKilobytes > 0 ? coverMaxKilobytes * 1000 : nil }

    /// Limits measured on the test car: covers up to 800 px are displayed. Everything but MP3 is converted.
    public static let standard = Profile(name: L("Standard"))

    /// Keeps the values inside what the rest of the code can work with.
    public var sanitized: Profile {
        var copy = self
        copy.coverMaxSide = min(max(coverMaxSide, 100), 4000)
        copy.coverMaxKilobytes = max(coverMaxKilobytes, 0)
        copy.mp3ThresholdKbps = min(max(mp3ThresholdKbps, 96), 320)
        if copy.name.trimmingCharacters(in: .whitespaces).isEmpty { copy.name = L("Profile") }
        return copy
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = Profile.standard

    /// The profile in force for the whole process.
    public static var current: Profile {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue.sanitized; lock.unlock() }
    }
}
