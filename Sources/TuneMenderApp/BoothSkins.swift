import SwiftUI
import AppKit
import TuneMenderCore

/// The one folder of skins the booth reads: the three drawn in code, then every file of the folder.
/// The supplied skins are installed there at launch under a ledger, so that the user finds everything
/// in one place. A file that cannot be read stays in the list with what is wrong with it, and cannot
/// be chosen.
@MainActor
final class BoothSkins: ObservableObject {
    static let shared = BoothSkins()

    /// A skin of the folder: one that can be chosen, or one that is shown with its error.
    struct Item: Identifiable {
        /// The file name without its extension: what a skin is named by.
        let id: String
        let name: String
        let url: URL
        let skin: BoothSkin?
        let error: String?
        /// What the file says that this version cannot draw or does not understand.
        var warnings: [String] = []
    }

    @Published private(set) var items: [Item] = []
    /// What went wrong away from a file: an import that could not be written, a file not moved to the Trash.
    @Published private(set) var notice: String?

    static var folder: URL { LibraryIndex.supportDirectory.appendingPathComponent("Skins", isDirectory: true) }
    /// What the application last installed in the folder, by file name.
    static var ledger: URL { LibraryIndex.supportDirectory.appendingPathComponent("supplied-skins.json") }
    /// The skins supplied with the application: in the Resources of the bundle; or, run from the
    /// repository with `swift run`, in its `Skins/` folder. Only the source of the install: the
    /// application never lists this folder.
    static var shippedFolder: URL? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Skins", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        let near = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Skins", isDirectory: true)
        if FileManager.default.fileExists(atPath: near.path) { return near }
        return Bundle.main.resourceURL?.appendingPathComponent("Skins", isDirectory: true)
    }

    private var signature = ""
    private var watcher: Timer?
    private var watchers = 0

    private init() {
        // Before the first list is built: what the application supplies is in the folder.
        Self.installSupplied()
        reload(force: true)
    }

    // MARK: Reading

    /// The skins that can be chosen, in the order of the Look page: the three drawn in code, then
    /// the readable files of the folder in the order of their names.
    var skins: [BoothSkin] { BoothSkin.all + items.compactMap(\.skin) }

    /// The skin a chosen identifier draws: a file of the folder, one drawn in code, or Night club
    /// when that file has gone. "file:<name>", saved by an older version, still names <name>.
    func resolved(_ id: String) -> BoothSkin {
        let name = SkinFile.chosenID(id)
        if let file = items.first(where: { $0.id == name })?.skin { return file }
        if let skin = BoothSkin.all.first(where: { $0.id == name }) { return skin }
        return BoothSkin.night
    }

    /// Reads the folder again when a file of it changed. `force` is for the window that opens.
    func reload(force: Bool = false) {
        let mark = Self.mark(of: Self.folder)
        guard force || mark != signature || items.isEmpty else { return }
        signature = mark
        // The patterns of a texture are rendered once: a skin that arrives changes the materials,
        // never the tiles of a surface.
        BoothTextureCache.shared.clear()

        let found = SkinFile.load(in: Self.folder)
        let urls = Self.fileURLs(in: Self.folder)
        let byID = Dictionary(found.skins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var made: [String: BoothSkin] = [:]
        // A base of the folder is made first, so that a chain of files resolves as it was checked.
        func make(_ skin: SkinFile, seen: Set<String> = []) -> BoothSkin {
            if let done = made[skin.id] { return done }
            var base = BoothSkin.night
            if let id = skin.basedOn {
                if let drawn = BoothSkin.all.first(where: { $0.id == id }) {
                    base = drawn
                } else if let file = byID[id], !seen.contains(id) {
                    base = make(file, seen: seen.union([skin.id]))
                }
            }
            let result = BoothSkin(id: skin.id, name: skin.name, file: skin, basedOn: base)
            made[skin.id] = result
            return result
        }

        var items: [Item] = []
        for skin in found.skins {
            let url = urls[skin.id] ?? Self.folder.appendingPathComponent(skin.id + "." + SkinFile.fileExtension)
            items.append(Item(id: skin.id, name: skin.name, url: url, skin: make(skin), error: nil,
                              warnings: skin.warnings))
        }
        for failure in found.failures {
            let stem = failure.url.deletingPathExtension().lastPathComponent
            items.append(Item(id: stem, name: stem, url: failure.url, skin: nil, error: failure.message))
        }
        self.items = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Watches the folder while the booth is shown: a file saved in it changes the booth.
    func watch() {
        watchers += 1
        guard watchers == 1 else { return }
        reload(force: true)
        watcher = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func unwatch() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        watcher?.invalidate()
        watcher = nil
    }

    // MARK: Supplied files

    /// Installs what the application supplies into the folder, once, before the first list is built.
    private static func installSupplied() {
        guard let source = shippedFolder else { return }
        let outcome = SuppliedFiles.install(from: source, into: folder, ledger: ledger,
                                            fileExtension: SkinFile.fileExtension)
        for failure in outcome.failures { NSLog("TuneMender: %@", failure.message) }
    }

    /// The supplied files whose copy in the folder the user changed.
    func changedSupplied() -> [String] {
        guard let source = Self.shippedFolder else { return [] }
        return SuppliedFiles.changed(from: source, in: Self.folder, fileExtension: SkinFile.fileExtension)
    }

    /// Puts the supplied files back. `replacingChanged` writes over the files the user changed;
    /// without it, only the missing ones come back.
    func restore(replacingChanged: Bool) {
        guard let source = Self.shippedFolder else { return }
        let outcome = SuppliedFiles.restore(from: source, into: Self.folder, ledger: Self.ledger,
                                            fileExtension: SkinFile.fileExtension,
                                            replacingChanged: replacingChanged)
        for failure in outcome.failures { NSLog("TuneMender: %@", failure.message) }
        reload(force: true)
    }

    // MARK: Files

    static func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    func showInFinder(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// Writes a complete file under "<name> copy", and answers the identifier to choose.
    @discardableResult
    func duplicate(_ skin: BoothSkin) -> String? {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        notice = nil
        let wanted = "\(skin.name) \(L("copy"))"
        var name = wanted
        var stem = Self.stem(name)
        var number = 2
        while FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent(stem + "." + SkinFile.fileExtension).path) {
            name = "\(wanted) \(number)"
            stem = Self.stem(name)
            number += 1
        }
        let file = skin.file(named: name, id: stem)
        do {
            try file.encoded().write(to: Self.folder.appendingPathComponent(stem + "." + SkinFile.fileExtension), options: .atomic)
            reload(force: true)
            return stem
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    enum ImportResult {
        case added(String), replaced(String), alreadyThere(String), cancelled, failed(String)

        var message: String? {
            switch self {
            case .added(let id): return L("Skin added: %@", id)
            case .replaced(let id): return L("Skin replaced: %@", id)
            case .alreadyThere(let id): return L("A skin named “%@” is already there.", id)
            case .failed(let reason): return reason
            case .cancelled: return nil
            }
        }

        var kind: ReportSheet.Kind {
            if case .failed = self { return .warning }
            return .success
        }
    }

    func importFile(_ source: URL) -> ImportResult {
        let result: ImportResult
        do {
            result = try install(source)
        } catch let failure as SkinFile.Failure {
            result = .failed(failure.message)
        } catch {
            result = .failed(error.localizedDescription)
        }
        notice = result.message
        return result
    }

    private func install(_ source: URL) throws -> ImportResult {
        let fm = FileManager.default
        guard source.pathExtension.lowercased() == SkinFile.fileExtension else { return .failed(L("This is not a skin file.")) }
        try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var destination = Self.folder.appendingPathComponent(source.lastPathComponent)
        let replacing = fm.fileExists(atPath: destination.path)
        if replacing {
            let existing = try destination.resourceValues(forKeys: [.nameKey, .isRegularFileKey, .isSymbolicLinkKey, .fileResourceIdentifierKey])
            guard existing.isRegularFile == true, existing.isSymbolicLink != true else { return .failed(L("This is not a skin file.")) }
            // Even on a case-insensitive volume a base skin's id is case-sensitive.
            if let name = existing.name { destination = Self.folder.appendingPathComponent(name) }
            if let identifier = existing.fileResourceIdentifier,
               identifier.isEqual(try source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) {
                return .alreadyThere(destination.deletingPathExtension().lastPathComponent)
            }
        }
        let id = destination.deletingPathExtension().lastPathComponent
        let input = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard input.isRegularFile == true else { return .failed(L("This is not a skin file.")) }
        guard (input.fileSize ?? 0) <= SkinFile.heaviestFile else { return .failed(L("The file is too large (at most 256 KB).")) }
        let data = try Data(contentsOf: source)
        try SkinFile.validateImport(data, at: destination)
        if replacing {
            let previous = try destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            let alert = NSAlert()
            alert.messageText = L("Replace “%@”?", source.lastPathComponent)
            alert.informativeText = L("A skin of the same name is already in the folder.")
            alert.addButton(withTitle: L("Replace"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return .cancelled }
            // The folder may have changed while the question was up.
            let now = try URL(fileURLWithPath: destination.path).resourceValues(
                forKeys: [.fileResourceIdentifierKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard now.isRegularFile == true, now.isSymbolicLink != true,
                  previous?.isEqual(now.fileResourceIdentifier) == true else { throw CocoaError(.fileWriteUnknown) }
            try SkinFile.validateImport(data, at: destination)
        }

        let temp = Self.folder.appendingPathComponent(".import-\(UUID())")
        let backup = Self.folder.appendingPathComponent(".backup-\(UUID())")
        defer { try? fm.removeItem(at: temp) }
        try data.write(to: temp, options: .withoutOverwriting)
        if replacing {
            do { try fm.copyItem(at: destination, to: backup) }
            catch { try? fm.removeItem(at: backup); throw error }
        }
        var installed = false
        do {
            if replacing { _ = try fm.replaceItemAt(destination, withItemAt: temp) }
            else { try fm.moveItem(at: temp, to: destination) }
            installed = true
            reload(force: true)
            #if DEBUG
            if failCheck { failCheck = false; throw CocoaError(.fileReadCorruptFile) }
            #endif
            let item = items.first { $0.id == id }
            guard item?.skin != nil else {
                throw SkinFile.Failure(url: destination, message: item?.error ?? L("The file cannot be read."))
            }
        } catch {
            defer { reload(force: true) }
            if replacing {
                do { try restoreBackup(backup, to: destination) }
                catch { return .failed(L("Your previous skin is kept here: %@", backup.path)) }
            } else if installed {
                let reason = (error as? SkinFile.Failure)?.message ?? error.localizedDescription
                do { try fm.removeItem(at: destination) }
                catch let cleanup {
                    // Get the failed import out of the list and retry cleanup in defer.
                    do { try fm.moveItem(at: destination, to: temp) }
                    catch {
                        let left = L("Could not remove the rejected skin: %@", destination.path)
                        return .failed([left, reason, cleanup.localizedDescription].joined(separator: "\n"))
                    }
                }
            }
            throw error
        }
        // A cleanup error cannot invalidate an installation that passed reload.
        if replacing { try? fm.removeItem(at: backup) }
        return replacing ? .replaced(id) : .added(id)
    }

    #if DEBUG
    private var failCheck = ["1", "true", "YES"].contains(OpenJournal.setting("FailSkinCheck", "FAIL_SKIN_CHECK"))
    private var failRestore = OpenJournal.setting("FailSkinRestore", "FAIL_SKIN_RESTORE")
    #endif

    /// A failed replace may consume its source. Only give it a copy, and keep the original
    /// backup until the bytes at the destination have been checked.
    private func restoreBackup(_ backup: URL, to destination: URL) throws {
        let fm = FileManager.default
        let copy = Self.folder.appendingPathComponent(".restore-\(UUID())")
        defer { try? fm.removeItem(at: copy) }
        try fm.copyItem(at: backup, to: copy)
        #if DEBUG
        let failure = failRestore
        failRestore = nil
        if let failure, !["check", "0", "false", "NO"].contains(failure) { throw CocoaError(.fileWriteUnknown) }
        #endif
        if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: copy) }
        else { try fm.moveItem(at: copy, to: destination) }
        #if DEBUG
        if failure == "check" { throw CocoaError(.fileReadCorruptFile) }
        #endif
        guard fm.contentsEqual(atPath: destination.path, andPath: backup.path) else { throw CocoaError(.fileReadCorruptFile) }
        try fm.removeItem(at: backup)
    }

    /// Takes a skin of the folder away, after confirmation. True when it was moved to the Trash.
    func delete(_ item: Item) -> Bool {
        notice = nil
        let alert = NSAlert()
        alert.messageText = L("Delete “%@”?", item.name)
        alert.informativeText = L("Its file goes to the Trash.")
        alert.addButton(withTitle: L("Delete"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            reload(force: true)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    private static func stem(_ name: String) -> String {
        let plain = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? "Skin" : plain
    }

    /// A signature of the folder, to notice a file saved, added or removed.
    private static func mark(of folder: URL) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return files.filter { $0.pathExtension.lowercased() == SkinFile.fileExtension && !$0.lastPathComponent.hasPrefix(".") }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                return "\(url.path)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
            }.sorted().joined(separator: "\n")
    }

    /// The files of the folder by the name a skin id uses (its file name without its extension).
    private static func fileURLs(in folder: URL) -> [String: URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var urls: [String: URL] = [:]
        for url in files where url.pathExtension.lowercased() == SkinFile.fileExtension && !url.lastPathComponent.hasPrefix(".") {
            urls[url.deletingPathExtension().lastPathComponent] = url
        }
        return urls
    }
}

// MARK: - A skin written as a file

extension BoothSkin {
    /// Every value of this skin, as a file holds them. What Duplicate writes.
    func file(named name: String? = nil, id: String = "") -> SkinFile {
        var file = SkinFile(id: id, name: name ?? self.name)
        // A duplicate is a complete file, written for this version, with everything it draws.
        file.schemaVersion = 2
        file.metadata = metadata
        file.styles = styles
        file.backdrop = backdrop.map(\.skinColor)
        file.plate = plate.map(\.skinColor)
        file.edge = edge.skinColor
        file.corner = Double(corner)
        file.text = text.skinColor
        file.dim = dim.skinColor
        file.deckA = deckA.skinColor
        file.deckB = deckB.skinColor
        file.accent = accent.skinColor
        file.knob = knob.map(\.skinColor)
        file.knobMark = knobMark.skinColor
        file.cap = cap.map(\.skinColor)
        file.slot = slot.skinColor
        file.buttonFace = buttonFace.skinColor
        file.screen = screen.skinColor
        file.screenText = screenText.skinColor
        file.disc = disc.map(\.skinColor)
        file.groove = groove.skinColor
        file.metal = metal.map(\.skinColor)
        file.waveLow = waveLow.skinColor
        file.waveMid = waveMid.skinColor
        file.waveHigh = waveHigh.skinColor
        file.font = SkinFile.FontDesign.from(design)
        file.glow = glow
        file.screws = screws
        file.scheme = scheme == .dark ? .dark : .light
        file.buttonStyle = buttonStyle
        file.buttonCorner = Double(padCorner)
        file.knobStyle = knobStyle
        file.faderStyle = faderStyle
        file.platterStyle = platterStyle
        file.controlScale = Double(controlScale)
        file.labelSize = Double(labelSize)
        file.layout = SkinFile.Layout(mixer: mixerPlacement, waves: wavesPlacement, platter: platterPlacement,
                                      deckOrder: orderedDeckRows, lower: lowerPlacement)
        return file
    }
}

private extension Color {
    /// The colour as a skin writes it. Colours of the interface are all in sRGB.
    var skinColor: SkinColor {
        let colour = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return SkinColor(red: Double(colour.redComponent), green: Double(colour.greenComponent),
                         blue: Double(colour.blueComponent), alpha: Double(colour.alphaComponent))
    }
}

extension SkinFile.FontDesign {
    static func from(_ design: Font.Design) -> SkinFile.FontDesign {
        if design == .rounded { return .rounded }
        if design == .monospaced { return .monospaced }
        if design == .serif { return .serif }
        return .standard
    }
}
