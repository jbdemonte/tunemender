import Combine
import CoreMIDI
import Foundation
import SwiftUI
import TuneMenderCore

/// A controller as the settings see it: its name, and whether it is plugged in now.
struct MidiControllerInfo: Identifiable, Equatable {
    let name: String
    var connected: Bool
    var id: String { name }
}

/// One source endpoint, and the name of the controller it belongs to. It is kept alive for the
/// session so that a message already on its way always finds its name.
private final class MidiEndpointToken: @unchecked Sendable {
    let name: String
    init(name: String) { self.name = name }
}

/// The MIDI side of the booth: one CoreMIDI client, every source it can find, and the links that
/// turn a message into a command of the booth. Everything that touches `Booth` runs on the main thread.
@MainActor
final class BoothMidi: ObservableObject {
    private static let useKey = "boothMidiUse"

    @Published private(set) var controllers: [MidiControllerInfo] = []
    @Published private(set) var learning: MidiTarget?
    @Published private(set) var learningDevice: String?
    @Published private(set) var pendingSource: MidiSource?
    @Published private(set) var flash = 0
    @Published private(set) var activeName: String?
    @Published private var maps: [String: MidiMap] = [:]
    @Published private var enabledByName: [String: Bool] = [:]

    private weak var booth: Booth?
    private weak var library: BoothLibrary?
    private var started = false
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var endpoints: [MIDIEndpointRef: MidiEndpointToken] = [:]
    private var tokens: [MidiEndpointToken] = []

    /// The controls of the controller that are held down, by the source that holds them.
    private var pressed: [MidiSource: MidiTarget] = [:]
    /// Absolute commands that must be caught up with before they follow the controller.
    private var waiting: Set<MidiTarget> = []
    private var lastMidi: [MidiTarget: Float] = [:]

    private struct PlatterState {
        var delta: Float = 0
        var speed: Float = 0
        var carry: Float = 0
        var lastMessage = Date.distantPast
    }
    private var platters: [MidiTarget: PlatterState] = [:]
    private var platterTimer: Timer?

    /// Grows with every new wait, so that a timer from an earlier movement finishes nothing.
    private var learnTicket = 0
    private var pendingValues: [Int] = []

    // MARK: Opening

    /// Opens CoreMIDI the first time the booth is shown in the session, and keeps it open after.
    func start(booth: Booth, library: BoothLibrary) {
        self.booth = booth
        self.library = library
        guard !started else { return }
        started = true
        maps = MidiMap.load()
        loadEnabled()
        // The first client of a session wakes the MIDI service of the Mac, which can take a second: that
        // wait is taken off the main thread, so that the booth opens at once. Ours is opened after it.
        Task.detached(priority: .userInitiated) { [weak self] in
            var first = MIDIClientRef()
            let woke = MIDIClientCreateWithBlock("TuneMender booth wake" as CFString, &first, nil) == noErr
            await self?.openClient()
            if woke { MIDIClientDispose(first) }
        }
    }

    private func openClient() {
        let notify: MIDINotifyBlock = { [weak self] _ in
            Task { @MainActor in self?.rescan() }
        }
        guard MIDIClientCreateWithBlock("TuneMender booth" as CFString, &client, notify) == noErr else {
            started = false
            return
        }
        let read: MIDIReadBlock = { [weak self] packetList, refCon in
            guard let refCon else { return }
            let token = Unmanaged<MidiEndpointToken>.fromOpaque(UnsafeRawPointer(refCon)).takeUnretainedValue()
            let name = token.name
            let messages = BoothMidi.messages(in: packetList)
            guard !messages.isEmpty else { return }
            Task { @MainActor in self?.receive(messages, from: name) }
        }
        guard MIDIInputPortCreateWithBlock(client, "TuneMender booth input" as CFString, &port, read) == noErr else {
            _ = MIDIClientDispose(client)
            client = 0
            started = false
            return
        }
        rescan()
    }

    /// Every message of a packet list, in order.
    private nonisolated static func messages(in packetList: UnsafePointer<MIDIPacketList>) -> [MidiMessage] {
        // The first packet follows the count, aligned as the packet itself is.
        let alignment = MemoryLayout<MIDIPacket>.alignment
        let aligned = (MemoryLayout<UInt32>.size + alignment - 1) / alignment * alignment
        let offset = MemoryLayout<MIDIPacketList>.offset(of: \MIDIPacketList.packet) ?? aligned
        var bytes: [UInt8] = []
        var packet = UnsafeRawPointer(packetList).advanced(by: offset).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<Int(packetList.pointee.numPackets) {
            let length = Int(packet.pointee.length)
            withUnsafeBytes(of: packet.pointee.data) { raw in
                bytes.append(contentsOf: raw.prefix(length))
            }
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        return MidiParser.parse(bytes: bytes)
    }

    /// Looks again at the sources present: connects the new ones, lets the gone ones go.
    private func rescan() {
        guard started, client != 0, port != 0 else { return }
        // A source that leaves while a pad is held would leave it sounding.
        releaseEverything()
        var found: [MIDIEndpointRef: MidiEndpointToken] = [:]
        var names = Set<String>()
        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            let name = Self.displayName(of: source)
            names.insert(name)
            if let token = endpoints[source], token.name == name {
                found[source] = token
            } else {
                let token = MidiEndpointToken(name: name)
                tokens.append(token)
                found[source] = token
            }
        }
        for (source, _) in endpoints where found[source] == nil {
            _ = MIDIPortDisconnectSource(port, source)
        }
        for (source, token) in found where endpoints[source] == nil || endpoints[source]?.name != token.name {
            if endpoints[source] != nil { _ = MIDIPortDisconnectSource(port, source) }
            _ = MIDIPortConnectSource(port, source, Unmanaged.passUnretained(token).toOpaque())
        }
        endpoints = found

        var added = false
        for name in names where maps[name] == nil {
            maps[name] = MidiMap()
            added = true
        }
        if added { saveMaps() }
        let all = Set(names).union(maps.keys).sorted()
        controllers = all.map { MidiControllerInfo(name: $0, connected: names.contains($0)) }
    }

    private static func displayName(of source: MIDIEndpointRef) -> String {
        if let name = stringProperty(source, kMIDIPropertyDisplayName), !name.isEmpty { return name }
        if let name = stringProperty(source, kMIDIPropertyName), !name.isEmpty { return name }
        return "MIDI"
    }

    private static func stringProperty(_ object: MIDIObjectRef, _ key: CFString) -> String? {
        var value: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(object, key, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    // MARK: Messages

    private var lastBlink = Date.distantPast

    /// The lamp of the top bar: a platter sends hundreds of messages a second, and the booth
    /// must not be drawn again for each of them. Four blinks a second say as much.
    private func blink(_ device: String) {
        if activeName != device { activeName = device }
        let now = Date()
        guard now.timeIntervalSince(lastBlink) > 0.25 else { return }
        lastBlink = now
        flash &+= 1
    }

    private func receive(_ messages: [MidiMessage], from device: String) {
        guard let booth else { return }
        if learning != nil {
            // Learning is allowed even while the controller is switched off: it changes no sound.
            if learningDevice == device {
                blink(device)
                learn(messages, device: device)
            }
            return
        }
        guard isEnabled(device) else { return }
        blink(device)
        guard let map = maps[device] else { return }
        for message in messages {
            let source = MidiSource(message)
            guard let binding = map.binding(for: source) else { continue }
            for update in map.resolve(message) {
                if update.target.isContinuous {
                    applyContinuous(update.target, value: update.value, mode: binding.mode, booth: booth)
                } else if update.target.isPlatter {
                    accumulate(update.target, value: update.value, mode: binding.mode, booth: booth)
                } else {
                    // A command is a button whatever the control sends: its values only say pressed or released.
                    applyButton(update.target, down: isDown(message), mode: binding.mode, source: source, booth: booth)
                }
            }
        }
    }

    // MARK: Buttons

    private func applyButton(_ target: MidiTarget, down: Bool, mode: MidiBinding.Mode, source: MidiSource, booth: Booth) {
        if mode == .toggle {
            if down { press(target, booth) }
            return
        }
        if down {
            guard pressed[source] == nil else { return }
            pressed[source] = target
            press(target, booth)
        } else if let held = pressed.removeValue(forKey: source) {
            // Another control may still hold the same command.
            if !pressed.values.contains(held) { release(held, booth) }
        }
    }

    /// Whether a message means a button held down.
    private func isDown(_ message: MidiMessage) -> Bool {
        switch message {
        case .note(_, _, let velocity, let on):
            return on && velocity > 0
        case .control(_, _, let value):
            return value >= 64
        case .pitchBend(_, let value14):
            return value14 >= 8192
        }
    }

    private func press(_ target: MidiTarget, _ booth: Booth) {
        switch target {
        case .action(let action):
            BoothKeyboard.perform(action, down: true, booth)
        case .mark(let number, let slot):
            guard let deck = deck(number, booth), (0..<8).contains(slot) else { return }
            deck.mark(slot)
        case .keyLock(let number):
            guard let deck = deck(number, booth) else { return }
            deck.keylock.toggle()
        case .headphones(let number):
            guard let deck = deck(number, booth) else { return }
            deck.pfl.toggle()
        case .mixTo:
            booth.mixNow()
        case .loadChosen(let number):
            guard deck(number, booth) != nil else { return }
            library?.send(number, booth)
        case .record:
            booth.toggleRecording()
        case .nextTrack:
            library?.step(1)
        case .previousTrack:
            library?.step(-1)
        default:
            break
        }
    }

    private func release(_ target: MidiTarget, _ booth: Booth) {
        switch target {
        case .action(let action):
            BoothKeyboard.perform(action, down: false, booth)
        default:
            break
        }
    }

    private func releaseEverything() {
        guard let booth else {
            pressed.removeAll()
            platters.removeAll()
            platterTimer?.invalidate()
            platterTimer = nil
            return
        }
        let targets = Set(pressed.values)
        pressed.removeAll()
        for target in targets { release(target, booth) }
        for target in platters.keys { endPlatter(target, booth) }
        platters.removeAll()
        platterTimer?.invalidate()
        platterTimer = nil
    }

    // MARK: Continuous commands

    private func applyContinuous(_ target: MidiTarget, value: Float, mode: MidiBinding.Mode, booth: Booth) {
        guard let current = normalized(target, booth: booth) else { return }
        switch mode {
        case .relativeTwosComplement, .relativeOffset64:
            setNormalized(target, to: current + value, booth: booth)
        case .absolute:
            if let last = lastMidi[target] {
                // Something moved it on screen, or a track was loaded: catch up first.
                if abs(current - last) > 0.005 { waiting.insert(target) }
            } else {
                waiting.insert(target)
            }
            guard MidiSoftTakeover.accept(incoming: value, current: current, waiting: waiting.contains(target)) != nil else { return }
            waiting.remove(target)
            let clamped = clamp01(value)
            lastMidi[target] = clamped
            setNormalized(target, to: clamped, booth: booth)
        case .button, .toggle:
            waiting.remove(target)
            let clamped = clamp01(value)
            lastMidi[target] = clamped
            setNormalized(target, to: clamped, booth: booth)
        }
    }

    private func normalized(_ target: MidiTarget, booth: Booth) -> Float? {
        switch target {
        case .volume(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(deck.fader)
        case .gain(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(deck.gain / 2)
        case .high(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(deck.high / 2)
        case .mid(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(deck.mid / 2)
        case .low(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(deck.low / 2)
        case .filter(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01((deck.filter + 1) / 2)
        case .tempo(let number):
            guard let deck = deck(number, booth) else { return nil }
            return clamp01(Float(deck.pitch + 1) / 2)
        case .crossfader:
            return clamp01(booth.mix.crossfader)
        case .roomVolume:
            return clamp01(booth.mix.master / 1.5)
        case .cueMix:
            return clamp01(booth.mix.cueMix)
        case .headphoneVolume:
            return clamp01(booth.mix.cueVolume / 1.5)
        default:
            return nil
        }
    }

    private func setNormalized(_ target: MidiTarget, to value: Float, booth: Booth) {
        let value = clamp01(value)
        switch target {
        case .volume(let number):
            deck(number, booth)?.fader = value
        case .gain(let number):
            deck(number, booth)?.gain = value * 2
        case .high(let number):
            deck(number, booth)?.high = value * 2
        case .mid(let number):
            deck(number, booth)?.mid = value * 2
        case .low(let number):
            deck(number, booth)?.low = value * 2
        case .filter(let number):
            deck(number, booth)?.filter = value * 2 - 1
        case .tempo(let number):
            deck(number, booth)?.pitch = Double(value) * 2 - 1
        case .crossfader:
            booth.takeCrossfader(value)
        case .roomVolume:
            booth.mix.master = value * 1.5
        case .cueMix:
            booth.mix.cueMix = value
        case .headphoneVolume:
            booth.mix.cueVolume = value * 1.5
        default:
            break
        }
    }

    private func deck(_ number: Int, _ booth: Booth) -> BoothDeck? {
        booth.decks.indices.contains(number) ? booth.decks[number] : nil
    }

    private func clamp01(_ value: Float) -> Float { max(0, min(1, value)) }

    // MARK: Platters

    private func accumulate(_ target: MidiTarget, value: Float, mode: MidiBinding.Mode, booth: Booth) {
        var state = platters[target] ?? PlatterState()
        switch mode {
        case .relativeTwosComplement, .relativeOffset64:
            state.delta += value
        case .absolute:
            // A continuous absolute control on a platter is read as a slow movement.
            state.delta += (value - 0.5) / 120
        case .button, .toggle:
            return
        }
        state.lastMessage = Date()
        platters[target] = state
        startPlatterTimer()
    }

    private func startPlatterTimer() {
        guard platterTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.platterTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        platterTimer = timer
    }

    private func platterTick() {
        guard let booth else {
            platters.removeAll()
            platterTimer?.invalidate()
            platterTimer = nil
            return
        }
        var remaining: [MidiTarget: PlatterState] = [:]
        let now = Date()
        for (target, var state) in platters {
            if now.timeIntervalSince(state.lastMessage) > 0.25 {
                endPlatter(target, booth)
                continue
            }
            let delta = state.delta
            state.delta = 0
            applyPlatter(target, state: &state, delta: delta, booth: booth)
            remaining[target] = state
        }
        platters = remaining
        if remaining.isEmpty {
            platterTimer?.invalidate()
            platterTimer = nil
        }
    }

    private func applyPlatter(_ target: MidiTarget, state: inout PlatterState, delta: Float, booth: Booth) {
        switch target {
        case .scratch(let number):
            guard let deck = deck(number, booth) else { return }
            let wanted = max(-4, min(4, delta * 60))
            state.speed += (wanted - state.speed) * 0.4
            booth.engine.scratch(deck.number, touching: true, speed: Double(state.speed))
        case .platterNudge(let number):
            guard let deck = deck(number, booth) else { return }
            booth.engine.nudge(deck.number, by: Double(max(-0.3, min(0.3, delta * 8))))
        case .browse:
            state.carry += delta
            let steps = Int(state.carry / 0.2)
            if steps != 0 {
                state.carry -= Float(steps) * 0.2
                library?.step(steps)
            }
        default:
            break
        }
    }

    private func endPlatter(_ target: MidiTarget, _ booth: Booth) {
        switch target {
        case .scratch(let number):
            if let deck = deck(number, booth) { booth.engine.scratch(deck.number, touching: false) }
        case .platterNudge(let number):
            if let deck = deck(number, booth) { booth.engine.nudge(deck.number, by: 0) }
        default:
            break
        }
    }

    // MARK: Learning

    func listen(to target: MidiTarget, on device: String) {
        releaseEverything()
        learnTicket += 1
        learning = target
        learningDevice = device
        pendingSource = nil
        pendingValues = []
    }

    /// True until the first control is moved; after that the link is made and only its mode is refined.
    func isWaiting(to target: MidiTarget, on device: String) -> Bool {
        learning == target && learningDevice == device && pendingSource == nil
    }

    func cancelLearning() {
        learnTicket += 1
        if pendingSource != nil { saveMaps() }
        learning = nil
        learningDevice = nil
        pendingSource = nil
        pendingValues = []
    }

    private func learn(_ messages: [MidiMessage], device: String) {
        guard let target = learning else { return }
        for message in messages {
            let source = MidiSource(message)
            if let pending = pendingSource {
                guard source == pending else { continue }
                if case .control(_, _, let value) = message { pendingValues.append(value) }
                if var map = maps[device] {
                    map.setMode(MidiBinding.guessMode(source: source, values: pendingValues), for: source)
                    maps[device] = map
                }
                scheduleLearningFinish()
                continue
            }
            guard let values = learnedValues(of: message) else { continue }
            pendingSource = source
            pendingValues = values
            var map = maps[device] ?? MidiMap()
            map.assign(source, to: target, mode: MidiBinding.guessMode(source: source, values: values))
            maps[device] = map
            saveMaps()
            scheduleLearningFinish()
        }
    }

    /// The values to remember for the guess, or nil for a message that is not a control being moved.
    private func learnedValues(of message: MidiMessage) -> [Int]? {
        switch message {
        case .note(_, _, let velocity, let on):
            return on && velocity > 0 ? [] : nil
        case .control(_, _, let value):
            return [value]
        case .pitchBend(_, let value14):
            return value14 == 8192 ? nil : []
        }
    }

    private func scheduleLearningFinish() {
        learnTicket += 1
        let ticket = learnTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            Task { @MainActor in
                guard let self, self.learnTicket == ticket else { return }
                self.finishLearning()
            }
        }
    }

    private func finishLearning() {
        if pendingSource != nil { saveMaps() }
        learning = nil
        learningDevice = nil
        pendingSource = nil
        pendingValues = []
    }

    // MARK: Links

    func sources(for target: MidiTarget, device: String) -> [MidiSource] {
        maps[device]?.sources(for: target) ?? []
    }

    func hasLinks(for device: String) -> Bool {
        !(maps[device]?.bindings.isEmpty ?? true)
    }

    func detach(_ target: MidiTarget, device: String) {
        guard var map = maps[device] else { return }
        map.detach(target: target)
        maps[device] = map
        saveMaps()
    }

    func forget(_ device: String) {
        maps[device] = MidiMap()
        saveMaps()
        if learningDevice == device { cancelLearning() }
        releaseEverything()
    }

    func isEnabled(_ device: String) -> Bool {
        enabledByName[device] ?? true
    }

    func setEnabled(_ on: Bool, for device: String) {
        enabledByName[device] = on
        UserDefaults.standard.set(enabledByName, forKey: Self.useKey)
        if !on { releaseEverything() }
    }

    private func loadEnabled() {
        enabledByName = [:]
        guard let stored = UserDefaults.standard.dictionary(forKey: Self.useKey) else { return }
        for (name, value) in stored {
            if let flag = value as? Bool { enabledByName[name] = flag }
        }
    }

    private func saveMaps() {
        MidiMap.save(maps, to: .standard)
    }

    /// The controller shown at the top of the booth: the one that just sent a message, or the
    /// only one that is connected and in use. Several names are told apart with a comma.
    var indicatorName: String? {
        let names = controllers.filter { $0.connected && isEnabled($0.name) }.map(\.name)
        guard !names.isEmpty else { return nil }
        if let activeName, names.contains(activeName) { return activeName }
        return names.joined(separator: ", ")
    }

    static func label(_ source: MidiSource) -> String {
        switch source.kind {
        case .note:
            return L("Note %@ · ch. %@", "\(source.number)", "\(source.channel)")
        case .control:
            return L("Control %@ · ch. %@", "\(source.number)", "\(source.channel)")
        case .pitchBend:
            return L("Pitch bend · ch. %@", "\(source.channel)")
        }
    }
}

// MARK: - The witness at the top of the booth

/// A small keyboard that lights for a moment whenever the controller says something.
struct MidiIndicator: View {
    @ObservedObject var midi: BoothMidi
    @Environment(\.boothSkin) private var skin

    var body: some View {
        if let name = midi.indicatorName {
            Image(systemName: "pianokeys")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(skin.text)
                .keyframeAnimator(initialValue: 0.6, trigger: midi.flash) { content, value in
                    content.opacity(value)
                } keyframes: { _ in
                    LinearKeyframe(1.0, duration: 0.08)
                    LinearKeyframe(0.6, duration: 0.35)
                }
                .help(name)
                .accessibilityLabel(L("Controller") + " · " + name)
        }
    }
}

// MARK: - The settings section

/// The controllers seen, and the way to learn or forget their links.
struct BoothControllerSettings: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var midi: BoothMidi
    @State private var learning: MidiControllerInfo?

    var body: some View {
        Group {
        if midi.controllers.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "cable.connector").font(.system(size: 18, weight: .semibold))
                Text(L("No controller has been seen. Plug one in: it appears here."))
                    .font(.system(size: 12.5, design: skin.design)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(skin.dim)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            ForEach(midi.controllers) { device in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name).font(.system(size: 13.5, weight: .bold, design: skin.design)).foregroundStyle(skin.text).lineLimit(1)
                            Text(device.connected ? L("Connected") : L("Not connected"))
                                .font(.system(size: 11.5, design: skin.design)).foregroundStyle(device.connected ? Color.green : skin.dim)
                        }
                        Spacer(minLength: 4)
                        Text(L("Use this controller")).font(.system(size: 12.5, design: skin.design)).foregroundStyle(skin.dim)
                        Pad(label: midi.isEnabled(device.name) ? L("On") : L("Off"), tint: skin.accent, lit: midi.isEnabled(device.name), role: .toggle, width: 72, height: 32, fontSize: 13) {
                            midi.setEnabled(!midi.isEnabled(device.name), for: device.name)
                        }
                        .accessibilityLabel(L("Use this controller"))
                        .accessibilityValue(midi.isEnabled(device.name) ? L("On") : L("Off"))
                    }
                    HStack(spacing: 6) {
                        Pad(label: L("Learn…"), symbol: "link", tint: skin.accent, role: .navigation, height: 32, fontSize: 12.5) { learning = device }
                            .fixedSize().disabled(!device.connected)
                        Pad(label: L("Forget every link"), tint: skin.text, role: .navigation, height: 32, fontSize: 12.5) { midi.forget(device.name) }
                            .fixedSize().disabled(!midi.hasLinks(for: device.name))
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) { Rectangle().fill(skin.edge).frame(height: 1) }
            }
        }
        }
        .sheet(item: $learning) { device in
            MidiLearnSheet(device: device, midi: midi)
        }
    }
}

// MARK: - The learning sheet

/// The commands of the booth, by group, each with the control that drives it. Click a command,
/// move a control, and it is linked.
struct MidiLearnSheet: View {
    let device: MidiControllerInfo
    @ObservedObject var midi: BoothMidi
    @Environment(\.dismiss) private var dismiss

    private struct Group: Identifiable {
        let title: String
        let targets: [MidiTarget]
        var id: String { title }
    }

    private var groups: [Group] {
        [
            Group(title: L("Deck A"), targets: Self.deckTargets(0)),
            Group(title: L("Deck B"), targets: Self.deckTargets(1)),
            Group(title: L("Mixer"), targets: [
                .action(.mix), .action(.quantize), .record,
                .crossfader, .roomVolume, .cueMix, .headphoneVolume
            ]),
            Group(title: L("Pads"), targets: [
                .action(.pad1), .action(.pad2), .action(.pad3), .action(.pad4),
                .action(.pad5), .action(.pad6), .action(.pad7), .action(.pad8)
            ]),
            Group(title: L("Music"), targets: [.nextTrack, .previousTrack, .browse])
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("Learn the controller")).font(.title3.bold())
                Spacer(minLength: 4)
                Text(device.name).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(L("Click a command, then move a button, a fader or a platter on the controller: the command follows it. Escape cancels."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(groups) { group in
                        Text(group.title).font(.headline).padding(.top, 7)
                        ForEach(group.targets, id: \.self) { target in row(target) }
                    }
                }
                .padding(.vertical, 2)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Done")) { midi.cancelLearning(); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 560, height: 640)
        .onExitCommand {
            if midi.learning != nil { midi.cancelLearning() } else { dismiss() }
        }
        .focusEffectDisabled()
    }

    private func row(_ target: MidiTarget) -> some View {
        let sources = midi.sources(for: target, device: device.name)
        let waiting = midi.isWaiting(to: target, on: device.name)
        return HStack(spacing: 6) {
            Button {
                midi.listen(to: target, on: device.name)
            } label: {
                HStack(spacing: 10) {
                    Text(Self.title(target)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(waiting ? L("Move a control on the controller…")
                                 : (sources.isEmpty ? "—" : sources.map(BoothMidi.label).joined(separator: ", ")))
                        .foregroundStyle(waiting ? Color.accentColor : Color.secondary)
                        .lineLimit(1)
                }
                .frame(minHeight: 30)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
                .background(waiting ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            if !sources.isEmpty {
                Button { midi.detach(target, device: device.name) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(L("Remove the link"))
            }
        }
        .frame(minHeight: 28)
        .contextMenu {
            Button(L("Remove the link"), role: .destructive) { midi.detach(target, device: device.name) }
                .disabled(sources.isEmpty)
        }
    }

    private static func deckTargets(_ number: Int) -> [MidiTarget] {
        let a = number == 0
        var targets: [MidiTarget] = [
            .action(a ? .cueA : .cueB),
            .action(a ? .playA : .playB),
            .action(a ? .syncA : .syncB),
            .action(a ? .loopA : .loopB),
            .action(a ? .tapA : .tapB),
            .action(a ? .slowA : .slowB),
            .action(a ? .fastA : .fastB),
            .action(a ? .loopInA : .loopInB),
            .action(a ? .loopOutA : .loopOutB),
            .action(a ? .loopExitA : .loopExitB),
            .action(a ? .jumpBackA : .jumpBackB),
            .action(a ? .jumpForwardA : .jumpForwardB),
            .action(a ? .slipA : .slipB),
            .action(a ? .rollQuarterA : .rollQuarterB),
            .action(a ? .rollHalfA : .rollHalfB),
            .action(a ? .rollOneA : .rollOneB),
            .action(a ? .rollTwoA : .rollTwoB)
        ]
        for slot in 0..<8 { targets.append(.mark(deck: number, slot: slot)) }
        targets.append(.keyLock(deck: number))
        targets.append(.headphones(deck: number))
        targets.append(.mixTo(deck: number))
        targets.append(.loadChosen(deck: number))
        targets.append(.volume(deck: number))
        targets.append(.gain(deck: number))
        targets.append(.high(deck: number))
        targets.append(.mid(deck: number))
        targets.append(.low(deck: number))
        targets.append(.filter(deck: number))
        targets.append(.tempo(deck: number))
        targets.append(.scratch(deck: number))
        targets.append(.platterNudge(deck: number))
        return targets
    }

    private static func title(_ target: MidiTarget) -> String {
        switch target {
        case .action(let action): return actionTitle(action)
        case .mark(_, let slot): return L("Mark %@", "\(slot + 1)")
        case .keyLock: return L("Key lock")
        case .headphones: return L("Headphones")
        case .mixTo(let number): return L("Mix to %@", number == 0 ? "A" : "B")
        case .loadChosen: return L("Load the chosen track")
        case .volume: return L("Volume")
        case .gain: return L("Gain")
        case .high: return L("Treble")
        case .mid: return L("Mids")
        case .low: return L("Bass")
        case .filter: return L("Filter")
        case .tempo: return L("Tempo")
        case .crossfader: return L("Crossfader")
        case .roomVolume: return L("Volume of the room")
        case .cueMix: return L("Cue/Mix")
        case .headphoneVolume: return L("Volume of the headphones")
        case .scratch: return L("Scratch")
        case .platterNudge: return L("Push or hold")
        case .browse: return L("Walk through the music")
        case .record: return L("Rec")
        case .nextTrack: return L("Next track in the music")
        case .previousTrack: return L("Previous track in the music")
        }
    }

    private static func actionTitle(_ action: BoothKeymap.Action) -> String {
        switch action {
        case .cueA, .cueB: return L("Cue")
        case .playA, .playB: return L("Play or pause")
        case .syncA, .syncB: return L("Sync")
        case .loopA, .loopB: return L("Loop")
        case .slowA, .slowB: return L("Hold back")
        case .fastA, .fastB: return L("Push")
        case .mix: return L("Mix now")
        case .loopInA, .loopInB: return L("Loop in")
        case .loopOutA, .loopOutB: return L("Loop out")
        case .loopExitA, .loopExitB: return L("Exit / Reloop")
        case .jumpBackA, .jumpBackB: return L("Jump back")
        case .jumpForwardA, .jumpForwardB: return L("Jump forward")
        case .slipA, .slipB: return L("Slip")
        case .rollQuarterA, .rollQuarterB: return L("Loop roll ¼")
        case .rollHalfA, .rollHalfB: return L("Loop roll ½")
        case .rollOneA, .rollOneB: return L("Loop roll 1")
        case .rollTwoA, .rollTwoB: return L("Loop roll 2")
        case .quantize: return L("Quantize")
        case .tapA, .tapB: return L("Tap the tempo")
        case .viewA: return L("Show deck A")
        case .viewBoth: return L("Show both decks")
        case .viewB: return L("Show deck B")
        case .pad1: return L("Pad %@", "1")
        case .pad2: return L("Pad %@", "2")
        case .pad3: return L("Pad %@", "3")
        case .pad4: return L("Pad %@", "4")
        case .pad5: return L("Pad %@", "5")
        case .pad6: return L("Pad %@", "6")
        case .pad7: return L("Pad %@", "7")
        case .pad8: return L("Pad %@", "8")
        }
    }
}
