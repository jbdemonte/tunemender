import Foundation

/// The curves the listener saved under a name of their own, kept from one launch to the next.
public struct EqualiserPresets: Codable, Equatable, Sendable {
    public struct Saved: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public var name: String
        /// Ten values, fitted like those of Equaliser.
        public var gains: [Double]
    }

    public static let nameLimit = 40
    public static let countLimit = 50
    /// In the order of the menu: by name, localizedStandardCompare.
    public private(set) var all: [Saved]

    /// Where the presets are kept in the defaults.
    private static let key = "playerEqualiserPresets"

    public init() {
        all = []
    }

    /// The name as it is kept: trimmed, cut to nameLimit characters. Nil when nothing is left.
    public static func cleaned(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(nameLimit))
    }

    /// Saves a curve. A name already taken (case and accents ignored, after cleaning) has its curve
    /// replaced and keeps its id. Returns nil when the name is empty, or when the list is full and
    /// the name is new.
    @discardableResult
    public mutating func save(_ name: String, gains: [Double]) -> Saved? {
        guard let cleaned = Self.cleaned(name) else { return nil }
        let fitted = Equaliser.fitted(gains)
        if let index = all.firstIndex(where: { Self.sameName($0.name, cleaned) }) {
            // The curve is replaced; the name keeps the spelling it was saved with.
            let saved = Saved(id: all[index].id, name: all[index].name, gains: fitted)
            all[index] = saved
            sort()
            return saved
        }
        guard all.count < Self.countLimit else { return nil }
        let saved = Saved(id: UUID(), name: cleaned, gains: fitted)
        all.append(saved)
        sort()
        return saved
    }

    /// Gives a saved curve another name. False when the name is empty or already that of another curve.
    @discardableResult
    public mutating func rename(_ id: UUID, to name: String) -> Bool {
        guard let cleaned = Self.cleaned(name), let index = all.firstIndex(where: { $0.id == id }) else { return false }
        guard !all.contains(where: { $0.id != id && Self.sameName($0.name, cleaned) }) else { return false }
        all[index].name = cleaned
        sort()
        return true
    }

    public mutating func delete(_ id: UUID) {
        all.removeAll { $0.id == id }
    }

    /// The saved curve these gains are (to 0.05 dB), the first by name when several match.
    public func match(_ gains: [Double]) -> Saved? {
        matching(gains).first
    }

    /// Each saved name for this curve has its own entry to delete in the menu.
    public func matching(_ gains: [Double]) -> [Saved] {
        let fitted = Equaliser.fitted(gains)
        return all.filter { saved in
            zip(saved.gains, fitted).allSatisfy { pair in abs(pair.0 - pair.1) <= 0.05 }
        }
    }

    /// The saved curve kept under this name, case and accents ignored.
    public func saved(named name: String) -> Saved? {
        guard let cleaned = Self.cleaned(name) else { return nil }
        return all.first { Self.sameName($0.name, cleaned) }
    }

    /// The equaliser presets kept in `defaults`; none when nothing was kept or it cannot be read.
    public static func load(_ defaults: UserDefaults = .standard) -> EqualiserPresets {
        guard let data = defaults.data(forKey: Self.key),
              let presets = try? JSONDecoder().decode(EqualiserPresets.self, from: data) else { return EqualiserPresets() }
        return presets
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    // MARK: The file

    private enum CodingKeys: String, CodingKey { case all }

    /// Tolerant: an entry with no name is left out, gains are fitted, and the list is cut to
    /// countLimit after being put in the order of the menu. A list that cannot be read is empty.
    public init(from decoder: Decoder) throws {
        self.init()
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            if let saved = try? container.decode([Saved].self, forKey: .all) {
                adopt(saved)
            }
        } else if let saved = try? decoder.singleValueContainer().decode([Saved].self) {
            adopt(saved)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(all, forKey: .all)
    }

    // MARK: The list

    private mutating func adopt(_ saved: [Saved]) {
        var seen = Set<String>()
        var kept: [Saved] = []
        for entry in saved {
            guard let name = Self.cleaned(entry.name) else { continue }
            let key = Self.folded(name)
            guard seen.insert(key).inserted else { continue }
            kept.append(Saved(id: entry.id, name: name, gains: Equaliser.fitted(entry.gains)))
        }
        kept.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        all = Array(kept.prefix(Self.countLimit))
    }

    private mutating func sort() {
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The name as it is compared: case and accents ignored.
    private static func folded(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    private static func sameName(_ first: String, _ second: String) -> Bool {
        folded(first) == folded(second)
    }
}
