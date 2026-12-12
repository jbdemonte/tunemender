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
    /// "and %@ more remarks".
    static let remarkCap = 48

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

        // The notes and the kept variants, in one walk of the document: the root's fields in
        // their order, `assets` where it stands (its keys in their order). `version`, `assets`
        // and, in version 1 only, `resource_scale` have just been checked as a whole, so they
        // are not "unknown field" lines whatever their type; everything else is.
        var notes: [ClassicSkinReport.Line] = []
        for (key, item) in rootPairs {
            switch key {
            case "version", "assets":
                break
            case "resource_scale" where version == 1:
                // Only version 1 knows `resource_scale`; in version 2 it is an unknown field
                // whatever its type.
                break
            case "metadata" where version == 2:
                notes.append(contentsOf: metadataNotes(item))
            case "vectors" where version == 2:
                notes.append(contentsOf: vectorsNotes(item))
            default:
                // Unknown at the root: `resource_scale` in a version 2 manifest and `metadata` or
                // `vectors` in a version 1 one are unknown there, whatever their type.
                notes.append(unknownField(key))
            }
            if key == "assets" {
                if assetPairs.isEmpty {
                    // `assets: {}` is accepted, with or without `vectors` (one note).
                    notes.append(remark(ClassicSkinPath.manifestName, .ignored,
                                        detail: "no picture in it",
                                        shownDetail: L("no picture in it")))
                }
                for (assetKey, assetValue) in assetPairs {
                    guard let sheet = namedSheet[assetKey] else {
                        // A key naming no sheet ("mb.bmp" in the prototype).
                        notes.append(remark(cleaned(assetKey), .ignored,
                                            detail: "not used by this version",
                                            shownDetail: L("not used by this version")))
                        continue
                    }
                    guard nameCounts[sheet] == 1 else {
                        // Two or more keys naming the same sheet in different cases: all set
                        // aside, one unreadable line each, at each key's place in the document.
                        notes.append(remark(cleaned(assetKey), .invalid,
                                            detail: "named more than once",
                                            shownDetail: L("named more than once")))
                        continue
                    }
                    notes.append(contentsOf: entryNotes(key: assetKey, assetValue: assetValue,
                                                        version: version))
                    read.variants.append(contentsOf: keptVariants(key: assetKey, sheet: sheet,
                                                                  assetValue: assetValue,
                                                                  version: version,
                                                                  resourceScale: resourceScale))
                }
            }
        }
        read.notes = capped(notes)
        return read
    }

    // MARK: One asset entry

    /// The kept variants of one asset, in the file's order. The lines a bad entry or variant gives
    /// are added by the caller through `entryNotes`; here a variant is kept only when it is whole:
    /// an object with a valid `path` and, version 2, a `quality` that is one of the four words or
    /// absent.
    private static func keptVariants(key: String, sheet: ClassicSheet, assetValue: ClassicJSONValue,
                                     version: Int, resourceScale: Int) -> [Variant] {
        guard case .object(_) = assetValue, let size = logicalSizeOf(assetValue) else { return [] }
        if version == 1 {
            guard case .some(.string(let path)) = field(assetValue, "path"), validPath(path) else { return [] }
            return [Variant(key: key, sheet: sheet, density: resourceScale, path: path,
                            quality: .unknown, logicalWidth: size.0, logicalHeight: size.1)]
        }
        guard let variantsValue = field(assetValue, "variants"),
              case .object(let variantPairs) = variantsValue else { return [] }
        var kept = [Variant]()
        for (densityKey, variantValue) in variantPairs {
            guard densityKey == "2" || densityKey == "4" || densityKey == "8",
                  let density = Int(densityKey),
                  case .object(_) = variantValue,
                  case .some(.string(let path)) = field(variantValue, "path"),
                  validPath(path) else { continue }
            var quality = ClassicHDQuality.unknown
            if let qualityValue = field(variantValue, "quality") {
                guard case .string(let word) = qualityValue,
                      let parsed = ClassicHDQuality(rawValue: word) else { continue }
                quality = parsed
            }
            kept.append(Variant(key: key, sheet: sheet, density: density, path: path,
                                quality: quality, logicalWidth: size.0, logicalHeight: size.1))
        }
        return kept
    }

    /// The lines one asset gives when it is not kept whole, or is kept with some of its variants
    /// dropped, in document order (empty when every variant of the asset is kept).
    private static func entryNotes(key: String, assetValue: ClassicJSONValue,
                                   version: Int) -> [ClassicSkinReport.Line] {
        // The entry must be an object: the first required field of the version is named.
        guard case .object(_) = assetValue else {
            let named = version == 1 ? "path" : "logical_size"
            return [remark(cleaned(key), .invalid,
                           detail: "\u{201C}\(named)\u{201D} is missing or not valid",
                           shownDetail: L("“%@” is missing or not valid", cleaned(named)))]
        }
        var lines = [ClassicSkinReport.Line]()
        // The lines' resource (A3): the variant's path when it is a valid path, else the asset
        // key. A version 1 entry is its one variant; a version 2 entry's own lines (its unknown
        // fields, `logical_size`, `variants`) name the key, its variants' lines their path.
        var entryResource = key
        if version == 1, case .string(let written) = field(assetValue, "path") ?? .null, validPath(written) {
            entryResource = written
        }
        let known = version == 1 ? Set(["path", "logical_size"]) : Set(["logical_size", "variants"])
        for pair in objectPairs(of: assetValue) where !known.contains(pair.key) {
            lines.append(unknownField(pair.key, resource: entryResource))
        }
        // `logical_size`: an array of exactly two integers, each 1…4096.
        guard let sizeValue = field(assetValue, "logical_size") else {
            lines.append(missingField(entryResource, "logical_size"))
            return lines
        }
        guard logicalSize(sizeValue) != nil else {
            lines.append(missingField(entryResource, "logical_size"))
            return lines
        }
        if version == 1 {
            // `path`: a string the path rules accept.
            guard let pathValue = field(assetValue, "path") else {
                lines.append(missingField(key, "path"))
                return lines
            }
            guard case .string(let path) = pathValue else {
                lines.append(missingField(key, "path"))
                return lines
            }
            guard validPath(path) else {
                lines.append(remark(cleaned(key), .invalid,
                                    detail: "a path this player does not accept",
                                    shownDetail: L("a path this player does not accept")))
                return lines
            }
            return lines
        }
        // Version 2: `variants`, a non-empty object.
        guard let variantsValue = field(assetValue, "variants"),
              case .object(let variantPairs) = variantsValue, !variantPairs.isEmpty else {
            lines.append(missingField(key, "variants"))
            return lines
        }
        for (densityKey, variantValue) in variantPairs {
            // The line's resource: the variant's path when it is a valid path, else the asset key
            // (A3), cleaned before it is shown either way.
            let resource: String
            if case .string(let written) = field(variantValue, "path") ?? .null, validPath(written) {
                resource = written
            } else {
                resource = key
            }
            // Unknown fields of the variant: one ignored line each.
            for pair in objectPairs(of: variantValue) where pair.key != "path" && pair.key != "quality" {
                lines.append(unknownField(pair.key, resource: resource))
            }
            guard densityKey == "2" || densityKey == "4" || densityKey == "8" else {
                // A key of the manifest: cleaned before it is shown (A3).
                let shown = cleaned(densityKey)
                lines.append(remark(cleaned(resource), .invalid,
                                    detail: "a density this player does not use: \(shown)",
                                    shownDetail: L("a density this player does not use: %@", shown)))
                continue
            }
            guard case .object(_) = variantValue else {
                lines.append(missingField(resource, "path"))
                continue
            }
            guard let pathValue = field(variantValue, "path") else {
                lines.append(missingField(resource, "path"))
                continue
            }
            guard case .string(let path) = pathValue else {
                lines.append(missingField(resource, "path"))
                continue
            }
            guard validPath(path) else {
                lines.append(remark(cleaned(resource), .invalid,
                                    detail: "a path this player does not accept",
                                    shownDetail: L("a path this player does not accept")))
                continue
            }
            // The optional `quality`: one of the four words.
            if let qualityValue = field(variantValue, "quality") {
                guard case .string(let word) = qualityValue,
                      ClassicHDQuality(rawValue: word) != nil else {
                    lines.append(missingField(resource, "quality"))
                    continue
                }
            }
        }
        return lines
    }

    // MARK: metadata and vectors (version 2, kept for the report only)

    private static func metadataNotes(_ value: ClassicJSONValue) -> [ClassicSkinReport.Line] {
        guard case .object(let pairs) = value else {
            return [remark(ClassicSkinPath.manifestName, .ignored,
                           detail: "\u{201C}metadata\u{201D} is missing or not valid",
                           shownDetail: L("“%@” is missing or not valid", "metadata"))]
        }
        var lines = [ClassicSkinReport.Line]()
        let limits = ["name": 128, "author": 128, "license": 128, "description": 512]
        for (key, item) in pairs {
            guard let limit = limits[key] else {
                lines.append(unknownField(key))
                continue
            }
            guard case .string(let text) = item, text.count <= limit else {
                let shown = cleaned(key)
                lines.append(remark(ClassicSkinPath.manifestName, .ignored,
                                    detail: "\u{201C}\(shown)\u{201D} is too long or not text",
                                    shownDetail: L("“%@” is too long or not text", shown)))
                continue
            }
        }
        return lines
    }

    private static func vectorsNotes(_ value: ClassicJSONValue) -> [ClassicSkinReport.Line] {
        guard case .object(let pairs) = value else {
            return [remark(ClassicSkinPath.manifestName, .ignored,
                           detail: "\u{201C}vectors\u{201D} is missing or not valid",
                           shownDetail: L("“%@” is missing or not valid", "vectors"))]
        }
        guard !pairs.isEmpty else { return [] }
        return [remark(ClassicSkinPath.manifestName, .ignored,
                       detail: "vector pictures are not used by this version",
                       shownDetail: L("vector pictures are not used by this version"))]
    }

    // MARK: The shared pieces

    /// The logical size of an entry's `logical_size`, or nil.
    private static func logicalSizeOf(_ assetValue: ClassicJSONValue) -> (Int, Int)? {
        guard let sizeValue = field(assetValue, "logical_size") else { return nil }
        return logicalSize(sizeValue)
    }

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

    /// The pairs of an object, empty when the value is not one.
    private static func objectPairs(of value: ClassicJSONValue) -> [(key: String, value: ClassicJSONValue)] {
        guard case .object(let pairs) = value else { return [] }
        return pairs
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

    /// A text taken from the manifest and shown: its control characters replaced by "?" and cut to
    /// 64 characters with "\u{2026}". Internal: `ClassicSkin.parse` shows the variants' paths so.
    static func cleaned(_ text: String) -> String {
        var out = String()
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || (scalar.value >= 0x7F && scalar.value <= 0x9F) {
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

    /// The cap: at most 48 lines come from a manifest's notes and set-aside entries; beyond, one
    /// line "and %@ more remarks".
    private static func capped(_ notes: [ClassicSkinReport.Line]) -> [ClassicSkinReport.Line] {
        guard notes.count > remarkCap else { return notes }
        let dropped = notes.count - remarkCap
        var kept = Array(notes.prefix(remarkCap))
        kept.append(remark(ClassicSkinPath.manifestName, .ignored,
                           detail: "and \(dropped) more remarks",
                           shownDetail: L("and %@ more remarks", "\(dropped)")))
        return kept
    }
}