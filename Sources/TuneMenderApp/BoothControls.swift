import SwiftUI
import TuneMenderCore

// MARK: - Skins

/// How the booth is dressed: colours, materials and type. A skin is a list of values and nothing
/// else: the controls stay where they are, only their look changes.
struct BoothSkin: Identifiable, Equatable {
    let id: String
    let name: String
    /// Behind everything, from top to bottom.
    var backdrop: [Color]
    /// The plates the decks and the mixer are set in.
    var plate: [Color]
    var edge: Color
    var corner: CGFloat = 14
    var text: Color
    var dim: Color
    /// The colour of each deck, and of what belongs to neither.
    var deckA: Color
    var deckB: Color
    var accent: Color
    var knob: [Color]
    var knobMark: Color
    var cap: [Color]
    var slot: Color
    var buttonFace: Color
    /// The little screens: their ground and their writing.
    var screen: Color
    var screenText: Color
    /// The record and the wheel.
    var disc: [Color]
    var groove: Color
    var metal: [Color]
    var waveLow: Color
    var waveMid: Color
    var waveHigh: Color
    var design: Font.Design = .default
    /// How much lit things glow, from 0 to 1.
    var glow: Double = 0.5
    var screws = false
    var scheme: ColorScheme = .dark

    func tint(_ deck: Int) -> Color { deck == 0 ? deckA : deckB }
    /// Its name, in the language of the app.
    var title: String {
        switch id {
        case "steel": return L("Brushed steel")
        case "studio": return L("Walnut & brass")
        case "neon": return L("Neon")
        case "sorbet": return L("Sorbet")
        case "terminal": return L("Terminal")
        default: return L("Night club")
        }
    }
    /// The ground of a list set in a plate.
    var well: Color { scheme == .dark ? screen.opacity(0.55) : Color.black.opacity(0.06) }

    static let all: [BoothSkin] = [night, steel, studio, neon, sorbet, terminal]
    static func named(_ id: String) -> BoothSkin { all.first { $0.id == id } ?? night }

    /// Dark graphite, cold lights: the booth of a club at night.
    static let night = BoothSkin(
        id: "night", name: "Night club",
        backdrop: [Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.02, green: 0.02, blue: 0.04)],
        plate: [Color(red: 0.13, green: 0.14, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.12)],
        edge: Color.white.opacity(0.09), text: Color(white: 0.94), dim: Color(white: 0.55),
        deckA: Color(red: 0.16, green: 0.78, blue: 0.95), deckB: Color(red: 0.98, green: 0.36, blue: 0.62), accent: Color(red: 0.99, green: 0.76, blue: 0.22),
        knob: [Color(white: 0.30), Color(white: 0.10)], knobMark: .white, cap: [Color(white: 0.85), Color(white: 0.45)],
        slot: Color.black.opacity(0.6), buttonFace: Color(white: 0.17), screen: Color(red: 0.03, green: 0.04, blue: 0.06), screenText: Color(white: 0.95),
        disc: [Color(white: 0.09), Color(white: 0.02)], groove: Color.white.opacity(0.07), metal: [Color(white: 0.55), Color(white: 0.20)],
        waveLow: Color(red: 0.20, green: 0.45, blue: 1.0), waveMid: Color(red: 1.0, green: 0.62, blue: 0.20), waveHigh: Color(white: 0.96), glow: 0.7)

    /// Brushed metal in daylight, black knobs, orange lamps.
    static let steel = BoothSkin(
        id: "steel", name: "Brushed steel",
        backdrop: [Color(white: 0.78), Color(white: 0.62)],
        plate: [Color(white: 0.90), Color(white: 0.78)],
        edge: Color.black.opacity(0.18), corner: 8, text: Color(white: 0.12), dim: Color(white: 0.40),
        deckA: Color(red: 0.95, green: 0.45, blue: 0.10), deckB: Color(red: 0.10, green: 0.45, blue: 0.85), accent: Color(red: 0.85, green: 0.12, blue: 0.12),
        knob: [Color(white: 0.22), Color(white: 0.05)], knobMark: Color(white: 0.95), cap: [Color(white: 0.18), Color(white: 0.02)],
        slot: Color.black.opacity(0.55), buttonFace: Color(white: 0.84), screen: Color(red: 0.10, green: 0.11, blue: 0.10), screenText: Color(red: 1.0, green: 0.70, blue: 0.25),
        disc: [Color(white: 0.10), Color(white: 0.03)], groove: Color.white.opacity(0.08), metal: [Color(white: 0.96), Color(white: 0.55)],
        waveLow: Color(red: 0.85, green: 0.30, blue: 0.05), waveMid: Color(red: 0.98, green: 0.60, blue: 0.15), waveHigh: Color(red: 1.0, green: 0.90, blue: 0.70),
        glow: 0.25, screws: true, scheme: .light)

    /// Walnut, brass and amber lamps: a studio of the seventies.
    static let studio = BoothSkin(
        id: "studio", name: "Walnut & brass",
        backdrop: [Color(red: 0.20, green: 0.11, blue: 0.06), Color(red: 0.10, green: 0.05, blue: 0.03)],
        plate: [Color(red: 0.36, green: 0.21, blue: 0.11), Color(red: 0.24, green: 0.13, blue: 0.07)],
        edge: Color(red: 0.80, green: 0.62, blue: 0.30).opacity(0.45), corner: 10, text: Color(red: 0.97, green: 0.91, blue: 0.78), dim: Color(red: 0.78, green: 0.66, blue: 0.48),
        deckA: Color(red: 1.0, green: 0.70, blue: 0.22), deckB: Color(red: 0.93, green: 0.42, blue: 0.20), accent: Color(red: 0.55, green: 0.80, blue: 0.45),
        knob: [Color(red: 0.86, green: 0.72, blue: 0.40), Color(red: 0.48, green: 0.36, blue: 0.14)], knobMark: Color(red: 0.16, green: 0.09, blue: 0.03),
        cap: [Color(red: 0.95, green: 0.88, blue: 0.70), Color(red: 0.62, green: 0.52, blue: 0.34)],
        slot: Color.black.opacity(0.5), buttonFace: Color(red: 0.20, green: 0.11, blue: 0.06), screen: Color(red: 0.10, green: 0.06, blue: 0.02), screenText: Color(red: 1.0, green: 0.75, blue: 0.30),
        disc: [Color(white: 0.08), Color(white: 0.02)], groove: Color(red: 1.0, green: 0.9, blue: 0.7).opacity(0.07), metal: [Color(red: 0.90, green: 0.78, blue: 0.48), Color(red: 0.45, green: 0.34, blue: 0.14)],
        waveLow: Color(red: 0.85, green: 0.35, blue: 0.12), waveMid: Color(red: 1.0, green: 0.72, blue: 0.25), waveHigh: Color(red: 1.0, green: 0.95, blue: 0.80),
        design: .serif, glow: 0.45, screws: true)

    /// Black glass and tubes of light.
    static let neon = BoothSkin(
        id: "neon", name: "Neon",
        backdrop: [Color(red: 0.03, green: 0.0, blue: 0.07), .black],
        plate: [Color(red: 0.07, green: 0.02, blue: 0.12), Color(red: 0.02, green: 0.0, blue: 0.05)],
        edge: Color(red: 0.75, green: 0.25, blue: 1.0).opacity(0.55), corner: 18, text: Color(red: 0.95, green: 0.90, blue: 1.0), dim: Color(red: 0.62, green: 0.50, blue: 0.80),
        deckA: Color(red: 0.10, green: 1.0, blue: 0.75), deckB: Color(red: 1.0, green: 0.15, blue: 0.75), accent: Color(red: 0.95, green: 0.95, blue: 0.20),
        knob: [Color(red: 0.16, green: 0.08, blue: 0.26), Color(red: 0.04, green: 0.0, blue: 0.08)], knobMark: Color(red: 0.10, green: 1.0, blue: 0.95),
        cap: [Color(red: 0.75, green: 0.35, blue: 1.0), Color(red: 0.35, green: 0.08, blue: 0.60)],
        slot: Color(red: 0.45, green: 0.15, blue: 0.70).opacity(0.35), buttonFace: Color(red: 0.09, green: 0.03, blue: 0.15), screen: .black, screenText: Color(red: 0.10, green: 1.0, blue: 0.95),
        disc: [Color(red: 0.07, green: 0.02, blue: 0.12), .black], groove: Color(red: 0.75, green: 0.25, blue: 1.0).opacity(0.16), metal: [Color(red: 0.45, green: 0.20, blue: 0.70), Color(red: 0.10, green: 0.02, blue: 0.20)],
        waveLow: Color(red: 0.55, green: 0.15, blue: 1.0), waveMid: Color(red: 1.0, green: 0.15, blue: 0.75), waveHigh: Color(red: 0.10, green: 1.0, blue: 0.95),
        design: .rounded, glow: 1)

    /// Light and soft, round letters, fruit colours.
    static let sorbet = BoothSkin(
        id: "sorbet", name: "Sorbet",
        backdrop: [Color(red: 0.99, green: 0.95, blue: 0.93), Color(red: 0.94, green: 0.90, blue: 0.96)],
        plate: [.white, Color(red: 0.96, green: 0.95, blue: 0.98)],
        edge: Color.black.opacity(0.08), corner: 22, text: Color(red: 0.22, green: 0.20, blue: 0.30), dim: Color(red: 0.55, green: 0.52, blue: 0.62),
        deckA: Color(red: 1.0, green: 0.45, blue: 0.42), deckB: Color(red: 0.25, green: 0.75, blue: 0.68), accent: Color(red: 0.60, green: 0.45, blue: 0.95),
        knob: [.white, Color(red: 0.86, green: 0.85, blue: 0.92)], knobMark: Color(red: 0.30, green: 0.27, blue: 0.40),
        cap: [.white, Color(red: 0.84, green: 0.83, blue: 0.90)],
        slot: Color(red: 0.30, green: 0.27, blue: 0.40).opacity(0.16), buttonFace: Color(red: 0.95, green: 0.94, blue: 0.98), screen: Color(red: 0.25, green: 0.23, blue: 0.34), screenText: .white,
        disc: [Color(red: 0.30, green: 0.27, blue: 0.40), Color(red: 0.18, green: 0.16, blue: 0.26)], groove: Color.white.opacity(0.10), metal: [.white, Color(red: 0.80, green: 0.79, blue: 0.88)],
        waveLow: Color(red: 0.60, green: 0.45, blue: 0.95), waveMid: Color(red: 1.0, green: 0.55, blue: 0.50), waveHigh: Color(red: 1.0, green: 0.82, blue: 0.45),
        design: .rounded, glow: 0.2, scheme: .light)

    /// Green letters on black glass.
    static let terminal = BoothSkin(
        id: "terminal", name: "Terminal",
        backdrop: [Color(red: 0.0, green: 0.04, blue: 0.01), .black],
        plate: [Color(red: 0.02, green: 0.07, blue: 0.03), Color(red: 0.0, green: 0.03, blue: 0.01)],
        edge: Color(red: 0.2, green: 1.0, blue: 0.4).opacity(0.35), corner: 3, text: Color(red: 0.45, green: 1.0, blue: 0.55), dim: Color(red: 0.20, green: 0.60, blue: 0.30),
        deckA: Color(red: 0.30, green: 1.0, blue: 0.45), deckB: Color(red: 1.0, green: 0.75, blue: 0.20), accent: Color(red: 0.95, green: 0.30, blue: 0.25),
        knob: [Color(red: 0.05, green: 0.16, blue: 0.07), Color(red: 0.0, green: 0.05, blue: 0.02)], knobMark: Color(red: 0.45, green: 1.0, blue: 0.55),
        cap: [Color(red: 0.35, green: 0.90, blue: 0.45), Color(red: 0.10, green: 0.40, blue: 0.18)],
        slot: Color(red: 0.2, green: 1.0, blue: 0.4).opacity(0.15), buttonFace: Color(red: 0.01, green: 0.06, blue: 0.02), screen: .black, screenText: Color(red: 0.45, green: 1.0, blue: 0.55),
        disc: [Color(red: 0.02, green: 0.08, blue: 0.03), .black], groove: Color(red: 0.2, green: 1.0, blue: 0.4).opacity(0.14), metal: [Color(red: 0.10, green: 0.35, blue: 0.15), Color(red: 0.0, green: 0.08, blue: 0.03)],
        waveLow: Color(red: 0.10, green: 0.55, blue: 0.25), waveMid: Color(red: 0.30, green: 1.0, blue: 0.45), waveHigh: Color(red: 0.85, green: 1.0, blue: 0.85),
        design: .monospaced, glow: 0.8)
}

private struct BoothSkinKey: EnvironmentKey { static let defaultValue = BoothSkin.night }
extension EnvironmentValues {
    var boothSkin: BoothSkin {
        get { self[BoothSkinKey.self] }
        set { self[BoothSkinKey.self] = newValue }
    }
}

/// A plate of the booth: what a deck or the mixer is set in.
struct BoothPlate: ViewModifier {
    @Environment(\.boothSkin) private var skin
    var padding: CGFloat = 10

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: skin.corner, style: .continuous)
        content
            .padding(padding)
            .background {
                shape.fill(LinearGradient(colors: skin.plate, startPoint: .top, endPoint: .bottom))
                    .overlay { shape.strokeBorder(skin.edge, lineWidth: 1) }
                    .overlay {
                        if skin.screws {
                            GeometryReader { box in
                                ForEach(0..<4, id: \.self) { corner in
                                    Circle().fill(LinearGradient(colors: skin.metal, startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .overlay { Rectangle().fill(.black.opacity(0.5)).frame(width: 5, height: 1).rotationEffect(.degrees(Double(corner) * 37 + 20)) }
                                        .frame(width: 7, height: 7)
                                        .position(x: corner % 2 == 0 ? 8 : box.size.width - 8, y: corner < 2 ? 8 : box.size.height - 8)
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .shadow(color: .black.opacity(skin.scheme == .dark ? 0.5 : 0.18), radius: 8, y: 4)
            }
    }
}

/// A small label over a control.
struct BoothLabel: View {
    @Environment(\.boothSkin) private var skin
    let text: String
    var tint: Color?

    var body: some View {
        Text(text.uppercased()).font(.system(size: 8.5, weight: .bold, design: skin.design)).kerning(0.5)
            .foregroundStyle(tint ?? skin.dim).lineLimit(1).minimumScaleFactor(0.7)
    }
}

// MARK: - Knob

/// A knob turned by dragging up and down; a double click puts it back where it rests.
struct Knob: View {
    @Environment(\.boothSkin) private var skin
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    /// Where it rests: a double click comes back to it, and the lit arc starts from it.
    var rest: Float = 0
    var label = ""
    var tint: Color?
    var side: CGFloat = 34
    @State private var start: Float?
    @State private var hovered = false

    private var fraction: Double { Double((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }

    var body: some View {
        let colour = tint ?? skin.accent
        VStack(spacing: 2) {
            Canvas { context, size in
                let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2
                func angle(_ part: Double) -> Angle { .degrees(135 + 270 * part) }
                func arc(_ from: Double, _ to: Double) -> Path {
                    Path { $0.addArc(center: centre, radius: radius - 2, startAngle: angle(min(from, to)), endAngle: angle(max(from, to)), clockwise: false) }
                }
                context.stroke(arc(0, 1), with: .color(skin.slot), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                let resting = Double((rest - range.lowerBound) / (range.upperBound - range.lowerBound))
                if abs(fraction - resting) > 0.004 {
                    var lit = context
                    if skin.glow > 0.3 { lit.addFilter(.shadow(color: colour.opacity(skin.glow), radius: 3)) }
                    lit.stroke(arc(resting, fraction), with: .color(colour), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                let body = Path(ellipseIn: CGRect(x: centre.x - radius + 6, y: centre.y - radius + 6, width: (radius - 6) * 2, height: (radius - 6) * 2))
                context.fill(body, with: .linearGradient(Gradient(colors: skin.knob), startPoint: CGPoint(x: centre.x, y: centre.y - radius), endPoint: CGPoint(x: centre.x, y: centre.y + radius)))
                context.stroke(body, with: .color(.black.opacity(0.35)), lineWidth: 0.8)
                let turn = angle(fraction).radians
                let from = CGPoint(x: centre.x + cos(turn) * (radius - 13), y: centre.y + sin(turn) * (radius - 13))
                let to = CGPoint(x: centre.x + cos(turn) * (radius - 7), y: centre.y + sin(turn) * (radius - 7))
                context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(skin.knobMark), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
            .frame(width: side, height: side)
            .scaleEffect(hovered || start != nil ? 1.06 : 1)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let from = start ?? value
                    start = from
                    // A drag of 140 points goes from one end to the other; with Shift, ten times finer.
                    let fine: CGFloat = NSEvent.modifierFlags.contains(.shift) ? 0.1 : 1
                    let moved = Float((drag.startLocation.y - drag.location.y) / 140 * fine) * (range.upperBound - range.lowerBound)
                    var new = min(range.upperBound, max(range.lowerBound, from + moved))
                    // It catches a little at its rest, as a knob with a notch does.
                    if abs(new - rest) < (range.upperBound - range.lowerBound) * 0.025, fine == 1 { new = rest }
                    value = new
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { value = rest }
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.1), value: hovered)
            if !label.isEmpty { BoothLabel(text: label) }
        }
    }
}

// MARK: - Faders

/// A fader: a cap on a slot, upright or lying down.
struct Fader: View {
    @Environment(\.boothSkin) private var skin
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    var rest: Float?
    var horizontal = false
    var tint: Color?
    /// Notches drawn beside the slot.
    var marks = 0
    /// The value grows downwards, as the tempo of a deck does.
    var flipped = false
    var cap = CGSize(width: 26, height: 16)
    @State private var grab: CGFloat?

    var body: some View {
        GeometryReader { box in
            let long = horizontal ? box.size.width : box.size.height
            let capLong = horizontal ? cap.height : cap.height
            let travel = max(1, long - capLong)
            var part = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let _ = { if horizontal == flipped { part = 1 - part } }()
            let offset = part * travel
            ZStack(alignment: .topLeading) {
                // The slot, and its notches.
                Group {
                    if horizontal { Capsule().fill(skin.slot).frame(height: 5).frame(maxHeight: .infinity).padding(.horizontal, capLong / 2 - 2) }
                    else { Capsule().fill(skin.slot).frame(width: 5).frame(maxWidth: .infinity).padding(.vertical, capLong / 2 - 2) }
                }
                if marks > 1 {
                    ForEach(0..<marks, id: \.self) { mark in
                        let at = capLong / 2 + travel * CGFloat(mark) / CGFloat(marks - 1)
                        let strong = mark == (marks - 1) / 2 && marks % 2 == 1
                        Rectangle().fill(skin.dim.opacity(strong ? 0.9 : 0.4))
                            .frame(width: horizontal ? 1 : (strong ? 9 : 5), height: horizontal ? (strong ? 9 : 5) : 1)
                            .position(x: horizontal ? at : 4, y: horizontal ? 4 : at)
                    }
                }
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(LinearGradient(colors: skin.cap, startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom))
                    .overlay { Rectangle().fill(tint ?? skin.accent).frame(width: horizontal ? 2 : nil, height: horizontal ? nil : 2).shadow(color: (tint ?? skin.accent).opacity(skin.glow), radius: 2) }
                    .overlay { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: 0.6) }
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .frame(width: horizontal ? cap.height : cap.width, height: horizontal ? cap.width : cap.height)
                    .position(x: horizontal ? capLong / 2 + offset : box.size.width / 2, y: horizontal ? box.size.height / 2 : capLong / 2 + offset)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let at = horizontal ? drag.location.x : drag.location.y
                    // Caught by the cap, it follows the hand from where it was caught; elsewhere, it comes under the pointer.
                    if grab == nil { grab = abs(at - (capLong / 2 + offset)) <= capLong ? at - (capLong / 2 + offset) : 0 }
                    var new = (at - (grab ?? 0) - capLong / 2) / travel
                    new = min(1, max(0, new))
                    if horizontal == flipped { new = 1 - new }
                    var result = range.lowerBound + Float(new) * (range.upperBound - range.lowerBound)
                    if let rest, abs(result - rest) < (range.upperBound - range.lowerBound) * 0.012 { result = rest }
                    value = result
                }
                .onEnded { _ in grab = nil })
            .onTapGesture(count: 2) { if let rest { value = rest } }
        }
    }
}

// MARK: - Buttons

/// A lit button of the booth. `hold` is told when it goes down and when it comes up, for those that
/// act for as long as they are held.
struct Pad: View {
    @Environment(\.boothSkin) private var skin
    var label = ""
    var symbol: String?
    var tint: Color?
    var lit = false
    var width: CGFloat?
    var height: CGFloat = 26
    var fontSize: CGFloat = 10
    var action: () -> Void = {}
    var hold: ((Bool) -> Void)?
    @State private var down = false
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let colour = tint ?? skin.accent
        let shape = RoundedRectangle(cornerRadius: min(7, skin.corner / 2 + 2), style: .continuous)
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: fontSize + 1, weight: .bold)) }
            if !label.isEmpty { Text(label).font(.system(size: fontSize, weight: .heavy, design: skin.design)).lineLimit(1).minimumScaleFactor(0.6) }
        }
        .foregroundStyle(lit ? (skin.scheme == .dark || skin.glow > 0.5 ? Color.black.opacity(0.85) : .white) : (hovered ? colour : skin.text.opacity(0.85)))
        .padding(.horizontal, 6)
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background {
            shape.fill(lit ? AnyShapeStyle(colour.gradient) : AnyShapeStyle(skin.buttonFace))
                .overlay { shape.strokeBorder(lit ? colour : colour.opacity(hovered ? 0.8 : 0.35), lineWidth: 1) }
                .shadow(color: lit ? colour.opacity(skin.glow * 0.9) : .clear, radius: 6)
        }
        .scaleEffect(down ? 0.95 : 1)
        .opacity(enabled ? 1 : 0.4)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !down { down = true; hold?(true) } }
            .onEnded { drag in
                down = false
                hold?(false)
                if hold == nil, abs(drag.translation.width) < 30, abs(drag.translation.height) < 30 { action() }
            })
        .animation(.easeOut(duration: 0.08), value: down)
    }
}

// MARK: - Meters

/// A column of lamps: green, then amber, then red at the top.
struct LevelMeter: View {
    @Environment(\.boothSkin) private var skin
    /// Read thirty times a second.
    let level: () -> Float
    var lamps = 12
    var horizontal = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let value = level()
            // Lamps spaced as the ear hears: each one is three decibels.
            let decibels = value > 0.0001 ? 20 * log10(value) : -100
            let lit = Int(((decibels + Float(lamps - 2) * 3) / 3).rounded(.down)) + 1
            let stack = ForEach(0..<lamps, id: \.self) { index in
                let lamp = horizontal ? index : lamps - 1 - index
                let colour: Color = lamp >= lamps - 2 ? .red : lamp >= lamps - 5 ? .yellow : .green
                RoundedRectangle(cornerRadius: 1).fill(lamp < lit ? colour : skin.slot)
                    .shadow(color: lamp < lit ? colour.opacity(skin.glow * 0.8) : .clear, radius: 2)
            }
            if horizontal { HStack(spacing: 2) { stack } } else { VStack(spacing: 2) { stack } }
        }
    }
}

// MARK: - The platter

/// What a scroll over the platter says, which SwiftUI does not hand over.
private struct ScrollCatcher: NSViewRepresentable {
    let moved: (CGFloat) -> Void

    final class Catcher: NSView {
        var moved: ((CGFloat) -> Void)?
        override func scrollWheel(with event: NSEvent) { moved?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)) }
        // Clicks go through to the platter under it.
        override func hitTest(_ point: NSPoint) -> NSView? { NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil }
    }

    func makeNSView(context: Context) -> Catcher { let view = Catcher(); view.moved = moved; return view }
    func updateNSView(_ view: Catcher, context: Context) { view.moved = moved }
}

/// The record or the wheel of a deck, turning with the music. A hand on it leads the sound:
/// dragged round, it scratches; on a CD wheel, its rim only pushes or holds the track.
struct Platter: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck
    @State private var lastAngle: Double?
    @State private var lastTime = Date()
    @State private var speed = 0.0
    @State private var bending = false
    @State private var release = 0
    /// Seconds of music under one turn: a record at 33 turns a minute.
    static let turn = 60.0 / (100.0 / 3)

    var body: some View {
        GeometryReader { box in
            let side = min(box.size.width, box.size.height)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: false)) { _ in
                let status = deck.status
                let angle = status.position / Platter.turn * 2 * .pi
                Canvas { context, size in
                    let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2 - 2
                    if deck.vinyl { vinyl(&context, centre, radius, angle) } else { wheel(&context, centre, radius, angle, status) }
                }
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in touched(drag.location, side: side) }
                .onEnded { _ in let_go() })
            .overlay { ScrollCatcher { delta in scrolled(delta) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    // MARK: Hands

    private func touched(_ point: CGPoint, side: CGFloat) {
        guard deck.track != nil else { return }
        let dx = Double(point.x - side / 2), dy = Double(point.y - side / 2)
        let now = Date(), angle = atan2(dy, dx)
        guard let before = lastAngle else {
            lastAngle = angle; lastTime = now; speed = 0
            // The rim of a CD wheel bends the pitch; anywhere else, and anywhere on a record, the hand holds the sound.
            bending = !deck.vinyl && (dx * dx + dy * dy).squareRoot() > Double(side) * 0.37
            if !bending { deck.booth.engine.scratch(deck.number, touching: true, speed: 0) }
            return
        }
        var turned = angle - before
        if turned > .pi { turned -= 2 * .pi } else if turned < -.pi { turned += 2 * .pi }
        let elapsed = max(0.004, now.timeIntervalSince(lastTime))
        lastAngle = angle; lastTime = now
        let wanted = turned / (2 * .pi) * Platter.turn / elapsed
        speed += (wanted - speed) * 0.6
        if bending { deck.booth.engine.nudge(deck.number, by: max(-0.3, min(0.3, speed * 0.25))) }
        else { deck.booth.engine.scratch(deck.number, touching: true, speed: speed) }
        // A hand that stops moving holds the record still.
        release += 1
        let mine = release
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
            guard release == mine, lastAngle != nil else { return }
            speed = 0
            if bending { deck.booth.engine.nudge(deck.number, by: 0) } else { deck.booth.engine.scratch(deck.number, touching: true, speed: 0) }
        }
    }

    private func let_go() {
        lastAngle = nil
        release += 1
        if bending { deck.booth.engine.nudge(deck.number, by: 0) } else { deck.booth.engine.scratch(deck.number, touching: false) }
        bending = false
    }

    /// Two fingers on the trackpad turn the platter; it is let go a moment after they stop.
    private func scrolled(_ delta: CGFloat) {
        guard deck.track != nil, lastAngle == nil else { return }
        speed += (Double(-delta) * 0.12 - speed) * 0.5
        deck.booth.engine.scratch(deck.number, touching: true, speed: speed)
        release += 1
        let mine = release
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            guard release == mine, lastAngle == nil else { return }
            speed = 0
            deck.booth.engine.scratch(deck.number, touching: false)
        }
    }

    // MARK: Drawing

    private func disc(_ centre: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    private func label(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat, _ angle: Double) {
        var turning = context
        turning.translateBy(x: centre.x, y: centre.y)
        turning.rotate(by: .radians(angle))
        let round = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        if let cover = deck.cover {
            var clipped = turning
            clipped.clip(to: round)
            clipped.draw(Image(decorative: cover, scale: 1), in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        } else {
            turning.fill(round, with: .linearGradient(Gradient(colors: [skin.tint(deck.number), skin.tint(deck.number).opacity(0.55)]),
                                                      startPoint: CGPoint(x: -radius, y: -radius), endPoint: CGPoint(x: radius, y: radius)))
            turning.draw(Text(deck.letter).font(.system(size: radius * 0.9, weight: .black, design: skin.design)).foregroundColor(.black.opacity(0.35)), at: CGPoint(x: 0, y: -radius * 0.42))
        }
        turning.stroke(round, with: .color(.black.opacity(0.5)), lineWidth: 1)
        // The mark that shows the record turning.
        turning.fill(Path(roundedRect: CGRect(x: -1.5, y: -radius, width: 3, height: radius * 0.42), cornerRadius: 1.5), with: .color(.white.opacity(0.92)))
    }

    private func vinyl(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat, _ angle: Double) {
        // The platter under the record, with its dots lit by the lamp.
        context.fill(disc(centre, radius), with: .linearGradient(Gradient(colors: skin.metal), startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius), endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius)))
        var dots = context
        dots.translateBy(x: centre.x, y: centre.y)
        dots.rotate(by: .radians(angle))
        for dot in 0..<60 {
            let turn = Double(dot) / 60 * 2 * .pi
            dots.fill(Path(ellipseIn: CGRect(x: cos(turn) * (radius - 3.5) - 1, y: sin(turn) * (radius - 3.5) - 1, width: 2, height: 2)), with: .color(.black.opacity(0.45)))
        }
        let record = radius - 7
        context.fill(disc(centre, record), with: .radialGradient(Gradient(colors: skin.disc), center: centre, startRadius: record * 0.3, endRadius: record))
        // Grooves, with the gaps between the tracks.
        var grooves = context
        grooves.translateBy(x: centre.x, y: centre.y)
        grooves.rotate(by: .radians(angle))
        var ring = record * 0.40
        var count = 0
        while ring < record - 2 {
            let gap = count % 9 == 8
            grooves.stroke(Path(ellipseIn: CGRect(x: -ring, y: -ring * 0.995, width: ring * 2, height: ring * 1.99)), with: .color(gap ? .black.opacity(0.5) : skin.groove), lineWidth: gap ? 1.4 : 0.6)
            ring += gap ? 3 : 2
            count += 1
        }
        // The light of the room on the record: it does not turn.
        for (start, width) in [(-0.55, 0.42), (2.59, 0.42)] {
            let wedge = Path { path in
                path.move(to: centre)
                path.addArc(center: centre, radius: record, startAngle: .radians(start), endAngle: .radians(start + width), clockwise: false)
                path.closeSubpath()
            }
            context.fill(wedge, with: .conicGradient(Gradient(colors: [.clear, .white.opacity(0.13), .clear]), center: centre, angle: .radians(start), options: []))
        }
        label(&context, centre, record * 0.36, angle)
        context.fill(disc(centre, 3), with: .color(Color(white: 0.8)))
        context.stroke(disc(centre, record), with: .color(.black.opacity(0.6)), lineWidth: 1)
    }

    private func wheel(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat, _ angle: Double, _ status: DeckStatus) {
        let tint = skin.tint(deck.number)
        // The rim, knurled: it is what pushes and holds.
        context.fill(disc(centre, radius), with: .conicGradient(Gradient(colors: [skin.metal[0], skin.metal[1], skin.metal[0], skin.metal[1], skin.metal[0]]), center: centre))
        for tick in 0..<72 {
            let turn = Double(tick) / 72 * 2 * .pi + angle
            let from = CGPoint(x: centre.x + cos(turn) * (radius - 1), y: centre.y + sin(turn) * (radius - 1))
            let to = CGPoint(x: centre.x + cos(turn) * (radius - 8), y: centre.y + sin(turn) * (radius - 8))
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(.black.opacity(0.32)), lineWidth: 1)
        }
        let top = radius * 0.80
        context.fill(disc(centre, top), with: .radialGradient(Gradient(colors: skin.disc), center: centre, startRadius: 0, endRadius: top))
        context.stroke(disc(centre, top), with: .color(.black.opacity(0.6)), lineWidth: 1)
        // A ring of lamps: one bright spot goes round with the track.
        let lamps = 48, ringRadius = top * 0.86
        let head = (angle / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        for lamp in 0..<lamps {
            let part = Double(lamp) / Double(lamps)
            var behind = (head < 0 ? head + 1 : head) - part
            if behind < 0 { behind += 1 }
            let bright = max(0.10, 1 - behind * 6)
            let turn = part * 2 * .pi - .pi / 2
            let spot = Path(ellipseIn: CGRect(x: centre.x + cos(turn) * ringRadius - 1.8, y: centre.y + sin(turn) * ringRadius - 1.8, width: 3.6, height: 3.6))
            var lit = context
            if bright > 0.5, skin.glow > 0.3 { lit.addFilter(.shadow(color: tint.opacity(skin.glow), radius: 3)) }
            lit.fill(spot, with: .color(tint.opacity(bright)))
        }
        // The little screen in the middle: how far the track is.
        let screen = top * 0.62
        context.fill(disc(centre, screen), with: .color(skin.screen))
        if status.duration > 0 {
            let done = Path { $0.addArc(center: centre, radius: screen - 4, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * status.position / status.duration), clockwise: false) }
            context.stroke(done, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        label(&context, centre, screen * 0.66, angle)
    }
}

// MARK: - Waveforms

/// The track around where it plays, sliding under a fixed line: lows, mids and highs each in their
/// colour, the beats marked, the cue point, the marks and the loop. Dragged, it leads the sound.
struct ScrollingWave: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck
    /// Seconds of the track across the whole width.
    var span = 6.0
    @State private var lastX: CGFloat?
    @State private var lastTime = Date()
    @State private var speed = 0.0
    @State private var release = 0

    var body: some View {
        GeometryReader { box in
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                let status = deck.status
                Canvas { context, size in draw(&context, size, status) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    guard deck.track != nil else { return }
                    let now = Date()
                    guard let before = lastX else { lastX = drag.location.x; lastTime = now; speed = 0; deck.booth.engine.scratch(deck.number, touching: true, speed: 0); return }
                    let elapsed = max(0.004, now.timeIntervalSince(lastTime))
                    // The sound follows the picture: dragged left, the track goes forward.
                    let wanted = Double(before - drag.location.x) / Double(box.size.width) * span / elapsed
                    lastX = drag.location.x; lastTime = now
                    speed += (wanted - speed) * 0.6
                    deck.booth.engine.scratch(deck.number, touching: true, speed: speed)
                    release += 1
                    let mine = release
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                        guard release == mine, lastX != nil else { return }
                        speed = 0
                        deck.booth.engine.scratch(deck.number, touching: true, speed: 0)
                    }
                }
                .onEnded { _ in lastX = nil; release += 1; deck.booth.engine.scratch(deck.number, touching: false) })
        }
        .background(skin.screen)
        .clipShape(RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous).strokeBorder(skin.edge, lineWidth: 1) }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ status: DeckStatus) {
        let tint = skin.tint(deck.number)
        let middle = size.height / 2, width = size.width
        guard let wave = deck.wave, deck.track != nil else {
            context.draw(Text(L("Deck %@: no track", deck.letter)).font(.system(size: 11, weight: .semibold, design: skin.design)).foregroundColor(skin.dim), at: CGPoint(x: width / 2, y: middle))
            return
        }
        let perPoint = span * WaveData.perSecond / Double(width)
        let first = status.position * WaveData.perSecond - Double(width) / 2 * perPoint
        let start = Int(first.rounded(.down)), count = Int(span * WaveData.perSecond) + 2
        let slice = wave.slice(from: start, count: count)
        let shift = CGFloat((Double(start) - first) / perPoint)
        var low = Path(), mid = Path(), high = Path()
        let slot = CGFloat(1 / perPoint)
        for index in 0..<count where slice.loud[index] > 0 {
            let x = shift + CGFloat(index) * slot
            let whole = CGFloat(slice.loud[index]) / 255 * (middle - 2)
            low.addRect(CGRect(x: x, y: middle - whole, width: max(1, slot), height: whole * 2))
            let middleBand = min(whole, CGFloat(slice.mid[index]) / 255 * (middle - 2) * 0.9)
            mid.addRect(CGRect(x: x, y: middle - middleBand, width: max(1, slot), height: middleBand * 2))
            let top = min(middleBand, CGFloat(slice.high[index]) / 255 * (middle - 2) * 0.6)
            high.addRect(CGRect(x: x, y: middle - top, width: max(1, slot), height: top * 2))
        }
        // The loop, behind the sound.
        func x(of seconds: Double) -> CGFloat { width / 2 + CGFloat((seconds - status.position) / span) * width }
        if let loop = deck.loop {
            let from = x(of: loop.lowerBound), to = x(of: loop.upperBound)
            context.fill(Path(CGRect(x: from, y: 0, width: to - from, height: size.height)), with: .color(skin.accent.opacity(0.22)))
        }
        context.fill(low, with: .color(skin.waveLow))
        context.fill(mid, with: .color(skin.waveMid))
        context.fill(high, with: .color(skin.waveHigh))
        // The beats: a thin line each, a stronger one every four.
        if let grid = deck.grid {
            var beat = (grid.beat(at: status.position - span / 2)).rounded(.up)
            let last = grid.beat(at: status.position + span / 2)
            while beat <= last {
                let at = x(of: grid.time(ofBeat: beat))
                let bar = Int(beat) % 4 == 0
                if grid.time(ofBeat: beat) >= 0 {
                    context.fill(Path(CGRect(x: at, y: bar ? 0 : size.height * 0.12, width: 1, height: bar ? size.height : size.height * 0.76)), with: .color(skin.text.opacity(bar ? 0.55 : 0.22)))
                }
                beat += 1
            }
        }
        func flag(_ seconds: Double, _ colour: Color, _ text: String) {
            let at = x(of: seconds)
            guard at > -20, at < width + 20 else { return }
            context.fill(Path(CGRect(x: at - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(colour))
            context.fill(Path(roundedRect: CGRect(x: at, y: 0, width: 13, height: 12), cornerRadius: 2), with: .color(colour))
            context.draw(Text(text).font(.system(size: 8, weight: .black)).foregroundColor(.black), at: CGPoint(x: at + 6.5, y: 6))
        }
        flag(deck.cue, skin.accent, "C")
        for (slot, mark) in deck.marks.enumerated() { if let mark { flag(mark, Platter.markColours[slot], "\(slot + 1)") } }
        // Where the needle is.
        var needle = context
        if skin.glow > 0.3 { needle.addFilter(.shadow(color: tint.opacity(skin.glow), radius: 4)) }
        needle.fill(Path(CGRect(x: width / 2 - 1, y: 0, width: 2, height: size.height)), with: .color(tint))
        context.draw(Text(deck.letter).font(.system(size: 10, weight: .black, design: skin.design)).foregroundColor(tint), at: CGPoint(x: 10, y: 9))
    }
}

extension Platter {
    static let markColours: [Color] = [Color(red: 1.0, green: 0.35, blue: 0.35), Color(red: 0.35, green: 0.85, blue: 0.45), Color(red: 0.35, green: 0.65, blue: 1.0), Color(red: 1.0, green: 0.80, blue: 0.25)]
}

/// The whole track at a glance: what is played is dimmed, a click goes there.
struct OverviewWave: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck

    var body: some View {
        GeometryReader { box in
            TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
                let status = deck.status
                Canvas { context, size in
                    guard let wave = deck.wave, status.duration > 0 else { return }
                    let columns = max(1, Int(size.width / 2))
                    let slice = wave.overview(columns: columns, total: Int(status.duration * WaveData.perSecond))
                    let done = status.position / status.duration
                    var played = Path(), ahead = Path(), bright = Path()
                    for column in 0..<columns {
                        let height = max(1, CGFloat(slice.loud[column]) / 255 * size.height)
                        let bar = CGRect(x: CGFloat(column) * 2, y: (size.height - height) / 2, width: 1.4, height: height)
                        if Double(column) / Double(columns) < done { played.addRect(bar) } else {
                            ahead.addRect(bar)
                            let top = min(height, CGFloat(slice.high[column]) / 255 * size.height * 0.5)
                            bright.addRect(CGRect(x: CGFloat(column) * 2, y: (size.height - top) / 2, width: 1.4, height: top))
                        }
                    }
                    context.fill(played, with: .color(skin.dim.opacity(0.45)))
                    context.fill(ahead, with: .color(skin.tint(deck.number)))
                    context.fill(bright, with: .color(skin.waveHigh.opacity(0.8)))
                    func line(_ seconds: Double, _ colour: Color) {
                        context.fill(Path(CGRect(x: size.width * CGFloat(seconds / status.duration) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(colour))
                    }
                    if let loop = deck.loop {
                        let from = size.width * CGFloat(loop.lowerBound / status.duration), to = size.width * CGFloat(loop.upperBound / status.duration)
                        context.fill(Path(CGRect(x: from, y: 0, width: max(2, to - from), height: size.height)), with: .color(skin.accent.opacity(0.35)))
                    }
                    line(deck.cue, skin.accent)
                    for (slot, mark) in deck.marks.enumerated() { if let mark { line(mark, Platter.markColours[slot]) } }
                    context.fill(Path(CGRect(x: size.width * CGFloat(done) - 1, y: 0, width: 2, height: size.height)), with: .color(skin.text))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let duration = deck.status.duration
                if duration > 0 { deck.seek(to: Double(min(1, max(0, drag.location.x / box.size.width))) * duration) }
            })
        }
        .background(skin.screen, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
