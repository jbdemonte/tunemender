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
/// skin ("/"-separated, "\\" read as "/"), kept as written; the flat table is built from them
/// exactly as the archive builds it, with the archive's name rules.
public struct ClassicMemorySource: ClassicSkinSource {
    /// One file: the path it was given under (as written), that path's key, the name its last
    /// component normalises to, and its bytes.
    private struct File {
        let path: String
        let key: String
        let name: String
        let data: Data
    }

    /// The files of the flat table, in path order.
    private let files: [File]
    /// Every file the name rules keep, HD files and the copies a later duplicate replaces
    /// included, by key: the path table `data(atPath:)` reads, as the archive's does. More than
    /// one file under a key is ambiguous.
    private let byPath: [String: [File]]
    /// The manifest paths, as written, in the order the keys sorted in.
    private let manifestPaths: [String]
    /// The lookup for `data(for:)`: the kept file by normalised name.
    private let byName: [String: File]

    /// When two keys normalise to the same name, the later of the two (in path order) wins, as the
    /// archive does, so the result never depends on the iteration order of the dictionary. The
    /// archive's name rules apply first: directories, macOS metadata and the other ignored names,
    /// and archives nested in the skin, are left out of every table. HD files are left out of the
    /// flat table when a manifest exists: under the folder of any manifest, as the archive and the
    /// folder answer.
    public init(files: [String: Data]) {
        var prepared = [File]()
        for path in files.keys.sorted() {
            guard let value = files[path], !ClassicArchive.isIgnored(path) else { continue }
            let name = ClassicArchive.normalised(path)
            if ClassicArchive.isNestedArchive(name) { continue }
            prepared.append(File(path: path, key: ClassicSkinPath.key(path), name: name, data: value))
        }
        let manifests = prepared.filter { ClassicSkinPath.isManifest($0.path) }.map(\.path)
        manifestPaths = manifests
        let roots = ClassicSkinPath.HDRoots(manifests: manifests)

        // HD files never replace a Classic file: they are left out before the duplicates settle.
        let flat = prepared.filter { !roots.contains(key: $0.key) }

        // The same rules as the archive: the later entry of a duplicate replaces the earlier one.
        var lastOf = [String: Int]()
        for (index, file) in flat.enumerated() { lastOf[file.name] = index }
        var kept = [File]()
        var lookup = [String: File]()
        for (index, file) in flat.enumerated() where lastOf[file.name] == index {
            kept.append(file)
            lookup[file.name] = file
        }
        self.files = kept
        byName = lookup
        // The path table: every file the name rules keep. Two keys can name the same path (in two
        // cases, or with "\\" and "/"): `data(atPath:)` then throws, as the archive does.
        byPath = Dictionary(grouping: prepared, by: \.key)
    }

    /// The kept names in name order, as before paths were kept.
    public var names: [String] { files.map(\.name).sorted() }

    public func data(for name: String) throws -> Data? {
        byName[ClassicArchive.normalised(name)]?.data
    }

    /// The folder of the file kept under that name, "/"-separated; "" at the top; nil when no file
    /// is kept under it.
    public func folder(of name: String) -> String? {
        guard let file = byName[ClassicArchive.normalised(name)] else { return nil }
        return ClassicSkinPath.folder(of: file.path)
    }

    /// The bytes of the file at that path, "\\" read as "/" and compared without ASCII case; nil
    /// when no file of the skin has it. HD files are reachable here only: the flat table leaves
    /// them out when a manifest exists. Two keys naming the same path throw
    /// `ClassicSkinSourceError.ambiguous`, as the archive does for two entries with one path.
    public func data(atPath path: String) throws -> Data? {
        guard let found = byPath[ClassicSkinPath.key(path)] else { return nil }
        guard found.count == 1 else { throw ClassicSkinSourceError.ambiguous(path) }
        return found[0].data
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
    /// The HD pictures that can be used with this skin (A5): nil when there is none.
    public let hd: ClassicHDPictures?
    /// The density `hdSheets` holds: 1 for a parsed skin (A6 prepares the higher ones).
    public let density: Int
    /// The pictures at `density` (A6); empty at density 1.
    public let hdSheets: [ClassicSheet: ClassicBitmap]
    public let frames: [String: ClassicBitmap]
    public let cursors: [String: ClassicCursor]

    /// The defaults keep every existing call compiling: a skin without HD pictures.
    public init(sheets: [ClassicSheet: ClassicBitmap], playlist: ClassicPlaylistStyle,
                visualizer: [ClassicColor], regions: [ClassicRegionMode: [[ClassicPoint]]],
                report: ClassicSkinReport,
                hd: ClassicHDPictures? = nil, density: Int = 1,
                hdSheets: [ClassicSheet: ClassicBitmap] = [:],
                frames: [String: ClassicBitmap] = [:], cursors: [String: ClassicCursor] = [:]) {
        self.sheets = sheets
        self.playlist = playlist
        self.visualizer = visualizer
        self.regions = regions
        self.report = report
        self.hd = hd
        self.density = density
        self.hdSheets = hdSheets
        self.frames = frames
        self.cursors = cursors
    }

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
        let macAmp = source.names.contains("MAIN.PNG") && !source.names.contains("MAIN.BMP")
        var candidates = [ClassicSheet: [ClassicHDCandidate]]()
        func filename(_ sheet: ClassicSheet) -> String { macAmp ? sheet.rawValue + ".PNG" : sheet.fileName }
        func picture(_ data: Data, _ name: String, _ sheet: ClassicSheet?) throws -> ClassicBitmap {
            guard macAmp else { return try ClassicBitmap(bmp: data, limits: limits.bitmap) }
            let info = try ClassicPNG.info(data, limits: limits.bitmap)
            guard info.width % 4 == 0, info.height % 4 == 0,
                  sheet != .main || (info.width == 1100 && info.height == 464) else { throw ClassicPNGError.badSize }
            guard info.decodedBytes <= limits.decodedBytes - decodedBytes else { throw ClassicSkinError.tooLarge }
            let full = try ClassicPNG.decode(data, limits: limits.bitmap)
            let rect = ClassicRect(x: 0, y: 0, width: info.width / 4, height: info.height / 4)
            let logical = try ClassicHD.resample(full, from: 4, to: 1, crop: rect)
            if let sheet {
                candidates[sheet] = [ClassicHDCandidate(density: 4, path: name, logicalWidth: rect.width,
                    logicalHeight: rect.height, quality: .unknown, info: info, png: data, standalone: true)]
            }
            return logical
        }
        for sheet in ClassicSheet.allCases {
            let name = filename(sheet)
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
                let bitmap = try picture(data, name, sheet)
                // The running total before keeping: over the limit, the whole skin is refused.
                decodedBytes += 4 * bitmap.width * bitmap.height
                guard decodedBytes <= limits.decodedBytes else { throw ClassicSkinError.tooLarge }
                sheets[sheet] = bitmap
                keptSheets.insert(sheet)
                lines.append(ClassicSkinReport.Line(resource: name, status: .provided, detail: ""))
            } catch let error as ClassicSkinError {
                throw error
            } catch {
                lines.append(ClassicSkinReport.Line(resource: name, status: .invalid, detail: "\(error)",
                                                    shownDetail: Self.shownReason(error)))
            }
        }
        // NUMS_EX.BMP and NUMBERS.BMP stand in for each other: when exactly one is kept, the
        // absent one is an alias of the one used, not a plain missing.
        for (present, absent) in [(ClassicSheet.numsEx, ClassicSheet.numbers),
                                  (ClassicSheet.numbers, ClassicSheet.numsEx)]
        where keptSheets.contains(present) && !keptSheets.contains(absent) {
            if let index = lines.firstIndex(where: { $0.resource == filename(absent) }) {
                lines[index] = ClassicSkinReport.Line(resource: filename(absent), status: .alias,
                                                      detail: filename(present),
                                                      shownDetail: L("%@ is used instead", filename(present)))
            }
        }
        guard !sheets.isEmpty, !macAmp || sheets[.main] != nil else { throw ClassicSkinError.notASkin }

        // 3. PLEDIT.TXT.
        let playlist = Self.parsePledit(source, limits: limits, lines: &lines)

        // 4. VISCOLOR.TXT.
        let visualizer = Self.parseViscolor(source, lines: &lines)

        // 5. REGION.TXT.
        let regions = Self.parseRegions(source, limits: limits, lines: &lines)

        // 6. Every other file: ignored, nothing executed, opened or followed. TUNEMENDER-HD.JSON
        // is a known name (the HD pictures' description): never an "ignored" line of this step.
        var frames = [String: ClassicBitmap]()
        var cursors = [String: ClassicCursor]()
        var known = Set(ClassicSheet.allCases.map(filename)
            + ["PLEDIT.TXT", "VISCOLOR.TXT", "REGION.TXT", modernMarker, ClassicSkinPath.manifestName])
        let extras = ["GEN", "AVS"].map { $0 + (macAmp ? ".PNG" : ".BMP") }
        for name in source.names.sorted() {
            if extras.contains(name), let bytes = try? source.data(for: name),
               let frame = try? picture(bytes, name, nil), frame.width >= 32, frame.height >= 36 {
                decodedBytes += frame.pixels.count
                frames[String(name.dropLast(4))] = name.hasPrefix("GEN.") ? frame.genericWindow : frame
            } else if (name.hasSuffix(".CUR") || name.hasSuffix(".ANI")),
                      let bytes = try? source.data(for: name),
                      let cursor = try? ClassicCursor(data: bytes, limits: limits.bitmap, budget: limits.decodedBytes - decodedBytes) {
                decodedBytes += cursor.frames.reduce(0) { $0 + $1.image.pixels.count }
                cursors[name] = cursor
            } else { continue }
            guard decodedBytes <= limits.decodedBytes else { throw ClassicSkinError.tooLarge }
            known.insert(name)
            lines.append(ClassicSkinReport.Line(resource: name, status: .provided, detail: ""))
        }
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

        // 8. The HD pictures (A5): after everything else. The overall status above is computed
        // first and HD never changes it; the HD lines come last, the manifest's own line first
        // among them (A3's order).
        let hd = macAmp ? ClassicHDPictures(version: 1, candidates: candidates)
            : Self.readHD(source, sheets: sheets, lines: &lines)

        return ClassicSkin(sheets: sheets, playlist: playlist, visualizer: visualizer,
                           regions: regions,
                           report: ClassicSkinReport(lines: lines, status: status),
                           hd: hd, frames: frames, cursors: cursors)
    }

    // MARK: HD (A5)

    /// The HD pictures of a parsed skin: the lines they add go to `lines`, after every other line,
    /// in A3's order (the manifest's own line, the manifest's notes, the variants). `density`
    /// stays 1 and `hdSheets` stays empty: A6 prepares those.
    private static func readHD(_ source: ClassicSkinSource, sheets: [ClassicSheet: ClassicBitmap],
                               lines: inout [ClassicSkinReport.Line]) -> ClassicHDPictures? {
        // 1. No manifest: nothing changes. Two or more: HD is not read, and the exclusion still
        // applies to each manifest's folder (the sources answer that).
        let manifestPaths = source.hdManifestPaths
        switch manifestPaths.count {
        case 0:
            return nil
        case 1:
            break
        default:
            lines.append(ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                detail: "more than one HD description",
                                                shownDetail: L("more than one HD description")))
            return nil
        }
        let manifestPath = manifestPaths[0]
        let root = ClassicSkinPath.folder(of: manifestPath)

        // 2. The manifest must sit beside the skin's pictures: MAIN.BMP decoded, and its folder
        // the manifest's folder. A source without folders keeps everything at the root.
        guard sheets[.main] != nil else {
            lines.append(ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                detail: "not beside the skin's pictures",
                                                shownDetail: L("not beside the skin's pictures")))
            return nil
        }
        let mainFolder = source.folder(of: ClassicSheet.main.fileName) ?? ""
        guard sameFolder(mainFolder, root) else {
            lines.append(ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .ignored,
                                                detail: "not beside the skin's pictures",
                                                shownDetail: L("not beside the skin's pictures")))
            return nil
        }

        // 3. Read the manifest. An error of the source (CRC, inflate, ambiguity) is a line, never
        // a failure of the skin.
        let data: Data?
        do {
            data = try source.data(atPath: manifestPath)
        } catch {
            lines.append(ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .invalid,
                                                detail: "\(error)", shownDetail: shownReason(error)))
            return nil
        }
        guard let data else {
            // A path the source listed is a path it can read: this cannot happen, and a skin never
            // fails on it.
            lines.append(ClassicSkinReport.Line(resource: ClassicSkinPath.manifestName, status: .invalid,
                                                detail: "could not be read", shownDetail: L("could not be read")))
            return nil
        }
        let read = ClassicHDManifest.read(data)
        if let setAside = read.setAside {
            lines.append(setAside)
            return nil
        }

        // 5. The manifest's own line, first among the HD lines.
        lines.append(ClassicHDManifest.ownLine(version: read.version))
        // A3's notes, in document order.
        lines.append(contentsOf: read.notes)

        // 4. The variants, sheet by sheet in ClassicSheet.allCases order, each in ascending
        // density. The same path read twice shares one Data.
        var bySheet = [ClassicSheet: [ClassicHDManifest.Variant]]()
        for variant in read.variants {
            bySheet[variant.sheet, default: []].append(variant)
        }
        var candidates = [ClassicSheet: [ClassicHDCandidate]]()
        var sharedData = [String: SharedRead]()
        for sheet in ClassicSheet.allCases {
            guard let variants = bySheet[sheet] else { continue }
            for variant in variants.sorted(by: { $0.density < $1.density }) {
                variantLines(source: source, sheet: sheet, variant: variant, sheets: sheets,
                             root: root, sharedData: &sharedData,
                             lines: &lines, candidates: &candidates)
            }
        }

        // 6. `hd` holds the sheets with at least one candidate; none → nil.
        guard !candidates.isEmpty else { return nil }
        return ClassicHDPictures(version: read.version, candidates: candidates)
    }

    /// The lines one variant gives, and its candidate when it is provided (A5 step 4).
    private static func variantLines(source: ClassicSkinSource, sheet: ClassicSheet,
                                     variant: ClassicHDManifest.Variant,
                                     sheets: [ClassicSheet: ClassicBitmap], root: String,
                                     sharedData: inout [String: SharedRead],
                                     lines: inout [ClassicSkinReport.Line],
                                     candidates: inout [ClassicSheet: [ClassicHDCandidate]]) {
        // The line's resource: the variant's path, cleaned as every text of the manifest shown.
        let shownPath = ClassicHDManifest.cleaned(variant.path)
        // The sheet must be decoded from its own BMP, and that BMP's folder must be the root.
        guard let bitmap = sheets[sheet] else {
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .ignored,
                                                detail: "its sheet \(sheet.fileName) is not in the skin",
                                                shownDetail: L("its sheet %@ is not in the skin", sheet.fileName)))
            return
        }
        let bmpFolder = source.folder(of: sheet.fileName) ?? ""
        guard sameFolder(bmpFolder, root) else {
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .ignored,
                                                detail: "not beside the skin's pictures",
                                                shownDetail: L("not beside the skin's pictures")))
            return
        }
        // The manifest's logical size must be the BMP's.
        guard bitmap.width == variant.logicalWidth, bitmap.height == variant.logicalHeight else {
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: "\(variant.logicalWidth) \u{00D7} \(variant.logicalHeight) instead of "
                                                    + "\(bitmap.width) \u{00D7} \(bitmap.height), the size of \(sheet.fileName)",
                                                shownDetail: L("%1$@ × %2$@ instead of %3$@ × %4$@, the size of %5$@",
                                                               "\(variant.logicalWidth)", "\(variant.logicalHeight)",
                                                               "\(bitmap.width)", "\(bitmap.height)", sheet.fileName)))
            return
        }
        // The file: root + "/" + path (no slash when the root is ""), read once per path, its
        // failure as well as its bytes (a broken file named by several variants is read once).
        let cacheKey = ClassicSkinPath.key(variant.path)
        let outcome: SharedRead
        if let shared = sharedData[cacheKey] {
            outcome = shared
        } else {
            let joined = root.isEmpty ? variant.path : root + "/" + variant.path
            do {
                outcome = try source.data(atPath: joined).map(SharedRead.bytes) ?? .missing
            } catch ClassicSkinSourceError.ambiguous {
                outcome = .ambiguous
            } catch {
                outcome = .failed(detail: "\(error)", shownDetail: shownReason(error))
            }
            sharedData[cacheKey] = outcome
        }
        let data: Data
        switch outcome {
        case .bytes(let bytes):
            data = bytes
        case .missing:
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: "missing from the skin",
                                                shownDetail: L("missing from the skin")))
            return
        case .ambiguous:
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: "two files have this name",
                                                shownDetail: L("two files have this name")))
            return
        case .failed(let detail, let shownDetail):
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: detail, shownDetail: shownDetail))
            return
        }
        // The PNG header.
        let info: ClassicPNGInfo
        do {
            info = try ClassicPNG.info(data)
        } catch {
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: "\(error)", shownDetail: shownReason(error)))
            return
        }
        let width = variant.logicalWidth * variant.density
        let height = variant.logicalHeight * variant.density
        guard info.width == width, info.height == height else {
            lines.append(ClassicSkinReport.Line(resource: shownPath, status: .invalid,
                                                detail: "\(info.width) \u{00D7} \(info.height) pixels instead of "
                                                    + "\(width) \u{00D7} \(height)",
                                                shownDetail: L("%1$@ × %2$@ pixels instead of %3$@ × %4$@",
                                                               "\(info.width)", "\(info.height)",
                                                               "\(width)", "\(height)")))
            return
        }
        // Provided: the sheet's file name and the density, with the declared quality when there is
        // one ("unknown" has no suffix).
        let shown: String
        let detail: String
        switch variant.quality {
        case .unknown:
            detail = "\(sheet.fileName) at \(variant.density)\u{00D7}"
            shown = L("%1$@ at %2$@×", sheet.fileName, "\(variant.density)")
        case .redrawn:
            detail = "\(sheet.fileName) at \(variant.density)\u{00D7}, redrawn"
            shown = L("%1$@ at %2$@×, redrawn", sheet.fileName, "\(variant.density)")
        case .upscaled:
            detail = "\(sheet.fileName) at \(variant.density)\u{00D7}, enlarged"
            shown = L("%1$@ at %2$@×, enlarged", sheet.fileName, "\(variant.density)")
        case .mixed:
            detail = "\(sheet.fileName) at \(variant.density)\u{00D7}, partly redrawn"
            shown = L("%1$@ at %2$@×, partly redrawn", sheet.fileName, "\(variant.density)")
        }
        lines.append(ClassicSkinReport.Line(resource: shownPath, status: .provided,
                                            detail: detail, shownDetail: shown))
        candidates[sheet, default: []].append(ClassicHDCandidate(density: variant.density, path: variant.path,
                                                                 logicalWidth: variant.logicalWidth,
                                                                 logicalHeight: variant.logicalHeight,
                                                                 quality: variant.quality,
                                                                 info: info, png: data))
    }

    /// What reading one variant's file gave, kept by path so a file named by several variants is
    /// read once, whether it read or failed.
    private enum SharedRead {
        case bytes(Data)
        case missing
        case ambiguous
        case failed(detail: String, shownDetail: String)
    }

    /// Two folders are the same after turning "\" into "/" and dropping the ASCII case (A4).
    private static func sameFolder(_ left: String, _ right: String) -> Bool {
        ClassicSkinPath.slashified(left).lowercasedASCII() == ClassicSkinPath.slashified(right).lowercasedASCII()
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
        if let error = error as? ClassicPNGError {
            switch error {
            case .tooLarge: return L("too large")
            case .notAPNG: return L("not a PNG picture")
            case .badSize: return L("picture dimensions that are invalid or too large")
            case .truncated: return L("the file is cut short")
            case .badChecksum, .badData: return L("the picture is damaged")
            case .unsupported(let what):
                // The reader writes five forms: "interlaced", "animated", "preset dictionary",
                // "chunk XXXX" and "colour type C, D bits".
                switch what {
                case "interlaced": return L("an interlaced PNG, which this player does not read")
                case "animated": return L("an animated PNG, which this player does not read")
                case "preset dictionary": return L("PNG compression this player does not read")
                default: break
                }
                let parts = what.split(separator: " ").map(String.init)
                if parts.count == 2, parts[0] == "chunk" {
                    return L("a PNG part “%@” this player does not read", parts[1])
                }
                // "colour type C, D bits": five space-separated parts, the third with its comma.
                if parts.count == 5, parts[0] == "colour", parts[1] == "type",
                   parts[2].hasSuffix(","), parts[4] == "bits" {
                    let colour = String(parts[2].dropLast())
                    return L("PNG colour type %1$@ at %2$@ bits, which this player does not read",
                             colour, parts[3])
                }
                return L("a kind of PNG this player does not read")
            }
        }
        if let error = error as? ClassicSkinSourceError {
            switch error {
            case .ambiguous: return L("two files have this name")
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

extension ClassicBitmap {
    /// GEN stores six title strips separated by single-pixel gutters, two side
    /// tiles and a bottom strip. Assemble one frame for nine-slice resizing.
    /// Leave the centre clear for the module's content and use a native close button.
    var genericWindow: ClassicBitmap {
        guard width >= 147, height >= 71 else { return self }
        var result = [UInt8](repeating: 0, count: 125 * 58 * 4)
        func copy(_ x: Int, _ y: Int, _ w: Int, _ h: Int, to left: Int, _ top: Int) {
            for j in 0..<h {
                let start = ((y+j) * width + x) * 4, target = ((top+j) * 125 + left) * 4
                result.replaceSubrange(target..<target + w*4, with: pixels[start..<start + w*4])
            }
        }
        for i in 0..<5 { copy(i*26, 0, 25, 20, to: i*25, 0) }
        copy(127, 42, 11, 24, to: 0, 20)
        copy(139, 42, 8, 24, to: 117, 20)
        copy(0, 57, 125, 14, to: 0, 44)
        return ClassicBitmap(width: 125, height: 58, pixels: result)
    }
}
