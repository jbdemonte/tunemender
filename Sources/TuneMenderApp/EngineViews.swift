import SwiftUI
import TuneMenderCore

extension VisualEngine {
    var title: String {
        switch self {
        case .native: "TuneMender"
        case .milkdrop: "MilkDrop (projectM)"
        case .goom: "GOOM"
        case .avs: "AVS"
        }
    }

    var explanation: String {
        switch self {
        case .native: L("Metal scenes in .tmviz files")
        case .milkdrop: L("Flowing patterns from .milk files")
        case .goom: L("Automatic sequence with eight effects to trigger")
        case .avs: L("Classic Winamp presets in .avs files")
        }
    }

    static func goomName(_ index: Int) -> String {
        switch index {
        case 1: L("Normal")
        case 2: L("Wave")
        case 3: L("Crystal Ball")
        case 4: L("Scrunch")
        case 5: L("Amulette")
        case 6: L("Water")
        case 7: "Hypercos I"
        case 8: "Hypercos II"
        default: L("Automatic")
        }
    }

    var usesPresets: Bool { self == .milkdrop || self == .avs }
}

extension ExternalVisual {
    func offers(_ engine: VisualEngine) -> Bool {
        engine == .native || (available && !(engine == .milkdrop && glFailed))
    }
}

/// The main window suppresses the system focus ring. Give these buttons a visible
/// focus of their own, including the rows reached by tabbing out of the search.
struct EngineButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Content
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action, label: label)
            // Replace the default stop. Leaving both would take two Tabs per button.
            .focusable(false)
            .focusable(enabled, interactions: [.activate, .edit])
            .focused($focused)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                guard enabled else { return .ignored }
                action()
                return .handled
            }
    }
}

/// Player and followers share the external picture. Panel pickers and scene previews always use Metal.
struct PlayingScene: View {
    @EnvironmentObject private var visual: Visual
    var panel: ScenePanel?
    var guarded = false
    var covered: Bool

    var body: some View {
        let follows = panel == nil || panel?.mode == .follow
        ZStack {
            Color.black
            if follows && visual.external.engine != .native {
                ExternalSurface(external: visual.external, thumbnail: false, covered: covered)
            } else if let panel {
                SceneView(scene: panel.shownScene, guarded: true, sharesClock: true, paused: covered)
                    .id(visual.nativeSceneID(for: panel))
                    .transition(.opacity)
            } else {
                SceneView(guarded: guarded, paused: covered)
            }
            if follows, !covered, visual.external.engine == .avs, visual.external.controls.showNames,
               let name = visual.external.shown?.name {
                Text(name).font(.callout.weight(.medium)).lineLimit(1).foregroundStyle(.white)
                    .padding(8).background(.black.opacity(0.65), in: Capsule())
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .allowsHitTesting(false)
            }
            if follows, !covered, let message = visual.external.flash {
                Text(message).font(.headline).foregroundStyle(.white).lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// A thumbnail can subscribe to existing pictures but never requests one. The name
/// underneath it also covers the interval before the first full-size view appears.
struct EngineThumbnail: View {
    @EnvironmentObject private var visual: Visual
    @AppStorage(ScenePreviewSetting.key) private var animates = true

    var body: some View {
        let engine = visual.external.engine
        ZStack {
            Color.brand.opacity(0.25)
            Text(engine.folder ?? engine.title)
                .font(.caption.weight(.bold)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 2)
            if animates { ExternalSurface(external: visual.external, thumbnail: true) }
        }
        .background(.black)
        .allowsHitTesting(false)
    }
}

/// The same catalogue status and folder controls in Settings and in the player's picker.
private struct PresetTools: View {
    @ObservedObject var external: ExternalVisual
    let engine: VisualEngine

    var body: some View {
        HStack(spacing: 10) {
            if external.loading.contains(engine) {
                ProgressView().controlSize(.small).accessibilityLabel(L("Scanning…"))
            } else if let presets = external.catalogues[engine] {
                Text(presets.count.formatted()).monospacedDigit()
                    .accessibilityLabel(L("Presets") + " · " + presets.count.formatted())
            }
            if external.truncated.contains(engine) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .accessibilityLabel(L("This folder is too large: only part of it was read."))
                    .help(L("This folder is too large: only part of it was read."))
            }
            EngineButton { external.reveal(engine) } label: {
                Label(L("Open the folder of visualizations"), systemImage: "folder")
                    .frame(width: 26, height: 26)
            }
            .accessibilityLabel(engine.title + " · " + L("Open the folder of visualizations"))
            .help(engine.title + " · " + L("Open the folder of visualizations"))
            EngineButton { external.scan(engine, refresh: true) } label: {
                Label(L("Refresh"), systemImage: "arrow.clockwise")
                    .frame(width: 26, height: 26)
            }
            .disabled(external.loading.contains(engine))
            .accessibilityLabel(engine.title + " · " + L("Refresh"))
            .help(engine.title + " · " + L("Refresh"))
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .fixedSize()
    }
}

/// Selecting a row restores its last preset.
struct EngineSettings: View {
    @State private var options = false
    @EnvironmentObject private var visual: Visual

    var body: some View {
        let external = visual.external
        Section {
            ForEach(VisualEngine.allCases, id: \.self) { engine in
                let selected = external.engine == engine
                HStack(spacing: 10) {
                    EngineButton {
                        if engine == .native { visual.show(visual.scene(nil)?.id ?? Visual.fallback) }
                        else { external.choose(engine) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(selected ? Color.brand : .secondary)
                            Text(engine.title).fontWeight(.medium).fixedSize()
                            Text(engine.explanation).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(engine.explanation)
                    .disabled(!external.offers(engine))
                    if engine == .native {
                        Text(visual.offered.count.formatted()).monospacedDigit()
                    } else if engine.usesPresets, external.available {
                        PresetTools(external: external, engine: engine)
                    }
                }
            }
            if external.available {
                Button(L("Studio") + " · " + L("Settings") + "…") { options = true }
                    .sheet(isPresented: $options) { StudioOptions(external: external) }
            }
            let name = external.pending ? external.selected?.name ?? external.engine.title : visual.currentTitle
            LabeledContent(external.pending ? L("Waiting") : L("In use now")) {
                Text(name).lineLimit(1).truncationMode(.middle).help(name)
            }
            if !external.available {
                Label(L("Visualization helper unavailable"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if external.glFailed {
                HStack {
                    Label("MilkDrop · " + L("OpenGL unavailable"), systemImage: "exclamationmark.triangle")
                    Spacer()
                    EngineButton { external.retryMilkDrop() } label: { Text(L("Try again")) }
                }
            }
            if let message = external.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
        }
        .onAppear {
            if external.available {
                external.scan(.milkdrop)
                external.scan(.avs)
            }
        }
    }
}

struct EngineTabs: View {
    @ObservedObject var external: ExternalVisual
    let browsing: VisualEngine
    let browse: (VisualEngine) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(VisualEngine.allCases.filter { external.offers($0) }, id: \.self) { engine in
                let highlighted = engine == browsing
                EngineButton { browse(engine) } label: {
                    Text(engine.title).font(.callout.weight(highlighted ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(highlighted ? Color.brand : .white.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(highlighted ? .isSelected : [])
                .help(engine.explanation)
            }
            Spacer(minLength: 0)
            if browsing.usesPresets { PresetTools(external: external, engine: browsing) }
        }
    }
}

/// A separate view per engine, so changing tabs cancels an outstanding search.
struct PresetList: View {
    @EnvironmentObject private var visual: Visual
    let engine: VisualEngine
    @Binding var search: String
    @Binding var submitted: String?
    var onPicked: (() -> Void)? = nil

    private func finish() {
        if let onPicked { onPicked() }
        else { visual.picker = false }
    }
    @State private var matches: [VisualPreset] = []
    @State private var displayed: Filter?

    private struct Filter: Equatable {
        let query: String
        let version: Int
    }

    private var commands: [Int] {
        let words = search.split(whereSeparator: \.isWhitespace)
        return (0...8).filter { index in
            let text = VisualEngine.goomName(index) + (index == 0 ? "" : " " + L("Trigger"))
            return words.allSatisfy {
                text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    /// Return accepts an unambiguous result, including when pressed before the
    /// search debounce elapsed. Never act on the preceding query or an old scan.
    private func accept(_ filter: Filter) {
        guard submitted == filter.query else { return }
        let external = visual.external
        if engine == .goom {
            submitted = nil
            let found = commands
            guard found.count == 1, let trigger = found.first else { return }
            external.choose(.goom, trigger: trigger)
        } else {
            guard displayed == filter, !external.loading.contains(engine) else { return }
            submitted = nil
            guard matches.count == 1, let preset = matches.first else { return }
            external.choose(engine, preset: preset)
        }
        finish()
    }

    var body: some View {
        let external = visual.external
        let filter = Filter(query: search, version: external.catalogueVersion)
        LazyVStack(spacing: 2) {
            if engine == .goom {
                let found = commands
                if found.isEmpty { empty }
                ForEach(found, id: \.self) { index in
                    row(VisualEngine.goomName(index), detail: index == 0 ? "" : L("Trigger"),
                        chosen: external.engine == .goom && external.trigger == index) {
                        external.choose(.goom, trigger: index)
                    }
                }
            } else if external.loading.contains(engine) || displayed != filter {
                ProgressView(L("Scanning…")).padding()
            } else {
                if matches.isEmpty {
                    if search.isEmpty { Text(L("Preset unavailable")).padding() }
                    else { empty }
                }
                ForEach(matches) { preset in
                    let origin = preset.supplied ? L("Supplied") : L("Added")
                    let folder = (preset.relativePath as NSString).deletingLastPathComponent
                    row(preset.name, detail: folder.isEmpty ? origin : origin + " · " + folder,
                        chosen: external.engine == engine && preset.id == external.shown?.id) {
                        external.choose(engine, preset: preset)
                    }
                    .help(preset.relativePath)
                }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { if engine.usesPresets { external.scan(engine) } }
        .onChange(of: submitted) { _, _ in accept(filter) }
        .onChange(of: displayed) { _, _ in accept(filter) }
        .task(id: filter) {
            guard engine.usesPresets else { return }
            let presets = external.catalogues[engine] ?? []
            let task = Task.detached(priority: .userInitiated) {
                VisualPreset.filtered(presets, query: filter.query)
            }
            let results = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            matches = results
            displayed = filter
        }
    }

    private var empty: some View {
        EmptyState(symbol: "magnifyingglass", title: L("Nothing matches “%@”.", search),
                   actionTitle: L("Clear the search")) { search = "" }
            .padding(.top, 40)
    }

    private func row(_ title: String, detail: String, chosen: Bool, choose: @escaping () -> Void) -> some View {
        EngineButton {
            choose()
            finish()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark").foregroundStyle(Color.brand).opacity(chosen ? 1 : 0)
                    .accessibilityHidden(true)
                Text(title).font(.body.weight(.medium)).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 6)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(chosen ? Color.brand.opacity(0.2) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
