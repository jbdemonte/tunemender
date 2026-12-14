import SwiftUI
import TuneMenderCore
import UniformTypeIdentifiers

/// Shared by Studio and Settings, including while either sheet is closed.
@MainActor
final class StudioImports: ObservableObject {
    @Published private(set) var progress: Int?
    @Published private(set) var total: Int?
    @Published private(set) var message: String?
    @Published private(set) var packs: [VisualEngine: [VisualPack]] = [:]
    private var operation: Task<Void, Never>?
    private var token = UUID()

    func refresh(_ external: ExternalVisual, engine: VisualEngine) {
        guard let root = external.folder(engine) else { return }
        let ticket = token
        Task {
            let result = await Task.detached {
                VisualPack.installed(in: root, engine: engine)
            }.value
            if ticket == token { packs[engine] = result }
        }
    }

    func cancel() { operation?.cancel() }

    func choose(_ external: ExternalVisual, engine: VisualEngine, pack: VisualCollection?) {
        guard operation == nil, let root = external.folder(engine) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = pack == nil
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = pack == nil
        panel.resolvesAliases = false
        panel.treatsFilePackagesAsDirectories = true
        panel.title = pack.map { L("Install Pack…") + " · " + $0.title } ?? L("Import Files/Folder…")
        if pack != nil { panel.allowedContentTypes = [.zip] }
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        run(external, engine: engine, total: pack?.count) { progress in
            try VisualPack.install(urls, in: root, engine: engine, collection: pack, progress: progress).count
        }
    }

    func remove(_ pack: VisualPack, external: ExternalVisual, engine: VisualEngine) {
        let alert = NSAlert()
        alert.messageText = L("Remove “%@”?", pack.name)
        alert.informativeText = L("Edited files will be kept.")
        alert.addButton(withTitle: L("Remove"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        run(external, engine: engine, total: pack.count) { try pack.remove(progress: $0) }
    }

    private func run(_ external: ExternalVisual, engine: VisualEngine, total: Int?,
                     work: @escaping @Sendable (@escaping VisualPack.Progress) throws -> Int) {
        guard operation == nil else { return }
        token = UUID()
        let ticket = token
        self.total = total
        progress = 0
        message = nil
        let update: VisualPack.Progress = { [weak self] value in
            Task { @MainActor in
                guard let self, self.token == ticket else { return }
                self.progress = value
            }
        }
        let task = Task.detached(priority: .userInitiated) { try work(update) }
        operation = Task { [weak external] in
            do {
                let count = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                message = L("Done") + " · " + count.formatted()
            } catch is CancellationError {
                message = nil
            } catch VisualPack.Failure.mismatch {
                message = L("This copy does not match the official archive.")
            } catch {
                message = L("Import failed")
            }
            token = UUID()
            progress = nil
            operation = nil
            if let external {
                refresh(external, engine: engine)
                external.scan(engine, refresh: true)
            }
        }
    }
}

struct StudioOptions: View {
    @ObservedObject var external: ExternalVisual
    @ObservedObject private var imports: StudioImports
    @State private var engine: VisualEngine
    @Environment(\.dismiss) private var dismiss

    init(external: ExternalVisual) {
        self.external = external
        self.imports = external.imports
        _engine = State(initialValue: external.engine == .native ? .milkdrop : external.engine)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(L("Settings"), selection: $engine) {
                ForEach([VisualEngine.milkdrop, .goom, .avs], id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).padding()
            Form {
                if engine == .goom { goom }
                else {
                    let avs = engine == .avs
                    cycle(avs ? $external.controls.avs : $external.controls.milkdrop)
                    if avs {
                        Toggle(L("Show preset name") + " (T)", isOn: $external.controls.showNames)
                    } else {
                        Toggle(L("Sharp Retina") + " · 2560 × 1440", isOn: $external.controls.sharp)
                        if external.adaptive {
                            Label(L("Using adaptive resolution"), systemImage: "exclamationmark.triangle")
                        }
                    }
                    packages(avs ? .winamp : .cream)
                }
            }
            .formStyle(.grouped)
            HStack {
                if let progress = imports.progress {
                    if let total = imports.total {
                        ProgressView(value: Double(progress), total: Double(total)).frame(maxWidth: 140)
                    } else { ProgressView().controlSize(.small) }
                    Text(progress.formatted()).monospacedDigit()
                    Button(L("Cancel")) { imports.cancel() }
                } else if let message = imports.message {
                    Text(message).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 475, height: 525)
        .onChange(of: engine, initial: true) { _, choice in
            imports.refresh(external, engine: choice)
            if choice.usesPresets && external.catalogues[choice] == nil { external.scan(choice) }
        }
    }

    private func cycle(_ preset: Binding<PresetControls>) -> some View {
        Section {
            Picker(L("Presets"), selection: preset.cycle) {
                Text(L("Follow player")).tag(PresetControls.Cycle.follow)
                Text(L("Never")).tag(PresetControls.Cycle.never)
                Text(L("At each track")).tag(PresetControls.Cycle.track)
                Text(L("After")).tag(PresetControls.Cycle.interval)
            }
            if preset.wrappedValue.cycle == .interval {
                LabeledContent(L("After")) {
                    TextField("s", value: preset.seconds, format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 60)
                    Text("s")
                    Stepper("", value: preset.seconds, in: 1...3600).labelsHidden()
                }
                .onChange(of: preset.wrappedValue.seconds) { _, v in
                    preset.wrappedValue.seconds = min(3600, max(1, v))
                }
            }
            Picker(L("Shuffle"), selection: preset.shuffle) {
                Text(L("Follow player")).tag(Bool?.none)
                Text(L("Shuffle: on")).tag(Bool?.some(true))
                Text(L("Shuffle: off")).tag(Bool?.some(false))
            }
        }
    }

    private var goom: some View {
        Section {
            Toggle(L("Cube") + " (M)", isOn: $external.controls.goom.cube)
            Toggle("CinemaScope", isOn: $external.controls.goom.cinema)
            Slider(value: $external.controls.goom.distance, in: 2.4...9, step: 0.2) {
                Text(L("Distance"))
            }
            .disabled(!external.controls.goom.cube)
            Button(L("Reset camera")) { external.controls.goom.zoom(0) }
            Toggle(L("Automatic"), isOn: $external.controls.goom.automatic)
            if !external.controls.goom.automatic {
                let dimensions = external.controls.goom
                HStack {
                    Stepper("\(dimensions.width)", value: $external.controls.goom.width, in: 240...800, step: 4)
                    Text("×")
                    Stepper("\(dimensions.height)", value: $external.controls.goom.height, in: 160...600, step: 2)
                    Text("px")
                }.monospacedDigit()
            }
            Picker(L("Frame rate"), selection: $external.controls.goom.fps) {
                ForEach(Array(5...30) + [60], id: \.self) { Text("\($0) fps").tag($0) }
            }
        }
    }

    private func packages(_ pack: VisualCollection) -> some View {
        Section {
            HStack {
                Button(L("Import Files/Folder…")) { imports.choose(external, engine: engine, pack: nil) }
                Spacer()
                if let list = external.catalogues[engine] {
                    Text(L("Presets") + " · " + list.count.formatted()).monospacedDigit()
                }
            }
            HStack {
                Button(L("Install Pack…")) { imports.choose(external, engine: engine, pack: pack) }
                Text(pack.title + " · " + pack.count.formatted())
                Spacer()
                Link(L("Guide"), destination: pack.guide)
            }
            ForEach(imports.packs[engine] ?? []) { item in
                HStack {
                    Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
                    Spacer()
                    Text(item.count.formatted()).monospacedDigit()
                    Button(L("Remove…")) { imports.remove(item, external: external, engine: engine) }
                }
            }
        }.disabled(imports.progress != nil)
    }
}
