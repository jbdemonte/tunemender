import Foundation

/// A colour read from a skin file, kept as its four numbers so that the application can draw it
/// without this module knowing about SwiftUI.
public struct SkinColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    /// "#RRGGBB" or "#RRGGBBAA", the only two forms a skin may write.
    public init?(hex text: String) {
        guard text.hasPrefix("#"), text.count == 7 || text.count == 9 else { return nil }
        let digits = text.dropFirst()
        guard digits.allSatisfy({ $0.isHexDigit }), let number = UInt64(digits, radix: 16) else { return nil }
        if digits.count == 6 {
            self.init(red: Double((number >> 16) & 0xFF) / 255,
                      green: Double((number >> 8) & 0xFF) / 255,
                      blue: Double(number & 0xFF) / 255)
        } else {
            self.init(red: Double((number >> 24) & 0xFF) / 255,
                      green: Double((number >> 16) & 0xFF) / 255,
                      blue: Double((number >> 8) & 0xFF) / 255,
                      alpha: Double(number & 0xFF) / 255)
        }
    }

    /// The colour as a skin writes it; the alpha is left out when it is opaque.
    public var hex: String {
        func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        let base = String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        let a = byte(alpha)
        return a == 255 ? base : base + String(format: "%02X", a)
    }

    static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> SkinColor {
        SkinColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    static func grey(_ white: Double, _ alpha: Double = 1) -> SkinColor {
        SkinColor(white: white, alpha: alpha)
    }
}

/// A skin as its file writes it: raw values, all optional but the name. The application turns it
/// into what it draws; this module only reads and checks it, and nothing in a skin is executed.
public struct SkinFile: Equatable, Sendable, Identifiable {
    public static let fileExtension = "tmskin"
    public static let heaviestFile = 256 << 10
    public static let mostSkins = 200
    /// The skins drawn in code, which a file may be based on and whose names it may not take.
    public static let baseIDs = ["night", "steel", "studio"]

    public enum FontDesign: String, CaseIterable, Sendable { case standard = "default", rounded, monospaced, serif }
    public enum Scheme: String, CaseIterable, Sendable { case dark, light }
    public enum ButtonStyle: String, CaseIterable, Sendable { case raised, flat, outlined, glass }
    public enum KnobStyle: String, CaseIterable, Sendable { case dial, flat, ring }
    public enum FaderStyle: String, CaseIterable, Sendable { case cap, bar }
    public enum PlatterStyle: String, CaseIterable, Sendable { case record, flat }
    public enum MixerPlacement: String, CaseIterable, Sendable { case centre, bottom, left, right }
    public enum WavesPlacement: String, CaseIterable, Sendable { case top, bottom, hidden }
    public enum PlatterPlacement: String, CaseIterable, Sendable { case outer, inner, hidden }
    public enum DeckRow: String, CaseIterable, Sendable { case screen, overview, marks, loops, jumps, transport }
    public enum LowerPlacement: String, CaseIterable, Sendable { case shown, collapsed }

    public struct Layout: Equatable, Sendable {
        public var mixer: MixerPlacement?
        public var waves: WavesPlacement?
        public var platter: PlatterPlacement?
        public var deckOrder: [DeckRow]?
        public var lower: LowerPlacement?

        public init(mixer: MixerPlacement? = nil, waves: WavesPlacement? = nil,
                    platter: PlatterPlacement? = nil, deckOrder: [DeckRow]? = nil,
                    lower: LowerPlacement? = nil) {
            self.mixer = mixer
            self.waves = waves
            self.platter = platter
            self.deckOrder = deckOrder
            self.lower = lower
        }
    }

    public struct Failure: Error, Equatable, Sendable {
        public let url: URL
        public let message: String
        public init(url: URL, message: String) { self.url = url; self.message = message }
    }

    /// The file name without its extension: what names a skin.
    public let id: String
    public var name: String
    public var basedOn: String?

    public var backdrop: [SkinColor]?
    public var plate: [SkinColor]?
    public var edge: SkinColor?
    public var corner: Double?
    public var text: SkinColor?
    public var dim: SkinColor?
    public var deckA: SkinColor?
    public var deckB: SkinColor?
    public var accent: SkinColor?
    public var knob: [SkinColor]?
    public var knobMark: SkinColor?
    public var cap: [SkinColor]?
    public var slot: SkinColor?
    public var buttonFace: SkinColor?
    public var screen: SkinColor?
    public var screenText: SkinColor?
    public var disc: [SkinColor]?
    public var groove: SkinColor?
    public var metal: [SkinColor]?
    public var waveLow: SkinColor?
    public var waveMid: SkinColor?
    public var waveHigh: SkinColor?
    public var font: FontDesign?
    public var glow: Double?
    public var screws: Bool?
    public var scheme: Scheme?

    public var buttonStyle: ButtonStyle?
    public var buttonCorner: Double?
    public var knobStyle: KnobStyle?
    public var faderStyle: FaderStyle?
    public var platterStyle: PlatterStyle?
    public var controlScale: Double?
    public var labelSize: Double?

    public var layout: Layout?

    /// Where a file with no `based_on` starts from.
    public var baseID: String { basedOn ?? "night" }

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    // MARK: Reading

    /// Reads a skin file. Every error names the field it comes from, and says what was wrong with it.
    public static func parse(_ data: Data, url: URL) throws -> SkinFile {
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) }
        catch { throw failure(error, url: url) }
        guard let name = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw Failure(url: url, message: L("The skin has no name: the “name” field is missing or empty."))
        }
        var skin = SkinFile(id: url.deletingPathExtension().lastPathComponent, name: name)
        // A base is checked by `load(in:)`, which alone knows which files of the folder can be read.
        skin.basedOn = raw.based_on
        skin.backdrop = try gradient(raw.backdrop, "backdrop", url)
        skin.plate = try gradient(raw.plate, "plate", url)
        skin.edge = try colour(raw.edge, "edge", url)
        skin.corner = try number(raw.corner, "corner", 0...28, url)
        skin.text = try colour(raw.text, "text", url)
        skin.dim = try colour(raw.dim, "dim", url)
        skin.deckA = try colour(raw.deck_a, "deck_a", url)
        skin.deckB = try colour(raw.deck_b, "deck_b", url)
        skin.accent = try colour(raw.accent, "accent", url)
        skin.knob = try gradient(raw.knob, "knob", url)
        skin.knobMark = try colour(raw.knob_mark, "knob_mark", url)
        skin.cap = try gradient(raw.cap, "cap", url)
        skin.slot = try colour(raw.slot, "slot", url)
        skin.buttonFace = try colour(raw.button_face, "button_face", url)
        skin.screen = try colour(raw.screen, "screen", url)
        skin.screenText = try colour(raw.screen_text, "screen_text", url)
        skin.disc = try gradient(raw.disc, "disc", url)
        skin.groove = try colour(raw.groove, "groove", url)
        skin.metal = try gradient(raw.metal, "metal", url)
        skin.waveLow = try colour(raw.wave_low, "wave_low", url)
        skin.waveMid = try colour(raw.wave_mid, "wave_mid", url)
        skin.waveHigh = try colour(raw.wave_high, "wave_high", url)
        skin.font = try choice(raw.font, "font", FontDesign.self, url)
        skin.glow = try number(raw.glow, "glow", 0...1, url)
        skin.screws = raw.screws
        skin.scheme = try choice(raw.scheme, "scheme", Scheme.self, url)

        skin.buttonStyle = try choice(raw.button_style, "button_style", ButtonStyle.self, url)
        skin.buttonCorner = try number(raw.button_corner, "button_corner", 0...16, url)
        skin.knobStyle = try choice(raw.knob_style, "knob_style", KnobStyle.self, url)
        skin.faderStyle = try choice(raw.fader_style, "fader_style", FaderStyle.self, url)
        skin.platterStyle = try choice(raw.platter_style, "platter_style", PlatterStyle.self, url)
        skin.controlScale = try number(raw.control_scale, "control_scale", 0.85...1.3, url)
        skin.labelSize = try number(raw.label_size, "label_size", 0.85...1.3, url)

        if let rawLayout = raw.layout {
            var layout = Layout()
            layout.mixer = try choice(rawLayout.mixer, "layout.mixer", MixerPlacement.self, url)
            layout.waves = try choice(rawLayout.waves, "layout.waves", WavesPlacement.self, url)
            layout.platter = try choice(rawLayout.platter, "layout.platter", PlatterPlacement.self, url)
            layout.lower = try choice(rawLayout.lower, "layout.lower", LowerPlacement.self, url)
            if let order = rawLayout.deck_order {
                var rows: [DeckRow] = []
                for text in order {
                    guard let row = DeckRow(rawValue: text) else {
                        throw Failure(url: url, message: L("Unknown row “%@” in layout.deck_order.", text))
                    }
                    guard !rows.contains(row) else {
                        throw Failure(url: url, message: L("The row “%@” is named twice in layout.deck_order.", text))
                    }
                    rows.append(row)
                }
                layout.deckOrder = rows
            }
            if layout.mixer != nil || layout.waves != nil || layout.platter != nil || layout.deckOrder != nil || layout.lower != nil {
                skin.layout = layout
            }
        }
        return skin
    }

    /// The identifier a saved setting names. Skins used to be saved as "file:<name>"; they are now
    /// named by their file name alone, and a setting from yesterday still finds its skin.
    public static func chosenID(_ saved: String) -> String {
        saved.hasPrefix("file:") ? String(saved.dropFirst("file:".count)) : saved
    }

    /// Reads every skin of a folder, in the order of their file names. The files beyond the limit
    /// are left out, and each says so. A name drawn in code is reserved; a `based_on` that no
    /// readable file of the folder nor the code holds is an error, and so is a cycle.
    public static func load(in folder: URL) -> (skins: [SkinFile], failures: [Failure]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == fileExtension && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var parsed: [SkinFile] = []
        var failures: [Failure] = []
        for (index, url) in files.enumerated() {
            guard index < mostSkins else {
                failures.append(Failure(url: url, message: L("Left out: the folder holds more than %@ skins.", "\(mostSkins)")))
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= heaviestFile else {
                failures.append(Failure(url: url, message: L("The file is too large (at most 256 KB).")))
                continue
            }
            guard let data = try? Data(contentsOf: url) else {
                failures.append(Failure(url: url, message: L("The file cannot be read.")))
                continue
            }
            do {
                let skin = try parse(data, url: url)
                guard !baseIDs.contains(skin.id) else {
                    throw Failure(url: url, message: L("This name is reserved by the application."))
                }
                parsed.append(skin)
            } catch let failure as Failure { failures.append(failure) }
            catch { failures.append(Failure(url: url, message: error.localizedDescription)) }
        }
        let resolved = resolve(parsed, in: folder)
        failures += resolved.failures
        return (resolved.skins, failures)
    }

    /// Keeps the skins whose base can be followed to one drawn in code, and says what is wrong with
    /// the others: a missing base, or a chain that turns back on itself.
    private static func resolve(_ skins: [SkinFile], in folder: URL) -> (skins: [SkinFile], failures: [Failure]) {
        let byID = Dictionary(skins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let drawnInCode = Set(baseIDs)
        func url(_ id: String) -> URL { folder.appendingPathComponent(id + "." + fileExtension) }

        var failures: [String: Failure] = [:]
        // A base that is neither drawn in code nor held by a readable file is missing.
        for skin in skins {
            guard let base = skin.basedOn, !drawnInCode.contains(base), byID[base] == nil else { continue }
            failures[skin.id] = Failure(url: url(skin.id), message: L("Unknown base skin “%@” in based_on.", base))
        }

        // Follow every chain that ends in the code: no based_on means night.
        var resolved = drawnInCode
        var changed = true
        while changed {
            changed = false
            for skin in skins where failures[skin.id] == nil && !resolved.contains(skin.id) {
                guard let base = skin.basedOn else {
                    resolved.insert(skin.id)
                    changed = true
                    continue
                }
                if resolved.contains(base) {
                    resolved.insert(skin.id)
                    changed = true
                }
            }
        }

        // What is left names itself or one another. The cycles name their files; what depends on
        // a cycle cannot be read either, and says the same.
        var edges: [String: String] = [:]
        for skin in skins {
            guard let base = skin.basedOn, byID[base] != nil, !resolved.contains(skin.id) else { continue }
            edges[skin.id] = base
        }
        var state: [String: Int] = [:]
        var path: [String] = []
        var cycles: [[String]] = []
        func visit(_ id: String) {
            state[id] = 1
            path.append(id)
            if let base = edges[id] {
                if state[base] == 1 {
                    let start = path.firstIndex(of: base) ?? 0
                    cycles.append(Array(path[start...]))
                } else if state[base] == nil {
                    visit(base)
                }
            }
            path.removeLast()
            state[id] = 2
        }
        for id in edges.keys.sorted() where state[id] == nil { visit(id) }
        for cycle in cycles {
            let names = cycle.map { $0 + "." + fileExtension }.sorted().joined(separator: ", ")
            let message = L("These skins are based on one another: %@.", names)
            for id in cycle where failures[id] == nil {
                failures[id] = Failure(url: url(id), message: message)
            }
        }
        changed = true
        while changed {
            changed = false
            for skin in skins where failures[skin.id] == nil && !resolved.contains(skin.id) {
                guard let base = skin.basedOn, let failure = failures[base] else { continue }
                failures[skin.id] = Failure(url: url(skin.id), message: failure.message)
                changed = true
            }
        }

        return (skins.filter { failures[$0.id] == nil },
                failures.values.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending })
    }

    // MARK: Writing

    /// The file as JSON, with the fields it holds. A duplicated skin is written with every field.
    public func encoded() throws -> Data {
        var raw = Raw()
        raw.name = name
        raw.based_on = basedOn
        raw.backdrop = backdrop?.map(\.hex)
        raw.plate = plate?.map(\.hex)
        raw.edge = edge?.hex
        raw.corner = corner
        raw.text = text?.hex
        raw.dim = dim?.hex
        raw.deck_a = deckA?.hex
        raw.deck_b = deckB?.hex
        raw.accent = accent?.hex
        raw.knob = knob?.map(\.hex)
        raw.knob_mark = knobMark?.hex
        raw.cap = cap?.map(\.hex)
        raw.slot = slot?.hex
        raw.button_face = buttonFace?.hex
        raw.screen = screen?.hex
        raw.screen_text = screenText?.hex
        raw.disc = disc?.map(\.hex)
        raw.groove = groove?.hex
        raw.metal = metal?.map(\.hex)
        raw.wave_low = waveLow?.hex
        raw.wave_mid = waveMid?.hex
        raw.wave_high = waveHigh?.hex
        raw.font = font?.rawValue
        raw.glow = glow
        raw.screws = screws
        raw.scheme = scheme?.rawValue
        raw.button_style = buttonStyle?.rawValue
        raw.button_corner = buttonCorner
        raw.knob_style = knobStyle?.rawValue
        raw.fader_style = faderStyle?.rawValue
        raw.platter_style = platterStyle?.rawValue
        raw.control_scale = controlScale
        raw.label_size = labelSize
        if let layout {
            raw.layout = RawLayout(mixer: layout.mixer?.rawValue, waves: layout.waves?.rawValue,
                                   platter: layout.platter?.rawValue, deck_order: layout.deckOrder?.map(\.rawValue),
                                   lower: layout.lower?.rawValue)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(raw)
    }

    // MARK: Checking

    private static func failure(_ error: Error, url: URL) -> Failure {
        guard let error = error as? DecodingError else {
            return Failure(url: url, message: L("The file is not JSON that can be read: %@", error.localizedDescription))
        }
        switch error {
        case .dataCorrupted(let context):
            let field = name(of: context.codingPath)
            guard !field.isEmpty else { return Failure(url: url, message: L("The file is not valid JSON: %@", context.debugDescription)) }
            return Failure(url: url, message: L("The file is not valid JSON at %@: %@", field, context.debugDescription))
        case .typeMismatch(_, let context):
            return Failure(url: url, message: L("Cannot read %@: the value is not of the expected kind.", name(of: context.codingPath)))
        case .valueNotFound(_, let context):
            return Failure(url: url, message: L("Cannot read %@: no value.", name(of: context.codingPath)))
        case .keyNotFound(let key, let context):
            let field = name(of: context.codingPath)
            return Failure(url: url, message: L("Cannot read %@: “%@” is missing.", field.isEmpty ? key.stringValue : field, key.stringValue))
        @unknown default:
            return Failure(url: url, message: L("The file cannot be read."))
        }
    }

    private static func name(of path: [CodingKey]) -> String {
        path.map { key in key.intValue.map { "[\($0)]" } ?? key.stringValue }.joined(separator: ".")
    }

    private static func colour(_ text: String?, _ field: String, _ url: URL) throws -> SkinColor? {
        guard let text else { return nil }
        guard let colour = SkinColor(hex: text) else {
            throw Failure(url: url, message: L("Unreadable colour “%@” in %@.", text, field))
        }
        return colour
    }

    private static func gradient(_ texts: [String]?, _ field: String, _ url: URL) throws -> [SkinColor]? {
        guard let texts else { return nil }
        guard texts.count == 2 else {
            throw Failure(url: url, message: L("A gradient needs two colours in %@.", field))
        }
        return try texts.map { text in
            guard let colour = SkinColor(hex: text) else {
                throw Failure(url: url, message: L("Unreadable colour “%@” in %@.", text, field))
            }
            return colour
        }
    }

    private static func number(_ value: Double?, _ field: String, _ range: ClosedRange<Double>, _ url: URL) throws -> Double? {
        guard let value else { return nil }
        guard value.isFinite, range.contains(value) else {
            throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                               shown(value), field, shown(range.lowerBound), shown(range.upperBound)))
        }
        return value
    }

    private static func shown(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private static func choice<T: RawRepresentable>(_ raw: String?, _ field: String, _ type: T.Type, _ url: URL) throws -> T?
    where T.RawValue == String {
        guard let raw else { return nil }
        guard let value = T(rawValue: raw) else {
            throw Failure(url: url, message: L("Unknown value “%@” in %@.", raw, field))
        }
        return value
    }

    // MARK: The three skins drawn in code

    /// The raw values of the three skins drawn in code, complete, so that duplicating one writes every
    /// field. Neon, Sorbet and Terminal are files in `Skins/` at the root of the repository, installed
    /// into the folder the application reads; their frozen values live in the test.
    public static let builtIns: [SkinFile] = [night, steel, studio]

    public static func builtIn(_ id: String) -> SkinFile? { builtIns.first { $0.id == id } }

    private static let night: SkinFile = {
        var skin = SkinFile(id: "night", name: "Night club")
        skin.backdrop = [SkinColor.rgb(0.05, 0.06, 0.09), SkinColor.rgb(0.02, 0.02, 0.04)]
        skin.plate = [SkinColor.rgb(0.13, 0.14, 0.18), SkinColor.rgb(0.08, 0.09, 0.12)]
        skin.edge = SkinColor.grey(1, 0.09)
        skin.corner = 14
        skin.text = SkinColor.grey(0.94)
        skin.dim = SkinColor.grey(0.55)
        skin.deckA = SkinColor.rgb(0.16, 0.78, 0.95)
        skin.deckB = SkinColor.rgb(0.98, 0.36, 0.62)
        skin.accent = SkinColor.rgb(0.99, 0.76, 0.22)
        skin.knob = [SkinColor.grey(0.30), SkinColor.grey(0.10)]
        skin.knobMark = SkinColor.grey(1)
        skin.cap = [SkinColor.grey(0.85), SkinColor.grey(0.45)]
        skin.slot = SkinColor.grey(0, 0.6)
        skin.buttonFace = SkinColor.grey(0.17)
        skin.screen = SkinColor.rgb(0.03, 0.04, 0.06)
        skin.screenText = SkinColor.grey(0.95)
        skin.disc = [SkinColor.grey(0.09), SkinColor.grey(0.02)]
        skin.groove = SkinColor.grey(1, 0.07)
        skin.metal = [SkinColor.grey(0.55), SkinColor.grey(0.20)]
        skin.waveLow = SkinColor.rgb(0.20, 0.45, 1.0)
        skin.waveMid = SkinColor.rgb(1.0, 0.62, 0.20)
        skin.waveHigh = SkinColor.grey(0.96)
        skin.font = .standard
        skin.glow = 0.7
        skin.screws = false
        skin.scheme = .dark
        skin.withTodayStyles()
        return skin
    }()

    private static let steel: SkinFile = {
        var skin = SkinFile(id: "steel", name: "Brushed steel")
        skin.backdrop = [SkinColor.grey(0.78), SkinColor.grey(0.62)]
        skin.plate = [SkinColor.grey(0.90), SkinColor.grey(0.78)]
        skin.edge = SkinColor.grey(0, 0.18)
        skin.corner = 8
        skin.text = SkinColor.grey(0.12)
        skin.dim = SkinColor.grey(0.40)
        skin.deckA = SkinColor.rgb(0.95, 0.45, 0.10)
        skin.deckB = SkinColor.rgb(0.10, 0.45, 0.85)
        skin.accent = SkinColor.rgb(0.05, 0.50, 0.46)
        skin.knob = [SkinColor.grey(0.22), SkinColor.grey(0.05)]
        skin.knobMark = SkinColor.grey(0.95)
        skin.cap = [SkinColor.grey(0.18), SkinColor.grey(0.02)]
        skin.slot = SkinColor.grey(0, 0.55)
        skin.buttonFace = SkinColor.grey(0.84)
        skin.screen = SkinColor.rgb(0.10, 0.11, 0.10)
        skin.screenText = SkinColor.rgb(1.0, 0.70, 0.25)
        skin.disc = [SkinColor.grey(0.10), SkinColor.grey(0.03)]
        skin.groove = SkinColor.grey(1, 0.08)
        skin.metal = [SkinColor.grey(0.96), SkinColor.grey(0.55)]
        skin.waveLow = SkinColor.rgb(0.85, 0.30, 0.05)
        skin.waveMid = SkinColor.rgb(0.98, 0.60, 0.15)
        skin.waveHigh = SkinColor.rgb(1.0, 0.90, 0.70)
        skin.font = .standard
        skin.glow = 0.25
        skin.screws = true
        skin.scheme = .light
        skin.withTodayStyles()
        return skin
    }()

    private static let studio: SkinFile = {
        var skin = SkinFile(id: "studio", name: "Walnut & brass")
        skin.backdrop = [SkinColor.rgb(0.20, 0.11, 0.06), SkinColor.rgb(0.10, 0.05, 0.03)]
        skin.plate = [SkinColor.rgb(0.36, 0.21, 0.11), SkinColor.rgb(0.24, 0.13, 0.07)]
        skin.edge = SkinColor.rgb(0.80, 0.62, 0.30, 0.45)
        skin.corner = 10
        skin.text = SkinColor.rgb(0.97, 0.91, 0.78)
        skin.dim = SkinColor.rgb(0.78, 0.66, 0.48)
        skin.deckA = SkinColor.rgb(1.0, 0.70, 0.22)
        skin.deckB = SkinColor.rgb(0.93, 0.42, 0.20)
        skin.accent = SkinColor.rgb(0.55, 0.80, 0.45)
        skin.knob = [SkinColor.rgb(0.86, 0.72, 0.40), SkinColor.rgb(0.48, 0.36, 0.14)]
        skin.knobMark = SkinColor.rgb(0.16, 0.09, 0.03)
        skin.cap = [SkinColor.rgb(0.95, 0.88, 0.70), SkinColor.rgb(0.62, 0.52, 0.34)]
        skin.slot = SkinColor.grey(0, 0.5)
        skin.buttonFace = SkinColor.rgb(0.20, 0.11, 0.06)
        skin.screen = SkinColor.rgb(0.10, 0.06, 0.02)
        skin.screenText = SkinColor.rgb(1.0, 0.75, 0.30)
        skin.disc = [SkinColor.grey(0.08), SkinColor.grey(0.02)]
        skin.groove = SkinColor.rgb(1.0, 0.9, 0.7, 0.07)
        skin.metal = [SkinColor.rgb(0.90, 0.78, 0.48), SkinColor.rgb(0.45, 0.34, 0.14)]
        skin.waveLow = SkinColor.rgb(0.85, 0.35, 0.12)
        skin.waveMid = SkinColor.rgb(1.0, 0.72, 0.25)
        skin.waveHigh = SkinColor.rgb(1.0, 0.95, 0.80)
        skin.font = .serif
        skin.glow = 0.45
        skin.screws = true
        skin.scheme = .dark
        skin.withTodayStyles()
        return skin
    }()

    /// The style fields the booth draws with today, made explicit so that a duplicate holds them too.
    private mutating func withTodayStyles() {
        buttonStyle = .raised
        buttonCorner = min(8, (corner ?? 14) / 2 + 3)
        knobStyle = .dial
        faderStyle = .cap
        platterStyle = .record
        controlScale = 1
        labelSize = 1
        layout = Layout(mixer: .centre, waves: .top, platter: .outer,
                        deckOrder: DeckRow.allCases, lower: .shown)
    }

    // MARK: The JSON as it is written

    private struct Raw: Codable {
        var name: String?
        var based_on: String?
        var backdrop: [String]?
        var plate: [String]?
        var edge: String?
        var corner: Double?
        var text: String?
        var dim: String?
        var deck_a: String?
        var deck_b: String?
        var accent: String?
        var knob: [String]?
        var knob_mark: String?
        var cap: [String]?
        var slot: String?
        var button_face: String?
        var screen: String?
        var screen_text: String?
        var disc: [String]?
        var groove: String?
        var metal: [String]?
        var wave_low: String?
        var wave_mid: String?
        var wave_high: String?
        var font: String?
        var glow: Double?
        var screws: Bool?
        var scheme: String?
        var button_style: String?
        var button_corner: Double?
        var knob_style: String?
        var fader_style: String?
        var platter_style: String?
        var control_scale: Double?
        var label_size: Double?
        var layout: RawLayout?
    }

    private struct RawLayout: Codable {
        var mixer: String?
        var waves: String?
        var platter: String?
        var deck_order: [String]?
        var lower: String?
    }
}
