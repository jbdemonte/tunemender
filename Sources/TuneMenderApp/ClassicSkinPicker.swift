import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

func isClassicSkinURL(_ url: URL) -> Bool {
    ["wsz", "msz", "zip"].contains(url.pathExtension.lowercased())
        || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
}

struct ClassicSkinTile: Identifiable {
    let id: String
    let name: String
    var item: ClassicSkinStore.Item?
}

extension Visual {
    var skinTiles: [ClassicSkinTile] {
        [ClassicSkinTile(id: "", name: L("TuneMender player")),
         ClassicSkinTile(id: Self.builtInClassicID, name: L("TuneMender Classic (built in)"))]
            + classicItems.map { ClassicSkinTile(id: $0.id, name: $0.name, item: $0) }
    }

    func chooseClassicSkins(mode: ClassicImportMode, refusal: ((String) -> Void)? = nil) {
        let panel = NSOpenPanel()
        panel.message = L("Classic skins (.wsz and .msz)")
        panel.allowedContentTypes = [.zip, UTType(filenameExtension: "wsz"), UTType(filenameExtension: "msz")].compactMap { $0 }
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importClassicSkins(panel.urls, mode: mode, refusal: refusal)
    }

    func chooseClassicPack() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.message = L("Import a skin pack…")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importClassicPack(url)
    }

    func confirmClassicPack(_ pack: ClassicSkinPack) -> Bool {
        let alert = NSAlert()
        alert.messageText = L("Import a skin pack…")
        var lines = pack.entries.map { item in
            item.name == item.originalName ? item.name : L("A skin named “%@” is already there.", item.originalName) + " → " + item.name
        }
        lines += pack.duplicates.map { L("Already there") + " · " + $0 }
        lines += pack.skipped.map { L("Skipped") + " · " + $0 }
        if pack.entries.isEmpty { lines.insert(L("This file could not be read as a Classic skin."), at: 0) }
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 190))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.string = lines.joined(separator: "\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        if !pack.entries.isEmpty { alert.addButton(withTitle: L("Import")) }
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn && !pack.entries.isEmpty
    }

    func confirmSkinRemoval(_ item: ClassicSkinStore.Item) {
        let alert = NSAlert()
        alert.messageText = L("Remove the skin “%@”?", item.name)
        alert.addButton(withTitle: L("Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn, let error = removeClassicSkin(item.id) {
            skinAlert(error)
        }
    }
}

// MARK: Player drops

extension FlyingPlayerController {
    var skinControlsDisabled: Bool { model.isBusy || isBlocked }

    func acceptSkinDrop(_ urls: [URL]) -> Bool {
        let skins = urls.filter(isClassicSkinURL)
        guard !skinControlsDisabled, !skins.isEmpty else { return false }
        visual.importClassicSkins(skins, mode: .useNow)
        return true
    }
}

/// A Classic window is its own destination. The native reader and picker host one behind SwiftUI.
class ClassicSkinDropView: NSView {
    private weak var destination: FlyingPlayerController?
    private let pointer = SkinPointer()
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        guard let controller = destination, let skin = controller.visual.loadedClassic, !skin.cursors.isEmpty else {
            pointer.stop()
            return
        }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .cursorUpdate, .mouseEnteredAndExited,
            .mouseMoved, .activeAlways], owner: pointer, userInfo: nil)
        pointerArea = area
        addTrackingArea(area)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        pointer.stop()
        super.viewWillMove(toWindow: newWindow)
    }

    func receiveSkins(_ controller: FlyingPlayerController) {
        destination = controller
        pointer.view = self
        pointer.controller = controller
        registerForDraggedTypes([.fileURL])
    }

    private func urls(_ sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                              options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard destination?.skinControlsDisabled == false, urls(sender).contains(where: isClassicSkinURL)
        else { return [] }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        destination?.acceptSkinDrop(urls(sender)) ?? false
    }
}

struct ClassicDropBackground: NSViewRepresentable {
    let controller: FlyingPlayerController

    func makeNSView(context: Context) -> ClassicSkinDropView {
        let view = ClassicSkinDropView()
        view.receiveSkins(controller)
        return view
    }

    func updateNSView(_ nsView: ClassicSkinDropView, context: Context) {}
}

// MARK: Editing

struct ClassicRenameAlert: ViewModifier {
    @ObservedObject var visual: Visual
    @Binding var item: ClassicSkinStore.Item?
    @State private var draft = ""
    @State private var error: String?
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .onChange(of: item, initial: true) { _, value in
                guard let value else { return }
                draft = value.name
                error = nil
                presented = true
            }
            .alert(L("Rename the skin…"), isPresented: $presented, presenting: item) { target in
                TextField(L("Name of the skin"), text: $draft)
                Button(L("Rename")) {
                    if let problem = visual.renameClassicSkin(target.id, to: draft) {
                        error = problem
                        DispatchQueue.main.async { presented = true }
                    } else { item = nil }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(visual.classicImporting)
                Button(L("Cancel"), role: .cancel) { item = nil }
            } message: { _ in
                if let error { Text(error) }
            }
    }
}

// MARK: Picker

final class ClassicPickerPanel: NSPanel {
    weak var owner: FlyingPlayerController?

    override func close() {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: "classicSkinPickerFrame")
        owner?.visual.classicPickerOpen = false
        owner?.skinPicker = nil
        contentView = nil
        super.close()
    }
}

struct ClassicSkinPicker: View {
    let controller: FlyingPlayerController
    @ObservedObject var visual: Visual
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var renaming: ClassicSkinStore.Item?
    @State private var report: ClassicSkinReported?

    var body: some View {
        let tiles = visual.skinTiles
        let words = tiles.count > 8 ? query.split(whereSeparator: \.isWhitespace) : []
        let disabled = controller.skinControlsDisabled
        VStack(spacing: 0) {
            if tiles.count > 8 {
                TextField(L("Search"), text: $query).textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 16).padding(.top, 12)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 16)],
                          spacing: 16) {
                    ForEach(tiles.filter { tile in
                        words.allSatisfy {
                            tile.name.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil
                        }
                    }) { tile in
                        SkinButton(tile: tile, visual: visual, rename: { renaming = tile.item },
                                   showReport: { showReport(tile) })
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                Button(L("Add a skin…")) { visual.chooseClassicSkins(mode: .useNow) }
                Spacer(minLength: 4)
                Button { visual.openClassicSettings() } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(L("Skins in the settings…")).fixedSize()
                        Image(systemName: "gearshape")
                    }
                }
                .help(L("Skins in the settings…"))
                .accessibilityLabel(L("Skins in the settings…"))
            }
            .buttonStyle(.pill)
            .padding(12)
        }
        .background(ClassicDropBackground(controller: controller))
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .overlay {
            if disabled {
                Color.clear.contentShape(Rectangle()).help(L("A job is running"))
            }
        }
        .modifier(ClassicRenameAlert(visual: visual, item: $renaming))
        .sheet(item: $report) { shown in
            ClassicSkinReportSheet(name: shown.name, report: shown.report, skinID: shown.skinID,
                                   inUse: ClassicSkinReportSheet.inUse(visual, skinID: shown.skinID),
                                   close: { report = nil })
        }
        .focusEffectDisabled()
    }

    private func showReport(_ tile: ClassicSkinTile) {
        let store = visual.classicStore
        Task {
            let result = await Task.detached {
                tile.item == nil ? ClassicSkin.builtIn.report : try? store.load(tile.id).report
            }.value
            guard let result else {
                visual.skinAlert(L("This file could not be read as a Classic skin."))
                return
            }
            report = ClassicSkinReported(name: tile.name, report: result, skinID: tile.item?.id)
        }
    }
}

private struct SkinButton: View {
    let tile: ClassicSkinTile
    @ObservedObject var visual: Visual
    let rename: () -> Void
    let showReport: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var thumbnail: CGImage?
    @State private var hovered = false

    var body: some View {
        let selected = visual.classicSkin == tile.id
        Button { visual.useClassicSkin(tile.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                Color.primary.opacity(0.08)
                    .aspectRatio(275 / 116, contentMode: .fit)
                    .overlay {
                        if tile.id.isEmpty {
                            Image(systemName: "play.rectangle").font(.system(size: 34)).foregroundStyle(.secondary)
                        } else if let thumbnail {
                            Image(decorative: thumbnail, scale: 1).resizable().interpolation(.high)
                        }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(selected ? Color.brand : .primary.opacity(0.15),
                                                   lineWidth: selected ? 3 : 1) }
                Text(tile.name).font(.headline).lineLimit(1).truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(enabled ? tile.name : L("A job is running"))
        .overlay(alignment: .topTrailing) {
            if hovered, let item = tile.item {
                HStack(spacing: 4) {
                    RoundIconButton(icon: "pencil", help: L("Rename"), side: 26, action: rename)
                    RoundIconButton(icon: "trash", help: L("Remove"), side: 26) { visual.confirmSkinRemoval(item) }
                }
                .disabled(visual.classicImporting)
                .padding(4).background(.regularMaterial, in: Capsule()).padding(6)
            }
        }
        .onHover { hovered = $0 }
        .contextMenu {
            Button(L("Use")) { visual.useClassicSkin(tile.id) }
            if let item = tile.item {
                Button(L("Rename…"), action: rename).disabled(visual.classicImporting)
                Button(L("Remove…"), role: .destructive) { visual.confirmSkinRemoval(item) }
                    .disabled(visual.classicImporting)
            }
            if !tile.id.isEmpty { Button(L("Skin report…"), action: showReport) }
        }
        .task(id: tile.id) {
            if !tile.id.isEmpty { thumbnail = await visual.classicThumbnail(tile.id) }
        }
    }
}
