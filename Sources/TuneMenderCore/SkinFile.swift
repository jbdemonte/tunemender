import Foundation

/// A colour read from a skin file, kept as its four numbers so that the application can draw it
/// without this module knowing about SwiftUI.
public struct SkinColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    public init(white: Double, alpha: Double = 1) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    /// "#RRGGBB" or "#RRGGBBAA", the only two forms a skin may write.
    public init?(hex text: String) {
        guard text.hasPrefix("#"), text.count == 7 || text.count == 9 else { return nil }
        let digits = text.dropFirst()
        guard digits.allSatisfy({ $0.isHexDigit }), let number = UInt64(digits, radix: 16) else { return nil }
        if digits.count == 6 {
            self.init(red: Double((number >> 16) & 0xFF) / 255,
                      green: Double((number >> 8) & 0xFF) / 255,
                      blue: Double(number & 0xFF) / 255)
        } else {
            self.init(red: Double((number >> 24) & 0xFF) / 255,
                      green: Double((number >> 16) & 0xFF) / 255,
                      blue: Double((number >> 8) & 0xFF) / 255,
                      alpha: Double(number & 0xFF) / 255)
        }
    }

    /// The colour as a skin writes it; the alpha is left out when it is opaque.
    public var hex: String {
        func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        let base = String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        let a = byte(alpha)
        return a == 255 ? base : base + String(format: "%02X", a)
    }

    static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> SkinColor {
        SkinColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    static func grey(_ white: Double, _ alpha: Double = 1) -> SkinColor {
        SkinColor(white: white, alpha: alpha)
    }
}

/// A colour of a V2 field: a colour, or a token resolved last, in context.
public enum SkinPaint: Equatable, Sendable {
    case colour(SkinColor)
    case token(String)

    public var text: String {
        switch self {
        case .colour(let colour): return colour.hex
        case .token(let token): return token
        }
    }
}

/// One stop of a multi-stop gradient: a paint and its place, from 0 to 1.
public struct SkinGradientStop: Equatable, Sendable {
    public var paint: SkinPaint
    public var position: Double

    public init(_ paint: SkinPaint, at position: Double) {
        self.paint = paint; self.position = position
    }
}

/// A fill: one paint, a gradient of two paints from top to bottom (version 1), or a gradient of
/// two to six paints with an angle (`0` left to right, `90` top to bottom).
public enum SkinFill: Equatable, Sendable {
    case paint(SkinPaint)
    case gradient(SkinPaint, SkinPaint)
    case stops([SkinGradientStop], angle: Double)

    public var paints: [SkinPaint] {
        switch self {
        case .paint(let paint): return [paint]
        case .gradient(let top, let bottom): return [top, bottom]
        case .stops(let stops, _): return stops.map(\.paint)
        }
    }

    /// The angle the fill is drawn along: the two-colour list keeps the top-to-bottom direction.
    public var angle: Double {
        switch self {
        case .paint, .gradient(_, _): return 90
        case .stops(_, let angle): return angle
        }
    }

    /// The stops of the fill, in order. A plain paint is one stop at 0, the two-colour list two.
    public var gradientStops: [SkinGradientStop] {
        switch self {
        case .paint(let paint):
            return [SkinGradientStop(paint, at: 0)]
        case .gradient(let top, let bottom):
            return [SkinGradientStop(top, at: 0), SkinGradientStop(bottom, at: 1)]
        case .stops(let stops, _):
            return stops
        }
    }
}

/// The WCAG contrast ratio between two colours: 21 for black on white, 1 for a colour on itself.
/// A pure function, in Core so that the warnings are tested without a window.
public enum SkinContrast {
    public static func luminance(_ colour: SkinColor) -> Double {
        func channel(_ value: Double) -> Double {
            let value = min(1, max(0, value))
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(colour.red) + 0.7152 * channel(colour.green)
            + 0.0722 * channel(colour.blue)
    }

    public static func ratio(_ first: SkinColor, _ second: SkinColor) -> Double {
        let one = luminance(first), two = luminance(second)
        return (max(one, two) + 0.05) / (min(one, two) + 0.05)
    }
}

/// The tokens a skin may write in V2 colour fields.
public enum SkinToken: String, CaseIterable, Sendable {
    case deck = "@deck"
    case deckA = "@deck_a"
    case deckB = "@deck_b"
    case accent = "@accent"
    case text = "@text"
    case dim = "@dim"
    case screenText = "@screen_text"
}

/// What a skin says about a V2 field: a value, or `@native`, which removes what `based_on`
/// inherited for it. `nil` means the file says nothing.
public enum SkinValue<Value: Equatable & Sendable>: Equatable, Sendable {
    case set(Value)
    case native

    public var value: Value? {
        if case .set(let value) = self { return value }
        return nil
    }

    public var isNative: Bool {
        if case .native = self { return true }
        return false
    }
}

/// The colours a paint resolves against, in context: the skin's colours, the deck of the control
/// or surface (when it belongs to one), and the control's own tint (when it has one).
public struct SkinPalette: Equatable, Sendable {
    public var deckA: SkinColor
    public var deckB: SkinColor
    public var accent: SkinColor
    public var text: SkinColor
    public var dim: SkinColor
    public var screenText: SkinColor
    public var deck: SkinColor?
    public var tint: SkinColor?

    public init(deckA: SkinColor, deckB: SkinColor, accent: SkinColor, text: SkinColor,
                dim: SkinColor, screenText: SkinColor, deck: SkinColor? = nil, tint: SkinColor? = nil) {
        self.deckA = deckA; self.deckB = deckB; self.accent = accent; self.text = text
        self.dim = dim; self.screenText = screenText; self.deck = deck; self.tint = tint
    }

    public func colour(_ paint: SkinPaint) -> SkinColor {
        switch paint {
        case .colour(let colour): return colour
        case .token(let token):
            switch token {
            case "@deck": return tint ?? deck ?? accent
            case "@deck_a": return deckA
            case "@deck_b": return deckB
            case "@accent": return accent
            case "@text": return text
            case "@dim": return dim
            case "@screen_text": return screenText
            default: return accent
            }
        }
    }
}

/// What a button is for.
public enum PadRole: String, CaseIterable, Sendable {
    case `default`
    case play, cue, sync, pad, loop, transport, record, toggle, navigation
}

/// What a knob is for. A role name is read by its own family only.
public enum KnobRole: String, CaseIterable, Sendable {
    case `default`
    case gain, eq_high, eq_mid, eq_low, filter, master, cue_mix, cue_level
}

/// What a fader is for.
public enum FaderRole: String, CaseIterable, Sendable {
    case `default`
    case tempo, channel, cross
}

/// What a level meter is for.
public enum MeterRole: String, CaseIterable, Sendable {
    case `default`
    case channel, master
}

/// Every role name a file may write under `controls.roles`. A name no family knows is a warning.
public enum ControlRoleNames {
    public static let known: Set<String> = {
        var names = Set(PadRole.allCases.map(\.rawValue))
        names.formUnion(KnobRole.allCases.map(\.rawValue))
        names.formUnion(FaderRole.allCases.map(\.rawValue))
        names.formUnion(MeterRole.allCases.map(\.rawValue))
        return names
    }()

    public static func isKnown(_ name: String) -> Bool { known.contains(name) }
}

/// The parts of the booth a skin may dress differently. `deck_a` and `deck_b` override `deck`.
public enum BoothZone: String, CaseIterable, Sendable {
    case deck, deck_a, deck_b, mixer, waveform, library, toolbar, transition
}

/// The families of controls a skin may style.
public enum ControlFamily: String, CaseIterable, Sendable {
    case button, knob, fader, platter, meter
}

public enum SurfaceRole: String, CaseIterable, Sendable { case panel, screen }
public enum SurfaceShape: String, CaseIterable, Sendable { case rounded, rectangle, chamfered }
public enum SurfaceShadow: String, CaseIterable, Sendable { case none, soft, hard }
public enum SurfaceTexture: String, CaseIterable, Sendable { case none, grain, brushed, carbon, grid, scanlines }
public enum ButtonShape: String, CaseIterable, Sendable { case rounded, rectangle, capsule, chamfered, circle }
public enum ButtonIndicator: String, CaseIterable, Sendable { case none, dot, stripe, corner }
public enum KnobIndicator: String, CaseIterable, Sendable { case line, dot, arc }
public enum FaderCapShape: String, CaseIterable, Sendable { case rounded, rectangle, chamfered }
public enum FaderCapMark: String, CaseIterable, Sendable { case none, line, double }
public enum PlatterMarker: String, CaseIterable, Sendable { case line, dot, triangle }
public enum PlatterCenter: String, CaseIterable, Sendable { case artwork, label, plain }
public enum MeterStyle: String, CaseIterable, Sendable { case led, segmented, continuous, analog }
public enum WaveformStyleKind: String, CaseIterable, Sendable { case filled, line, bars }
public enum WaveformColorMode: String, CaseIterable, Sendable { case spectrum, deck, monochrome }
public enum WaveformGrid: String, CaseIterable, Sendable { case none, beats, bars }
public enum PlayheadStyle: String, CaseIterable, Sendable { case line, triangle, line_triangle }
public enum DisplayStyleKind: String, CaseIterable, Sendable { case flat, inset, lcd, crt }
public enum TimeEmphasis: String, CaseIterable, Sendable { case normal, large }
public enum NumericFamily: String, CaseIterable, Sendable { case standard = "default", monospaced, digital }
public enum TitleWeight: String, CaseIterable, Sendable { case regular, medium, semibold, bold, heavy }
public enum LabelWeight: String, CaseIterable, Sendable { case regular, medium, semibold, bold }
public enum WaveformRole: String, CaseIterable, Sendable { case scrolling, overview }
public enum DisplayRole: String, CaseIterable, Sendable { case time, bpm, key, title }
public enum LibrarySeparator: String, CaseIterable, Sendable { case none, line }

/// One of the seven bars of a seven-segment digit.
public enum SevenSegment: String, CaseIterable, Sendable { case a, b, c, d, e, f, g }

/// What one character of a digital display is made of.
public enum DigitalGlyph: Equatable, Sendable {
    case segments([SevenSegment])
    case colon
    case point
    case minus
    case fallback(Character)
}

/// The lit segments of a character of the deck display's digits. A pure function, in Core so that
/// it is tested without a window; the drawing lives in the application.
public enum DigitalDigits {
    private static let digits: [Character: [SevenSegment]] = [
        "0": [.a, .b, .c, .d, .e, .f],
        "1": [.b, .c],
        "2": [.a, .b, .g, .e, .d],
        "3": [.a, .b, .c, .d, .g],
        "4": [.f, .g, .b, .c],
        "5": [.a, .f, .g, .c, .d],
        "6": [.a, .f, .g, .e, .c, .d],
        "7": [.a, .b, .c],
        "8": [.a, .b, .c, .d, .e, .f, .g],
        "9": [.a, .b, .c, .d, .f, .g],
    ]

    /// "0"–"9", "-" (either hyphen), ":" and "."; anything else falls back to the system font.
    public static func glyph(_ character: Character) -> DigitalGlyph {
        if let segments = digits[character] { return .segments(segments) }
        switch character {
        case ":": return .colon
        case ".", "·": return .point
        case "-", "−", "–": return .minus
        default: return .fallback(character)
        }
    }

    public static func glyphs(of text: String) -> [DigitalGlyph] { text.map(glyph) }

    public static func hasFallback(_ text: String) -> Bool {
        text.contains { if case .fallback = glyph($0) { return true }; return false }
    }
}

/// The state a button shows, chosen by priority: disabled, pressed, active, assigned, hover, normal.
/// `assigned` is the state of a hot-cue pad that holds a mark.
public enum ButtonDrawnState: String, CaseIterable, Sendable {
    case normal, hover, assigned, active, pressed, disabled
}

public enum ButtonStateOrder {
    /// The one place the priority of a button's states is decided:
    /// disabled > pressed > active > assigned > hover > normal.
    public static func drawn(lit: Bool, pressed: Bool, hovered: Bool, enabled: Bool,
                             assigned: Bool = false) -> ButtonDrawnState {
        if !enabled { return .disabled }
        if pressed { return .pressed }
        if lit { return .active }
        if assigned { return .assigned }
        if hovered { return .hover }
        return .normal
    }
}

private func mergeV2<T: Equatable & Sendable>(_ child: SkinValue<T>?, _ parent: T?) -> T? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let value): return value
    }
}

private func boxed<T: Equatable & Sendable>(_ value: T?) -> SkinValue<T>? {
    value.map { .set($0) }
}

private func mergeState(_ child: StateStyle?, _ parent: StateStyle?) -> StateStyle? {
    guard let child else { return parent }
    if child.isReset { return nil }
    return child.merged(over: parent ?? StateStyle())
}

private func mergeStates(_ child: SkinValue<ControlStates>?, _ parent: SkinValue<ControlStates>?) -> SkinValue<ControlStates>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let states):
        return .set(states.merged(over: parent?.value ?? ControlStates()))
    }
}

private func mergeStyles<Key: Hashable>(_ child: [Key: SkinValue<ControlStyle>],
                                        _ parent: [Key: SkinValue<ControlStyle>]) -> [Key: SkinValue<ControlStyle>] {
    var out = parent.filter { !$0.value.isNative }
    for (key, slot) in child {
        switch slot {
        case .native: out[key] = nil
        case .set(let style): out[key] = .set(style.merged(over: out[key]?.value ?? ControlStyle()))
        }
    }
    return out
}

private func mergeSurfaces(_ child: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?,
                           _ parent: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?) -> SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let map):
        var out = (parent?.value ?? [:]).filter { !$0.value.isNative }
        for (role, slot) in map {
            switch slot {
            case .native: out[role] = nil
            case .set(let style): out[role] = .set(style.merged(over: out[role]?.value ?? SurfaceStyle()))
            }
        }
        return .set(out)
    }
}

private func mergeControls(_ child: SkinValue<ControlsStyle>?, _ parent: SkinValue<ControlsStyle>?) -> SkinValue<ControlsStyle>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let controls):
        return .set(controls.merged(over: parent?.value ?? ControlsStyle()))
    }
}

private func mergeWaveformFamilies(_ child: SkinValue<WaveformFamily>?,
                                   _ parent: SkinValue<WaveformFamily>?) -> SkinValue<WaveformFamily>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let family): return .set(family.merged(over: parent?.value ?? WaveformFamily()))
    }
}

private func mergeDisplayFamilies(_ child: SkinValue<DisplayFamily>?,
                                  _ parent: SkinValue<DisplayFamily>?) -> SkinValue<DisplayFamily>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let family): return .set(family.merged(over: parent?.value ?? DisplayFamily()))
    }
}

private func mergeTypography(_ child: SkinValue<TypographyStyle>?,
                             _ parent: SkinValue<TypographyStyle>?) -> SkinValue<TypographyStyle>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let style): return .set(style.merged(over: parent?.value ?? TypographyStyle()))
    }
}

private func mergeLibrary(_ child: SkinValue<LibraryStyle>?, _ parent: SkinValue<LibraryStyle>?) -> SkinValue<LibraryStyle>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let style): return .set(style.merged(over: parent?.value ?? LibraryStyle()))
    }
}

private func mergeZones(_ child: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>?,
                        _ parent: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>?) -> SkinValue<[BoothZone: SkinValue<ZoneStyle>]>? {
    guard let child else { return parent }
    switch child {
    case .native: return nil
    case .set(let map):
        var out = (parent?.value ?? [:]).filter { !$0.value.isNative }
        for (zone, slot) in map {
            switch slot {
            case .native: out[zone] = nil
            case .set(let style): out[zone] = .set(style.merged(over: out[zone]?.value ?? ZoneStyle()))
            }
        }
        return .set(out)
    }
}

/// One state of a control.
public struct StateStyle: Equatable, Sendable {
    /// Set when the file wrote `"@native"` for this state: the state inherited from `based_on` goes.
    public var isReset = false
    public var fill: SkinValue<SkinFill>?
    public var text: SkinValue<SkinPaint>?
    public var border: SkinValue<SkinPaint>?
    public var glow: SkinValue<Double>?
    public var opacity: SkinValue<Double>?

    public init(isReset: Bool = false, fill: SkinValue<SkinFill>? = nil, text: SkinValue<SkinPaint>? = nil,
                border: SkinValue<SkinPaint>? = nil, glow: SkinValue<Double>? = nil,
                opacity: SkinValue<Double>? = nil) {
        self.isReset = isReset; self.fill = fill; self.text = text; self.border = border
        self.glow = glow; self.opacity = opacity
    }

    public func merged(over other: StateStyle) -> StateStyle {
        StateStyle(fill: boxed(mergeV2(fill, other.fill?.value)),
                   text: boxed(mergeV2(text, other.text?.value)),
                   border: boxed(mergeV2(border, other.border?.value)),
                   glow: boxed(mergeV2(glow, other.glow?.value)),
                   opacity: boxed(mergeV2(opacity, other.opacity?.value)))
    }

    public var isEmpty: Bool {
        !isReset && fill == nil && text == nil && border == nil && glow == nil && opacity == nil
    }
}

/// The states of a control. `assigned` is drawn for a hot-cue pad that holds a mark; `focused`
/// is kept but never drawn.
public struct ControlStates: Equatable, Sendable {
    public var normal: StateStyle?
    public var active: StateStyle?
    public var assigned: StateStyle?
    public var pressed: StateStyle?
    public var hover: StateStyle?
    public var disabled: StateStyle?
    public var focused: StateStyle?

    public init(normal: StateStyle? = nil, active: StateStyle? = nil, assigned: StateStyle? = nil,
                pressed: StateStyle? = nil, hover: StateStyle? = nil,
                disabled: StateStyle? = nil, focused: StateStyle? = nil) {
        self.normal = normal; self.active = active; self.assigned = assigned
        self.pressed = pressed; self.hover = hover; self.disabled = disabled; self.focused = focused
    }

    public func merged(over other: ControlStates) -> ControlStates {
        ControlStates(normal: mergeState(normal, other.normal),
                      active: mergeState(active, other.active),
                      assigned: mergeState(assigned, other.assigned),
                      pressed: mergeState(pressed, other.pressed),
                      hover: mergeState(hover, other.hover),
                      disabled: mergeState(disabled, other.disabled),
                      focused: mergeState(focused, other.focused))
    }

    public var undrawnKeys: [String] {
        var names: [String] = []
        // Every state but focused is drawn by this version.
        if focused != nil, focused?.isReset != true { names.append("focused") }
        return names
    }

    public var isEmpty: Bool {
        normal == nil && active == nil && assigned == nil && pressed == nil
            && hover == nil && disabled == nil && focused == nil
    }
}

/// A surface of the booth, as a file writes it.
public struct SurfaceStyle: Equatable, Sendable {
    public var fill: SkinValue<SkinFill>?
    public var corner: SkinValue<Double>?
    public var shape: SkinValue<SurfaceShape>?
    public var chamfer: SkinValue<Double>?
    public var borderWidth: SkinValue<Double>?
    public var borderColor: SkinValue<SkinPaint>?
    public var innerBorderWidth: SkinValue<Double>?
    public var innerBorderColor: SkinValue<SkinPaint>?
    public var relief: SkinValue<Double>?
    public var shadow: SkinValue<SurfaceShadow>?
    public var texture: SkinValue<SurfaceTexture>?
    public var textureOpacity: SkinValue<Double>?
    public var textureScale: SkinValue<Double>?
    public var textureColor: SkinValue<SkinPaint>?
    public var textureAngle: SkinValue<Double>?

    public init(fill: SkinValue<SkinFill>? = nil, corner: SkinValue<Double>? = nil,
                shape: SkinValue<SurfaceShape>? = nil, chamfer: SkinValue<Double>? = nil,
                borderWidth: SkinValue<Double>? = nil, borderColor: SkinValue<SkinPaint>? = nil,
                innerBorderWidth: SkinValue<Double>? = nil, innerBorderColor: SkinValue<SkinPaint>? = nil,
                relief: SkinValue<Double>? = nil, shadow: SkinValue<SurfaceShadow>? = nil,
                texture: SkinValue<SurfaceTexture>? = nil, textureOpacity: SkinValue<Double>? = nil,
                textureScale: SkinValue<Double>? = nil, textureColor: SkinValue<SkinPaint>? = nil,
                textureAngle: SkinValue<Double>? = nil) {
        self.fill = fill; self.corner = corner; self.shape = shape; self.chamfer = chamfer
        self.borderWidth = borderWidth; self.borderColor = borderColor
        self.innerBorderWidth = innerBorderWidth; self.innerBorderColor = innerBorderColor
        self.relief = relief; self.shadow = shadow; self.texture = texture
        self.textureOpacity = textureOpacity; self.textureScale = textureScale
        self.textureColor = textureColor; self.textureAngle = textureAngle
    }

    public func merged(over other: SurfaceStyle) -> SurfaceStyle {
        SurfaceStyle(fill: boxed(mergeV2(fill, other.fill?.value)),
                     corner: boxed(mergeV2(corner, other.corner?.value)),
                     shape: boxed(mergeV2(shape, other.shape?.value)),
                     chamfer: boxed(mergeV2(chamfer, other.chamfer?.value)),
                     borderWidth: boxed(mergeV2(borderWidth, other.borderWidth?.value)),
                     borderColor: boxed(mergeV2(borderColor, other.borderColor?.value)),
                     innerBorderWidth: boxed(mergeV2(innerBorderWidth, other.innerBorderWidth?.value)),
                     innerBorderColor: boxed(mergeV2(innerBorderColor, other.innerBorderColor?.value)),
                     relief: boxed(mergeV2(relief, other.relief?.value)),
                     shadow: boxed(mergeV2(shadow, other.shadow?.value)),
                     texture: boxed(mergeV2(texture, other.texture?.value)),
                     textureOpacity: boxed(mergeV2(textureOpacity, other.textureOpacity?.value)),
                     textureScale: boxed(mergeV2(textureScale, other.textureScale?.value)),
                     textureColor: boxed(mergeV2(textureColor, other.textureColor?.value)),
                     textureAngle: boxed(mergeV2(textureAngle, other.textureAngle?.value)))
    }

    public var isEmpty: Bool {
        fill == nil && corner == nil && shape == nil && chamfer == nil && borderWidth == nil
            && borderColor == nil && innerBorderWidth == nil && innerBorderColor == nil
            && relief == nil && shadow == nil && texture == nil && textureOpacity == nil
            && textureScale == nil && textureColor == nil && textureAngle == nil
    }
}

/// A control style, as a file writes it. The style of a family reads the fields of that family;
/// a role object is shared by every family, and each family reads the fields it knows.
public struct ControlStyle: Equatable, Sendable {
    // Buttons.
    public var style: SkinValue<SkinFile.ButtonStyle>?
    public var shape: SkinValue<ButtonShape>?
    public var chamfer: SkinValue<Double>?
    public var corner: SkinValue<Double>?
    public var borderWidth: SkinValue<Double>?
    public var indicator: SkinValue<ButtonIndicator>?
    public var indicatorColor: SkinValue<SkinPaint>?
    public var iconScale: SkinValue<Double>?
    public var states: SkinValue<ControlStates>?
    // Knobs.
    public var knobStyle: SkinValue<SkinFile.KnobStyle>?
    public var ticks: SkinValue<Double>?
    public var tickLength: SkinValue<Double>?
    public var tickColor: SkinValue<SkinPaint>?
    public var knobIndicator: SkinValue<KnobIndicator>?
    public var markColor: SkinValue<SkinPaint>?
    public var markWidth: SkinValue<Double>?
    public var bodyFill: SkinValue<SkinFill>?
    public var arcWidth: SkinValue<Double>?
    public var centerMark: SkinValue<Bool>?
    // Faders. `trackColor`, `valueColor` and `centerMark` are shared with knobs: a family reads
    // only the fields of its own JSON object, and a role carries both readings.
    public var faderStyle: SkinValue<SkinFile.FaderStyle>?
    public var capShape: SkinValue<FaderCapShape>?
    public var capFill: SkinValue<SkinFill>?
    public var capMark: SkinValue<FaderCapMark>?
    public var trackWidth: SkinValue<Double>?
    public var faderSegments: SkinValue<Double>?
    public var segmentGap: SkinValue<Double>?
    // Platters.
    public var platterStyle: SkinValue<SkinFile.PlatterStyle>?
    public var rimWidth: SkinValue<Double>?
    public var rimFill: SkinValue<SkinFill>?
    public var rimTicks: SkinValue<Double>?
    public var discFill: SkinValue<SkinFill>?
    public var grooveColor: SkinValue<SkinPaint>?
    public var grooveCount: SkinValue<Double>?
    public var marker: SkinValue<PlatterMarker>?
    public var markerColor: SkinValue<SkinPaint>?
    public var markerSize: SkinValue<Double>?
    public var center: SkinValue<PlatterCenter>?
    public var centerFraction: SkinValue<Double>?
    // Meters.
    public var meterStyle: SkinValue<MeterStyle>?
    public var meterSegments: SkinValue<Double>?
    public var lowColor: SkinValue<SkinPaint>?
    public var midColor: SkinValue<SkinPaint>?
    public var highColor: SkinValue<SkinPaint>?
    public var offColor: SkinValue<SkinPaint>?
    public var peakHold: SkinValue<Bool>?
    public var peakColor: SkinValue<SkinPaint>?
    public var needleColor: SkinValue<SkinPaint>?
    public var needleWidth: SkinValue<Double>?
    // Shared by knobs and faders.
    public var trackColor: SkinValue<SkinPaint>?
    public var valueColor: SkinValue<SkinPaint>?

    public init(style: SkinValue<SkinFile.ButtonStyle>? = nil, shape: SkinValue<ButtonShape>? = nil,
                chamfer: SkinValue<Double>? = nil, corner: SkinValue<Double>? = nil,
                borderWidth: SkinValue<Double>? = nil, indicator: SkinValue<ButtonIndicator>? = nil,
                indicatorColor: SkinValue<SkinPaint>? = nil, iconScale: SkinValue<Double>? = nil,
                states: SkinValue<ControlStates>? = nil,
                knobStyle: SkinValue<SkinFile.KnobStyle>? = nil, ticks: SkinValue<Double>? = nil,
                tickLength: SkinValue<Double>? = nil, tickColor: SkinValue<SkinPaint>? = nil,
                knobIndicator: SkinValue<KnobIndicator>? = nil, markColor: SkinValue<SkinPaint>? = nil,
                markWidth: SkinValue<Double>? = nil, bodyFill: SkinValue<SkinFill>? = nil,
                trackColor: SkinValue<SkinPaint>? = nil, valueColor: SkinValue<SkinPaint>? = nil,
                arcWidth: SkinValue<Double>? = nil, centerMark: SkinValue<Bool>? = nil,
                faderStyle: SkinValue<SkinFile.FaderStyle>? = nil,
                capShape: SkinValue<FaderCapShape>? = nil, capFill: SkinValue<SkinFill>? = nil,
                capMark: SkinValue<FaderCapMark>? = nil, trackWidth: SkinValue<Double>? = nil,
                faderSegments: SkinValue<Double>? = nil, segmentGap: SkinValue<Double>? = nil,
                platterStyle: SkinValue<SkinFile.PlatterStyle>? = nil,
                rimWidth: SkinValue<Double>? = nil, rimFill: SkinValue<SkinFill>? = nil,
                rimTicks: SkinValue<Double>? = nil, discFill: SkinValue<SkinFill>? = nil,
                grooveColor: SkinValue<SkinPaint>? = nil, grooveCount: SkinValue<Double>? = nil,
                marker: SkinValue<PlatterMarker>? = nil, markerColor: SkinValue<SkinPaint>? = nil,
                markerSize: SkinValue<Double>? = nil, center: SkinValue<PlatterCenter>? = nil,
                centerFraction: SkinValue<Double>? = nil,
                meterStyle: SkinValue<MeterStyle>? = nil, meterSegments: SkinValue<Double>? = nil,
                lowColor: SkinValue<SkinPaint>? = nil, midColor: SkinValue<SkinPaint>? = nil,
                highColor: SkinValue<SkinPaint>? = nil, offColor: SkinValue<SkinPaint>? = nil,
                peakHold: SkinValue<Bool>? = nil, peakColor: SkinValue<SkinPaint>? = nil,
                needleColor: SkinValue<SkinPaint>? = nil, needleWidth: SkinValue<Double>? = nil) {
        self.style = style; self.shape = shape; self.chamfer = chamfer; self.corner = corner
        self.borderWidth = borderWidth; self.indicator = indicator
        self.indicatorColor = indicatorColor; self.iconScale = iconScale; self.states = states
        self.knobStyle = knobStyle; self.ticks = ticks; self.tickLength = tickLength
        self.tickColor = tickColor; self.knobIndicator = knobIndicator
        self.markColor = markColor; self.markWidth = markWidth; self.bodyFill = bodyFill
        self.trackColor = trackColor; self.valueColor = valueColor; self.arcWidth = arcWidth
        self.centerMark = centerMark
        self.faderStyle = faderStyle; self.capShape = capShape; self.capFill = capFill
        self.capMark = capMark; self.trackWidth = trackWidth
        self.faderSegments = faderSegments; self.segmentGap = segmentGap
        self.platterStyle = platterStyle; self.rimWidth = rimWidth; self.rimFill = rimFill
        self.rimTicks = rimTicks; self.discFill = discFill; self.grooveColor = grooveColor
        self.grooveCount = grooveCount; self.marker = marker; self.markerColor = markerColor
        self.markerSize = markerSize; self.center = center; self.centerFraction = centerFraction
        self.meterStyle = meterStyle; self.meterSegments = meterSegments
        self.lowColor = lowColor; self.midColor = midColor; self.highColor = highColor
        self.offColor = offColor; self.peakHold = peakHold; self.peakColor = peakColor
        self.needleColor = needleColor; self.needleWidth = needleWidth
    }

    public func merged(over other: ControlStyle) -> ControlStyle {
        ControlStyle(style: boxed(mergeV2(style, other.style?.value)),
                     shape: boxed(mergeV2(shape, other.shape?.value)),
                     chamfer: boxed(mergeV2(chamfer, other.chamfer?.value)),
                     corner: boxed(mergeV2(corner, other.corner?.value)),
                     borderWidth: boxed(mergeV2(borderWidth, other.borderWidth?.value)),
                     indicator: boxed(mergeV2(indicator, other.indicator?.value)),
                     indicatorColor: boxed(mergeV2(indicatorColor, other.indicatorColor?.value)),
                     iconScale: boxed(mergeV2(iconScale, other.iconScale?.value)),
                     states: mergeStates(states, boxed(other.states?.value)),
                     knobStyle: boxed(mergeV2(knobStyle, other.knobStyle?.value)),
                     ticks: boxed(mergeV2(ticks, other.ticks?.value)),
                     tickLength: boxed(mergeV2(tickLength, other.tickLength?.value)),
                     tickColor: boxed(mergeV2(tickColor, other.tickColor?.value)),
                     knobIndicator: boxed(mergeV2(knobIndicator, other.knobIndicator?.value)),
                     markColor: boxed(mergeV2(markColor, other.markColor?.value)),
                     markWidth: boxed(mergeV2(markWidth, other.markWidth?.value)),
                     bodyFill: boxed(mergeV2(bodyFill, other.bodyFill?.value)),
                     trackColor: boxed(mergeV2(trackColor, other.trackColor?.value)),
                     valueColor: boxed(mergeV2(valueColor, other.valueColor?.value)),
                     arcWidth: boxed(mergeV2(arcWidth, other.arcWidth?.value)),
                     centerMark: boxed(mergeV2(centerMark, other.centerMark?.value)),
                     faderStyle: boxed(mergeV2(faderStyle, other.faderStyle?.value)),
                     capShape: boxed(mergeV2(capShape, other.capShape?.value)),
                     capFill: boxed(mergeV2(capFill, other.capFill?.value)),
                     capMark: boxed(mergeV2(capMark, other.capMark?.value)),
                     trackWidth: boxed(mergeV2(trackWidth, other.trackWidth?.value)),
                     faderSegments: boxed(mergeV2(faderSegments, other.faderSegments?.value)),
                     segmentGap: boxed(mergeV2(segmentGap, other.segmentGap?.value)),
                     platterStyle: boxed(mergeV2(platterStyle, other.platterStyle?.value)),
                     rimWidth: boxed(mergeV2(rimWidth, other.rimWidth?.value)),
                     rimFill: boxed(mergeV2(rimFill, other.rimFill?.value)),
                     rimTicks: boxed(mergeV2(rimTicks, other.rimTicks?.value)),
                     discFill: boxed(mergeV2(discFill, other.discFill?.value)),
                     grooveColor: boxed(mergeV2(grooveColor, other.grooveColor?.value)),
                     grooveCount: boxed(mergeV2(grooveCount, other.grooveCount?.value)),
                     marker: boxed(mergeV2(marker, other.marker?.value)),
                     markerColor: boxed(mergeV2(markerColor, other.markerColor?.value)),
                     markerSize: boxed(mergeV2(markerSize, other.markerSize?.value)),
                     center: boxed(mergeV2(center, other.center?.value)),
                     centerFraction: boxed(mergeV2(centerFraction, other.centerFraction?.value)),
                     meterStyle: boxed(mergeV2(meterStyle, other.meterStyle?.value)),
                     meterSegments: boxed(mergeV2(meterSegments, other.meterSegments?.value)),
                     lowColor: boxed(mergeV2(lowColor, other.lowColor?.value)),
                     midColor: boxed(mergeV2(midColor, other.midColor?.value)),
                     highColor: boxed(mergeV2(highColor, other.highColor?.value)),
                     offColor: boxed(mergeV2(offColor, other.offColor?.value)),
                     peakHold: boxed(mergeV2(peakHold, other.peakHold?.value)),
                     peakColor: boxed(mergeV2(peakColor, other.peakColor?.value)),
                     needleColor: boxed(mergeV2(needleColor, other.needleColor?.value)),
                     needleWidth: boxed(mergeV2(needleWidth, other.needleWidth?.value)))
    }

    public var isEmpty: Bool {
        style == nil && shape == nil && chamfer == nil && corner == nil && borderWidth == nil
            && indicator == nil && indicatorColor == nil && iconScale == nil && states == nil
            && knobStyle == nil && ticks == nil && tickLength == nil && tickColor == nil
            && knobIndicator == nil && markColor == nil && markWidth == nil && bodyFill == nil
            && trackColor == nil && valueColor == nil && arcWidth == nil && centerMark == nil
            && faderStyle == nil && capShape == nil && capFill == nil && capMark == nil
            && trackWidth == nil && faderSegments == nil && segmentGap == nil
            && platterStyle == nil && rimWidth == nil && rimFill == nil && rimTicks == nil
            && discFill == nil && grooveColor == nil && grooveCount == nil && marker == nil
            && markerColor == nil && markerSize == nil && center == nil && centerFraction == nil
            && meterStyle == nil && meterSegments == nil && lowColor == nil && midColor == nil
            && highColor == nil && offColor == nil && peakHold == nil && peakColor == nil
            && needleColor == nil && needleWidth == nil
    }
}

/// A waveform, as a file writes it. Absent fields keep the drawing of version 1.
public struct WaveformStyle: Equatable, Sendable {
    public var style: SkinValue<WaveformStyleKind>?
    public var mirror: SkinValue<Bool>?
    public var colorMode: SkinValue<WaveformColorMode>?
    public var lineColor: SkinValue<SkinPaint>?
    public var lineWidth: SkinValue<Double>?
    public var barWidth: SkinValue<Double>?
    public var barGap: SkinValue<Double>?
    public var background: SkinValue<SkinFill>?
    public var grid: SkinValue<WaveformGrid>?
    public var gridColor: SkinValue<SkinPaint>?
    public var gridOpacity: SkinValue<Double>?
    public var playheadStyle: SkinValue<PlayheadStyle>?
    public var playheadWidth: SkinValue<Double>?
    public var playheadColor: SkinValue<SkinPaint>?
    public var cueColor: SkinValue<SkinPaint>?
    public var loopColor: SkinValue<SkinPaint>?
    public var playedOpacity: SkinValue<Double>?
    public var unplayedOpacity: SkinValue<Double>?

    public init(style: SkinValue<WaveformStyleKind>? = nil, mirror: SkinValue<Bool>? = nil,
                colorMode: SkinValue<WaveformColorMode>? = nil, lineColor: SkinValue<SkinPaint>? = nil,
                lineWidth: SkinValue<Double>? = nil, barWidth: SkinValue<Double>? = nil,
                barGap: SkinValue<Double>? = nil, background: SkinValue<SkinFill>? = nil,
                grid: SkinValue<WaveformGrid>? = nil, gridColor: SkinValue<SkinPaint>? = nil,
                gridOpacity: SkinValue<Double>? = nil, playheadStyle: SkinValue<PlayheadStyle>? = nil,
                playheadWidth: SkinValue<Double>? = nil, playheadColor: SkinValue<SkinPaint>? = nil,
                cueColor: SkinValue<SkinPaint>? = nil, loopColor: SkinValue<SkinPaint>? = nil,
                playedOpacity: SkinValue<Double>? = nil, unplayedOpacity: SkinValue<Double>? = nil) {
        self.style = style; self.mirror = mirror; self.colorMode = colorMode
        self.lineColor = lineColor; self.lineWidth = lineWidth; self.barWidth = barWidth
        self.barGap = barGap; self.background = background; self.grid = grid
        self.gridColor = gridColor; self.gridOpacity = gridOpacity
        self.playheadStyle = playheadStyle; self.playheadWidth = playheadWidth
        self.playheadColor = playheadColor; self.cueColor = cueColor; self.loopColor = loopColor
        self.playedOpacity = playedOpacity; self.unplayedOpacity = unplayedOpacity
    }

    public func merged(over other: WaveformStyle) -> WaveformStyle {
        WaveformStyle(
            style: boxed(mergeV2(style, other.style?.value)),
            mirror: boxed(mergeV2(mirror, other.mirror?.value)),
            colorMode: boxed(mergeV2(colorMode, other.colorMode?.value)),
            lineColor: boxed(mergeV2(lineColor, other.lineColor?.value)),
            lineWidth: boxed(mergeV2(lineWidth, other.lineWidth?.value)),
            barWidth: boxed(mergeV2(barWidth, other.barWidth?.value)),
            barGap: boxed(mergeV2(barGap, other.barGap?.value)),
            background: boxed(mergeV2(background, other.background?.value)),
            grid: boxed(mergeV2(grid, other.grid?.value)),
            gridColor: boxed(mergeV2(gridColor, other.gridColor?.value)),
            gridOpacity: boxed(mergeV2(gridOpacity, other.gridOpacity?.value)),
            playheadStyle: boxed(mergeV2(playheadStyle, other.playheadStyle?.value)),
            playheadWidth: boxed(mergeV2(playheadWidth, other.playheadWidth?.value)),
            playheadColor: boxed(mergeV2(playheadColor, other.playheadColor?.value)),
            cueColor: boxed(mergeV2(cueColor, other.cueColor?.value)),
            loopColor: boxed(mergeV2(loopColor, other.loopColor?.value)),
            playedOpacity: boxed(mergeV2(playedOpacity, other.playedOpacity?.value)),
            unplayedOpacity: boxed(mergeV2(unplayedOpacity, other.unplayedOpacity?.value)))
    }

    public var isEmpty: Bool {
        style == nil && mirror == nil && colorMode == nil && lineColor == nil && lineWidth == nil
            && barWidth == nil && barGap == nil && background == nil && grid == nil
            && gridColor == nil && gridOpacity == nil && playheadStyle == nil
            && playheadWidth == nil && playheadColor == nil && cueColor == nil && loopColor == nil
            && playedOpacity == nil && unplayedOpacity == nil
    }
}

/// The display of a deck (or of one of its parts), as a file writes it.
public struct DisplayStyle: Equatable, Sendable {
    public var style: SkinValue<DisplayStyleKind>?
    public var background: SkinValue<SkinFill>?
    public var borderColor: SkinValue<SkinPaint>?
    public var padding: SkinValue<Double>?
    public var scanlineOpacity: SkinValue<Double>?
    public var numericColor: SkinValue<SkinPaint>?
    public var inactiveColor: SkinValue<SkinPaint>?
    public var timeEmphasis: SkinValue<TimeEmphasis>?

    public init(style: SkinValue<DisplayStyleKind>? = nil, background: SkinValue<SkinFill>? = nil,
                borderColor: SkinValue<SkinPaint>? = nil, padding: SkinValue<Double>? = nil,
                scanlineOpacity: SkinValue<Double>? = nil, numericColor: SkinValue<SkinPaint>? = nil,
                inactiveColor: SkinValue<SkinPaint>? = nil, timeEmphasis: SkinValue<TimeEmphasis>? = nil) {
        self.style = style; self.background = background; self.borderColor = borderColor
        self.padding = padding; self.scanlineOpacity = scanlineOpacity
        self.numericColor = numericColor; self.inactiveColor = inactiveColor
        self.timeEmphasis = timeEmphasis
    }

    public func merged(over other: DisplayStyle) -> DisplayStyle {
        DisplayStyle(
            style: boxed(mergeV2(style, other.style?.value)),
            background: boxed(mergeV2(background, other.background?.value)),
            borderColor: boxed(mergeV2(borderColor, other.borderColor?.value)),
            padding: boxed(mergeV2(padding, other.padding?.value)),
            scanlineOpacity: boxed(mergeV2(scanlineOpacity, other.scanlineOpacity?.value)),
            numericColor: boxed(mergeV2(numericColor, other.numericColor?.value)),
            inactiveColor: boxed(mergeV2(inactiveColor, other.inactiveColor?.value)),
            timeEmphasis: boxed(mergeV2(timeEmphasis, other.timeEmphasis?.value)))
    }

    public var isEmpty: Bool {
        style == nil && background == nil && borderColor == nil && padding == nil
            && scanlineOpacity == nil && numericColor == nil && inactiveColor == nil
            && timeEmphasis == nil
    }
}

/// The type of the booth, as a file writes it. `family` is the same property as the version 1
/// `font`, and `labelScale` the same as `label_size`.
public struct TypographyStyle: Equatable, Sendable {
    public var family: SkinValue<SkinFile.FontDesign>?
    public var numericFamily: SkinValue<NumericFamily>?
    public var titleWeight: SkinValue<TitleWeight>?
    public var labelWeight: SkinValue<LabelWeight>?
    public var numericScale: SkinValue<Double>?
    public var labelScale: SkinValue<Double>?
    public var tracking: SkinValue<Double>?

    public init(family: SkinValue<SkinFile.FontDesign>? = nil,
                numericFamily: SkinValue<NumericFamily>? = nil,
                titleWeight: SkinValue<TitleWeight>? = nil,
                labelWeight: SkinValue<LabelWeight>? = nil,
                numericScale: SkinValue<Double>? = nil,
                labelScale: SkinValue<Double>? = nil,
                tracking: SkinValue<Double>? = nil) {
        self.family = family; self.numericFamily = numericFamily
        self.titleWeight = titleWeight; self.labelWeight = labelWeight
        self.numericScale = numericScale; self.labelScale = labelScale; self.tracking = tracking
    }

    public func merged(over other: TypographyStyle) -> TypographyStyle {
        TypographyStyle(
            family: boxed(mergeV2(family, other.family?.value)),
            numericFamily: boxed(mergeV2(numericFamily, other.numericFamily?.value)),
            titleWeight: boxed(mergeV2(titleWeight, other.titleWeight?.value)),
            labelWeight: boxed(mergeV2(labelWeight, other.labelWeight?.value)),
            numericScale: boxed(mergeV2(numericScale, other.numericScale?.value)),
            labelScale: boxed(mergeV2(labelScale, other.labelScale?.value)),
            tracking: boxed(mergeV2(tracking, other.tracking?.value)))
    }

    public var isEmpty: Bool {
        family == nil && numericFamily == nil && titleWeight == nil && labelWeight == nil
            && numericScale == nil && labelScale == nil && tracking == nil
    }
}

/// The track lists of the booth (the library table and the queues beside the decks), as a file
/// writes them. Every field absent keeps today's drawing.
public struct LibraryStyle: Equatable, Sendable {
    public var rowHeight: SkinValue<Double>?
    public var rowFill: SkinValue<SkinPaint>?
    public var rowAlternate: SkinValue<SkinPaint>?
    public var rowCorner: SkinValue<Double>?
    public var selectionFill: SkinValue<SkinFill>?
    public var selectionText: SkinValue<SkinPaint>?
    public var separator: SkinValue<LibrarySeparator>?
    public var separatorColor: SkinValue<SkinPaint>?
    public var headerFill: SkinValue<SkinPaint>?
    public var headerText: SkinValue<SkinPaint>?
    public var text: SkinValue<SkinPaint>?
    public var secondaryText: SkinValue<SkinPaint>?

    public init(rowHeight: SkinValue<Double>? = nil, rowFill: SkinValue<SkinPaint>? = nil,
                rowAlternate: SkinValue<SkinPaint>? = nil, rowCorner: SkinValue<Double>? = nil,
                selectionFill: SkinValue<SkinFill>? = nil, selectionText: SkinValue<SkinPaint>? = nil,
                separator: SkinValue<LibrarySeparator>? = nil,
                separatorColor: SkinValue<SkinPaint>? = nil,
                headerFill: SkinValue<SkinPaint>? = nil, headerText: SkinValue<SkinPaint>? = nil,
                text: SkinValue<SkinPaint>? = nil, secondaryText: SkinValue<SkinPaint>? = nil) {
        self.rowHeight = rowHeight; self.rowFill = rowFill; self.rowAlternate = rowAlternate
        self.rowCorner = rowCorner; self.selectionFill = selectionFill
        self.selectionText = selectionText; self.separator = separator
        self.separatorColor = separatorColor; self.headerFill = headerFill
        self.headerText = headerText; self.text = text; self.secondaryText = secondaryText
    }

    public func merged(over other: LibraryStyle) -> LibraryStyle {
        LibraryStyle(
            rowHeight: boxed(mergeV2(rowHeight, other.rowHeight?.value)),
            rowFill: boxed(mergeV2(rowFill, other.rowFill?.value)),
            rowAlternate: boxed(mergeV2(rowAlternate, other.rowAlternate?.value)),
            rowCorner: boxed(mergeV2(rowCorner, other.rowCorner?.value)),
            selectionFill: boxed(mergeV2(selectionFill, other.selectionFill?.value)),
            selectionText: boxed(mergeV2(selectionText, other.selectionText?.value)),
            separator: boxed(mergeV2(separator, other.separator?.value)),
            separatorColor: boxed(mergeV2(separatorColor, other.separatorColor?.value)),
            headerFill: boxed(mergeV2(headerFill, other.headerFill?.value)),
            headerText: boxed(mergeV2(headerText, other.headerText?.value)),
            text: boxed(mergeV2(text, other.text?.value)),
            secondaryText: boxed(mergeV2(secondaryText, other.secondaryText?.value)))
    }

    public var isEmpty: Bool {
        rowHeight == nil && rowFill == nil && rowAlternate == nil && rowCorner == nil
            && selectionFill == nil && selectionText == nil && separator == nil
            && separatorColor == nil && headerFill == nil && headerText == nil
            && text == nil && secondaryText == nil
    }
}

private func mergeRoleStyles<Key: Hashable, Value: Equatable & Sendable>(
    _ child: [Key: SkinValue<Value>], _ parent: [Key: SkinValue<Value>],
    empty: Value, merge: (Value, Value) -> Value) -> [Key: SkinValue<Value>] {
    var out = parent.filter { !$0.value.isNative }
    for (key, slot) in child {
        switch slot {
        case .native: out[key] = nil
        case .set(let style): out[key] = .set(merge(style, out[key]?.value ?? empty))
        }
    }
    return out
}

/// The `waveform` object: one style, and one per role.
public struct WaveformFamily: Equatable, Sendable {
    public var style: WaveformStyle
    public var roles: [WaveformRole: SkinValue<WaveformStyle>]

    public init(style: WaveformStyle = WaveformStyle(),
                roles: [WaveformRole: SkinValue<WaveformStyle>] = [:]) {
        self.style = style; self.roles = roles
    }

    public func merged(over other: WaveformFamily) -> WaveformFamily {
        WaveformFamily(style: style.merged(over: other.style),
                       roles: mergeRoleStyles(roles, other.roles, empty: WaveformStyle()) {
                           $0.merged(over: $1)
                       })
    }

    public var isEmpty: Bool { style.isEmpty && roles.isEmpty }
}

/// The `displays` object: one style, and one per role.
public struct DisplayFamily: Equatable, Sendable {
    public var style: DisplayStyle
    public var roles: [DisplayRole: SkinValue<DisplayStyle>]

    public init(style: DisplayStyle = DisplayStyle(),
                roles: [DisplayRole: SkinValue<DisplayStyle>] = [:]) {
        self.style = style; self.roles = roles
    }

    public func merged(over other: DisplayFamily) -> DisplayFamily {
        DisplayFamily(style: style.merged(over: other.style),
                      roles: mergeRoleStyles(roles, other.roles, empty: DisplayStyle()) {
                          $0.merged(over: $1)
                      })
    }

    public var isEmpty: Bool { style.isEmpty && roles.isEmpty }
}

/// The `controls` object of a file or zone: one slot per family, one per role. Roles are keyed by
/// their name, since a role is read only by the family it belongs to.
public struct ControlsStyle: Equatable, Sendable {
    public var families: [ControlFamily: SkinValue<ControlStyle>]
    public var roles: [String: SkinValue<ControlStyle>]

    public init(families: [ControlFamily: SkinValue<ControlStyle>] = [:],
                roles: [String: SkinValue<ControlStyle>] = [:]) {
        self.families = families; self.roles = roles
    }

    public func merged(over other: ControlsStyle) -> ControlsStyle {
        ControlsStyle(families: mergeStyles(families, other.families), roles: mergeStyles(roles, other.roles))
    }

    public var isEmpty: Bool { families.isEmpty && roles.isEmpty }
}

/// What a zone may override.
public struct ZoneStyle: Equatable, Sendable {
    public var surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?
    public var controls: SkinValue<ControlsStyle>?
    public var waveform: SkinValue<WaveformFamily>?
    public var displays: SkinValue<DisplayFamily>?
    public var typography: SkinValue<TypographyStyle>?
    public var library: SkinValue<LibraryStyle>?

    public init(surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? = nil,
                controls: SkinValue<ControlsStyle>? = nil,
                waveform: SkinValue<WaveformFamily>? = nil,
                displays: SkinValue<DisplayFamily>? = nil,
                typography: SkinValue<TypographyStyle>? = nil,
                library: SkinValue<LibraryStyle>? = nil) {
        self.surfaces = surfaces; self.controls = controls; self.waveform = waveform
        self.displays = displays; self.typography = typography; self.library = library
    }

    public func merged(over other: ZoneStyle) -> ZoneStyle {
        ZoneStyle(surfaces: mergeSurfaces(surfaces, other.surfaces),
                  controls: mergeControls(controls, other.controls),
                  waveform: mergeWaveformFamilies(waveform, other.waveform),
                  displays: mergeDisplayFamilies(displays, other.displays),
                  typography: mergeTypography(typography, other.typography),
                  library: mergeLibrary(library, other.library))
    }

    public var isEmpty: Bool {
        surfaces == nil && controls == nil && waveform == nil && displays == nil
            && typography == nil && library == nil
    }
}

/// Everything a file says about surfaces, controls and zones. The one place styles are looked up:
/// the cascade is global family → global role → zone family → zone role for controls, and
/// global surface → zone surface for surfaces, `deck` before `deck_a`/`deck_b`.
public struct SkinStyles: Equatable, Sendable {
    public var surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?
    public var controls: SkinValue<ControlsStyle>?
    public var zones: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>?
    public var waveform: SkinValue<WaveformFamily>?
    public var displays: SkinValue<DisplayFamily>?
    public var typography: SkinValue<TypographyStyle>?
    public var library: SkinValue<LibraryStyle>?

    public init(surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? = nil,
                controls: SkinValue<ControlsStyle>? = nil,
                zones: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>? = nil,
                waveform: SkinValue<WaveformFamily>? = nil,
                displays: SkinValue<DisplayFamily>? = nil,
                typography: SkinValue<TypographyStyle>? = nil,
                library: SkinValue<LibraryStyle>? = nil) {
        self.surfaces = surfaces; self.controls = controls; self.zones = zones
        self.waveform = waveform; self.displays = displays; self.typography = typography
        self.library = library
    }

    public static func chain(_ zone: BoothZone?) -> [BoothZone] {
        guard let zone else { return [] }
        switch zone {
        case .deck_a: return [.deck, .deck_a]
        case .deck_b: return [.deck, .deck_b]
        default: return [zone]
        }
    }

    /// A waveform belongs to its deck even inside the `waveform` zone: the block first, then
    /// `deck`, then `deck_a` or `deck_b`.
    public static func waveformChain(_ zone: BoothZone?) -> [BoothZone] {
        switch zone {
        case .deck_a?: return [.waveform, .deck, .deck_a]
        case .deck_b?: return [.waveform, .deck, .deck_b]
        case .deck?: return [.waveform, .deck]
        case .waveform?: return [.waveform]
        default: return []
        }
    }

    /// A level is first cleaned of its `@native` markers: along `based_on` they have already
    /// removed what they were meant to; in the cascade they then behave as if never written.
    private func cleaned(_ style: SurfaceStyle) -> SurfaceStyle { style.merged(over: SurfaceStyle()) }

    private func cleaned(_ style: ControlStyle) -> ControlStyle { style.merged(over: ControlStyle()) }

    public func surfaceStyle(_ role: SurfaceRole, zone: BoothZone? = nil) -> SurfaceStyle {
        var style = cleaned(surfaces?.value?[role]?.value ?? SurfaceStyle())
        for step in Self.chain(zone) {
            if let override = zones?.value?[step]?.value?.surfaces?.value?[role]?.value {
                style = cleaned(override).merged(over: style)
            }
        }
        return style
    }

    /// The one cascade of every family: global family → global role → zone family → zone role,
    /// with `deck` before `deck_a`/`deck_b`.
    public func controlStyle(_ family: ControlFamily, role: String = "default",
                             zone: BoothZone? = nil) -> ControlStyle {
        var style = cleaned(controls?.value?.families[family]?.value ?? ControlStyle())
        if let override = controls?.value?.roles[role]?.value {
            style = cleaned(override).merged(over: style)
        }
        for step in Self.chain(zone) {
            guard let controls = zones?.value?[step]?.value?.controls?.value else { continue }
            if let override = controls.families[family]?.value {
                style = cleaned(override).merged(over: style)
            }
            if let override = controls.roles[role]?.value {
                style = cleaned(override).merged(over: style)
            }
        }
        return style
    }

    /// A button's style, with its typed role.
    public func controlStyle(_ family: ControlFamily, role: PadRole,
                             zone: BoothZone? = nil) -> ControlStyle {
        controlStyle(family, role: role.rawValue, zone: zone)
    }

    public func knobStyle(_ role: KnobRole = .default, zone: BoothZone? = nil) -> ControlStyle {
        controlStyle(.knob, role: role.rawValue, zone: zone)
    }

    public func faderStyle(_ role: FaderRole = .default, zone: BoothZone? = nil) -> ControlStyle {
        controlStyle(.fader, role: role.rawValue, zone: zone)
    }

    public func meterStyle(_ role: MeterRole = .default, zone: BoothZone? = nil) -> ControlStyle {
        controlStyle(.meter, role: role.rawValue, zone: zone)
    }

    public func platterStyle(zone: BoothZone? = nil) -> ControlStyle {
        controlStyle(.platter, zone: zone)
    }

    private func cleaned(_ style: WaveformStyle) -> WaveformStyle { style.merged(over: WaveformStyle()) }
    private func cleaned(_ style: DisplayStyle) -> DisplayStyle { style.merged(over: DisplayStyle()) }
    private func cleaned(_ style: TypographyStyle) -> TypographyStyle { style.merged(over: TypographyStyle()) }
    private func cleaned(_ style: LibraryStyle) -> LibraryStyle { style.merged(over: LibraryStyle()) }

    /// A waveform's style: family → role → the zone's family and role, along `waveformChain`.
    public func waveformStyle(_ role: WaveformRole = .scrolling, zone: BoothZone? = nil) -> WaveformStyle {
        var style = cleaned(waveform?.value?.style ?? WaveformStyle())
        if let override = waveform?.value?.roles[role]?.value {
            style = cleaned(override).merged(over: style)
        }
        for step in Self.waveformChain(zone) {
            guard let family = zones?.value?[step]?.value?.waveform?.value else { continue }
            style = cleaned(family.style).merged(over: style)
            if let override = family.roles[role]?.value {
                style = cleaned(override).merged(over: style)
            }
        }
        return style
    }

    /// A display's style: family → role → the zone's family and role. `role` nil reads the
    /// family alone, which is the ground of the display.
    public func displayStyle(_ role: DisplayRole? = nil, zone: BoothZone? = nil) -> DisplayStyle {
        var style = cleaned(displays?.value?.style ?? DisplayStyle())
        if let role, let override = displays?.value?.roles[role]?.value {
            style = cleaned(override).merged(over: style)
        }
        for step in Self.chain(zone) {
            guard let family = zones?.value?[step]?.value?.displays?.value else { continue }
            style = cleaned(family.style).merged(over: style)
            if let role, let override = family.roles[role]?.value {
                style = cleaned(override).merged(over: style)
            }
        }
        return style
    }

    /// The type of a zone: the global typography, then the zone's, field by field.
    public func typographyStyle(zone: BoothZone? = nil) -> TypographyStyle {
        var style = cleaned(typography?.value ?? TypographyStyle())
        for step in Self.chain(zone) {
            if let override = zones?.value?[step]?.value?.typography?.value {
                style = cleaned(override).merged(over: style)
            }
        }
        return style
    }

    /// The style of the library lists: the top-level `library`, then `zones.library`, which wins.
    public func libraryStyle(zone: BoothZone? = nil) -> LibraryStyle {
        var style = cleaned(library?.value ?? LibraryStyle())
        if zone == .library, let override = zones?.value?[.library]?.value?.library?.value {
            style = cleaned(override).merged(over: style)
        }
        return style
    }

    public func merged(over other: SkinStyles) -> SkinStyles {
        SkinStyles(surfaces: mergeSurfaces(surfaces, other.surfaces),
                   controls: mergeControls(controls, other.controls),
                   zones: mergeZones(zones, other.zones),
                   waveform: mergeWaveformFamilies(waveform, other.waveform),
                   displays: mergeDisplayFamilies(displays, other.displays),
                   typography: mergeTypography(typography, other.typography),
                   library: mergeLibrary(library, other.library))
    }

    public var isEmpty: Bool {
        surfaces == nil && controls == nil && zones == nil && waveform == nil
            && displays == nil && typography == nil && library == nil
    }
}

/// The bounded cache of texture tiles: at most `limits.tiles` entries and `limits.bytes` of pixel
/// data, least recently used evicted first. `count` and `byteCount` are the two figures a test reads.
public enum TextureTileLimits {
    public static let tiles = 32
    public static let bytes = 16 << 20
}

public final class TextureTileCache<Key: Hashable, Tile> {
    public typealias Limits = TextureTileLimits

    private struct Entry {
        var tile: Tile
        var bytes: Int
        var used: UInt64
    }

    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0

    public init() {}

    public var count: Int { entries.count }
    public var byteCount: Int { entries.values.reduce(0) { $0 + $1.bytes } }

    public func value(for key: Key) -> Tile? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.used = clock
        entries[key] = entry
        return entry.tile
    }

    /// The tile for `key`, made once by `make` (which returns its pixel size in bytes) when absent.
    public func value(for key: Key, orMake make: () -> (Tile, Int)?) -> Tile? {
        if let tile = value(for: key) { return tile }
        guard let made = make() else { return nil }
        insert(made.0, bytes: made.1, for: key)
        return made.0
    }

    public func insert(_ tile: Tile, bytes: Int, for key: Key) {
        clock &+= 1
        entries[key] = Entry(tile: tile, bytes: max(0, bytes), used: clock)
        while entries.count > Limits.tiles || byteCount > Limits.bytes {
            guard let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key else { break }
            entries.removeValue(forKey: oldest)
        }
    }

    public func removeAll() { entries.removeAll() }
}

/// A skin as its file writes it.
public struct SkinFile: Equatable, Sendable, Identifiable {
    public static let fileExtension = "tmskin"
    public static let heaviestFile = 256 << 10
    public static let mostSkins = 200
    public static let baseIDs = ["night", "steel", "studio"]

    public enum FontDesign: String, CaseIterable, Sendable { case standard = "default", rounded, monospaced, serif }
    public enum Scheme: String, CaseIterable, Sendable { case dark, light }
    public enum ButtonStyle: String, CaseIterable, Sendable { case raised, flat, outlined, glass, bevel }
    public enum KnobStyle: String, CaseIterable, Sendable { case dial, flat, ring, vintage, segmented, pointer }
    public enum FaderStyle: String, CaseIterable, Sendable { case cap, bar, segmented }
    public enum PlatterStyle: String, CaseIterable, Sendable { case record, flat, jog, mechanical, segmented }
    public enum MixerPlacement: String, CaseIterable, Sendable { case centre, bottom, left, right }
    public enum WavesPlacement: String, CaseIterable, Sendable { case top, bottom, hidden }
    public enum PlatterPlacement: String, CaseIterable, Sendable { case outer, inner, hidden }
    public enum DeckRow: String, CaseIterable, Sendable { case screen, overview, marks, loops, jumps, transport }
    public enum LowerPlacement: String, CaseIterable, Sendable { case shown, collapsed }

    public struct Layout: Equatable, Sendable {
        public var mixer: MixerPlacement?
        public var waves: WavesPlacement?
        public var platter: PlatterPlacement?
        public var deckOrder: [DeckRow]?
        public var lower: LowerPlacement?
        /// Scale of the gaps between the plates and between the controls of a row: 0.6 to 1.6.
        public var gap: Double?
        /// Scale of the height of the scrolling waveforms: 0.7 to 1.6.
        public var waveHeight: Double?
        /// Scale of the records: 0.7 to 1.15.
        public var platterScale: Double?
        /// Share of the window's height given to the lower part: 0.2 to 0.6.
        public var libraryFraction: Double?

        public init(mixer: MixerPlacement? = nil, waves: WavesPlacement? = nil,
                    platter: PlatterPlacement? = nil, deckOrder: [DeckRow]? = nil,
                    lower: LowerPlacement? = nil, gap: Double? = nil, waveHeight: Double? = nil,
                    platterScale: Double? = nil, libraryFraction: Double? = nil) {
            self.mixer = mixer; self.waves = waves; self.platter = platter
            self.deckOrder = deckOrder; self.lower = lower; self.gap = gap
            self.waveHeight = waveHeight; self.platterScale = platterScale
            self.libraryFraction = libraryFraction
        }
    }

    public struct Metadata: Equatable, Sendable {
        public var author: String?
        public var description: String?
        public var version: String?
        public var license: String?
        public var tags: [String]?

        public init(author: String? = nil, description: String? = nil, version: String? = nil,
                    license: String? = nil, tags: [String]? = nil) {
            self.author = author; self.description = description; self.version = version
            self.license = license; self.tags = tags
        }

        public func merged(over other: Metadata) -> Metadata {
            Metadata(author: author ?? other.author, description: description ?? other.description,
                     version: version ?? other.version, license: license ?? other.license,
                     tags: tags ?? other.tags)
        }

        public var isEmpty: Bool {
            author == nil && description == nil && version == nil && license == nil && tags == nil
        }
    }

    public struct Failure: Error, Equatable, Sendable {
        public let url: URL
        public let message: String
        public init(url: URL, message: String) { self.url = url; self.message = message }
    }

    public let id: String
    public var name: String
    public var basedOn: String?

    public var schemaVersion: Int = 1
    public var metadata: Metadata?
    public var styles = SkinStyles()

    public var backdrop: [SkinColor]?
    public var plate: [SkinColor]?
    public var edge: SkinColor?
    public var corner: Double?
    public var text: SkinColor?
    public var dim: SkinColor?
    public var deckA: SkinColor?
    public var deckB: SkinColor?
    public var accent: SkinColor?
    public var knob: [SkinColor]?
    public var knobMark: SkinColor?
    public var cap: [SkinColor]?
    public var slot: SkinColor?
    public var buttonFace: SkinColor?
    public var screen: SkinColor?
    public var screenText: SkinColor?
    public var disc: [SkinColor]?
    public var groove: SkinColor?
    public var metal: [SkinColor]?
    public var waveLow: SkinColor?
    public var waveMid: SkinColor?
    public var waveHigh: SkinColor?
    public var font: FontDesign?
    public var glow: Double?
    public var screws: Bool?
    public var scheme: Scheme?

    public var buttonStyle: ButtonStyle?
    public var buttonCorner: Double?
    public var knobStyle: KnobStyle?
    public var faderStyle: FaderStyle?
    public var platterStyle: PlatterStyle?
    public var controlScale: Double?
    public var labelSize: Double?

    public var layout: Layout?
    public var warnings: [String] = []
    /// Whether this file (or a file it is based on) writes any V2 object or field. A skin that
    /// writes none keeps the drawing of version 1 to the pixel.
    public var hasV2Styles = false

    public var baseID: String { basedOn ?? "night" }

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    // MARK: Reading

    public static func parse(_ data: Data, url: URL) throws -> SkinFile {
        let raw: Raw
        do { raw = try JSONDecoder().decode(Raw.self, from: data) }
        catch { throw failure(error, url: url) }
        guard let name = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw Failure(url: url, message: L("The skin has no name: the “name” field is missing or empty."))
        }
        var skin = SkinFile(id: url.deletingPathExtension().lastPathComponent, name: name)
        skin.basedOn = raw.based_on
        skin.backdrop = try gradient(raw.backdrop, "backdrop", url)
        skin.plate = try gradient(raw.plate, "plate", url)
        skin.edge = try colour(raw.edge, "edge", url)
        skin.corner = try number(raw.corner, "corner", 0...28, url)
        skin.text = try colour(raw.text, "text", url)
        skin.dim = try colour(raw.dim, "dim", url)
        skin.deckA = try colour(raw.deck_a, "deck_a", url)
        skin.deckB = try colour(raw.deck_b, "deck_b", url)
        skin.accent = try colour(raw.accent, "accent", url)
        skin.knob = try gradient(raw.knob, "knob", url)
        skin.knobMark = try colour(raw.knob_mark, "knob_mark", url)
        skin.cap = try gradient(raw.cap, "cap", url)
        skin.slot = try colour(raw.slot, "slot", url)
        skin.buttonFace = try colour(raw.button_face, "button_face", url)
        skin.screen = try colour(raw.screen, "screen", url)
        skin.screenText = try colour(raw.screen_text, "screen_text", url)
        skin.disc = try gradient(raw.disc, "disc", url)
        skin.groove = try colour(raw.groove, "groove", url)
        skin.metal = try gradient(raw.metal, "metal", url)
        skin.waveLow = try colour(raw.wave_low, "wave_low", url)
        skin.waveMid = try colour(raw.wave_mid, "wave_mid", url)
        skin.waveHigh = try colour(raw.wave_high, "wave_high", url)
        skin.font = try choice(raw.font, "font", FontDesign.self, url)
        skin.glow = try number(raw.glow, "glow", 0...1, url)
        skin.screws = raw.screws
        skin.scheme = try choice(raw.scheme, "scheme", Scheme.self, url)

        skin.buttonStyle = try choice(raw.button_style, "button_style", ButtonStyle.self, url)
        skin.buttonCorner = try number(raw.button_corner, "button_corner", 0...16, url)
        skin.knobStyle = try choice(raw.knob_style, "knob_style", KnobStyle.self, url)
        skin.faderStyle = try choice(raw.fader_style, "fader_style", FaderStyle.self, url)
        skin.platterStyle = try choice(raw.platter_style, "platter_style", PlatterStyle.self, url)
        skin.controlScale = try number(raw.control_scale, "control_scale", 0.85...1.3, url)
        skin.labelSize = try number(raw.label_size, "label_size", 0.85...1.3, url)

        if let rawLayout = raw.layout {
            var layout = Layout()
            layout.mixer = try choice(rawLayout.mixer, "layout.mixer", MixerPlacement.self, url)
            layout.waves = try choice(rawLayout.waves, "layout.waves", WavesPlacement.self, url)
            layout.platter = try choice(rawLayout.platter, "layout.platter", PlatterPlacement.self, url)
            layout.lower = try choice(rawLayout.lower, "layout.lower", LowerPlacement.self, url)
            layout.gap = try number(rawLayout.gap, "layout.gap", 0.6...1.6, url)
            layout.waveHeight = try number(rawLayout.wave_height, "layout.wave_height", 0.7...1.6, url)
            layout.platterScale = try number(rawLayout.platter_scale, "layout.platter_scale", 0.7...1.15, url)
            layout.libraryFraction = try number(rawLayout.library_fraction, "layout.library_fraction", 0.2...0.6, url)
            if let order = rawLayout.deck_order {
                var rows: [DeckRow] = []
                for text in order {
                    guard let row = DeckRow(rawValue: text) else {
                        throw Failure(url: url, message: L("Unknown row “%@” in layout.deck_order.", text))
                    }
                    guard !rows.contains(row) else {
                        throw Failure(url: url, message: L("The row “%@” is named twice in layout.deck_order.", text))
                    }
                    rows.append(row)
                }
                layout.deckOrder = rows
            }
            if layout.mixer != nil || layout.waves != nil || layout.platter != nil
                || layout.deckOrder != nil || layout.lower != nil || layout.gap != nil
                || layout.waveHeight != nil || layout.platterScale != nil || layout.libraryFraction != nil {
                skin.layout = layout
            }
        }

        let version = raw.schema_version ?? 1
        guard version >= 1 else {
            throw Failure(url: url, message: L("Out of range: %@ in schema_version (1 to 2).", "\(version)"))
        }
        skin.schemaVersion = version
        if version > 2 { skin.warnings.append(L("Written for a newer TuneMender: some of it may not be drawn.")) }
        skin.metadata = try readMetadata(raw.metadata, url)
        skin.hasV2Styles = raw.surfaces != nil || raw.controls != nil || raw.zones != nil
            || raw.waveform != nil || raw.displays != nil || raw.typography != nil
            || raw.library != nil
        try skin.readStyles(raw, url: url)
        skin.normalizeV1()
        skin.warnings.append(contentsOf: skin.contrastWarnings())

        let inspection = inspect(data)
        if !inspection.nulls.isEmpty {
            throw Failure(url: url, message: L("Cannot read %@: no value.", inspection.nulls[0]))
        }
        if !inspection.unknown.isEmpty {
            skin.warnings.append(L("Not understood, ignored: %@", inspection.unknown.sorted().joined(separator: ", ")))
        }
        return skin
    }

    // MARK: Contrast warnings

    /// The WCAG contrast warnings of this file, computed from the colours it writes. A token is
    /// resolved first; `@deck` is checked with both deck colours. A pair whose two colours are not
    /// both known says nothing: the warning is never an error.
    public func contrastWarnings() -> [String] {
        let deckAColour = deckA ?? accent ?? SkinColor.rgb(0.16, 0.78, 0.95)
        let deckBColour = deckB ?? accent ?? SkinColor.rgb(0.98, 0.36, 0.62)
        let accentColour = accent ?? SkinColor.rgb(0.99, 0.76, 0.22)
        let textColour = text ?? SkinColor.grey(0.94)
        let dimColour = dim ?? SkinColor.grey(0.55)
        let screenTextColour = screenText ?? SkinColor.grey(0.95)
        func palette(deck: SkinColor?) -> SkinPalette {
            SkinPalette(deckA: deckAColour, deckB: deckBColour, accent: accentColour,
                        text: textColour, dim: dimColour, screenText: screenTextColour,
                        deck: deck)
        }
        // `@deck` is checked with both deck colours; every other paint resolves once.
        func colours(_ paint: SkinPaint) -> [SkinColor] {
            if case .token("@deck") = paint {
                return [palette(deck: deckAColour).colour(paint),
                        palette(deck: deckBColour).colour(paint)]
            }
            return [palette(deck: nil).colour(paint)]
        }
        func colours(_ fill: SkinFill) -> [SkinColor] {
            fill.paints.flatMap(colours)
        }
        func warn(_ text: SkinPaint, on fills: [SkinColor], _ textPath: String,
                  _ fillPath: String, into found: inout [String]) {
            guard !fills.isEmpty else { return }
            var ratio = Double.greatestFiniteMagnitude
            for ink in colours(text) {
                for fill in fills { ratio = min(ratio, SkinContrast.ratio(ink, fill)) }
            }
            guard ratio.isFinite, ratio < 3 else { return }
            found.append(L("Hard to read: %@ on %@ (contrast %@, 3 wanted).",
                           textPath, fillPath, String(format: "%.1f", ratio)))
        }

        var found: [String] = []
        if let text {
            if let fill = styles.surfaces?.value?[.panel]?.value?.fill?.value {
                warn(.colour(text), on: colours(fill), "text", "surfaces.panel.fill", into: &found)
            } else if let plate, !plate.isEmpty {
                warn(.colour(text), on: plate, "text", "plate", into: &found)
            }
        }
        if let screenText {
            if let fill = styles.surfaces?.value?[.screen]?.value?.fill?.value {
                warn(.colour(screenText), on: colours(fill), "screen_text", "surfaces.screen.fill", into: &found)
            } else if let screen {
                warn(.colour(screenText), on: [screen], "screen_text", "screen", into: &found)
            }
        }
        // A button's text on its fill, for normal and active, flat fills only. Gradients and
        // textures are skipped: a contrast ratio is computed from one colour.
        func buttonStates(_ states: ControlStates?, _ path: String) {
            for (name, state) in [("normal", states?.normal), ("active", states?.active)] {
                guard let state, let ink = state.text?.value, let fill = state.fill?.value,
                      case .paint(let paint) = fill else { continue }
                warn(ink, on: colours(paint), "\(path).\(name).text", "\(path).\(name).fill",
                     into: &found)
            }
        }
        buttonStates(styles.controls?.value?.families[.button]?.value?.states?.value,
                     "controls.button.states")
        for key in (styles.controls?.value?.roles ?? [:]).keys.sorted()
        where PadRole(rawValue: key) != nil {
            buttonStates(styles.controls?.value?.roles[key]?.value?.states?.value,
                         "controls.roles.\(key).states")
        }
        // The library text on its row fill, when both are set.
        let library = styles.libraryStyle(zone: .library)
        if let ink = library.text?.value, let paint = library.rowFill?.value {
            let zone = styles.zones?.value?[.library]?.value?.library?.value
            let inkPath = zone?.text?.value != nil ? "zones.library.library.text" : "library.text"
            let fillPath = zone?.rowFill?.value != nil ? "zones.library.library.row_fill" : "library.row_fill"
            warn(ink, on: colours(paint), inkPath, fillPath, into: &found)
        }
        return found
    }

    public static func chosenID(_ saved: String) -> String {
        saved.hasPrefix("file:") ? String(saved.dropFirst("file:".count)) : saved
    }

    public static func load(in folder: URL) -> (skins: [SkinFile], failures: [Failure]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return load(files: (try? skinFiles(in: folder)) ?? [], in: folder)
    }

    private static func skinFiles(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension.lowercased() == fileExtension && !$0.lastPathComponent.hasPrefix(".") }
    }

    /// Check the entire dependency graph with the incoming bytes substituted in memory.
    /// Pre-existing errors elsewhere do not prevent importing or repairing a skin.
    public static func validateImport(_ data: Data, at destination: URL) throws {
        let folder = destination.deletingLastPathComponent()
        let id = destination.deletingPathExtension().lastPathComponent
        guard destination.pathExtension.lowercased() == fileExtension, !destination.lastPathComponent.hasPrefix(".") else {
            throw Failure(url: destination, message: L("This is not a skin file."))
        }
        let files = try skinFiles(in: folder)
        let before = load(files: files, in: folder)
        let others = files.filter { $0.lastPathComponent != destination.lastPathComponent }
        guard others.count < mostSkins else {
            throw Failure(url: destination, message: L("Left out: the folder holds more than %@ skins.", "\(mostSkins)"))
        }
        guard !others.contains(where: { $0.deletingPathExtension().lastPathComponent == id }) else {
            throw Failure(url: destination, message: L("A skin of the same name is already in the folder."))
        }
        let after = load(files: others + [destination], in: folder, replacement: (destination, data))
        let loaded = Set(after.skins.map(\.id))
        let required = Set(before.skins.map(\.id)).union([id])
        if !required.isSubset(of: loaded) {
            let missing = required.subtracting(loaded)
            throw after.failures.first { missing.contains($0.url.deletingPathExtension().lastPathComponent) }
                ?? Failure(url: destination, message: L("This is not a skin file."))
        }
    }

    private static func load(files: [URL], in folder: URL, replacement: (url: URL, data: Data)? = nil)
        -> (skins: [SkinFile], failures: [Failure]) {
        let files = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var parsed: [SkinFile] = []
        var failures: [Failure] = []
        for (index, url) in files.enumerated() {
            guard index < mostSkins else {
                failures.append(Failure(url: url, message: L("Left out: the folder holds more than %@ skins.", "\(mostSkins)")))
                continue
            }
            let incoming = replacement?.url == url ? replacement?.data : nil
            let size = incoming?.count ?? (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= heaviestFile else {
                failures.append(Failure(url: url, message: L("The file is too large (at most 256 KB).")))
                continue
            }
            guard let data = incoming ?? (try? Data(contentsOf: url)) else {
                failures.append(Failure(url: url, message: L("The file cannot be read.")))
                continue
            }
            do {
                let skin = try parse(data, url: url)
                guard !baseIDs.contains(skin.id) else {
                    throw Failure(url: url, message: L("This name is reserved by the application."))
                }
                parsed.append(skin)
            } catch let failure as Failure { failures.append(failure) }
            catch { failures.append(Failure(url: url, message: error.localizedDescription)) }
        }
        let resolved = resolve(parsed, in: folder)
        failures += resolved.failures
        return (resolved.skins, failures)
    }

    private static func resolve(_ skins: [SkinFile], in folder: URL) -> (skins: [SkinFile], failures: [Failure]) {
        let byID = Dictionary(skins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let drawnInCode = Set(baseIDs)
        func url(_ id: String) -> URL { folder.appendingPathComponent(id + "." + fileExtension) }

        var failures: [String: Failure] = [:]
        for skin in skins {
            guard let base = skin.basedOn, !drawnInCode.contains(base), byID[base] == nil else { continue }
            failures[skin.id] = Failure(url: url(skin.id), message: L("Unknown base skin “%@” in based_on.", base))
        }

        var resolved = drawnInCode
        var changed = true
        while changed {
            changed = false
            for skin in skins where failures[skin.id] == nil && !resolved.contains(skin.id) {
                guard let base = skin.basedOn else { resolved.insert(skin.id); changed = true; continue }
                if resolved.contains(base) { resolved.insert(skin.id); changed = true }
            }
        }

        var edges: [String: String] = [:]
        for skin in skins {
            guard let base = skin.basedOn, byID[base] != nil, !resolved.contains(skin.id) else { continue }
            edges[skin.id] = base
        }
        var state: [String: Int] = [:]
        var path: [String] = []
        var cycles: [[String]] = []
        func visit(_ id: String) {
            state[id] = 1
            path.append(id)
            if let base = edges[id] {
                if state[base] == 1 {
                    let start = path.firstIndex(of: base) ?? 0
                    cycles.append(Array(path[start...]))
                } else if state[base] == nil { visit(base) }
            }
            path.removeLast()
            state[id] = 2
        }
        for id in edges.keys.sorted() where state[id] == nil { visit(id) }
        for cycle in cycles {
            let names = cycle.map { $0 + "." + fileExtension }.sorted().joined(separator: ", ")
            let message = L("These skins are based on one another: %@.", names)
            for id in cycle where failures[id] == nil { failures[id] = Failure(url: url(id), message: message) }
        }
        changed = true
        while changed {
            changed = false
            for skin in skins where failures[skin.id] == nil && !resolved.contains(skin.id) {
                guard let base = skin.basedOn, let failure = failures[base] else { continue }
                failures[skin.id] = Failure(url: url(skin.id), message: failure.message)
                changed = true
            }
        }

        return (skins.filter { failures[$0.id] == nil },
                failures.values.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending })
    }

    // MARK: Merging

    /// Along `based_on`, the parent comes first and the child decides. Arrays replace whole;
    /// nested objects merge field by field; `@native` removes what the parent said.
    public func merged(over base: SkinFile) -> SkinFile {
        var result = self
        result.backdrop = backdrop ?? base.backdrop
        result.plate = plate ?? base.plate
        result.edge = edge ?? base.edge
        result.corner = corner ?? base.corner
        result.text = text ?? base.text
        result.dim = dim ?? base.dim
        result.deckA = deckA ?? base.deckA
        result.deckB = deckB ?? base.deckB
        result.accent = accent ?? base.accent
        result.knob = knob ?? base.knob
        result.knobMark = knobMark ?? base.knobMark
        result.cap = cap ?? base.cap
        result.slot = slot ?? base.slot
        result.buttonFace = buttonFace ?? base.buttonFace
        result.screen = screen ?? base.screen
        result.screenText = screenText ?? base.screenText
        result.disc = disc ?? base.disc
        result.groove = groove ?? base.groove
        result.metal = metal ?? base.metal
        result.waveLow = waveLow ?? base.waveLow
        result.waveMid = waveMid ?? base.waveMid
        result.waveHigh = waveHigh ?? base.waveHigh
        result.font = font ?? base.font
        result.glow = glow ?? base.glow
        result.screws = screws ?? base.screws
        result.scheme = scheme ?? base.scheme
        result.buttonStyle = buttonStyle ?? base.buttonStyle
        result.buttonCorner = buttonCorner ?? base.buttonCorner
        result.knobStyle = knobStyle ?? base.knobStyle
        result.faderStyle = faderStyle ?? base.faderStyle
        result.platterStyle = platterStyle ?? base.platterStyle
        result.controlScale = controlScale ?? base.controlScale
        result.labelSize = labelSize ?? base.labelSize
        result.layout = layout ?? base.layout
        result.metadata = metadata?.merged(over: base.metadata ?? Metadata()) ?? base.metadata
        result.styles = styles.merged(over: base.styles)
        result.warnings = Array(Set(warnings + base.warnings)).sorted()
        result.hasV2Styles = hasV2Styles || base.hasV2Styles
        return result
    }

    /// Writes one V1 value into its family's slot, unless the file already says it in V2.
    private mutating func normalise(_ family: ControlFamily, changed: Bool,
                                    _ fill: (inout ControlStyle) -> Void) {
        guard changed, styles.controls?.isNative != true else { return }
        var controls = styles.controls?.value ?? ControlsStyle()
        if let existing = controls.families[family] {
            guard !existing.isNative else { return }
            var style = existing.value ?? ControlStyle()
            fill(&style)
            controls.families[family] = .set(style)
        } else {
            var style = ControlStyle()
            fill(&style)
            controls.families[family] = .set(style)
        }
        styles.controls = .set(controls)
    }

    /// V1 fields become their V2 properties before any merge; the V2 form wins within one file.
    private mutating func normalizeV1() {
        if buttonStyle != nil || buttonCorner != nil {
            let kind = buttonStyle, corner = buttonCorner
            normalise(.button, changed: true) { style in
                if style.style == nil, let value = kind { style.style = .set(value) }
                if style.corner == nil, let value = corner { style.corner = .set(value) }
            }
        }
        if knobStyle != nil {
            let kind = knobStyle
            normalise(.knob, changed: true) { style in
                if style.knobStyle == nil, let value = kind { style.knobStyle = .set(value) }
            }
        }
        if faderStyle != nil {
            let kind = faderStyle
            normalise(.fader, changed: true) { style in
                if style.faderStyle == nil, let value = kind { style.faderStyle = .set(value) }
            }
        }
        if platterStyle != nil {
            let kind = platterStyle
            normalise(.platter, changed: true) { style in
                if style.platterStyle == nil, let value = kind { style.platterStyle = .set(value) }
            }
        }
        if let corner, styles.surfaces?.isNative != true {
            var map = styles.surfaces?.value ?? [:]
            if let existing = map[.panel] {
                if !existing.isNative {
                    var style = existing.value ?? SurfaceStyle()
                    if style.corner == nil { style.corner = .set(corner) }
                    map[.panel] = .set(style)
                    styles.surfaces = .set(map)
                }
            } else {
                map[.panel] = .set(SurfaceStyle(corner: .set(corner)))
                styles.surfaces = .set(map)
            }
        }
        // `font` and `label_size` are the version 1 forms of `typography.family` and
        // `typography.label_scale`; within one file the version 2 form wins.
        if font != nil || labelSize != nil, styles.typography?.isNative != true {
            var style = styles.typography?.value ?? TypographyStyle()
            if style.family == nil, let value = font { style.family = .set(value) }
            if style.labelScale == nil, let value = labelSize { style.labelScale = .set(value) }
            styles.typography = .set(style)
        }
    }

    // MARK: Writing

    /// A complete file, with the version 1 fields also written in their version 2 form.
    public func encoded() throws -> Data {
        var copy = self
        copy.normalizeV1()
        return try copy.encodedNormalized()
    }

    private func encodedNormalized() throws -> Data {
        var raw = Raw()
        raw.name = name
        raw.based_on = basedOn
        if schemaVersion != 1 { raw.schema_version = schemaVersion }
        raw.metadata = metadata.map { RawMetadata($0) }
        raw.backdrop = backdrop?.map(\.hex)
        raw.plate = plate?.map(\.hex)
        raw.edge = edge?.hex
        raw.corner = corner
        raw.text = text?.hex
        raw.dim = dim?.hex
        raw.deck_a = deckA?.hex
        raw.deck_b = deckB?.hex
        raw.accent = accent?.hex
        raw.knob = knob?.map(\.hex)
        raw.knob_mark = knobMark?.hex
        raw.cap = cap?.map(\.hex)
        raw.slot = slot?.hex
        raw.button_face = buttonFace?.hex
        raw.screen = screen?.hex
        raw.screen_text = screenText?.hex
        raw.disc = disc?.map(\.hex)
        raw.groove = groove?.hex
        raw.metal = metal?.map(\.hex)
        raw.wave_low = waveLow?.hex
        raw.wave_mid = waveMid?.hex
        raw.wave_high = waveHigh?.hex
        raw.font = font?.rawValue
        raw.glow = glow
        raw.screws = screws
        raw.scheme = scheme?.rawValue
        raw.button_style = buttonStyle?.rawValue
        raw.button_corner = buttonCorner
        raw.knob_style = knobStyle?.rawValue
        raw.fader_style = faderStyle?.rawValue
        raw.platter_style = platterStyle?.rawValue
        raw.control_scale = controlScale
        raw.label_size = labelSize
        if let layout {
            raw.layout = RawLayout(mixer: layout.mixer?.rawValue, waves: layout.waves?.rawValue,
                                   platter: layout.platter?.rawValue, deck_order: layout.deckOrder?.map(\.rawValue),
                                   lower: layout.lower?.rawValue, gap: layout.gap,
                                   wave_height: layout.waveHeight,
                                   platter_scale: layout.platterScale,
                                   library_fraction: layout.libraryFraction)
        }
        raw.surfaces = SkinFile.rawSurfacesSet(styles.surfaces)
        raw.controls = SkinFile.rawControlsSet(styles.controls)
        raw.zones = SkinFile.rawZones(styles.zones)
        raw.waveform = SkinFile.rawWaveformFamily(styles.waveform)
        raw.displays = SkinFile.rawDisplayFamily(styles.displays)
        raw.typography = SkinFile.rawTypographySlot(styles.typography)
        raw.library = SkinFile.rawLibrarySlot(styles.library)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(raw)
    }

    // MARK: Reading the V2 objects

    private mutating func readStyles(_ raw: Raw, url: URL) throws {
        var undrawn = Set<String>()
        styles.surfaces = try Self.surfacesSet(raw.surfaces, "surfaces", url)
        styles.controls = try Self.controlsSet(raw.controls, "controls", url, undrawn: &undrawn)
        styles.zones = try Self.zonesSet(raw.zones, "zones", url, undrawn: &undrawn)
        styles.waveform = try Self.waveformFamily(raw.waveform, "waveform", url)
        styles.displays = try Self.displayFamily(raw.displays, "displays", url)
        styles.typography = try Self.typographySlot(raw.typography, "typography", url)
        styles.library = try Self.librarySlot(raw.library, "library", url)
        // Pressed, hover and disabled are drawn for buttons; `focused` is kept but never drawn, and
        // a `states` object on a knob, fader, platter or meter is kept but not drawn.
        if undrawn.contains("focused") {
            warnings.append(L("Not drawn: TuneMender shows no focus ring."))
        }
        if undrawn.contains("assigned") {
            warnings.append(L("Only the pads have this state."))
        }
        if undrawn.contains("states") {
            warnings.append(L("Not drawn yet by this version: %@", "states"))
        }
    }

    private static func surfacesSet(_ slot: RawSlot<RawSurfaces>?, _ field: String, _ url: URL)
        throws -> SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            var map: [SurfaceRole: SkinValue<SurfaceStyle>] = [:]
            if let panel = raw.panel { map[.panel] = try surfaceSlot(panel, field + ".panel", url) }
            if let screen = raw.screen { map[.screen] = try surfaceSlot(screen, field + ".screen", url) }
            return .set(map)
        }
    }

    private static func surfaceSlot(_ slot: RawSlot<RawSurfaceStyle>, _ field: String, _ url: URL)
        throws -> SkinValue<SurfaceStyle> {
        switch slot {
        case .native: return .native
        case .object(let raw): return .set(try surface(raw, field, url))
        }
    }

    private static func controlsSet(_ slot: RawSlot<RawControls>?, _ field: String, _ url: URL,
                                    undrawn: inout Set<String>) throws -> SkinValue<ControlsStyle>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            var families: [ControlFamily: SkinValue<ControlStyle>] = [:]
            func family(_ slot: RawSlot<RawControlStyle>?, _ family: ControlFamily) throws {
                guard let slot else { return }
                families[family] = try controlSlot(slot, field + "." + family.rawValue, family,
                                                   url, undrawn: &undrawn)
            }
            try family(raw.button, .button)
            try family(raw.knob, .knob)
            try family(raw.fader, .fader)
            try family(raw.platter, .platter)
            try family(raw.meter, .meter)
            var roles: [String: SkinValue<ControlStyle>] = [:]
            for key in (raw.roles ?? [:]).keys.sorted() {
                // A name no family knows is a warning; `inspect` names its path.
                guard ControlRoleNames.isKnown(key) else { continue }
                let style = try controlSlot(raw.roles![key]!, field + ".roles." + key,
                                            buttonRole: PadRole(rawValue: key) != nil,
                                            url, undrawn: &undrawn)
                // `assigned` is a state of the hot-cue pads alone: on another role it is a warning.
                if key != PadRole.pad.rawValue, style.value?.states?.value?.assigned != nil {
                    undrawn.insert("assigned")
                }
                roles[key] = style
            }
            return .set(ControlsStyle(families: families, roles: roles))
        }
    }

    private static func controlSlot(_ slot: RawSlot<RawControlStyle>, _ field: String,
                                    _ family: ControlFamily, _ url: URL,
                                    undrawn: inout Set<String>) throws -> SkinValue<ControlStyle> {
        switch slot {
        case .native: return .native
        case .object(let raw): return .set(try control(raw, field, family, url, undrawn: &undrawn))
        }
    }

    private static func controlSlot(_ slot: RawSlot<RawControlStyle>, _ field: String,
                                    buttonRole: Bool, _ url: URL,
                                    undrawn: inout Set<String>) throws -> SkinValue<ControlStyle> {
        switch slot {
        case .native: return .native
        case .object(let raw):
            return .set(try roleControl(raw, field, buttonRole: buttonRole, url, undrawn: &undrawn))
        }
    }

    private static func zonesSet(_ slot: RawSlot<[String: RawSlot<RawZone>]>?, _ field: String, _ url: URL,
                                 undrawn: inout Set<String>) throws -> SkinValue<[BoothZone: SkinValue<ZoneStyle>]>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            var map: [BoothZone: SkinValue<ZoneStyle>] = [:]
            for key in raw.keys.sorted() {
                guard let zone = BoothZone(rawValue: key) else { continue }
                switch raw[key]! {
                case .native: map[zone] = .native
                case .object(let value):
                    map[zone] = .set(try zoneStyle(value, field + "." + key, url, undrawn: &undrawn))
                }
            }
            return .set(map)
        }
    }

    private static func zoneStyle(_ raw: RawZone, _ field: String, _ url: URL,
                                  undrawn: inout Set<String>) throws -> ZoneStyle {
        ZoneStyle(surfaces: try surfacesSet(raw.surfaces, field + ".surfaces", url),
                  controls: try controlsSet(raw.controls, field + ".controls", url, undrawn: &undrawn),
                  waveform: try waveformFamily(raw.waveform, field + ".waveform", url),
                  displays: try displayFamily(raw.displays, field + ".displays", url),
                  typography: try typographySlot(raw.typography, field + ".typography", url),
                  library: try librarySlot(raw.library, field + ".library", url))
    }

    private static func waveformStyle(_ raw: RawWaveform, _ field: String, _ url: URL) throws -> WaveformStyle {
        WaveformStyle(
            style: try choiceField(raw.style, field + ".style", WaveformStyleKind.self, url),
            mirror: try boolField(raw.mirror, field + ".mirror", url),
            colorMode: try choiceField(raw.color_mode, field + ".color_mode", WaveformColorMode.self, url),
            lineColor: try paintField(raw.line_color, field + ".line_color", url),
            lineWidth: try numberField(raw.line_width, field + ".line_width", 1...3, url),
            barWidth: try numberField(raw.bar_width, field + ".bar_width", 1...6, url),
            barGap: try numberField(raw.bar_gap, field + ".bar_gap", 0...4, url),
            background: try fillField(raw.background, field + ".background", url),
            grid: try choiceField(raw.grid, field + ".grid", WaveformGrid.self, url),
            gridColor: try paintField(raw.grid_color, field + ".grid_color", url),
            gridOpacity: try numberField(raw.grid_opacity, field + ".grid_opacity", 0...0.5, url),
            playheadStyle: try choiceField(raw.playhead_style, field + ".playhead_style", PlayheadStyle.self, url),
            playheadWidth: try numberField(raw.playhead_width, field + ".playhead_width", 1...4, url),
            playheadColor: try paintField(raw.playhead_color, field + ".playhead_color", url),
            cueColor: try paintField(raw.cue_color, field + ".cue_color", url),
            loopColor: try paintField(raw.loop_color, field + ".loop_color", url),
            playedOpacity: try numberField(raw.played_opacity, field + ".played_opacity", 0.15...1, url),
            unplayedOpacity: try numberField(raw.unplayed_opacity, field + ".unplayed_opacity", 0.15...1, url))
    }

    private static func waveformFamily(_ slot: RawSlot<RawWaveform>?, _ field: String,
                                       _ url: URL) throws -> SkinValue<WaveformFamily>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            var roles: [WaveformRole: SkinValue<WaveformStyle>] = [:]
            for key in (raw.roles ?? [:]).keys.sorted() {
                guard let role = WaveformRole(rawValue: key) else { continue }
                switch raw.roles![key]! {
                case .native: roles[role] = .native
                case .object(let style): roles[role] = .set(try waveformStyle(style, field + ".roles." + key, url))
                }
            }
            return .set(WaveformFamily(style: try waveformStyle(raw, field, url), roles: roles))
        }
    }

    private static func displayStyle(_ raw: RawDisplay, _ field: String, _ url: URL) throws -> DisplayStyle {
        DisplayStyle(
            style: try choiceField(raw.style, field + ".style", DisplayStyleKind.self, url),
            background: try fillField(raw.background, field + ".background", url),
            borderColor: try paintField(raw.border_color, field + ".border_color", url),
            padding: try numberField(raw.padding, field + ".padding", 2...12, url),
            scanlineOpacity: try numberField(raw.scanline_opacity, field + ".scanline_opacity", 0...0.15, url),
            numericColor: try paintField(raw.numeric_color, field + ".numeric_color", url),
            inactiveColor: try paintField(raw.inactive_color, field + ".inactive_color", url),
            timeEmphasis: try choiceField(raw.time_emphasis, field + ".time_emphasis", TimeEmphasis.self, url))
    }

    private static func displayFamily(_ slot: RawSlot<RawDisplay>?, _ field: String,
                                      _ url: URL) throws -> SkinValue<DisplayFamily>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            var roles: [DisplayRole: SkinValue<DisplayStyle>] = [:]
            for key in (raw.roles ?? [:]).keys.sorted() {
                guard let role = DisplayRole(rawValue: key) else { continue }
                switch raw.roles![key]! {
                case .native: roles[role] = .native
                case .object(let style): roles[role] = .set(try displayStyle(style, field + ".roles." + key, url))
                }
            }
            return .set(DisplayFamily(style: try displayStyle(raw, field, url), roles: roles))
        }
    }

    private static func typographyStyle(_ raw: RawTypography, _ field: String, _ url: URL) throws -> TypographyStyle {
        TypographyStyle(
            family: try choiceField(raw.family, field + ".family", SkinFile.FontDesign.self, url),
            numericFamily: try choiceField(raw.numeric_family, field + ".numeric_family", NumericFamily.self, url),
            titleWeight: try choiceField(raw.title_weight, field + ".title_weight", TitleWeight.self, url),
            labelWeight: try choiceField(raw.label_weight, field + ".label_weight", LabelWeight.self, url),
            numericScale: try numberField(raw.numeric_scale, field + ".numeric_scale", 0.85...1.5, url),
            labelScale: try numberField(raw.label_scale, field + ".label_scale", 0.85...1.3, url),
            tracking: try numberField(raw.tracking, field + ".tracking", -0.5...2, url))
    }

    private static func typographySlot(_ slot: RawSlot<RawTypography>?, _ field: String,
                                       _ url: URL) throws -> SkinValue<TypographyStyle>? {
        guard let slot else { return nil }
        switch slot {
        case .native: return .native
        case .object(let raw): return .set(try typographyStyle(raw, field, url))
        }
    }

    private static func libraryStyle(_ raw: RawLibrary, _ field: String, _ url: URL) throws -> LibraryStyle {
        LibraryStyle(
            rowHeight: try numberField(raw.row_height, field + ".row_height", 0.85...1.4, url),
            rowFill: try paintField(raw.row_fill, field + ".row_fill", url),
            rowAlternate: try paintField(raw.row_alternate, field + ".row_alternate", url),
            rowCorner: try numberField(raw.row_corner, field + ".row_corner", 0...10, url),
            selectionFill: try fillField(raw.selection_fill, field + ".selection_fill", url),
            selectionText: try paintField(raw.selection_text, field + ".selection_text", url),
            separator: try choiceField(raw.separator, field + ".separator", LibrarySeparator.self, url),
            separatorColor: try paintField(raw.separator_color, field + ".separator_color", url),
            headerFill: try paintField(raw.header_fill, field + ".header_fill", url),
            headerText: try paintField(raw.header_text, field + ".header_text", url),
            text: try paintField(raw.text, field + ".text", url),
            secondaryText: try paintField(raw.secondary_text, field + ".secondary_text", url))
    }

    private static func librarySlot(_ slot: RawSlot<RawLibrary>?, _ field: String,
                                    _ url: URL) throws -> SkinValue<LibraryStyle>? {
        guard let slot else { return nil }
        switch slot {
        case .native: return .native
        case .object(let raw): return .set(try libraryStyle(raw, field, url))
        }
    }

    private static func surface(_ raw: RawSurfaceStyle, _ field: String, _ url: URL) throws -> SurfaceStyle {
        SurfaceStyle(
            fill: try fillField(raw.fill, field + ".fill", url),
            corner: try numberField(raw.corner, field + ".corner", 0...28, url),
            shape: try choiceField(raw.shape, field + ".shape", SurfaceShape.self, url),
            chamfer: try numberField(raw.chamfer, field + ".chamfer", 0...12, url),
            borderWidth: try numberField(raw.border_width, field + ".border_width", 0...3, url),
            borderColor: try paintField(raw.border_color, field + ".border_color", url),
            innerBorderWidth: try numberField(raw.inner_border_width, field + ".inner_border_width", 0...2, url),
            innerBorderColor: try paintField(raw.inner_border_color, field + ".inner_border_color", url),
            relief: try numberField(raw.relief, field + ".relief", 0...1, url),
            shadow: try choiceField(raw.shadow, field + ".shadow", SurfaceShadow.self, url),
            texture: try choiceField(raw.texture, field + ".texture", SurfaceTexture.self, url),
            textureOpacity: try numberField(raw.texture_opacity, field + ".texture_opacity", 0...0.25, url),
            textureScale: try numberField(raw.texture_scale, field + ".texture_scale", 0.5...3, url),
            textureColor: try paintField(raw.texture_color, field + ".texture_color", url),
            textureAngle: try numberField(raw.texture_angle, field + ".texture_angle", 0...359, url))
    }

    /// One family object: only the fields of that family are read, and each is checked against the
    /// range of that family. `controls.knob.ticks` and `controls.fader.ticks` are not the same field.
    private static func control(_ raw: RawControlStyle, _ field: String, _ family: ControlFamily,
                                _ url: URL, undrawn: inout Set<String>) throws -> ControlStyle {
        var style = ControlStyle()
        switch family {
        case .button:
            style.style = try choiceField(raw.style, field + ".style", ButtonStyle.self, url)
            style.shape = try choiceField(raw.shape, field + ".shape", ButtonShape.self, url)
            style.chamfer = try numberField(raw.chamfer, field + ".chamfer", 0...12, url)
            style.corner = try numberField(raw.corner, field + ".corner", 0...16, url)
            style.borderWidth = try numberField(raw.border_width, field + ".border_width", 0...3, url)
            style.indicator = try choiceField(raw.indicator, field + ".indicator", ButtonIndicator.self, url)
            style.indicatorColor = try paintField(raw.indicator_color, field + ".indicator_color", url)
            style.iconScale = try numberField(raw.icon_scale, field + ".icon_scale", 0.85...1.25, url)
            style.states = try statesField(raw.states, field + ".states", url, undrawn: &undrawn)
        case .knob:
            style.knobStyle = try choiceField(raw.style, field + ".style", KnobStyle.self, url)
            style.ticks = try numberField(raw.ticks, field + ".ticks", 0...24, url)
            style.tickLength = try numberField(raw.tick_length, field + ".tick_length", 1...6, url)
            style.tickColor = try paintField(raw.tick_color, field + ".tick_color", url)
            style.knobIndicator = try choiceField(raw.indicator, field + ".indicator", KnobIndicator.self, url)
            style.markColor = try paintField(raw.mark_color, field + ".mark_color", url)
            style.markWidth = try numberField(raw.mark_width, field + ".mark_width", 1...4, url)
            style.bodyFill = try fillField(raw.body_fill, field + ".body_fill", url)
            style.trackColor = try paintField(raw.track_color, field + ".track_color", url)
            style.valueColor = try paintField(raw.value_color, field + ".value_color", url)
            style.arcWidth = try numberField(raw.arc_width, field + ".arc_width", 1...6, url)
            style.centerMark = try boolField(raw.center_mark, field + ".center_mark", url)
            if raw.states != nil, !isNative(raw.states) { undrawn.insert("states") }
        case .fader:
            style.faderStyle = try choiceField(raw.style, field + ".style", FaderStyle.self, url)
            style.capShape = try choiceField(raw.cap_shape, field + ".cap_shape", FaderCapShape.self, url)
            style.capFill = try fillField(raw.cap_fill, field + ".cap_fill", url)
            style.capMark = try choiceField(raw.cap_mark, field + ".cap_mark", FaderCapMark.self, url)
            style.trackWidth = try numberField(raw.track_width, field + ".track_width", 2...12, url)
            style.trackColor = try paintField(raw.track_color, field + ".track_color", url)
            style.valueColor = try paintField(raw.value_color, field + ".value_color", url)
            style.faderSegments = try numberField(raw.segments, field + ".segments", 4...40, url)
            style.segmentGap = try numberField(raw.segment_gap, field + ".segment_gap", 0...3, url)
            style.centerMark = try boolField(raw.center_mark, field + ".center_mark", url)
            if raw.states != nil, !isNative(raw.states) { undrawn.insert("states") }
        case .platter:
            style.platterStyle = try choiceField(raw.style, field + ".style", PlatterStyle.self, url)
            style.rimWidth = try numberField(raw.rim_width, field + ".rim_width", 2...18, url)
            style.rimFill = try fillField(raw.rim_fill, field + ".rim_fill", url)
            style.rimTicks = try numberField(raw.rim_ticks, field + ".rim_ticks", 0...72, url)
            style.discFill = try fillField(raw.disc_fill, field + ".disc_fill", url)
            style.grooveColor = try paintField(raw.groove_color, field + ".groove_color", url)
            style.grooveCount = try numberField(raw.groove_count, field + ".groove_count", 0...32, url)
            style.marker = try choiceField(raw.marker, field + ".marker", PlatterMarker.self, url)
            style.markerColor = try paintField(raw.marker_color, field + ".marker_color", url)
            style.markerSize = try numberField(raw.marker_size, field + ".marker_size", 2...10, url)
            style.center = try choiceField(raw.center, field + ".center", PlatterCenter.self, url)
            style.centerFraction = try numberField(raw.center_fraction, field + ".center_fraction", 0.20...0.65, url)
            if raw.states != nil, !isNative(raw.states) { undrawn.insert("states") }
        case .meter:
            style.meterStyle = try choiceField(raw.style, field + ".style", MeterStyle.self, url)
            style.meterSegments = try numberField(raw.segments, field + ".segments", 8...48, url)
            style.segmentGap = try numberField(raw.segment_gap, field + ".segment_gap", 0...3, url)
            style.lowColor = try paintField(raw.low_color, field + ".low_color", url)
            style.midColor = try paintField(raw.mid_color, field + ".mid_color", url)
            style.highColor = try paintField(raw.high_color, field + ".high_color", url)
            style.offColor = try paintField(raw.off_color, field + ".off_color", url)
            style.peakHold = try boolField(raw.peak_hold, field + ".peak_hold", url)
            style.peakColor = try paintField(raw.peak_color, field + ".peak_color", url)
            style.needleColor = try paintField(raw.needle_color, field + ".needle_color", url)
            style.needleWidth = try numberField(raw.needle_width, field + ".needle_width", 1...3, url)
            if raw.states != nil, !isNative(raw.states) { undrawn.insert("states") }
        }
        return style
    }

    /// A role object: every family's fields are accepted, each value is checked, and each family
    /// reads only what it knows. A field valid in no family names its path.
    private static func roleControl(_ raw: RawControlStyle, _ field: String, buttonRole: Bool,
                                    _ url: URL, undrawn: inout Set<String>) throws -> ControlStyle {
        var style = ControlStyle()
        if let rawStyle = raw.style {
            switch rawStyle {
            case .native:
                style.style = .native; style.knobStyle = .native; style.faderStyle = .native
                style.platterStyle = .native; style.meterStyle = .native
            case .set(let text):
                var matched = false
                if let value = ButtonStyle(rawValue: text) { style.style = .set(value); matched = true }
                if let value = KnobStyle(rawValue: text) { style.knobStyle = .set(value); matched = true }
                if let value = FaderStyle(rawValue: text) { style.faderStyle = .set(value); matched = true }
                if let value = PlatterStyle(rawValue: text) { style.platterStyle = .set(value); matched = true }
                if let value = MeterStyle(rawValue: text) { style.meterStyle = .set(value); matched = true }
                guard matched else {
                    throw Failure(url: url, message: L("Unknown value “%@” in %@.", text, field + ".style"))
                }
            }
        }
        if let rawIndicator = raw.indicator {
            switch rawIndicator {
            case .native:
                style.indicator = .native; style.knobIndicator = .native
            case .set(let text):
                var matched = false
                if let value = ButtonIndicator(rawValue: text) { style.indicator = .set(value); matched = true }
                if let value = KnobIndicator(rawValue: text) { style.knobIndicator = .set(value); matched = true }
                guard matched else {
                    throw Failure(url: url, message: L("Unknown value “%@” in %@.", text, field + ".indicator"))
                }
            }
        }
        style.shape = try choiceField(raw.shape, field + ".shape", ButtonShape.self, url)
        style.chamfer = try numberField(raw.chamfer, field + ".chamfer", 0...12, url)
        style.corner = try numberField(raw.corner, field + ".corner", 0...16, url)
        style.borderWidth = try numberField(raw.border_width, field + ".border_width", 0...3, url)
        style.indicatorColor = try paintField(raw.indicator_color, field + ".indicator_color", url)
        style.iconScale = try numberField(raw.icon_scale, field + ".icon_scale", 0.85...1.25, url)
        style.states = try statesField(raw.states, field + ".states", url, undrawn: &undrawn)
        if !buttonRole, raw.states != nil, !isNative(raw.states) { undrawn.insert("states") }
        style.ticks = try numberField(raw.ticks, field + ".ticks", 0...24, url)
        style.tickLength = try numberField(raw.tick_length, field + ".tick_length", 1...6, url)
        style.tickColor = try paintField(raw.tick_color, field + ".tick_color", url)
        style.markColor = try paintField(raw.mark_color, field + ".mark_color", url)
        style.markWidth = try numberField(raw.mark_width, field + ".mark_width", 1...4, url)
        style.bodyFill = try fillField(raw.body_fill, field + ".body_fill", url)
        style.trackColor = try paintField(raw.track_color, field + ".track_color", url)
        style.valueColor = try paintField(raw.value_color, field + ".value_color", url)
        style.arcWidth = try numberField(raw.arc_width, field + ".arc_width", 1...6, url)
        style.centerMark = try boolField(raw.center_mark, field + ".center_mark", url)
        style.capShape = try choiceField(raw.cap_shape, field + ".cap_shape", FaderCapShape.self, url)
        style.capFill = try fillField(raw.cap_fill, field + ".cap_fill", url)
        style.capMark = try choiceField(raw.cap_mark, field + ".cap_mark", FaderCapMark.self, url)
        style.trackWidth = try numberField(raw.track_width, field + ".track_width", 2...12, url)
        style.segmentGap = try numberField(raw.segment_gap, field + ".segment_gap", 0...3, url)
        if let rawSegments = raw.segments {
            switch rawSegments {
            case .native:
                style.faderSegments = .native; style.meterSegments = .native
            case .set(let value):
                guard value.isFinite, (4...48).contains(value) else {
                    throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                                       shown(value), field + ".segments", "4", "48"))
                }
                if (4...40).contains(value) { style.faderSegments = .set(value) }
                if (8...48).contains(value) { style.meterSegments = .set(value) }
            }
        }
        style.rimWidth = try numberField(raw.rim_width, field + ".rim_width", 2...18, url)
        style.rimFill = try fillField(raw.rim_fill, field + ".rim_fill", url)
        style.rimTicks = try numberField(raw.rim_ticks, field + ".rim_ticks", 0...72, url)
        style.discFill = try fillField(raw.disc_fill, field + ".disc_fill", url)
        style.grooveColor = try paintField(raw.groove_color, field + ".groove_color", url)
        style.grooveCount = try numberField(raw.groove_count, field + ".groove_count", 0...32, url)
        style.marker = try choiceField(raw.marker, field + ".marker", PlatterMarker.self, url)
        style.markerColor = try paintField(raw.marker_color, field + ".marker_color", url)
        style.markerSize = try numberField(raw.marker_size, field + ".marker_size", 2...10, url)
        style.center = try choiceField(raw.center, field + ".center", PlatterCenter.self, url)
        style.centerFraction = try numberField(raw.center_fraction, field + ".center_fraction", 0.20...0.65, url)
        style.lowColor = try paintField(raw.low_color, field + ".low_color", url)
        style.midColor = try paintField(raw.mid_color, field + ".mid_color", url)
        style.highColor = try paintField(raw.high_color, field + ".high_color", url)
        style.offColor = try paintField(raw.off_color, field + ".off_color", url)
        style.peakHold = try boolField(raw.peak_hold, field + ".peak_hold", url)
        style.peakColor = try paintField(raw.peak_color, field + ".peak_color", url)
        style.needleColor = try paintField(raw.needle_color, field + ".needle_color", url)
        style.needleWidth = try numberField(raw.needle_width, field + ".needle_width", 1...3, url)
        return style
    }

    private static func isNative<T: Codable>(_ slot: RawSlot<T>?) -> Bool {
        guard let slot else { return false }
        if case .native = slot { return true }
        return false
    }

    private static func statesField(_ slot: RawSlot<RawStates>?, _ field: String, _ url: URL,
                                    undrawn: inout Set<String>) throws -> SkinValue<ControlStates>? {
        guard let slot else { return nil }
        switch slot {
        case .native:
            return .native
        case .object(let raw):
            func state(_ slot: RawSlot<RawStateStyle>?, _ name: String) throws -> StateStyle? {
                guard let slot else { return nil }
                switch slot {
                case .native: return StateStyle(isReset: true)
                case .object(let value): return try stateStyle(value, "\(field).\(name)", url)
                }
            }
            let states = ControlStates(normal: try state(raw.normal, "normal"),
                                       active: try state(raw.active, "active"),
                                       assigned: try state(raw.assigned, "assigned"),
                                       pressed: try state(raw.pressed, "pressed"),
                                       hover: try state(raw.hover, "hover"),
                                       disabled: try state(raw.disabled, "disabled"),
                                       focused: try state(raw.focused, "focused"))
            for name in states.undrawnKeys { undrawn.insert(name) }
            return .set(states)
        }
    }

    private static func stateStyle(_ raw: RawStateStyle, _ field: String, _ url: URL) throws -> StateStyle {
        StateStyle(fill: try fillField(raw.fill, field + ".fill", url),
                   text: try paintField(raw.text, field + ".text", url),
                   border: try paintField(raw.border, field + ".border", url),
                   glow: try numberField(raw.glow, field + ".glow", 0...1, url),
                   opacity: try numberField(raw.opacity, field + ".opacity", 0...1, url))
    }

    private static func paintField(_ raw: RawField<String>?, _ field: String, _ url: URL)
        throws -> SkinValue<SkinPaint>? {
        guard let raw else { return nil }
        switch raw {
        case .native: return .native
        case .set(let text): return .set(try paint(text, field, url))
        }
    }

    private static func fillField(_ raw: RawField<RawFill>?, _ field: String, _ url: URL)
        throws -> SkinValue<SkinFill>? {
        guard let raw else { return nil }
        switch raw {
        case .native:
            return .native
        case .set(let fill):
            switch fill {
            case .paint(let text):
                return .set(.paint(try paint(text, field, url)))
            case .gradient(let texts):
                guard texts.count == 2 else {
                    throw Failure(url: url, message: L("A gradient needs two colours in %@.", field))
                }
                return .set(.gradient(try paint(texts[0], field, url), try paint(texts[1], field, url)))
            case .stops(let rawStops, let rawAngle):
                guard (2...6).contains(rawStops.count) else {
                    throw Failure(url: url, message: L("A gradient needs two to six stops in %@.", field + ".stops"))
                }
                var stops: [SkinGradientStop] = []
                var previous = -Double.infinity
                for (index, stop) in rawStops.enumerated() {
                    let path = field + ".stops[\(index)].position"
                    guard stop.position.isFinite, (0...1).contains(stop.position) else {
                        throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                                           shown(stop.position), path, "0", "1"))
                    }
                    guard stop.position >= previous else {
                        throw Failure(url: url, message: L("The stops of %@ must not go backwards (%@ after %@).",
                                                           field, shown(stop.position), shown(previous)))
                    }
                    previous = stop.position
                    let paint = try paint(stop.paint, field + ".stops[\(index)]", url)
                    stops.append(SkinGradientStop(paint, at: stop.position))
                }
                var angle = 90.0
                if let rawAngle {
                    guard rawAngle.isFinite, (0...360).contains(rawAngle) else {
                        throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                                           shown(rawAngle), field + ".angle", "0", "360"))
                    }
                    angle = rawAngle
                }
                return .set(.stops(stops, angle: angle))
            }
        }
    }

    private static func numberField(_ raw: RawField<Double>?, _ field: String,
                                    _ range: ClosedRange<Double>, _ url: URL) throws -> SkinValue<Double>? {
        guard let raw else { return nil }
        switch raw {
        case .native:
            return .native
        case .set(let value):
            guard value.isFinite, range.contains(value) else {
                throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                                   shown(value), field, shown(range.lowerBound), shown(range.upperBound)))
            }
            return .set(value)
        }
    }

    private static func boolField(_ raw: RawField<Bool>?, _ field: String, _ url: URL)
        throws -> SkinValue<Bool>? {
        guard let raw else { return nil }
        switch raw {
        case .native: return .native
        case .set(let value): return .set(value)
        }
    }

    private static func choiceField<T: RawRepresentable & Equatable & Sendable>(
        _ raw: RawField<String>?, _ field: String, _ type: T.Type, _ url: URL)
        throws -> SkinValue<T>? where T.RawValue == String {
        guard let raw else { return nil }
        switch raw {
        case .native: return .native
        case .set(let text):
            guard let value = T(rawValue: text) else {
                throw Failure(url: url, message: L("Unknown value “%@” in %@.", text, field))
            }
            return .set(value)
        }
    }

    // MARK: Metadata

    private static func readMetadata(_ raw: RawMetadata?, _ url: URL) throws -> Metadata? {
        guard let raw else { return nil }
        var metadata = Metadata()
        metadata.author = try limitedText(raw.author, "metadata.author", 128, url)
        metadata.description = try limitedText(raw.description, "metadata.description", 512, url)
        metadata.version = try limitedText(raw.version, "metadata.version", 32, url)
        metadata.license = try limitedText(raw.license, "metadata.license", 64, url)
        if let tags = raw.tags {
            guard tags.count <= 12 else {
                throw Failure(url: url, message: L("Out of range: %@ tags in metadata.tags (at most 12).", "\(tags.count)"))
            }
            for (index, tag) in tags.enumerated() {
                guard tag.count <= 32 else {
                    throw Failure(url: url, message: L("Too long: %@ in metadata.tags[%@] (at most 32 characters).", "\(tag.count)", "\(index)"))
                }
            }
            metadata.tags = tags
        }
        return metadata.isEmpty ? nil : metadata
    }

    private static func limitedText(_ value: String?, _ field: String, _ limit: Int, _ url: URL) throws -> String? {
        guard let value else { return nil }
        guard value.count <= limit else {
            throw Failure(url: url, message: L("Too long: %@ in %@ (at most %@ characters).", "\(value.count)", field, "\(limit)"))
        }
        return value
    }

    // MARK: Checking

    private static func failure(_ error: Error, url: URL) -> Failure {
        guard let error = error as? DecodingError else {
            return Failure(url: url, message: L("The file is not JSON that can be read: %@", error.localizedDescription))
        }
        switch error {
        case .dataCorrupted(let context):
            let field = name(of: context.codingPath)
            guard !field.isEmpty else { return Failure(url: url, message: L("The file is not valid JSON: %@", context.debugDescription)) }
            return Failure(url: url, message: L("The file is not valid JSON at %@: %@", field, context.debugDescription))
        case .typeMismatch(_, let context):
            return Failure(url: url, message: L("Cannot read %@: the value is not of the expected kind.", name(of: context.codingPath)))
        case .valueNotFound(_, let context):
            return Failure(url: url, message: L("Cannot read %@: no value.", name(of: context.codingPath)))
        case .keyNotFound(let key, let context):
            let field = name(of: context.codingPath)
            return Failure(url: url, message: L("Cannot read %@: “%@” is missing.", field.isEmpty ? key.stringValue : field, key.stringValue))
        @unknown default:
            return Failure(url: url, message: L("The file cannot be read."))
        }
    }

    private static func name(of path: [CodingKey]) -> String {
        path.map { key in key.intValue.map { "[\($0)]" } ?? key.stringValue }.joined(separator: ".")
    }

    private static func colour(_ text: String?, _ field: String, _ url: URL) throws -> SkinColor? {
        guard let text else { return nil }
        if text == "@native" {
            throw Failure(url: url, message: L("“@native” cannot be used in %@: it resets a V2 field or object.", field))
        }
        guard !text.hasPrefix("@") else {
            throw Failure(url: url, message: L("The colour token “%@” cannot be used in %@.", text, field))
        }
        guard let colour = SkinColor(hex: text) else {
            throw Failure(url: url, message: L("Unreadable colour “%@” in %@.", text, field))
        }
        return colour
    }

    private static func paint(_ text: String, _ field: String, _ url: URL) throws -> SkinPaint {
        if text.hasPrefix("@") {
            guard SkinToken(rawValue: text) != nil else {
                throw Failure(url: url, message: L("Unknown colour token “%@” in %@.", text, field))
            }
            return .token(text)
        }
        guard let colour = SkinColor(hex: text) else {
            throw Failure(url: url, message: L("Unreadable colour “%@” in %@.", text, field))
        }
        return .colour(colour)
    }

    private static func gradient(_ texts: [String]?, _ field: String, _ url: URL) throws -> [SkinColor]? {
        guard let texts else { return nil }
        guard texts.count == 2 else {
            throw Failure(url: url, message: L("A gradient needs two colours in %@.", field))
        }
        return try texts.map { text in
            if text == "@native" {
                throw Failure(url: url, message: L("“@native” cannot be used in %@: it resets a V2 field or object.", field))
            }
            guard !text.hasPrefix("@") else {
                throw Failure(url: url, message: L("The colour token “%@” cannot be used in %@.", text, field))
            }
            guard let colour = SkinColor(hex: text) else {
                throw Failure(url: url, message: L("Unreadable colour “%@” in %@.", text, field))
            }
            return colour
        }
    }

    private static func number(_ value: Double?, _ field: String, _ range: ClosedRange<Double>, _ url: URL) throws -> Double? {
        guard let value else { return nil }
        guard value.isFinite, range.contains(value) else {
            throw Failure(url: url, message: L("Out of range: %@ in %@ (%@ to %@).",
                                               shown(value), field, shown(range.lowerBound), shown(range.upperBound)))
        }
        return value
    }

    private static func shown(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private static func choice<T: RawRepresentable>(_ raw: String?, _ field: String, _ type: T.Type, _ url: URL) throws -> T?
    where T.RawValue == String {
        guard let raw else { return nil }
        if raw == "@native" {
            throw Failure(url: url, message: L("“@native” cannot be used in %@: it resets a V2 field or object.", field))
        }
        guard let value = T(rawValue: raw) else {
            throw Failure(url: url, message: L("Unknown value “%@” in %@.", raw, field))
        }
        return value
    }

    // MARK: Unknown fields and nulls

    private struct Inspection {
        var unknown: [String] = []
        var nulls: [String] = []
    }

    private enum Node {
        case scalar
        case object([String: Node])
        case array
        case zones
        case roles
    }

    private static let surfaceNode = Node.object([
        "fill": .scalar, "corner": .scalar, "shape": .scalar, "chamfer": .scalar,
        "border_width": .scalar, "border_color": .scalar,
        "inner_border_width": .scalar, "inner_border_color": .scalar, "relief": .scalar,
        "shadow": .scalar, "texture": .scalar, "texture_opacity": .scalar, "texture_scale": .scalar,
        "texture_color": .scalar, "texture_angle": .scalar,
    ])

    private static let stateNode = Node.object([
        "fill": .scalar, "text": .scalar, "border": .scalar, "glow": .scalar, "opacity": .scalar,
    ])

    private static let statesNode = Node.object([
        "normal": stateNode, "active": stateNode, "assigned": stateNode, "pressed": stateNode,
        "hover": stateNode, "disabled": stateNode, "focused": stateNode,
    ])

    private static let buttonControlNode = Node.object([
        "style": .scalar, "shape": .scalar, "chamfer": .scalar, "corner": .scalar,
        "border_width": .scalar, "indicator": .scalar, "indicator_color": .scalar,
        "icon_scale": .scalar, "states": statesNode,
    ])

    private static let knobControlNode = Node.object([
        "style": .scalar, "ticks": .scalar, "tick_length": .scalar, "tick_color": .scalar,
        "indicator": .scalar, "mark_color": .scalar, "mark_width": .scalar, "body_fill": .scalar,
        "track_color": .scalar, "value_color": .scalar, "arc_width": .scalar,
        "center_mark": .scalar, "states": statesNode,
    ])

    private static let faderControlNode = Node.object([
        "style": .scalar, "cap_shape": .scalar, "cap_fill": .scalar, "cap_mark": .scalar,
        "track_width": .scalar, "track_color": .scalar, "value_color": .scalar,
        "segments": .scalar, "segment_gap": .scalar, "center_mark": .scalar, "states": statesNode,
    ])

    private static let platterControlNode = Node.object([
        "style": .scalar, "rim_width": .scalar, "rim_fill": .scalar, "rim_ticks": .scalar,
        "disc_fill": .scalar, "groove_color": .scalar, "groove_count": .scalar,
        "marker": .scalar, "marker_color": .scalar, "marker_size": .scalar,
        "center": .scalar, "center_fraction": .scalar, "states": statesNode,
    ])

    private static let meterControlNode = Node.object([
        "style": .scalar, "segments": .scalar, "segment_gap": .scalar,
        "low_color": .scalar, "mid_color": .scalar, "high_color": .scalar,
        "off_color": .scalar, "peak_hold": .scalar, "peak_color": .scalar,
        "needle_color": .scalar, "needle_width": .scalar, "states": statesNode,
    ])

    /// A role object may hold the fields of any family; each family reads only the ones it knows.
    private static let roleControlNode = Node.object([
        "style": .scalar, "shape": .scalar, "chamfer": .scalar, "corner": .scalar,
        "border_width": .scalar, "indicator": .scalar, "indicator_color": .scalar,
        "icon_scale": .scalar, "states": statesNode,
        "ticks": .scalar, "tick_length": .scalar, "tick_color": .scalar, "mark_color": .scalar,
        "mark_width": .scalar, "body_fill": .scalar, "track_color": .scalar,
        "value_color": .scalar, "arc_width": .scalar, "center_mark": .scalar,
        "cap_shape": .scalar, "cap_fill": .scalar, "cap_mark": .scalar, "track_width": .scalar,
        "segments": .scalar, "segment_gap": .scalar,
        "rim_width": .scalar, "rim_fill": .scalar, "rim_ticks": .scalar, "disc_fill": .scalar,
        "groove_color": .scalar, "groove_count": .scalar, "marker": .scalar,
        "marker_color": .scalar, "marker_size": .scalar, "center": .scalar,
        "center_fraction": .scalar,
        "low_color": .scalar, "mid_color": .scalar, "high_color": .scalar, "off_color": .scalar,
        "peak_hold": .scalar, "peak_color": .scalar, "needle_color": .scalar, "needle_width": .scalar,
    ])

    private static let waveformRoleNode = Node.object([
        "style": .scalar, "mirror": .scalar, "color_mode": .scalar, "line_color": .scalar,
        "line_width": .scalar, "bar_width": .scalar, "bar_gap": .scalar, "background": .scalar,
        "grid": .scalar, "grid_color": .scalar, "grid_opacity": .scalar,
        "playhead_style": .scalar, "playhead_width": .scalar, "playhead_color": .scalar,
        "cue_color": .scalar, "loop_color": .scalar, "played_opacity": .scalar,
        "unplayed_opacity": .scalar,
    ])

    private static let waveformNode = Node.object([
        "style": .scalar, "mirror": .scalar, "color_mode": .scalar, "line_color": .scalar,
        "line_width": .scalar, "bar_width": .scalar, "bar_gap": .scalar, "background": .scalar,
        "grid": .scalar, "grid_color": .scalar, "grid_opacity": .scalar,
        "playhead_style": .scalar, "playhead_width": .scalar, "playhead_color": .scalar,
        "cue_color": .scalar, "loop_color": .scalar, "played_opacity": .scalar,
        "unplayed_opacity": .scalar,
        "roles": .object(["scrolling": waveformRoleNode, "overview": waveformRoleNode]),
    ])

    private static let displayRoleNode = Node.object([
        "style": .scalar, "background": .scalar, "border_color": .scalar, "padding": .scalar,
        "scanline_opacity": .scalar, "numeric_color": .scalar, "inactive_color": .scalar,
        "time_emphasis": .scalar,
    ])

    private static let displayNode = Node.object([
        "style": .scalar, "background": .scalar, "border_color": .scalar, "padding": .scalar,
        "scanline_opacity": .scalar, "numeric_color": .scalar, "inactive_color": .scalar,
        "time_emphasis": .scalar,
        "roles": .object(["time": displayRoleNode, "bpm": displayRoleNode,
                          "key": displayRoleNode, "title": displayRoleNode]),
    ])

    private static let typographyNode = Node.object([
        "family": .scalar, "numeric_family": .scalar, "title_weight": .scalar,
        "label_weight": .scalar, "numeric_scale": .scalar, "label_scale": .scalar,
        "tracking": .scalar,
    ])

    private static let libraryNode = Node.object([
        "row_height": .scalar, "row_fill": .scalar, "row_alternate": .scalar,
        "row_corner": .scalar, "selection_fill": .scalar, "selection_text": .scalar,
        "separator": .scalar, "separator_color": .scalar, "header_fill": .scalar,
        "header_text": .scalar, "text": .scalar, "secondary_text": .scalar,
    ])

    private static let surfacesNode = Node.object(["panel": surfaceNode, "screen": surfaceNode])
    private static let controlsNode = Node.object([
        "button": buttonControlNode, "knob": knobControlNode, "fader": faderControlNode,
        "platter": platterControlNode, "meter": meterControlNode, "roles": .roles,
    ])

    private static let schema: [String: Node] = [
        "$schema": .scalar,
        "name": .scalar, "based_on": .scalar, "schema_version": .scalar,
        "metadata": .object(["author": .scalar, "description": .scalar, "version": .scalar,
                             "license": .scalar, "tags": .array]),
        "backdrop": .array, "plate": .array, "edge": .scalar, "corner": .scalar, "text": .scalar,
        "dim": .scalar, "deck_a": .scalar, "deck_b": .scalar, "accent": .scalar, "knob": .array,
        "knob_mark": .scalar, "cap": .array, "slot": .scalar, "button_face": .scalar,
        "screen": .scalar, "screen_text": .scalar, "disc": .array, "groove": .scalar,
        "metal": .array, "wave_low": .scalar, "wave_mid": .scalar, "wave_high": .scalar,
        "font": .scalar, "glow": .scalar, "screws": .scalar, "scheme": .scalar,
        "button_style": .scalar, "button_corner": .scalar, "knob_style": .scalar,
        "fader_style": .scalar, "platter_style": .scalar, "control_scale": .scalar,
        "label_size": .scalar,
        "layout": .object(["mixer": .scalar, "waves": .scalar, "platter": .scalar,
                           "deck_order": .array, "lower": .scalar, "gap": .scalar,
                           "wave_height": .scalar, "platter_scale": .scalar,
                           "library_fraction": .scalar]),
        "surfaces": surfacesNode,
        "controls": controlsNode,
        "zones": .zones,
        "waveform": waveformNode,
        "displays": displayNode,
        "typography": typographyNode,
        "library": libraryNode,
    ]

    /// The top-level keys this parser understands, in sorted order. Built from the same table the
    /// "Not understood, ignored" warning is built from, so that a JSON Schema can be checked against it.
    public static var knownTopLevelKeys: [String] { schema.keys.sorted() }

    /// The names of the button states this parser reads, in sorted order. Built from the same node
    /// table the parser walks, `focused` included since it is read and kept.
    public static var knownStateNames: [String] {
        guard case .object(let states) = statesNode else { return [] }
        return states.keys.sorted()
    }

    private static func inspect(_ data: Data) -> Inspection {
        var inspection = Inspection()
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let object = root as? [String: Any] else { return inspection }
        for key in object.keys.sorted() {
            guard let node = schema[key] else {
                inspection.unknown.append(key)
                continue
            }
            walk(object[key]!, path: key, node: node, into: &inspection)
        }
        return inspection
    }

    private static func walk(_ value: Any, path: String, node: Node, into inspection: inout Inspection) {
        if value is NSNull {
            inspection.nulls.append(path)
            return
        }
        switch node {
        case .scalar:
            return
        case .array:
            if let items = value as? [Any] {
                for (index, item) in items.enumerated() where item is NSNull {
                    inspection.nulls.append("\(path)[\(index)]")
                }
            }
        case .object(let children):
            guard let object = value as? [String: Any] else { return }
            for key in object.keys.sorted() {
                let field = path + "." + key
                guard let child = children[key] else {
                    inspection.unknown.append(field)
                    continue
                }
                walk(object[key]!, path: field, node: child, into: &inspection)
            }
        case .zones:
            guard let object = value as? [String: Any] else { return }
            for key in object.keys.sorted() {
                let field = path + "." + key
                let item = object[key]!
                if item is NSNull { inspection.nulls.append(field); continue }
                guard BoothZone(rawValue: key) != nil else {
                    inspection.unknown.append(field)
                    continue
                }
                walk(item, path: field, node: .object([
                    "surfaces": surfacesNode, "controls": controlsNode,
                    "waveform": waveformNode, "displays": displayNode,
                    "typography": typographyNode, "library": libraryNode,
                ]), into: &inspection)
            }
        case .roles:
            guard let object = value as? [String: Any] else { return }
            for key in object.keys.sorted() {
                let field = path + "." + key
                let item = object[key]!
                if item is NSNull { inspection.nulls.append(field); continue }
                guard ControlRoleNames.isKnown(key) else {
                    inspection.unknown.append(field)
                    continue
                }
                walk(item, path: field, node: roleControlNode, into: &inspection)
            }
        }
    }

    // MARK: The three skins drawn in code

    public static let builtIns: [SkinFile] = [night, steel, studio]

    public static func builtIn(_ id: String) -> SkinFile? { builtIns.first { $0.id == id } }

    private static let night: SkinFile = {
        var skin = SkinFile(id: "night", name: "Night club")
        skin.backdrop = [SkinColor.rgb(0.05, 0.06, 0.09), SkinColor.rgb(0.02, 0.02, 0.04)]
        skin.plate = [SkinColor.rgb(0.13, 0.14, 0.18), SkinColor.rgb(0.08, 0.09, 0.12)]
        skin.edge = SkinColor.grey(1, 0.09)
        skin.corner = 14
        skin.text = SkinColor.grey(0.94)
        skin.dim = SkinColor.grey(0.55)
        skin.deckA = SkinColor.rgb(0.16, 0.78, 0.95)
        skin.deckB = SkinColor.rgb(0.98, 0.36, 0.62)
        skin.accent = SkinColor.rgb(0.99, 0.76, 0.22)
        skin.knob = [SkinColor.grey(0.30), SkinColor.grey(0.10)]
        skin.knobMark = SkinColor.grey(1)
        skin.cap = [SkinColor.grey(0.85), SkinColor.grey(0.45)]
        skin.slot = SkinColor.grey(0, 0.6)
        skin.buttonFace = SkinColor.grey(0.17)
        skin.screen = SkinColor.rgb(0.03, 0.04, 0.06)
        skin.screenText = SkinColor.grey(0.95)
        skin.disc = [SkinColor.grey(0.09), SkinColor.grey(0.02)]
        skin.groove = SkinColor.grey(1, 0.07)
        skin.metal = [SkinColor.grey(0.55), SkinColor.grey(0.20)]
        skin.waveLow = SkinColor.rgb(0.20, 0.45, 1.0)
        skin.waveMid = SkinColor.rgb(1.0, 0.62, 0.20)
        skin.waveHigh = SkinColor.grey(0.96)
        skin.font = .standard
        skin.glow = 0.7
        skin.screws = false
        skin.scheme = .dark
        skin.withTodayStyles()
        return skin
    }()

    private static let steel: SkinFile = {
        var skin = SkinFile(id: "steel", name: "Brushed steel")
        skin.backdrop = [SkinColor.grey(0.78), SkinColor.grey(0.62)]
        skin.plate = [SkinColor.grey(0.90), SkinColor.grey(0.78)]
        skin.edge = SkinColor.grey(0, 0.18)
        skin.corner = 8
        skin.text = SkinColor.grey(0.12)
        skin.dim = SkinColor.grey(0.40)
        skin.deckA = SkinColor.rgb(0.95, 0.45, 0.10)
        skin.deckB = SkinColor.rgb(0.10, 0.45, 0.85)
        skin.accent = SkinColor.rgb(0.05, 0.50, 0.46)
        skin.knob = [SkinColor.grey(0.22), SkinColor.grey(0.05)]
        skin.knobMark = SkinColor.grey(0.95)
        skin.cap = [SkinColor.grey(0.18), SkinColor.grey(0.02)]
        skin.slot = SkinColor.grey(0, 0.55)
        skin.buttonFace = SkinColor.grey(0.84)
        skin.screen = SkinColor.rgb(0.10, 0.11, 0.10)
        skin.screenText = SkinColor.rgb(1.0, 0.70, 0.25)
        skin.disc = [SkinColor.grey(0.10), SkinColor.grey(0.03)]
        skin.groove = SkinColor.grey(1, 0.08)
        skin.metal = [SkinColor.grey(0.96), SkinColor.grey(0.55)]
        skin.waveLow = SkinColor.rgb(0.85, 0.30, 0.05)
        skin.waveMid = SkinColor.rgb(0.98, 0.60, 0.15)
        skin.waveHigh = SkinColor.rgb(1.0, 0.90, 0.70)
        skin.font = .standard
        skin.glow = 0.25
        skin.screws = true
        skin.scheme = .light
        skin.withTodayStyles()
        return skin
    }()

    private static let studio: SkinFile = {
        var skin = SkinFile(id: "studio", name: "Walnut & brass")
        skin.backdrop = [SkinColor.rgb(0.20, 0.11, 0.06), SkinColor.rgb(0.10, 0.05, 0.03)]
        skin.plate = [SkinColor.rgb(0.36, 0.21, 0.11), SkinColor.rgb(0.24, 0.13, 0.07)]
        skin.edge = SkinColor.rgb(0.80, 0.62, 0.30, 0.45)
        skin.corner = 10
        skin.text = SkinColor.rgb(0.97, 0.91, 0.78)
        skin.dim = SkinColor.rgb(0.78, 0.66, 0.48)
        skin.deckA = SkinColor.rgb(1.0, 0.70, 0.22)
        skin.deckB = SkinColor.rgb(0.93, 0.42, 0.20)
        skin.accent = SkinColor.rgb(0.55, 0.80, 0.45)
        skin.knob = [SkinColor.rgb(0.86, 0.72, 0.40), SkinColor.rgb(0.48, 0.36, 0.14)]
        skin.knobMark = SkinColor.rgb(0.16, 0.09, 0.03)
        skin.cap = [SkinColor.rgb(0.95, 0.88, 0.70), SkinColor.rgb(0.62, 0.52, 0.34)]
        skin.slot = SkinColor.grey(0, 0.5)
        skin.buttonFace = SkinColor.rgb(0.20, 0.11, 0.06)
        skin.screen = SkinColor.rgb(0.10, 0.06, 0.02)
        skin.screenText = SkinColor.rgb(1.0, 0.75, 0.30)
        skin.disc = [SkinColor.grey(0.08), SkinColor.grey(0.02)]
        skin.groove = SkinColor.rgb(1.0, 0.9, 0.7, 0.07)
        skin.metal = [SkinColor.rgb(0.90, 0.78, 0.48), SkinColor.rgb(0.45, 0.34, 0.14)]
        skin.waveLow = SkinColor.rgb(0.85, 0.35, 0.12)
        skin.waveMid = SkinColor.rgb(1.0, 0.72, 0.25)
        skin.waveHigh = SkinColor.rgb(1.0, 0.95, 0.80)
        skin.font = .serif
        skin.glow = 0.45
        skin.screws = true
        skin.scheme = .dark
        skin.withTodayStyles()
        return skin
    }()

    private mutating func withTodayStyles() {
        buttonStyle = .raised
        buttonCorner = min(8, (corner ?? 14) / 2 + 3)
        knobStyle = .dial
        faderStyle = .cap
        platterStyle = .record
        controlScale = 1
        labelSize = 1
        layout = Layout(mixer: .centre, waves: .top, platter: .outer,
                        deckOrder: DeckRow.allCases, lower: .shown)
    }

    // MARK: Encoding the V2 objects

    private static func rawPaint(_ value: SkinValue<SkinPaint>?) -> RawField<String>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let paint): return .set(paint.text)
        }
    }

    private static func rawFill(_ value: SkinValue<SkinFill>?) -> RawField<RawFill>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(.paint(let paint)): return .set(.paint(paint.text))
        case .set(.gradient(let top, let bottom)): return .set(.gradient([top.text, bottom.text]))
        case .set(.stops(let stops, let angle)):
            return .set(.stops(stops.map { RawGradientStop(paint: $0.paint.text, position: $0.position) },
                               angle: angle))
        }
    }

    private static func rawNumber(_ value: SkinValue<Double>?) -> RawField<Double>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let number): return .set(number)
        }
    }

    private static func rawBool(_ value: SkinValue<Bool>?) -> RawField<Bool>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let flag): return .set(flag)
        }
    }

    private static func rawChoice<T: RawRepresentable & Equatable & Sendable>(_ value: SkinValue<T>?) -> RawField<String>?
    where T.RawValue == String {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let choice): return .set(choice.rawValue)
        }
    }

    private static func rawState(_ value: StateStyle?) -> RawSlot<RawStateStyle>? {
        guard let value else { return nil }
        return value.isReset ? .native : .object(RawStateStyle(value))
    }

    private static func rawStates(_ value: SkinValue<ControlStates>?) -> RawSlot<RawStates>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let states): return .object(RawStates(states))
        }
    }

    private static func rawControlSlot(_ value: SkinValue<ControlStyle>) -> RawSlot<RawControlStyle> {
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawControlStyle(style))
        }
    }

    private static func rawControlsSet(_ value: SkinValue<ControlsStyle>?) -> RawSlot<RawControls>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let controls): return .object(RawControls(controls))
        }
    }

    private static func rawSurfaceSlot(_ value: SkinValue<SurfaceStyle>) -> RawSlot<RawSurfaceStyle> {
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawSurfaceStyle(style))
        }
    }

    private static func rawSurfacesSet(_ value: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?) -> RawSlot<RawSurfaces>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let map): return .object(RawSurfaces(map))
        }
    }

    private static func rawZoneSlot(_ value: SkinValue<ZoneStyle>) -> RawSlot<RawZone> {
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawZone(style))
        }
    }

    private static func rawZones(_ value: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>?) -> RawSlot<[String: RawSlot<RawZone>]>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let map):
            return .object(Dictionary(uniqueKeysWithValues: map.map { ($0.key.rawValue, rawZoneSlot($0.value)) }))
        }
    }

    private static func rawWaveformSlot(_ value: SkinValue<WaveformStyle>) -> RawSlot<RawWaveform> {
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawWaveform(style))
        }
    }

    private static func rawWaveformFamily(_ value: SkinValue<WaveformFamily>?) -> RawSlot<RawWaveform>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let family):
            var raw = RawWaveform(family.style)
            if !family.roles.isEmpty {
                raw.roles = Dictionary(uniqueKeysWithValues: family.roles.map {
                    ($0.key.rawValue, rawWaveformSlot($0.value))
                })
            }
            return .object(raw)
        }
    }

    private static func rawDisplaySlot(_ value: SkinValue<DisplayStyle>) -> RawSlot<RawDisplay> {
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawDisplay(style))
        }
    }

    private static func rawDisplayFamily(_ value: SkinValue<DisplayFamily>?) -> RawSlot<RawDisplay>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let family):
            var raw = RawDisplay(family.style)
            if !family.roles.isEmpty {
                raw.roles = Dictionary(uniqueKeysWithValues: family.roles.map {
                    ($0.key.rawValue, rawDisplaySlot($0.value))
                })
            }
            return .object(raw)
        }
    }

    private static func rawTypographySlot(_ value: SkinValue<TypographyStyle>?) -> RawSlot<RawTypography>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawTypography(style))
        }
    }

    private static func rawLibrarySlot(_ value: SkinValue<LibraryStyle>?) -> RawSlot<RawLibrary>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let style): return .object(RawLibrary(style))
        }
    }

    // MARK: The JSON as it is written

    private enum RawField<T: Codable>: Codable {
        case set(T)
        case native

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self), text == "@native" {
                self = .native
            } else {
                self = .set(try T(from: decoder))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .native: try container.encode("@native")
            case .set(let value): try container.encode(value)
            }
        }
    }

    private enum RawSlot<T: Codable>: Codable {
        case object(T)
        case native

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                guard text == "@native" else {
                    throw DecodingError.typeMismatch(T.self, .init(codingPath: decoder.codingPath,
                                                                   debugDescription: "“\(text)” is not a V2 object or @native"))
                }
                self = .native
            } else {
                self = .object(try T(from: decoder))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .native: try container.encode("@native")
            case .object(let value): try container.encode(value)
            }
        }
    }

    private struct RawGradientStop: Codable {
        var paint: String
        var position: Double

        init(paint: String, position: Double) {
            self.paint = paint; self.position = position
        }

        init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            paint = try container.decode(String.self)
            position = try container.decode(Double.self)
            guard container.isAtEnd else {
                throw DecodingError.typeMismatch(RawGradientStop.self,
                                                 .init(codingPath: decoder.codingPath,
                                                       debugDescription: "A gradient stop is a paint and a position"))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.unkeyedContainer()
            try container.encode(paint)
            try container.encode(position)
        }
    }

    private struct RawStops: Codable {
        var stops: [RawGradientStop]
        var angle: Double?
    }

    private enum RawFill: Codable {
        case paint(String)
        case gradient([String])
        case stops([RawGradientStop], angle: Double?)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .paint(text)
            } else if let texts = try? container.decode([String].self) {
                self = .gradient(texts)
            } else {
                let object = try container.decode(RawStops.self)
                self = .stops(object.stops, angle: object.angle)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .paint(let text): try container.encode(text)
            case .gradient(let texts): try container.encode(texts)
            case .stops(let stops, let angle):
                try container.encode(RawStops(stops: stops, angle: angle))
            }
        }
    }

    private struct Raw: Codable {
        var name: String?
        var based_on: String?
        var schema_version: Int?
        var metadata: RawMetadata?
        var backdrop: [String]?
        var plate: [String]?
        var edge: String?
        var corner: Double?
        var text: String?
        var dim: String?
        var deck_a: String?
        var deck_b: String?
        var accent: String?
        var knob: [String]?
        var knob_mark: String?
        var cap: [String]?
        var slot: String?
        var button_face: String?
        var screen: String?
        var screen_text: String?
        var disc: [String]?
        var groove: String?
        var metal: [String]?
        var wave_low: String?
        var wave_mid: String?
        var wave_high: String?
        var font: String?
        var glow: Double?
        var screws: Bool?
        var scheme: String?
        var button_style: String?
        var button_corner: Double?
        var knob_style: String?
        var fader_style: String?
        var platter_style: String?
        var control_scale: Double?
        var label_size: Double?
        var layout: RawLayout?
        var surfaces: RawSlot<RawSurfaces>?
        var controls: RawSlot<RawControls>?
        var zones: RawSlot<[String: RawSlot<RawZone>]>?
        var waveform: RawSlot<RawWaveform>?
        var displays: RawSlot<RawDisplay>?
        var typography: RawSlot<RawTypography>?
        var library: RawSlot<RawLibrary>?
    }

    private struct RawLayout: Codable {
        var mixer: String?
        var waves: String?
        var platter: String?
        var deck_order: [String]?
        var lower: String?
        var gap: Double?
        var wave_height: Double?
        var platter_scale: Double?
        var library_fraction: Double?
    }

    private struct RawMetadata: Codable {
        var author: String?
        var description: String?
        var version: String?
        var license: String?
        var tags: [String]?

        init(author: String? = nil, description: String? = nil, version: String? = nil,
             license: String? = nil, tags: [String]? = nil) {
            self.author = author; self.description = description; self.version = version
            self.license = license; self.tags = tags
        }

        init(_ metadata: Metadata) {
            self.init(author: metadata.author, description: metadata.description,
                      version: metadata.version, license: metadata.license, tags: metadata.tags)
        }
    }

    private struct RawSurfaces: Codable {
        var panel: RawSlot<RawSurfaceStyle>?
        var screen: RawSlot<RawSurfaceStyle>?

        init(panel: RawSlot<RawSurfaceStyle>? = nil, screen: RawSlot<RawSurfaceStyle>? = nil) {
            self.panel = panel; self.screen = screen
        }

        init(_ map: [SurfaceRole: SkinValue<SurfaceStyle>]) {
            self.init(panel: map[.panel].map { SkinFile.rawSurfaceSlot($0) },
                      screen: map[.screen].map { SkinFile.rawSurfaceSlot($0) })
        }
    }

    private struct RawSurfaceStyle: Codable {
        var fill: RawField<RawFill>?
        var corner: RawField<Double>?
        var shape: RawField<String>?
        var chamfer: RawField<Double>?
        var border_width: RawField<Double>?
        var border_color: RawField<String>?
        var inner_border_width: RawField<Double>?
        var inner_border_color: RawField<String>?
        var relief: RawField<Double>?
        var shadow: RawField<String>?
        var texture: RawField<String>?
        var texture_opacity: RawField<Double>?
        var texture_scale: RawField<Double>?
        var texture_color: RawField<String>?
        var texture_angle: RawField<Double>?

        init(_ style: SurfaceStyle) {
            fill = SkinFile.rawFill(style.fill)
            corner = SkinFile.rawNumber(style.corner)
            shape = SkinFile.rawChoice(style.shape)
            chamfer = SkinFile.rawNumber(style.chamfer)
            border_width = SkinFile.rawNumber(style.borderWidth)
            border_color = SkinFile.rawPaint(style.borderColor)
            inner_border_width = SkinFile.rawNumber(style.innerBorderWidth)
            inner_border_color = SkinFile.rawPaint(style.innerBorderColor)
            relief = SkinFile.rawNumber(style.relief)
            shadow = SkinFile.rawChoice(style.shadow)
            texture = SkinFile.rawChoice(style.texture)
            texture_opacity = SkinFile.rawNumber(style.textureOpacity)
            texture_scale = SkinFile.rawNumber(style.textureScale)
            texture_color = SkinFile.rawPaint(style.textureColor)
            texture_angle = SkinFile.rawNumber(style.textureAngle)
        }
    }

    private struct RawControls: Codable {
        var button: RawSlot<RawControlStyle>?
        var knob: RawSlot<RawControlStyle>?
        var fader: RawSlot<RawControlStyle>?
        var platter: RawSlot<RawControlStyle>?
        var meter: RawSlot<RawControlStyle>?
        var roles: [String: RawSlot<RawControlStyle>]?

        init(button: RawSlot<RawControlStyle>? = nil, knob: RawSlot<RawControlStyle>? = nil,
             fader: RawSlot<RawControlStyle>? = nil, platter: RawSlot<RawControlStyle>? = nil,
             meter: RawSlot<RawControlStyle>? = nil,
             roles: [String: RawSlot<RawControlStyle>]? = nil) {
            self.button = button; self.knob = knob; self.fader = fader
            self.platter = platter; self.meter = meter; self.roles = roles
        }

        init(_ controls: ControlsStyle) {
            self.init(button: controls.families[.button].map { SkinFile.rawControlSlot($0) },
                      knob: controls.families[.knob].map { SkinFile.rawControlSlot($0) },
                      fader: controls.families[.fader].map { SkinFile.rawControlSlot($0) },
                      platter: controls.families[.platter].map { SkinFile.rawControlSlot($0) },
                      meter: controls.families[.meter].map { SkinFile.rawControlSlot($0) },
                      roles: controls.roles.isEmpty ? nil : Dictionary(uniqueKeysWithValues: controls.roles.map {
                          ($0.key, SkinFile.rawControlSlot($0.value))
                      }))
        }
    }

    private struct RawControlStyle: Codable {
        var style: RawField<String>?
        var shape: RawField<String>?
        var chamfer: RawField<Double>?
        var corner: RawField<Double>?
        var border_width: RawField<Double>?
        var indicator: RawField<String>?
        var indicator_color: RawField<String>?
        var icon_scale: RawField<Double>?
        var states: RawSlot<RawStates>?
        var ticks: RawField<Double>?
        var tick_length: RawField<Double>?
        var tick_color: RawField<String>?
        var mark_color: RawField<String>?
        var mark_width: RawField<Double>?
        var body_fill: RawField<RawFill>?
        var track_color: RawField<String>?
        var value_color: RawField<String>?
        var arc_width: RawField<Double>?
        var center_mark: RawField<Bool>?
        var cap_shape: RawField<String>?
        var cap_fill: RawField<RawFill>?
        var cap_mark: RawField<String>?
        var track_width: RawField<Double>?
        var segments: RawField<Double>?
        var segment_gap: RawField<Double>?
        var rim_width: RawField<Double>?
        var rim_fill: RawField<RawFill>?
        var rim_ticks: RawField<Double>?
        var disc_fill: RawField<RawFill>?
        var groove_color: RawField<String>?
        var groove_count: RawField<Double>?
        var marker: RawField<String>?
        var marker_color: RawField<String>?
        var marker_size: RawField<Double>?
        var center: RawField<String>?
        var center_fraction: RawField<Double>?
        var low_color: RawField<String>?
        var mid_color: RawField<String>?
        var high_color: RawField<String>?
        var off_color: RawField<String>?
        var peak_hold: RawField<Bool>?
        var peak_color: RawField<String>?
        var needle_color: RawField<String>?
        var needle_width: RawField<Double>?

        init(_ style: ControlStyle) {
            // A role may match several families with one word; any of its readings writes it back.
            self.style = SkinFile.rawChoice(style.style) ?? SkinFile.rawChoice(style.knobStyle)
                ?? SkinFile.rawChoice(style.faderStyle) ?? SkinFile.rawChoice(style.platterStyle)
                ?? SkinFile.rawChoice(style.meterStyle)
            shape = SkinFile.rawChoice(style.shape)
            chamfer = SkinFile.rawNumber(style.chamfer)
            corner = SkinFile.rawNumber(style.corner)
            border_width = SkinFile.rawNumber(style.borderWidth)
            indicator = SkinFile.rawChoice(style.indicator) ?? SkinFile.rawChoice(style.knobIndicator)
            indicator_color = SkinFile.rawPaint(style.indicatorColor)
            icon_scale = SkinFile.rawNumber(style.iconScale)
            states = SkinFile.rawStates(style.states)
            ticks = SkinFile.rawNumber(style.ticks)
            tick_length = SkinFile.rawNumber(style.tickLength)
            tick_color = SkinFile.rawPaint(style.tickColor)
            mark_color = SkinFile.rawPaint(style.markColor)
            mark_width = SkinFile.rawNumber(style.markWidth)
            body_fill = SkinFile.rawFill(style.bodyFill)
            track_color = SkinFile.rawPaint(style.trackColor)
            value_color = SkinFile.rawPaint(style.valueColor)
            arc_width = SkinFile.rawNumber(style.arcWidth)
            center_mark = SkinFile.rawBool(style.centerMark)
            cap_shape = SkinFile.rawChoice(style.capShape)
            cap_fill = SkinFile.rawFill(style.capFill)
            cap_mark = SkinFile.rawChoice(style.capMark)
            track_width = SkinFile.rawNumber(style.trackWidth)
            segments = SkinFile.rawNumber(style.meterSegments) ?? SkinFile.rawNumber(style.faderSegments)
            segment_gap = SkinFile.rawNumber(style.segmentGap)
            rim_width = SkinFile.rawNumber(style.rimWidth)
            rim_fill = SkinFile.rawFill(style.rimFill)
            rim_ticks = SkinFile.rawNumber(style.rimTicks)
            disc_fill = SkinFile.rawFill(style.discFill)
            groove_color = SkinFile.rawPaint(style.grooveColor)
            groove_count = SkinFile.rawNumber(style.grooveCount)
            marker = SkinFile.rawChoice(style.marker)
            marker_color = SkinFile.rawPaint(style.markerColor)
            marker_size = SkinFile.rawNumber(style.markerSize)
            center = SkinFile.rawChoice(style.center)
            center_fraction = SkinFile.rawNumber(style.centerFraction)
            low_color = SkinFile.rawPaint(style.lowColor)
            mid_color = SkinFile.rawPaint(style.midColor)
            high_color = SkinFile.rawPaint(style.highColor)
            off_color = SkinFile.rawPaint(style.offColor)
            peak_hold = SkinFile.rawBool(style.peakHold)
            peak_color = SkinFile.rawPaint(style.peakColor)
            needle_color = SkinFile.rawPaint(style.needleColor)
            needle_width = SkinFile.rawNumber(style.needleWidth)
        }
    }

    private struct RawStates: Codable {
        var normal: RawSlot<RawStateStyle>?
        var active: RawSlot<RawStateStyle>?
        var assigned: RawSlot<RawStateStyle>?
        var pressed: RawSlot<RawStateStyle>?
        var hover: RawSlot<RawStateStyle>?
        var disabled: RawSlot<RawStateStyle>?
        var focused: RawSlot<RawStateStyle>?

        init(_ states: ControlStates) {
            normal = SkinFile.rawState(states.normal)
            active = SkinFile.rawState(states.active)
            assigned = SkinFile.rawState(states.assigned)
            pressed = SkinFile.rawState(states.pressed)
            hover = SkinFile.rawState(states.hover)
            disabled = SkinFile.rawState(states.disabled)
            focused = SkinFile.rawState(states.focused)
        }
    }

    private struct RawStateStyle: Codable {
        var fill: RawField<RawFill>?
        var text: RawField<String>?
        var border: RawField<String>?
        var glow: RawField<Double>?
        var opacity: RawField<Double>?

        init(_ style: StateStyle) {
            fill = SkinFile.rawFill(style.fill)
            text = SkinFile.rawPaint(style.text)
            border = SkinFile.rawPaint(style.border)
            glow = SkinFile.rawNumber(style.glow)
            opacity = SkinFile.rawNumber(style.opacity)
        }
    }

    private struct RawWaveform: Codable {
        var style: RawField<String>?
        var mirror: RawField<Bool>?
        var color_mode: RawField<String>?
        var line_color: RawField<String>?
        var line_width: RawField<Double>?
        var bar_width: RawField<Double>?
        var bar_gap: RawField<Double>?
        var background: RawField<RawFill>?
        var grid: RawField<String>?
        var grid_color: RawField<String>?
        var grid_opacity: RawField<Double>?
        var playhead_style: RawField<String>?
        var playhead_width: RawField<Double>?
        var playhead_color: RawField<String>?
        var cue_color: RawField<String>?
        var loop_color: RawField<String>?
        var played_opacity: RawField<Double>?
        var unplayed_opacity: RawField<Double>?
        var roles: [String: RawSlot<RawWaveform>]?

        init(style: RawField<String>? = nil, mirror: RawField<Bool>? = nil,
             color_mode: RawField<String>? = nil, line_color: RawField<String>? = nil,
             line_width: RawField<Double>? = nil, bar_width: RawField<Double>? = nil,
             bar_gap: RawField<Double>? = nil, background: RawField<RawFill>? = nil,
             grid: RawField<String>? = nil, grid_color: RawField<String>? = nil,
             grid_opacity: RawField<Double>? = nil, playhead_style: RawField<String>? = nil,
             playhead_width: RawField<Double>? = nil, playhead_color: RawField<String>? = nil,
             cue_color: RawField<String>? = nil, loop_color: RawField<String>? = nil,
             played_opacity: RawField<Double>? = nil, unplayed_opacity: RawField<Double>? = nil,
             roles: [String: RawSlot<RawWaveform>]? = nil) {
            self.style = style; self.mirror = mirror; self.color_mode = color_mode
            self.line_color = line_color; self.line_width = line_width; self.bar_width = bar_width
            self.bar_gap = bar_gap; self.background = background; self.grid = grid
            self.grid_color = grid_color; self.grid_opacity = grid_opacity
            self.playhead_style = playhead_style; self.playhead_width = playhead_width
            self.playhead_color = playhead_color; self.cue_color = cue_color
            self.loop_color = loop_color; self.played_opacity = played_opacity
            self.unplayed_opacity = unplayed_opacity; self.roles = roles
        }

        init(_ value: WaveformStyle) {
            self.init(style: SkinFile.rawChoice(value.style),
                      mirror: SkinFile.rawBool(value.mirror),
                      color_mode: SkinFile.rawChoice(value.colorMode),
                      line_color: SkinFile.rawPaint(value.lineColor),
                      line_width: SkinFile.rawNumber(value.lineWidth),
                      bar_width: SkinFile.rawNumber(value.barWidth),
                      bar_gap: SkinFile.rawNumber(value.barGap),
                      background: SkinFile.rawFill(value.background),
                      grid: SkinFile.rawChoice(value.grid),
                      grid_color: SkinFile.rawPaint(value.gridColor),
                      grid_opacity: SkinFile.rawNumber(value.gridOpacity),
                      playhead_style: SkinFile.rawChoice(value.playheadStyle),
                      playhead_width: SkinFile.rawNumber(value.playheadWidth),
                      playhead_color: SkinFile.rawPaint(value.playheadColor),
                      cue_color: SkinFile.rawPaint(value.cueColor),
                      loop_color: SkinFile.rawPaint(value.loopColor),
                      played_opacity: SkinFile.rawNumber(value.playedOpacity),
                      unplayed_opacity: SkinFile.rawNumber(value.unplayedOpacity))
        }
    }

    private struct RawDisplay: Codable {
        var style: RawField<String>?
        var background: RawField<RawFill>?
        var border_color: RawField<String>?
        var padding: RawField<Double>?
        var scanline_opacity: RawField<Double>?
        var numeric_color: RawField<String>?
        var inactive_color: RawField<String>?
        var time_emphasis: RawField<String>?
        var roles: [String: RawSlot<RawDisplay>]?

        init(style: RawField<String>? = nil, background: RawField<RawFill>? = nil,
             border_color: RawField<String>? = nil, padding: RawField<Double>? = nil,
             scanline_opacity: RawField<Double>? = nil, numeric_color: RawField<String>? = nil,
             inactive_color: RawField<String>? = nil, time_emphasis: RawField<String>? = nil,
             roles: [String: RawSlot<RawDisplay>]? = nil) {
            self.style = style; self.background = background; self.border_color = border_color
            self.padding = padding; self.scanline_opacity = scanline_opacity
            self.numeric_color = numeric_color; self.inactive_color = inactive_color
            self.time_emphasis = time_emphasis; self.roles = roles
        }

        init(_ value: DisplayStyle) {
            self.init(style: SkinFile.rawChoice(value.style),
                      background: SkinFile.rawFill(value.background),
                      border_color: SkinFile.rawPaint(value.borderColor),
                      padding: SkinFile.rawNumber(value.padding),
                      scanline_opacity: SkinFile.rawNumber(value.scanlineOpacity),
                      numeric_color: SkinFile.rawPaint(value.numericColor),
                      inactive_color: SkinFile.rawPaint(value.inactiveColor),
                      time_emphasis: SkinFile.rawChoice(value.timeEmphasis))
        }
    }

    private struct RawTypography: Codable {
        var family: RawField<String>?
        var numeric_family: RawField<String>?
        var title_weight: RawField<String>?
        var label_weight: RawField<String>?
        var numeric_scale: RawField<Double>?
        var label_scale: RawField<Double>?
        var tracking: RawField<Double>?

        init(family: RawField<String>? = nil, numeric_family: RawField<String>? = nil,
             title_weight: RawField<String>? = nil, label_weight: RawField<String>? = nil,
             numeric_scale: RawField<Double>? = nil, label_scale: RawField<Double>? = nil,
             tracking: RawField<Double>? = nil) {
            self.family = family; self.numeric_family = numeric_family
            self.title_weight = title_weight; self.label_weight = label_weight
            self.numeric_scale = numeric_scale; self.label_scale = label_scale
            self.tracking = tracking
        }

        init(_ value: TypographyStyle) {
            self.init(family: SkinFile.rawChoice(value.family),
                      numeric_family: SkinFile.rawChoice(value.numericFamily),
                      title_weight: SkinFile.rawChoice(value.titleWeight),
                      label_weight: SkinFile.rawChoice(value.labelWeight),
                      numeric_scale: SkinFile.rawNumber(value.numericScale),
                      label_scale: SkinFile.rawNumber(value.labelScale),
                      tracking: SkinFile.rawNumber(value.tracking))
        }
    }

    private struct RawLibrary: Codable {
        var row_height: RawField<Double>?
        var row_fill: RawField<String>?
        var row_alternate: RawField<String>?
        var row_corner: RawField<Double>?
        var selection_fill: RawField<RawFill>?
        var selection_text: RawField<String>?
        var separator: RawField<String>?
        var separator_color: RawField<String>?
        var header_fill: RawField<String>?
        var header_text: RawField<String>?
        var text: RawField<String>?
        var secondary_text: RawField<String>?

        init(row_height: RawField<Double>? = nil, row_fill: RawField<String>? = nil,
             row_alternate: RawField<String>? = nil, row_corner: RawField<Double>? = nil,
             selection_fill: RawField<RawFill>? = nil, selection_text: RawField<String>? = nil,
             separator: RawField<String>? = nil, separator_color: RawField<String>? = nil,
             header_fill: RawField<String>? = nil, header_text: RawField<String>? = nil,
             text: RawField<String>? = nil, secondary_text: RawField<String>? = nil) {
            self.row_height = row_height; self.row_fill = row_fill
            self.row_alternate = row_alternate; self.row_corner = row_corner
            self.selection_fill = selection_fill; self.selection_text = selection_text
            self.separator = separator; self.separator_color = separator_color
            self.header_fill = header_fill; self.header_text = header_text
            self.text = text; self.secondary_text = secondary_text
        }

        init(_ value: LibraryStyle) {
            self.init(row_height: SkinFile.rawNumber(value.rowHeight),
                      row_fill: SkinFile.rawPaint(value.rowFill),
                      row_alternate: SkinFile.rawPaint(value.rowAlternate),
                      row_corner: SkinFile.rawNumber(value.rowCorner),
                      selection_fill: SkinFile.rawFill(value.selectionFill),
                      selection_text: SkinFile.rawPaint(value.selectionText),
                      separator: SkinFile.rawChoice(value.separator),
                      separator_color: SkinFile.rawPaint(value.separatorColor),
                      header_fill: SkinFile.rawPaint(value.headerFill),
                      header_text: SkinFile.rawPaint(value.headerText),
                      text: SkinFile.rawPaint(value.text),
                      secondary_text: SkinFile.rawPaint(value.secondaryText))
        }
    }

    private struct RawZone: Codable {
        var surfaces: RawSlot<RawSurfaces>?
        var controls: RawSlot<RawControls>?
        var waveform: RawSlot<RawWaveform>?
        var displays: RawSlot<RawDisplay>?
        var typography: RawSlot<RawTypography>?
        var library: RawSlot<RawLibrary>?

        init(surfaces: RawSlot<RawSurfaces>? = nil, controls: RawSlot<RawControls>? = nil,
             waveform: RawSlot<RawWaveform>? = nil, displays: RawSlot<RawDisplay>? = nil,
             typography: RawSlot<RawTypography>? = nil, library: RawSlot<RawLibrary>? = nil) {
            self.surfaces = surfaces; self.controls = controls; self.waveform = waveform
            self.displays = displays; self.typography = typography; self.library = library
        }

        init(_ style: ZoneStyle) {
            surfaces = SkinFile.rawSurfacesSet(style.surfaces)
            controls = SkinFile.rawControlsSet(style.controls)
            waveform = SkinFile.rawWaveformFamily(style.waveform)
            displays = SkinFile.rawDisplayFamily(style.displays)
            typography = SkinFile.rawTypographySlot(style.typography)
            library = SkinFile.rawLibrarySlot(style.library)
        }
    }
}
