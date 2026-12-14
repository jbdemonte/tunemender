import Carbon.HIToolbox
import SwiftUI
import TuneMenderCore

extension AppModel {
    var acceptsTransport: Bool {
        launch != .undecided && !welcoming && (!isBusy || progress?.keepsPlaying == true) && !booth.onAir
    }

    func transport(_ action: TransportAction) {
        guard acceptsTransport, player.current != nil else { return }
        switch action {
        case .play: if !player.isPlaying && !player.isLoading { player.toggle() }
        case .toggle: player.toggle()
        case .stop: player.giveWay(); player.seek(to: 0)
        case .previous: player.previous()
        case .next: player.next()
        case .louder: player.volume = min(1, player.volume + 0.05)
        case .quieter: player.volume = max(0, player.volume - 0.05)
        case .mute: player.toggleMute()
        }
    }
}

private let hotSignature: OSType = 0x544d3937

@MainActor
final class GlobalControls: ObservableObject {
    static let shared = GlobalControls()
    private var handler: EventHandlerRef?
    private var registrations = [UInt32: (EventHotKeyRef, TransportAction)]()
    private var serial: UInt32 = 0
    @Published private(set) var conflicts = Set<Int>()
    @Published var enabled = UserDefaults.standard.bool(forKey: "globalControls") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "globalControls")
            refresh()
        }
    }
    @Published private(set) var keys: [GlobalKey?] = {
        if let stored = UserDefaults.standard.data(forKey: "globalKeys"),
           let values = try? JSONDecoder().decode([GlobalKey?].self, from: stored),
           values.count == GlobalKey.defaults.count,
           values.indices.allSatisfy({ GlobalKey.accepts(values[$0], at: $0, in: values) }) { return values }
        return GlobalKey.defaults.map { $0.1 }
    }()

    func set(_ key: GlobalKey?, at slot: Int) {
        guard GlobalKey.accepts(key, at: slot, in: keys) else { NSSound.beep(); return }
        keys[slot] = key
        save()
    }

    func restore() {
        keys = GlobalKey.defaults.map { $0.1 }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(keys), forKey: "globalKeys")
        refresh()
    }

    func shutdown() {
        for entry in registrations.values { UnregisterEventHotKey(entry.0) }
        registrations.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func refresh() {
        shutdown()
        conflicts.removeAll()
        guard enabled, let model = AppModel.current, model.launch != .undecided else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == hotSignature else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                if let action = GlobalControls.shared.registrations[id.id]?.1 { AppModel.current?.transport(action) }
            }
            return noErr
        }, 1, &spec, nil, &handler)
        for (i, key) in keys.enumerated() {
            guard let key else { continue }
            var reference: EventHotKeyRef?
            serial &+= 1
            let flags = UInt32(controlKey | optionKey | (key.shifted ? shiftKey : 0))
            guard status == noErr, RegisterEventHotKey(key.code, flags, EventHotKeyID(signature: hotSignature, id: serial),
                        GetApplicationEventTarget(), 0, &reference) == noErr, let reference else {
                conflicts.insert(i)
                continue
            }
            registrations[serial] = (reference, GlobalKey.defaults[i].0)
        }
    }

    static func label(_ key: GlobalKey) -> String {
        let prefix = key.shifted ? "⌃⌥⇧" : "⌃⌥"
        if let special = [49:L("Space"), 123:"←",124:"→",125:"↓",126:"↑"][Int(key.code)] { return prefix + special }
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return prefix + "#\(key.code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        var chars = [UniChar](repeating: 0, count: 8)
        var length = 0
        var state: UInt32 = 0
        let status = UCKeyTranslate(UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self),
            UInt16(key.code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
            &state, chars.count, &length, &chars)
        return prefix + (status == noErr && length > 0 ? String(utf16CodeUnits: chars, count: length).uppercased() : "#\(key.code)")
    }
}

struct GlobalControlSettings: View {
    @ObservedObject private var controls = GlobalControls.shared
    @State private var choices = [GlobalKey: String]()

    private func layout() {
        let keys = GlobalKey.allowed.flatMap { [GlobalKey($0), GlobalKey($0, shifted: true)] }
        choices = Dictionary(uniqueKeysWithValues: keys.map { ($0, GlobalControls.label($0)) })
    }

    private func label(_ action: TransportAction) -> String {
        switch action {
        case .play: return L("Play")
        case .toggle: return L("Play / Pause")
        case .stop: return L("Stop")
        case .previous: return L("Previous")
        case .next: return L("Next")
        case .louder: return L("Volume up")
        case .quieter: return L("Volume down")
        case .mute: return L("Mute")
        }
    }

    var body: some View {
        Section {
            Toggle(L("Global shortcuts"), isOn: $controls.enabled)
            if controls.enabled {
                ForEach(controls.keys.indices, id: \.self) { i in
                    HStack {
                        if controls.conflicts.contains(i) {
                            Label(L("Unavailable"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        Picker(label(GlobalKey.defaults[i].0), selection: Binding(
                            get: { controls.keys[i] }, set: { controls.set($0, at: i) })) {
                            Text(L("Off")).tag(nil as GlobalKey?)
                            ForEach(choices.keys.sorted { choices[$0]! < choices[$1]! }, id: \.self) { key in
                                Text(choices[key] ?? "").tag(Optional(key))
                                    .disabled(!GlobalKey.accepts(key, at: i, in: controls.keys))
                            }
                        }
                    }
                }
                Button(L("Restore defaults")) { controls.restore() }
            }
        }
        .onAppear { layout() }
        .onReceive(NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)) { _ in layout() }
    }
}
