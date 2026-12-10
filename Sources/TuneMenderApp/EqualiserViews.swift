import Foundation
import SwiftUI
import TuneMenderCore

// MARK: - Bands

/// The ten bands of the equaliser, and the preamp before them, with the scale of their gains at the left.
struct EqualiserBands: View {
    let preamp: Double
    let gains: [Double]
    let enabled: Bool
    var trackHeight: CGFloat = 140
    /// Shown under the pointer on the title of the preamp, where the panel has no room for a note.
    var preampHelp: String?
    let change: (_ band: Int, _ gain: Double) -> Void
    let changePreamp: (Double) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("+12")
                Spacer(minLength: 0)
                Text("0")
                Spacer(minLength: 0)
                Text("-12")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 26, height: trackHeight, alignment: .trailing)
            // The value shown above each band while it is dragged keeps the same room.
            .padding(.top, 15)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 4) {
                EqualiserBand(label: L("Preamp"), gain: preamp, enabled: enabled,
                              trackHeight: trackHeight, help: preampHelp, shrinkLabel: true, change: changePreamp)
                    // Its name is a word, wider than a frequency: it is given the room to be read whole.
                    .frame(width: 48)
                // The preamp is set apart from the ten bands, which keep their own curve.
                Rectangle().fill(Color.primary.opacity(0.15))
                    .frame(width: 1, height: trackHeight)
                    .padding(.top, 15)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
                ForEach(Equaliser.frequencies.indices, id: \.self) { index in
                    EqualiserBand(label: frequencyLabel(Equaliser.frequencies[index]),
                                  gain: index < gains.count ? gains[index] : 0,
                                  enabled: enabled, trackHeight: trackHeight, help: nil, shrinkLabel: false,
                                  change: { gain in change(index, gain) })
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// One band of the equaliser: a vertical track, a round handle to drag, and its name below.
struct EqualiserBand: View {
    let label: String
    let gain: Double
    let enabled: Bool
    var trackHeight: CGFloat = 140
    /// Shown under the pointer on the name, when the panel has no room for a note.
    var help: String?
    /// The name may be longer than the band: “Preamp”, in a narrow module.
    var shrinkLabel = false
    let change: (Double) -> Void

    @State private var dragging = false

    private static let knobSide: CGFloat = 16

    /// Where the middle of the handle sits, in the track.
    private func knobY(in height: CGFloat) -> CGFloat {
        let part = (gain + Equaliser.range) / (2 * Equaliser.range)
        return Self.knobSide / 2 + CGFloat(1 - part) * (height - Self.knobSide)
    }

    /// The gain at a place of the track: the top is the highest, the bottom the lowest, near the
    /// middle is silence. The handle stays inside the track, so its travel is inset by half of it.
    private func value(at y: CGFloat, in height: CGFloat) -> Double {
        let travel = max(height - Self.knobSide, 1)
        let part = (y - Self.knobSide / 2) / travel
        let raw = Equaliser.range - Double(part) * (2 * Equaliser.range)
        let bounded = min(max(raw, -Equaliser.range), Equaliser.range)
        if abs(bounded) < 0.5 { return 0 }
        return (bounded * 10).rounded() / 10
    }

    var body: some View {
        VStack(spacing: 3) {
            // Shown while the band is dragged, and nothing otherwise.
            Text(String(format: "%+.1f dB", gain))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .opacity(dragging ? 1 : 0)
                .frame(height: 12)
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let middle = height / 2
                let y = knobY(in: height)
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                    Rectangle()
                        .fill(Color.primary.opacity(0.18))
                        .frame(height: 1)
                    if abs(middle - y) > 0.5 {
                        Capsule()
                            .fill(Color.brand)
                            .frame(width: 4, height: abs(middle - y))
                            .position(x: width / 2, y: (middle + y) / 2)
                    }
                    Circle()
                        .fill(Color.brand)
                        .frame(width: Self.knobSide, height: Self.knobSide)
                        .position(x: width / 2, y: y)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            dragging = true
                            change(value(at: drag.location.y, in: height))
                        }
                        .onEnded { _ in dragging = false }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change(0) })
            }
            .frame(height: trackHeight)
            labelText
        }
        .frame(minWidth: 28)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%+.1f dB", gain))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(min(gain + 1, Equaliser.range))
            case .decrement: change(max(gain - 1, -Equaliser.range))
            @unknown default: break
            }
        }
    }

    @ViewBuilder private var labelText: some View {
        if let help {
            labelBody.help(help)
        } else {
            labelBody
        }
    }

    private var labelBody: some View {
        Text(label)
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(shrinkLabel ? 0.8 : 1)
    }
}

/// The name shown under a band of the equaliser.
private func frequencyLabel(_ frequency: Double) -> String {
    switch Int(frequency) {
    case 1000: return "1k"
    case 2000: return "2k"
    case 4000: return "4k"
    case 8000: return "8k"
    case 16000: return "16k"
    default: return "\(Int(frequency))"
    }
}

// MARK: - The panel

/// The whole equaliser: its switch, its presets, its bands and the note that explains it, and the
/// other ways to shape the sound beside them, under one selector.
struct EqualiserPanel: View {
    @ObservedObject var player: Player
    var trackHeight: CGFloat
    /// In the popover of the window; the module is too low for it and shows it as a help on the preamp.
    var showsNote = true

    private enum Tab: String, Hashable { case equaliser, sound }
    /// The side last looked at, the same in the window and in the detached module.
    @AppStorage("equaliserTab") private var tab: Tab = .equaliser

    static let note = L("Raising a band lowers the whole volume by as much, so that nothing distorts. The preamp gives level back, or takes more away: raised too far, loud passages may distort. The equaliser plays the music through TuneMender's own sound engine.")

    private var isOn: Binding<Bool> {
        Binding(get: { player.equaliser.enabled },
                set: { on in
                    var changed = player.equaliser
                    changed.enabled = on
                    player.setEqualiser(changed)
                })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                // The two faces of the panel: the equaliser, and the rest of the sound.
                Picker("", selection: $tab) {
                    Text(L("Equaliser")).tag(Tab.equaliser)
                    Text(L("Sound")).tag(Tab.sound)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(minHeight: 28)
                if tab == .equaliser {
                    Toggle(L("On"), isOn: isOn)
                        .toggleStyle(.switch)
                        .fixedSize()
                        .frame(minHeight: 28)
                    EqualiserPresetMenu(player: player)
                        .frame(minHeight: 28)
                    Spacer(minLength: 8)
                    Button(L("Reset")) { reset() }
                        .disabled(player.equaliser.isNeutral)
                } else {
                    Spacer(minLength: 8)
                    Button(L("Reset")) { resetShaping() }
                        .disabled(player.shaping == SoundShaping())
                }
            }
            if tab == .equaliser {
                EqualiserBands(preamp: player.equaliser.preamp,
                               gains: player.equaliser.gains,
                               enabled: player.equaliser.enabled,
                               trackHeight: trackHeight,
                               preampHelp: showsNote ? nil : Self.note,
                               change: { index, gain in
                                   var changed = player.equaliser
                                   changed.set(gain, band: index)
                                   player.setEqualiser(changed)
                               },
                               changePreamp: { gain in
                                   var changed = player.equaliser
                                   changed.setPreamp(gain)
                                   player.setEqualiser(changed)
                               })
                if showsNote {
                    Text(Self.note).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                // The same height as the bands: the panel never scrolls.
                SoundShapingPanel(player: player, height: trackHeight + 30)
            }
        }
        .focusEffectDisabled()
    }

    private func reset() {
        var changed = player.equaliser
        changed.gains = Array(repeating: 0, count: Equaliser.frequencies.count)
        changed.setPreamp(0)
        player.setEqualiser(changed)
    }

    /// Everything else back to neutral, the limiter on.
    private func resetShaping() {
        player.setShaping(SoundShaping())
    }
}

// MARK: - The other ways to shape the sound

/// Balance, mono, speed, pitch, night listening, room and protection, in two columns of compact
/// rows as high as the bands of the equaliser.
struct SoundShapingPanel: View {
    @ObservedObject var player: Player
    /// The height of the bands at this size, so that the two faces of the panel are alike.
    var height: CGFloat

    private static let rowHeight: CGFloat = 28

    private func change(_ body: (inout SoundShaping) -> Void) {
        var shaped = player.shaping
        body(&shaped)
        player.setShaping(shaped)
    }

    private var balance: Binding<Double> {
        Binding(get: { player.shaping.balance },
                set: { value in change { $0.balance = value } })
    }

    private var speed: Binding<Double> {
        Binding(get: { player.shaping.speed },
                set: { value in change { $0.speed = value } })
    }

    private var pitch: Binding<Double> {
        Binding(get: { player.shaping.pitch },
                set: { value in change { $0.pitch = value } })
    }

    private var mono: Binding<Bool> {
        Binding(get: { player.shaping.mono },
                set: { on in change { $0.mono = on } })
    }

    private var limiter: Binding<Bool> {
        Binding(get: { player.shaping.limiter },
                set: { on in change { $0.limiter = on } })
    }

    private var night: Binding<SoundShaping.Night> {
        Binding(get: { player.shaping.night },
                set: { value in change { $0.night = value } })
    }

    private var room: Binding<SoundShaping.Room> {
        Binding(get: { player.shaping.room },
                set: { value in change { $0.room = value } })
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                balanceRow
                monoRow
                speedRow
                pitchRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                nightRow
                roomRow
                limiterRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: max(height, 118), alignment: .top)
    }

    private var balanceRow: some View {
        HStack(spacing: 6) {
            label(L("Balance")).frame(width: 62, alignment: .leading)
            Text(L("Left")).font(.system(size: 9)).foregroundStyle(.secondary)
            ZStack {
                Slider(value: balance, in: -1...1)
                    .controlSize(.mini)
                    .frame(height: Self.rowHeight)
                    .accessibilityLabel(L("Balance"))
                // The mark of the middle, where the slider holds for an instant.
                Rectangle().fill(Color.primary.opacity(0.25))
                    .frame(width: 1, height: 6)
                    .allowsHitTesting(false)
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.balance = 0 } })
            Text(L("Right")).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(height: Self.rowHeight)
        .help(L("Makes one side louder than the other. Double-click to go back to the middle."))
    }

    private var monoRow: some View {
        HStack(spacing: 6) {
            label(L("Mono"))
            Spacer(minLength: 4)
            Toggle("", isOn: mono).labelsHidden().toggleStyle(.switch).fixedSize()
                .accessibilityLabel(L("Mono"))
        }
        .frame(height: Self.rowHeight)
        .help(L("Both sides play the same sound. For one earphone, or one speaker."))
    }

    private var speedRow: some View {
        HStack(spacing: 6) {
            label(L("Speed")).frame(width: 62, alignment: .leading)
            Slider(value: speed, in: 0.5...2)
                .controlSize(.mini)
                .frame(height: Self.rowHeight)
                .accessibilityLabel(L("Speed"))
                .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.speed = 1 } })
            Text(ShapingText.speed(player.shaping.speed))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .frame(height: Self.rowHeight)
        .help(L("Changes how fast the track plays, without changing its pitch. Double-click to play as recorded."))
    }

    private var pitchRow: some View {
        HStack(spacing: 6) {
            label(L("Pitch")).frame(width: 62, alignment: .leading)
            Slider(value: pitch, in: -12...12)
                .controlSize(.mini)
                .frame(height: Self.rowHeight)
                .accessibilityLabel(L("Pitch"))
                .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.pitch = 0 } })
            Text(ShapingText.pitch(player.shaping.pitch))
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .frame(height: Self.rowHeight)
        .help(L("Higher or lower, in semitones, without changing the speed."))
    }

    private var nightRow: some View {
        HStack(spacing: 6) {
            label(L("Night listening"))
            Spacer(minLength: 4)
            Picker("", selection: night) {
                Text(L("Off")).tag(SoundShaping.Night.off)
                Text(L("Light")).tag(SoundShaping.Night.light)
                Text(L("Strong")).tag(SoundShaping.Night.strong)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(minHeight: 28)
            .accessibilityLabel(L("Night listening"))
        }
        .frame(height: Self.rowHeight)
        .help(L("Loud passages are turned down and quiet ones up, so that a low volume stays clear."))
    }

    private var roomRow: some View {
        HStack(spacing: 6) {
            label(L("Room"))
            Spacer(minLength: 4)
            Picker("", selection: room) {
                Text(L("Off")).tag(SoundShaping.Room.off)
                Text(L("Small room")).tag(SoundShaping.Room.small)
                Text(L("Large room")).tag(SoundShaping.Room.large)
                Text(L("Concert hall")).tag(SoundShaping.Room.hall)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(minHeight: 28)
            .accessibilityLabel(L("Room"))
        }
        .frame(height: Self.rowHeight)
        .help(L("Adds the sound of a room around the music."))
    }

    private var limiterRow: some View {
        HStack(spacing: 6) {
            label(L("Protect from distortion"))
            Spacer(minLength: 4)
            Toggle("", isOn: limiter).labelsHidden().toggleStyle(.switch).fixedSize()
                .accessibilityLabel(L("Protect from distortion"))
        }
        .frame(height: Self.rowHeight)
        .help(L("Holds back the peaks that the equaliser or the preamp would push too far."))
    }
}

// MARK: - Presets

/// The menu of the presets of the equaliser: the twelve of origin, the listener's own, and the ways
/// to save or delete one.
struct EqualiserPresetMenu: View {
    @ObservedObject var player: Player
    @EnvironmentObject private var visual: Visual
    @State private var naming = false

    private var matchedSaved: EqualiserPresets.Saved? {
        player.equaliserPresets.match(player.equaliser.gains)
    }

    /// The listener's preset being heard, when the curve is no preset of origin.
    private var currentSaved: EqualiserPresets.Saved? {
        player.equaliser.preset == nil ? matchedSaved : nil
    }

    private var title: String {
        if let preset = player.equaliser.preset { return preset.title }
        if let saved = matchedSaved { return saved.name }
        return L("Custom")
    }

    var body: some View {
        Menu {
            ForEach(Equaliser.Preset.allCases, id: \.rawValue) { item in
                Button { choose(item) } label: {
                    if player.equaliser.preset == item {
                        Label(item.title, systemImage: "checkmark")
                    } else {
                        Text(item.title)
                    }
                }
            }
            if !player.equaliserPresets.all.isEmpty {
                Divider()
                ForEach(player.equaliserPresets.all) { saved in
                    Button { choose(saved) } label: {
                        if currentSaved?.id == saved.id {
                            Label(saved.name, systemImage: "checkmark")
                        } else {
                            Text(saved.name)
                        }
                    }
                }
            }
            Divider()
            // Once the menu has closed: a popover asked for while it is still tracking does not open.
            Button(L("Save as a preset…")) { DispatchQueue.main.async { naming = true } }
            if let saved = currentSaved {
                Button(role: .destructive) {
                    player.deleteEqualiserPreset(saved.id)
                } label: {
                    Text(L("Delete “%@”", saved.name))
                }
            }
        } label: {
            Text(title).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .lineLimit(1)
        .popover(isPresented: $naming, arrowEdge: .bottom) {
            SavePresetPopover(player: player, name: currentSaved?.name ?? "") { naming = false }
                .environmentObject(visual)
        }
    }

    private func choose(_ preset: Equaliser.Preset) {
        var changed = player.equaliser
        changed.gains = preset.gains
        player.setEqualiser(changed)
    }

    private func choose(_ saved: EqualiserPresets.Saved) {
        var changed = player.equaliser
        changed.gains = saved.gains
        player.setEqualiser(changed)
    }
}

/// The field that names the curve being heard, and saves it or replaces the preset of that name.
private struct SavePresetPopover: View {
    @ObservedObject var player: Player
    @EnvironmentObject private var visual: Visual
    @State private var name: String
    @FocusState private var focused: Bool
    private let initialName: String
    let close: () -> Void

    init(player: Player, name: String, close: @escaping () -> Void) {
        _player = ObservedObject(wrappedValue: player)
        let cleaned = String(name.prefix(EqualiserPresets.nameLimit))
        _name = State(initialValue: cleaned)
        initialName = cleaned
        self.close = close
    }

    private var cleaned: String? { EqualiserPresets.cleaned(name) }
    private var existing: EqualiserPresets.Saved? { cleaned.flatMap { player.equaliserPresets.saved(named: $0) } }
    private var full: Bool { cleaned != nil && existing == nil && player.equaliserPresets.all.count >= EqualiserPresets.countLimit }
    private var canSave: Bool { cleaned != nil && !full }
    private var buttonTitle: String { existing == nil ? L("Save") : L("Replace") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Name of the preset")).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(L("Name of the preset"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { save() }
                .onChange(of: name) { _, value in
                    if value.count > EqualiserPresets.nameLimit {
                        name = String(value.prefix(EqualiserPresets.nameLimit))
                    }
                }
            if full {
                Text(L("There are already %@ presets. Delete one first.", "50"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 8)
                Button(L("Cancel")) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(buttonTitle) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(14)
        .frame(width: 340)
        .buttonStyle(.pill)
        .focusEffectDisabled()
        .onAppear {
            // Presented again: the field starts from the name of the preset being heard.
            name = initialName
            visual.presetNaming = true
            // The field takes the keys once the popover is on screen.
            DispatchQueue.main.async { focused = true }
        }
        .onDisappear { visual.presetNaming = false }
    }

    private func save() {
        guard canSave, let cleaned = self.cleaned else { return }
        guard player.saveEqualiserPreset(named: cleaned) else { return }
        close()
    }
}
