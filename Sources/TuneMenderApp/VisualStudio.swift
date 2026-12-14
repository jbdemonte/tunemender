import SwiftUI
import TuneMenderCore

/// A follower of the player's current visualization. The enclosing floating
/// module owns the drag handle and independent close button.
struct VisualStudio: View {
    @ObservedObject var visual: Visual
    let close: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var keys = StudioKeys()
    @State private var searching = false
    @State private var options = false
    @State private var query = ""
    @State private var submitted: String?
    @State private var browsing: VisualEngine = .native

    private var external: ExternalVisual { visual.external }
    private var covered: Bool { searching || options || visual.studioDark }
    private var title: String {
        if external.engine == .goom { return VisualEngine.goomName(external.trigger) }
        return visual.currentTitle
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(external.engine.title).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text(title).lineLimit(1).truncationMode(.middle).help(title)
                Spacer(minLength: 0)
                Menu { commands } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("Studio"))
            }
            .padding(.horizontal, 12).frame(height: 28)
            ZStack {
                PlayingScene(guarded: true, covered: covered)
                if visual.studioDark { Color.black }
                if searching { search }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contextMenu { commands }
            HStack(spacing: 8) {
                button("magnifyingglass", L("Search")) { toggleSearch() }
                button("backward.end.fill", L("Previous")) { step(-1) }
                button("forward.end.fill", L("Next")) { step(1) }
                button("shuffle", L("Shuffle")) { external.toggleShuffle() }
                    .foregroundStyle(external.policy.shuffle ? Color.brand : Color.secondary)
                    .accessibilityAddTraits(external.policy.shuffle ? .isSelected : [])
                Spacer(minLength: 0)
                if external.available { button("slider.horizontal.3", L("Settings")) { options = true } }
                button("arrow.up.left.and.arrow.down.right", L("Full screen")) { keys.fullScreen() }
            }
            .padding(.horizontal, 10).frame(height: 36)
        }
        .background(WindowKeys(keys: keys, handle: handle))
        .sheet(isPresented: $options) { StudioOptions(external: external) }
        .onAppear {
            visual.watch(true)
            visual.studioOpen = true
            visual.studioVisible = !covered
        }
        .onChange(of: covered) { _, value in visual.studioVisible = !value }
        .onChange(of: visual.studioDark) { _, value in if value { searching = false } }
        .onDisappear {
            visual.watch(false)
            visual.studioVisible = false
            visual.studioOpen = false
            visual.studioDark = false
        }
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func toggleSearch() {
        guard !visual.studioDark else { return }
        browsing = external.engine
        query = ""
        submitted = nil
        searching.toggle()
    }

    private var search: some View {
        VStack(spacing: 6) {
            HStack {
                TextField(L("Search"), text: $query).onSubmit { submitted = query }
                button("xmark", L("Close")) { searching = false }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                EngineTabs(external: external, browsing: browsing) {
                    browsing = $0
                    submitted = nil
                }
            }.fixedSize(horizontal: false, vertical: true)
            ScrollView {
                if browsing == .native {
                    LazyVStack(alignment: .leading) {
                        ForEach(visual.offered.filter {
                            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                                || $0.id.localizedCaseInsensitiveContains(query)
                        }) { scene in
                            Button {
                                visual.show(scene.id)
                                searching = false
                            } label: {
                                Text(scene.name).lineLimit(1).padding(7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(visual.sceneID == scene.id ? Color.brand.opacity(0.35) : Color.clear)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    PresetList(engine: browsing, search: $query, submitted: $submitted, onPicked: { searching = false })
                        .id(browsing)
                }
            }
        }
        .padding(8)
        .background(.black.opacity(0.93))
    }

    private func step(_ direction: Int) { visual.step(direction, random: external.policy.shuffle) }

    @ViewBuilder private var commands: some View {
        ForEach(VisualEngine.allCases.filter { external.offers($0) }, id: \.self) { item in
            Button(item.title) { external.choose(item) }
        }
        Divider()
        Button(L("Search")) { toggleSearch() }.disabled(visual.studioDark)
        Button(L("Previous")) { step(-1) }
        Button(L("Next")) { step(1) }
        Toggle(L("Shuffle"), isOn: Binding(get: { external.policy.shuffle }, set: { _ in external.toggleShuffle() }))
        if external.engine == .avs {
            Toggle(L("Show preset name") + " (T)", isOn: Binding(get: { external.controls.showNames },
                                                                set: { external.controls.showNames = $0 }))
            Menu(L("Presets")) {
                ForEach(VisualControls.slots, id: \.self) { slot in slotMenu(slot) }
            }
        }
        if external.engine == .goom {
            Menu(L("Trigger")) {
                ForEach(1...8, id: \.self) { number in
                    Button("F\(number) · " + VisualEngine.goomName(number)) { external.choose(.goom, trigger: number) }
                }
            }
            Toggle(L("Cube") + " (M)", isOn: Binding(get: { external.controls.goom.cube },
                                                      set: { external.controls.goom.cube = $0 }))
            Menu(L("Distance")) {
                Button("+") { external.controls.goom.zoom(1) }
                Button("−") { external.controls.goom.zoom(-1) }
                Button(L("Reset camera")) { external.controls.goom.zoom(0) }
            }
        }
        Divider()
        if external.available { Button(L("Settings") + "…") { options = true } }
        Toggle(L("All to black"), isOn: $visual.studioDark)
        Button(L("Full screen")) { keys.fullScreen() }
        Button(L("Close"), action: close)
    }

    private func slotMenu(_ slot: String) -> some View {
        let saved = external.controls.keys[slot] != nil
        let recalled = external.controls.recall(slot, in: external.catalogues[.avs] ?? [])
        let label = saved ? slot + " · " + (recalled?.name ?? L("Preset unavailable")) : slot
        return Menu(label) {
            Button(L("Recall")) { recall(slot) }.disabled(recalled == nil)
            Button(L("Assign") + " (⌃\(slot))") { assign(slot) }.disabled(external.confirmedAVS == nil)
            Button(L("Clear")) { external.controls.assign(nil, to: slot, replacing: true) }.disabled(!saved)
        }
    }

    private func assign(_ slot: String) {
        guard let current = external.confirmedAVS else { return }
        if let old = external.controls.keys[slot], old != current.id {
            let alert = NSAlert()
            alert.messageText = L("Replace “%@”?", slot)
            alert.informativeText = current.relativePath
            alert.addButton(withTitle: L("Replace"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        external.controls.assign(current, to: slot, replacing: true)
    }

    private func recall(_ slot: String) {
        guard let preset = external.controls.recall(slot, in: external.catalogues[.avs] ?? []) else {
            external.unavailable(slot)
            return
        }
        external.choose(.avs, preset: preset)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard enabled, !covered else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let function = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].firstIndex(of: Int(event.keyCode))
        if external.engine == .avs, flags.isEmpty || flags == .control {
            let digit = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25].firstIndex(of: Int(event.keyCode))
            if let slot = function.map({ "F\($0 + 1)" }) ?? digit.map(String.init) {
                if !event.isARepeat { flags == .control ? assign(slot) : recall(slot) }
                return true
            }
        }
        guard flags.isEmpty else { return false }
        let character = event.charactersIgnoringModifiers?.lowercased()
        if external.engine == .goom {
            if let function, function < 8 {
                if !event.isARepeat { external.choose(.goom, trigger: function + 1) }
            } else if event.keyCode == 69 { external.controls.goom.zoom(1) }
            else if event.keyCode == 78 { external.controls.goom.zoom(-1) }
            else if character == "m" {
                if !event.isARepeat { external.controls.goom.cube.toggle() }
            } else { return false }
            return true
        }
        guard external.engine == .avs else { return false }
        switch character {
        case "u": step(1)
        case "y": step(-1)
        case "r": if !event.isARepeat { external.toggleShuffle() }
        case "t": if !event.isARepeat { external.controls.showNames.toggle() }
        default: return false
        }
        return true
    }
}

@MainActor
private final class StudioKeys {
    weak var view: NSView?
    var monitor: Any?
    var handle: ((NSEvent) -> Bool)?
    func fullScreen() { view?.window?.toggleFullScreen(nil) }
}

private struct WindowKeys: NSViewRepresentable {
    let keys: StudioKeys
    let handle: (NSEvent) -> Bool
    func makeCoordinator() -> StudioKeys { keys }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        keys.view = view
        keys.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak keys] event in
            let handled = MainActor.assumeIsolated {
                guard let window = keys?.view?.window, window.isKeyWindow, event.window === window,
                      window.attachedSheet == nil, !(window.firstResponder is NSText) else { return false }
                return keys?.handle?(event) == true
            }
            return handled ? nil : event
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { keys.handle = handle }
    static func dismantleNSView(_ view: NSView, coordinator: StudioKeys) {
        if let token = coordinator.monitor { NSEvent.removeMonitor(token) }
        coordinator.monitor = nil
        coordinator.handle = nil
    }
}
