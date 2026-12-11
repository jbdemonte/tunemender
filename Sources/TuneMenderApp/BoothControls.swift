import SwiftUI
import AppKit
import TuneMenderCore

// MARK: - Skins

typealias BoothButtonStyle = SkinFile.ButtonStyle
typealias BoothKnobStyle = SkinFile.KnobStyle
typealias BoothFaderStyle = SkinFile.FaderStyle
typealias BoothPlatterStyle = SkinFile.PlatterStyle
typealias BoothMixerPlacement = SkinFile.MixerPlacement
typealias BoothWavesPlacement = SkinFile.WavesPlacement
typealias BoothPlatterPlacement = SkinFile.PlatterPlacement
typealias BoothDeckRow = SkinFile.DeckRow
typealias BoothLowerPlacement = SkinFile.LowerPlacement
typealias BoothRole = PadRole
typealias BoothControlShape = ButtonShape
typealias BoothIndicator = ButtonIndicator
typealias BoothSurfaceShape = SurfaceShape
typealias BoothSurfaceShadow = SurfaceShadow
typealias BoothSurfaceTexture = SurfaceTexture
typealias BoothMeterStyle = MeterStyle
typealias BoothKnobIndicator = KnobIndicator
typealias BoothFaderCapShape = FaderCapShape
typealias BoothFaderCapMark = FaderCapMark
typealias BoothPlatterMarker = PlatterMarker
typealias BoothPlatterCenter = PlatterCenter
typealias BoothWaveformStyle = WaveformStyleKind
typealias BoothWaveformColorMode = WaveformColorMode
typealias BoothWaveformGrid = WaveformGrid
typealias BoothPlayheadStyle = PlayheadStyle
typealias BoothDisplayStyle = DisplayStyleKind
typealias BoothTimeEmphasis = TimeEmphasis
typealias BoothNumericFamily = NumericFamily
typealias BoothTitleWeight = TitleWeight
typealias BoothLabelWeight = LabelWeight

/// A colour of a surface or a control once resolved: the edge of the skin, nothing, or one of the
/// colours a skin may write. The token `@deck` is resolved with the deck of the control.
enum BoothPaint: Equatable {
    case edge
    case none
    case paint(SkinPaint)
}

/// A button style ready to draw: every field has its value, computed when the skin is loaded.
struct BoothButtonLook: Equatable {
    var kind: BoothButtonStyle = .raised
    var shape: BoothControlShape = .rounded
    var chamfer: CGFloat = 4
    var corner: CGFloat = 8
    var borderWidth: CGFloat = 1
    var indicator: BoothIndicator = .none
    var indicatorColor: SkinPaint = .token("@deck")
    var iconScale: CGFloat = 1
    var states = ControlStates()
}

/// A knob style ready to draw, computed when the skin is loaded. `customized` is false when the
/// skin says nothing of this lot about knobs: the drawing of version 1 is then kept verbatim.
struct BoothKnobLook: Equatable {
    var kind: BoothKnobStyle = .dial
    var ticks = 0
    var tickLength: CGFloat = 3
    var tickColor: SkinPaint = .token("@dim")
    /// nil keeps today's mark.
    var indicator: BoothKnobIndicator?
    var markColor: SkinPaint?
    /// nil keeps today's width.
    var markWidth: CGFloat?
    var bodyFill: SkinFill?
    var trackColor: SkinPaint?
    var valueColor: SkinPaint?
    /// nil keeps today's width (4 for a ring, 3.5 otherwise).
    var arcWidth: CGFloat?
    var centerMark = false
    var customized = false
}

/// A fader style ready to draw.
struct BoothFaderLook: Equatable {
    var kind: BoothFaderStyle = .cap
    var capShape: BoothFaderCapShape = .rounded
    var capFill: SkinFill?
    /// nil keeps today's mark.
    var capMark: BoothFaderCapMark?
    var trackWidth: CGFloat?
    var trackColor: SkinPaint?
    var valueColor: SkinPaint?
    var segments = 16
    var segmentGap: CGFloat = 1
    var centerMark = false
    var customized = false
}

/// A platter style ready to draw.
struct BoothPlatterLook: Equatable {
    var kind: BoothPlatterStyle = .record
    var rimWidth: CGFloat?
    var rimFill: SkinFill?
    /// nil keeps today's count for the kind.
    var rimTicks: Int?
    var discFill: SkinFill?
    var grooveColor: SkinPaint?
    var grooveCount: Int?
    /// nil keeps today's marker.
    var marker: BoothPlatterMarker?
    var markerColor: SkinPaint?
    var markerSize: CGFloat?
    /// nil keeps today's centre.
    var center: BoothPlatterCenter?
    var centerFraction: CGFloat?
    var customized = false
}

/// A level meter style ready to draw.
struct BoothMeterLook: Equatable {
    var kind: BoothMeterStyle = .led
    var segments: Int?
    var segmentGap: CGFloat?
    var lowColor: SkinPaint?
    var midColor: SkinPaint?
    var highColor: SkinPaint?
    var offColor: SkinPaint?
    var peakHold = true
    var peakColor: SkinPaint?
    var needleColor: SkinPaint?
    var needleWidth: CGFloat = 1.5
    var customized = false
}

/// A waveform style ready to draw, computed when the skin is loaded.
struct BoothWaveformLook: Equatable {
    var kind: BoothWaveformStyle = .filled
    var mirror = true
    var colorMode: BoothWaveformColorMode = .spectrum
    var lineColor: SkinPaint = .token("@text")
    var lineWidth: CGFloat = 1.5
    var barWidth: CGFloat = 2
    var barGap: CGFloat = 1
    var background: SkinFill?
    /// nil keeps today's grid: a line per beat, a stronger one every four.
    var grid: BoothWaveformGrid?
    var gridColor: SkinPaint?
    var gridOpacity: CGFloat?
    var playheadStyle: BoothPlayheadStyle = .line
    /// nil keeps today's width (2).
    var playheadWidth: CGFloat?
    var playheadColor: SkinPaint?
    var cueColor: SkinPaint?
    var loopColor: SkinPaint?
    /// nil keeps today's 0.45 for the played part.
    var playedOpacity: CGFloat?
    /// nil keeps today's fully opaque part still to play.
    var unplayedOpacity: CGFloat?
    var customized = false
}

/// A display style ready to draw.
struct BoothDisplayLook: Equatable {
    var kind: BoothDisplayStyle = .flat
    var background: SkinFill?
    var borderColor: SkinPaint?
    /// nil keeps today's padding of the deck display.
    var padding: CGFloat?
    /// 0 except for `crt`, which defaults to 0.08.
    var scanlineOpacity: CGFloat = 0
    var numericColor: SkinPaint?
    var inactiveColor: SkinPaint?
    var timeEmphasis: BoothTimeEmphasis = .normal
    var customized = false

    /// Whether the family changes the ground or the edge of the display, and not only its texts.
    var affectsGround: Bool {
        kind != .flat || background != nil || borderColor != nil || scanlineOpacity > 0
    }
}

/// A typography style ready to draw.
struct BoothTypographyLook: Equatable {
    /// nil keeps the design of the skin (`font` in version 1).
    var family: SkinFile.FontDesign?
    var numericFamily: BoothNumericFamily = .monospaced
    /// nil keeps the weight each piece of writing has today.
    var titleWeight: BoothTitleWeight?
    var labelWeight: BoothLabelWeight?
    var numericScale: CGFloat = 1
    var labelScale: CGFloat = 1
    var tracking: CGFloat = 0
    var customized = false
}

extension BoothTitleWeight {
    var weight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
}

extension BoothLabelWeight {
    var weight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

extension ControlStyle {
    /// Whether a knob needs the new drawing: a family field is set, or the kind is one version 1
    /// never drew. A style that only names `dial`, `flat` or `ring` keeps the drawing of version 1.
    var needsKnobDrawing: Bool {
        let otherFields = ticks != nil || tickLength != nil || tickColor != nil
            || knobIndicator != nil || markColor != nil || markWidth != nil || bodyFill != nil
            || trackColor != nil || valueColor != nil || arcWidth != nil || centerMark != nil
        switch knobStyle?.value {
        case .vintage?, .segmented?, .pointer?: return true
        default: return otherFields
        }
    }

    var needsFaderDrawing: Bool {
        let otherFields = capShape != nil || capFill != nil || capMark != nil
            || trackWidth != nil || trackColor != nil || valueColor != nil
            || faderSegments != nil || segmentGap != nil || centerMark != nil
        return otherFields || faderStyle?.value == .segmented
    }

    var needsPlatterDrawing: Bool {
        let otherFields = rimWidth != nil || rimFill != nil || rimTicks != nil
            || discFill != nil || grooveColor != nil || grooveCount != nil || marker != nil
            || markerColor != nil || markerSize != nil || center != nil || centerFraction != nil
        if otherFields { return true }
        switch platterStyle?.value {
        case .jog?, .mechanical?, .segmented?: return true
        default: return false
        }
    }

    var needsMeterDrawing: Bool {
        meterStyle != nil || meterSegments != nil || segmentGap != nil || lowColor != nil
            || midColor != nil || highColor != nil || offColor != nil || peakHold != nil
            || peakColor != nil || needleColor != nil || needleWidth != nil
    }
}

/// The style of the library table and of the queues beside the decks, resolved when the skin is
/// loaded. Every value absent keeps today's drawing.
struct BoothLibraryLook: Equatable {
    var rowHeight: CGFloat = 1
    var rowFill: SkinPaint?
    var rowAlternate: SkinPaint?
    var rowCorner: CGFloat = 5
    var selectionFill: SkinFill?
    var selectionText: SkinPaint?
    /// nil keeps today's rows: no line between them.
    var separator: LibrarySeparator?
    var separatorColor: SkinPaint = .token("@dim")
    var headerFill: SkinPaint?
    var headerText: SkinPaint?
    /// nil keeps the text of the skin.
    var text: SkinPaint?
    /// nil keeps the dim text of the skin.
    var secondaryText: SkinPaint?
    var customized = false
}

/// A surface style ready to draw, computed when the skin is loaded.
struct BoothSurfaceLook: Equatable {
    var fill: SkinFill?
    /// The corner the surface asks for; nil keeps the V1 corner (panel) or today's radius (screen).
    var corner: CGFloat?
    var shape: BoothSurfaceShape = .rounded
    var chamfer: CGFloat = 6
    var borderWidth: CGFloat = 1
    /// Whether the file named a border width; screen legacy borders differ per site.
    var borderWidthSet = false
    var borderColor: BoothPaint = .edge
    var innerBorderWidth: CGFloat = 0
    var innerBorderColor: BoothPaint = .edge
    var relief: CGFloat = 0
    var shadow: BoothSurfaceShadow = .soft
    var texture: BoothSurfaceTexture = .none
    var textureOpacity: CGFloat = 0.08
    var textureScale: CGFloat = 1
    var textureColor: SkinPaint?
    var textureAngle: CGFloat = 0
    /// Whether the file says anything about this surface. A screen left alone keeps the drawing
    /// of the version before this one, to the pixel.
    var customized = false
}

/// How the booth is dressed: colours, materials and type. A skin is a list of values and nothing
/// else: the controls stay where they are, only their look changes.
struct BoothSkin: Identifiable, Equatable {
    var id: String
    var name: String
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

    // How the controls are drawn and where the blocks of the booth sit. Their values here are the
    // drawing of the skins supplied with the application, so that they do not change by a pixel.
    var buttonStyle: BoothButtonStyle = .raised
    /// The corner of the buttons; nil keeps the corner that follows `corner`, as it always did.
    var buttonCorner: CGFloat? = nil
    var knobStyle: BoothKnobStyle = .dial
    var faderStyle: BoothFaderStyle = .cap
    var platterStyle: BoothPlatterStyle = .record
    /// The size of the buttons, knobs and faders, from 0.85 to 1.3.
    var controlScale: CGFloat = 1
    /// The size of the labels under the controls, from 0.85 to 1.3.
    var labelSize: CGFloat = 1
    var mixerPlacement: BoothMixerPlacement = .centre
    var wavesPlacement: BoothWavesPlacement = .top
    var platterPlacement: BoothPlatterPlacement = .outer
    /// The rows of a deck in their order; nil is today's order, with every row.
    var deckOrder: [BoothDeckRow]? = nil
    var lowerPlacement: BoothLowerPlacement = .shown
    /// The layout measures of lot 4a, as the file wishes them; the plan reduces them to fit.
    var gapScale: CGFloat = 1
    var waveScale: CGFloat = 1
    var platterScale: CGFloat = 1
    var libraryFraction: CGFloat? = nil

    /// What the file says about itself, shown as the tile’s tooltip.
    var metadata: SkinFile.Metadata? = nil
    /// What the file says about surfaces, controls and zones, merged along `based_on` at load.
    var styles = SkinStyles()
    /// Whether the file chain writes any V2 object or field. When it writes none, every component
    /// keeps the drawing of version 1 verbatim.
    var usesV2 = false
    /// Resolved once, when the skin arrives: drawing only looks a zone and a role up.
    var buttonLooks: [PadRole: BoothButtonLook] = [:]
    var zoneButtonLooks: [BoothZone: [PadRole: BoothButtonLook]] = [:]
    var surfaceLooks: [SurfaceRole: BoothSurfaceLook] = [:]
    var zoneSurfaceLooks: [BoothZone: [SurfaceRole: BoothSurfaceLook]] = [:]
    var knobLooks: [KnobRole: BoothKnobLook] = [:]
    var zoneKnobLooks: [BoothZone: [KnobRole: BoothKnobLook]] = [:]
    var faderLooks: [FaderRole: BoothFaderLook] = [:]
    var zoneFaderLooks: [BoothZone: [FaderRole: BoothFaderLook]] = [:]
    var meterLooks: [MeterRole: BoothMeterLook] = [:]
    var zoneMeterLooks: [BoothZone: [MeterRole: BoothMeterLook]] = [:]
    var platterLooks: BoothPlatterLook = BoothPlatterLook()
    var zonePlatterLooks: [BoothZone: BoothPlatterLook] = [:]
    var waveformLooks: [WaveformRole: BoothWaveformLook] = [:]
    var zoneWaveformLooks: [BoothZone: [WaveformRole: BoothWaveformLook]] = [:]
    var displayLooks: [DisplayRole: BoothDisplayLook] = [:]
    var zoneDisplayLooks: [BoothZone: [DisplayRole: BoothDisplayLook]] = [:]
    var displayGroundLook = BoothDisplayLook()
    var zoneDisplayGroundLooks: [BoothZone: BoothDisplayLook] = [:]
    var typographyLook = BoothTypographyLook()
    var zoneTypographyLooks: [BoothZone: BoothTypographyLook] = [:]
    var libraryLook = BoothLibraryLook()

    func buttonLook(zone: BoothZone?, role: PadRole) -> BoothButtonLook {
        if let zone, let look = zoneButtonLooks[zone]?[role] { return look }
        return buttonLooks[role] ?? BoothButtonLook()
    }

    func surfaceLook(_ role: SurfaceRole, zone: BoothZone?) -> BoothSurfaceLook {
        if let zone, let look = zoneSurfaceLooks[zone]?[role] { return look }
        return surfaceLooks[role] ?? BoothSurfaceLook()
    }

    func knobLook(zone: BoothZone?, role: KnobRole) -> BoothKnobLook {
        if let zone, let look = zoneKnobLooks[zone]?[role] { return look }
        return knobLooks[role] ?? BoothKnobLook()
    }

    func faderLook(zone: BoothZone?, role: FaderRole) -> BoothFaderLook {
        if let zone, let look = zoneFaderLooks[zone]?[role] { return look }
        return faderLooks[role] ?? BoothFaderLook()
    }

    func meterLook(zone: BoothZone?, role: MeterRole) -> BoothMeterLook {
        if let zone, let look = zoneMeterLooks[zone]?[role] { return look }
        return meterLooks[role] ?? BoothMeterLook()
    }

    func platterLook(zone: BoothZone?) -> BoothPlatterLook {
        if let zone, let look = zonePlatterLooks[zone] { return look }
        return platterLooks
    }

    /// A waveform is dressed for its deck, wherever it is drawn.
    func waveformLook(role: WaveformRole, deck: Int?) -> BoothWaveformLook {
        if let deck {
            let zone: BoothZone = deck == 0 ? .deck_a : .deck_b
            if let look = zoneWaveformLooks[zone]?[role] { return look }
        }
        return waveformLooks[role] ?? BoothWaveformLook()
    }

    func displayLook(zone: BoothZone?, role: DisplayRole) -> BoothDisplayLook {
        if let zone, let look = zoneDisplayLooks[zone]?[role] { return look }
        return displayLooks[role] ?? BoothDisplayLook()
    }

    /// The ground and frame of the deck display: the family alone, without a role's text fields.
    func displayGround(zone: BoothZone?) -> BoothDisplayLook {
        if let zone, let look = zoneDisplayGroundLooks[zone] { return look }
        return displayGroundLook
    }

    func typography(zone: BoothZone?) -> BoothTypographyLook {
        if let zone, let look = zoneTypographyLooks[zone] { return look }
        return typographyLook
    }

    /// The cascade of Core, applied for every zone and every role once, at load.
    mutating func resolveLooks() {
        func button(_ style: ControlStyle) -> BoothButtonLook {
            BoothButtonLook(kind: style.style?.value ?? buttonStyle,
                            shape: style.shape?.value ?? .rounded,
                            chamfer: CGFloat(style.chamfer?.value ?? 4),
                            corner: CGFloat(style.corner?.value ?? Double(padCorner)),
                            borderWidth: CGFloat(style.borderWidth?.value ?? 1),
                            indicator: style.indicator?.value ?? .none,
                            indicatorColor: style.indicatorColor?.value ?? .token("@deck"),
                            iconScale: CGFloat(style.iconScale?.value ?? 1),
                            states: style.states?.value ?? ControlStates())
        }
        func surface(_ role: SurfaceRole, _ style: SurfaceStyle) -> BoothSurfaceLook {
            BoothSurfaceLook(fill: style.fill?.value,
                             corner: style.corner?.value.map { CGFloat($0) },
                             shape: style.shape?.value ?? .rounded,
                             chamfer: CGFloat(style.chamfer?.value ?? 6),
                             borderWidth: CGFloat(style.borderWidth?.value ?? 1),
                             borderWidthSet: style.borderWidth != nil,
                             borderColor: style.borderColor?.value.map { BoothPaint.paint($0) } ?? .edge,
                             innerBorderWidth: CGFloat(style.innerBorderWidth?.value ?? 0),
                             innerBorderColor: style.innerBorderColor?.value.map { BoothPaint.paint($0) } ?? .edge,
                             relief: CGFloat(style.relief?.value ?? 0),
                             shadow: style.shadow?.value ?? (role == .panel ? .soft : .none),
                             texture: style.texture?.value ?? .none,
                             textureOpacity: CGFloat(style.textureOpacity?.value ?? 0.08),
                             textureScale: CGFloat(style.textureScale?.value ?? 1),
                             textureColor: style.textureColor?.value,
                             textureAngle: CGFloat(style.textureAngle?.value ?? 0),
                             customized: !style.isEmpty)
        }
        func knob(_ style: ControlStyle) -> BoothKnobLook {
            var look = BoothKnobLook()
            look.kind = style.knobStyle?.value ?? knobStyle
            look.ticks = Int((style.ticks?.value ?? 0).rounded())
            look.tickLength = CGFloat(style.tickLength?.value ?? 3)
            look.tickColor = style.tickColor?.value ?? .token("@dim")
            look.indicator = style.knobIndicator?.value
            look.markColor = style.markColor?.value
            look.markWidth = style.markWidth?.value.map { CGFloat($0) }
            look.bodyFill = style.bodyFill?.value
            look.trackColor = style.trackColor?.value
            look.valueColor = style.valueColor?.value
            look.arcWidth = style.arcWidth?.value.map { CGFloat($0) }
            look.centerMark = style.centerMark?.value ?? false
            look.customized = style.needsKnobDrawing
            return look
        }
        func fader(_ style: ControlStyle) -> BoothFaderLook {
            var look = BoothFaderLook()
            look.kind = style.faderStyle?.value ?? faderStyle
            look.capShape = style.capShape?.value ?? .rounded
            look.capFill = style.capFill?.value
            look.capMark = style.capMark?.value
            look.trackWidth = style.trackWidth?.value.map { CGFloat($0) }
            look.trackColor = style.trackColor?.value
            look.valueColor = style.valueColor?.value
            look.segments = Int((style.faderSegments?.value ?? 16).rounded())
            look.segmentGap = CGFloat(style.segmentGap?.value ?? 1)
            look.centerMark = style.centerMark?.value ?? false
            look.customized = style.needsFaderDrawing
            return look
        }
        func platter(_ style: ControlStyle) -> BoothPlatterLook {
            var look = BoothPlatterLook()
            look.kind = style.platterStyle?.value ?? platterStyle
            look.rimWidth = style.rimWidth?.value.map { CGFloat($0) }
            look.rimFill = style.rimFill?.value
            look.rimTicks = style.rimTicks?.value.map { Int($0.rounded()) }
            look.discFill = style.discFill?.value
            look.grooveColor = style.grooveColor?.value
            look.grooveCount = style.grooveCount?.value.map { Int($0.rounded()) }
            look.marker = style.marker?.value
            look.markerColor = style.markerColor?.value
            look.markerSize = style.markerSize?.value.map { CGFloat($0) }
            look.center = style.center?.value
            look.centerFraction = style.centerFraction?.value.map { CGFloat($0) }
            look.customized = style.needsPlatterDrawing
            return look
        }
        func meter(_ style: ControlStyle) -> BoothMeterLook {
            var look = BoothMeterLook()
            look.kind = style.meterStyle?.value ?? .led
            look.segments = style.meterSegments?.value.map { Int($0.rounded()) }
            look.segmentGap = style.segmentGap?.value.map { CGFloat($0) }
            look.lowColor = style.lowColor?.value
            look.midColor = style.midColor?.value
            look.highColor = style.highColor?.value
            look.offColor = style.offColor?.value
            look.peakHold = style.peakHold?.value ?? true
            look.peakColor = style.peakColor?.value
            look.needleColor = style.needleColor?.value
            look.needleWidth = CGFloat(style.needleWidth?.value ?? 1.5)
            look.customized = style.needsMeterDrawing
            return look
        }
        func waveform(_ style: WaveformStyle) -> BoothWaveformLook {
            var look = BoothWaveformLook()
            look.kind = style.style?.value ?? .filled
            look.mirror = style.mirror?.value ?? true
            look.colorMode = style.colorMode?.value ?? .spectrum
            look.lineColor = style.lineColor?.value ?? .token("@text")
            look.lineWidth = CGFloat(style.lineWidth?.value ?? 1.5)
            look.barWidth = CGFloat(style.barWidth?.value ?? 2)
            look.barGap = CGFloat(style.barGap?.value ?? 1)
            look.background = style.background?.value
            look.grid = style.grid?.value
            look.gridColor = style.gridColor?.value
            look.gridOpacity = style.gridOpacity?.value.map { CGFloat($0) }
            look.playheadStyle = style.playheadStyle?.value ?? .line
            look.playheadWidth = style.playheadWidth?.value.map { CGFloat($0) }
            look.playheadColor = style.playheadColor?.value
            look.cueColor = style.cueColor?.value
            look.loopColor = style.loopColor?.value
            look.playedOpacity = style.playedOpacity?.value.map { CGFloat($0) }
            look.unplayedOpacity = style.unplayedOpacity?.value.map { CGFloat($0) }
            look.customized = !style.isEmpty
            return look
        }
        func display(_ style: DisplayStyle) -> BoothDisplayLook {
            var look = BoothDisplayLook()
            look.kind = style.style?.value ?? .flat
            look.background = style.background?.value
            look.borderColor = style.borderColor?.value
            look.padding = style.padding?.value.map { CGFloat($0) }
            if let opacity = style.scanlineOpacity?.value {
                look.scanlineOpacity = CGFloat(opacity)
            } else {
                look.scanlineOpacity = style.style?.value == .crt ? 0.08 : 0
            }
            look.numericColor = style.numericColor?.value
            look.inactiveColor = style.inactiveColor?.value
            look.timeEmphasis = style.timeEmphasis?.value ?? .normal
            look.customized = !style.isEmpty
            return look
        }
        func library(_ style: LibraryStyle) -> BoothLibraryLook {
            var look = BoothLibraryLook()
            look.rowHeight = CGFloat(style.rowHeight?.value ?? 1)
            look.rowFill = style.rowFill?.value
            look.rowAlternate = style.rowAlternate?.value
            look.rowCorner = CGFloat(style.rowCorner?.value ?? 5)
            look.selectionFill = style.selectionFill?.value
            look.selectionText = style.selectionText?.value
            look.separator = style.separator?.value
            look.separatorColor = style.separatorColor?.value ?? .token("@dim")
            look.headerFill = style.headerFill?.value
            look.headerText = style.headerText?.value
            look.text = style.text?.value
            look.secondaryText = style.secondaryText?.value
            look.customized = !style.isEmpty
            return look
        }
        func typography(_ style: TypographyStyle) -> BoothTypographyLook {
            var look = BoothTypographyLook()
            look.family = style.family?.value
            look.numericFamily = style.numericFamily?.value ?? .monospaced
            look.titleWeight = style.titleWeight?.value
            look.labelWeight = style.labelWeight?.value
            look.numericScale = CGFloat(style.numericScale?.value ?? 1)
            look.labelScale = CGFloat(style.labelScale?.value ?? Double(labelSize))
            look.tracking = CGFloat(style.tracking?.value ?? 0)
            look.customized = !style.isEmpty
            return look
        }
        var buttons: [PadRole: BoothButtonLook] = [:]
        for role in PadRole.allCases {
            buttons[role] = button(styles.controlStyle(.button, role: role))
        }
        buttonLooks = buttons
        var globalSurfaces: [SurfaceRole: BoothSurfaceLook] = [:]
        for role in SurfaceRole.allCases {
            globalSurfaces[role] = surface(role, styles.surfaceStyle(role))
        }
        surfaceLooks = globalSurfaces
        var knobs: [KnobRole: BoothKnobLook] = [:]
        for role in KnobRole.allCases { knobs[role] = knob(styles.knobStyle(role)) }
        knobLooks = knobs
        var faders: [FaderRole: BoothFaderLook] = [:]
        for role in FaderRole.allCases { faders[role] = fader(styles.faderStyle(role)) }
        faderLooks = faders
        var meters: [MeterRole: BoothMeterLook] = [:]
        for role in MeterRole.allCases { meters[role] = meter(styles.meterStyle(role)) }
        meterLooks = meters
        platterLooks = platter(styles.platterStyle())
        var waves: [WaveformRole: BoothWaveformLook] = [:]
        for role in WaveformRole.allCases { waves[role] = waveform(styles.waveformStyle(role)) }
        waveformLooks = waves
        var displays: [DisplayRole: BoothDisplayLook] = [:]
        for role in DisplayRole.allCases { displays[role] = display(styles.displayStyle(role)) }
        displayLooks = displays
        displayGroundLook = display(styles.displayStyle())
        typographyLook = typography(styles.typographyStyle())
        var zoneButtons: [BoothZone: [PadRole: BoothButtonLook]] = [:]
        var zoneSurfaces: [BoothZone: [SurfaceRole: BoothSurfaceLook]] = [:]
        var zoneKnobs: [BoothZone: [KnobRole: BoothKnobLook]] = [:]
        var zoneFaders: [BoothZone: [FaderRole: BoothFaderLook]] = [:]
        var zoneMeters: [BoothZone: [MeterRole: BoothMeterLook]] = [:]
        var zonePlatters: [BoothZone: BoothPlatterLook] = [:]
        var zoneWaves: [BoothZone: [WaveformRole: BoothWaveformLook]] = [:]
        var zoneDisplays: [BoothZone: [DisplayRole: BoothDisplayLook]] = [:]
        var zoneDisplayGrounds: [BoothZone: BoothDisplayLook] = [:]
        var zoneTypographies: [BoothZone: BoothTypographyLook] = [:]
        for zone in BoothZone.allCases {
            var roles: [PadRole: BoothButtonLook] = [:]
            for role in PadRole.allCases {
                roles[role] = button(styles.controlStyle(.button, role: role, zone: zone))
            }
            zoneButtons[zone] = roles
            var surfaces: [SurfaceRole: BoothSurfaceLook] = [:]
            for role in SurfaceRole.allCases {
                surfaces[role] = surface(role, styles.surfaceStyle(role, zone: zone))
            }
            zoneSurfaces[zone] = surfaces
            var zoneKnobRoles: [KnobRole: BoothKnobLook] = [:]
            for role in KnobRole.allCases {
                zoneKnobRoles[role] = knob(styles.knobStyle(role, zone: zone))
            }
            zoneKnobs[zone] = zoneKnobRoles
            var zoneFaderRoles: [FaderRole: BoothFaderLook] = [:]
            for role in FaderRole.allCases {
                zoneFaderRoles[role] = fader(styles.faderStyle(role, zone: zone))
            }
            zoneFaders[zone] = zoneFaderRoles
            var zoneMeterRoles: [MeterRole: BoothMeterLook] = [:]
            for role in MeterRole.allCases {
                zoneMeterRoles[role] = meter(styles.meterStyle(role, zone: zone))
            }
            zoneMeters[zone] = zoneMeterRoles
            zonePlatters[zone] = platter(styles.platterStyle(zone: zone))
            var waveRoles: [WaveformRole: BoothWaveformLook] = [:]
            for role in WaveformRole.allCases {
                waveRoles[role] = waveform(styles.waveformStyle(role, zone: zone))
            }
            zoneWaves[zone] = waveRoles
            var displayRoles: [DisplayRole: BoothDisplayLook] = [:]
            for role in DisplayRole.allCases {
                displayRoles[role] = display(styles.displayStyle(role, zone: zone))
            }
            zoneDisplays[zone] = displayRoles
            zoneDisplayGrounds[zone] = display(styles.displayStyle(zone: zone))
            zoneTypographies[zone] = typography(styles.typographyStyle(zone: zone))
        }
        zoneButtonLooks = zoneButtons
        zoneSurfaceLooks = zoneSurfaces
        zoneKnobLooks = zoneKnobs
        zoneFaderLooks = zoneFaders
        zoneMeterLooks = zoneMeters
        zonePlatterLooks = zonePlatters
        zoneWaveformLooks = zoneWaves
        zoneDisplayLooks = zoneDisplays
        zoneDisplayGroundLooks = zoneDisplayGrounds
        zoneTypographyLooks = zoneTypographies
        libraryLook = library(styles.libraryStyle(zone: .library))
    }

    /// The colour a resolved paint stands for. `deck` is the deck of the control or surface;
    /// `tint` is the control's own tint when it has one. `@deck` prefers the tint, then the deck,
    /// then the accent.
    func colour(_ paint: SkinPaint, deck: Int?, tint own: Color? = nil) -> Color {
        switch paint {
        case .colour(let colour): return colour.boothColor
        case .token(let token):
            switch token {
            case "@deck": return own ?? deck.map { tint($0) } ?? accent
            case "@deck_a": return deckA
            case "@deck_b": return deckB
            case "@accent": return accent
            case "@text": return text
            case "@dim": return dim
            case "@screen_text": return screenText
            case "@edge": return edge
            default: return accent
            }
        }
    }

    /// The colour of a resolved surface paint, nil when the surface draws no border.
    func colour(_ paint: BoothPaint, deck: Int?) -> Color? {
        switch paint {
        case .edge: return edge
        case .none: return nil
        case .paint(let paint): return colour(paint, deck: deck)
        }
    }

    /// The one place a `SkinFill` becomes the gradient SwiftUI draws. `0` degrees goes from left
    /// to right, `90` from top to bottom; the two-colour list is the top-to-bottom case.
    func style(_ fill: SkinFill, deck: Int?, tint own: Color? = nil) -> AnyShapeStyle {
        switch fill {
        case .paint(let paint):
            return AnyShapeStyle(colour(paint, deck: deck, tint: own))
        case .gradient(_, _), .stops(_, _):
            return AnyShapeStyle(linearGradient(fill, deck: deck, tint: own))
        }
    }

    private func linearGradient(_ fill: SkinFill, deck: Int?, tint own: Color?) -> LinearGradient {
        let stops = fill.gradientStops.map {
            Gradient.Stop(color: colour($0.paint, deck: deck, tint: own), location: $0.position)
        }
        let points = Self.gradientPoints(fill.angle)
        return LinearGradient(gradient: Gradient(stops: stops), startPoint: points.0, endPoint: points.1)
    }

    /// The two unit points of a gradient along `angle`, centred in the frame.
    private static func gradientPoints(_ angle: Double) -> (UnitPoint, UnitPoint) {
        let radians = angle * .pi / 180
        let x = CGFloat(cos(radians) / 2), y = CGFloat(sin(radians) / 2)
        return (UnitPoint(x: 0.5 - x, y: 0.5 - y), UnitPoint(x: 0.5 + x, y: 0.5 + y))
    }

    /// A paint as a `Canvas` shading.
    func shading(_ paint: SkinPaint, deck: Int?, tint own: Color? = nil) -> GraphicsContext.Shading {
        .color(colour(paint, deck: deck, tint: own))
    }

    /// A V2 fill as a `Canvas` shading: a colour, or a gradient along its angle (a `Canvas` has no
    /// unit points: the gradient is given in the drawing's own space).
    func shading(_ fill: SkinFill, in rect: CGRect, deck: Int?, tint own: Color? = nil) -> GraphicsContext.Shading {
        switch fill {
        case .paint(let paint):
            return .color(colour(paint, deck: deck, tint: own))
        case .gradient(_, _), .stops(_, _):
            let stops = fill.gradientStops.map {
                Gradient.Stop(color: colour($0.paint, deck: deck, tint: own), location: $0.position)
            }
            let radians = fill.angle * .pi / 180
            let dx = CGFloat(cos(radians)), dy = CGFloat(sin(radians))
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            let reach = max(abs(dx) * rect.width, abs(dy) * rect.height) / 2
            return .linearGradient(Gradient(stops: stops),
                                   startPoint: CGPoint(x: centre.x - dx * reach, y: centre.y - dy * reach),
                                   endPoint: CGPoint(x: centre.x + dx * reach, y: centre.y + dy * reach))
        }
    }

    func tint(_ deck: Int) -> Color { deck == 0 ? deckA : deckB }
    /// The corner of a button: the one the file names, or the one that follows the corner of the skin.
    var padCorner: CGFloat { buttonCorner ?? min(8, corner / 2 + 3) }
    /// The rows of a deck, transport always there, last when the file left it out.
    var orderedDeckRows: [BoothDeckRow] {
        var rows = deckOrder ?? BoothDeckRow.allCases
        if !rows.contains(.transport) { rows.append(.transport) }
        return rows
    }
    /// Whether the file asks for another order, or hides a row: the deck is then drawn row by row.
    var hasOwnDeckOrder: Bool {
        guard let deckOrder else { return false }
        return deckOrder != BoothDeckRow.allCases
    }
    /// Its name, in the language of the app. A supplied file keeps its translated name while the
    /// name it was given at install is unchanged.
    var title: String {
        switch name {
        case "Night club": return L("Night club")
        case "Brushed steel": return L("Brushed steel")
        case "Walnut & brass": return L("Walnut & brass")
        case "Neon": return L("Neon")
        case "Sorbet": return L("Sorbet")
        case "Terminal": return L("Terminal")
        case "Hi-Fi 1985": return L("Hi-Fi 1985")
        case "Grand Prix": return L("Grand Prix")
        case "Nordic": return L("Nordic")
        case "Cargo": return L("Cargo")
        case "Verre": return L("Verre")
        case "Industrial": return L("Industrial")
        case "MP3 1999": return L("MP3 1999")
        case "Studio Pro": return L("Studio Pro")
        default: return name
        }
    }
    /// The ground of a list set in a plate.
    var well: Color { scheme == .dark ? screen.opacity(0.55) : Color.black.opacity(0.06) }

    /// The skins drawn in code, in the order of the Look page. The three others — Neon, Sorbet and
    /// Terminal — are files in `Skins/` at the root of the repository, installed in the user's folder.
    static let all: [BoothSkin] = [night, steel, studio]
    static func named(_ id: String) -> BoothSkin { all.first { $0.id == id } ?? night }

    /// Dark graphite, cold lights: the booth of a club at night.
    static let night: BoothSkin = {
        var skin = BoothSkin(
        id: "night", name: "Night club",
        backdrop: [Color(red: 0.05, green: 0.06, blue: 0.09), Color(red: 0.02, green: 0.02, blue: 0.04)],
        plate: [Color(red: 0.13, green: 0.14, blue: 0.18), Color(red: 0.08, green: 0.09, blue: 0.12)],
        edge: Color.white.opacity(0.09), text: Color(white: 0.94), dim: Color(white: 0.55),
        deckA: Color(red: 0.16, green: 0.78, blue: 0.95), deckB: Color(red: 0.98, green: 0.36, blue: 0.62), accent: Color(red: 0.99, green: 0.76, blue: 0.22),
        knob: [Color(white: 0.30), Color(white: 0.10)], knobMark: .white, cap: [Color(white: 0.85), Color(white: 0.45)],
        slot: Color.black.opacity(0.6), buttonFace: Color(white: 0.17), screen: Color(red: 0.03, green: 0.04, blue: 0.06), screenText: Color(white: 0.95),
        disc: [Color(white: 0.09), Color(white: 0.02)], groove: Color.white.opacity(0.07), metal: [Color(white: 0.55), Color(white: 0.20)],
        waveLow: Color(red: 0.20, green: 0.45, blue: 1.0), waveMid: Color(red: 1.0, green: 0.62, blue: 0.20), waveHigh: Color(white: 0.96), glow: 0.7)
        skin.resolveLooks()
        return skin
    }()

    /// Brushed metal in daylight, black knobs, orange lamps.
    static let steel: BoothSkin = {
        var skin = BoothSkin(
        id: "steel", name: "Brushed steel",
        backdrop: [Color(white: 0.78), Color(white: 0.62)],
        plate: [Color(white: 0.90), Color(white: 0.78)],
        edge: Color.black.opacity(0.18), corner: 8, text: Color(white: 0.12), dim: Color(white: 0.40),
        deckA: Color(red: 0.95, green: 0.45, blue: 0.10), deckB: Color(red: 0.10, green: 0.45, blue: 0.85), accent: Color(red: 0.05, green: 0.50, blue: 0.46),
        knob: [Color(white: 0.22), Color(white: 0.05)], knobMark: Color(white: 0.95), cap: [Color(white: 0.18), Color(white: 0.02)],
        slot: Color.black.opacity(0.55), buttonFace: Color(white: 0.84), screen: Color(red: 0.10, green: 0.11, blue: 0.10), screenText: Color(red: 1.0, green: 0.70, blue: 0.25),
        disc: [Color(white: 0.10), Color(white: 0.03)], groove: Color.white.opacity(0.08), metal: [Color(white: 0.96), Color(white: 0.55)],
        waveLow: Color(red: 0.85, green: 0.30, blue: 0.05), waveMid: Color(red: 0.98, green: 0.60, blue: 0.15), waveHigh: Color(red: 1.0, green: 0.90, blue: 0.70),
        glow: 0.25, screws: true, scheme: .light)
        skin.resolveLooks()
        return skin
    }()

    /// Walnut, brass and amber lamps: a studio of the seventies.
    static let studio: BoothSkin = {
        var skin = BoothSkin(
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
        skin.resolveLooks()
        return skin
    }()

}

extension SkinColor {
    /// The colour as SwiftUI draws it.
    var boothColor: Color { Color(red: red, green: green, blue: blue, opacity: alpha) }
}

extension SkinFile.FontDesign {
    var design: Font.Design {
        switch self {
        case .standard: return .default
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        case .serif: return .serif
        }
    }
}

extension SkinFile.Scheme {
    var colorScheme: ColorScheme { self == .dark ? .dark : .light }
}

extension BoothSkin {
    /// The skin a file asks for: its base, with every field the file names changed and the others
    /// left as the base draws them.
    init(id: String, name: String, file: SkinFile, basedOn base: BoothSkin) {
        self = base
        self.id = id
        self.name = name
        if let value = file.backdrop, value.count == 2 { backdrop = value.map(\.boothColor) }
        if let value = file.plate, value.count == 2 { plate = value.map(\.boothColor) }
        if let value = file.edge { edge = value.boothColor }
        if let value = file.corner { corner = CGFloat(value) }
        if let value = file.text { text = value.boothColor }
        if let value = file.dim { dim = value.boothColor }
        if let value = file.deckA { deckA = value.boothColor }
        if let value = file.deckB { deckB = value.boothColor }
        if let value = file.accent { accent = value.boothColor }
        if let value = file.knob, value.count == 2 { knob = value.map(\.boothColor) }
        if let value = file.knobMark { knobMark = value.boothColor }
        if let value = file.cap, value.count == 2 { cap = value.map(\.boothColor) }
        if let value = file.slot { slot = value.boothColor }
        if let value = file.buttonFace { buttonFace = value.boothColor }
        if let value = file.screen { screen = value.boothColor }
        if let value = file.screenText { screenText = value.boothColor }
        if let value = file.disc, value.count == 2 { disc = value.map(\.boothColor) }
        if let value = file.groove { groove = value.boothColor }
        if let value = file.metal, value.count == 2 { metal = value.map(\.boothColor) }
        if let value = file.waveLow { waveLow = value.boothColor }
        if let value = file.waveMid { waveMid = value.boothColor }
        if let value = file.waveHigh { waveHigh = value.boothColor }
        if let value = file.font { design = value.design }
        if let value = file.glow { glow = value }
        if let value = file.screws { screws = value }
        if let value = file.scheme { scheme = value.colorScheme }

        if let value = file.buttonStyle { buttonStyle = value }
        if let value = file.buttonCorner { buttonCorner = CGFloat(value) }
        if let value = file.knobStyle { knobStyle = value }
        if let value = file.faderStyle { faderStyle = value }
        if let value = file.platterStyle { platterStyle = value }
        if let value = file.controlScale { controlScale = CGFloat(value) }
        if let value = file.labelSize { labelSize = CGFloat(value) }

        if let layout = file.layout {
            if let value = layout.mixer { mixerPlacement = value }
            if let value = layout.waves { wavesPlacement = value }
            if let value = layout.platter { platterPlacement = value }
            if let value = layout.deckOrder { deckOrder = value }
            if let value = layout.lower { lowerPlacement = value }
            if let value = layout.gap { gapScale = CGFloat(value) }
            if let value = layout.waveHeight { waveScale = CGFloat(value) }
            if let value = layout.platterScale { platterScale = CGFloat(value) }
            if let value = layout.libraryFraction { libraryFraction = CGFloat(value) }
        }
        if let value = file.metadata { metadata = value.merged(over: metadata ?? SkinFile.Metadata()) }
        // Each file was normalised when it was read; the styles merge field by field, and the
        // cascade of Core is applied once for every zone and every role.
        styles = file.styles.merged(over: base.styles)
        if let family = styles.typography?.value?.family?.value { design = family.design }
        usesV2 = base.usesV2 || file.hasV2Styles
        resolveLooks()
    }
}

private struct BoothSkinKey: EnvironmentKey { static let defaultValue = BoothSkin.night }
private struct BoothZoneKey: EnvironmentKey { static let defaultValue: BoothZone? = nil }
private struct BoothZoneDeckKey: EnvironmentKey { static let defaultValue: Int? = nil }
private struct BoothGapKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
private struct BoothPlatterScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var boothSkin: BoothSkin {
        get { self[BoothSkinKey.self] }
        set { self[BoothSkinKey.self] = newValue }
    }
    /// The zone of the booth a control is in. Set once on the container of each zone; nil in the
    /// windows of the booth, which are dressed by the global styles alone.
    var boothZone: BoothZone? {
        get { self[BoothZoneKey.self] }
        set { self[BoothZoneKey.self] = newValue }
    }
    /// The deck of the zone, where it applies: 0 for A, 1 for B.
    var boothZoneDeck: Int? {
        get { self[BoothZoneDeckKey.self] }
        set { self[BoothZoneDeckKey.self] = newValue }
    }
    /// The gaps between the plates and the controls of a row, as the plan could afford them.
    var boothGap: CGFloat {
        get { self[BoothGapKey.self] }
        set { self[BoothGapKey.self] = newValue }
    }
    /// The scale of the records, as the plan could afford it.
    var boothPlatterScale: CGFloat {
        get { self[BoothPlatterScaleKey.self] }
        set { self[BoothPlatterScaleKey.self] = newValue }
    }
}

// MARK: - Shapes and textures

/// The one shape of a surface or a button: a continuous rounded rectangle, a rectangle, four cut
/// corners, a capsule, or the circle of a button. A decorative shape never changes what is clicked.
struct SkinShape: InsettableShape {
    enum Kind { case rounded, rectangle, chamfered, capsule, circle }
    var kind: Kind
    var corner: CGFloat = 0
    var chamfer: CGFloat = 0
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        guard box.width > 0, box.height > 0 else { return Path() }
        switch kind {
        case .rounded:
            return Path(roundedRect: box, cornerRadius: max(0, corner - inset), style: .continuous)
        case .rectangle:
            return Path(box)
        case .capsule:
            return Path(roundedRect: box, cornerRadius: min(box.width, box.height) / 2, style: .continuous)
        case .circle:
            let side = max(0, min(rect.width, rect.height) - inset * 2)
            return Path(ellipseIn: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2,
                                          width: side, height: side))
        case .chamfered:
            let cut = min(max(0, chamfer - inset), box.width / 4, box.height / 4)
            var path = Path()
            path.move(to: CGPoint(x: box.minX + cut, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX - cut, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.minY + cut))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - cut))
            path.addLine(to: CGPoint(x: box.maxX - cut, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX + cut, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY - cut))
            path.addLine(to: CGPoint(x: box.minX, y: box.minY + cut))
            path.closeSubpath()
            return path
        }
    }

    func inset(by amount: CGFloat) -> SkinShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

extension SurfaceShape {
    var skinKind: SkinShape.Kind {
        switch self {
        case .rounded: return .rounded
        case .rectangle: return .rectangle
        case .chamfered: return .chamfered
        }
    }
}

extension ButtonShape {
    var skinKind: SkinShape.Kind {
        switch self {
        case .rounded: return .rounded
        case .rectangle: return .rectangle
        case .capsule: return .capsule
        case .chamfered: return .chamfered
        case .circle: return .circle
        }
    }
}

extension FaderCapShape {
    var skinKind: SkinShape.Kind {
        switch self {
        case .rounded: return .rounded
        case .rectangle: return .rectangle
        case .chamfered: return .chamfered
        }
    }
}

/// The small tiles of a texture, rendered once per kind, scale, angle, colour and backing scale,
/// kept in the bounded cache of Core (32 tiles, 16 MiB of pixel data, least recently used first)
/// and emptied when the chosen skin changes.
@MainActor
final class BoothTextureCache {
    static let shared = BoothTextureCache()

    private struct Key: Hashable {
        let texture: String
        let scale: Double
        let angle: Double
        let colour: Color
        let backing: Double
    }

    private let tiles = TextureTileCache<Key, CGImage>()

    /// The two figures a test may read: tiles held, and bytes of pixel data.
    var count: Int { tiles.count }
    var byteCount: Int { tiles.byteCount }

    func image(_ texture: SurfaceTexture, scale: CGFloat, angle: CGFloat, colour: Color,
               backing: CGFloat) -> CGImage? {
        guard texture != .none else { return nil }
        let key = Key(texture: texture.rawValue, scale: Double(scale), angle: Double(angle),
                      colour: colour, backing: Double(backing))
        return tiles.value(for: key) {
            guard let tile = Self.render(texture, scale: scale, angle: angle, colour: colour,
                                         backing: max(1, backing)) else { return nil }
            return (tile, tile.bytesPerRow * tile.height)
        }
    }

    func clear() { tiles.removeAll() }

    /// A fixed seed, so that a texture is the same on every launch.
    private struct Seeded {
        var state: UInt64
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 53)
        }
    }

    private static func render(_ texture: SurfaceTexture, scale: CGFloat, angle: CGFloat,
                               colour: Color, backing: CGFloat) -> CGImage? {
        let scale = min(3, max(0.5, scale))
        let points: CGSize
        switch texture {
        case .none: return nil
        case .grain: points = CGSize(width: 64, height: 64)
        case .brushed: points = CGSize(width: 128, height: 64)
        case .carbon: points = CGSize(width: min(128, 8 * scale), height: min(128, 8 * scale))
        case .grid: points = CGSize(width: min(128, 8 * scale), height: min(128, 8 * scale))
        case .scanlines: points = CGSize(width: 16, height: min(128, 3 * scale))
        }
        let width = max(1, Int((points.width * backing).rounded()))
        let height = max(1, Int((points.height * backing).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: backing, y: backing)
        context.setShouldAntialias(false)
        let rgb = NSColor(colour).usingColorSpace(.sRGB) ?? .white
        let red = rgb.redComponent, green = rgb.greenComponent, blue = rgb.blueComponent
        func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ alpha: Double) {
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
            context.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        // Rotated inside the tile; patterns are drawn beyond the edges so no corner is left bare.
        let radians = Double(angle) * .pi / 180
        context.translateBy(x: points.width / 2, y: points.height / 2)
        context.rotate(by: radians)
        context.translateBy(x: -points.width / 2, y: -points.height / 2)
        let cover = max(points.width, points.height)
        var random = Seeded(state: 0x5EED_1985)
        switch texture {
        case .none:
            break
        case .grain:
            for y in stride(from: -cover, to: points.height + cover, by: 1) {
                for x in stride(from: -cover, to: points.width + cover, by: 1) {
                    fill(x, y, 1, 1, 0.04 + random.next() * 0.36)
                }
            }
        case .brushed:
            let thick = max(1, scale)
            for y in stride(from: -cover, to: points.height + cover, by: thick) {
                fill(-cover, y, points.width + cover * 2, thick, 0.03 + random.next() * 0.22)
            }
            for _ in 0..<24 {
                fill(-cover, (random.next() * (points.height + cover * 2) - cover).rounded(),
                     points.width + cover * 2, 1, 0.18 + random.next() * 0.22)
            }
        case .carbon:
            let side = points.width
            for offset in stride(from: -side, to: side * 2, by: max(2, scale * 2)) {
                context.setStrokeColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 0.20))
                context.setLineWidth(max(1, scale))
                context.move(to: CGPoint(x: offset, y: -cover))
                context.addLine(to: CGPoint(x: offset + side + cover, y: side + cover))
                context.strokePath()
                context.move(to: CGPoint(x: offset + side + cover, y: -cover))
                context.addLine(to: CGPoint(x: offset, y: side + cover))
                context.strokePath()
            }
        case .grid:
            let step = max(1, 8 * scale)
            for x in stride(from: -cover, to: points.width + cover, by: step) {
                fill(x, -cover, max(1, scale), points.height + cover * 2, 0.5)
            }
            for y in stride(from: -cover, to: points.height + cover, by: step) {
                fill(-cover, y, points.width + cover * 2, max(1, scale), 0.5)
            }
        case .scanlines:
            let step = max(1, 3 * scale)
            for y in stride(from: -cover, to: points.height + cover, by: step) {
                fill(-cover, y, points.width + cover * 2, max(1, scale), 0.5)
            }
        }
        return context.makeImage()
    }
}

/// A texture of a surface, repeated from one small tile, behind the content and clipped to the shape.
struct BoothTexture: View {
    @Environment(\.displayScale) private var displayScale
    let texture: SurfaceTexture
    let scale: CGFloat
    let angle: CGFloat
    let colour: Color
    let opacity: CGFloat

    var body: some View {
        if let image = BoothTextureCache.shared.image(texture, scale: scale, angle: angle,
                                                     colour: colour, backing: displayScale) {
            Image(decorative: image, scale: displayScale)
                .resizable(resizingMode: .tile)
                .opacity(opacity)
                .allowsHitTesting(false)
        }
    }
}

/// The fill, border, inner border, relief and texture of a surface: the one drawing of a plate and
/// of a screen, whatever its shape.
struct BoothSurfaceBackground: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothZoneDeck) private var deck
    let shape: SkinShape
    let look: BoothSurfaceLook
    let fill: AnyShapeStyle

    var body: some View {
        let textureColour = look.textureColor.map { skin.colour($0, deck: deck) }
            ?? (skin.scheme == .dark ? Color.white : Color.black)
        ZStack {
            shape.fill(fill)
            if look.texture != .none {
                BoothTexture(texture: look.texture, scale: look.textureScale, angle: look.textureAngle,
                             colour: textureColour, opacity: look.textureOpacity)
                    .clipShape(shape)
            }
            if look.innerBorderWidth > 0, let colour = skin.colour(look.innerBorderColor, deck: deck) {
                shape.inset(by: look.borderWidth).strokeBorder(colour, lineWidth: look.innerBorderWidth)
            }
            if look.relief > 0 {
                shape.inset(by: max(1, look.borderWidth))
                    .stroke(LinearGradient(colors: [.white.opacity(Double(look.relief) * 0.22), .clear,
                                                    .black.opacity(Double(look.relief) * 0.32)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            if look.borderWidth > 0, let colour = skin.colour(look.borderColor, deck: deck) {
                shape.strokeBorder(colour, lineWidth: look.borderWidth)
            }
        }
    }
}

/// The four screws of a plate, kept on any shape.
private struct BoothScrews: View {
    @Environment(\.boothSkin) private var skin

    var body: some View {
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

/// The screen of a deck: the new surface when the skin says anything about it, the drawing of
/// version 059 exactly when it does not.
struct BoothScreenSurface: ViewModifier {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var deck
    /// The corner the screen had before this lot, kept when the skin leaves the screen alone.
    var radius: CGFloat
    var border = true
    /// Whether the content is clipped to the screen, as each screen was drawn before this lot.
    var clip = true
    /// The display family of the deck display; nil for the wells of the waveforms.
    var display: BoothDisplayLook?

    func body(content: Content) -> some View {
        let look = skin.surfaceLook(.screen, zone: zone)
        let display = self.display
        if skin.usesV2, look.customized || display?.customized == true {
            let shape = SkinShape(kind: look.shape.skinKind, corner: look.corner ?? radius,
                                  chamfer: look.chamfer)
            // The family of `displays` may replace the ground and the edge of the screen.
            let screenLook: BoothSurfaceLook = {
                var copy = look
                if let background = display?.background { copy.fill = background }
                if let borderColor = display?.borderColor { copy.borderColor = .paint(borderColor) }
                // Today's screen border is 1 on the deck display and the scrolling well, none on
                // the overview; a screen that names no width keeps its own.
                copy.borderWidth = look.borderWidthSet ? look.borderWidth : (border ? 1 : 0)
                return copy
            }()
            let fill = screenLook.fill.map { skin.style($0, deck: deck) } ?? AnyShapeStyle(skin.screen)
            content
                .background {
                    ZStack {
                        BoothSurfaceBackground(shape: shape, look: screenLook, fill: fill)
                        BoothDisplayGround(shape: shape, look: display,
                                           borderWidth: screenLook.borderWidth)
                    }
                }
                .clipShape(shape)
                .overlay {
                    if screenLook.borderWidth > 0 {
                        shape.strokeBorder(skin.colour(screenLook.borderColor, deck: deck) ?? skin.edge,
                                           lineWidth: screenLook.borderWidth)
                    }
                }
        } else if clip {
            // Version 1 verbatim: the scrolling waveform well.
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content
                .background(skin.screen)
                .clipShape(shape)
                .overlay { shape.strokeBorder(skin.edge, lineWidth: 1) }
        } else if border {
            // Version 1 verbatim: the deck display behind title and time.
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content
                .background(skin.screen, in: shape)
                .overlay { shape.strokeBorder(skin.edge) }
        } else {
            // Version 1 verbatim: the overview well, which has no border.
            content.background(skin.screen, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

/// The ground of a display: its inset, LCD or CRT look and its static scan lines, drawn behind the
/// text from the small tiles of lot 1 and its cache.
private struct BoothDisplayGround: View {
    @Environment(\.boothSkin) private var skin
    let shape: SkinShape
    let look: BoothDisplayLook?
    let borderWidth: CGFloat

    var body: some View {
        if let look, look.customized {
            ZStack {
                switch look.kind {
                case .flat:
                    EmptyView()
                case .inset:
                    shape.inset(by: max(1, borderWidth))
                        .fill(LinearGradient(colors: [.black.opacity(0.45), .clear],
                                             startPoint: .top, endPoint: .bottom))
                case .lcd:
                    // A matt ground: no relief, a thin frame and no glow.
                    shape.inset(by: max(1, borderWidth) + 1)
                        .strokeBorder(skin.screenText.opacity(0.12), lineWidth: 1)
                case .crt:
                    shape.fill(Color.black.opacity(0.22))
                }
                if look.scanlineOpacity > 0 {
                    BoothTexture(texture: .scanlines, scale: 1, angle: 0,
                                 colour: .black, opacity: look.scanlineOpacity)
                        .clipShape(shape)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private extension View {
    /// `clipShape`, only when the screen had it before this lot.
    @ViewBuilder
    func clipShape<S: Shape>(_ shape: S, when clip: Bool) -> some View {
        if clip { self.clipShape(shape) } else { self }
    }
}

extension View {
    /// Draws the screen surface of the skin around this view.
    func boothScreen(radius: CGFloat, border: Bool = true, clip: Bool = true,
                     display: BoothDisplayLook? = nil) -> some View {
        modifier(BoothScreenSurface(radius: radius, border: border, clip: clip, display: display))
    }
}

/// A plate of the booth: what a deck or the mixer is set in.
struct BoothPlate: ViewModifier {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var deck
    var padding: CGFloat = 10

    func body(content: Content) -> some View {
        if !skin.usesV2 {
            // Version 1 verbatim: a skin that writes no V2 field draws exactly as before.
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
        } else {
            let look = skin.surfaceLook(.panel, zone: zone)
            let shape = SkinShape(kind: look.shape.skinKind, corner: look.corner ?? skin.corner,
                                  chamfer: look.chamfer)
            let fill = look.fill.map { skin.style($0, deck: deck) }
                ?? AnyShapeStyle(LinearGradient(colors: skin.plate, startPoint: .top, endPoint: .bottom))
            let shadowColour: Color = look.shadow == .none ? .clear
                : .black.opacity(skin.scheme == .dark ? (look.shadow == .hard ? 0.7 : 0.5) : 0.18)
            content
                .padding(padding)
                .background {
                    ZStack {
                        BoothSurfaceBackground(shape: shape, look: look, fill: fill)
                        if skin.screws { BoothScrews() }
                    }
                    .shadow(color: shadowColour, radius: look.shadow == .soft ? 8 : 0, y: look.shadow == .hard ? 3 : 4)
                }
        }
    }
}

/// A small label under a control.
struct BoothLabel: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothZone) private var zone
    let text: String
    var tint: Color?

    var body: some View {
        let look = skin.typography(zone: zone)
        if look.customized {
            Text(text)
                .font(.system(size: 11 * k * look.labelScale,
                              weight: look.labelWeight?.weight ?? .semibold,
                              design: look.family?.design ?? skin.design))
                .tracking(look.tracking)
                .foregroundStyle(tint ?? skin.dim).lineLimit(1).minimumScaleFactor(0.75)
        } else {
            Text(text).font(.system(size: 11 * k * skin.labelSize, weight: .semibold, design: skin.design))
                .foregroundStyle(tint ?? skin.dim).lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// Seven-segment digits drawn as vector paths, with the colon, the point and the minus sign. One
/// character takes 0.6 × the height, so a display does not jump when the time changes; anything
/// else falls back to the monospaced system font. It carries the same label as the text it replaces.
struct DigitalText: View {
    let text: String
    let height: CGFloat
    let color: Color
    let inactive: Color

    var body: some View {
        Canvas { context, size in
            let count = max(1, text.count)
            let cell = size.width / CGFloat(count)
            for (index, glyph) in DigitalDigits.glyphs(of: text).enumerated() {
                draw(glyph, in: CGRect(x: CGFloat(index) * cell, y: 0, width: cell, height: size.height),
                     context: &context)
            }
        }
        .frame(width: CGFloat(max(1, text.count)) * height * 0.6, height: height)
        .accessibilityLabel(Text(text))
    }

    private func draw(_ glyph: DigitalGlyph, in box: CGRect, context: inout GraphicsContext) {
        var canvas = context
        let thickness = max(1, box.height * 0.09)
        let half = thickness / 2
        let left = box.minX + box.width * 0.18
        let right = box.maxX - box.width * 0.18
        let top = box.minY + box.height * 0.08
        let middle = box.midY
        let bottom = box.maxY - box.height * 0.08

        func stroke(_ from: CGPoint, _ to: CGPoint, _ colour: Color) {
            canvas.stroke(Path { $0.move(to: from); $0.addLine(to: to) },
                          with: .color(colour),
                          style: StrokeStyle(lineWidth: thickness, lineCap: .round))
        }
        func lamps(_ segments: [SevenSegment], _ colour: Color) {
            let x0 = left + half, x1 = right - half
            let y0 = top + half, y2 = bottom - half
            for segment in segments {
                switch segment {
                case .a: stroke(CGPoint(x: x0, y: top), CGPoint(x: x1, y: top), colour)
                case .g: stroke(CGPoint(x: x0, y: middle), CGPoint(x: x1, y: middle), colour)
                case .d: stroke(CGPoint(x: x0, y: bottom), CGPoint(x: x1, y: bottom), colour)
                case .f: stroke(CGPoint(x: left, y: y0), CGPoint(x: left, y: middle), colour)
                case .b: stroke(CGPoint(x: right, y: y0), CGPoint(x: right, y: middle), colour)
                case .e: stroke(CGPoint(x: left, y: middle), CGPoint(x: left, y: y2), colour)
                case .c: stroke(CGPoint(x: right, y: middle), CGPoint(x: right, y: y2), colour)
                }
            }
        }

        switch glyph {
        case .segments(let lit):
            lamps(SevenSegment.allCases, inactive)
            lamps(lit, color)
        case .colon:
            let dot = max(1, thickness * 0.7)
            for y in [box.minY + box.height * 0.32, box.minY + box.height * 0.68] {
                canvas.fill(Path(ellipseIn: CGRect(x: box.midX - dot, y: y - dot,
                                                   width: dot * 2, height: dot * 2)),
                            with: .color(color))
            }
        case .point:
            let dot = max(1, thickness * 0.7)
            canvas.fill(Path(ellipseIn: CGRect(x: box.midX - dot, y: bottom - dot * 1.5,
                                               width: dot * 2, height: dot * 2)),
                        with: .color(color))
        case .minus:
            stroke(CGPoint(x: left, y: middle), CGPoint(x: right, y: middle), color)
        case .fallback(let character):
            canvas.draw(Text(String(character))
                .font(.system(size: box.height * 0.72, weight: .semibold, design: .monospaced))
                .foregroundColor(color),
                at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
        context = canvas
    }
}

// MARK: - Sizes

private struct BoothScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    /// How large the booth is drawn: every measure of its layout is multiplied by it, so that what
    /// is clicked grows with what is seen.
    /// True in a window too narrow for every column of the lower part at its full width.
    var boothNarrow: Bool {
        get { self[BoothNarrowKey.self] }
        set { self[BoothNarrowKey.self] = newValue }
    }
    var boothScale: CGFloat {
        get { self[BoothScaleKey.self] }
        set { self[BoothScaleKey.self] = newValue }
    }
}

// MARK: - Hints

/// What a control is for, said under the pointer.
struct HintText: Equatable {
    var title: String
    var what: String
    var how = ""
    var key = ""
}

/// The one hint on screen: kept apart from the booth so that showing it redraws nothing else.
private struct BoothNarrowKey: EnvironmentKey { static let defaultValue = false }

@MainActor
final class HintCenter: ObservableObject {
    static let shared = HintCenter()
    @Published var shown: (text: HintText, frame: CGRect)?
    private var ticket = 0
    /// What the pointer rests on while hints are off: Option, pressed then, shows it.
    private var resting: (text: HintText, frame: @MainActor () -> CGRect, ticket: Int)?
    private var watch: Any?
    private var byOption = false

    private init() {
        watch = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let held = event.modifierFlags.contains(.option)
            Task { @MainActor in
                // Shown by Option alone, it goes when Option is let go.
                if let self, !held, self.byOption { self.byOption = false; if self.shown != nil { self.shown = nil } }
                guard let self, held, let resting = self.resting, resting.ticket == self.ticket, self.shown == nil, NSEvent.pressedMouseButtons == 0 else { return }
                let place = resting.frame()
                if place.width > 0 { self.shown = (resting.text, place); self.byOption = true }
            }
            return event
        }
    }

    /// `frame` is asked when the hint shows, not when the pointer comes in: the control may not be laid out yet.
    func enter(_ text: HintText, always: Bool, frame: @escaping @MainActor () -> CGRect) {
        ticket += 1
        let mine = ticket
        resting = always ? nil : (text, frame, mine)
        if shown != nil { shown = nil }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            // Turned off, hints still come with Option held.
            guard mine == self.ticket, always || NSEvent.modifierFlags.contains(.option), NSEvent.pressedMouseButtons == 0 else { return }
            let place = frame()
            guard place.width > 0 else { return }
            self.shown = (text, place)
            self.byOption = !always
        }
    }

    func leave() { ticket += 1; resting = nil; byOption = false; if shown != nil { shown = nil } }
}

private struct Hinted: ViewModifier {
    @AppStorage("boothHints") private var always = true
    let text: HintText
    @State private var place = Place()

    /// Where the control is, kept without redrawing anything when it moves.
    private final class Place { var frame = CGRect.zero }

    func body(content: Content) -> some View {
        content
            .background { GeometryReader { box in let _ = (place.frame = box.frame(in: .named("booth"))); Color.clear } }
            .onHover { inside in
                if inside { HintCenter.shared.enter(text, always: always) { [place] in place.frame } } else { HintCenter.shared.leave() }
            }
            // A control taken off the screen is not told the pointer left it.
            .onDisappear { if HintCenter.shared.shown?.text == text { HintCenter.shared.leave() } }
            .accessibilityLabel(text.title)
            .accessibilityHint(text.what)
    }
}

extension View {
    /// Says what a control of the booth is for: its name, what it does, how to use it, and its key.
    func hint(_ title: String, _ what: String, how: String = "", key: String = "") -> some View {
        modifier(Hinted(text: HintText(title: title, what: what, how: how, key: key)))
    }
}

/// The card of the hint, drawn once over the whole booth: under the control, or over it when there is no room.
struct HintLayer: View {
    @ObservedObject private var center = HintCenter.shared
    @Environment(\.boothSkin) private var skin
    let size: CGSize

    var body: some View {
        if let shown = center.shown {
            let width: CGFloat = 270
            let under = shown.frame.maxY + 150 < size.height
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(shown.text.title).font(.system(size: 13, weight: .bold))
                    Spacer(minLength: 0)
                    if !shown.text.key.isEmpty {
                        Text(shown.text.key).font(.system(size: 11, weight: .bold, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(shown.text.what).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if !shown.text.how.isEmpty { Text(shown.text.how).font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true) }
            }
            .foregroundStyle(.white)
            .padding(10)
            .frame(width: width, alignment: .leading)
            .background(Color(white: 0.11).opacity(0.97), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.18)) }
            .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            .fixedSize(horizontal: false, vertical: true)
            .alignmentGuide(.top) { box in under ? -(shown.frame.maxY + 6) : -(shown.frame.minY - 6 - box.height) }
            .alignmentGuide(.leading) { _ in -min(max(8, shown.frame.midX - width / 2), size.width - width - 8) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// How a value is said while a hand is on its control.
enum BoothUnit {
    /// A gain from 0 upwards, where 1 is as recorded: in decibels.
    static func decibels(_ value: Float) -> String {
        value < 0.003 ? "−∞ dB" : String(format: "%+.1f dB", 20 * log10(Double(value)))
    }

    static func percent(_ value: Float) -> String { "\(Int((value * 100).rounded())) %" }

    static func filter(_ value: Float) -> String {
        abs(value) < 0.02 ? L("no filter") : value < 0 ? L("highs cut %@", percent(-value)) : L("lows cut %@", percent(value))
    }

    static func seconds(_ value: Float) -> String { String(format: "%.1f s", value) }
}

// MARK: - Knob

/// What a scroll over a control says, which SwiftUI does not hand over. A scroll the control does
/// not take goes on to whatever is under it, so that a list still scrolls with the pointer on a knob.
struct ScrollCatcher: NSViewRepresentable {
    /// Two fingers going sideways, for the controls that take them: to the right is more. Nil leaves them to what is under.
    var sideways: ((CGFloat) -> Bool)?
    /// The fingers left the trackpad, when it says so.
    var ended: (() -> Void)?
    /// True when the scroll was for the control.
    let moved: (CGFloat) -> Bool

    final class Catcher: NSView {
        var moved: ((CGFloat) -> Bool)?
        var sideways: ((CGFloat) -> Bool)?
        var ended: (() -> Void)?
        /// The gesture going began on this control: one that only crosses it on its way was never for it.
        private(set) var own = false
        override func scrollWheel(with event: NSEvent) {
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) { own = true }
            // A wheel that says nothing of its gestures is taken as it comes.
            if event.phase.isEmpty, event.momentumPhase.isEmpty { own = true }
            defer { if event.phase.contains(.ended) || event.phase.contains(.cancelled) { own = false } }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { ended?() }
            // What still rolls after the fingers left was never meant for the control.
            guard event.momentumPhase.isEmpty else { return super.scrollWheel(with: event) }
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 8
            let taken = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? moved?(event.scrollingDeltaY * scale)
                                                                                 : own ? sideways?(event.scrollingDeltaX * scale) : false
            if taken != true { super.scrollWheel(with: event) }
        }
        // Clicks go through to what is under it.
        override func hitTest(_ point: NSPoint) -> NSView? { NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil }
    }

    func makeNSView(context: Context) -> Catcher { let view = Catcher(); view.moved = moved; view.sideways = sideways; view.ended = ended; return view }
    func updateNSView(_ view: Catcher, context: Context) { view.moved = moved; view.sideways = sideways; view.ended = ended }
}

/// A knob turned by going round it with the pointer; a double click puts it back where it rests. A click alone
/// changes nothing, and a scroll only turns it once the pointer has rested on it.
struct Knob: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var zoneDeck
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    /// Where it rests: a double click comes back to it, and the lit arc starts from it.
    var rest: Float = 0
    var label = ""
    var tint: Color?
    var role: KnobRole = .default
    var side: CGFloat = 40
    /// The value in words, shown in place of the label while a hand is on the knob.
    var shows: ((Float) -> String)?
    @State private var start: Float?
    @State private var hoveredSince: Date?
    @State private var scrolled = 0
    /// The centre of the knob drawn, in the space the hand is followed in.
    @State private var centre = CGPoint.zero
    /// Where the pointer was round the centre at its last move, and where the knob is before it catches at its rest.
    @State private var lastAngle: Double?
    @State private var turned: Float?

    private var fraction: Double { Double((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }
    private var width: Float { range.upperBound - range.lowerBound }

    var body: some View {
        let colour = tint ?? skin.accent
        let side = self.side * k * skin.controlScale
        let look = skin.knobLook(zone: zone, role: role)
        VStack(spacing: 2) {
            Canvas { context, size in
                if look.customized {
                    modernKnob(&context, size: size, look: look)
                } else {
                    legacyKnob(&context, size: size, look: look, colour: colour)
                }
            }
            .frame(width: side, height: side)
            .background(GeometryReader { box in
                let middle = CGPoint(x: box.frame(in: .named("knob")).midX, y: box.frame(in: .named("knob")).midY)
                Color.clear.onAppear { centre = middle }.onChange(of: middle) { _, new in centre = new }
            })
            .scaleEffect(hoveredSince != nil || start != nil ? 1.05 : 1)
            if !label.isEmpty {
                let held = start != nil || scrolled > 0
                BoothLabel(text: held ? (shows?(value) ?? label) : label, tint: held ? skin.text : nil)
            }
        }
        // What is caught is larger than what is drawn.
        .frame(minWidth: max(44, side + 4), minHeight: 44)
        .contentShape(Rectangle())
        .coordinateSpace(name: "knob")
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("knob"))
            .onChanged { drag in
                if start == nil { start = value; turned = value }
                HintCenter.shared.leave()
                // The knob turns as the hand turns round it: by the angle the pointer goes round its centre, whichever
                // way it is taken. Right at the centre there is no angle to speak of.
                let across = Double(drag.location.x - centre.x), down = Double(drag.location.y - centre.y)
                guard across * across + down * down > 25 else { lastAngle = nil; return }
                let angle = atan2(down, across)
                defer { lastAngle = angle }
                guard let before = lastAngle else { return }
                var gone = angle - before
                if gone > .pi { gone -= 2 * .pi } else if gone < -.pi { gone += 2 * .pi }
                // The whole way of the knob is three quarters of a turn; with Shift, ten times finer.
                let fine: Double = NSEvent.modifierFlags.contains(.shift) ? 0.1 : 1
                let raw = min(range.upperBound, max(range.lowerBound, (turned ?? value) + Float(gone / (1.5 * .pi) * fine) * width))
                turned = raw
                // It catches a little at its rest, as a knob with a notch does.
                value = abs(raw - rest) < width * 0.025 && fine == 1 ? rest : raw
            }
            .onEnded { _ in start = nil; lastAngle = nil; turned = nil })
        .onTapGesture(count: 2) { value = rest }
        .onHover { hoveredSince = $0 ? Date() : nil; if !$0 { scrolled = 0 } }
        .overlay {
            // Up and down or sideways: a knob has no way of its own.
            let turn: (CGFloat) -> Bool = { delta in
                // A scroll that only passes over it does not turn it: the pointer must have rested there since it came in.
                guard let since = hoveredSince, Date().timeIntervalSince(since) > 0.4 || scrolled > 0 else { return false }
                value = min(range.upperBound, max(range.lowerBound, value + Float(delta) * 0.0025 * width))
                scrolled += 1
                let mine = scrolled
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if scrolled == mine { scrolled = 0 } }
                return true
            }
            ScrollCatcher(sideways: turn, moved: turn)
        }
        .animation(.easeOut(duration: 0.1), value: hoveredSince != nil)
    }

    /// The drawing of version 1, verbatim, for a skin that says nothing of this lot about knobs.
    private func legacyKnob(_ context: inout GraphicsContext, size: CGSize,
                            look: BoothKnobLook, colour: Color) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2
        func angle(_ part: Double) -> Angle { .degrees(135 + 270 * part) }
        func arc(_ from: Double, _ to: Double) -> Path {
            Path { $0.addArc(center: centre, radius: radius - 2, startAngle: angle(min(from, to)), endAngle: angle(max(from, to)), clockwise: false) }
        }
        let lineWidth: CGFloat = look.kind == .ring ? 4 : 3.5
        context.stroke(arc(0, 1), with: .color(skin.slot), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        let resting = Double((rest - range.lowerBound) / (range.upperBound - range.lowerBound))
        // A notch where it rests.
        let notch = angle(resting).radians
        context.stroke(Path { $0.move(to: CGPoint(x: centre.x + cos(notch) * (radius - 4.5), y: centre.y + sin(notch) * (radius - 4.5))); $0.addLine(to: CGPoint(x: centre.x + cos(notch) * (radius + 0.5), y: centre.y + sin(notch) * (radius + 0.5))) },
                       with: .color(skin.dim), lineWidth: 1.5)
        if abs(fraction - resting) > 0.004 {
            var lit = context
            if skin.glow > 0.3 { lit.addFilter(.shadow(color: colour.opacity(skin.glow), radius: 3)) }
            lit.stroke(arc(resting, fraction), with: .color(colour), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        let inner: CGFloat = look.kind == .ring ? radius - 10 : radius - 7
        let body = Path(ellipseIn: CGRect(x: centre.x - inner, y: centre.y - inner, width: inner * 2, height: inner * 2))
        switch look.kind {
        case .dial:
            context.fill(body, with: .linearGradient(Gradient(colors: skin.knob), startPoint: CGPoint(x: centre.x, y: centre.y - radius), endPoint: CGPoint(x: centre.x, y: centre.y + radius)))
            context.stroke(body, with: .color(.black.opacity(0.35)), lineWidth: 0.8)
        case .flat:
            // A plain disc and its mark, without a relief.
            context.fill(body, with: .color(skin.knob.first ?? skin.buttonFace))
            context.stroke(body, with: .color(skin.edge), lineWidth: 1)
        case .ring:
            // A plain centre, and the value as a ring around it.
            context.fill(body, with: .color(skin.knob.last ?? skin.buttonFace))
            context.stroke(body, with: .color(skin.edge), lineWidth: 1)
        case .vintage, .segmented, .pointer:
            // Never reached: these kinds ask for the new drawing.
            break
        }
        let turn = angle(fraction).radians
        let from = CGPoint(x: centre.x + cos(turn) * (inner * 0.35), y: centre.y + sin(turn) * (inner * 0.35))
        let to = CGPoint(x: centre.x + cos(turn) * (inner - 2), y: centre.y + sin(turn) * (inner - 2))
        context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(skin.knobMark), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
    }

    /// The drawing of the new fields: ticks, indicator, body and arc colours, and the three new
    /// kinds. All the measures and the angle law are those of version 1.
    private func modernKnob(_ context: inout GraphicsContext, size: CGSize,
                            look: BoothKnobLook) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2
        func angle(_ part: Double) -> Angle { .degrees(135 + 270 * part) }
        func arc(_ from: Double, _ to: Double) -> Path {
            Path { $0.addArc(center: centre, radius: radius - 2, startAngle: angle(min(from, to)),
                             endAngle: angle(max(from, to)), clockwise: false) }
        }
        let resting = Double((rest - range.lowerBound) / (range.upperBound - range.lowerBound))
        let valueColour = look.valueColor.map { skin.colour($0, deck: zoneDeck, tint: tint) }
            ?? skin.colour(.token("@deck"), deck: zoneDeck, tint: tint)
        let trackColour = look.trackColor.map { skin.colour($0, deck: zoneDeck, tint: tint) } ?? skin.slot
        let markColour = look.markColor.map { skin.colour($0, deck: zoneDeck, tint: tint) } ?? skin.knobMark
        let tickColour = skin.colour(look.tickColor, deck: zoneDeck, tint: tint)
        let lineWidth = look.arcWidth ?? (look.kind == .ring ? 4 : 3.5)
        let ticks = max(0, look.ticks)
        let sectors = max(1, ticks == 0 ? 12 : ticks)
        if look.kind == .segmented {
            // The arc cut into sectors, lit from the rest position to the value.
            let step = 270.0 / Double(sectors)
            let gap = min(1.5, step * 0.18)
            let low = min(resting, fraction), high = max(resting, fraction)
            for index in 0..<sectors {
                let from = Double(index) * step / 270, to = Double(index + 1) * step / 270
                let middle = (from + to) / 2
                let lit = middle >= low && middle <= high
                let path = Path { $0.addArc(center: centre, radius: radius - 2,
                                            startAngle: .degrees(135 + 270 * from + gap),
                                            endAngle: .degrees(135 + 270 * to - gap), clockwise: false) }
                context.stroke(path, with: .color(lit ? valueColour : trackColour),
                               style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
            }
        } else {
            context.stroke(arc(0, 1), with: .color(trackColour), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            if abs(fraction - resting) > 0.004 {
                var lit = context
                if skin.glow > 0.3 { lit.addFilter(.shadow(color: valueColour.opacity(skin.glow), radius: 3)) }
                lit.stroke(arc(resting, fraction), with: .color(valueColour),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
        }
        if look.centerMark {
            let notch = angle(resting).radians
            context.stroke(Path { $0.move(to: CGPoint(x: centre.x + cos(notch) * (radius - 4.5), y: centre.y + sin(notch) * (radius - 4.5))); $0.addLine(to: CGPoint(x: centre.x + cos(notch) * (radius + 0.5), y: centre.y + sin(notch) * (radius + 0.5))) },
                           with: .color(tickColour), lineWidth: 1.5)
        }
        // The marks round the knob, from the minimum to the maximum.
        if ticks > 0, look.kind != .segmented {
            for index in 0..<ticks {
                let part = ticks == 1 ? 0 : Double(index) / Double(ticks - 1)
                let turn = angle(part).radians
                let outer = radius, inner = radius - look.tickLength
                context.stroke(Path { $0.move(to: CGPoint(x: centre.x + cos(turn) * inner, y: centre.y + sin(turn) * inner)); $0.addLine(to: CGPoint(x: centre.x + cos(turn) * outer, y: centre.y + sin(turn) * outer)) },
                               with: .color(tickColour), lineWidth: 1)
            }
        }
        let inner: CGFloat = look.kind == .ring ? radius - 10 : radius - 7
        let body = Path(ellipseIn: CGRect(x: centre.x - inner, y: centre.y - inner, width: inner * 2, height: inner * 2))
        if let fill = look.bodyFill {
            context.fill(body, with: skin.shading(fill, in: body.boundingRect, deck: zoneDeck, tint: tint))
            context.stroke(body, with: .color(.black.opacity(0.35)), lineWidth: 0.8)
        } else {
            switch look.kind {
            case .dial, .vintage, .segmented:
                context.fill(body, with: .linearGradient(Gradient(colors: skin.knob), startPoint: CGPoint(x: centre.x, y: centre.y - radius), endPoint: CGPoint(x: centre.x, y: centre.y + radius)))
                context.stroke(body, with: .color(.black.opacity(0.35)), lineWidth: 0.8)
            case .flat:
                context.fill(body, with: .color(skin.knob.first ?? skin.buttonFace))
                context.stroke(body, with: .color(skin.edge), lineWidth: 1)
            case .ring:
                context.fill(body, with: .color(skin.knob.last ?? skin.buttonFace))
                context.stroke(body, with: .color(skin.edge), lineWidth: 1)
            case .pointer:
                context.fill(body, with: .color(skin.knob.first ?? skin.buttonFace))
                context.stroke(body, with: .color(skin.edge), lineWidth: 1)
            }
        }
        if look.kind == .vintage {
            // A disc with a bevel: light at the top left, dark at the bottom right.
            context.stroke(body, with: .linearGradient(Gradient(colors: [.white.opacity(0.5), .clear, .black.opacity(0.55)]),
                                                       startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius),
                                                       endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius)),
                           lineWidth: 1.2)
        }
        let turn = angle(fraction).radians
        let markWidth = look.markWidth ?? 2.6
        let indicator = look.indicator ?? .line
        switch indicator {
        case .line:
            // `pointer` is a long radial mark; the other kinds keep today's short line.
            let pointing = look.kind == .pointer && look.indicator == nil
            let start: CGFloat = pointing ? 0.08 : 0.35
            let end: CGFloat = pointing ? 1 : inner - 2
            let from = CGPoint(x: centre.x + cos(turn) * (inner * start), y: centre.y + sin(turn) * (inner * start))
            let to = CGPoint(x: centre.x + cos(turn) * end, y: centre.y + sin(turn) * end)
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(markColour),
                           style: StrokeStyle(lineWidth: pointing ? max(markWidth, 2) : markWidth, lineCap: .round))
        case .dot:
            let dot = max(1.5, markWidth)
            let at = CGPoint(x: centre.x + cos(turn) * (inner - 2), y: centre.y + sin(turn) * (inner - 2))
            context.fill(Path(ellipseIn: CGRect(x: at.x - dot, y: at.y - dot, width: dot * 2, height: dot * 2)),
                         with: .color(markColour))
        case .arc:
            let path = Path { $0.addArc(center: centre, radius: inner - 2, startAngle: .radians(turn - 0.16),
                                        endAngle: .radians(turn + 0.16), clockwise: false) }
            context.stroke(path, with: .color(markColour), style: StrokeStyle(lineWidth: markWidth, lineCap: .round))
        }
    }
}

// MARK: - Faders

/// A fader: a cap on a slot, upright or lying down. Only its cap is taken hold of when `capOnly`
/// is set: a click in the slot does not send the sound there.
struct Fader: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var zoneDeck
    @Binding var value: Float
    var range: ClosedRange<Float> = 0...1
    var rest: Float?
    var horizontal = false
    var tint: Color?
    var role: FaderRole = .default
    /// Notches drawn beside the slot.
    var marks = 0
    /// The value grows downwards, as the tempo of a deck does.
    var flipped = false
    var cap = CGSize(width: 36, height: 22)
    var capOnly = true
    /// Told when the cap is taken and let go: what stands beside it can then show its value.
    var holding: ((Bool) -> Void)?
    /// Lets the two halves of the slot be told apart: the colour of each end.
    var ends: (Color, Color)?
    @State private var grab: CGFloat?
    @State private var fine: (from: Float, to: Float)?
    /// What fine steps left between the pointer and the cap, carried to the end of the drag.
    @State private var shifted: Float = 0
    @State private var hoveredSince: Date?
    @State private var scrolledAt = Date.distantPast

    var body: some View {
        GeometryReader { box in
            let cap = CGSize(width: self.cap.width * k * skin.controlScale, height: self.cap.height * k * skin.controlScale)
            let look = skin.faderLook(zone: zone, role: role)
            let thick = look.trackWidth.map { CGFloat($0) * k * skin.controlScale } ?? 6 * skin.controlScale
            let long = horizontal ? box.size.width : box.size.height
            let capLong = cap.height
            let travel = max(1, long - capLong)
            let raw = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let part = horizontal == flipped ? 1 - raw : raw
            let offset = part * travel
            let filled = capLong / 2 + offset
            let slotColour = look.trackColor.map { skin.colour($0, deck: zoneDeck, tint: tint) } ?? skin.slot
            let valueColour = look.valueColor.map { skin.colour($0, deck: zoneDeck, tint: tint) } ?? (tint ?? skin.accent)
            let barStyle: AnyShapeStyle = {
                if horizontal, let ends { return AnyShapeStyle(LinearGradient(colors: [ends.0, ends.1], startPoint: .leading, endPoint: .trailing)) }
                return AnyShapeStyle(tint ?? skin.accent)
            }()
            let customBarStyle: AnyShapeStyle = look.valueColor == nil ? barStyle : AnyShapeStyle(valueColour)
            let capFill: AnyShapeStyle = look.capFill.map { skin.style($0, deck: zoneDeck, tint: tint) }
                ?? AnyShapeStyle(LinearGradient(colors: skin.cap, startPoint: horizontal ? .leading : .top,
                                                endPoint: horizontal ? .trailing : .bottom))
            ZStack(alignment: .topLeading) {
                // The slot, and its notches.
                Group {
                    if horizontal {
                        if let ends, look.trackColor == nil {
                            HStack(spacing: 0) { Capsule().fill(ends.0.opacity(0.45)); Capsule().fill(ends.1.opacity(0.45)) }
                                .frame(height: thick).frame(maxHeight: .infinity).padding(.horizontal, capLong / 2 - 2)
                        } else { Capsule().fill(slotColour).frame(height: thick).frame(maxHeight: .infinity).padding(.horizontal, capLong / 2 - 2) }
                    } else { Capsule().fill(slotColour).frame(width: thick).frame(maxWidth: .infinity).padding(.vertical, capLong / 2 - 2) }
                }
                // A bar that fills from the end the value grows from.
                if look.kind == .bar {
                    if horizontal {
                        Capsule().fill(look.customized ? customBarStyle : barStyle).frame(width: max(0, filled), height: thick)
                            .position(x: capLong / 2 - 2 + max(0, filled) / 2, y: box.size.height / 2)
                    } else {
                        Capsule().fill(look.customized ? customBarStyle : barStyle).frame(width: thick, height: max(0, filled))
                            .position(x: box.size.width / 2, y: capLong / 2 - 2 + max(0, filled) / 2)
                    }
                    // A fader with two ends keeps a visible position mark.
                    if horizontal, ends != nil {
                        Rectangle().fill(skin.text.opacity(0.9)).frame(width: 2, height: thick + 4)
                            .position(x: capLong / 2 - 2 + offset, y: box.size.height / 2)
                    }
                }
                if look.kind == .segmented {
                    Canvas { context, size in
                        segmentedTrack(&context, size: size, horizontal: horizontal, long: long, capLong: capLong,
                                       thick: thick, part: part, segments: look.segments,
                                       gap: look.segmentGap * k * skin.controlScale,
                                       track: slotColour, value: valueColour)
                    }
                    .allowsHitTesting(false)
                    if horizontal, ends != nil {
                        Rectangle().fill(skin.text.opacity(0.9)).frame(width: 2, height: thick + 4)
                            .position(x: capLong / 2 - 2 + offset, y: box.size.height / 2)
                    }
                }
                if look.centerMark {
                    Rectangle().fill(skin.dim.opacity(0.8))
                        .frame(width: horizontal ? 1 : thick + 8, height: horizontal ? thick + 8 : 1)
                        .position(x: horizontal ? capLong / 2 - 2 + travel / 2 : box.size.width / 2,
                                  y: horizontal ? box.size.height / 2 : capLong / 2 - 2 + travel / 2)
                }
                if marks > 1 {
                    ForEach(0..<marks, id: \.self) { mark in
                        let at = capLong / 2 + travel * CGFloat(mark) / CGFloat(marks - 1)
                        let strong = mark == (marks - 1) / 2 && marks % 2 == 1
                        Rectangle().fill(skin.dim.opacity(strong ? 1 : 0.45))
                            .frame(width: horizontal ? (strong ? 2 : 1) : (strong ? 10 : 6), height: horizontal ? (strong ? 10 : 6) : (strong ? 2 : 1))
                            .position(x: horizontal ? at : 4, y: horizontal ? 5 : at)
                    }
                }
                if look.customized {
                    Group {
                        if look.kind == .cap {
                            customCap(look: look, fill: capFill, horizontal: horizontal)
                                .frame(width: horizontal ? cap.height : cap.width,
                                       height: horizontal ? cap.width : cap.height)
                        } else {
                            // A bar or a segmented track needs only a small grip where the hand takes it.
                            customCap(look: look, fill: capFill, horizontal: horizontal)
                                .frame(width: horizontal ? 10 * skin.controlScale : cap.width * 0.8,
                                       height: horizontal ? cap.width * 0.8 : 10 * skin.controlScale)
                        }
                    }
                    .scaleEffect(grab.map { !$0.isNaN } == true ? 1.06 : 1)
                    .position(x: horizontal ? capLong / 2 + offset : box.size.width / 2,
                              y: horizontal ? box.size.height / 2 : capLong / 2 + offset)
                } else if look.kind == .cap {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LinearGradient(colors: skin.cap, startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom))
                        .overlay { Rectangle().fill(tint ?? skin.accent).frame(width: horizontal ? 3 : nil, height: horizontal ? nil : 3).shadow(color: (tint ?? skin.accent).opacity(skin.glow), radius: 2) }
                        .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: 0.6) }
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .scaleEffect(grab.map { !$0.isNaN } == true ? 1.06 : 1)
                        .frame(width: horizontal ? cap.height : cap.width, height: horizontal ? cap.width : cap.height)
                        .position(x: horizontal ? capLong / 2 + offset : box.size.width / 2, y: horizontal ? box.size.height / 2 : capLong / 2 + offset)
                } else {
                    // A bar needs only a small grip where the hand takes it.
                    RoundedRectangle(cornerRadius: 2 * skin.controlScale, style: .continuous)
                        .fill(LinearGradient(colors: skin.cap, startPoint: horizontal ? .leading : .top, endPoint: horizontal ? .trailing : .bottom))
                        .overlay { Rectangle().fill(tint ?? skin.accent).frame(width: horizontal ? 3 : nil, height: horizontal ? nil : 3) }
                        .overlay { RoundedRectangle(cornerRadius: 2 * skin.controlScale, style: .continuous).strokeBorder(.black.opacity(0.4), lineWidth: 0.6) }
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .scaleEffect(grab.map { !$0.isNaN } == true ? 1.06 : 1)
                        .frame(width: horizontal ? 10 * skin.controlScale : cap.width * 0.8,
                               height: horizontal ? cap.width * 0.8 : 10 * skin.controlScale)
                        .position(x: horizontal ? capLong / 2 + offset : box.size.width / 2, y: horizontal ? box.size.height / 2 : capLong / 2 + offset)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let at = horizontal ? drag.location.x : drag.location.y
                    if grab == nil {
                        let first = horizontal ? drag.startLocation.x : drag.startLocation.y
                        let onCap = abs(first - (capLong / 2 + offset)) <= capLong / 2 + 10
                        // Elsewhere than on its cap, a fader that leads the sound is left alone.
                        if !onCap && capOnly { grab = .nan; return }
                        // A second click on the cap sends it back where it rests.
                        if onCap, let rest, NSApp.currentEvent?.clickCount == 2 { value = rest; grab = .nan; return }
                        grab = onCap ? first - (capLong / 2 + offset) : 0
                        holding?(true)
                    }
                    guard let grab, !grab.isNaN else { return }
                    var new = (at - grab - capLong / 2) / travel
                    new = min(1, max(0, new))
                    if horizontal == flipped { new = 1 - new }
                    var result = range.lowerBound + Float(new) * (range.upperBound - range.lowerBound) + shifted
                    // Shift held: the cap moves a quarter as far as the pointer, from where Shift found it.
                    if NSEvent.modifierFlags.contains(.shift) {
                        if fine == nil { fine = (result, value) }
                        if let fine { result = fine.to + (result - fine.from) * 0.25 }
                    } else if fine != nil {
                        // Shift let go: the cap stays where it is, and the drag goes on from there.
                        shifted += value - result
                        result = value
                        fine = nil
                    }
                    result = min(range.upperBound, max(range.lowerBound, result))
                    if let rest, abs(result - rest) < (range.upperBound - range.lowerBound) * 0.012, !NSEvent.modifierFlags.contains(.shift) { result = rest }
                    value = result
                    HintCenter.shared.leave()
                }
                .onEnded { _ in grab = nil; fine = nil; shifted = 0; holding?(false) })
            .onHover { hoveredSince = $0 ? Date() : nil; if !$0 { scrolledAt = .distantPast } }
            .overlay {
                let slide: (CGFloat, Float) -> Bool = { delta, way in
                    guard let since = hoveredSince, Date().timeIntervalSince(since) > 0.4 || Date().timeIntervalSince(scrolledAt) < 0.5 else { return false }
                    scrolledAt = Date()
                    value = min(range.upperBound, max(range.lowerBound, value + Float(delta) * 0.002 * way * (range.upperBound - range.lowerBound)))
                    return true
                }
                // A fader lying down follows two fingers going sideways, the way its cap goes.
                ScrollCatcher(sideways: horizontal ? { slide($0, flipped ? -1 : 1) } : nil) { slide($0, flipped ? -1 : 1) }
            }
        }
    }

    /// The cap of the new drawing: its shape and fill, and a mark that may be a line or two.
    @ViewBuilder
    private func customCap(look: BoothFaderLook, fill: AnyShapeStyle, horizontal: Bool) -> some View {
        let shape = SkinShape(kind: look.capShape.skinKind, corner: 4, chamfer: 4)
        shape.fill(fill)
            .overlay {
                switch look.capMark ?? .line {
                case .none:
                    EmptyView()
                case .line:
                    Rectangle().fill(tint ?? skin.accent)
                        .frame(width: horizontal ? 3 : nil, height: horizontal ? nil : 3)
                        .shadow(color: (tint ?? skin.accent).opacity(skin.glow), radius: 2)
                case .double:
                    if horizontal {
                        HStack(spacing: 3) {
                            Rectangle().fill(tint ?? skin.accent).frame(width: 2)
                            Rectangle().fill(tint ?? skin.accent).frame(width: 2)
                        }
                    } else {
                        VStack(spacing: 3) {
                            Rectangle().fill(tint ?? skin.accent).frame(height: 2)
                            Rectangle().fill(tint ?? skin.accent).frame(height: 2)
                        }
                    }
                }
            }
            .overlay { shape.strokeBorder(.black.opacity(0.4), lineWidth: 0.6) }
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
    }

    /// The segments of a segmented fader, lit from the end the value grows from. The last one may
    /// be partial; every segment is drawn in the one `Canvas`, never as a view.
    private func segmentedTrack(_ context: inout GraphicsContext, size: CGSize, horizontal: Bool,
                                long: CGFloat, capLong: CGFloat, thick: CGFloat, part: CGFloat,
                                segments: Int, gap: CGFloat, track: Color, value: Color) {
        let count = max(1, segments)
        let start = capLong / 2 - 2
        let span = max(1, long - (capLong - 4))
        let spacing = gap * CGFloat(count - 1) < span ? gap : 0
        let each = max(0.5, (span - spacing * CGFloat(count - 1)) / CGFloat(count))
        let lit = max(0, min(span, part * (long - capLong)))
        for index in 0..<count {
            let at = start + CGFloat(index) * (each + spacing)
            let off = horizontal
                ? CGRect(x: at, y: (size.height - thick) / 2, width: each, height: thick)
                : CGRect(x: (size.width - thick) / 2, y: at, width: thick, height: each)
            context.fill(Path(roundedRect: off, cornerRadius: 1), with: .color(track))
            let amount = max(0, min(each, lit - (at - start)))
            guard amount > 0 else { continue }
            let on = horizontal
                ? CGRect(x: at, y: off.minY, width: amount, height: thick)
                : CGRect(x: off.minX, y: at, width: thick, height: amount)
            context.fill(Path(roundedRect: on, cornerRadius: 1), with: .color(value))
        }
    }
}

// MARK: - Buttons

/// A lit button of the booth. `hold` is told when it goes down and when it comes up, for those that
/// act for as long as they are held. Its role chooses which overrides of the skin draw it.
struct Pad: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var zoneDeck
    @Environment(\.isEnabled) private var enabled
    var label = ""
    var symbol: String?
    var tint: Color?
    var lit = false
    /// A hot-cue pad that holds a mark. It is neither `normal` nor `active`; an `assigned` state
    /// absent keeps today's drawing of an assigned pad (the lit one).
    var assigned = false
    var role: PadRole = .default
    var width: CGFloat?
    var height: CGFloat = 30
    var fontSize: CGFloat = 12
    var action: () -> Void = {}
    var hold: ((Bool) -> Void)?
    @State private var down = false
    @State private var hovered = false

    var body: some View {
        if !skin.usesV2, skin.buttonStyle != .bevel {
            legacyBody
        } else {
            modernBody
        }
    }

    /// The drawing of version 1, verbatim, for a skin that writes no V2 field.
    @ViewBuilder
    private var legacyBody: some View {
        let colour = tint ?? skin.accent
        let c = skin.controlScale
        // Version 1 draws an assigned pad as the lit one; an assigned state absent keeps that.
        let litNow = lit || assigned
        let shape = RoundedRectangle(cornerRadius: skin.padCorner * k * c, style: .continuous)
        HStack(spacing: 5 * k * c) {
            if let symbol { Image(systemName: symbol).font(.system(size: (fontSize + 1) * k * c, weight: .bold)) }
            if !label.isEmpty { Text(label).font(.system(size: fontSize * k * c, weight: .bold, design: skin.design)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .foregroundStyle(litNow ? (skin.buttonStyle == .outlined ? colour : (skin.scheme == .dark || skin.glow > 0.5 ? Color.black.opacity(0.88) : .white)) : (hovered && enabled ? colour : skin.text))
        .padding(.horizontal, 7 * k * c)
        .frame(width: width.map { $0 * k * c }, height: height * k * c)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background {
            switch skin.buttonStyle {
            case .raised:
                shape.fill(litNow ? AnyShapeStyle(colour.gradient) : AnyShapeStyle(skin.buttonFace))
                    .overlay { shape.strokeBorder(litNow ? colour : colour.opacity(hovered && enabled ? 0.9 : 0.3), lineWidth: 1) }
                    .shadow(color: litNow ? colour.opacity(skin.glow * 0.8) : .clear, radius: 6)
            case .flat:
                shape.fill(litNow ? AnyShapeStyle(colour) : AnyShapeStyle(skin.buttonFace))
                    .overlay { shape.strokeBorder(colour.opacity(litNow ? 0.9 : hovered && enabled ? 0.7 : 0.25), lineWidth: 1) }
            case .outlined:
                shape.fill(Color.clear)
                    .overlay { shape.strokeBorder(colour.opacity(litNow ? 1 : hovered && enabled ? 0.9 : 0.55), lineWidth: litNow ? 2 : 1) }
            case .glass:
                shape.fill(AnyShapeStyle((litNow ? colour : skin.buttonFace).opacity(litNow ? 0.4 : 0.35)))
                    .overlay { shape.strokeBorder(colour.opacity(litNow ? 0.8 : hovered && enabled ? 0.6 : 0.2), lineWidth: 1) }
            case .bevel:
                EmptyView()
            }
        }
        // Drawn small, it is still taken from 28 points: what is clicked is never smaller than that.
        .frame(minWidth: 28, minHeight: 28)
        .contentShape(Rectangle())
        .scaleEffect(down ? 0.96 : 1)
        .opacity(enabled ? 1 : 0.38)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let hold { hold(true); hold(false) } else { action() } }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !down { down = true; hold?(true); HintCenter.shared.leave() } }
            .onEnded { drag in
                down = false
                hold?(false)
                if hold == nil, abs(drag.translation.width) < 30, abs(drag.translation.height) < 30 { action() }
            })
        .animation(.easeOut(duration: 0.08), value: down)
    }

    /// The V2 drawing: roles, states, shapes and fills.
    @ViewBuilder
    private var modernBody: some View {
        let colour = tint ?? skin.accent
        let c = skin.controlScale
        let look = skin.buttonLook(zone: zone, role: role)
        // `assigned` belongs to the pads alone: on another role it is ignored and warned at load.
        let isAssigned = assigned && role == .pad
        // disabled > pressed > active > assigned > hover > normal; a state a file leaves out
        // keeps today's drawing.
        let visual = ButtonStateOrder.drawn(lit: lit, pressed: down, hovered: hovered,
                                            enabled: enabled, assigned: isAssigned)
        // An assigned pad with no `assigned` state keeps today's drawing: the lit one. That stays
        // true while it is pressed or disabled, as it did today.
        let litNow = lit || isAssigned
        let baseState = litNow ? look.states.active : look.states.normal
        let state: StateStyle? = {
            switch visual {
            case .normal: return look.states.normal
            case .hover: return look.states.hover
            case .assigned: return look.states.assigned
            case .active: return look.states.active
            case .pressed: return look.states.pressed
            case .disabled: return look.states.disabled
            }
        }()
        let faceFill = (state?.fill ?? baseState?.fill)?.value.map { skin.style($0, deck: zoneDeck, tint: tint) }
        let stateText = (state?.text ?? baseState?.text)?.value.map { skin.colour($0, deck: zoneDeck, tint: tint) }
        let stateBorder = (state?.border ?? baseState?.border)?.value.map { skin.colour($0, deck: zoneDeck, tint: tint) }
        let stateGlow = (state?.glow ?? baseState?.glow)?.value.map { CGFloat($0) }
        let stateOpacity: CGFloat = visual == .disabled
            ? CGFloat(state?.opacity?.value ?? 0.38)
            : CGFloat(state?.opacity?.value ?? baseState?.opacity?.value ?? 1)
        let nativeText: Color = litNow
            ? (look.kind == .outlined ? colour : (skin.scheme == .dark || skin.glow > 0.5 ? Color.black.opacity(0.88) : .white))
            : (hovered && enabled ? colour : skin.text)
        let shape = SkinShape(kind: look.shape.skinKind, corner: look.corner * k * c, chamfer: look.chamfer * k * c)
        HStack(spacing: 5 * k * c) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: (fontSize + 1) * k * c * look.iconScale, weight: .bold))
            }
            if !label.isEmpty { Text(label).font(.system(size: fontSize * k * c, weight: .bold, design: skin.design)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .foregroundStyle(stateText ?? nativeText)
        .padding(.horizontal, 7 * k * c)
        .frame(width: width.map { $0 * k * c }, height: height * k * c)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background {
            buttonFace(shape: shape, look: look, colour: colour, lit: litNow,
                       filled: faceFill, border: stateBorder, glow: stateGlow)
        }
        .overlay {
            if litNow, look.indicator != .none {
                indicator(look.indicator, skin.colour(look.indicatorColor, deck: zoneDeck, tint: tint))
            }
        }
        // Drawn small, it is still taken from 28 points: what is clicked is never smaller than that.
        .frame(minWidth: 28, minHeight: 28)
        // The shape is a drawing: it never shrinks what is clicked.
        .contentShape(Rectangle())
        .scaleEffect(down ? 0.96 : 1)
        .opacity(stateOpacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if let hold { hold(true); hold(false) } else { action() } }
        .onHover { hovered = $0 }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !down { down = true; hold?(true); HintCenter.shared.leave() } }
            .onEnded { drag in
                down = false
                hold?(false)
                if hold == nil, abs(drag.translation.width) < 30, abs(drag.translation.height) < 30 { action() }
            })
        .animation(.easeOut(duration: 0.08), value: down)
    }

    /// The face of a button. `normal` draws the unlit button, `active` the lit one; a field a
    /// state does not name keeps what the style draws natively today.
    @ViewBuilder
    private func buttonFace(shape: SkinShape, look: BoothButtonLook, colour: Color, lit: Bool,
                            filled: AnyShapeStyle?, border: Color?, glow: CGFloat?) -> some View {
        let line = look.borderWidth
        // Raised and bevel glow natively when lit; the other styles only glow when a state says so.
        let nativeGlow = lit ? CGFloat(skin.glow) : 0
        let stateGlow = glow ?? nativeGlow
        let explicitGlow = glow ?? 0
        switch look.kind {
        case .raised:
            shape.fill(filled ?? (lit ? AnyShapeStyle(colour.gradient) : AnyShapeStyle(skin.buttonFace)))
                .overlay {
                    if line > 0 {
                        shape.strokeBorder(border ?? (lit ? colour : colour.opacity(hovered && enabled ? 0.9 : 0.3)), lineWidth: line)
                    }
                }
                .shadow(color: stateGlow > 0 ? colour.opacity(stateGlow * 0.8) : .clear, radius: 6)
        case .flat:
            shape.fill(filled ?? AnyShapeStyle(lit ? colour : skin.buttonFace))
                .overlay {
                    if line > 0 {
                        shape.strokeBorder(border ?? colour.opacity(lit ? 0.9 : hovered && enabled ? 0.7 : 0.25), lineWidth: line)
                    }
                }
                .shadow(color: explicitGlow > 0 ? colour.opacity(explicitGlow * 0.8) : .clear, radius: 6)
        case .outlined:
            shape.fill(filled ?? AnyShapeStyle(Color.clear))
                .overlay {
                    if line > 0 {
                        shape.strokeBorder(border ?? colour.opacity(lit ? 1 : hovered && enabled ? 0.9 : 0.55),
                                           lineWidth: lit ? line + 1 : line)
                    }
                }
                .shadow(color: explicitGlow > 0 ? colour.opacity(explicitGlow * 0.8) : .clear, radius: 6)
        case .glass:
            shape.fill(filled ?? AnyShapeStyle((lit ? colour : skin.buttonFace).opacity(lit ? 0.4 : 0.35)))
                .overlay {
                    if line > 0 {
                        shape.strokeBorder(border ?? colour.opacity(lit ? 0.8 : hovered && enabled ? 0.6 : 0.2), lineWidth: line)
                    }
                }
                .shadow(color: explicitGlow > 0 ? colour.opacity(explicitGlow * 0.8) : .clear, radius: 6)
        case .bevel:
            shape.fill(filled ?? (lit ? AnyShapeStyle(colour.gradient) : AnyShapeStyle(skin.buttonFace)))
                .overlay {
                    if line > 0 {
                        // A fixed light top-left and dark bottom-right edge; the press effect is the
                        // slight shrink of today, not an inverted bevel.
                        shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .clear, .black.opacity(0.55)],
                                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: line)
                    }
                }
                .overlay { if lit, let border { shape.strokeBorder(border, lineWidth: line) } }
                .shadow(color: stateGlow > 0 ? colour.opacity(stateGlow * 0.8) : .clear, radius: 6)
        }
    }

    /// The mark of a lit button: a dot, a stripe or a corner, drawn from the resolved colour.
    @ViewBuilder
    private func indicator(_ indicator: BoothIndicator, _ colour: Color) -> some View {
        GeometryReader { box in
            switch indicator {
            case .none:
                EmptyView()
            case .dot:
                Circle().fill(colour).frame(width: 5, height: 5)
                    .position(x: box.size.width - 6, y: 6)
            case .stripe:
                RoundedRectangle(cornerRadius: 1).fill(colour)
                    .frame(width: 3, height: max(0, box.size.height - 8))
                    .position(x: 5, y: box.size.height / 2)
            case .corner:
                RoundedRectangle(cornerRadius: 1).fill(colour).frame(width: 7, height: 7)
                    .position(x: box.size.width - 5, y: 5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Buttons one after the other, each as wide as its words, going to the next line where the row is full:
/// no label is ever cut short, in any language.
struct BoothFlow: Layout {
    var spacing: CGFloat = 4

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(range: Range<Int>, height: CGFloat, width: CGFloat)] {
        var rows: [(range: Range<Int>, height: CGFloat, width: CGFloat)] = []
        var start = 0, x: CGFloat = 0, tall: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if index > start, x + spacing + size.width > width {
                rows.append((start..<index, tall, x))
                start = index; x = 0; tall = 0
            }
            x += (index > start ? spacing : 0) + size.width
            tall = max(tall, size.height)
        }
        if start < subviews.count { rows.append((start..<subviews.count, tall, x)) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Asked what it would like, it answers with its narrowest: one button to a row. It takes any width given.
        let width = proposal.width ?? (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0)
        let rows = rows(subviews, width: width)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width.isFinite ? width : (rows.map(\.width).max() ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        let rows = rows(subviews, width: bounds.width)
        for (number, row) in rows.enumerated() {
            // A full row is spread over the whole width: its buttons share what is left of it. The last keeps its own widths.
            let more = number < rows.count - 1 ? max(0, bounds.width - row.width) / CGFloat(row.range.count) : 0
            var x = bounds.minX
            for index in row.range {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: size.width + more, height: row.height))
                x += size.width + more + spacing
            }
            y += row.height + spacing
        }
    }
}

/// A word in a small capsule: a state said in letters, not by a colour alone.
struct Pill: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    let text: String
    var symbol: String?
    var tint: Color?
    var filled = false

    var body: some View {
        let colour = tint ?? skin.dim
        HStack(spacing: 3 * k) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9 * k, weight: .bold)) }
            Text(text).font(.system(size: 11 * k, weight: .semibold, design: skin.design)).lineLimit(1)
        }
        .foregroundStyle(filled ? (skin.scheme == .dark ? Color.black.opacity(0.85) : .white) : colour)
        .padding(.horizontal, 7 * k).padding(.vertical, 2 * k)
        .background(filled ? AnyShapeStyle(colour) : AnyShapeStyle(colour.opacity(0.14)), in: Capsule())
        .fixedSize()
    }
}

// MARK: - Meters

/// A column of lamps, three decibels each: green, then amber, then red near the top. The loudest
/// moment stays lit a while; with `scale`, the decibels are written beside; `clipping` lights a red
/// lamp over it that stays two seconds.
struct LevelMeter: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothZone) private var zone
    @Environment(\.boothZoneDeck) private var zoneDeck
    /// Read thirty times a second.
    let level: () -> Float
    var lamps = 14
    var horizontal = false
    var scale = false
    var role: MeterRole = .default
    var clipping: (() -> Bool)?
    @State private var held = Held()

    private final class Held {
        var peak = 0, peakAt = Date.distantPast, clipAt = Date.distantPast
    }

    var body: some View {
        // The style is ready in the skin: it is looked up once here, never per frame.
        let look = skin.meterLook(zone: zone, role: role)
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let value = level()
            let decibels = value > 0.0001 ? 20 * log10(value) : -100
            // The top lamp is 0 dB. A skin that sets `segments` changes the number of lamps, and
            // therefore the same law; a skin that says nothing keeps the component's own count.
            let count = max(1, look.segments ?? lamps)
            let lit = min(count, max(0, Int(((decibels + Float(count - 1) * 3) / 3).rounded(.down)) + 1))
            let now = context.date
            let _ = { () -> Void in
                if lit >= held.peak || now.timeIntervalSince(held.peakAt) > 1.5 { held.peak = lit; held.peakAt = now }
                if clipping?() == true { held.clipAt = now }
            }()
            let clipped = now.timeIntervalSince(held.clipAt) < 2
            Canvas { canvas, size in
                if look.customized {
                    modernMeter(&canvas, size: size, look: look, lit: lit,
                                peak: held.peak, clipped: clipped)
                } else {
                    let gap: CGFloat = 2
                    let long = horizontal ? size.width : size.height
                    let head: CGFloat = clipping != nil ? 7 : 0
                    let each = (long - head - gap * CGFloat(lamps - 1)) / CGFloat(lamps)
                    let thick = horizontal ? size.height : (scale ? min(size.width, 8 * k) : size.width)
                    for lamp in 0..<lamps {
                        let colour: Color = lamp >= lamps - 1 ? .red : lamp >= lamps - 4 ? .yellow : .green
                        let on = lamp < lit || (lamp == held.peak - 1 && held.peak > 0)
                        let at = CGFloat(lamp) * (each + gap)
                        let rect = horizontal ? CGRect(x: at, y: 0, width: each, height: thick) : CGRect(x: 0, y: size.height - at - each, width: thick, height: each)
                        canvas.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(on ? colour : skin.slot))
                        if scale, !horizontal, [lamps - 1, lamps - 3, lamps - 5, lamps - 11].contains(lamp) {
                            let text = Text(lamp == lamps - 1 ? "0" : "\(-(lamps - 1 - lamp) * 3)").font(.system(size: 8.5 * k, weight: .medium, design: .monospaced)).foregroundColor(skin.dim)
                            canvas.draw(text, at: CGPoint(x: thick + 10 * k, y: rect.midY))
                        }
                    }
                    if head > 0 {
                        let rect = horizontal ? CGRect(x: size.width - 5, y: 0, width: 5, height: thick) : CGRect(x: 0, y: 0, width: thick, height: 5)
                        canvas.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(clipped ? .red : skin.slot))
                    }
                }
            }
        }
    }

    // MARK: The new drawing

    private func lowColour(_ look: BoothMeterLook) -> Color {
        look.lowColor.map { skin.colour($0, deck: zoneDeck) } ?? .green
    }

    private func midColour(_ look: BoothMeterLook) -> Color {
        look.midColor.map { skin.colour($0, deck: zoneDeck) } ?? .yellow
    }

    private func highColour(_ look: BoothMeterLook) -> Color {
        look.highColor.map { skin.colour($0, deck: zoneDeck) } ?? .red
    }

    private func offColour(_ look: BoothMeterLook) -> Color {
        look.offColor.map { skin.colour($0, deck: zoneDeck) } ?? skin.slot
    }

    private func lampColour(_ lamp: Int, _ count: Int, _ look: BoothMeterLook) -> Color {
        lamp >= count - 1 ? highColour(look) : lamp >= count - 4 ? midColour(look) : lowColour(look)
    }

    private func modernMeter(_ context: inout GraphicsContext, size: CGSize, look: BoothMeterLook,
                             lit: Int, peak: Int, clipped: Bool) {
        switch look.kind {
        case .led, .segmented:
            drawLamps(&context, size: size, look: look, lit: lit, peak: peak, clipped: clipped)
        case .continuous:
            drawContinuous(&context, size: size, look: look, lit: lit, peak: peak, clipped: clipped)
        case .analog:
            // A dial needs a frame to turn in: too narrow or too flat, it becomes a bar.
            if size.width < 24 || size.height < size.width * 0.5 {
                drawContinuous(&context, size: size, look: look, lit: lit, peak: peak, clipped: clipped)
            } else {
                drawAnalog(&context, size: size, look: look, lit: lit, peak: peak, clipped: clipped)
            }
        }
    }

    private func drawLamps(_ context: inout GraphicsContext, size: CGSize, look: BoothMeterLook,
                           lit: Int, peak: Int, clipped: Bool) {
        let count = max(1, look.segments ?? lamps)
        let gap = look.segmentGap ?? 2
        let long = horizontal ? size.width : size.height
        let head: CGFloat = clipping != nil ? 7 : 0
        let each = (long - head - gap * CGFloat(count - 1)) / CGFloat(count)
        let thick = horizontal ? size.height : (scale ? min(size.width, 8 * k) : size.width)
        let off = offColour(look)
        for lamp in 0..<count {
            let colour = lampColour(lamp, count, look)
            let byPeak = look.peakHold && lamp == peak - 1 && peak > 0 && lamp >= lit
            let drawColour = byPeak ? (look.peakColor.map { skin.colour($0, deck: zoneDeck) } ?? colour) : colour
            let on = lamp < lit || (look.peakHold && lamp == peak - 1 && peak > 0)
            let at = CGFloat(lamp) * (each + gap)
            let rect = horizontal ? CGRect(x: at, y: 0, width: each, height: thick) : CGRect(x: 0, y: size.height - at - each, width: thick, height: each)
            // The lamps of `led` are rounded; those of `segmented` are cut square.
            if look.kind == .led {
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(on ? drawColour : off))
            } else {
                context.fill(Path(rect), with: .color(on ? drawColour : off))
            }
            if scale, !horizontal, [count - 1, count - 3, count - 5, count - 11].contains(lamp) {
                let text = Text(lamp == count - 1 ? "0" : "\(-(count - 1 - lamp) * 3)").font(.system(size: 8.5 * k, weight: .medium, design: .monospaced)).foregroundColor(skin.dim)
                context.draw(text, at: CGPoint(x: thick + 10 * k, y: rect.midY))
            }
        }
        if head > 0 {
            let rect = horizontal ? CGRect(x: size.width - 5, y: 0, width: 5, height: thick) : CGRect(x: 0, y: 0, width: thick, height: 5)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(clipped ? highColour(look) : off))
        }
    }

    private func drawContinuous(_ context: inout GraphicsContext, size: CGSize, look: BoothMeterLook,
                                lit: Int, peak: Int, clipped: Bool) {
        let long = horizontal ? size.width : size.height
        let head: CGFloat = clipping != nil ? 7 : 0
        let span = max(1, long - head)
        let thick = horizontal ? size.height : (scale ? min(size.width, 8 * k) : size.width)
        let total = max(1, look.segments ?? lamps)
        let off = offColour(look)
        let fraction = min(1, max(0, CGFloat(lit) / CGFloat(total)))
        // The bar: the three colour zones, from the bottom (or the left) up to the value.
        let lowEnd = CGFloat(max(0, total - 4)) / CGFloat(total)
        let midEnd = CGFloat(max(0, total - 1)) / CGFloat(total)
        let bands: [(from: CGFloat, to: CGFloat, colour: Color)] = [
            (from: 0, to: lowEnd, colour: lowColour(look)),
            (from: lowEnd, to: midEnd, colour: midColour(look)),
            (from: midEnd, to: 1, colour: highColour(look)),
        ]
        for band in bands {
            let from = band.from * span, to = min(span, band.to * span)
            guard to > from else { continue }
            let litTo = min(to, span * fraction)
            guard litTo > from else { continue }
            let rect = horizontal
                ? CGRect(x: from, y: 0, width: litTo - from, height: thick)
                : CGRect(x: 0, y: size.height - litTo, width: thick, height: litTo - from)
            context.fill(Path(rect), with: .color(band.colour))
        }
        // The part not yet reached stays off.
        if fraction < 1 {
            let from = span * fraction
            let height = max(0, size.height - from - head)
            let rect = horizontal
                ? CGRect(x: from, y: 0, width: max(0, span - from), height: thick)
                : CGRect(x: 0, y: head, width: thick, height: height)
            context.fill(Path(rect), with: .color(off))
        }
        if look.peakHold, peak > 0 {
            drawPeakLine(&context, peak: peak, total: total, span: span, size: size, thick: thick,
                         colour: look.peakColor.map { skin.colour($0, deck: zoneDeck) } ?? highColour(look))
        }
        if head > 0 {
            let rect = horizontal ? CGRect(x: size.width - 5, y: 0, width: 5, height: thick)
                : CGRect(x: 0, y: 0, width: thick, height: 5)
            context.fill(Path(roundedRect: rect, cornerRadius: 1),
                         with: .color(clipped ? highColour(look) : off))
        }
    }

    /// The held peak as a line across the bar.
    private func drawPeakLine(_ context: inout GraphicsContext, peak: Int, total: Int, span: CGFloat,
                              size: CGSize, thick: CGFloat, colour: Color) {
        let part = CGFloat(peak) / CGFloat(max(1, total))
        let value = part * span
        let rect = horizontal
            ? CGRect(x: value, y: 0, width: 2, height: thick)
            : CGRect(x: 0, y: size.height - value - 2, width: thick, height: 2)
        context.fill(Path(rect), with: .color(colour))
    }

    private func drawAnalog(_ context: inout GraphicsContext, size: CGSize, look: BoothMeterLook,
                            lit: Int, peak: Int, clipped: Bool) {
        let centre = CGPoint(x: size.width / 2, y: size.height * 0.76)
        let radius = min(size.width * 0.44, size.height * 0.60)
        let off = offColour(look)
        func angle(_ part: Double) -> Angle { .degrees(135 + 270 * part) }
        func arc(_ from: Double, _ to: Double, _ r: CGFloat) -> Path {
            Path { $0.addArc(center: centre, radius: r, startAngle: angle(min(from, to)),
                             endAngle: angle(max(from, to)), clockwise: false) }
        }
        // The dial: its arc, a few marks, and the red zone.
        context.stroke(arc(0, 1, radius), with: .color(off), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        context.stroke(arc(0.80, 1, radius), with: .color(highColour(look)),
                       style: StrokeStyle(lineWidth: 3, lineCap: .butt))
        for index in 0...4 {
            let part = Double(index) / 4
            let turn = angle(part).radians
            let from = CGPoint(x: centre.x + cos(turn) * (radius - 5), y: centre.y + sin(turn) * (radius - 5))
            let to = CGPoint(x: centre.x + cos(turn) * (radius + 1), y: centre.y + sin(turn) * (radius + 1))
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(off), lineWidth: 1)
        }
        let total = max(1, look.segments ?? lamps)
        let fraction = min(1, max(0, CGFloat(lit) / CGFloat(total)))
        let needle = angle(Double(fraction)).radians
        let needleColour = look.needleColor.map { skin.colour($0, deck: zoneDeck) }
            ?? skin.colour(.token("@text"), deck: zoneDeck)
        let from = CGPoint(x: centre.x + cos(needle) * (radius * 0.10), y: centre.y + sin(needle) * (radius * 0.10))
        let to = CGPoint(x: centre.x + cos(needle) * (radius - 4), y: centre.y + sin(needle) * (radius - 4))
        context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(needleColour),
                       style: StrokeStyle(lineWidth: look.needleWidth, lineCap: .round))
        context.fill(Path(ellipseIn: CGRect(x: centre.x - 3, y: centre.y - 3, width: 6, height: 6)),
                     with: .color(needleColour))
        if look.peakHold, peak > 0 {
            let part = Double(peak) / Double(total)
            let mark = angle(part).radians
            let at = CGPoint(x: centre.x + cos(mark) * (radius + 2), y: centre.y + sin(mark) * (radius + 2))
            context.fill(Path(ellipseIn: CGRect(x: at.x - 2, y: at.y - 2, width: 4, height: 4)),
                         with: .color(look.peakColor.map { skin.colour($0, deck: zoneDeck) } ?? needleColour))
        }
        // A needle alone cannot say the mix clips: the clipping lamp stays.
        if clipping != nil {
            let rect = CGRect(x: size.width - 7, y: 2, width: 5, height: 5)
            context.fill(Path(roundedRect: rect, cornerRadius: 1),
                         with: .color(clipped ? highColour(look) : off))
        }
    }
}

// MARK: - The platter

/// The record or the wheel of a deck, turning with the music. A hand on it leads the sound:
/// dragged round, it scratches; on a CD wheel, its rim only pushes or holds the track.
struct Platter: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothZone) private var zone
    @ObservedObject var deck: BoothDeck
    @State private var lastAngle: Double?
    @State private var lastTime = Date()
    @State private var speed = 0.0
    @State private var bending = false
    @State private var release = 0
    /// Seconds of music under one turn: a record at 33 turns a minute.
    static let turn = 60.0 / (100.0 / 3)

    var body: some View {
        let look = skin.platterLook(zone: zone)
        GeometryReader { box in
            let side = min(box.size.width, box.size.height)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: false)) { _ in
                let status = deck.status
                let angle = status.position / Platter.turn * 2 * .pi
                Canvas { context, size in
                    let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2 - 2
                    if look.customized {
                        modernPlatter(&context, centre, radius, angle, status, look)
                    } else if look.kind == .flat {
                        flat(&context, centre, radius, angle)
                    } else if deck.vinyl {
                        vinyl(&context, centre, radius, angle)
                    } else {
                        wheel(&context, centre, radius, angle, status)
                    }
                }
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in touched(drag.location, side: side) }
                .onEnded { _ in let_go() })
            .onHover { restingSince = $0 ? Date() : nil; if !$0 { scrolledAt = .distantPast } }
            .overlay {
                ScrollCatcher { delta in
                    // A scroll that only crosses the record does not scratch what the room hears.
                    guard let since = restingSince, Date().timeIntervalSince(since) > 0.4 || Date().timeIntervalSince(scrolledAt) < 0.5 else { return false }
                    scrolledAt = Date()
                    scrolled(delta)
                    return true
                }
            }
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
    @State private var restingSince: Date?
    @State private var scrolledAt = Date.distantPast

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

    /// A plain disc, the cover in its middle and the mark that shows it turning.
    private func flat(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat, _ angle: Double) {
        context.fill(disc(centre, radius), with: .color(skin.metal.first ?? skin.buttonFace))
        context.fill(disc(centre, radius - 4), with: .color(skin.disc.first ?? skin.buttonFace))
        context.stroke(disc(centre, radius - 4), with: .color(skin.groove), lineWidth: 1)
        label(&context, centre, radius * 0.42, angle)
        context.stroke(disc(centre, radius), with: .color(.black.opacity(0.5)), lineWidth: 1)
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

    // MARK: The new drawing

    private func modernPlatter(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                               _ angle: Double, _ status: DeckStatus, _ look: BoothPlatterLook) {
        switch look.kind {
        case .record:
            if deck.vinyl { modernRecord(&context, centre, radius, angle, look) }
            else { modernWheel(&context, centre, radius, angle, status, look) }
        case .flat:
            modernFlat(&context, centre, radius, angle, look)
        case .jog:
            modernJog(&context, centre, radius, angle, look)
        case .mechanical:
            modernMechanical(&context, centre, radius, angle, look)
        case .segmented:
            modernSegmented(&context, centre, radius, angle, look)
        }
    }

    private func fillShading(_ fill: SkinFill?, _ centre: CGPoint, _ radius: CGFloat,
                             _ fallback: GraphicsContext.Shading) -> GraphicsContext.Shading {
        guard let fill else { return fallback }
        let rect = CGRect(x: centre.x - radius, y: centre.y - radius,
                          width: radius * 2, height: radius * 2)
        return skin.shading(fill, in: rect, deck: deck.number)
    }

    private func firstColour(_ fill: SkinFill?, _ fallback: Color) -> Color {
        guard let fill, let paint = fill.paints.first else { return fallback }
        return skin.colour(paint, deck: deck.number)
    }

    private func rimTicks(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                          _ count: Int, _ angle: Double, _ colour: Color, _ inner: CGFloat) {
        guard count > 0 else { return }
        for tick in 0..<count {
            let turn = Double(tick) / Double(count) * 2 * .pi + angle
            let from = CGPoint(x: centre.x + cos(turn) * (radius - 1), y: centre.y + sin(turn) * (radius - 1))
            let to = CGPoint(x: centre.x + cos(turn) * (radius - inner), y: centre.y + sin(turn) * (radius - inner))
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(colour), lineWidth: 1)
        }
    }

    /// The centre of the record: the cover, a label or nothing, and the mark that shows it turning.
    private func modernCentre(_ context: inout GraphicsContext, _ centre: CGPoint, discRadius: CGFloat,
                              _ angle: Double, _ look: BoothPlatterLook, defaultFraction: CGFloat) {
        let mode = look.center ?? .artwork
        let fraction = look.centerFraction.map { CGFloat($0) } ?? defaultFraction
        let radius = discRadius * fraction
        guard radius > 1 else { return }
        var turning = context
        turning.translateBy(x: centre.x, y: centre.y)
        turning.rotate(by: .radians(angle))
        if mode != .plain {
            let round = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            if mode == .artwork, let cover = deck.cover {
                var clipped = turning
                clipped.clip(to: round)
                clipped.draw(Image(decorative: cover, scale: 1),
                             in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            } else {
                let tint = skin.tint(deck.number)
                turning.fill(round, with: .linearGradient(Gradient(colors: [tint, tint.opacity(0.55)]),
                                                          startPoint: CGPoint(x: -radius, y: -radius),
                                                          endPoint: CGPoint(x: radius, y: radius)))
                turning.draw(Text(deck.letter).font(.system(size: radius * 0.9, weight: .black, design: skin.design)).foregroundColor(.black.opacity(0.35)),
                             at: CGPoint(x: 0, y: -radius * 0.42))
            }
            turning.stroke(round, with: .color(.black.opacity(0.5)), lineWidth: 1)
        }
        // A plain centre still needs the mark that shows the platter turning.
        marker(&turning, mode == .plain ? discRadius * 0.6 : radius, look)
    }

    private func marker(_ context: inout GraphicsContext, _ radius: CGFloat, _ look: BoothPlatterLook) {
        let kind = look.marker ?? .line
        let colour = look.markerColor.map { skin.colour($0, deck: deck.number) } ?? .white.opacity(0.92)
        let size = max(1, look.markerSize ?? 3)
        switch kind {
        case .line:
            context.fill(Path(roundedRect: CGRect(x: -size / 2, y: -radius, width: size, height: radius * 0.42),
                              cornerRadius: size / 2), with: .color(colour))
        case .dot:
            context.fill(Path(ellipseIn: CGRect(x: -size, y: -radius, width: size * 2, height: size * 2)),
                         with: .color(colour))
        case .triangle:
            var path = Path()
            path.move(to: CGPoint(x: 0, y: -radius - size))
            path.addLine(to: CGPoint(x: -size, y: -radius + size))
            path.addLine(to: CGPoint(x: size, y: -radius + size))
            path.closeSubpath()
            context.fill(path, with: .color(colour))
        }
    }

    private func modernGrooves(_ context: inout GraphicsContext, _ centre: CGPoint, _ record: CGFloat,
                               _ angle: Double, _ look: BoothPlatterLook) {
        if let count = look.grooveCount, count == 0 { return }
        let colour = look.grooveColor.map { skin.colour($0, deck: deck.number) } ?? skin.groove
        var grooves = context
        grooves.translateBy(x: centre.x, y: centre.y)
        grooves.rotate(by: .radians(angle))
        let start = record * 0.40, end = record - 2
        guard end > start else { return }
        if let count = look.grooveCount {
            let total = max(0, count)
            for index in 0..<total {
                let ring = start + (end - start) * CGFloat(index) / CGFloat(max(1, total))
                grooves.stroke(Path(ellipseIn: CGRect(x: -ring, y: -ring * 0.995, width: ring * 2, height: ring * 1.99)),
                               with: .color(colour), lineWidth: 0.6)
            }
        } else {
            var ring = start, count = 0
            while ring < end {
                let gap = count % 9 == 8
                grooves.stroke(Path(ellipseIn: CGRect(x: -ring, y: -ring * 0.995, width: ring * 2, height: ring * 1.99)),
                               with: .color(gap ? .black.opacity(0.5) : colour), lineWidth: gap ? 1.4 : 0.6)
                ring += gap ? 3 : 2
                count += 1
            }
        }
    }

    private func modernRecord(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                              _ angle: Double, _ look: BoothPlatterLook) {
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? 7
        context.fill(disc(centre, radius), with: fillShading(look.rimFill, centre, radius,
            .linearGradient(Gradient(colors: skin.metal),
                            startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius),
                            endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius))))
        let tickCount = look.rimTicks ?? 60
        if tickCount > 0 {
            var dots = context
            dots.translateBy(x: centre.x, y: centre.y)
            dots.rotate(by: .radians(angle))
            for dot in 0..<tickCount {
                let turn = Double(dot) / Double(tickCount) * 2 * .pi
                dots.fill(Path(ellipseIn: CGRect(x: cos(turn) * (radius - 3.5) - 1,
                                                 y: sin(turn) * (radius - 3.5) - 1, width: 2, height: 2)),
                          with: .color(.black.opacity(0.45)))
            }
        }
        let record = max(2, radius - rimWidth)
        context.fill(disc(centre, record), with: fillShading(look.discFill, centre, record,
            .radialGradient(Gradient(colors: skin.disc), center: centre,
                            startRadius: record * 0.3, endRadius: record)))
        modernGrooves(&context, centre, record, angle, look)
        // The light of the room on the record: it does not turn.
        for (start, width) in [(-0.55, 0.42), (2.59, 0.42)] {
            let wedge = Path { path in
                path.move(to: centre)
                path.addArc(center: centre, radius: record, startAngle: .radians(start),
                            endAngle: .radians(start + width), clockwise: false)
                path.closeSubpath()
            }
            context.fill(wedge, with: .conicGradient(Gradient(colors: [.clear, .white.opacity(0.13), .clear]),
                                                     center: centre, angle: .radians(start), options: []))
        }
        modernCentre(&context, centre, discRadius: record, angle, look, defaultFraction: 0.36)
        context.fill(disc(centre, 3), with: .color(Color(white: 0.8)))
        context.stroke(disc(centre, record), with: .color(.black.opacity(0.6)), lineWidth: 1)
    }

    private func modernWheel(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                             _ angle: Double, _ status: DeckStatus, _ look: BoothPlatterLook) {
        let tint = skin.tint(deck.number)
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? radius * 0.20
        context.fill(disc(centre, radius), with: fillShading(look.rimFill, centre, radius,
            .conicGradient(Gradient(colors: [skin.metal[0], skin.metal[1], skin.metal[0], skin.metal[1], skin.metal[0]]),
                           center: centre)))
        rimTicks(&context, centre, radius, look.rimTicks ?? 72, angle, .black.opacity(0.32), 8)
        let top = max(2, radius - rimWidth)
        context.fill(disc(centre, top), with: fillShading(look.discFill, centre, top,
            .radialGradient(Gradient(colors: skin.disc), center: centre, startRadius: 0, endRadius: top)))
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
            let spot = Path(ellipseIn: CGRect(x: centre.x + cos(turn) * ringRadius - 1.8,
                                              y: centre.y + sin(turn) * ringRadius - 1.8, width: 3.6, height: 3.6))
            var lit = context
            if bright > 0.5, skin.glow > 0.3 { lit.addFilter(.shadow(color: tint.opacity(skin.glow), radius: 3)) }
            lit.fill(spot, with: .color(tint.opacity(bright)))
        }
        let screen = top * 0.62
        context.fill(disc(centre, screen), with: .color(skin.screen))
        if status.duration > 0 {
            let done = Path { $0.addArc(center: centre, radius: screen - 4, startAngle: .degrees(-90),
                                        endAngle: .degrees(-90 + 360 * status.position / status.duration),
                                        clockwise: false) }
            context.stroke(done, with: .color(tint.opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        modernCentre(&context, centre, discRadius: screen, angle, look, defaultFraction: 0.66)
    }

    private func modernFlat(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                            _ angle: Double, _ look: BoothPlatterLook) {
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? 4
        context.fill(disc(centre, radius), with: fillShading(look.rimFill, centre, radius,
            .color(skin.metal.first ?? skin.buttonFace)))
        if let ticks = look.rimTicks, ticks > 0 {
            rimTicks(&context, centre, radius, ticks, angle, .black.opacity(0.4), 6)
        }
        let inner = max(2, radius - rimWidth)
        context.fill(disc(centre, inner), with: fillShading(look.discFill, centre, inner,
            .color(skin.disc.first ?? skin.buttonFace)))
        context.stroke(disc(centre, inner),
                       with: .color(look.grooveColor.map { skin.colour($0, deck: deck.number) } ?? skin.groove),
                       lineWidth: 1)
        modernCentre(&context, centre, discRadius: inner, angle, look, defaultFraction: 0.42)
        context.stroke(disc(centre, radius), with: .color(.black.opacity(0.5)), lineWidth: 1)
    }

    private func modernJog(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                           _ angle: Double, _ look: BoothPlatterLook) {
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? 9
        context.fill(disc(centre, radius), with: fillShading(look.rimFill, centre, radius,
            .radialGradient(Gradient(colors: skin.metal), center: centre,
                            startRadius: radius * 0.6, endRadius: radius)))
        rimTicks(&context, centre, radius, look.rimTicks ?? 48, angle, .black.opacity(0.4), 7)
        let inner = max(2, radius - rimWidth)
        context.fill(disc(centre, inner), with: fillShading(look.discFill, centre, inner,
            .color(skin.disc.first ?? skin.buttonFace)))
        if look.grooveCount != nil { modernGrooves(&context, centre, inner, angle, look) }
        context.stroke(disc(centre, inner), with: .color(.black.opacity(0.5)), lineWidth: 1)
        modernCentre(&context, centre, discRadius: inner, angle, look, defaultFraction: 0.34)
        context.stroke(disc(centre, radius), with: .color(.black.opacity(0.5)), lineWidth: 1)
    }

    private func modernMechanical(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                                  _ angle: Double, _ look: BoothPlatterLook) {
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? 10
        context.fill(disc(centre, radius), with: fillShading(look.rimFill, centre, radius,
            .linearGradient(Gradient(colors: skin.metal),
                            startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius),
                            endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius))))
        // A double bevel: light outside, dark inside.
        context.stroke(disc(centre, radius - 1), with: .linearGradient(
            Gradient(colors: [.white.opacity(0.5), .clear, .black.opacity(0.5)]),
            startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius),
            endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius)), lineWidth: 2)
        context.stroke(disc(centre, max(2, radius - rimWidth + 1)), with: .linearGradient(
            Gradient(colors: [.black.opacity(0.5), .clear, .white.opacity(0.4)]),
            startPoint: CGPoint(x: centre.x - radius, y: centre.y - radius),
            endPoint: CGPoint(x: centre.x + radius, y: centre.y + radius)), lineWidth: 2)
        // Four decorative screws.
        for index in 0..<4 {
            let turn = Double.pi / 4 + Double(index) * Double.pi / 2
            let at = CGPoint(x: centre.x + cos(turn) * (radius - rimWidth / 2),
                             y: centre.y + sin(turn) * (radius - rimWidth / 2))
            context.fill(Path(ellipseIn: CGRect(x: at.x - 3.5, y: at.y - 3.5, width: 7, height: 7)),
                         with: .linearGradient(Gradient(colors: skin.metal), startPoint: CGPoint(x: at.x - 3, y: at.y - 3),
                                               endPoint: CGPoint(x: at.x + 3, y: at.y + 3)))
            context.stroke(Path { $0.move(to: CGPoint(x: at.x - 3, y: at.y)); $0.addLine(to: CGPoint(x: at.x + 3, y: at.y)) },
                           with: .color(.black.opacity(0.5)), lineWidth: 1)
        }
        let inner = max(2, radius - rimWidth)
        context.fill(disc(centre, inner), with: fillShading(look.discFill, centre, inner,
            .radialGradient(Gradient(colors: skin.disc), center: centre, startRadius: 0, endRadius: inner)))
        if look.grooveCount != nil { modernGrooves(&context, centre, inner, angle, look) }
        modernCentre(&context, centre, discRadius: inner, angle, look, defaultFraction: 0.36)
        context.stroke(disc(centre, radius), with: .color(.black.opacity(0.5)), lineWidth: 1)
    }

    private func modernSegmented(_ context: inout GraphicsContext, _ centre: CGPoint, _ radius: CGFloat,
                                 _ angle: Double, _ look: BoothPlatterLook) {
        let rimWidth = look.rimWidth.map { CGFloat($0) } ?? 9
        let sectors = max(1, (look.rimTicks ?? 0) == 0 ? 24 : (look.rimTicks ?? 24))
        let rim = firstColour(look.rimFill, skin.metal.first ?? skin.buttonFace)
        let inner = max(2, radius - rimWidth)
        for index in 0..<sectors {
            let from = Double(index) / Double(sectors) * 2 * .pi + angle - .pi / 2
            let to = Double(index + 1) / Double(sectors) * 2 * .pi + angle - .pi / 2
            let gap = min(0.05, (to - from) * 0.15)
            var path = Path()
            path.addArc(center: centre, radius: radius, startAngle: .radians(from + gap),
                        endAngle: .radians(to - gap), clockwise: false)
            path.addLine(to: CGPoint(x: centre.x + cos(to - gap) * inner, y: centre.y + sin(to - gap) * inner))
            path.addArc(center: centre, radius: inner, startAngle: .radians(to - gap),
                        endAngle: .radians(from + gap), clockwise: true)
            path.closeSubpath()
            context.fill(path, with: .color(index % 2 == 0 ? rim : rim.opacity(0.55)))
        }
        context.fill(disc(centre, inner), with: fillShading(look.discFill, centre, inner,
            .color(skin.disc.first ?? skin.buttonFace)))
        if look.grooveCount != nil { modernGrooves(&context, centre, inner, angle, look) }
        modernCentre(&context, centre, discRadius: inner, angle, look, defaultFraction: 0.36)
        context.stroke(disc(centre, radius), with: .color(.black.opacity(0.5)), lineWidth: 1)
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
    /// Where the track stood when a hand that moves it in silence came down.
    @State private var heldAt = 0.0
    /// Since when the pointer rests on the picture: a scroll that only crosses it does not move what the room hears.
    @State private var restingSince: Date?
    @State private var scrolledAt = Date.distantPast
    @State private var lastTime = Date()
    @State private var speed = 0.0
    @State private var release = 0

    var body: some View {
        GeometryReader { box in
            let look = skin.waveformLook(role: .scrolling, deck: deck.number)
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                let status = deck.status
                Canvas { context, size in
                    if look.customized {
                        modernDraw(&context, size, status, look)
                    } else {
                        draw(&context, size, status)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    guard deck.track != nil else { return }
                    // Without scratch the track follows the hand in silence: the place under the line when the hand came down, moved by as much as the picture.
                    if !deck.waveScratch {
                        // The record is held still meanwhile: a track that plays would be heard in shreds at every move.
                        if lastX == nil { lastX = drag.startLocation.x; heldAt = deck.status.position; deck.booth.engine.hold(deck.number, true) }
                        deck.seek(to: max(0, heldAt + Double(drag.startLocation.x - drag.location.x) / Double(max(1, box.size.width)) * span))
                        return
                    }
                    let now = Date()
                    guard let before = lastX else { lastX = drag.location.x; lastTime = now; speed = 0; deck.booth.engine.scratch(deck.number, touching: true, speed: 0); return }
                    let elapsed = max(0.004, now.timeIntervalSince(lastTime))
                    // The sound follows the picture: dragged left, the track goes forward.
                    let wanted = Double(before - drag.location.x) / Double(box.size.width) * span * max(0.2, deck.tempo) / elapsed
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
                .onEnded { _ in lastX = nil; release += 1; deck.booth.engine.scratch(deck.number, touching: false); deck.booth.engine.hold(deck.number, false) })
            // Before the catcher is laid over, as on the platter: set on the catcher itself, it made it take the
            // clicks, and the picture could not be dragged.
            .onHover { restingSince = $0 ? Date() : nil; if !$0 { scrolledAt = .distantPast } }
            .overlay {
                // Two fingers sideways move the track as a hand on the picture does; up and down is left to the page.
                ScrollCatcher(sideways: { delta in
                    guard deck.track != nil, lastX == nil else { return false }
                    if !deck.waveScratch {
                        // Held still while the fingers move it, and let go a moment after they stop.
                        deck.booth.engine.hold(deck.number, true)
                        deck.seek(to: max(0, deck.status.position - Double(delta) / Double(max(1, box.size.width)) * span))
                        release += 1
                        let mine = release
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            guard release == mine, lastX == nil else { return }
                            deck.booth.engine.hold(deck.number, false)
                        }
                        return true
                    }
                    let now = Date()
                    // Only a gesture begun on the picture gets here: no wait is asked of the pointer first.
                    scrolledAt = now
                    let elapsed = min(0.05, max(0.004, now.timeIntervalSince(lastTime)))
                    lastTime = now
                    let wanted = Double(-delta) / Double(max(1, box.size.width)) * span * max(0.2, deck.tempo) / elapsed
                    speed += (wanted - speed) * 0.6
                    deck.booth.engine.scratch(deck.number, touching: true, speed: speed)
                    release += 1
                    let mine = release
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                        guard release == mine, lastX == nil else { return }
                        speed = 0
                        deck.booth.engine.scratch(deck.number, touching: false)
                    }
                    return true
                }, ended: {
                    guard lastX == nil, speed != 0 else { return }
                    release += 1; speed = 0
                    deck.booth.engine.scratch(deck.number, touching: false)
                }) { _ in false }
            }
        }
        .boothScreen(radius: min(8, skin.corner))
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ status: DeckStatus) {
        let tint = skin.tint(deck.number)
        let middle = size.height / 2, width = size.width
        guard let wave = deck.wave, deck.track != nil else {
            context.draw(Text(L("Deck %@: no track", deck.letter)).font(.system(size: 12, weight: .semibold, design: skin.design)).foregroundColor(skin.dim), at: CGPoint(x: width / 2, y: middle))
            return
        }
        // The width is seconds as they are heard: slowed down or sped up, a track shows its beats where they will sound,
        // so that two tracks brought to the same tempo show theirs the same distance apart.
        let span = self.span * max(0.2, deck.tempo)
        let perPoint = span * WaveData.perSecond / Double(width)
        let first = status.position * WaveData.perSecond - Double(width) / 2 * perPoint
        // Zoomed out, several slots of the wave fall on one point: they are drawn as one bar, the loudest of them,
        // cut at the same places of the track whatever the instant so that the picture slides without shimmering.
        let step = max(1, Int((1.5 * perPoint).rounded(.up)))
        let start = Int((first / Double(step)).rounded(.down)) * step, count = (Int(span * WaveData.perSecond) / step + 2) * step
        let slice = wave.slice(from: start, count: count)
        let shift = CGFloat((Double(start) - first) / perPoint)
        // A quiet outline of the whole sound in the colour of the deck; inside it the basses, the mids and the highs,
        // each at its own height; and a bright line where the sound jumps up: the hits one aligns by eye.
        var whole = Path(), low = Path(), mid = Path(), high = Path(), hits = Path()
        let slot = CGFloat(Double(step) / perPoint)
        // What is stored is a square root, which makes loud music one solid block: it is opened up again.
        func height(_ value: UInt8) -> CGFloat { CGFloat(pow(Double(value) / 255, 1.7)) * (middle - 2) }
        var index = 0, before: CGFloat = -1
        while index < count {
            var loud: UInt8 = 0, deep: UInt8 = 0, band: UInt8 = 0, bright: UInt8 = 0
            for inner in index..<index + step {
                loud = max(loud, slice.loud[inner]); deep = max(deep, slice.low[inner])
                band = max(band, slice.mid[inner]); bright = max(bright, slice.high[inner])
            }
            let all = height(loud)
            if loud > 0 {
                let x = shift + CGFloat(index / step) * slot, wide = max(1, slot)
                whole.addRect(CGRect(x: x, y: middle - all, width: wide, height: all * 2))
                let bass = min(all, height(deep))
                low.addRect(CGRect(x: x, y: middle - bass, width: wide, height: bass * 2))
                let middleBand = min(all, height(band)) * 0.7
                mid.addRect(CGRect(x: x, y: middle - middleBand, width: wide, height: middleBand * 2))
                let top = min(middleBand, height(bright) * 0.45)
                high.addRect(CGRect(x: x, y: middle - top, width: wide, height: top * 2))
                if before >= 0, all - before > (middle - 2) * 0.22 { hits.addRect(CGRect(x: x, y: middle - all, width: 1.5, height: all * 2)) }
            }
            before = all
            index += step
        }
        // The loop, behind the sound.
        func x(of seconds: Double) -> CGFloat { width / 2 + CGFloat((seconds - status.position) / span) * width }
        if let loop = deck.loop {
            let from = x(of: loop.lowerBound), to = x(of: loop.upperBound)
            context.fill(Path(CGRect(x: from, y: 0, width: to - from, height: size.height)), with: .color(skin.accent.opacity(0.22)))
        }
        context.fill(whole, with: .color(tint.opacity(0.32)))
        context.fill(low, with: .color(skin.waveLow.opacity(0.85)))
        context.fill(mid, with: .color(skin.waveMid.opacity(0.9)))
        context.fill(high, with: .color(skin.waveHigh.opacity(0.9)))
        context.fill(hits, with: .color(skin.text.opacity(0.9)))
        // The beats: a thin line each, a stronger one every four.
        if let grid = deck.grid {
            var beat = (grid.beat(at: status.position - span / 2)).rounded(.up)
            let last = grid.beat(at: status.position + span / 2)
            while beat <= last {
                let at = x(of: grid.time(ofBeat: beat))
                let bar = Int(beat) % 4 == 0
                if grid.time(ofBeat: beat) >= 0 {
                    context.fill(Path(CGRect(x: at, y: bar ? 0 : size.height * 0.12, width: 1, height: bar ? size.height : size.height * 0.76)), with: .color(skin.text.opacity(bar ? 0.55 : 0.22)))
                    // Each bar carries its number, to count along with the music.
                    if bar, at > 24, at < width - 16 {
                        context.draw(Text("\(Int(beat) / 4 + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(skin.text.opacity(0.7)), at: CGPoint(x: at + 4, y: size.height - 7), anchor: .leading)
                    }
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

    /// The drawing of the waveform family: background, grid, signal, loop, cue and marks, playhead.
    /// It reads the same slice of the wave once, like the drawing of version 1.
    private func modernDraw(_ context: inout GraphicsContext, _ size: CGSize, _ status: DeckStatus,
                            _ look: BoothWaveformLook) {
        let tint = skin.tint(deck.number)
        let middle = size.height / 2, width = size.width
        guard let wave = deck.wave, deck.track != nil else {
            context.draw(Text(L("Deck %@: no track", deck.letter)).font(.system(size: 12, weight: .semibold, design: skin.design)).foregroundColor(skin.dim), at: CGPoint(x: width / 2, y: middle))
            return
        }
        var canvas = context
        let span = self.span * max(0.2, deck.tempo)
        let perPoint = span * WaveData.perSecond / Double(width)
        let first = status.position * WaveData.perSecond - Double(width) / 2 * perPoint
        let step = max(1, Int((1.5 * perPoint).rounded(.up)))
        let start = Int((first / Double(step)).rounded(.down)) * step
        let count = (Int(span * WaveData.perSecond) / step + 2) * step
        let slice = wave.slice(from: start, count: count)
        let shift = CGFloat((Double(start) - first) / perPoint)
        let slot = CGFloat(Double(step) / perPoint)
        func height(_ value: UInt8) -> CGFloat { CGFloat(pow(Double(value) / 255, 1.7)) * (middle - 2) }
        func x(of seconds: Double) -> CGFloat { width / 2 + CGFloat((seconds - status.position) / span) * width }
        func colour(_ paint: SkinPaint) -> Color { skin.colour(paint, deck: deck.number) }
        let signal = look.colorMode == .monochrome ? colour(look.lineColor) : tint
        let lineStyle = StrokeStyle(lineWidth: look.lineWidth, lineCap: .round, lineJoin: .round)

        if let background = look.background {
            canvas.fill(Path(CGRect(origin: .zero, size: size)),
                        with: skin.shading(background, in: CGRect(origin: .zero, size: size),
                                           deck: deck.number))
        }
        if let grid = deck.grid, look.grid != BoothWaveformGrid.none {
            let onlyBars = look.grid == BoothWaveformGrid.bars
            let gridColour = look.gridColor.map(colour) ?? skin.text
            var beat = (grid.beat(at: status.position - span / 2)).rounded(.up)
            let last = grid.beat(at: status.position + span / 2)
            while beat <= last {
                let time = grid.time(ofBeat: beat)
                if time >= 0 {
                    let bar = Int(beat) % 4 == 0
                    if !onlyBars || bar {
                        let opacity = look.gridOpacity ?? (bar ? 0.55 : 0.22)
                        let at = x(of: time)
                        canvas.fill(Path(CGRect(x: at, y: bar ? 0 : size.height * 0.12, width: 1,
                                                height: bar ? size.height : size.height * 0.76)),
                                    with: .color(gridColour.opacity(opacity)))
                        if bar, look.grid == nil, at > 24, at < width - 16 {
                            canvas.draw(Text("\(Int(beat) / 4 + 1)").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(skin.text.opacity(0.7)), at: CGPoint(x: at + 4, y: size.height - 7), anchor: .leading)
                        }
                    }
                }
                beat += 1
            }
        }

        func drawFilled() {
            var whole = Path(), low = Path(), mid = Path(), high = Path(), hits = Path()
            var index = 0, before: CGFloat = -1
            while index < count {
                var loud: UInt8 = 0, deep: UInt8 = 0, band: UInt8 = 0, bright: UInt8 = 0
                for inner in index..<index + step {
                    loud = max(loud, slice.loud[inner]); deep = max(deep, slice.low[inner])
                    band = max(band, slice.mid[inner]); bright = max(bright, slice.high[inner])
                }
                let all = height(loud)
                if loud > 0 {
                    let at = shift + CGFloat(index / step) * slot, wide = max(1, slot)
                    let reflected: CGFloat = look.mirror ? 2 : 1
                    whole.addRect(CGRect(x: at, y: middle - all, width: wide, height: all * reflected))
                    let bass = min(all, height(deep))
                    low.addRect(CGRect(x: at, y: middle - bass, width: wide, height: bass * reflected))
                    let middleBand = min(all, height(band)) * 0.7
                    mid.addRect(CGRect(x: at, y: middle - middleBand, width: wide, height: middleBand * reflected))
                    let top = min(middleBand, height(bright) * 0.45)
                    high.addRect(CGRect(x: at, y: middle - top, width: wide, height: top * reflected))
                    if before >= 0, all - before > (middle - 2) * 0.22 {
                        hits.addRect(CGRect(x: at, y: middle - all, width: 1.5, height: all * reflected))
                    }
                }
                before = all
                index += step
            }
            switch look.colorMode {
            case .spectrum:
                canvas.fill(whole, with: .color(tint.opacity(0.32)))
                canvas.fill(low, with: .color(skin.waveLow.opacity(0.85)))
                canvas.fill(mid, with: .color(skin.waveMid.opacity(0.9)))
                canvas.fill(high, with: .color(skin.waveHigh.opacity(0.9)))
                canvas.fill(hits, with: .color(skin.text.opacity(0.9)))
            case .deck, .monochrome:
                canvas.fill(whole, with: .color(signal.opacity(0.85)))
            }
        }

        func drawLine() {
            var low = Path(), mid = Path(), high = Path(), whole = Path()
            var lowBack = Path(), midBack = Path(), highBack = Path(), wholeBack = Path()
            var started = false
            var index = 0
            while index < count {
                var loud: UInt8 = 0, deep: UInt8 = 0, band: UInt8 = 0, bright: UInt8 = 0
                for inner in index..<index + step {
                    loud = max(loud, slice.loud[inner]); deep = max(deep, slice.low[inner])
                    band = max(band, slice.mid[inner]); bright = max(bright, slice.high[inner])
                }
                let at = shift + CGFloat(index / step) * slot
                let all = height(loud)
                let bass = min(all, height(deep))
                let middleBand = min(all, height(band)) * 0.7
                let top = min(middleBand, height(bright) * 0.45)
                if started {
                    whole.addLine(to: CGPoint(x: at, y: middle - all))
                    low.addLine(to: CGPoint(x: at, y: middle - bass))
                    mid.addLine(to: CGPoint(x: at, y: middle - middleBand))
                    high.addLine(to: CGPoint(x: at, y: middle - top))
                    if look.mirror {
                        wholeBack.addLine(to: CGPoint(x: at, y: middle + all))
                        lowBack.addLine(to: CGPoint(x: at, y: middle + bass))
                        midBack.addLine(to: CGPoint(x: at, y: middle + middleBand))
                        highBack.addLine(to: CGPoint(x: at, y: middle + top))
                    }
                } else {
                    whole.move(to: CGPoint(x: at, y: middle - all))
                    low.move(to: CGPoint(x: at, y: middle - bass))
                    mid.move(to: CGPoint(x: at, y: middle - middleBand))
                    high.move(to: CGPoint(x: at, y: middle - top))
                    if look.mirror {
                        wholeBack.move(to: CGPoint(x: at, y: middle + all))
                        lowBack.move(to: CGPoint(x: at, y: middle + bass))
                        midBack.move(to: CGPoint(x: at, y: middle + middleBand))
                        highBack.move(to: CGPoint(x: at, y: middle + top))
                    }
                    started = true
                }
                index += step
            }
            switch look.colorMode {
            case .spectrum:
                canvas.stroke(whole, with: .color(tint.opacity(0.32)), style: lineStyle)
                canvas.stroke(low, with: .color(skin.waveLow.opacity(0.9)), style: lineStyle)
                canvas.stroke(mid, with: .color(skin.waveMid.opacity(0.9)), style: lineStyle)
                canvas.stroke(high, with: .color(skin.waveHigh.opacity(0.9)), style: lineStyle)
                if look.mirror {
                    canvas.stroke(wholeBack, with: .color(tint.opacity(0.32)), style: lineStyle)
                    canvas.stroke(lowBack, with: .color(skin.waveLow.opacity(0.9)), style: lineStyle)
                    canvas.stroke(midBack, with: .color(skin.waveMid.opacity(0.9)), style: lineStyle)
                    canvas.stroke(highBack, with: .color(skin.waveHigh.opacity(0.9)), style: lineStyle)
                }
            case .deck, .monochrome:
                canvas.stroke(whole, with: .color(signal), style: lineStyle)
                if look.mirror { canvas.stroke(wholeBack, with: .color(signal), style: lineStyle) }
            }
        }

        func drawBars() {
            let needed = max(step, Int(((Double(look.barWidth) + Double(look.barGap)) * perPoint).rounded()))
            let wide = max(1, min(look.barWidth, CGFloat(Double(needed) / perPoint)))
            let reflected: CGFloat = look.mirror ? 2 : 1
            var index = 0
            while index < count {
                var loud: UInt8 = 0, deep: UInt8 = 0, band: UInt8 = 0, bright: UInt8 = 0
                let end = min(count, index + needed)
                for inner in index..<end {
                    loud = max(loud, slice.loud[inner]); deep = max(deep, slice.low[inner])
                    band = max(band, slice.mid[inner]); bright = max(bright, slice.high[inner])
                }
                do {
                    let at = shift + CGFloat(index) / CGFloat(perPoint)
                    // A quiet passage keeps a thin trace, as the filled drawing does.
                    let all = max(0.75, height(loud))
                    canvas.fill(Path(CGRect(x: at, y: middle - all, width: wide, height: all * reflected)),
                                with: .color(look.colorMode == .spectrum
                                             ? skin.waveLow.opacity(0.85) : signal.opacity(0.85)))
                    if look.colorMode == .spectrum {
                        let bass = min(all, height(deep))
                        canvas.fill(Path(CGRect(x: at, y: middle - bass, width: wide, height: bass * reflected)),
                                    with: .color(skin.waveMid.opacity(0.9)))
                        let top = min(bass, height(bright) * 0.45)
                        canvas.fill(Path(CGRect(x: at, y: middle - top, width: wide, height: top * reflected)),
                                    with: .color(skin.waveHigh.opacity(0.9)))
                    }
                }
                index += needed
            }
        }

        switch look.kind {
        case .filled: drawFilled()
        case .line: drawLine()
        case .bars: drawBars()
        }

        // The loop, over the signal.
        if let loop = deck.loop {
            let from = x(of: loop.lowerBound), to = x(of: loop.upperBound)
            let loopColour = look.loopColor.map(colour) ?? skin.accent
            canvas.fill(Path(CGRect(x: from, y: 0, width: to - from, height: size.height)),
                        with: .color(loopColour.opacity(0.22)))
        }
        // Cue and marks always show: a skin changes their colour, not their presence.
        let cueColour = look.cueColor.map(colour) ?? skin.accent
        func flag(_ seconds: Double, _ ink: Color, _ text: String) {
            let at = x(of: seconds)
            guard at > -20, at < width + 20 else { return }
            canvas.fill(Path(CGRect(x: at - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(ink))
            canvas.fill(Path(roundedRect: CGRect(x: at, y: 0, width: 13, height: 12), cornerRadius: 2), with: .color(ink))
            canvas.draw(Text(text).font(.system(size: 8, weight: .black)).foregroundColor(.black), at: CGPoint(x: at + 6.5, y: 6))
        }
        flag(deck.cue, cueColour, "C")
        for (slot, mark) in deck.marks.enumerated() {
            if let mark { flag(mark, Platter.markColours[slot], "\(slot + 1)") }
        }

        // Where the needle is.
        let playheadColour = look.playheadColor.map(colour) ?? tint
        var needle = canvas
        if skin.glow > 0.3 { needle.addFilter(.shadow(color: playheadColour.opacity(skin.glow), radius: 4)) }
        let playheadWidth = look.playheadWidth ?? 2
        if look.playheadStyle == .line || look.playheadStyle == .line_triangle {
            needle.fill(Path(CGRect(x: width / 2 - playheadWidth / 2, y: 0, width: playheadWidth, height: size.height)),
                        with: .color(playheadColour))
        }
        if look.playheadStyle == .triangle || look.playheadStyle == .line_triangle {
            var triangle = Path()
            triangle.move(to: CGPoint(x: width / 2 - 6, y: 0))
            triangle.addLine(to: CGPoint(x: width / 2 + 6, y: 0))
            triangle.addLine(to: CGPoint(x: width / 2, y: 9))
            triangle.closeSubpath()
            needle.fill(triangle, with: .color(playheadColour))
        }
        canvas.draw(Text(deck.letter).font(.system(size: 10, weight: .black, design: skin.design)).foregroundColor(tint), at: CGPoint(x: 10, y: 9))
        context = canvas
    }
}

extension Platter {
    /// Eight marks, each with its colour whatever its name.
    static let markColours: [Color] = [
        Color(red: 1.0, green: 0.35, blue: 0.35), Color(red: 0.35, green: 0.85, blue: 0.45),
        Color(red: 0.35, green: 0.65, blue: 1.0), Color(red: 1.0, green: 0.80, blue: 0.25),
        Color(red: 1.0, green: 0.55, blue: 0.20), Color(red: 0.70, green: 0.45, blue: 1.0),
        Color(red: 0.20, green: 0.85, blue: 0.85), Color(red: 0.90, green: 0.50, blue: 0.75),
    ]
    /// The six colours of a track's sheet in the music table.
    static let trackColours: [Color] = [
        Color(red: 0.95, green: 0.35, blue: 0.35), Color(red: 0.95, green: 0.62, blue: 0.20),
        Color(red: 0.90, green: 0.85, blue: 0.25), Color(red: 0.35, green: 0.80, blue: 0.45),
        Color(red: 0.35, green: 0.62, blue: 0.95), Color(red: 0.70, green: 0.45, blue: 0.95),
    ]
}

/// The whole track at a glance: what is played is dimmed, a click goes there.
struct OverviewWave: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck
    @State private var dragging = false

    var body: some View {
        GeometryReader { box in
            let look = skin.waveformLook(role: .overview, deck: deck.number)
            TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
                let status = deck.status
                Canvas { context, size in
                    if look.customized {
                        modernDraw(&context, size, status, look)
                    } else {
                        legacyDraw(&context, size, status)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let duration = deck.status.duration
                // The deck is silent while its place is dragged: a track sought many times a second only makes noise.
                if !dragging { dragging = true; deck.booth.engine.hold(deck.number, true) }
                if duration > 0 { deck.seek(to: Double(min(1, max(0, drag.location.x / box.size.width))) * duration) }
            }.onEnded { _ in dragging = false; deck.booth.engine.hold(deck.number, false) })
        }
        .onDisappear { if dragging { dragging = false; deck.booth.engine.hold(deck.number, false) } }
        .boothScreen(radius: 4, border: false, clip: false)
    }

    /// The drawing of version 1, verbatim.
    private func legacyDraw(_ context: inout GraphicsContext, _ size: CGSize, _ status: DeckStatus) {
        guard let wave = deck.wave, status.duration > 0 else { return }
        var canvas = context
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
        canvas.fill(played, with: .color(skin.dim.opacity(0.45)))
        canvas.fill(ahead, with: .color(skin.tint(deck.number)))
        canvas.fill(bright, with: .color(skin.waveHigh.opacity(0.8)))
        func line(_ seconds: Double, _ colour: Color) {
            canvas.fill(Path(CGRect(x: size.width * CGFloat(seconds / status.duration) - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(colour))
        }
        if let loop = deck.loop {
            let from = size.width * CGFloat(loop.lowerBound / status.duration), to = size.width * CGFloat(loop.upperBound / status.duration)
            canvas.fill(Path(CGRect(x: from, y: 0, width: max(2, to - from), height: size.height)), with: .color(skin.accent.opacity(0.35)))
        }
        line(deck.cue, skin.accent)
        for (slot, mark) in deck.marks.enumerated() { if let mark { line(mark, Platter.markColours[slot]) } }
        canvas.fill(Path(CGRect(x: size.width * CGFloat(done) - 1, y: 0, width: 2, height: size.height)), with: .color(skin.text))
        context = canvas
    }

    /// The drawing of the waveform family: background, grid, signal, loop, cue and marks, playhead.
    private func modernDraw(_ context: inout GraphicsContext, _ size: CGSize, _ status: DeckStatus,
                            _ look: BoothWaveformLook) {
        guard let wave = deck.wave, status.duration > 0 else { return }
        var canvas = context
        let tint = skin.tint(deck.number)
        let middle = size.height / 2
        let columns = max(1, Int(size.width / 2))
        let slice = wave.overview(columns: columns, total: Int(status.duration * WaveData.perSecond))
        let done = status.position / status.duration
        func colour(_ paint: SkinPaint) -> Color { skin.colour(paint, deck: deck.number) }
        let signal = look.colorMode == .monochrome ? colour(look.lineColor) : tint
        let playedOpacity = look.playedOpacity ?? 0.45
        let unplayedOpacity = look.unplayedOpacity ?? 1

        if let background = look.background {
            canvas.fill(Path(CGRect(origin: .zero, size: size)),
                        with: skin.shading(background, in: CGRect(origin: .zero, size: size),
                                           deck: deck.number))
        }
        // The whole-track curve has no grid today: it draws one only when the skin asks for it.
        if let grid = deck.grid, let gridStyle = look.grid, gridStyle != BoothWaveformGrid.none {
            let onlyBars = gridStyle == BoothWaveformGrid.bars
            let gridColour = look.gridColor.map(colour) ?? skin.text
            var beat = (grid.beat(at: 0)).rounded(.up)
            let last = grid.beat(at: status.duration)
            while beat <= last {
                let time = grid.time(ofBeat: beat)
                if time >= 0, time <= status.duration {
                    let bar = Int(beat) % 4 == 0
                    if !onlyBars || bar {
                        let opacity = look.gridOpacity ?? (bar ? 0.55 : 0.22)
                        let at = size.width * CGFloat(time / status.duration)
                        canvas.fill(Path(CGRect(x: at, y: bar ? 0 : size.height * 0.12, width: 1,
                                                height: bar ? size.height : size.height * 0.76)),
                                    with: .color(gridColour.opacity(opacity)))
                    }
                }
                beat += 1
            }
        }

        switch look.kind {
        case .filled:
            var played = Path(), ahead = Path(), bright = Path()
            let wide: CGFloat = 1.4
            for column in 0..<columns {
                let height = max(1, CGFloat(slice.loud[column]) / 255 * size.height)
                let y = look.mirror ? (size.height - height) / 2 : middle - height
                let bar = CGRect(x: CGFloat(column) * 2, y: y, width: wide,
                                 height: look.mirror ? height : height)
                if Double(column) / Double(columns) < done { played.addRect(bar) } else {
                    ahead.addRect(bar)
                    if look.colorMode == .spectrum {
                        let top = min(height, CGFloat(slice.high[column]) / 255 * size.height * 0.5)
                        bright.addRect(CGRect(x: CGFloat(column) * 2, y: look.mirror ? (size.height - top) / 2 : middle - top,
                                              width: wide, height: top))
                    }
                }
            }
            switch look.colorMode {
            case .spectrum:
                canvas.fill(played, with: .color(skin.dim.opacity(Double(playedOpacity))))
                canvas.fill(ahead, with: .color(tint.opacity(Double(unplayedOpacity))))
                canvas.fill(bright, with: .color(skin.waveHigh.opacity(0.8 * Double(unplayedOpacity))))
            case .deck, .monochrome:
                canvas.fill(played, with: .color(signal.opacity(Double(playedOpacity))))
                canvas.fill(ahead, with: .color(signal.opacity(Double(unplayedOpacity))))
            }
        case .bars:
            let stepColumns = max(1, Int(((Double(look.barWidth) + Double(look.barGap)) / 2).rounded()))
            let wide = max(1, look.barWidth)
            var column = 0
            while column < columns {
                let end = min(columns, column + stepColumns)
                var loud: UInt8 = 0, high: UInt8 = 0
                for index in column..<end {
                    loud = max(loud, slice.loud[index]); high = max(high, slice.high[index])
                }
                if loud > 0 {
                    let height = max(1, CGFloat(loud) / 255 * size.height)
                    let played = Double(column) / Double(columns) < done
                    let opacity = played ? Double(playedOpacity) : Double(unplayedOpacity)
                    let ink = look.colorMode == .spectrum ? skin.waveLow : signal
                    canvas.fill(Path(CGRect(x: CGFloat(column) * 2, y: look.mirror ? (size.height - height) / 2 : middle - height,
                                            width: wide, height: height)),
                                with: .color(ink.opacity(opacity)))
                    if look.colorMode == .spectrum, !played {
                        let top = min(height, CGFloat(high) / 255 * size.height * 0.5)
                        canvas.fill(Path(CGRect(x: CGFloat(column) * 2, y: (size.height - top) / 2, width: wide, height: top)),
                                    with: .color(skin.waveHigh.opacity(0.9)))
                    }
                }
                column += stepColumns
            }
        case .line:
            var path = Path(), back = Path()
            var started = false
            for column in 0..<columns {
                let height = max(1, CGFloat(slice.loud[column]) / 255 * size.height)
                let at = CGFloat(column) * 2
                if started {
                    path.addLine(to: CGPoint(x: at, y: middle - height))
                    if look.mirror { back.addLine(to: CGPoint(x: at, y: middle + height)) }
                } else {
                    path.move(to: CGPoint(x: at, y: middle - height))
                    if look.mirror { back.move(to: CGPoint(x: at, y: middle + height)) }
                    started = true
                }
            }
            let style = StrokeStyle(lineWidth: look.lineWidth, lineCap: .round, lineJoin: .round)
            let head = size.width * CGFloat(done)
            var playedPart = canvas, aheadPart = canvas
            playedPart.clip(to: Path(CGRect(x: 0, y: 0, width: head, height: size.height)))
            aheadPart.clip(to: Path(CGRect(x: head, y: 0, width: max(0, size.width - head), height: size.height)))
            playedPart.stroke(path, with: .color(signal.opacity(Double(playedOpacity))), style: style)
            aheadPart.stroke(path, with: .color(signal.opacity(Double(unplayedOpacity))), style: style)
            if look.mirror {
                playedPart.stroke(back, with: .color(signal.opacity(Double(playedOpacity))), style: style)
                aheadPart.stroke(back, with: .color(signal.opacity(Double(unplayedOpacity))), style: style)
            }
        }

        // The loop, over the signal.
        if let loop = deck.loop {
            let from = size.width * CGFloat(loop.lowerBound / status.duration)
            let to = size.width * CGFloat(loop.upperBound / status.duration)
            let loopColour = look.loopColor.map(colour) ?? skin.accent
            canvas.fill(Path(CGRect(x: from, y: 0, width: max(2, to - from), height: size.height)),
                        with: .color(loopColour.opacity(0.35)))
        }
        // Cue and marks always show.
        let cueColour = look.cueColor.map(colour) ?? skin.accent
        func line(_ seconds: Double, _ ink: Color) {
            canvas.fill(Path(CGRect(x: size.width * CGFloat(seconds / status.duration) - 0.75, y: 0,
                                    width: 1.5, height: size.height)), with: .color(ink))
        }
        line(deck.cue, cueColour)
        for (slot, mark) in deck.marks.enumerated() {
            if let mark { line(mark, Platter.markColours[slot]) }
        }
        // Where the needle is.
        let playheadColour = look.playheadColor.map(colour) ?? skin.text
        var needle = canvas
        if skin.glow > 0.3 { needle.addFilter(.shadow(color: playheadColour.opacity(skin.glow), radius: 4)) }
        let playheadWidth = look.playheadWidth ?? 2
        let head = size.width * CGFloat(done)
        if look.playheadStyle == .line || look.playheadStyle == .line_triangle {
            needle.fill(Path(CGRect(x: head - playheadWidth / 2, y: 0, width: playheadWidth, height: size.height)),
                        with: .color(playheadColour))
        }
        if look.playheadStyle == .triangle || look.playheadStyle == .line_triangle {
            var triangle = Path()
            triangle.move(to: CGPoint(x: head - 6, y: 0))
            triangle.addLine(to: CGPoint(x: head + 6, y: 0))
            triangle.addLine(to: CGPoint(x: head, y: 9))
            triangle.closeSubpath()
            needle.fill(triangle, with: .color(playheadColour))
        }
        context = canvas
    }
}
