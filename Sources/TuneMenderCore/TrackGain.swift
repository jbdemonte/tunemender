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
    /// Used by the player, which only ever turns a track down.
    public static func factor(decibels: Double) -> Float {
        guard decibels.isFinite else { return 1 }
        return Float(min(1, max(0.1, pow(10, decibels / 20))))
    }

    /// The factor of a balancing correction, which may also turn a quiet track up: ±12 dB.
    public static func balanceFactor(decibels: Double) -> Float {
        guard decibels.isFinite else { return 1 }
        return Float(pow(10, min(12, max(-12, decibels)) / 20))
    }

    /// The level a volume tag aims at (ReplayGain 2), four decibels under the booth's own.
    public static let tagLevel = -18.0

    /// The factor the player gives a track it measured itself: the measure is brought to the
    /// level the tags aim at, so that measured and tagged tracks sound alike, and like a tag it
    /// only ever turns a track down.
    public static func measuredFactor(decibels: Double) -> Float {
        guard decibels.isFinite else { return 1 }
        return factor(decibels: decibels + (tagLevel - targetLevel))
    }

    /// The correction written in the file's tags, in decibels; nil when there is none.
    /// Call it off the main thread: it reads the file.
    public static func decibels(of file: URL) -> Double? {
        guard let tags = TagFile(url: file, readOnly: true) else { return nil }
        defer { tags.close() }
        return decibels(from: tags.allProperties())
    }

    /// Reads the file (TagLib, read-only) and gives its factor; 1 without a tag or when the file
    /// cannot be read. Call it off the main thread.
    public static func factor(of file: URL) -> Float {
        guard let decibels = decibels(of: file) else { return 1 }
        return factor(decibels: decibels)
    }

    // MARK: The level measured on the sound

    /// One gate of the measure: a block this long is loud or quiet as a whole.
    private static let gateSeconds = 0.4
    /// Under this the sound is not heard at all: about -70 dBFS.
    private static let silencePower = 1e-7
    /// The level the booth aims at, in the spirit of LUFS: a weighted RMS of the blocks still heard.
    public static let targetLevel = -14.0

    /// The level of `mono` (samples -1...1) in dBFS, as the mean power of 400 ms blocks, the quiet
    /// blocks left out twice: under -70 dBFS, then 10 dB under the mean of what is left. Nil for silence.
    /// This is a plain gated RMS, an approximation of LUFS documented as such.
    public static func measuredLevel(mono: [Float], sampleRate: Double) -> Double? {
        guard sampleRate.isFinite, sampleRate > 0 else { return nil }
        let block = max(1, Int(sampleRate * gateSeconds))
        guard mono.count >= block else { return nil }
        var powers: [Double] = []
        var start = 0
        while start < mono.count {
            let end = min(mono.count, start + block)
            var sum = 0.0
            for index in start..<end {
                let value = mono[index].isFinite ? Double(mono[index]) : 0
                sum += value * value
            }
            powers.append(sum / Double(end - start))
            start = end
        }
        let audible = powers.filter { $0.isFinite && $0 > silencePower }
        guard !audible.isEmpty else { return nil }
        let mean = audible.reduce(0, +) / Double(audible.count)
        let kept = audible.filter { $0 >= mean * 0.1 }
        guard !kept.isEmpty else { return nil }
        let power = kept.reduce(0, +) / Double(kept.count)
        guard power > 0 else { return nil }
        return 10 * log10(power)
    }

    /// How much to turn `mono` up or down to reach the level the booth aims at, within ±12 dB.
    /// Nil when there is nothing to measure.
    public static func balancing(mono: [Float], sampleRate: Double) -> Double? {
        guard let level = measuredLevel(mono: mono, sampleRate: sampleRate) else { return nil }
        return min(12, max(-12, targetLevel - level))
    }

    /// The correction and the peak of `mono`, for a measure that must not push the track over
    /// 0 dBFS. `peak` may be the peak of the file before it was thinned; the one in `mono` is used
    /// otherwise. Nil when there is nothing to measure.
    public static func balancingAndPeak(mono: [Float], sampleRate: Double,
                                        peak knownPeak: Float? = nil) -> (decibels: Double, peak: Float)? {
        guard let correction = balancing(mono: mono, sampleRate: sampleRate) else { return nil }
        let peak = knownPeak ?? mono.reduce(Float(0)) { max($0, abs($1.isFinite ? $1 : 0)) }
        return (limited(correction, peak: peak), peak)
    }

    /// A correction that never makes a known peak pass 0 dBFS, and stays within ±12 dB.
    public static func limited(_ decibels: Double, peak: Float) -> Double {
        guard decibels.isFinite else { return 0 }
        let bounded = min(12, max(-12, decibels))
        guard peak.isFinite, peak > 0 else { return bounded }
        let headroom = -20 * log10(Double(peak))
        // Only a file already over full scale can ask for less than the ±12 dB floor.
        return max(-12, min(bounded, headroom))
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
