import Foundation

// MARK: - Sources

/// Where the files of a skin come from. Names are normalised (ClassicArchive.normalised).
public protocol ClassicSkinSource {
    var names: [String] { get }
    func data(for name: String) throws -> Data?
    /// The folder, inside the skin, of the file kept under a normalised name: "" at the top, else
    /// the folders as written, "/"-separated ("Blue Slate"); nil when there is no such file.
    func folder(of name: String) -> String?
    /// The bytes of the file at a path inside the skin ("Blue Slate/hd/4x/main.png"), "\" read as
    /// "/", compared without ASCII case; nil when none. Two files with that path → throws
    /// ClassicSkinSourceError.ambiguous(path).
    func data(atPath path: String) throws -> Data?
    /// The paths, as written, of every file of the skin whose last component is TUNEMENDER-HD.JSON
    /// (ASCII case-insensitive), wherever it is.
    var hdManifestPaths: [String] { get }
}

extension ClassicSkinSource {
    /// The sources without folders (a flat in-memory table) answer nil, nil and []: nothing changes
    /// for them. `ClassicArchive`, `ClassicFolder` and `ClassicMemorySource` answer for themselves.
    public func folder(of name: String) -> String? { nil }
    public func data(atPath path: String) throws -> Data? { nil }
    public var hdManifestPaths: [String] { [] }
}

/// Why a lookup by path found more than one file.
public enum ClassicSkinSourceError: Error, Equatable {
    /// Two files have that path: the path as given.
    case ambiguous(String)
}

/// Path rules shared by the sources: a path is read with "\" as "/" and compared without ASCII
/// case; the manifest's name is TUNEMENDER-HD.JSON in any case.
enum ClassicSkinPath {
    /// The name file: the manifest of the HD pictures.
    static let manifestName = "TUNEMENDER-HD.JSON"

    /// A path with every "\" turned into a "/", for the comparisons the rules ask for.
    static func slashified(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/")
    }

    /// The folder of a path, as written, "/"-separated: "" at the top.
    static func folder(of path: String) -> String {
        let slashes = slashified(path)
        guard let last = slashes.lastIndex(of: "/") else { return "" }
        return String(slashes[slashes.startIndex..<last])
    }

    /// The last component of a path.
    static func lastComponent(of path: String) -> String {
        let slashes = slashified(path)
        guard let last = slashes.lastIndex(of: "/") else { return slashes }
        return String(slashes[slashes.index(after: last)...])
    }

    /// Whether a path names the manifest, whatever its case and its folder.
    static func isManifest(_ path: String) -> Bool {
        lastComponent(of: path).uppercasedASCII() == manifestName
    }

    /// Whether a path is an HD file of `root`: its path relative to the root starts with "hd/".
    /// A file of the root's base is not one.
    static func isHDPath(_ path: String, root: String) -> Bool {
        let slashes = slashified(path)
        if root.isEmpty {
            return slashes.lowercasedASCII().hasPrefix("hd/")
        }
        let prefix = slashified(root) + "/"
        guard slashes.lowercasedASCII().hasPrefix(prefix.lowercasedASCII()) else { return false }
        let relative = String(slashes.dropFirst(prefix.count))
        return relative.lowercasedASCII().hasPrefix("hd/")
    }
}

extension String {
    /// Upper-cases ASCII letters only; non-ASCII characters are left as they are (the same rule
    /// `ClassicArchive.normalised` applies to names). Internal, not private: the archive and the
    /// folder compare paths with the same rule, in their own files.
    func uppercasedASCII() -> String {
        let upper = utf8.map { byte -> UInt8 in
            byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") ? byte - 32 : byte
        }
        return String(decoding: upper, as: UTF8.self)
    }

    /// Lower-cases ASCII letters only; non-ASCII characters are left as they are.
    func lowercasedASCII() -> String {
        let lower = utf8.map { byte -> UInt8 in
            byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte + 32 : byte
        }
        return String(decoding: lower, as: UTF8.self)
    }
}

extension ClassicArchive: ClassicSkinSource {
    /// The kept files of the archive, in its order; their names are already normalised.
    public var names: [String] { entries.map(\.name) }
}

/// Files already in memory: a folder read by the app, or a test. The keys are paths inside the
/// skin ("/"-separated, as `ClassicArchive` reads them); the flat table is built from them exactly
/// as the archive builds it.
public struct ClassicMemorySource: ClassicSkinSource {
    /// One file: the path it was given under, the name its last component normalises to, and its
    /// bytes.
    private struct File {
        let path: String
        let name: String
        let data: Data
    }

    /// The files of the flat table, in path order.
    private let files: [File]
    /// Every file, HD files and the copies a later duplicate replaces included, by the lower-cased
    /// ASCII path it was given under: the path table `data(atPath:)` reads, as the archive's does.
    private let pathFiles: [File]
    /// How many files each lower-cased ASCII path of the table has: more than one is ambiguous.
    private let pathCounts: [String: Int]
    /// The manifest paths, as written, in the order the keys sorted in.
    private let manifestPaths: [String]
    /// The lookup for `data(for:)`: the kept file by normalised name.
    private let byName: [String: File]

    /// The keys are paths ("/"-separated; "\" is read as "/"). When two keys normalise to the same
    /// name, the later of the two (in path order) wins, as the archive does, so the result never
    /// depends on the iteration order of the dictionary. HD files are left out of the flat table
    /// when a manifest exists: the root is the manifest's folder (one manifest), or every
    /// manifest's folder (more than one), exactly as the archive and the folder answer.
    public init(files: [String: Data]) {
        var prepared = [File]()
        for key in files.keys.sorted() {
            if let value = files[key] {
                prepared.append(File(path: ClassicSkinPath.slashified(key),
                                     name: ClassicArchive.normalised(key), data: value))
            }
        }
        self.manifestPaths = prepared.filter { ClassicSkinPath.isManifest($0.path) }.map(\.path)

        let roots: [String]
        if manifestPaths.count == 1 {
            roots = [ClassicSkinPath.folder(of: manifestPaths[0])]
        } else if manifestPaths.count > 1 {
            roots = manifestPaths.map { ClassicSkinPath.folder(of: $0) }
        } else {
            roots = []
        }

        // HD files never replace a Classic file: they are left out before the duplicates settle.
        let flat = prepared.filter { file in
            !roots.contains { ClassicSkinPath.isHDPath(file.path, root: $0) }
        }

        // The same rules as the archive: the later entry of a duplicate replaces the earlier one.
        var lastOf = [String: Int]()
        for (index, file) in flat.enumerated() { lastOf[file.name] = index }
        var kept = [File]()
        for (index, file) in flat.enumerated() where lastOf[file.name] == index {
            kept.append(file)
        }

        var lookup = [String: File]()
        for file in kept { lookup[ClassicArchive.normalised(file.path)] = file }
        self.files = kept
        byName = lookup
        // The path table: every file, HD files and replaced copies included, as the archive's is.
        // Two keys can name the same path (in two cases, or with "\" and "/"): `data(atPath:)`
        // throws `ClassicSkinSourceError.ambiguous` when one does, as the archive does when two of
        // its entries share a path.
        var counts = [String: Int]()
        for file in prepared {
            let key = ClassicSkinPath.slashified(file.path).lowercasedASCII()
            counts[key, default: 0] += 1
        }
        pathFiles = prepared
        pathCounts = counts
    }

    /// The kept names in name order, as before paths were kept.
    public var names: [String] { files.map(\.name).sorted() }

    public func data(for name: String) throws -> Data? {
        byName[ClassicArchive.normalised(name)]?.data
    }

    /// The folder of the file kept under that name, as written, "/"-separated; "" at the top; nil
    /// when no file is kept under it.
    public func folder(of name: String) -> String? {
        guard let file = byName[ClassicArchive.normalised(name)] else { return nil }
        return ClassicSkinPath.folder(of: file.path)
    }

    /// The bytes of the file at that path, "\" read as "/" and compared without ASCII case; nil
    /// when no file of the skin has it. HD files are reachable here only: the flat table leaves
    /// them out when a manifest exists. Two keys naming the same path (in two cases, or with "\"
    /// and "/") throw `ClassicSkinSourceError.ambiguous`, as the archive does for two entries with
    /// one path.
    public func data(atPath path: String) throws -> Data? {
        let key = ClassicSkinPath.slashified(path).lowercasedASCII()
        guard pathCounts[key, default: 0] > 0 else { return nil }
        guard pathCounts[key] == 1 else { throw ClassicSkinSourceError.ambiguous(path) }
        return pathFiles.first {
            ClassicSkinPath.slashified($0.path).lowercasedASCII() == key
        }?.data
    }

    public var hdManifestPaths: [String] { manifestPaths }
}

// MARK: - The model

/// One colour of a skin: three 8-bit channels.
public struct ClassicColor: Equatable, Sendable {
    public let red, green, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// The playlist colours and the font name of PLEDIT.TXT. A font is a name only; no font is ever
/// loaded from a skin.
public struct ClassicPlaylistStyle: Equatable, Sendable {
    public var normal = ClassicColor(red: 0, green: 255, blue: 0)
    public var current = ClassicColor(red: 255, green: 255, blue: 255)
    public var normalBackground = ClassicColor(red: 0, green: 0, blue: 0)
    public var selectedBackground = ClassicColor(red: 0, green: 0, blue: 198)
    public var font: String? = nil
}

/// The visual region modes of REGION.TXT, named as their sections are.
public enum ClassicRegionMode: String, CaseIterable, Sendable {
    case normal = "NORMAL", windowShade = "WINDOWSHADE", equalizer = "EQUALIZER", equalizerShade = "EQUALIZERWS"
}

/// One point of a region polygon.
public struct ClassicPoint: Equatable, Sendable {
    public let x, y: Int

    public init(x: Int, y: Int) {
        self.x = x
        self.y = y
    }
}

/// What became of one file of a skin.
public enum ClassicResourceStatus: String, Sendable {
    case provided, alias, missing, invalid, ignored

    /// The word the report shows, in the reader's language (the raw value stays in the JSON).
    public var shownName: String {
        switch self {
        case .provided: return L("provided")
        case .alias: return L("replaced")
        case .missing: return L("missing")
        case .invalid: return L("unreadable")
        case .ignored: return L("ignored")
        }
    }
}

/// What `ClassicSkin.parse` found: one line per file it looked at, and an overall status.
public struct ClassicSkinReport: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let resource: String          // "MAIN.BMP", "PLEDIT.TXT", "README.TXT"…
        public let status: ClassicResourceStatus
        public let detail: String            // empty, or a short English reason for diagnostics
        /// The same reason in the reader's language, for the report sheet and the copied text;
        /// the JSON report keeps `detail`.
        public let shownDetail: String

        public init(resource: String, status: ClassicResourceStatus, detail: String, shownDetail: String? = nil) {
            self.resource = resource
            self.status = status
            self.detail = detail
            self.shownDetail = shownDetail ?? detail
        }

        /// Two lines are the same when they say the same thing: the words they are shown in follow
        /// the language.
        public static func == (lhs: Line, rhs: Line) -> Bool {
            lhs.resource == rhs.resource && lhs.status == rhs.status && lhs.detail == rhs.detail
        }
    }

    public enum Status: String, Sendable { case compatible, compatibleWithFallback, partial }
    public var lines: [Line]
    public var status: Status

    public init(lines: [Line], status: Status) {
        self.lines = lines
        self.status = status
    }
}

/// Why a whole skin was refused.
public enum ClassicSkinError: Error, Equatable {
    /// A Modern skin (skin.xml present): refused, never half-read.
    case modern
    /// Not one known sheet could be decoded.
    case notASkin
    /// Decoded sheets over limits.decodedBytes.
    case tooLarge
}

/// The bounds a skin must stay within.
public struct ClassicSkinLimits: Sendable {
    public var textBytes = 256 * 1024
    /// Sum of 4 × width × height of the sheets kept.
    public var decodedBytes = 64 * 1024 * 1024
    /// Polygons in one REGION.TXT section: tools of the time cut shapes into hundreds of
    /// rectangles (up to 322 seen in public skins).
    public var polygons = 1024
    /// Points in the whole REGION.TXT.
    public var points = 16384
    public var bitmap = ClassicBitmapLimits.standard

    public static let standard = ClassicSkinLimits()

    public init() {}
}

// MARK: - The skin

/// A Classic skin: the sheets that decoded, the playlist style, the visualizer colours, the
/// regions and a report of what was found. Immutable, and safe to use: one bad file never loses
/// the others.
public struct ClassicSkin: Sendable {
    public let sheets: [ClassicSheet: ClassicBitmap]
    public let playlist: ClassicPlaylistStyle
    /// 24 colours, always: lines missing or unreadable keep the default of that line.
    public let visualizer: [ClassicColor]
    public let regions: [ClassicRegionMode: [[ClassicPoint]]]
    public let report: ClassicSkinReport

    /// The 24 visualizer colours a skin without VISCOLOR.TXT gets.
    public static let defaultVisualizer: [ClassicColor] = [
        ClassicColor(red: 0, green: 0, blue: 0),
        ClassicColor(red: 24, green: 33, blue: 41),
        ClassicColor(red: 239, green: 49, blue: 16),
        ClassicColor(red: 206, green: 41, blue: 16),
        ClassicColor(red: 214, green: 90, blue: 0),
        ClassicColor(red: 214, green: 102, blue: 0),
        ClassicColor(red: 214, green: 115, blue: 0),
        ClassicColor(red: 198, green: 123, blue: 8),
        ClassicColor(red: 222, green: 165, blue: 24),
        ClassicColor(red: 214, green: 181, blue: 33),
        ClassicColor(red: 189, green: 222, blue: 41),
        ClassicColor(red: 148, green: 222, blue: 33),
        ClassicColor(red: 41, green: 206, blue: 16),
        ClassicColor(red: 50, green: 190, blue: 16),
        ClassicColor(red: 57, green: 181, blue: 16),
        ClassicColor(red: 49, green: 156, blue: 8),
        ClassicColor(red: 41, green: 148, blue: 0),
        ClassicColor(red: 24, green: 132, blue: 8),
        ClassicColor(red: 255, green: 255, blue: 255),
        ClassicColor(red: 214, green: 214, blue: 222),
        ClassicColor(red: 181, green: 189, blue: 189),
        ClassicColor(red: 160, green: 170, blue: 175),
        ClassicColor(red: 148, green: 156, blue: 165),
        ClassicColor(red: 150, green: 150, blue: 150),
    ]

    /// The file that marks a Modern skin: its presence refuses the whole skin.
    private static let modernMarker = "SKIN.XML"

    /// The five bitmap files this version does not use.
    private static let unusedBitmaps: Set<String> = ["GEN.BMP", "GENEX.BMP", "MB.BMP", "AVS.BMP", "VIDEO.BMP"]
    private static let notUsedDetail = "not used by this version"

    /// Reads a skin. One bad file never loses the others; the report tells what happened to each.
    public static func parse(_ source: ClassicSkinSource, limits: ClassicSkinLimits = .standard) throws -> ClassicSkin {
        // 1. A Modern skin: refused before anything is read.
        for name in source.names where name == modernMarker {
            throw ClassicSkinError.modern
        }

        var lines: [ClassicSkinReport.Line] = []

        // 2. The sheets, in the order of ClassicSheet.allCases.
        var sheets = [ClassicSheet: ClassicBitmap]()
        var keptSheets = Set<ClassicSheet>()
        var decodedBytes = 0
        for sheet in ClassicSheet.allCases {
            let name = sheet.fileName
            let data: Data?
            do {
                data = try source.data(for: name)
            } catch {
                lines.append(ClassicSkinReport.Line(resource: name, status: .invalid, detail: "\(error)",
                                                    shownDetail: Self.shownReason(error)))
                continue
            }
            guard let data else {
                lines.append(ClassicSkinReport.Line(resource: name, status: .missing, detail: ""))
                continue
            }
            do {
                let bitmap = try ClassicBitmap(bmp: data, limits: limits.bitmap)
                // The running total before keeping: over the limit, the whole skin is refused.
                decodedBytes += 4 * bitmap.width * bitmap.height
                guard decodedBytes <= limits.decodedBytes else { throw ClassicSkinError.tooLarge }
                sheets[sheet] = bitmap
                keptSheets.insert(sheet)
                lines.append(ClassicSkinReport.Line(resource: name, status: .provided, detail: ""))
            } catch let error as ClassicBitmapError {
                lines.append(ClassicSkinReport.Line(resource: name, status: .invalid, detail: "\(error)",
                                                    shownDetail: Self.shownReason(error)))
            }
        }
        // NUMS_EX.BMP and NUMBERS.BMP stand in for each other: when exactly one is kept, the
        // absent one is an alias of the one used, not a plain missing.
        for (present, absent) in [(ClassicSheet.numsEx, ClassicSheet.numbers),
                                  (ClassicSheet.numbers, ClassicSheet.numsEx)]
        where keptSheets.contains(present) && !keptSheets.contains(absent) {
            if let index = lines.firstIndex(where: { $0.resource == absent.fileName }) {
                lines[index] = ClassicSkinReport.Line(resource: absent.fileName, status: .alias,
                                                      detail: present.fileName,
                                                      shownDetail: L("%@ is used instead", present.fileName))
            }
        }
        guard !sheets.isEmpty else { throw ClassicSkinError.notASkin }

        // 3. PLEDIT.TXT.
        let playlist = Self.parsePledit(source, limits: limits, lines: &lines)

        // 4. VISCOLOR.TXT.
        let visualizer = Self.parseViscolor(source, lines: &lines)

        // 5. REGION.TXT.
        let regions = Self.parseRegions(source, limits: limits, lines: &lines)

        // 6. Every other file: ignored, nothing executed, opened or followed. TUNEMENDER-HD.JSON
        // is a known name (the HD pictures' description): never an "ignored" line of this step.
        let known = Set(ClassicSheet.allCases.map(\.fileName)
            + ["PLEDIT.TXT", "VISCOLOR.TXT", "REGION.TXT", modernMarker, ClassicSkinPath.manifestName])
        let ignored = source.names.filter { !known.contains($0) }.sorted()
        for name in ignored {
            let notUsed = ClassicSkin.unusedBitmaps.contains(name) || name.hasSuffix(".CUR")
            lines.append(ClassicSkinReport.Line(resource: name, status: .ignored,
                                                detail: notUsed ? notUsedDetail : "",
                                                shownDetail: notUsed ? L("not used by this version") : ""))
        }

        // 7. The overall status.
        // The digits come from NUMBERS or from NUMS_EX: either one is enough.
        let required: Set<ClassicSheet> = [.main, .cbuttons, .titlebar, .posbar,
                                           .volume, .text, .playpaus, .shufrep, .monoster]
        let hasDigits = keptSheets.contains(.numbers) || keptSheets.contains(.numsEx)
        let status: ClassicSkinReport.Status
        if required.allSatisfy({ keptSheets.contains($0) }), hasDigits,
           !lines.contains(where: { $0.status == .invalid }) {
            status = .compatible
        } else if !keptSheets.contains(.main) {
            status = .partial
        } else {
            status = .compatibleWithFallback
        }

        return ClassicSkin(sheets: sheets, playlist: playlist, visualizer: visualizer,
                           regions: regions,
                           report: ClassicSkinReport(lines: lines, status: status))
    }

    /// The part of a sheet a sprite names; nil when the sheet is missing or too short for it.
    public func bitmap(for spriteName: String) -> ClassicBitmap? {
        guard let sprite = ClassicSpriteCatalog.sprite(spriteName),
              let sheet = sheets[sprite.sheet],
              ClassicSpriteCatalog.fits(sprite, sheetWidth: sheet.width, sheetHeight: sheet.height) else {
            return nil
        }
        return sheet.cropped(sprite.source)
    }

    // MARK: PLEDIT.TXT

    private static func parsePledit(_ source: ClassicSkinSource, limits: ClassicSkinLimits,
                                    lines: inout [ClassicSkinReport.Line]) -> ClassicPlaylistStyle {
        let name = "PLEDIT.TXT"
        let data: Data
        switch Self.readText(source, name, limit: limits.textBytes) {
        case .missing:
            lines.append(ClassicSkinReport.Line(resource: name, status: .missing, detail: ""))
            return ClassicPlaylistStyle()
        case .invalid(let reason, let shown):
            lines.append(ClassicSkinReport.Line(resource: name, status: .invalid, detail: reason, shownDetail: shown))
            return ClassicPlaylistStyle()
        case .read(let read):
            data = read
        }

        // An INI file: a `[Text]` section (case-insensitive) with `Key=Value` lines, keys
        // case-insensitive; spaces around key and value are trimmed; a `;` starts a comment.
        // Keys outside the section are ignored, but when the file has no section at all the keys
        // are read anyway (old skins).
        var style = ClassicPlaylistStyle()
        var inTextSection = false
        var anySection = false
        var anyKey = false
        for line in Self.splitLines(data) {
            let trimmed = Self.trim(line)
            if trimmed.isEmpty || trimmed.hasPrefix(";") { continue }
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                anySection = true
                inTextSection = Self.trim(String(trimmed.dropFirst().dropLast())).caseInsensitiveCompare("Text") == .orderedSame
                continue
            }
            if anySection, !inTextSection { continue }
            guard let separator = trimmed.firstIndex(of: "=") else { continue }
            let key = Self.trim(String(trimmed[trimmed.startIndex..<separator])).lowercased()
            let value = Self.trim(String(trimmed[trimmed.index(after: separator)...]))
            switch key {
            case "normal":
                if let color = Self.parseColor(value) { style.normal = color; anyKey = true }
            case "current":
                if let color = Self.parseColor(value) { style.current = color; anyKey = true }
            case "normalbg":
                if let color = Self.parseColor(value) { style.normalBackground = color; anyKey = true }
            case "selectedbg":
                if let color = Self.parseColor(value) { style.selectedBackground = color; anyKey = true }
            case "font":
                if !value.isEmpty { style.font = value; anyKey = true }
            default:
                break
            }
        }
        lines.append(ClassicSkinReport.Line(resource: name,
                                            status: anyKey ? .provided : .invalid,
                                            detail: anyKey ? "" : "no known key",
                                            shownDetail: anyKey ? "" : L("no setting this player can use")))
        return style
    }

    // MARK: VISCOLOR.TXT

    private static func parseViscolor(_ source: ClassicSkinSource,
                                      lines: inout [ClassicSkinReport.Line]) -> [ClassicColor] {
        let name = "VISCOLOR.TXT"
        let read = Self.readText(source, name, limit: nil)
        guard case .read(let data) = read else {
            Self.appendTextLine(name, read, to: &lines)
            return defaultVisualizer
        }
        var colors = defaultVisualizer
        var index = 0
        for line in Self.splitLines(data) {
            if index >= colors.count { break }
            // Three integers 0–255, separated by commas and/or spaces; everything after the
            // third number (a `// peak` comment, say) is ignored. A line without them keeps the
            // default of that index and still counts as a line.
            if let triple = Self.threeNumbers(in: line) {
                colors[index] = ClassicColor(red: UInt8(triple.0), green: UInt8(triple.1), blue: UInt8(triple.2))
            }
            index += 1
        }
        lines.append(ClassicSkinReport.Line(resource: name, status: .provided, detail: ""))
        return colors
    }

    // MARK: REGION.TXT

    private static func parseRegions(_ source: ClassicSkinSource, limits: ClassicSkinLimits,
                                     lines: inout [ClassicSkinReport.Line]) -> [ClassicRegionMode: [[ClassicPoint]]] {
        let name = "REGION.TXT"
        let read = Self.readText(source, name, limit: nil)
        guard case .read(let data) = read else {
            Self.appendTextLine(name, read, to: &lines)
            return [:]
        }

        // The sections and, inside each, its lines. A value may continue on following lines that
        // hold only numbers; such a line joins the line before it.
        var sections = [(mode: ClassicRegionMode, lines: [String])]()
        var currentMode: ClassicRegionMode?
        var currentLines = [String]()
        for line in Self.splitLines(data) {
            let trimmed = Self.trim(line)
            if trimmed.isEmpty || trimmed.hasPrefix(";") || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                if let mode = currentMode {
                    sections.append((mode, currentLines))
                }
                let title = Self.trim(String(trimmed.dropFirst().dropLast()))
                currentMode = Self.regionMode(title)
                currentLines = []
                continue
            }
            guard currentMode != nil else { continue }
            if Self.containsNumber(trimmed), Self.onlyNumbers(trimmed) {
                if let last = currentLines.indices.last {
                    currentLines[last] = currentLines[last] + " " + trimmed
                }
                continue
            }
            currentLines.append(trimmed)
        }
        if let mode = currentMode {
            sections.append((mode, currentLines))
        }

        // The points of every kept section must together stay under limits.points; a section is
        // dropped whole when its polygons do not add up.
        var pointsLeft = limits.points
        var regions = [ClassicRegionMode: [[ClassicPoint]]]()
        var dropped = 0
        for section in sections {
            guard let polygons = Self.polygons(of: section.lines, limits: limits),
                  polygons.reduce(0, { $0 + $1.count }) <= pointsLeft else {
                dropped += 1
                continue
            }
            if polygons.isEmpty { continue }
            let count = polygons.reduce(0) { $0 + $1.count }
            pointsLeft -= count
            regions[section.mode] = polygons
        }

        let status: ClassicResourceStatus
        let detail: String
        let shown: String
        if regions.isEmpty && dropped == 0 {
            // Comments only, empty sections (many skins ship the commented template), or text meant for another
            // file: no shape, and nothing wrong with the skin.
            status = .ignored
            detail = "no window shape in it"
            shown = L("no window shape in it")
        } else if dropped > 0 {
            status = .invalid
            detail = "a section was dropped"
            shown = L("a part of it was left out")
        } else {
            status = .provided
            detail = ""
            shown = ""
        }
        lines.append(ClassicSkinReport.Line(resource: name, status: status, detail: detail, shownDetail: shown))
        return regions
    }

    /// One REGION.TXT section to its polygons: `NumPoints=` the size of each polygon in order,
    /// `PointList=` the points of all of them as x,y pairs. Nil — the section is dropped — when
    /// a count is below 3, the sum of the counts differs from the number of pairs, a number is
    /// not an integer, a coordinate is outside −4096…4096, or there are more polygons than the
    /// limit.
    /// Empty — the section is skipped, nothing is wrong — when it has neither key, or a key with
    /// no value.
    private static func polygons(of sectionLines: [String], limits: ClassicSkinLimits) -> [[ClassicPoint]]? {
        var counts: [Int]?
        var numbers: [Int]?
        for line in sectionLines {
            let trimmed = Self.trim(line)
            guard let separator = trimmed.firstIndex(of: "=") else { continue }
            let key = Self.trim(String(trimmed[trimmed.startIndex..<separator])).lowercased()
            let value = Self.trim(String(trimmed[trimmed.index(after: separator)...]))
            guard key == "numpoints" || key == "pointlist" else { continue }
            let values = Self.integers(in: value)
            // An empty value: the section shapes nothing (skins ship such templates).
            guard !values.isEmpty else { return [] }
            if key == "numpoints" {
                guard counts == nil else { return nil }
                counts = values
            } else {
                guard numbers == nil else { return nil }
                numbers = values
            }
        }
        guard let counts, let numbers else { return counts == nil && numbers == nil ? [] : nil }
        guard counts.allSatisfy({ $0 >= 3 }) else { return nil }
        guard counts.count <= limits.polygons else { return nil }
        guard counts.reduce(0, +) == numbers.count / 2 else { return nil }
        guard numbers.allSatisfy({ $0 >= -4096 && $0 <= 4096 }) else { return nil }

        var polygons = [[ClassicPoint]]()
        var at = 0
        for count in counts {
            var polygon = [ClassicPoint]()
            polygon.reserveCapacity(count)
            for _ in 0 ..< count {
                polygon.append(ClassicPoint(x: numbers[at], y: numbers[at + 1]))
                at += 2
            }
            polygons.append(polygon)
        }
        return polygons
    }

    // MARK: Shared text reading

    /// What reading one of the three text files gave.
    /// Why one file could not be read, in the reader's language: the errors of the BMP decoder and
    /// of the archive, whose English names stay in the JSON report.
    static func shownReason(_ error: Error) -> String {
        if let error = error as? ClassicBitmapError {
            switch error {
            case .tooLarge: return L("too large")
            case .notABitmap: return L("not a BMP picture")
            case .badSize: return L("picture dimensions that are invalid or too large")
            case .truncated: return L("the file is cut short")
            case .unsupported(let what):
                // The decoder writes one of three forms: "header 40", "32 bits", "compression 3".
                let parts = what.split(separator: " ").map(String.init)
                if parts.count == 2, parts[0] == "header" {
                    return L("a BMP header of %@ bytes, which this player does not read", parts[1])
                }
                if parts.count == 2, parts[1] == "bits" {
                    return L("%@ bits per pixel, which this player does not read", parts[0])
                }
                if parts.count == 2, parts[0] == "compression" {
                    return L("BMP compression %@, which this player does not read for this picture", parts[1])
                }
                return L("a kind of BMP this player does not read")
            }
        }
        if let error = error as? ClassicArchiveError {
            switch error {
            case .encrypted: return L("encrypted in the archive")
            case .unsupportedMethod: return L("packed in a way this player does not read")
            case .truncated: return L("the file is cut short")
            case .badChecksum: return L("damaged in the archive")
            case .tooLarge, .entryTooLarge, .totalTooLarge, .tooManyEntries: return L("too large")
            case .notAnArchive, .multiVolume, .unsafePath, .link: return L("could not be read")
            }
        }
        return L("could not be read")
    }

    private enum TextRead {
        case missing
        /// A short English reason ("too large", or the error of the source), and the same in the
        /// reader's language.
        case invalid(String, String)
        case read(Data)
    }

    private static func readText(_ source: ClassicSkinSource, _ name: String, limit: Int?) -> TextRead {
        let data: Data?
        do {
            data = try source.data(for: name)
        } catch {
            return .invalid("\(error)", Self.shownReason(error))
        }
        guard let data else { return .missing }
        if let limit, data.count > limit { return .invalid("too large", L("too large")) }
        return .read(data)
    }

    /// The line a text file that could not be read gets; a file that was read gets its own line
    /// from its parser.
    private static func appendTextLine(_ name: String, _ read: TextRead,
                                       to lines: inout [ClassicSkinReport.Line]) {
        switch read {
        case .missing:
            lines.append(ClassicSkinReport.Line(resource: name, status: .missing, detail: ""))
        case .invalid(let reason, let shown):
            lines.append(ClassicSkinReport.Line(resource: name, status: .invalid, detail: reason, shownDetail: shown))
        case .read:
            break
        }
    }

    /// UTF-8, and ISO Latin 1 when that fails: every byte is U+0000…U+00FF.
    private static func decodeText(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// The lines of a text, split on `\n` and `\r` (a `\r\n` pair gives one empty line between,
    /// which the readers skip).
    /// The lines of a text: "\r\n" (the files of Windows, most skins), "\n" and "\r" each end one
    /// line. Splitting on either character alone made an empty line of every "\r\n", which
    /// shifted VISCOLOR.TXT's colours by one line in two.
    private static func splitLines(_ data: Data) -> [String] {
        decodeText(data)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func trim(_ string: String) -> String {
        String(string.trimmingCharacters(in: .whitespaces))
    }

    // MARK: Small parsers

    /// The section name of a REGION.TXT line, case-insensitive.
    private static func regionMode(_ title: String) -> ClassicRegionMode? {
        let upper = title.uppercased()
        for mode in ClassicRegionMode.allCases where mode.rawValue == upper { return mode }
        return nil
    }

    /// Six hex digits, with or without a leading `#`: a colour, or nil for anything else.
    private static func parseColor(_ value: String) -> ClassicColor? {
        var digits = Substring(value)
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        guard digits.count == 6 else { return nil }
        var red: UInt32 = 0, green: UInt32 = 0, blue: UInt32 = 0
        for (index, character) in digits.enumerated() {
            guard let nibble = character.hexDigitValue else { return nil }
            switch index {
            case 0, 1: red = red << 4 | UInt32(nibble)
            case 2, 3: green = green << 4 | UInt32(nibble)
            default: blue = blue << 4 | UInt32(nibble)
            }
        }
        return ClassicColor(red: UInt8(truncatingIfNeeded: red),
                            green: UInt8(truncatingIfNeeded: green),
                            blue: UInt8(truncatingIfNeeded: blue))
    }

    /// The integers of a line, in order: runs of digits with an optional leading minus. Every
    /// other character separates them.
    private static func integers(in text: String) -> [Int] {
        var numbers = [Int]()
        var current = ""
        var negative = false
        var collecting = false
        for character in text {
            if character.isNumber, character.isASCII {
                current.append(character)
                collecting = true
            } else {
                if collecting, let value = Int(current) { numbers.append(negative ? -value : value) }
                current = ""
                negative = false
                collecting = false
                if character == "-" { negative = true }
            }
        }
        if collecting, let value = Int(current) { numbers.append(negative ? -value : value) }
        return numbers
    }

    /// Whether a line holds at least one number.
    private static func containsNumber(_ text: String) -> Bool {
        text.contains(where: { $0.isNumber && $0.isASCII })
    }

    /// Whether a line holds only numbers and separators (a continued PointList line).
    private static func onlyNumbers(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy {
            ($0.isNumber && $0.isASCII) || $0 == "," || $0 == "-" || $0 == " " || $0 == "\t"
        }
    }

    /// The first three integers of a line that are 0…255, in order; nil when there are fewer.
    /// A number above 255 is not one of them: it is skipped, and the next number takes its place.
    private static func threeNumbers(in text: String) -> (Int, Int, Int)? {
        var found = [Int]()
        for value in integers(in: text) where found.count < 3 {
            if value >= 0, value <= 255 { found.append(value) }
        }
        guard found.count == 3 else { return nil }
        return (found[0], found[1], found[2])
    }
}