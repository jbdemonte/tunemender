import Foundation
import SwiftUI
import TuneMenderCore

// MARK: - The scale of a gain

/// Where a gain sits in a tile, and the gain a place of the tile stands for. The top is the most,
/// the bottom the least; the handle stays inside the tile, so its travel is inset.
private enum GainScale {
    /// The room kept above the highest place of a handle and under its lowest.
    static let inset: CGFloat = 13
    static let knobSide: CGFloat = 14

    static func y(_ gain: Double, in height: CGFloat) -> CGFloat {
        let part = (gain + Equaliser.range) / (2 * Equaliser.range)
        return inset + CGFloat(1 - part) * (height - 2 * inset)
    }

    /// Near the middle is exactly nothing; elsewhere a tenth is the finest step.
    static func gain(at y: CGFloat, in height: CGFloat) -> Double {
        let travel = max(height - 2 * inset, 1)
        let part = (y - inset) / travel
        let raw = Equaliser.range - Double(part) * (2 * Equaliser.range)
        let bounded = min(max(raw, -Equaliser.range), Equaliser.range)
        if abs(bounded) < 0.5 { return 0 }
        return (bounded * 10).rounded() / 10
    }

    /// "+4.5", "−3", "0": how much is added or taken away, with a true minus sign.
    static func text(_ gain: Double) -> String {
        guard gain != 0 else { return "0" }
        var text = String(format: "%+.1f", gain)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text.replacingOccurrences(of: "-", with: "−")
    }
}

/// The handle of a band or of the preamp: a teal dot in a white ring, larger while it is held.
private struct GainKnob: View {
    let enabled: Bool
    let held: Bool

    var body: some View {
        let side = GainScale.knobSide + (held ? 4 : 0)
        Circle()
            .fill(enabled ? Color.brand : Color.gray)
            .overlay(Circle().strokeBorder(Color.white.opacity(enabled ? 0.95 : 0.6), lineWidth: 2))
            .frame(width: side, height: side)
    }
}

/// The value of the handle being dragged, beside it.
private struct GainBubble: View {
    let gain: Double

    var body: some View {
        Text(GainScale.text(gain))
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.black.opacity(0.8), in: Capsule())
            .fixedSize()
            .allowsHitTesting(false)
    }
}

// MARK: - The graph

/// The ten bands of the equaliser in one tile: one line through ten handles, from the bass at the
/// left to the treble at the right. A band is its whole column: dragging anywhere in it moves it.
struct EqualiserGraph: View {
    let equaliser: Equaliser
    let change: (_ band: Int, _ gain: Double) -> Void

    /// The band being dragged: the drag keeps it even when the pointer leaves its column.
    @State private var dragged: Int?
    @State private var hovered: Int?

    private static let count = Equaliser.frequencies.count

    private func column(at x: CGFloat, in width: CGFloat) -> Int {
        min(max(Int(x / max(width, 1) * CGFloat(Self.count)), 0), Self.count - 1)
    }

    private func centre(_ band: Int, in width: CGFloat) -> CGFloat {
        width * (CGFloat(band) + 0.5) / CGFloat(Self.count)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                // The column under the pointer: what a click or a drag would move.
                if let lit = dragged ?? hovered {
                    Rectangle().fill(Color.primary.opacity(0.06))
                        .frame(width: size.width / CGFloat(Self.count), height: size.height)
                        .offset(x: size.width * CGFloat(lit) / CGFloat(Self.count))
                }
                EqualiserLine(gains: equaliser.gains, enabled: equaliser.enabled).equatable()
                ForEach(equaliser.gains.indices, id: \.self) { band in
                    GainKnob(enabled: equaliser.enabled, held: dragged == band)
                        .position(x: centre(band, in: size.width), y: GainScale.y(equaliser.gains[band], in: size.height))
                }
                if let band = dragged {
                    let y = GainScale.y(equaliser.gains[band], in: size.height)
                    // Above the handle, or under it near the top of the tile.
                    GainBubble(gain: equaliser.gains[band])
                        .position(x: min(max(centre(band, in: size.width), 20), size.width - 20), y: y < 34 ? y + 22 : y - 22)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let band = dragged ?? column(at: drag.startLocation.x, in: size.width)
                        if dragged != band { dragged = band }
                        change(band, GainScale.gain(at: drag.location.y, in: size.height))
                    }
                    .onEnded { _ in dragged = nil }
            )
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                change(column(at: tap.location.x, in: size.width), 0)
            })
            .onContinuousHover { phase in
                switch phase {
                case .active(let place):
                    let band = column(at: place.x, in: size.width)
                    if hovered != band { hovered = band }
                case .ended:
                    hovered = nil
                }
            }
        }
        .background(Color.primary.opacity(0.06), in: shape)
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityChildren {
            ForEach(equaliser.gains.indices, id: \.self) { band in
                let gain = equaliser.gains[band]
                Rectangle()
                    .accessibilityLabel(frequencyLabel(Equaliser.frequencies[band]))
                    .accessibilityValue(String(format: "%+.1f dB", gain))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: change(band, min(gain + 1, Equaliser.range))
                        case .decrement: change(band, max(gain - 1, -Equaliser.range))
                        @unknown default: break
                        }
                    }
            }
        }
    }
}

/// What lies under the handles: a rail for each band, the line of “nothing changed”, and one smooth
/// line through the ten settings. Drawn again only when a setting changes.
private struct EqualiserLine: View, Equatable {
    let gains: [Double]
    let enabled: Bool

    var body: some View {
        Canvas { context, size in
            let count = gains.count
            guard count > 1 else { return }
            let zero = size.height / 2
            let step = size.width / CGFloat(count)
            var rails = Path()
            for band in 0..<count {
                let x = step * (CGFloat(band) + 0.5)
                rails.move(to: CGPoint(x: x, y: GainScale.inset))
                rails.addLine(to: CGPoint(x: x, y: size.height - GainScale.inset))
            }
            context.stroke(rails, with: .color(.primary.opacity(0.09)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            var middle = Path()
            middle.move(to: CGPoint(x: 0, y: zero))
            middle.addLine(to: CGPoint(x: size.width, y: zero))
            context.stroke(middle, with: .color(.primary.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

            let points = gains.enumerated().map { band, gain in
                CGPoint(x: step * (CGFloat(band) + 0.5), y: GainScale.y(gain, in: size.height))
            }
            // The slope at each handle: none where the line turns, so that it never goes past a handle.
            var slopes = Array(repeating: CGFloat(0), count: count)
            for band in 1..<(count - 1) {
                let before = (points[band].y - points[band - 1].y) / step
                let after = (points[band + 1].y - points[band].y) / step
                if before * after > 0 { slopes[band] = 2 * before * after / (before + after) }
            }
            // Flat from the edge of the tile to the first handle, and from the last one to the other edge.
            var line = Path()
            line.move(to: CGPoint(x: 0, y: points[0].y))
            line.addLine(to: points[0])
            for band in 1..<count {
                let from = points[band - 1], to = points[band]
                line.addCurve(to: to,
                              control1: CGPoint(x: from.x + step / 3, y: from.y + slopes[band - 1] * step / 3),
                              control2: CGPoint(x: to.x - step / 3, y: to.y - slopes[band] * step / 3))
            }
            line.addLine(to: CGPoint(x: size.width, y: points[count - 1].y))
            if enabled {
                var area = line
                area.addLine(to: CGPoint(x: size.width, y: zero))
                area.addLine(to: CGPoint(x: 0, y: zero))
                area.closeSubpath()
                context.fill(area, with: .color(Color.brand.opacity(0.22)))
            }
            context.stroke(line, with: .color(enabled ? Color.brand : Color.gray.opacity(0.7)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The name read out for a band of the equaliser.
private func frequencyLabel(_ frequency: Double) -> String {
    frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
}

// MARK: - The preamp

/// The preamp: one narrow tile at the left of the graph, the level of the whole sound.
struct EqualiserPreamp: View {
    let gain: Double
    let enabled: Bool
    let change: (Double) -> Void

    @State private var dragging = false
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        GeometryReader { geometry in
            let size = geometry.size
            let zero = size.height / 2
            let y = GainScale.y(gain, in: size.height)
            ZStack {
                Capsule().fill(Color.primary.opacity(0.09))
                    .frame(width: 2, height: size.height - 2 * GainScale.inset)
                Rectangle().fill(Color.primary.opacity(0.22))
                    .frame(width: 14, height: 1)
                if abs(zero - y) > 0.5 {
                    Capsule().fill(enabled ? Color.brand : Color.gray)
                        .frame(width: 4, height: abs(zero - y))
                        .position(x: size.width / 2, y: (zero + y) / 2)
                }
                GainKnob(enabled: enabled, held: dragging)
                    .position(x: size.width / 2, y: y)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        dragging = true
                        change(GainScale.gain(at: drag.location.y, in: size.height))
                    }
                    .onEnded { _ in dragging = false }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change(0) })
            // Over the graph beside it: the tile is too narrow for its value.
            .overlay(alignment: .topLeading) {
                if dragging {
                    GainBubble(gain: gain)
                        .position(x: size.width + 16, y: y)
                }
            }
        }
        .background(Color.primary.opacity(hovered || dragging ? 0.10 : 0.06), in: shape)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Preamp"))
        .accessibilityValue(String(format: "%+.1f dB", gain))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(min(gain + 1, Equaliser.range))
            case .decrement: change(max(gain - 1, -Equaliser.range))
            @unknown default: break
            }
        }
    }
}

// MARK: - Bands

/// The preamp and the graph side by side, and under them what each part is in plain words.
struct EqualiserBands: View {
    let equaliser: Equaliser
    let height: CGFloat
    /// Shown under the pointer on the name of the preamp, where the panel has no room for a note.
    var preampHelp: String?
    let change: (_ band: Int, _ gain: Double) -> Void
    let changePreamp: (Double) -> Void

    private static let preampWidth: CGFloat = 60

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                EqualiserPreamp(gain: equaliser.preamp, enabled: equaliser.enabled, change: changePreamp)
                    .frame(width: Self.preampWidth)
                    // Its value shows over the graph while it is dragged.
                    .zIndex(1)
                EqualiserGraph(equaliser: equaliser, change: change)
            }
            .frame(height: height)
            .opacity(equaliser.enabled ? 1 : 0.6)
            HStack(spacing: 8) {
                caption(L("Preamp"))
                    .frame(width: Self.preampWidth)
                    .help(preampHelp ?? "")
                // Three bands of bass, four of mids, three of treble.
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        caption(L("Bass")).frame(width: geometry.size.width * 0.3)
                        caption(L("Mids")).frame(width: geometry.size.width * 0.4)
                        caption(L("Treble")).frame(width: geometry.size.width * 0.3)
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(height: 12)
        }
    }

    /// The look of the small titles of the sidebar.
    private func caption(_ text: String) -> some View {
        Text(text).textCase(.uppercase)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - The panel

/// The two faces of the panel: the equaliser, and the rest of the sound. The side last looked at is
/// the same in the window and in the detached module, whose title bar holds this selector.
struct EqualiserTabs: View {
    @AppStorage("equaliserTab") private var tab = "equaliser"

    var body: some View {
        SegmentSwitch(items: [(title: L("Equaliser"), icon: "slider.vertical.3"),
                              (title: L("Sound"), icon: "speaker.wave.2")],
                      selected: tab == "sound" ? 1 : 0) { index in
            tab = index == 0 ? "equaliser" : "sound"
        }
    }
}

/// The switch of the equaliser as a button: lit and “On”, or grey and “Off”.
private struct PowerButton: View {
    @Binding var isOn: Bool
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button { isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "power").font(.callout.weight(.bold))
                Text(isOn ? L("On") : L("Off")).lineLimit(1)
            }
            .font(.body.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(isOn ? Color.brand : Color.primary.opacity(hovered ? 0.16 : 0.09), in: shape)
            .brightness(isOn && hovered ? 0.08 : 0)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovered = $0 }
        .accessibilityLabel(L("Equaliser"))
        .accessibilityValue(isOn ? L("On") : L("Off"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The whole equaliser: its switch, its presets, its graph and the note that explains it, and the
/// other ways to shape the sound beside them, under one selector.
struct EqualiserPanel: View {
    @ObservedObject var player: Player
    /// The height of the graph; the other side of the panel takes the same room.
    var graphHeight: CGFloat
    /// In the popover of the window; the module is too low for it and shows it as a help on the preamp.
    var showsNote = true
    /// In the popover of the window; the module has the selector in its title bar.
    var showsTabs = true

    @AppStorage("equaliserTab") private var tab = "equaliser"

    static let note = L("Raising a band lowers the whole volume by as much, so that nothing distorts. The preamp gives level back, or takes more away: raised too far, loud passages may distort. The equaliser plays the music through TuneMender's own sound engine.")

    private static let rowHeight: CGFloat = 34
    private static let albumHeight: CGFloat = 32
    private static let spacing: CGFloat = 8

    /// What both sides occupy under the selector: the presets, the graph and its captions, the album.
    private var bodyHeight: CGFloat {
        Self.rowHeight + graphHeight + 5 + 12 + Self.albumHeight + 2 * Self.spacing
    }

    private var isOn: Binding<Bool> {
        Binding(get: { player.heardEqualiser.enabled },
                set: { on in
                    var changed = player.heardEqualiser
                    changed.enabled = on
                    player.setHeardEqualiser(changed)
                })
    }

    /// On when the album of the track being played has its own setting.
    private var albumSetting: Binding<Bool> {
        Binding(get: { player.albumSettingActive },
                set: { player.setAlbumSetting($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            if showsTabs { EqualiserTabs() }
            if tab != "sound" {
                equaliserSide
                    .frame(height: bodyHeight, alignment: .top)
                if showsNote {
                    Text(Self.note)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                SoundShapingPanel(player: player)
                    .frame(height: bodyHeight, alignment: .top)
            }
        }
        .focusEffectDisabled()
    }

    @ViewBuilder private var equaliserSide: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            HStack(spacing: 8) {
                EqualiserPresetButton(player: player)
                Spacer(minLength: 8)
                Button(L("Reset")) { reset() }
                    .buttonStyle(.pill)
                    // Read whole in every language: the name of the preset gives way first.
                    .fixedSize()
                    .layoutPriority(1)
                    .disabled(player.heardEqualiser.isNeutral)
                PowerButton(isOn: isOn)
                    .layoutPriority(1)
            }
            .frame(height: Self.rowHeight)
            EqualiserBands(equaliser: player.heardEqualiser, height: graphHeight,
                           preampHelp: showsNote ? nil : Self.note,
                           change: { index, gain in
                               var changed = player.heardEqualiser
                               changed.set(gain, band: index)
                               // A hand on the curve wants to hear it: the equaliser turns itself on.
                               changed.enabled = true
                               player.setHeardEqualiser(changed)
                           },
                           changePreamp: { gain in
                               var changed = player.heardEqualiser
                               changed.setPreamp(gain)
                               changed.enabled = true
                               player.setHeardEqualiser(changed)
                           })
            // The setting belongs to the album being played, or is forgotten for it.
            if player.currentAlbumKey != nil {
                Toggle(isOn: albumSetting) {
                    HStack(spacing: 8) {
                        Text(L("Keep this setting for this album"))
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .layoutPriority(1)
                        Text(player.albumName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .toggleStyle(.switch)
                .tint(.brand)
                .padding(.leading, 12).padding(.trailing, 8)
                .frame(height: Self.albumHeight)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func reset() {
        var changed = player.heardEqualiser
        changed.gains = Array(repeating: 0, count: Equaliser.frequencies.count)
        changed.setPreamp(0)
        player.setHeardEqualiser(changed)
    }
}

// MARK: - The other ways to shape the sound

/// A few choices side by side, all in sight: the one in use is lit, in teal when it changes the sound.
/// Where the names are too long for the row, a menu takes their place.
private struct Choices<Value: Hashable>: View {
    let name: String
    let options: [(value: Value, title: String)]
    /// The choice that changes nothing.
    let off: Value
    @Binding var selection: Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    ChoiceSegment(title: option.title, selected: selection == option.value, lit: option.value != off) {
                        selection = option.value
                    }
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Picker("", selection: $selection) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index].title).tag(options[index].value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(name)
        }
    }
}

private struct ChoiceSegment: View {
    let title: String
    let selected: Bool
    /// In teal when chosen: it changes the sound.
    let lit: Bool
    let action: () -> Void
    @State private var hovered = false

    private var fill: Color {
        if selected { return lit ? Color.brand : Color.primary.opacity(0.18) }
        return hovered ? Color.primary.opacity(0.08) : .clear
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, minHeight: 24)
                .foregroundStyle(selected ? (lit ? Color.white : Color.primary) : (hovered ? Color.primary : Color.secondary))
                .background(fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}

/// Night listening, headphones, room, balance, mono, speed and pitch: one row each, the choices in
/// sight, and under them a line that says what the row under the pointer does.
struct SoundShapingPanel: View {
    @ObservedObject var player: Player

    /// The help of the row under the pointer.
    @State private var hint: String?

    private static let rowHeight: CGFloat = 28
    private static let labelWidth: CGFloat = 104
    private static let nightHelp = L("Loud passages are turned down and quiet ones up, so that a low volume stays clear.")
    private static let headphonesHelp = L("Brings a little of each side into the other, as speakers do. For old records with instruments far left or right.")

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

    private var night: Binding<SoundShaping.Night> {
        Binding(get: { player.shaping.night },
                set: { value in change { $0.night = value } })
    }

    private var room: Binding<SoundShaping.Room> {
        Binding(get: { player.shaping.room },
                set: { value in change { $0.room = value } })
    }

    private var headphones: Binding<SoundShaping.Headphones> {
        Binding(get: { player.shaping.headphones },
                set: { value in change { $0.headphones = value } })
    }

    /// Everything back to neutral. The protection is a setting of its own and stays as it is.
    private func reset() {
        var neutral = SoundShaping()
        neutral.limiter = player.shaping.limiter
        player.setShaping(neutral)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// One setting and its help: said in the line under the rows while the pointer is on it.
    private func explained<Content: View>(_ help: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hint = help } else if hint == help { hint = nil }
            }
            .help(help)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            explained(Self.nightHelp) {
                label(L("Night listening")).frame(width: Self.labelWidth, alignment: .leading)
                Choices(name: L("Night listening"),
                        options: [(SoundShaping.Night.off, L("Off")), (.light, L("Light")), (.strong, L("Strong"))],
                        off: .off, selection: night)
            }
            explained(Self.headphonesHelp) {
                label(L("Headphones")).frame(width: Self.labelWidth, alignment: .leading)
                Choices(name: L("Headphones"),
                        options: [(SoundShaping.Headphones.off, L("Off")), (.light, L("Gentle")), (.strong, L("Strong"))],
                        off: .off, selection: headphones)
            }
            explained(L("Adds the sound of a room around the music.")) {
                label(L("Room")).frame(width: Self.labelWidth, alignment: .leading)
                Choices(name: L("Room"),
                        options: [(SoundShaping.Room.off, L("Off")), (.small, L("Small room")),
                                  (.large, L("Large room")), (.hall, L("Concert hall"))],
                        off: .off, selection: room)
            }
            HStack(spacing: 14) {
                explained(L("Makes one side louder than the other. Double-click to go back to the middle.")) {
                    label(L("Balance")).frame(width: Self.labelWidth, alignment: .leading)
                    value(L("Left"))
                    ZStack {
                        Slider(value: balance, in: -1...1)
                            .controlSize(.small)
                            .tint(.brand)
                            .accessibilityLabel(L("Balance"))
                        // The mark of the middle, where the slider holds for an instant.
                        Rectangle().fill(Color.primary.opacity(0.25))
                            .frame(width: 1, height: 6)
                            .allowsHitTesting(false)
                    }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.balance = 0 } })
                    value(L("Right"))
                }
                explained(L("Both sides play the same sound. For one earphone, or one speaker.")) {
                    Toggle(isOn: mono) { label(L("Mono")) }
                        .toggleStyle(.switch)
                        .tint(.brand)
                        .fixedSize()
                        .accessibilityLabel(L("Mono"))
                }
            }
            explained(L("Changes how fast the track plays, without changing its pitch. Double-click to play as recorded.")) {
                label(L("Speed")).frame(width: Self.labelWidth, alignment: .leading)
                Slider(value: speed, in: 0.5...2)
                    .controlSize(.small)
                    .tint(.brand)
                    .accessibilityLabel(L("Speed"))
                    .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.speed = 1 } })
                value(ShapingText.speed(player.shaping.speed)).frame(width: 40, alignment: .trailing)
            }
            explained(L("Higher or lower, in semitones, without changing the speed.")) {
                label(L("Pitch")).frame(width: Self.labelWidth, alignment: .leading)
                Slider(value: pitch, in: -12...12)
                    .controlSize(.small)
                    .tint(.brand)
                    .accessibilityLabel(L("Pitch"))
                    .simultaneousGesture(TapGesture(count: 2).onEnded { _ in change { $0.pitch = 0 } })
                value(ShapingText.pitch(player.shaping.pitch)).frame(width: 40, alignment: .trailing)
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(hint == nil ? Color.secondary : Color.brand)
                Text(hint ?? L("Point at a setting to see what it does."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(L("Reset")) { reset() }
                    .buttonStyle(.pill)
                    .fixedSize()
                    .disabled(player.shaping.isNeutral)
            }
            .frame(height: 34)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Presets

/// The preset being heard, on a button that opens all of them.
struct EqualiserPresetButton: View {
    @ObservedObject var player: Player
    @EnvironmentObject private var visual: Visual
    @Environment(\.isEnabled) private var enabled
    @State private var shown = false

    var body: some View {
        let equaliser = player.heardEqualiser
        let title = equaliser.preset?.title ?? player.equaliserPresets.matching(equaliser.gains).first?.name ?? L("Custom")
        Button { shown.toggle() } label: {
            MenuChip(title: title, icon: "music.note.list")
        }
        .buttonStyle(.plain)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            EqualiserPresetsPopover(player: player)
                .environmentObject(visual)
                // Over the modules of the detached player, whichever was shown last.
                .background(WindowOnTop())
        }
        .onChange(of: enabled) { _, enabled in
            if !enabled { shown = false }
        }
        #if DEBUG
        // For screen captures while developing: TUNEMENDER_SHOW=equaliser.presets opens the presets too.
        .onAppear {
            if ProcessInfo.processInfo.environment["TUNEMENDER_SHOW"]?.contains("equaliser.presets") == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { shown = true }
            }
        }
        #endif
    }
}

/// The presets, to try one after the other: the twelve of origin, the listener's own with the way
/// to delete each, and the field that keeps the setting being heard under a name.
private struct EqualiserPresetsPopover: View {
    @ObservedObject var player: Player
    @EnvironmentObject private var visual: Visual
    @State private var name = ""

    private var cleaned: String? { EqualiserPresets.cleaned(name) }
    private var existing: EqualiserPresets.Saved? { cleaned.flatMap { player.equaliserPresets.saved(named: $0) } }
    private var full: Bool { cleaned != nil && existing == nil && player.equaliserPresets.all.count >= EqualiserPresets.countLimit }
    /// The curve being heard, when it is already one of the listener's own: saving it again renames it.
    private var mine: EqualiserPresets.Saved? {
        player.heardEqualiser.preset == nil ? player.equaliserPresets.matching(player.heardEqualiser.gains).first : nil
    }
    /// The name the curve being heard already has, its own or that of a preset of origin.
    private var named: String? { player.heardEqualiser.preset?.title ?? mine?.name }
    /// The saved curve the name typed would rename.
    private var renamed: EqualiserPresets.Saved? { cleaned == nil ? nil : mine }
    private var canSave: Bool {
        guard cleaned != nil else { return false }
        // A preset of origin keeps its name; one of the listener's takes any name no other has.
        if player.heardEqualiser.preset != nil { return false }
        if let mine { return existing == nil || existing?.id == mine.id }
        return !full
    }
    @State private var deleting: UUID?

    var body: some View {
        let preset = player.heardEqualiser.preset
        let currentSaved = preset == nil ? player.equaliserPresets.matching(player.heardEqualiser.gains).first : nil
        let saved = player.equaliserPresets.all
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(Equaliser.Preset.allCases, id: \.rawValue) { item in
                    PresetTile(title: item.title, selected: preset == item) { choose(item.gains) }
                }
            }
            if !saved.isEmpty {
                Divider()
                let rows = LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(saved) { item in
                        SavedPresetTile(title: item.name, selected: currentSaved?.id == item.id, asking: deleting == item.id,
                                        choose: { deleting = nil; choose(item.gains) },
                                        ask: { deleting = item.id },
                                        cancel: { deleting = nil },
                                        delete: { deleting = nil; player.deleteEqualiserPreset(item.id) })
                    }
                }
                // A long list scrolls instead of leaving the screen.
                if saved.count > 10 { ScrollView { rows }.frame(height: 184) } else { rows }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("", text: $name, prompt: Text(L("Name of the preset")))
                    .textFieldStyle(.field)
                    .onSubmit { save() }
                    .onChange(of: name) { _, value in
                        if value.count > EqualiserPresets.nameLimit {
                            name = String(value.prefix(EqualiserPresets.nameLimit))
                        }
                    }
                    .accessibilityLabel(L("Name of the preset"))
                Button(renamed != nil ? L("Rename") : existing == nil ? L("Save") : L("Replace")) { save() }
                    .buttonStyle(.pill(.primary))
                    .fixedSize()
                    .disabled(!canSave)
            }
            if let named, cleaned != nil {
                // One curve, one name: saved again under another, only the first would ever light up.
                Text(preset == nil ? L("This setting is already called “%@”. Type another name to rename it.", named)
                                                     : L("This setting is the preset “%@”: it already has a name.", named))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if full {
                Text(L("There are already %@ presets. Delete one first.", "50"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(width: 340)
        .focusEffectDisabled()
        // The keys go to the field, not to the player, while the presets are open.
        .onAppear { visual.presetNaming = true }
        .onDisappear { visual.presetNaming = false }
    }

    /// The popover stays open: the presets are heard one after the other.
    private func choose(_ gains: [Double]) {
        var changed = player.heardEqualiser
        changed.gains = gains
        // A preset is chosen to be heard: the equaliser turns itself on.
        changed.enabled = true
        player.setHeardEqualiser(changed)
    }

    private func save() {
        guard canSave, let cleaned = self.cleaned else { return }
        if let mine {
            if player.renameEqualiserPreset(mine.id, to: cleaned) { name = "" }
        } else if player.saveEqualiserPreset(named: cleaned) { name = "" }
    }
}

/// One preset in the popover: a wide button, in teal when it is the one being heard.
private struct PresetTile: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(selected ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.brand : Color.primary.opacity(hovered ? 0.15 : 0.08),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}

/// One of the listener's own presets: the same tile as the others, with a bin that shows under the
/// pointer, and a question before the preset is gone.
private struct SavedPresetTile: View {
    let title: String
    let selected: Bool
    let asking: Bool
    let choose: () -> Void
    let ask: () -> Void
    let cancel: () -> Void
    let delete: () -> Void
    @State private var hovered = false

    var body: some View {
        if asking {
            HStack(spacing: 4) {
                Button(action: delete) {
                    Label(L("Delete"), systemImage: "trash")
                        .font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .foregroundStyle(.white)
                        .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Delete “%@”", title))
                .accessibilityLabel(L("Delete “%@”", title))
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Cancel"))
                .accessibilityLabel(L("Cancel"))
            }
        } else {
            PresetTile(title: title, selected: selected, action: choose)
                .overlay(alignment: .trailing) {
                    if hovered {
                        Button(action: ask) {
                            Image(systemName: "trash").font(.system(size: 12, weight: .medium))
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .frame(width: 30, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L("Delete “%@”", title))
                        .accessibilityLabel(L("Delete “%@”", title))
                    }
                }
                .onHover { hovered = $0 }
        }
    }
}

/// Puts the window it is in over the floating modules: a popover of one module must not open under another.
private struct WindowOnTop: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.level = .popUpMenu
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
