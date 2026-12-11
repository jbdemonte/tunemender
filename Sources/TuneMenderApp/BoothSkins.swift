import SwiftUI
import AppKit
import TuneMenderCore

/// The skins of the folder, built beside the six of the application, read again when a file
/// changes. A file that cannot be read stays in the list with what is wrong with it, and cannot
/// be chosen.
@MainActor
final class BoothSkins: ObservableObject {
    static let shared = BoothSkins()

    /// A skin of the folder: one that can be chosen, or one that is shown with its error.
    struct Item: Identifiable {
        /// "file:<name>", as the booth keeps the chosen skin.
        let id: String
        let name: String
        let url: URL
        let skin: BoothSkin?
        let error: String?
    }

    @Published private(set) var items: [Item] = []
    /// What went wrong away from a file: an import that could not be written, a file not moved to the Trash.
    @Published private(set) var notice: String?

    static var folder: URL { LibraryIndex.supportDirectory.appendingPathComponent("Skins", isDirectory: true) }

    private var signature = ""
    private var watcher: Timer?
    private var watchers = 0

    private init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        reload(force: true)
    }

    // MARK: Reading

    /// The skins that can be chosen: the six built in, then those of the folder in the order of their names.
    var skins: [BoothSkin] { BoothSkin.all + items.compactMap(\.skin) }
    var failures: [Item] { items.filter { $0.error != nil } }

    /// The skin a chosen identifier draws: a built-in one, a file of the folder, or Night club when
    /// that file has gone.
    func resolved(_ id: String) -> BoothSkin {
        if let file = items.first(where: { $0.id == id })?.skin { return file }
        if BoothSkin.all.contains(where: { $0.id == id }) { return BoothSkin.named(id) }
        return .night
    }

    func isChosen(_ id: String) -> Bool { resolved(id).id == id || BoothSkin.all.contains { $0.id == id } }

    /// Reads the folder again when a file of it changed. `force` is for the window that opens.
    func reload(force: Bool = false) {
        let files = ((try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == SkinFile.fileExtension && !$0.lastPathComponent.hasPrefix(".") }
        let mark = files.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(url.path)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
        }.sorted().joined(separator: "\n")
        guard force || mark != signature || items.isEmpty else { return }
        signature = mark

        let found = SkinFile.load(in: Self.folder)
        var items: [Item] = []
        for file in found.skins {
            let url = Self.folder.appendingPathComponent(file.id + "." + SkinFile.fileExtension)
            let base = BoothSkin.named(file.baseID)
            items.append(Item(id: "file:" + file.id, name: file.name, url: url,
                              skin: BoothSkin(id: "file:" + file.id, name: file.name, file: file, basedOn: base),
                              error: nil))
        }
        for failure in found.failures {
            let stem = failure.url.deletingPathExtension().lastPathComponent
            items.append(Item(id: "file:" + stem, name: stem, url: failure.url, skin: nil, error: failure.message))
        }
        self.items = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Watches the folder while the booth is shown: a file saved beside it changes the booth.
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
            return "file:" + stem
        } catch {
            notice = error.localizedDescription
            return nil
        }
    }

    /// Copies a .tmskin into the folder. A file of the same name is replaced after confirmation.
    @discardableResult
    func importFile(_ source: URL) -> String? {
        guard source.pathExtension.lowercased() == SkinFile.fileExtension else {
            notice = L("This is not a skin file.")
            return nil
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        notice = nil
        let destination = Self.folder.appendingPathComponent(source.lastPathComponent)
        if source.standardizedFileURL != destination.standardizedFileURL, FileManager.default.fileExists(atPath: destination.path) {
            let alert = NSAlert()
            alert.messageText = L("Replace “%@”?", source.lastPathComponent)
            alert.informativeText = L("A skin of the same name is already in the folder.")
            alert.addButton(withTitle: L("Replace"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path), source.standardizedFileURL != destination.standardizedFileURL {
                try FileManager.default.removeItem(at: destination)
            }
            if source.standardizedFileURL != destination.standardizedFileURL {
                try FileManager.default.copyItem(at: source, to: destination)
            }
            reload(force: true)
            return "file:" + source.deletingPathExtension().lastPathComponent
        } catch {
            notice = error.localizedDescription
            return nil
        }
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
}

// MARK: - A skin written as a file

extension BoothSkin {
    /// Every value of this skin, as a file holds them. What Duplicate writes.
    func file(named name: String? = nil, id: String = "") -> SkinFile {
        var file = SkinFile(id: id, name: name ?? self.name)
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
