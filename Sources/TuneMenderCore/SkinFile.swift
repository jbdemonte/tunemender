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

/// A fill: one paint, or a gradient of two paints from top to bottom.
public enum SkinFill: Equatable, Sendable {
    case paint(SkinPaint)
    case gradient(SkinPaint, SkinPaint)

    public var paints: [SkinPaint] {
        switch self {
        case .paint(let paint): return [paint]
        case .gradient(let top, let bottom): return [top, bottom]
        }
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

/// The parts of the booth a skin may dress differently. `deck_a` and `deck_b` override `deck`.
public enum BoothZone: String, CaseIterable, Sendable {
    case deck, deck_a, deck_b, mixer, waveform, library, toolbar, transition
}

/// The families of controls a skin may style. Later lots add knob, fader, platter and the rest.
public enum ControlFamily: String, CaseIterable, Sendable {
    case button
}

public enum SurfaceRole: String, CaseIterable, Sendable { case panel, screen }
public enum SurfaceShape: String, CaseIterable, Sendable { case rounded, rectangle, chamfered }
public enum SurfaceShadow: String, CaseIterable, Sendable { case none, soft, hard }
public enum SurfaceTexture: String, CaseIterable, Sendable { case none, grain, brushed, carbon, grid, scanlines }
public enum ButtonShape: String, CaseIterable, Sendable { case rounded, rectangle, capsule, chamfered, circle }
public enum ButtonIndicator: String, CaseIterable, Sendable { case none, dot, stripe, corner }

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

/// The six states of a control; two are drawn by this lot, four are kept for later.
public struct ControlStates: Equatable, Sendable {
    public var normal: StateStyle?
    public var active: StateStyle?
    public var pressed: StateStyle?
    public var hover: StateStyle?
    public var disabled: StateStyle?
    public var focused: StateStyle?

    public init(normal: StateStyle? = nil, active: StateStyle? = nil, pressed: StateStyle? = nil,
                hover: StateStyle? = nil, disabled: StateStyle? = nil, focused: StateStyle? = nil) {
        self.normal = normal; self.active = active; self.pressed = pressed
        self.hover = hover; self.disabled = disabled; self.focused = focused
    }

    public func merged(over other: ControlStates) -> ControlStates {
        ControlStates(normal: mergeState(normal, other.normal),
                      active: mergeState(active, other.active),
                      pressed: mergeState(pressed, other.pressed),
                      hover: mergeState(hover, other.hover),
                      disabled: mergeState(disabled, other.disabled),
                      focused: mergeState(focused, other.focused))
    }

    public var undrawnKeys: [String] {
        var names: [String] = []
        if pressed != nil, pressed?.isReset != true { names.append("pressed") }
        if hover != nil, hover?.isReset != true { names.append("hover") }
        if disabled != nil, disabled?.isReset != true { names.append("disabled") }
        if focused != nil, focused?.isReset != true { names.append("focused") }
        return names
    }

    public var isEmpty: Bool {
        normal == nil && active == nil && pressed == nil && hover == nil && disabled == nil && focused == nil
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

/// A control style, as a file writes it.
public struct ControlStyle: Equatable, Sendable {
    public var style: SkinValue<SkinFile.ButtonStyle>?
    public var shape: SkinValue<ButtonShape>?
    public var chamfer: SkinValue<Double>?
    public var corner: SkinValue<Double>?
    public var borderWidth: SkinValue<Double>?
    public var indicator: SkinValue<ButtonIndicator>?
    public var indicatorColor: SkinValue<SkinPaint>?
    public var iconScale: SkinValue<Double>?
    public var states: SkinValue<ControlStates>?

    public init(style: SkinValue<SkinFile.ButtonStyle>? = nil, shape: SkinValue<ButtonShape>? = nil,
                chamfer: SkinValue<Double>? = nil, corner: SkinValue<Double>? = nil,
                borderWidth: SkinValue<Double>? = nil, indicator: SkinValue<ButtonIndicator>? = nil,
                indicatorColor: SkinValue<SkinPaint>? = nil, iconScale: SkinValue<Double>? = nil,
                states: SkinValue<ControlStates>? = nil) {
        self.style = style; self.shape = shape; self.chamfer = chamfer; self.corner = corner
        self.borderWidth = borderWidth; self.indicator = indicator
        self.indicatorColor = indicatorColor; self.iconScale = iconScale; self.states = states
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
                     states: mergeStates(states, boxed(other.states?.value)))
    }

    public var isEmpty: Bool {
        style == nil && shape == nil && chamfer == nil && corner == nil && borderWidth == nil
            && indicator == nil && indicatorColor == nil && iconScale == nil && states == nil
    }
}

/// The `controls` object of a file or zone: one slot per family, one per role.
public struct ControlsStyle: Equatable, Sendable {
    public var families: [ControlFamily: SkinValue<ControlStyle>]
    public var roles: [PadRole: SkinValue<ControlStyle>]

    public init(families: [ControlFamily: SkinValue<ControlStyle>] = [:],
                roles: [PadRole: SkinValue<ControlStyle>] = [:]) {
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

    public init(surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? = nil,
                controls: SkinValue<ControlsStyle>? = nil) {
        self.surfaces = surfaces; self.controls = controls
    }

    public func merged(over other: ZoneStyle) -> ZoneStyle {
        ZoneStyle(surfaces: mergeSurfaces(surfaces, other.surfaces), controls: mergeControls(controls, other.controls))
    }

    public var isEmpty: Bool { surfaces == nil && controls == nil }
}

/// Everything a file says about surfaces, controls and zones. The one place styles are looked up:
/// the cascade is global family → global role → zone family → zone role for controls, and
/// global surface → zone surface for surfaces, `deck` before `deck_a`/`deck_b`.
public struct SkinStyles: Equatable, Sendable {
    public var surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>?
    public var controls: SkinValue<ControlsStyle>?
    public var zones: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>?

    public init(surfaces: SkinValue<[SurfaceRole: SkinValue<SurfaceStyle>]>? = nil,
                controls: SkinValue<ControlsStyle>? = nil,
                zones: SkinValue<[BoothZone: SkinValue<ZoneStyle>]>? = nil) {
        self.surfaces = surfaces; self.controls = controls; self.zones = zones
    }

    public static func chain(_ zone: BoothZone?) -> [BoothZone] {
        guard let zone else { return [] }
        switch zone {
        case .deck_a: return [.deck, .deck_a]
        case .deck_b: return [.deck, .deck_b]
        default: return [zone]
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

    public func controlStyle(_ family: ControlFamily, role: PadRole = .default, zone: BoothZone? = nil) -> ControlStyle {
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

    public func merged(over other: SkinStyles) -> SkinStyles {
        SkinStyles(surfaces: mergeSurfaces(surfaces, other.surfaces),
                   controls: mergeControls(controls, other.controls),
                   zones: mergeZones(zones, other.zones))
    }

    public var isEmpty: Bool { surfaces == nil && controls == nil && zones == nil }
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
    public enum KnobStyle: String, CaseIterable, Sendable { case dial, flat, ring }
    public enum FaderStyle: String, CaseIterable, Sendable { case cap, bar }
    public enum PlatterStyle: String, CaseIterable, Sendable { case record, flat }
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

        public init(mixer: MixerPlacement? = nil, waves: WavesPlacement? = nil,
                    platter: PlatterPlacement? = nil, deckOrder: [DeckRow]? = nil,
                    lower: LowerPlacement? = nil) {
            self.mixer = mixer; self.waves = waves; self.platter = platter
            self.deckOrder = deckOrder; self.lower = lower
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
            if layout.mixer != nil || layout.waves != nil || layout.platter != nil || layout.deckOrder != nil || layout.lower != nil {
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
        try skin.readStyles(raw, url: url)
        skin.normalizeV1()

        let inspection = inspect(data)
        if !inspection.nulls.isEmpty {
            throw Failure(url: url, message: L("Cannot read %@: no value.", inspection.nulls[0]))
        }
        if !inspection.unknown.isEmpty {
            skin.warnings.append(L("Not understood, ignored: %@", inspection.unknown.sorted().joined(separator: ", ")))
        }
        return skin
    }

    public static func chosenID(_ saved: String) -> String {
        saved.hasPrefix("file:") ? String(saved.dropFirst("file:".count)) : saved
    }

    public static func load(in folder: URL) -> (skins: [SkinFile], failures: [Failure]) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == fileExtension && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var parsed: [SkinFile] = []
        var failures: [Failure] = []
        for (index, url) in files.enumerated() {
            guard index < mostSkins else {
                failures.append(Failure(url: url, message: L("Left out: the folder holds more than %@ skins.", "\(mostSkins)")))
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= heaviestFile else {
                failures.append(Failure(url: url, message: L("The file is too large (at most 256 KB).")))
                continue
            }
            guard let data = try? Data(contentsOf: url) else {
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

    /// V1 fields become their V2 properties before any merge; the V2 form wins within one file.
    private mutating func normalizeV1() {
        if buttonStyle != nil || buttonCorner != nil {
            var controls = styles.controls?.value ?? ControlsStyle()
            if styles.controls?.isNative != true {
                if let existing = controls.families[.button] {
                    if !existing.isNative {
                        var style = existing.value ?? ControlStyle()
                        if style.style == nil, let value = buttonStyle { style.style = .set(value) }
                        if style.corner == nil, let value = buttonCorner { style.corner = .set(value) }
                        controls.families[.button] = .set(style)
                        styles.controls = .set(controls)
                    }
                } else {
                    var style = ControlStyle()
                    if let value = buttonStyle { style.style = .set(value) }
                    if let value = buttonCorner { style.corner = .set(value) }
                    controls.families[.button] = .set(style)
                    styles.controls = .set(controls)
                }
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
                                   lower: layout.lower?.rawValue)
        }
        raw.surfaces = SkinFile.rawSurfacesSet(styles.surfaces)
        raw.controls = SkinFile.rawControlsSet(styles.controls)
        raw.zones = SkinFile.rawZones(styles.zones)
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
        let names = ["pressed", "hover", "disabled", "focused"].filter { undrawn.contains($0) }
        if !names.isEmpty {
            warnings.append(L("Not drawn yet by this version: %@", names.joined(separator: ", ")))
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
            if let button = raw.button { families[.button] = try controlSlot(button, field + ".button", url, undrawn: &undrawn) }
            var roles: [PadRole: SkinValue<ControlStyle>] = [:]
            for key in (raw.roles ?? [:]).keys.sorted() {
                guard let role = PadRole(rawValue: key) else { continue }
                roles[role] = try controlSlot(raw.roles![key]!, field + ".roles." + key, url, undrawn: &undrawn)
            }
            return .set(ControlsStyle(families: families, roles: roles))
        }
    }

    private static func controlSlot(_ slot: RawSlot<RawControlStyle>, _ field: String, _ url: URL,
                                    undrawn: inout Set<String>) throws -> SkinValue<ControlStyle> {
        switch slot {
        case .native: return .native
        case .object(let raw): return .set(try control(raw, field, url, undrawn: &undrawn))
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
                  controls: try controlsSet(raw.controls, field + ".controls", url, undrawn: &undrawn))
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

    private static func control(_ raw: RawControlStyle, _ field: String, _ url: URL,
                                undrawn: inout Set<String>) throws -> ControlStyle {
        ControlStyle(
            style: try choiceField(raw.style, field + ".style", ButtonStyle.self, url),
            shape: try choiceField(raw.shape, field + ".shape", ButtonShape.self, url),
            chamfer: try numberField(raw.chamfer, field + ".chamfer", 0...12, url),
            corner: try numberField(raw.corner, field + ".corner", 0...16, url),
            borderWidth: try numberField(raw.border_width, field + ".border_width", 0...3, url),
            indicator: try choiceField(raw.indicator, field + ".indicator", ButtonIndicator.self, url),
            indicatorColor: try paintField(raw.indicator_color, field + ".indicator_color", url),
            iconScale: try numberField(raw.icon_scale, field + ".icon_scale", 0.85...1.25, url),
            states: try statesField(raw.states, field + ".states", url, undrawn: &undrawn))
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

    private static let controlNode = Node.object([
        "style": .scalar, "shape": .scalar, "chamfer": .scalar, "corner": .scalar,
        "border_width": .scalar, "indicator": .scalar, "indicator_color": .scalar,
        "icon_scale": .scalar,
        "states": .object(["normal": stateNode, "active": stateNode, "pressed": stateNode,
                           "hover": stateNode, "disabled": stateNode, "focused": stateNode]),
    ])

    private static let surfacesNode = Node.object(["panel": surfaceNode, "screen": surfaceNode])
    private static let controlsNode = Node.object(["button": controlNode, "roles": .roles])

    private static let schema: [String: Node] = [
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
                           "deck_order": .array, "lower": .scalar]),
        "surfaces": surfacesNode,
        "controls": controlsNode,
        "zones": .zones,
    ]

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
                walk(item, path: field, node: .object(["surfaces": surfacesNode, "controls": controlsNode]), into: &inspection)
            }
        case .roles:
            guard let object = value as? [String: Any] else { return }
            for key in object.keys.sorted() {
                let field = path + "." + key
                let item = object[key]!
                if item is NSNull { inspection.nulls.append(field); continue }
                guard PadRole(rawValue: key) != nil else {
                    inspection.unknown.append(field)
                    continue
                }
                walk(item, path: field, node: controlNode, into: &inspection)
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
        }
    }

    private static func rawNumber(_ value: SkinValue<Double>?) -> RawField<Double>? {
        guard let value else { return nil }
        switch value {
        case .native: return .native
        case .set(let number): return .set(number)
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

    private enum RawFill: Codable {
        case paint(String)
        case gradient([String])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .paint(text)
            } else {
                self = .gradient(try container.decode([String].self))
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .paint(let text): try container.encode(text)
            case .gradient(let texts): try container.encode(texts)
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
    }

    private struct RawLayout: Codable {
        var mixer: String?
        var waves: String?
        var platter: String?
        var deck_order: [String]?
        var lower: String?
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
        var roles: [String: RawSlot<RawControlStyle>]?

        init(button: RawSlot<RawControlStyle>? = nil, roles: [String: RawSlot<RawControlStyle>]? = nil) {
            self.button = button; self.roles = roles
        }

        init(_ controls: ControlsStyle) {
            self.init(button: controls.families[.button].map { SkinFile.rawControlSlot($0) },
                      roles: controls.roles.isEmpty ? nil : Dictionary(uniqueKeysWithValues: controls.roles.map {
                          ($0.key.rawValue, SkinFile.rawControlSlot($0.value))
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

        init(_ style: ControlStyle) {
            self.style = SkinFile.rawChoice(style.style)
            shape = SkinFile.rawChoice(style.shape)
            chamfer = SkinFile.rawNumber(style.chamfer)
            corner = SkinFile.rawNumber(style.corner)
            border_width = SkinFile.rawNumber(style.borderWidth)
            indicator = SkinFile.rawChoice(style.indicator)
            indicator_color = SkinFile.rawPaint(style.indicatorColor)
            icon_scale = SkinFile.rawNumber(style.iconScale)
            states = SkinFile.rawStates(style.states)
        }
    }

    private struct RawStates: Codable {
        var normal: RawSlot<RawStateStyle>?
        var active: RawSlot<RawStateStyle>?
        var pressed: RawSlot<RawStateStyle>?
        var hover: RawSlot<RawStateStyle>?
        var disabled: RawSlot<RawStateStyle>?
        var focused: RawSlot<RawStateStyle>?

        init(_ states: ControlStates) {
            normal = SkinFile.rawState(states.normal)
            active = SkinFile.rawState(states.active)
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

    private struct RawZone: Codable {
        var surfaces: RawSlot<RawSurfaces>?
        var controls: RawSlot<RawControls>?

        init(surfaces: RawSlot<RawSurfaces>? = nil, controls: RawSlot<RawControls>? = nil) {
            self.surfaces = surfaces; self.controls = controls
        }

        init(_ style: ZoneStyle) {
            surfaces = SkinFile.rawSurfacesSet(style.surfaces)
            controls = SkinFile.rawControlsSet(style.controls)
        }
    }
}
