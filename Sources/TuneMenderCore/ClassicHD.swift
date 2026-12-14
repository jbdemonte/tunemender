import Foundation

// MARK: - The HD pictures (task 084, A3)

public enum ClassicHDQuality: String, Sendable { case redrawn, upscaled, mixed, unknown }

/// One HD picture of a sheet, checked up to its PNG header.
public struct ClassicHDCandidate: Equatable, Sendable {
    public let density: Int            // 2, 4 or 8
    public let path: String            // as written in the manifest
    public let logicalWidth: Int       // the size of the BMP it matches
    public let logicalHeight: Int
    public let quality: ClassicHDQuality
    public let info: ClassicPNGInfo
    public let png: Data               // the file's bytes; the same path shares the same Data
    /// The PNG itself is the original artwork in MacAmp skins. The 1× sheet is
    /// a derived preview and must never be composited under its own edges.
    var standalone = false
}

public struct ClassicHDPictures: Equatable, Sendable {
    public let version: Int
    public var candidates: [ClassicSheet: [ClassicHDCandidate]]   // ascending density, never empty arrays
    public var largestDensity: Int {
        candidates.values.flatMap { $0.map(\.density) }.max() ?? 1
    }
}

// MARK: - The manifest reader (A3)

/// The reader of `tunemender-hd.json`: the manifest's bytes in, the kept variants and the report
/// lines out. It never throws: every rule of A3 becomes a line, and a manifest that cannot be
/// used at all gives one line setting the whole thing aside. `ClassicSkin.parse` (A5) reads the
/// PNG files the kept variants name.
enum ClassicHDManifest {
    /// One kept variant of the manifest, before its PNG is read. The resource the report shows is
    /// the variant's path when the path is valid, else the asset key (A3): the reader only keeps
    /// valid paths, so `resource` is the path here; `ClassicSkin.parse` compares folders on the
    /// key, which it keeps beside the variant.
    struct Variant {
        let key: String
        let sheet: ClassicSheet
        let density: Int
        /// The path as written in the manifest: A5 joins it to the root before reading.
        let path: String
        let quality: ClassicHDQuality
        let logicalWidth: Int
        let logicalHeight: Int
    }

    /// What reading the manifest gave.
    struct Read {
        /// The version, when the manifest is one this reader reads (1 or 2); 0 when the whole
        /// manifest is set aside.
        var version = 0
        /// The one line that sets the whole manifest aside, when it does.
        var setAside: ClassicSkinReport.Line?
        /// The kept variants, in document order (A5 sorts them by ascending density per sheet).
        var variants: [Variant] = []
        /// The notes and the set-aside entries' lines, in document order (A5 puts them after the
        /// manifest's own line).
        var notes: [ClassicSkinReport.Line] = []
    }

    /// The most lines a manifest's notes and set-aside entries give; beyond, one line
    /// "remarks not shown: %@".
    static let remarkCap = 48

    /// The remarks of a manifest, in document order: the first `remarkCap` are built, the others
    /// only counted (a hostile manifest of tens of thousands of fields builds no text for them).
    struct Remarks {
        private(set) var lines: [ClassicSkinReport.Line] = []
        private(set) var dropped = 0

        mutating func add(_ make: @autoclosure () -> ClassicSkinReport.Line) {
            if lines.count < ClassicHDManifest.remarkCap {
                lines.append(make())
            } else {
                dropped += 1
            }
        }

        /// The lines kept, then one line counting the others when there are some.
        var finished: [ClassicSkinReport.Line] {
            guard dropped > 0 else { return lines }
            return lines + [ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                   detail: "remarks not shown: \(dropped)",
                                                   shownDetail: L("remarks not shown: %@", "\(dropped)"))]
        }
    }

    /// The manifest's own line (A5 step 5), built from the version the reader found.
    static func ownLine(version: Int) -> ClassicSkinReport.Line {
        ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .provided,
                               detail: "HD pictures, version \(version)",
                               shownDetail: L("HD pictures, version %@", "\(version)"))
    }

    // MARK: The reading

    static func read(_ data: Data) -> Read {
        var read = Read()

        // The whole-manifest rules, in order (A3).
        if data.count > 256 * 1024 {
            read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                   detail: "too large", shownDetail: L("too large"))
            return read
        }
        let value: ClassicJSONValue
        do {
            value = try ClassicJSON.parse(data)
        } catch {
            read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                   detail: "not a valid description",
                                   shownDetail: L("not a valid description"))
            return read
        }
        guard case .object(let rootPairs) = value else {
            read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                   detail: "not a valid description",
                                   shownDetail: L("not a valid description"))
            return read
        }

        // `version`: missing or not an integer, then another integer than 1 or 2.
        guard let versionValue = field(value, "version"), let version = versionValue.integer else {
            read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                   detail: "\u{201C}version\u{201D} is missing or not valid",
                                   shownDetail: L("“%@” is missing or not valid", "version"))
            return read
        }
        guard version == 1 || version == 2 else {
            read.setAside = remark(ClassicSkinPath.manifestName, .ignored,
                                   detail: "a version this player does not read: \(version)",
                                   shownDetail: L("a version this player does not read: %@", "\(version)"))
            return read
        }
        read.version = version

        // Version 1: `resource_scale` missing or not 2, 4 or 8 sets the whole manifest aside.
        var resourceScale = 0
        if version == 1 {
            guard let scaleValue = field(value, "resource_scale"),
                  let scale = scaleValue.integer, scale == 2 || scale == 4 || scale == 8 else {
                read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                       detail: "\u{201C}resource_scale\u{201D} is missing or not valid",
                                       shownDetail: L("“%@” is missing or not valid", "resource_scale"))
                return read
            }
            resourceScale = scale
        }

        // `assets`: missing, null or not an object sets the whole manifest aside (both versions).
        guard let assetsValue = field(value, "assets"), case .object(let assetPairs) = assetsValue else {
            read.setAside = remark(ClassicSkinPath.manifestName, .invalid,
                                   detail: "\u{201C}assets\u{201D} is missing or not valid",
                                   shownDetail: L("“%@” is missing or not valid", "assets"))
            return read
        }

        // Which sheet each asset key names (ASCII case-insensitive), and how many keys name it.
        var namedSheet = [String: ClassicSheet]()
        var nameCounts = [ClassicSheet: Int]()
        for (key, _) in assetPairs {
            let lower = key.lowercasedASCII()
            guard let sheet = ClassicSheet.allCases.first(where: { $0.fileName.lowercasedASCII() == lower })
            else { continue }
            namedSheet[key] = sheet
            nameCounts[sheet, default: 0] += 1
        }

        // One walk of the document: the root's fields in their order, `assets` where it stands
        // (its keys in their order), each entry and each variant field by field. Every remark is
        // made where its field stands; a required field that is missing is named at the end of its
        // object. `version`, `assets` and, in version 1 only, `resource_scale` have just been
        // checked as a whole, so they are not "unknown field" lines whatever their type.
        var remarks = Remarks()
        for (key, item) in rootPairs {
            switch key {
            case "version", "assets":
                break
            case "resource_scale" where version == 1:
                break
            case "metadata" where version == 2:
                metadataNotes(item, into: &remarks)
            case "vectors" where version == 2:
                vectorsNotes(item, into: &remarks)
            default:
                // Unknown at the root: `resource_scale` in a version 2 manifest and `metadata` or
                // `vectors` in a version 1 one are unknown there, whatever their type.
                remarks.add(unknownField(key))
            }
            guard key == "assets" else { continue }
            if assetPairs.isEmpty {
                // `assets: {}` is accepted, with or without `vectors` (one note).
                remarks.add(remark(ClassicSkinPath.manifestName, .ignored,
                                   detail: "no picture in it", shownDetail: L("no picture in it")))
            }
            for (assetKey, assetValue) in assetPairs {
                let sheet = namedSheet[assetKey]
                read.variants.append(contentsOf: entry(key: assetKey, value: assetValue, sheet: sheet,
                                                       namedOnce: sheet.map { nameCounts[$0] == 1 } ?? false,
                                                       version: version, resourceScale: resourceScale,
                                                       into: &remarks))
            }
        }
        read.notes = remarks.finished
        return read
    }

    // MARK: One asset entry

    /// One entry of `assets`, walked field by field in document order: its remarks go to
    /// `remarks`, its whole variants are returned (none when the entry is set aside).
    ///
    /// The lines' resource (A3): the variant's path when it is a valid path, else the asset key. A
    /// version 1 entry is its one variant, so all of its lines name its path when that path is
    /// valid; a version 2 entry's own lines name the key, its variants' lines their path.
    ///
    /// An entry or a variant set aside gets one `unreadable` line, for its first defect in document
    /// order (a known field of the wrong type or value where it stands, else the first required
    /// field missing, at the end of the object); unknown fields get one `ignored` line each, wherever
    /// they are, in an entry set aside too. An entry whose key names no sheet, or a sheet named more
    /// than once, gets its one line and is only walked for its unknown fields.
    private static func entry(key: String, value: ClassicJSONValue, sheet: ClassicSheet?, namedOnce: Bool,
                              version: Int, resourceScale: Int,
                              into remarks: inout Remarks) -> [Variant] {
        var resource = key
        if version == 1, case .string(let written) = field(value, "path") ?? .null, validPath(written) {
            resource = written
        }
        // The key's own rules first: they stand before the entry's content.
        let checked: Bool
        if sheet == nil {
            // A key naming no sheet ("mb.bmp" in the prototype).
            remarks.add(remark(cleaned(resource), .ignored, detail: "not used by this version",
                               shownDetail: L("not used by this version")))
            checked = false
        } else if !namedOnce {
            // Two or more keys naming the same sheet in different cases: all set aside, one
            // unreadable line each, at each key's place in the document.
            remarks.add(remark(cleaned(resource), .invalid, detail: "named more than once",
                               shownDetail: L("named more than once")))
            checked = false
        } else {
            checked = true
        }

        // The entry must be an object: else the version's first required field is named.
        guard case .object(let pairs) = value else {
            if checked { remarks.add(missingField(key, version == 1 ? "path" : "logical_size")) }
            return []
        }

        var setAside = false
        /// The entry's one unreadable line: its first defect only.
        func defect(_ make: @autoclosure () -> ClassicSkinReport.Line) {
            guard !setAside else { return }
            setAside = true
            if checked { remarks.add(make()) }
        }
        var size: (Int, Int)?
        var path: String?
        var sawSize = false, sawPath = false, sawVariants = false
        var whole: [(density: Int, path: String, quality: ClassicHDQuality)] = []
        for (name, item) in pairs {
            switch name {
            case "logical_size":
                // An array of exactly two integers, each 1…4096.
                sawSize = true
                size = logicalSize(item)
                if size == nil { defect(missingField(resource, "logical_size")) }
            case "path" where version == 1:
                // A string the path rules accept.
                sawPath = true
                if case .string(let written) = item {
                    if validPath(written) {
                        path = written
                    } else {
                        // The line names the asset key, never the refused path.
                        defect(remark(cleaned(key), .invalid, detail: "a path this player does not accept",
                                      shownDetail: L("a path this player does not accept")))
                    }
                } else {
                    defect(missingField(key, "path"))
                }
            case "variants" where version == 2:
                // A non-empty object, its variants walked where it stands.
                sawVariants = true
                guard case .object(let variantPairs) = item, !variantPairs.isEmpty else {
                    defect(missingField(key, "variants"))
                    continue
                }
                for (densityKey, variantValue) in variantPairs {
                    if let kept = variant(densityKey: densityKey, value: variantValue, key: key,
                                          checked: checked, into: &remarks) {
                        whole.append(kept)
                    }
                }
            default:
                remarks.add(unknownField(name, resource: resource))
            }
        }
        // The required fields missing, at the end of the entry, in the version's order.
        if version == 1 {
            if !sawPath { defect(missingField(key, "path")) }
            if !sawSize { defect(missingField(resource, "logical_size")) }
        } else {
            if !sawSize { defect(missingField(key, "logical_size")) }
            if !sawVariants { defect(missingField(key, "variants")) }
        }

        guard checked, !setAside, let sheet, let size else { return [] }
        if version == 1 {
            guard let path else { return [] }
            return [Variant(key: key, sheet: sheet, density: resourceScale, path: path,
                            quality: .unknown, logicalWidth: size.0, logicalHeight: size.1)]
        }
        return whole.map {
            Variant(key: key, sheet: sheet, density: $0.density, path: $0.path, quality: $0.quality,
                    logicalWidth: size.0, logicalHeight: size.1)
        }
    }

    /// One variant of a version 2 entry, walked field by field: its remarks go to `remarks`; it is
    /// returned when it is whole (a density "2", "4" or "8", an object with a valid `path` and, if
    /// any, one of the four `quality` words). Its lines name its path when that path is valid,
    /// else the asset key; `checked` false (an entry whose key is set aside) leaves only the
    /// unknown fields' lines.
    private static func variant(densityKey: String, value: ClassicJSONValue, key: String, checked: Bool,
                                into remarks: inout Remarks)
        -> (density: Int, path: String, quality: ClassicHDQuality)? {
        var resource = key
        if case .string(let written) = field(value, "path") ?? .null, validPath(written) {
            resource = written
        }
        var setAside = false
        /// The variant's one unreadable line: its first defect only.
        func defect(_ make: @autoclosure () -> ClassicSkinReport.Line) {
            guard !setAside else { return }
            setAside = true
            if checked { remarks.add(make()) }
        }
        // The density key stands before the variant's content.
        let density: Int? = densityKey == "2" || densityKey == "4" || densityKey == "8" ? Int(densityKey) : nil
        if density == nil {
            // A key of the manifest: cleaned before it is shown (A3), and only when it is shown.
            func unused() -> ClassicSkinReport.Line {
                let shown = cleaned(densityKey)
                return remark(cleaned(resource), .invalid,
                              detail: "a density this player does not use: \(shown)",
                              shownDetail: L("a density this player does not use: %@", shown))
            }
            defect(unused())
        }
        guard case .object(let pairs) = value else {
            defect(missingField(key, "path"))
            return nil
        }
        var path: String?
        var sawPath = false
        var quality = ClassicHDQuality.unknown
        for (name, item) in pairs {
            switch name {
            case "path":
                sawPath = true
                if case .string(let written) = item {
                    if validPath(written) {
                        path = written
                    } else {
                        // The line names the asset key, never the refused path.
                        defect(remark(cleaned(key), .invalid, detail: "a path this player does not accept",
                                      shownDetail: L("a path this player does not accept")))
                    }
                } else {
                    defect(missingField(key, "path"))
                }
            case "quality":
                // One of the four words; another word, a wrong type or null sets the variant aside
                // (only leaving the field out means "no quality").
                if case .string(let word) = item, let parsed = ClassicHDQuality(rawValue: word) {
                    quality = parsed
                } else {
                    defect(missingField(resource, "quality"))
                }
            default:
                remarks.add(unknownField(name, resource: resource))
            }
        }
        if !sawPath { defect(missingField(key, "path")) }
        guard !setAside, let density, let path else { return nil }
        return (density, path, quality)
    }

    // MARK: metadata and vectors (version 2, checked for the report's remarks only)

    private static func metadataNotes(_ value: ClassicJSONValue, into remarks: inout Remarks) {
        guard case .object(let pairs) = value else {
            remarks.add(remark(ClassicSkinPath.manifestName, .ignored,
                               detail: "\u{201C}metadata\u{201D} is missing or not valid",
                               shownDetail: L("“%@” is missing or not valid", "metadata")))
            return
        }
        let limits = ["name": 128, "author": 128, "license": 128, "description": 512]
        for (key, item) in pairs {
            guard let limit = limits[key] else {
                remarks.add(unknownField(key))
                continue
            }
            guard case .string(let text) = item, text.count <= limit else {
                func tooLong() -> ClassicSkinReport.Line {
                    let shown = cleaned(key)
                    return remark(ClassicSkinPath.manifestName, .ignored,
                                  detail: "\u{201C}\(shown)\u{201D} is too long or not text",
                                  shownDetail: L("“%@” is too long or not text", shown))
                }
                remarks.add(tooLong())
                continue
            }
        }
    }

    private static func vectorsNotes(_ value: ClassicJSONValue, into remarks: inout Remarks) {
        guard case .object(let pairs) = value else {
            remarks.add(remark(ClassicSkinPath.manifestName, .ignored,
                               detail: "\u{201C}vectors\u{201D} is missing or not valid",
                               shownDetail: L("“%@” is missing or not valid", "vectors")))
            return
        }
        guard !pairs.isEmpty else { return }
        remarks.add(remark(ClassicSkinPath.manifestName, .ignored,
                           detail: "vector pictures are not used by this version",
                           shownDetail: L("vector pictures are not used by this version")))
    }

    // MARK: The shared pieces

    /// An array of exactly two integers, each 1…4096.
    private static func logicalSize(_ value: ClassicJSONValue) -> (Int, Int)? {
        guard case .array(let items) = value, items.count == 2 else { return nil }
        guard let width = items[0].integer, let height = items[1].integer,
              (1 ... 4096).contains(width), (1 ... 4096).contains(height) else { return nil }
        return (width, height)
    }

    /// The value of one field of an object, nil when the value is not an object or has no such key.
    private static func field(_ value: ClassicJSONValue, _ name: String) -> ClassicJSONValue? {
        guard case .object(let pairs) = value else { return nil }
        for (key, item) in pairs where key == name { return item }
        return nil
    }

    /// A path the manifest accepts: printable ASCII only (0x20–0x7E), 1–255 characters, no
    /// backslash, no colon, components separated by "/", none empty, "." or "..", the first
    /// component "hd" (ASCII case-insensitive), at most 4 components, the last ends with ".png"
    /// (ASCII case-insensitive).
    private static func validPath(_ path: String) -> Bool {
        guard (1 ... 255).contains(path.count) else { return false }
        for scalar in path.unicodeScalars {
            guard scalar.value >= 0x20, scalar.value <= 0x7E else { return false }
        }
        guard !path.contains("\\"), !path.contains(":") else { return false }
        let components = path.components(separatedBy: "/")
        guard components.count <= 4 else { return false }
        guard components[0].lowercasedASCII() == "hd" else { return false }
        for component in components {
            guard !component.isEmpty, component != ".", component != ".." else { return false }
        }
        guard components[components.count - 1].lowercasedASCII().hasSuffix(".png") else { return false }
        return true
    }

    /// A text taken from the manifest and shown: its control characters (C0, DEL and C1), the line
    /// and paragraph separators and the bidirectional controls replaced by "?" (a remark stays one
    /// line, written in its own direction), and cut to 64 characters with "\u{2026}". Internal:
    /// `ClassicSkin.parse` shows the variants' paths so.
    static func cleaned(_ text: String) -> String {
        var out = String()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || (value >= 0x7F && value <= 0x9F) || value == 0x2028 || value == 0x2029
                || value == 0x061C || value == 0x200E || value == 0x200F
                || (value >= 0x202A && value <= 0x202E) || (value >= 0x2066 && value <= 0x2069) {
                out.append("?")
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        guard out.count > 64 else { return out }
        return String(out.prefix(63)) + "\u{2026}"
    }

    /// One "unknown field" line: at the root (and in `metadata`) the resource is the manifest, in
    /// an entry or a variant the entry's or variant's resource (A3).
    private static func unknownField(_ key: String,
                                     resource: String = ClassicSkinPath.manifestName) -> ClassicSkinReport.Line {
        let shown = cleaned(key)
        return remark(cleaned(resource), .ignored,
                      detail: "unknown field \u{201C}\(shown)\u{201D}",
                      shownDetail: L("unknown field “%@”", shown))
    }

    /// One “%@” is missing or not valid line, naming `named` (a field of the entry or variant,
    /// shown cleaned).
    private static func missingField(_ key: String, _ named: String) -> ClassicSkinReport.Line {
        let shownKey = cleaned(key)
        let shownNamed = cleaned(named)
        return remark(shownKey, .invalid,
                      detail: "\u{201C}\(shownNamed)\u{201D} is missing or not valid",
                      shownDetail: L("“%@” is missing or not valid", shownNamed))
    }

    /// One line of the manifest's report: the English `detail` and the same text through `L`.
    /// Every key is written as a literal inside the `L(...)` call, so the translation tool finds
    /// it.
    private static func remark(_ resource: String, _ status: ClassicResourceStatus,
                               detail: String, shownDetail: String) -> ClassicSkinReport.Line {
        ClassicSkinReport.Line(resource: resource, status: status, detail: detail, shownDetail: shownDetail)
    }
}
