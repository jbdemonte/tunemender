import Foundation

/// Scenes offered to the app from outside: files, and archives that hold some.
/// Nothing is written anywhere: an archive is read entry by entry, straight into memory.
public enum SceneImport {
    public struct Candidate: Identifiable, Equatable, Sendable {
        /// The scene as it would be, under an id of its own that no scene in place bears.
        public let scene: SceneFile
        /// The id it takes once added, which is the name of its file without its ending.
        public let stem: String
        public var id: String { scene.id }
        public var fileName: String { stem + "." + SceneFile.fileExtension }
    }

    /// What marks the id of a scene that is only being looked at.
    public static let mark = "incoming~"
    /// No more scenes than this in one go, and none heavier than this.
    public static let most = 200
    public static let heaviest = SceneFile.heaviestFile
    /// All that one drop may bring, read into memory as it is.
    public static let heaviestDrop = 96 << 20

    /// Whether a dropped file is one this reads: a scene, or an archive.
    public static func reads(_ url: URL) -> Bool {
        let ending = url.pathExtension.lowercased()
        return ending == SceneFile.fileExtension || ending == "zip"
    }

    /// The scenes found in the files given, in the order of their names, and the files set aside with the reason.
    public static func gather(_ urls: [URL], atMost: Int = heaviestDrop) -> (candidates: [Candidate], failures: [SceneFile.Failure]) {
        var candidates: [Candidate] = []
        var failures: [SceneFile.Failure] = []
        var taken: Set<String> = []
        var weight = 0
        func take(_ data: Data?, named url: URL) {
            guard candidates.count < most else { return }
            weight += data?.count ?? 0
            guard weight <= atMost else {
                failures.append(SceneFile.Failure(url: url, message: L("Too much at once: this visualization was left out.")))
                return
            }
            guard let data, data.count <= heaviest, let text = String(data: data, encoding: .utf8) else {
                failures.append(SceneFile.Failure(url: url, message: L("The file cannot be read as text.")))
                return
            }
            var stem = String(original(url.deletingPathExtension().lastPathComponent).map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" })
            if stem.isEmpty { stem = "scene" }
            var free = stem, number = 1
            while taken.contains(free.lowercased()) { number += 1; free = "\(stem)-\(number)" }
            taken.insert(free.lowercased())
            let stand = URL(fileURLWithPath: "/" + mark + free + "." + SceneFile.fileExtension)
            do { candidates.append(Candidate(scene: try SceneFile.parse(text, url: stand, supplied: false), stem: free)) }
            catch let failure as SceneFile.Failure { failures.append(SceneFile.Failure(url: url, message: failure.message)) }
            catch {}
        }
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            let ending = url.pathExtension.lowercased()
            if ending == SceneFile.fileExtension {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                take(size <= heaviest ? try? Data(contentsOf: url) : nil, named: url)
            } else if ending == "zip" {
                for entry in entries(of: url) { take(read(entry, of: url), named: url.appendingPathComponent(entry)) }
            }
        }
        return (candidates, failures)
    }

    /// The name a file had before a browser or the Finder marked it as one more copy: "bars (1)", "bars 2",
    /// "bars copy" are "bars". A scene downloaded again is the same scene, newer.
    public static func original(_ stem: String) -> String {
        var name = stem
        for pattern in [#"\s*\(\d+\)$"#, #"\s+(copy|copie)(\s+\d+)?$"#, #"\s+\d{1,2}$"#] {
            if let found = name.range(of: pattern, options: [.regularExpression, .caseInsensitive]), found.lowerBound > name.startIndex {
                name.removeSubrange(found)
                break
            }
        }
        return name
    }

    /// The scene in place that a dropped one is a newer state of: the one whose file bears its name, capitals
    /// aside, or else one that says the same name by the same author. Among several, one the user added first.
    public static func place(of dropped: Candidate, among scenes: [SceneFile]) -> SceneFile? {
        func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces).lowercased() }
        if let same = scenes.first(where: { $0.id.lowercased() == dropped.stem.lowercased() }) { return same }
        let alike = scenes.filter { plain($0.name) == plain(dropped.scene.name) && plain($0.author) == plain(dropped.scene.author) }
        return alike.first { !$0.supplied } ?? alike.first
    }

    /// The name of the file of a scene called `name`: plain small letters and figures, and never one of `taken`.
    public static func stem(for name: String, else fallback: String, taken: Set<String>) -> String {
        let plain = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        let slug = String(plain.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).split(separator: "-").joined(separator: "-")
        let base = slug.isEmpty ? fallback : slug
        var stem = base, number = 1
        while taken.contains(stem.lowercased()) { number += 1; stem = "\(base)-\(number)" }
        return stem
    }

    /// The text of a scene with another name in its header.
    public static func named(_ source: String, _ name: String) -> String {
        var done = false
        return source.components(separatedBy: "\n").map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !done, trimmed.hasPrefix("//"), trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("name:") else { return line }
            done = true
            return "// name: " + name.components(separatedBy: .newlines).joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// The scenes an archive names, leaving out what the Finder adds to archives and hidden files.
    static func entries(of archive: URL) -> [String] {
        guard let listed = run("/usr/bin/zipinfo", ["-1", archive.path], atMost: 4 << 20), let text = String(data: listed, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").filter { entry in
            let name = (entry as NSString).lastPathComponent
            return (name as NSString).pathExtension.lowercased() == SceneFile.fileExtension && !name.hasPrefix(".") && !entry.hasPrefix("__MACOSX/")
        }.sorted().prefix(most).map { $0 }
    }

    /// One entry of an archive, or nil when it is heavier than a scene may be.
    static func read(_ entry: String, of archive: URL) -> Data? {
        // unzip reads its names as patterns: what has a meaning in a pattern is escaped.
        let literal = String(entry.flatMap { "*?[]\\".contains($0) ? ["\\", $0] : [$0] })
        guard let data = run("/usr/bin/unzip", ["-p", archive.path, literal], atMost: heaviest + 1), data.count <= heaviest else { return nil }
        return data
    }

    /// What a tool writes, up to a size: past it, the tool is stopped.
    private static func run(_ tool: String, _ arguments: [String], atMost: Int) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        var data = Data()
        while data.count <= atMost, let more = try? pipe.fileHandleForReading.read(upToCount: 1 << 16), !more.isEmpty { data.append(more) }
        if data.count > atMost { process.terminate() }
        process.waitUntilExit()
        return data
    }
}
