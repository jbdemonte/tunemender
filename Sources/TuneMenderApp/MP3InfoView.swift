import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

/// The File Info window. One at a time; asking for another file brings the same window forward.
@MainActor
enum MP3InfoWindow {
    private static var controller: MP3InfoWindowController?
    static var writing: Bool { controller?.writing == true }

    static func show(_ track: Track, player: Player, changed: @escaping (URL) -> Void) {
        if let controller {
            controller.present(track, player: player, changed: changed)
            return
        }
        let created = MP3InfoWindowController(track: track, player: player, changed: changed)
        controller = created
        created.onClose = { [weak created] in
            guard let created, controller === created else { return }
            controller = nil
        }
        created.present()
    }
}

@MainActor
final class MP3InfoWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: MP3InfoModel
    var writing: Bool { model.busy }
    var onClose: (@MainActor () -> Void)?

    init(track: Track, player: Player, changed: @escaping (URL) -> Void) {
        model = MP3InfoModel(track: track, player: player, changed: changed)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 700),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = L("File Info")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 780, height: 560)
        window.contentView = NSHostingView(rootView: MP3InfoView(model: model))
        window.center()
    }

    func present(_ track: Track, player: Player, changed: @escaping (URL) -> Void) {
        let same = model.track.id == track.id
        // A write is finishing on this file: its answer must not be replaced by a read of another.
        if model.busy, !same { present(); return }
        model.player = player
        model.changed = changed
        if !same { model.replace(track) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.busy else { return true }
        model.cancelWork()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        model.cancelWork()
        // The window finishes closing before its owner goes: AppKit still holds it during this call.
        let close = onClose
        onClose = nil
        DispatchQueue.main.async { MainActor.assumeIsolated { close?() } }
    }
}

/// One file being shown. The original is read on opening and only written after the window asks.
@MainActor
final class MP3InfoModel: ObservableObject {
    enum Mode: Equatable {
        case readOnly
        case original
        case copy(URL)

        var isEditing: Bool { self != .readOnly }
    }

    @Published private(set) var track: Track
    @Published private(set) var snapshot: MP3InfoSnapshot?
    @Published private(set) var mode: Mode = .readOnly
    @Published private(set) var receipt: MP3InfoReceipt?
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published private(set) var busy = false
    @Published private(set) var warnings: [String] = []
    @Published var askEditOriginal = false
    @Published var askWriteOriginal = false
    @Published var id3v1: [MP3InfoField: String] = [:]
    @Published var id3v2: [MP3InfoField: String] = [:]
    weak var player: Player?
    var changed: (URL) -> Void
    private var cancelFlag: CancelFlag?
    private var generation = 0

    init(track: Track, player: Player, changed: @escaping (URL) -> Void) {
        self.track = track
        self.player = player
        self.changed = changed
        load()
    }

    // MARK: Reading

    func replace(_ track: Track) {
        cancelWork()
        busy = false
        cancelFlag = nil
        generation += 1
        self.track = track
        receipt = nil
        mode = .readOnly
        load()
    }

    func load() {
        generation += 1
        error = nil
        notice = nil
        receipt = nil
        mode = .readOnly
        snapshot = nil
        let expected = generation, item = track
        Task { [weak self] in
            let result = await Task.detached { Result { try MP3Info.read(item) } }.value
            guard let self, self.generation == expected else { return }
            switch result {
            case .success(let read):
                self.snapshot = read
                self.resetDrafts(read)
                self.warnings = []
            case .failure(let failure):
                self.error = failure.localizedDescription
            }
        }
    }

    private func resetDrafts(_ snapshot: MP3InfoSnapshot) {
        id3v1 = snapshot.id3v1
        id3v2 = snapshot.id3v2
    }

    func reload() {
        guard !busy else { return }
        load()
    }

    // MARK: Values

    var isPlaying: Bool {
        player?.inUse(track.url) ?? true
    }

    /// Check again immediately before replacement if playback began during verification.
    private func permission(_ flag: CancelFlag) -> @Sendable () -> Bool {
        { [weak self] in
            guard !flag.isCancelled else { return false }
            return DispatchQueue.main.sync { self?.isPlaying == false }
        }
    }

    var editBlock: MP3InfoError? { snapshot?.editBlock(isPlaying: isPlaying) }

    var canEditOriginal: Bool { snapshot != nil && editBlock == nil && !busy }

    var isEditing: Bool { mode.isEditing }

    var copyDestination: URL? {
        if case .copy(let url) = mode { return url }
        return nil
    }

    func binding(_ field: MP3InfoField, _ version: MP3InfoVersion) -> Binding<String> {
        Binding(get: { [weak self] in
            guard let self else { return "" }
            return version == .id3v1 ? self.id3v1[field, default: ""] : self.id3v2[field, default: ""]
        }, set: { [weak self] value in
            guard let self else { return }
            if version == .id3v1 { self.id3v1[field] = value } else { self.id3v2[field] = value }
            self.refreshWarnings()
        })
    }

    func value(_ field: MP3InfoField, _ version: MP3InfoVersion) -> String {
        version == .id3v1 ? id3v1[field, default: ""] : id3v2[field, default: ""]
    }

    func copy(_ field: MP3InfoField, from source: MP3InfoVersion, to target: MP3InfoVersion) {
        guard isEditing, target != .id3v1 || field.supportedByID3v1 else { return }
        let value = self.value(field, source)
        if target == .id3v1 { id3v1[field] = value } else { id3v2[field] = value }
        refreshWarnings()
    }

    var edit: MP3InfoEdit {
        guard let snapshot else { return MP3InfoEdit() }
        var v1: [MP3InfoField: String] = [:]
        var v2: [MP3InfoField: String] = [:]
        for field in MP3InfoField.allCases {
            if field.supportedByID3v1, let value = id3v1[field], value != snapshot.value(field, in: .id3v1) {
                v1[field] = value
            }
            if let value = id3v2[field], value != snapshot.value(field, in: .id3v2) {
                v2[field] = value
            }
        }
        return MP3InfoEdit(id3v1: v1, id3v2: v2)
    }

    var differences: [MP3InfoDifference] {
        snapshot.map { MP3Info.differences(of: edit, in: $0) } ?? []
    }

    private func refreshWarnings() {
        warnings = snapshot.map { MP3Info.warnings(for: edit, in: $0) } ?? []
    }

    // MARK: Choosing what to write

    func chooseCopy() {
        guard !busy, let snapshot else { return }
        let panel = NSSavePanel()
        panel.title = L("Save a Copy")
        panel.prompt = L("Save a Copy")
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.mp3]
        let stem = snapshot.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = stem + " " + L("copy") + ".mp3"
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let url = picked.pathExtension.lowercased() == "mp3" ? picked : picked.appendingPathExtension("mp3")
        guard !FileManager.default.fileExists(atPath: url.path) else {
            error = MP3InfoError.destination.localizedDescription
            return
        }
        mode = .copy(url)
        error = nil
        notice = nil
        refreshWarnings()
    }

    func confirmEditOriginal() {
        guard canEditOriginal else { return }
        mode = .original
        notice = L("Changing the tags of the original file. Nothing is written until you confirm.")
        error = nil
        refreshWarnings()
    }

    func cancelEditing() {
        guard !busy else { return }
        mode = .readOnly
        error = nil
        notice = nil
        warnings = []
        if let snapshot { resetDrafts(snapshot) }
    }

    /// An edit of the original is asked once more, with the file and fields, before it runs.
    func requestWrite() {
        guard !busy, snapshot != nil else { return }
        guard !edit.isEmpty else { error = MP3InfoError.noChanges.localizedDescription; return }
        switch mode {
        case .original: askWriteOriginal = true
        case .copy: performCopy()
        case .readOnly: break
        }
    }

    var writeSummary: String {
        var parts = [L("File: %@", track.url.path)]
        let changed = differences.map(\.line)
        if !changed.isEmpty { parts.append(changed.joined(separator: "\n")) }
        let cautions = warnings
        if !cautions.isEmpty { parts.append(cautions.joined(separator: "\n")) }
        parts.append(L("A full backup is kept on this Mac; Undo is offered once the tags are written."))
        return parts.joined(separator: "\n\n")
    }

    var editOriginalSummary: String {
        L("Changes are written to this file itself.\n\n%@\n\nA full backup is kept on this Mac and Undo is offered after saving.", track.url.path)
    }

    // MARK: Writing

    func performWriteOriginal() {
        guard let snapshot, !busy else { return }
        let edit = self.edit
        guard !edit.isEmpty else { error = MP3InfoError.noChanges.localizedDescription; return }
        let flag = CancelFlag()
        let options = MP3InfoWriteOptions(isPlaying: isPlaying, shouldContinue: permission(flag))
        cancelFlag = flag
        let generation = generation
        busy = true
        error = nil
        notice = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try MP3Info.writeOriginal(edit, snapshot: snapshot, options: options) }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.busy = false
                self.cancelFlag = nil
                switch result {
                case .success(let receipt):
                    self.snapshot = receipt.after
                    self.resetDrafts(receipt.after)
                    self.receipt = receipt
                    self.mode = .readOnly
                    self.warnings = []
                    self.notice = L("Tags written. A full backup is kept on this Mac.")
                    self.changed(receipt.url)
                case .failure(let failure):
                    self.error = failure.localizedDescription
                }
            }
        }
    }

    private func performCopy() {
        guard let snapshot, case .copy(let destination) = mode, !busy else { return }
        let edit = self.edit
        guard !edit.isEmpty else { error = MP3InfoError.noChanges.localizedDescription; return }
        let flag = CancelFlag()
        let options = MP3InfoWriteOptions(shouldContinue: { !flag.isCancelled })
        cancelFlag = flag
        let generation = generation
        busy = true
        error = nil
        notice = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try MP3Info.saveCopy(edit, snapshot: snapshot, to: destination, options: options) }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.busy = false
                self.cancelFlag = nil
                switch result {
                case .success:
                    self.mode = .readOnly
                    self.notice = L("Copy written to “%@”. The original file was not changed.", destination.path)
                    if let snapshot = self.snapshot { self.resetDrafts(snapshot) }
                    self.warnings = []
                case .failure(let failure):
                    self.error = failure.localizedDescription
                }
            }
        }
    }

    func cancelWork() {
        cancelFlag?.cancel()
    }

    func undo() {
        guard let receipt, !busy, receipt.backup != nil else { return }
        let playing = isPlaying
        let flag = CancelFlag()
        let check = permission(flag)
        cancelFlag = flag
        let generation = generation
        busy = true
        error = nil
        notice = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try MP3Info.undo(receipt, isPlaying: playing, shouldContinue: check) }
            await MainActor.run { [weak self] in
                guard let self, self.generation == generation else { return }
                self.busy = false
                self.cancelFlag = nil
                switch result {
                case .success(let restored):
                    self.snapshot = restored
                    self.resetDrafts(restored)
                    self.receipt = nil
                    self.notice = L("The tags from before the write are back.")
                    self.changed(restored.url)
                case .failure(let failure):
                    self.error = failure.localizedDescription
                }
            }
        }
    }
}

struct MP3InfoView: View {
    @ObservedObject var model: MP3InfoModel

    private var snapshot: MP3InfoSnapshot? { model.snapshot }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    head
                    if let error = model.error {
                        Notice(symbol: "exclamationmark.triangle.fill", tint: .orange, text: error)
                    }
                    if let notice = model.notice {
                        Notice(symbol: "checkmark.circle.fill", tint: .green, text: notice)
                    }
                    if let snapshot {
                        if let blocked = model.editBlock, !model.isEditing {
                            Notice(symbol: "lock", tint: .secondary, text: blocked.localizedDescription)
                        }
                        properties(snapshot)
                        tags(snapshot)
                        pictures(snapshot)
                        if model.isEditing, !model.differences.isEmpty { changes }
                        if model.isEditing, !model.warnings.isEmpty { warningList }
                        if model.isEditing || model.receipt != nil {
                            Text(L("MP3 audio is lossy. Saving rewrites only the tags: the audio is not encoded again."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else if model.error == nil {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(minWidth: 780, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.objectWillChange.send()
        }
        .alert(L("Edit the original file?"), isPresented: $model.askEditOriginal) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Edit Original"), role: .destructive) { model.confirmEditOriginal() }
        } message: {
            Text(model.editOriginalSummary)
        }
        .alert(L("Write the changes?"), isPresented: $model.askWriteOriginal) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Write Changes"), role: .destructive) { model.performWriteOriginal() }
        } message: {
            Text(model.writeSummary)
        }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.track.title.isEmpty ? model.track.url.deletingPathExtension().lastPathComponent : model.track.title)
                    .font(.title2.bold()).lineLimit(1)
                Text(model.track.url.path).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if model.isEditing {
                Label(model.copyDestination == nil ? L("Editing the original") : L("Editing a copy"),
                      systemImage: model.copyDestination == nil ? "pencil" : "doc.on.doc")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(model.copyDestination == nil ? Color.orange : Color.brand)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background((model.copyDestination == nil ? Color.orange : Color.brand).opacity(0.14), in: Capsule())
            }
        }
    }

    private func properties(_ snapshot: MP3InfoSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("File")).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 5) {
                property(L("Format"), snapshot.isMP3
                         ? (snapshot.isLink ? L("MP3, reached through a link") : snapshot.isLocal ? L("MP3, local file") : L("MP3, remote file"))
                         : L("Not an MP3: tags are shown read-only"))
                property(L("Size"), ByteCountFormatter.string(fromByteCount: snapshot.fileSize, countStyle: .file))
                property(L("Duration"), Self.duration(snapshot.lengthMilliseconds))
                property(L("Bitrate"), snapshot.bitrate > 0 ? L("%@ kbit/s", "\(snapshot.bitrate)") : L("unknown"))
                property(L("Sample rate"), snapshot.sampleRate > 0 ? L("%@ Hz", "\(snapshot.sampleRate)") : L("unknown"))
                property(L("ID3v2"), snapshot.id3v2Version > 0 ? "ID3v2." + "\(snapshot.id3v2Version)" : L("absent"))
                property(L("Modified"), snapshot.modified.map(Self.date) ?? L("unknown"))
                property(L("Pictures"), snapshot.pictures.isEmpty ? L("none") : "\(snapshot.pictures.count)")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    @ViewBuilder private func property(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            Text(value).textSelection(.enabled)
        }
    }

    private func tags(_ snapshot: MP3InfoSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(L("Tags")).font(.headline)
                Spacer(minLength: 0)
                Text(L("Default read-only. Choose Save a Copy or Edit Original below."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                tagHeader(snapshot)
                Divider()
                ForEach(Array(MP3InfoField.allCases.enumerated()), id: \.element.id) { index, field in
                    if index > 0 { Divider().padding(.leading, 12) }
                    tagRow(field, snapshot)
                }
            }
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(model.isEditing ? (model.copyDestination == nil ? Color.orange : Color.brand).opacity(0.5) : .clear, lineWidth: 1)
            }
            if !snapshot.frames.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(snapshot.frames) { frame in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(frame.frameID.isEmpty ? "----" : frame.frameID)
                                    .font(.system(.caption, design: .monospaced)).foregroundStyle(Color.brand)
                                    .frame(width: 54, alignment: .leading)
                                Text(frame.text.isEmpty ? L("binary or unknown frame") : frame.text)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(L("ID3v2 frames (%@)", "\(snapshot.frames.count)"))
                }
                .font(.callout)
                Text(L("Frames File Info does not show are kept exactly as they are when tags are saved."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func tagHeader(_ snapshot: MP3InfoSnapshot) -> some View {
        HStack(spacing: 8) {
            Text("").frame(width: 106)
            versionHeader(.id3v1, snapshot)
            Text("").frame(width: 24)
            versionHeader(.id3v2, snapshot)
            Text("").frame(width: 24)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func versionHeader(_ version: MP3InfoVersion, _ snapshot: MP3InfoSnapshot) -> some View {
        HStack(spacing: 7) {
            Text(version == .id3v1 ? "ID3v1" : (snapshot.id3v2Version > 0 ? "ID3v2.\(snapshot.id3v2Version)" : "ID3v2"))
                .font(.callout.weight(.semibold))
            let present = version == .id3v1 ? snapshot.id3v1Present : snapshot.id3v2Present
            Text(present ? L("present") : L("absent"))
                .font(.caption)
                .foregroundStyle(present ? Color.green : Color.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background((present ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tagRow(_ field: MP3InfoField, _ snapshot: MP3InfoSnapshot) -> some View {
        HStack(spacing: 8) {
            Text(field.label).font(.callout).foregroundStyle(.secondary)
                .frame(width: 106, alignment: .leading)
            fieldView(field, .id3v1, editable: field.supportedByID3v1)
            copyButton(field, from: .id3v1, to: .id3v2,
                       enabled: field.supportedByID3v1 && model.isEditing && !model.value(field, .id3v1).isEmpty
                           && model.value(field, .id3v1) != model.value(field, .id3v2))
            fieldView(field, .id3v2, editable: true)
            copyButton(field, from: .id3v2, to: .id3v1,
                       enabled: field.supportedByID3v1 && model.isEditing && !model.value(field, .id3v2).isEmpty
                           && model.value(field, .id3v2) != model.value(field, .id3v1))
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    @ViewBuilder private func fieldView(_ field: MP3InfoField, _ version: MP3InfoVersion, editable: Bool) -> some View {
        if !field.supportedByID3v1, version == .id3v1 {
            Text("—").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
        } else if model.isEditing, editable {
            TextField("", text: model.binding(field, version), prompt: Text(field.label))
                .textFieldStyle(.field)
                .accessibilityLabel(field.label + " " + version.label)
                .frame(maxWidth: .infinity)
        } else {
            Text(model.value(field, version).isEmpty ? L("empty") : model.value(field, version))
                .font(.callout)
                .foregroundStyle(model.value(field, version).isEmpty ? Color.secondary.opacity(0.7) : .primary)
                .lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func copyButton(_ field: MP3InfoField, from source: MP3InfoVersion, to target: MP3InfoVersion, enabled: Bool) -> some View {
        Button {
            model.copy(field, from: source, to: target)
        } label: {
            Image(systemName: source == .id3v1 ? "arrow.right" : "arrow.left")
                .font(.caption.weight(.semibold))
                .frame(width: 24, height: 24)
                .foregroundStyle(enabled ? Color.brand : Color.secondary.opacity(0.3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(L("Copy %1$@ to %2$@", field.label, target.label))
        .opacity(model.isEditing ? 1 : 0)
        .accessibilityLabel(L("Copy %1$@ to %2$@", field.label, target.label))
    }

    private func pictures(_ snapshot: MP3InfoSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Cover art")).font(.headline)
            if let picture = snapshot.pictures.first(where: \.isFrontCover) ?? snapshot.pictures.first {
                HStack(spacing: 12) {
                    if let image = NSImage(data: picture.data) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(picture.mime.isEmpty ? L("unknown format") : picture.mime).font(.callout)
                        Text(L("%1$@ × %2$@, %3$@", "\(picture.width)", "\(picture.height)",
                               ByteCountFormatter.string(fromByteCount: Int64(picture.byteCount), countStyle: .file)))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(snapshot.pictures.count == 1 ? L("1 embedded picture") : L("%@ embedded pictures", "\(snapshot.pictures.count)"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text(L("No embedded picture.")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Changes")).font(.headline)
            ForEach(model.differences) { difference in
                Text(difference.line).font(.callout).textSelection(.enabled)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var warningList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(model.warnings.enumerated()), id: \.offset) { _, warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.busy {
                ProgressView().controlSize(.small)
                Text(L("Writing…")).font(.callout).foregroundStyle(.secondary)
                Button(L("Cancel")) { model.cancelWork() }
            } else {
                if model.mode == .readOnly {
                    Button(L("Reload")) { model.reload() }
                        .buttonStyle(.pill)
                    Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.track.url]) }
                        .buttonStyle(.pill)
                    Spacer(minLength: 0)
                    if model.receipt?.backup != nil {
                        Button(L("Undo")) { model.undo() }.buttonStyle(.pill)
                    }
                } else {
                    Button(L("Cancel")) { model.cancelEditing() }
                        .buttonStyle(.pill)
                    Spacer(minLength: 0)
                    if let destination = model.copyDestination {
                        Text(destination.path).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                if model.mode == .readOnly {
                    Button(L("Save a Copy…")) { model.chooseCopy() }
                        .buttonStyle(.pill)
                        .disabled(model.snapshot?.isMP3 != true)
                    Button(L("Edit Original…")) { model.askEditOriginal = true }
                        .buttonStyle(.pill(.primary))
                        .disabled(!model.canEditOriginal)
                        .help(model.editBlock?.localizedDescription ?? L("Edit the tags of this file"))
                } else if model.copyDestination != nil {
                    Button(L("Save Copy")) { model.requestWrite() }
                        .buttonStyle(.pill(.primary))
                        .disabled(model.edit.isEmpty)
                } else {
                    Button(L("Write Changes…")) { model.requestWrite() }
                        .buttonStyle(.pill(.primary))
                        .disabled(model.edit.isEmpty)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 22).padding(.vertical, 14)
        .background(.bar)
    }

    private static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static func date(_ value: Date) -> String { shortDate.string(from: value) }

    private static func duration(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1000
        let minutes = seconds / 60
        return String(format: "%d:%02d", minutes, seconds % 60)
    }
}