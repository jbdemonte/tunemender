import Foundation

/// The correction of volume a file carries in its tags.
public enum TrackGain {
    /// The correction in decibels from the file's properties (TagLib keys), or nil if there is
    /// none. Order: REPLAYGAIN_TRACK_GAIN, then R128_TRACK_GAIN, then iTunNORM.
    public static func decibels(from properties: [String: String]) -> Double? {
        if let text = value("REPLAYGAIN_TRACK_GAIN", in: properties),
           let decibels = replayGain(text), plausible(decibels) { return decibels }
        if let text = value("R128_TRACK_GAIN", in: properties),
           let decibels = r128(text), plausible(decibels) { return decibels }
        if let text = iTunNormValue(in: properties),
           let decibels = iTunNorm(text), plausible(decibels) { return decibels }
        return nil
    }

    /// The volume factor (0…1) of a correction: 10^(dB/20), capped at 1; never under 0.1.
    public static func factor(decibels: Double) -> Float {
        guard decibels.isFinite else { return 1 }
        return Float(min(1, max(0.1, pow(10, decibels / 20))))
    }

    /// Reads the file (TagLib, read-only) and gives its factor; 1 without a tag or when the file
    /// cannot be read. Call it off the main thread.
    public static func factor(of file: URL) -> Float {
        guard let tags = TagFile(url: file, readOnly: true) else { return 1 }
        defer { tags.close() }
        guard let decibels = Self.decibels(from: tags.allProperties()) else { return 1 }
        return factor(decibels: decibels)
    }

    // MARK: Reading the tags

    /// The value of `key`, whatever the case of the keys.
    private static func value(_ key: String, in properties: [String: String]) -> String? {
        properties.first { $0.key.uppercased() == key }?.value
    }

    /// The commentary iTunes writes: ITUNNORM, or a comment key ending with it.
    private static func iTunNormValue(in properties: [String: String]) -> String? {
        let keys = properties.keys.filter { $0.uppercased().hasSuffix(":ITUNNORM") }.sorted()
        if let exact = value("ITUNNORM", in: properties) { return exact }
        return keys.first.flatMap { properties[$0] }
    }

    /// A decimal number, with an optional sign and an optional "dB" after it. A comma may stand
    /// for the decimal point, as in some French tags.
    private static func replayGain(_ text: String) -> Double? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.lowercased().hasSuffix("db") {
            number.removeLast(2)
            number = number.trimmingCharacters(in: .whitespaces)
        }
        guard !number.isEmpty else { return nil }
        return Double(number.replacingOccurrences(of: ",", with: "."))
    }

    /// R128 keeps a gain in Q7.8 over −23 LUFS; ReplayGain refers to −18 LUFS, five decibels away.
    private static func r128(_ text: String) -> Double? {
        let number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Int(number) else { return nil }
        return Double(raw) / 256 + 5
    }

    /// The two first numbers of iTunNORM, left and right; the louder of the two gives the level.
    private static func iTunNorm(_ text: String) -> Double? {
        let numbers = text.split(whereSeparator: \.isWhitespace)
        guard numbers.count >= 2,
              let left = hexadecimal(numbers[0]), let right = hexadecimal(numbers[1]) else { return nil }
        let level = max(left, right)
        guard level > 0 else { return nil }
        return -10 * log10(Double(level) / 1000)
    }

    /// One of the eight-digit hexadecimal numbers of an iTunNORM value.
    private static func hexadecimal(_ text: Substring) -> UInt32? {
        guard text.count == 8, text.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(text, radix: 16)
    }

    /// A correction beyond this range comes from a broken or unrelated tag.
    private static func plausible(_ decibels: Double) -> Bool {
        decibels.isFinite && (-30...30).contains(decibels)
    }
}
