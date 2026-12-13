import Foundation
import TuneMenderCore

// Command-line front end over TuneMenderCore: scan, fix, import.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let usage = """
usage:
  tunemender scan <path> [--json] [--convert]
  tunemender fix <path> [--all] [--dry-run] [--convert]
  tunemender import <destination> <files or folders…> [--dry-run]
  tunemender library <folder> [index file] [--check] [--quick]

  --convert: FLAC, M4A and OGG files are to be turned into MP3 (the originals are deleted once the
             MP3 is checked). Without it, scan and fix leave every format as it is.
"""

var arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty else { fail(usage) }
let command = arguments.removeFirst()
let flags = Set(arguments.filter { $0.hasPrefix("--") })
let paths = arguments.filter { !$0.hasPrefix("--") }.map { URL(fileURLWithPath: $0) }
guard let root = paths.first else { fail(usage) }
var isDirectory: ObjCBool = false
guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
    fail("Folder not found: \(root.path)")
}

/// Path of an album folder below the scanned root.
func relative(_ folder: URL) -> String {
    let base = root.standardizedFileURL.path, path = folder.standardizedFileURL.path
    if path == base { return "." }
    return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
}

func printReport(_ report: FixReport) {
    print("\(report.written.count) file(s) written, \(report.converted.count) converted")
    for (url, reason) in report.skipped { print("  skipped  \(url.lastPathComponent): \(reason)") }
    for (url, reason) in report.failures { print("  FAILED  \(url.lastPathComponent): \(reason)") }
    if report.cancelled { print("Cancelled.") }
    if report.volumeLost { print("The volume disappeared during the operation.") }
    if let backup = report.backupDirectory { print("Backup: \(backup.path)") }
}

// Converting deletes the originals: only when asked for. Importing converts copies, never the source.
if ["scan", "fix"].contains(command), !flags.contains("--convert") {
    var profile = Profile.standard
    profile.reads = Set(AudioKind.driveFormats)
    Profile.current = profile
}

switch command {
case "scan":
    let result = Scanner.scan(root)
    if flags.contains("--json") {
        let payload = result.albums.map { album -> [String: Any] in
            ["folder": album.folder.path, "name": album.displayName, "tracks": album.tracks.count,
             "state": album.severity.label,
             "cover": album.mainPicture.map { picture -> [String: Any] in
                 ["width": picture.info.width, "height": picture.info.height, "format": picture.info.formatLabel,
                  "jfif": picture.info.startsWithJFIF, "emptyApp": picture.info.hasEmptyAppSegment, "type": picture.type]
             } ?? NSNull(),
             "diagnostics": album.diagnostics.map { ["code": $0.code.rawValue, "severity": $0.severity.label, "message": $0.message] }]
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        print(String(decoding: data, as: UTF8.self))
    } else {
        for album in result.albums.sorted(by: { ($1.severity, $0.displayName) < ($0.severity, $1.displayName) }) {
            let state = "[\(album.severity.label)]".padding(toLength: 12, withPad: " ", startingAt: 0)
            let details = album.diagnostics.map { "\($0.code.rawValue): \($0.message)" }.joined(separator: " ; ")
            print("\(state)\(relative(album.folder)) (\(album.tracks.count) track\(album.tracks.count == 1 ? "" : "s"))\(details.isEmpty ? "" : " — " + details)")
            for url in album.unreadable { print("            unreadable: \(url.lastPathComponent)") }
        }
    }
    exit(result.albums.contains { $0.severity == .blocking } ? 1 : 0)

case "fix":
    let all = flags.contains("--all")
    var plans: [CoverPlan] = []
    for album in Scanner.scan(root).albums {
        let wanted = album.severity >= .warning || (all && album.has(.coverNotCanonical))
        guard wanted else { continue }
        do {
            let plan = try Fixer.plan(for: album)
            if plan.needsManualCover { print("to complete by hand: \(relative(album.folder))") }
            if !plan.isEmpty { plans.append(plan) }
        } catch {
            print("FAILED  \(relative(album.folder)): \(error.localizedDescription)")
        }
    }
    for plan in plans {
        let size = plan.targetInfo.map { " → cover \($0.width)×\($0.height)" } ?? ""
        print("\(relative(plan.album.folder)): \(plan.tracksToWrite.count) file(s) to rewrite, \(plan.tracksToConvert.count) to convert, \(plan.renumbering.count) to renumber\(size)")
    }
    if flags.contains("--dry-run") { print("Dry run: nothing was written."); exit(0) }
    // Never through a link put in place of an album's folder since the scan.
    let report = Fixer.apply(plans, root: root)
    printReport(report)
    exit(report.failures.isEmpty ? 0 : 1)

case "import":
    let converter = Converter.locate()
    let plan = Importer.plan(inputs: Array(paths.dropFirst()), root: root, converterAvailable: converter != nil, ffmpeg: converter?.ffmpeg)
    for item in plan.items {
        print("\(item.source.lastPathComponent) → \(item.destinationFolder.lastPathComponent)/\(item.destinationName)\(item.needsConversion ? " (conversion)" : "")")
    }
    print("\(plan.items.count) file(s), \(plan.conversionCount) conversion(s), \(plan.newFolders.count) folder(s) created, \(plan.conflicts.count) already there, \(plan.ignoredCount) ignored")
    if !plan.unconvertible.isEmpty { print("\(plan.unconvertible.count) file(s) refused. \(Converter.installHint)") }
    if !plan.hasEnoughSpace { fail("Not enough space on the destination.") }
    if flags.contains("--dry-run") { print("Dry run: nothing was written."); exit(0) }
    let report = Importer.run(plan, converter: converter)
    printReport(report)
    exit(report.failures.isEmpty ? 0 : 1)

case "library":
    // Reads a library (never writes in it) and prints the albums it recognises.
    let indexFile = paths.count > 1 ? paths[1] : nil
    var known: [LibraryTrack] = []
    if let indexFile, let data = try? Data(contentsOf: indexFile) { known = (try? JSONDecoder().decode([LibraryTrack].self, from: data)) ?? [] }
    // `--quick` stops after eight minutes and keeps what was read; run again to go on.
    let deadline = flags.contains("--quick") ? Date(timeIntervalSinceNow: 480) : Date.distantFuture
    let refresh = LibraryIndex.refresh(folders: [root], known: known, covers: nil, ffmpeg: Converter.locate()?.ffmpeg, progress: { done, total in
        if done % 500 == 0 { FileHandle.standardError.write(Data("\(done)/\(total)\n".utf8)) }
    }, shouldContinue: { Date() < deadline })
    if let indexFile, let data = try? JSONEncoder().encode(refresh.tracks) { try data.write(to: indexFile) }
    let albums = LibraryGrouper.albums(from: refresh.tracks)
    for album in albums where !flags.contains("--check") || !album.isSure {
        let state = album.isSure ? "sure" : "to check"
        print("[\(state)] \(album.artist) — \(album.title) (\(album.year)) · \(album.tracks.count) tracks · \(relative(URL(fileURLWithPath: album.root)))\(album.reasons.isEmpty ? "" : " — " + album.reasons.joined(separator: " ; "))")
    }
    print("\(refresh.tracks.count) files, \(refresh.readCount) read, \(albums.count) albums, \(albums.filter { !$0.isSure }.count) to check, \(albums.filter(\.isCompilation).count) compilations")

default:
    fail(usage)
}
