import SwiftUI
import TuneMenderCore

/// The mixing booth, over the whole window: the two tracks sliding by, a deck on each side of the
/// mixer, the line that leads from one track to the next, and under them the music to pick from.
struct BoothView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var booth: Booth
    @ObservedObject private var skins = BoothSkins.shared
    @StateObject private var library = BoothLibrary()
    @State private var tab = BoothTab(rawValue: ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_TAB"] ?? "") ?? .library
    @State private var keys: Any?
    @State private var keyboard = BoothKeyboard()
    /// The guide, the keys or the settings: one window at a time, over the booth.
    @State private var sheet = BoothSheetKind.captured?.kind
    @State private var dragFrom: Double?
    @State private var overHandle = false
    /// The skin whose lower part was already folded or left open, so that reopening it stays a choice.
    @State private var placedSkin: String?

    var body: some View {
        let skin = skins.resolved(booth.skinID)
        GeometryReader { box in
            // Simple always shows the pair; advanced may show one deck across the booth. The view of a
            // single deck keeps its own rule for the mixer and the waveforms (spec 056).
            let oneDeck = booth.simple ? nil : booth.deckView.deckNumber
            // Simple has its own page, and the view of one deck keeps the rule of spec 056.
            let layoutApplies = !booth.simple && oneDeck == nil
            let wavesPlacement: BoothWavesPlacement = layoutApplies ? skin.wavesPlacement : .top
            let mixerPlacement: BoothMixerPlacement = layoutApplies ? skin.mixerPlacement : .centre
            let plan = BoothPlan(size: box.size, simple: booth.simple, share: booth.lowerShare,
                                 wanted: booth.libraryShown, forced: booth.libraryForced || booth.decks.allSatisfy { $0.track == nil },
                                 controls: skin.controlScale, mixer: mixerPlacement, waves: wavesPlacement,
                                 gap: skin.gapScale, waveHeight: skin.waveScale,
                                 platter: skin.platterScale, libraryFraction: skin.libraryFraction)
            let k = plan.drawn
            let controls = skin.controlScale
            let mixerWidth = (booth.simple ? min(400 * k, max(340 * k, plan.inner.width * 0.27)) : 476 * k) * controls
            let _ = (library.visible = plan.lower != nil)
            VStack(spacing: 8 * plan.gap) {
                // The booth: drawn as large as its part of the window allows, and whole. In a window too small for
                // buttons a hand can take, it is laid out at the smallest size that works and shrunk as one picture.
                VStack(spacing: 8 * plan.gap) {
                    top(skin, plan.top).environment(\.boothScale, plan.top)
                    if wavesPlacement == .top { wavePair(skin, plan) }
                    decksRow(skin, plan, mixerWidth: mixerWidth, oneDeck: oneDeck)
                    if mixerPlacement == .bottom { MixerView(band: true).frame(height: plan.mixerBand) }
                    if wavesPlacement == .bottom { wavePair(skin, plan) }
                    TransitionBar().frame(height: 50 * k * controls)
                    if plan.lower == nil { Spacer(minLength: 0) }
                }
                .environment(\.boothScale, k)
                .environment(\.boothGap, plan.gap)
                .environment(\.boothPlatterScale, plan.platter)
                .frame(width: plan.inner.width, height: plan.inner.height, alignment: .top)
                .scaleEffect(plan.shrink, anchor: .top)
                .frame(width: box.size.width - 20, height: plan.booth, alignment: .top)
                if let lower = plan.lower {
                    separator(skin, plan: plan, height: box.size.height)
                    bottom(skin, single: oneDeck != nil).frame(maxWidth: .infinity).frame(height: lower)
                        .environment(\.boothScale, plan.lowerScale)
                }
            }
            .padding(10)
            .frame(width: box.size.width, height: box.size.height, alignment: .top)
            .overlay { HintLayer(size: box.size).environment(\.boothSkin, skin) }
            .coordinateSpace(name: "booth")
            .environment(\.boothScale, k)
            .environment(\.boothNarrow, box.size.width / plan.lowerScale < 1260)
        }
        // The booth goes up to the top of the window: its bar sits beside the buttons of the window.
        .ignoresSafeArea(.container, edges: .top)
        .background(LinearGradient(colors: skin.backdrop, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.boothSkin, skin)
        .environment(\.colorScheme, skin.scheme)
        .environmentObject(library)
        .foregroundStyle(skin.text)
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .guide: BoothGuide()
                case .keys: BoothKeys(keyboard: keyboard).onDisappear { keyboard.endEditing(booth) }
                case .settings: BoothSettings(midi: booth.midi)
                }
            }
            .environmentObject(booth)
            .environment(\.boothSkin, skin)
            .onAppear { HintCenter.shared.leave() }
        }
        .onChange(of: booth.showEffects) { _, _ in tab = .effects; booth.showLibrary() }
        .onAppear {
            library.attach(model)
            skins.watch()
            applyLowerPlacement()
            booth.midi.start(booth: booth, library: library)
            keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in handle(event) ? nil : event }
        }
        .onChange(of: booth.skinID) { _, _ in
            BoothTextureCache.shared.clear()
            applyLowerPlacement()
        }
        .onChange(of: booth.simple) { _, _ in applyLowerPlacement() }
        .onDisappear {
            skins.unwatch()
            if let keys { NSEvent.removeMonitor(keys) }; keys = nil; release(); HintCenter.shared.leave()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in release() }
    }

    /// The two large waveforms, one above the other, with the zoom in their corner.
    private func wavePair(_ skin: BoothSkin, _ plan: BoothPlan) -> some View {
        VStack(spacing: 4 * plan.gap) {
            ScrollingWave(deck: booth.decks[0], span: booth.span).frame(height: plan.wave)
                .environment(\.boothZoneDeck, 0)
                .overlay(alignment: .topLeading) { scratch(booth.decks[0], skin.deckA).environment(\.boothScale, plan.top) }
            ScrollingWave(deck: booth.decks[1], span: booth.span).frame(height: plan.wave)
                .environment(\.boothZoneDeck, 1)
                .overlay(alignment: .topLeading) { scratch(booth.decks[1], skin.deckB).environment(\.boothScale, plan.top) }
        }
        .overlay(alignment: .topTrailing) { zoom(skin).environment(\.boothScale, plan.top) }
        .environment(\.boothZone, BoothZone.waveform)
    }

    /// The two decks and the mixer, where the skin puts the mixer: between them, under them, or beside them.
    private func decksRow(_ skin: BoothSkin, _ plan: BoothPlan, mixerWidth: CGFloat, oneDeck: Int?) -> some View {
        let controls = skin.controlScale
        let k = plan.drawn
        let placement: BoothMixerPlacement = booth.simple ? .centre : skin.mixerPlacement
        return HStack(alignment: .top, spacing: 8 * plan.gap) {
            if let number = oneDeck {
                SingleDeckArea(deck: booth.decks[number], other: booth.decks[1 - number])
                    .frame(maxWidth: .infinity)
            } else {
                switch placement {
                case .centre:
                    DeckView(deck: booth.decks[0]).frame(maxWidth: 860 * k * controls)
                    MixerView().frame(width: mixerWidth)
                    DeckView(deck: booth.decks[1]).frame(maxWidth: 860 * k * controls)
                case .bottom:
                    DeckView(deck: booth.decks[0]).frame(maxWidth: .infinity)
                    DeckView(deck: booth.decks[1]).frame(maxWidth: .infinity)
                case .left:
                    MixerView().frame(width: mixerWidth)
                    DeckView(deck: booth.decks[0]).frame(maxWidth: 860 * k * controls)
                    DeckView(deck: booth.decks[1]).frame(maxWidth: 860 * k * controls)
                case .right:
                    DeckView(deck: booth.decks[0]).frame(maxWidth: 860 * k * controls)
                    DeckView(deck: booth.decks[1]).frame(maxWidth: 860 * k * controls)
                    MixerView().frame(width: mixerWidth)
                }
            }
        }
        .frame(height: plan.deck)
    }

    /// A skin that asks for the lower part to be folded finds the booth that way when it arrives.
    private func applyLowerPlacement() {
        // Simple has its own page: a layout is not applied there.
        guard !booth.simple else { return }
        guard placedSkin != booth.skinID else { return }
        placedSkin = booth.skinID
        guard skins.resolved(booth.skinID).lowerPlacement == .collapsed else { return }
        booth.libraryShown = false
        booth.libraryForced = false
    }

    // MARK: The bar at the top

    private func top(_ skin: BoothSkin, _ k: CGFloat) -> some View {
        HStack(spacing: 8) {
            // The room of the buttons of the window, which sit over this bar.
            Color.clear.frame(width: 118, height: 1)
            Pad(symbol: "chevron.left", tint: skin.text, role: .navigation, width: 36, height: 32) { booth.shown = false }
                .hint(L("Back to the music"), L("Leaves the booth. What plays goes on, and a bar at the bottom of the window brings you back."), key: "Esc")
            let titleType = skin.typography(zone: .toolbar)
            Text(L("Mixing"))
                .font(.system(size: 20 * k, weight: titleType.titleWeight?.weight ?? .heavy,
                              design: titleType.family?.design ?? skin.design))
                .tracking(titleType.tracking)
                .fixedSize()
            // How much of the booth is shown: the sound is the same in both.
            HStack(spacing: 2) {
                Pad(label: L("Simple"), tint: skin.accent, lit: booth.simple, role: .toggle, width: 76, height: 32) { booth.simple = true }
                Pad(label: L("Advanced"), tint: skin.accent, lit: !booth.simple, role: .toggle, width: 84, height: 32) { booth.simple = false }
            }
            .hint(L("Simple or advanced"), L("Simple shows what is needed to go from one track to the next. Advanced adds gain, filter, marks, loops, key lock and the headphones."),
                  how: L("Changing never touches the sound: what was set stays set."))
            // Which decks fill the booth: both, or one across the whole width while the other plays on.
            if !booth.simple {
                HStack(spacing: 2) {
                    ForEach(BoothDeckView.allCases) { choice in
                        Pad(label: choice.title,
                            tint: choice == .a ? skin.deckA : choice == .b ? skin.deckB : skin.accent,
                            lit: booth.deckView == choice,
                            role: .toggle,
                            width: choice == .both ? 68 : 40, height: 32) { booth.deckView = choice }
                    }
                }
                .hint(L("One deck or both"), L("A or B shows that deck across the booth; the other keeps playing in a thin band. A + B shows the two decks as usual."),
                      how: L("The choice is kept from one launch to the next. Simple always shows both."))
            }
            if let problem = booth.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11 * k)).foregroundStyle(.orange).lineLimit(1)
                    .help(problem)
                if booth.canRetry {
                    Pad(symbol: "arrow.clockwise", tint: .orange, role: .navigation, width: 32, height: 28) { booth.retryOutputs() }
                        .hint(L("Try again"), L("Opens the outputs of the booth again, once the card or the headphones are back."))
                }
            }
            MidiIndicator(midi: booth.midi)
            // What sounds without being on screen is said here.
            ForEach(0..<2, id: \.self) { unit in
                if booth.effects[unit].on {
                    Button { tab = .effects; booth.showLibrary() } label: { Pill(text: booth.effects[unit].kind.title + " · " + EffectUnit.name(booth.effects[unit].target), symbol: "wand.and.rays", tint: skin.accent, filled: true) }
                        .buttonStyle(.plain)
                }
            }
            if booth.mix.micOn {
                Button { tab = .effects; booth.showLibrary() } label: { Pill(text: L("Microphone open"), symbol: "mic.fill", tint: .red, filled: true) }.buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            RecordButton()
            Pad(symbol: "questionmark", tint: skin.text, lit: sheet == .guide, role: .navigation, width: 36, height: 32) { sheet = .guide }
                .hint(L("Guide"), L("The booth explained from the start: putting music on the decks, going from one track to the next, the headphones."))
            Pad(symbol: "keyboard", tint: skin.text, lit: sheet == .keys, role: .navigation, width: 36, height: 32) { sheet = .keys }
                .hint(L("Keys"), L("The keys of the booth, with the letters of your keyboard."))
            Pad(symbol: library.visible ? "rectangle.bottomthird.inset.filled" : "rectangle", tint: skin.text, lit: !library.visible, role: .navigation, width: 36, height: 32) {
                if library.visible { booth.libraryShown = false; booth.libraryForced = false } else { booth.showLibrary() }
            }
                .hint(L("Music and lists"), L("Hides what is under the decks to mix with larger waveforms, and brings it back."))
            Pad(symbol: "slider.horizontal.3", tint: skin.text, lit: sheet == .settings, role: .navigation, width: 36, height: 32) { sheet = .settings }
                .hint(L("Settings of the booth"), L("What is set once: the sound outputs, records or CD players, the range of the tempo, the automatic mix and the skin."))
        }
        .frame(height: 36 * k * skin.controlScale)
        .environment(\.boothZone, BoothZone.toolbar)
    }

    /// How many seconds the two waveforms show.
    private func zoom(_ skin: BoothSkin) -> some View {
        HStack(spacing: 2) {
            Pad(symbol: "minus.magnifyingglass", tint: skin.text, role: .navigation, width: 28, height: 24, fontSize: 10) { booth.span = min(16, booth.span * 1.5) }
            Pad(symbol: "plus.magnifyingglass", tint: skin.text, role: .navigation, width: 28, height: 24, fontSize: 10) { booth.span = max(4, booth.span / 1.5) }
        }
        .opacity(0.85)
        .padding(4)
        .hint(L("Zoom of the waveforms"), L("Shows more or less of the two tracks around where they play: from 4 to 16 seconds."))
    }

    /// In the corner of each large waveform: lit, the track is heard under the hand that drags it.
    private func scratch(_ deck: BoothDeck, _ tint: Color) -> some View {
        ScratchPad(deck: deck, tint: tint)
            .padding(.leading, 22).padding(.top, 4)
            .hint(L("Scratch on the waveforms"), L("Off, dragging a waveform moves its track in silence, to rewind it by hand. On, the track is heard under your hand, as a record is."))
    }

    // MARK: Under the decks

    /// The handle between the booth and what is under it. Dragged, it moves the line between the two: the booth
    /// grows or shrinks whole, and what is under it takes the rest. Every point of the way is seen.
    private func separator(_ skin: BoothSkin, plan: BoothPlan, height: CGFloat) -> some View {
        Capsule().fill(dragFrom != nil || overHandle ? skin.accent : skin.dim.opacity(0.6)).frame(width: 64, height: 5)
            .frame(maxWidth: .infinity).frame(height: BoothPlan.handle)
            .contentShape(Rectangle())
            .onHover { inside in
                overHandle = inside
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            // Measured in the window, not in the handle: the handle moves under the hand.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    guard let lower = plan.lower else { return }
                    let from = dragFrom ?? Double(lower)
                    dragFrom = from
                    booth.lowerShare = Double(min(plan.most, max(plan.least, CGFloat(from) - drag.translation.height)) / height)
                    HintCenter.shared.leave()
                }
                .onEnded { _ in dragFrom = nil })
            .onTapGesture(count: 2) { booth.lowerShare = nil }
            .hint(L("Size of the booth"), L("Moves the line between the booth and what is under it: the decks, the mixer and the waveforms grow or shrink together."),
                  how: L("Drag up or down. Double-click to come back to the usual size."))
    }

    private func bottom(_ skin: BoothSkin, single: Bool) -> some View {
        HStack(spacing: 8) {
            // The list of the shown deck stands beside it in the booth: the lower part keeps its room.
            if !single { DeckList(deck: booth.decks[0]) }
            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(BoothTab.allCases, id: \.self) { item in
                        // The pads are an Advanced tab; the booth in Simple keeps its three.
                        if item != .pads || !booth.simple {
                            Pad(label: item.title, symbol: item.symbol, tint: skin.accent, lit: tab == item, role: .navigation, width: item == .effects ? 170 : 130, height: 28) { tab = item }
                        }
                    }
                    Spacer(minLength: 0)
                }
                Group {
                    switch tab {
                    case .library: BoothLibraryView()
                    case .effects: BoothEffects()
                    case .pads: BoothPads()
                    case .screens: BoothScreens()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !single { DeckList(deck: booth.decks[1]) }
        }
        .environment(\.boothZone, BoothZone.library)
    }

    // MARK: Keys

    /// Lets go of whatever a key held: a key whose release is not seen must not keep pushing a deck.
    private func release() {
        keyboard.endEditing(booth)
        for deck in booth.decks { booth.engine.nudge(deck.number, by: 0); deck.cueUp() }
    }

    /// The keys of the booth, by where they sit on the keyboard, whatever its layout. True when the key was for it.
    private func handle(_ event: NSEvent) -> Bool {
        if keyboard.intercept(event, booth) { return true }
        guard booth.shown, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              event.windowNumber == window.windowNumber, window.attachedSheet == nil else { return false }
        // A text being composed (Japanese, Chinese…) keeps its keys: the arrows and Return belong to it.
        if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let down = event.type == .keyDown
        let typing = window.firstResponder is NSText
        // The music under the decks: found with Command-F, walked with the arrows, sent to a deck with Shift and an arrow.
        if down, flags == .command, event.keyCode == 3 { tab = .library; booth.showLibrary(); library.focus += 1; return true }
        // In the search field the arrows up and down and Return still lead the table; in any other field, and
        // for the arrows that select text, the keyboard is left to what is typed.
        // Option with Shift and an arrow replaces the track of a deck the room hears.
        let sending = flags == .shift || flags == [.shift, .option]
        if down, tab == .library, library.visible, flags.isEmpty || sending, !typing || library.searching {
            let again = event.isARepeat
            switch event.keyCode {
            // Walking into the table takes the keyboard out of the search field: the arrows then lead the tracks, not the text.
            case 125 where flags.isEmpty: library.step(1); if typing { library.blur += 1 }; return true
            case 126 where flags.isEmpty: library.step(-1); if typing { library.blur += 1 }; return true
            case 123 where sending && library.chosen != nil && !typing: if !again { library.send(0, booth) }; return true
            case 124 where sending && library.chosen != nil && !typing: if !again { library.send(1, booth) }; return true
            case 36, 49:
                if flags.isEmpty, !typing, let number = library.padFocus, library.chosen != nil { if !again { library.send(number, booth) }; return true }
                if event.keyCode == 36, library.chosen != nil { if !again { library.queue(booth) }; return true }
            default: break
            }
        }
        guard down, !typing, flags.isEmpty else { return false }
        switch event.keyCode {
        case 53: if !event.isARepeat { booth.shown = false }
        case 123: if !event.isARepeat { booth.takeCrossfader(max(0, booth.mix.crossfader - 0.05)) }
        case 124: if !event.isARepeat { booth.takeCrossfader(min(1, booth.mix.crossfader + 0.05)) }
        default: return keyboard.press(event, booth)
        }
        return true
    }
}

/// How the window is shared out: the booth above, drawn as large as its part allows, and the music under it.
/// Everything in the booth is measured in units multiplied by one scale, so that it grows and shrinks whole.
struct BoothPlan {
    /// The height of the handle between the two parts.
    static let handle: CGFloat = 12
    /// Under this scale a button is too small for the hand: the booth is laid out at it, then shrunk as a picture.
    static let smallest: CGFloat = 0.82
    /// What a deck measures in units, from top to bottom.
    static func deckUnits(simple: Bool) -> CGFloat { simple ? 344 : 426 }
    /// The narrowest the two decks and the mixer can be, in units.
    static func wideUnits(simple: Bool) -> CGFloat { simple ? 1060 : 1532 }

    /// The scale of the booth, and the scale it is laid out at: the same, but in a window too small.
    let scale: CGFloat
    let drawn: CGFloat
    /// What the booth laid out at `drawn` is multiplied by to be seen at `scale`.
    var shrink: CGFloat { scale / drawn }
    /// The scale of the bar at the top: it stops growing before the rest does.
    let top: CGFloat
    /// The height of the booth on screen, and the room it is laid out in before being shrunk.
    let booth: CGFloat
    let inner: CGSize
    let wave: CGFloat
    let deck: CGFloat
    /// The height of the mixer when it lies under the two decks; zero when it does not.
    let mixerBand: CGFloat
    /// The height of what is under the decks, nil when it is folded away; and how far the handle can take it.
    let lower: CGFloat?
    let least: CGFloat
    let most: CGFloat
    /// What is under the decks follows the width of the window, not the size of the booth.
    let lowerScale: CGFloat
    /// The gaps between the plates and the controls, as the window could afford them.
    let gap: CGFloat
    /// The scale of the records, reduced by the plan when the deck cannot hold it.
    let platter: CGFloat

    init(size: CGSize, simple: Bool, share: Double?, wanted: Bool, forced: Bool, controls: CGFloat = 1,
         mixer: BoothMixerPlacement = .centre, waves: BoothWavesPlacement = .top,
         gap wishGap: CGFloat = 1, waveHeight wishWave: CGFloat = 1,
         platter wishPlatter: CGFloat = 1, libraryFraction fraction: CGFloat? = nil) {
        let controls = min(1.3, max(0.85, controls))
        // A skin names a wish; the plan reduces it to what the window can hold. The records never
        // grow beyond the height of a deck, whatever the wish.
        let gap = min(1.6, max(0.6, wishGap))
        let waveWish = min(1.6, max(0.7, wishWave))
        let platter = min(1.15, max(0.7, wishPlatter))
        let lowerFraction = min(0.6, max(0.2, fraction ?? 0.3))
        // The rows inside a deck keep their own gaps too: they take about a sixth of its height. Tighter
        // gaps are not counted as room won: a deck planned too short would be cut at its last row.
        let deckUnits = BoothPlan.deckUnits(simple: simple) * controls * (1 + max(0, gap - 1) * 0.15)
        let waveUnits: CGFloat = waves == .hidden ? 0 : 144
        let bandUnits: CGFloat = mixer == .bottom ? 180 * controls : 0
        // The bar at the top, the deck and the line of the transition, with a waveform of 72 units for each deck.
        let units = 36 * controls + deckUnits + 50 * controls + waveUnits + bandUnits
        let gaps: CGFloat = (8 * 3 + 4 + (mixer == .bottom ? 8 : 0)) * gap
        // Smaller controls do not make a deck narrower: its rows keep their words and their room.
        let widest = max(0.4, min(2, (size.width - 36) / (BoothPlan.wideUnits(simple: simple) * max(1, controls))))
        func fit(_ height: CGFloat) -> CGFloat { max(0.4, min(widest, (height - gaps) / units)) }
        // The two ends of the handle: the booth never larger than the width allows with waveforms of 170 units,
        // never smaller than what keeps its buttons easy to take; what is under it never less than a few lines.
        let around = 20 + 8 + BoothPlan.handle + 8
        let tallest = gaps + widest * (units - waveUnits + (waves == .hidden ? 0 : 340 * waveWish))
        let shortest = gaps + min(widest, 0.78) * units
        let least = max(150, size.height - around - tallest)
        let most = max(least, size.height - around - shortest)
        // Left alone, the music takes the share of the height the skin asks for (three tenths by
        // default), or less where the booth would become too small for the hand.
        let comfortable = size.height - around - (gaps + min(widest, BoothPlan.smallest) * units)
        let asked = share.map { CGFloat($0) * size.height }
            ?? min(size.height * lowerFraction, max(least, comfortable))
        var lower: CGFloat? = wanted ? min(most, max(least, asked)) : nil
        // Where even a few lines of music leave the booth too small, the music folds away, unless it was asked for.
        if lower != nil, !forced, fit(size.height - around - least) < min(widest, 0.6) - 0.001 { lower = nil }
        booth = max(120, size.height - (lower.map { $0 + around } ?? 20))
        scale = fit(booth)
        drawn = max(scale, BoothPlan.smallest)
        top = min(drawn, 1.3)
        let shrink = scale / drawn
        inner = CGSize(width: (size.width - 20) / shrink, height: booth / shrink)
        deck = deckUnits * drawn
        mixerBand = bandUnits * drawn
        // The waveforms take what the rest leaves; the wish is reduced to the room left, never more.
        let left = inner.height - gaps - 36 * top * controls - (deckUnits + 50 * controls + bandUnits) * drawn
        let baseWave = min(170 * drawn, left / 2)
        wave = waves == .hidden ? 0 : max(24 * drawn, min(baseWave * waveWish, left / 2))
        self.lower = lower
        self.least = least
        self.most = most
        self.lowerScale = min(1.3, max(0.9, size.width / 1900))
        self.gap = gap
        self.platter = platter
    }
}

enum BoothTab: String, CaseIterable {
    case library, effects, pads, screens

    var title: String {
        switch self {
        case .library: return L("Music")
        case .effects: return L("Effects & microphone")
        case .pads: return L("Pads")
        case .screens: return L("Screens")
        }
    }

    var symbol: String {
        switch self {
        case .library: return "music.note.list"
        case .effects: return "wand.and.rays"
        case .pads: return "square.grid.2x2"
        case .screens: return "rectangle.on.rectangle"
        }
    }
}

// MARK: - One deck

struct DeckView: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @Environment(\.boothGap) private var gapScale
    @Environment(\.boothPlatterScale) private var platterScale
    @EnvironmentObject private var booth: Booth
    @EnvironmentObject private var library: BoothLibrary
    @ObservedObject var deck: BoothDeck
    @AppStorage("boothRemaining") private var showsRemaining = true
    @State private var targeted = false
    /// The mark whose name is being typed, and what is typed.
    @State private var naming: Int?
    @State private var markName = ""
    /// The deck chosen alone across the booth: the whole track takes the whole width and the record grows.
    var large = false

    private var outer: Bool { deck.number == 1 }

    var body: some View {
        let tint = skin.tint(deck.number)
        Group {
            if !booth.simple, skin.hasOwnDeckOrder {
                orderedBody(tint, large: large)
            } else if large {
                largeBody(tint)
            } else {
                pairBody(tint)
            }
        }
        .modifier(BoothPlate(padding: 5 * k))
        .overlay(alignment: .top) {
            // The colour of the deck, along its top edge.
            Capsule().fill(tint).frame(height: 3).padding(.horizontal, 20).shadow(color: tint.opacity(skin.glow), radius: 4)
        }
        .overlay { if targeted { RoundedRectangle(cornerRadius: skin.corner, style: .continuous).strokeBorder(tint, lineWidth: 3) } }
        .onDrop(of: [.text], isTargeted: $targeted) { providers in
            let forced = NSEvent.modifierFlags.contains(.option)
            library.dropped(providers) { tracks in deck.put(tracks, option: forced) }
            return true
        }
        .environment(\.boothZone, deck.number == 0 ? BoothZone.deck_a : BoothZone.deck_b)
        .environment(\.boothZoneDeck, deck.number)
    }

    /// The deck of the pair, as such decks are laid out.
    private func pairBody(_ tint: Color) -> some View {
        // The rows sit close: the room won this way goes to the whole-track curve, which needs it more.
        VStack(spacing: 2 * k) {
            info(tint)
            states(tint)
            if deck.track == nil { firstSteps(tint) } else if booth.simple {
                // The simple deck: the whole track across, and the record in the middle.
                HStack(spacing: 8 * k * gapScale) {
                    if !outer { tempo(tint) }
                    VStack(spacing: 6 * k * gapScale) {
                        // Twice as tall as before: the record below gives it the room it no longer needs.
                        overview.frame(height: 68 * k)
                        nextStep(tint)
                        // The record gives its room to what is said above it: the deck keeps its height, and stays level with the other.
                        platter.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if outer { tempo(tint) }
                }
            } else {
                // The advanced deck, as such decks are laid out: the tempo on the outside, the record, and beside it
                // the places to come back to, the ends of a loop and the jumps; under them the row of the loop and
                // its lengths, the row of the rolls and the key, then the transport.
                // Nothing scrolls: every control is in sight, and the whole deck grows or shrinks with the booth.
                HStack(spacing: 8 * k * gapScale) {
                    if !outer { tempo(tint) }
                    // The record is as large as the deck is tall; the buttons beside it take the width that is left.
                    switch skin.platterPlacement {
                    case .outer:
                        platter.frame(minWidth: 120 * k * platterScale, maxWidth: 178 * k * platterScale, maxHeight: .infinity)
                        side(tint)
                    case .inner:
                        if outer {
                            platter.frame(minWidth: 120 * k * platterScale, maxWidth: 178 * k * platterScale, maxHeight: .infinity)
                            side(tint)
                        } else {
                            side(tint)
                            platter.frame(minWidth: 120 * k * platterScale, maxWidth: 178 * k * platterScale, maxHeight: .infinity)
                        }
                    case .hidden:
                        side(tint)
                    }
                    if outer { tempo(tint) }
                }
                loops(tint)
                play(tint)
            }
            transport(tint)
        }
    }

    /// The deck chosen alone: the whole track across the deck, the record over the room it has,
    /// and the marks, the loops, the rolls and the transport beside it.
    private func largeBody(_ tint: Color) -> some View {
        VStack(spacing: 2 * k) {
            info(tint)
            // The headphones are set in the strip of the mixer, beside the deck.
            states(tint, showsPhones: false)
            if deck.track == nil {
                firstSteps(tint)
            } else {
                // The whole track takes all the height the controls leave: alone, the deck is there to be read.
                overview.frame(minHeight: 60 * k, maxHeight: .infinity)
                HStack(alignment: .center, spacing: 10 * k * gapScale) {
                    if skin.platterPlacement == .outer { platter.frame(width: 172 * k * platterScale) }
                    side(tint, showsOverview: false)
                    VStack(spacing: 6 * k) {
                        loops(tint)
                        play(tint)
                        transport(tint)
                    }
                    .frame(minWidth: 520 * k, maxWidth: .infinity)
                    if skin.platterPlacement == .inner { platter.frame(width: 172 * k * platterScale) }
                    tempo(tint)
                }
                .frame(height: 172 * k * skin.controlScale * platterScale)
            }
        }
    }

    /// A deck whose rows a skin orders itself: only the rows it names, transport always there.
    private func orderedBody(_ tint: Color, large: Bool) -> some View {
        let rows = skin.orderedDeckRows
        // The rows of the loops and of the transport are as wide as the deck: beside a record they would push
        // the deck out of the window. With a record they go under it, in their order; without one, every row
        // follows the order of the skin exactly.
        let record = skin.platterPlacement != .hidden
        let beside = record ? rows.filter { $0 != .loops && $0 != .transport } : rows
        let under = record ? rows.filter { $0 == .loops || $0 == .transport } : []
        return VStack(spacing: 4 * k * gapScale) {
            HStack(alignment: .top, spacing: 8 * k * gapScale) {
                if !outer { tempo(tint) }
                if skin.platterPlacement == .outer {
                    platter.frame(minWidth: 120 * k * platterScale, maxWidth: 178 * k * platterScale, maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: 4 * k) {
                    ForEach(beside, id: \.self) { row in orderedRow(row, tint, large: large) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if skin.platterPlacement == .inner {
                    platter.frame(minWidth: 120 * k * platterScale, maxWidth: 178 * k * platterScale, maxHeight: .infinity)
                }
                if outer { tempo(tint) }
            }
            ForEach(under, id: \.self) { row in orderedRow(row, tint, large: large) }
        }
    }

    @ViewBuilder private func orderedRow(_ row: BoothDeckRow, _ tint: Color, large: Bool) -> some View {
        switch row {
        case .screen:
            VStack(alignment: .leading, spacing: 2 * k) {
                info(tint)
                states(tint, showsPhones: !large)
            }
        case .overview: overview.frame(height: 60 * k)
        case .marks: marksRow()
        case .loops: loops(tint)
        case .jumps: jumpsRow(tint)
        case .transport: transport(tint)
        }
    }

    /// On the deck that waits while the other one has the room: what to do next, and the button that does it.
    private func nextStep(_ tint: Color) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            if let waiting = booth.waiting(deck) {
                let other = booth.decks[1 - deck.number]
                let title: String = { switch waiting {
                case .ready, .queued: return L("Deck %@ is ready.", deck.letter)
                case .reading, .preparing: return L("Deck %@ is getting ready…", deck.letter)
                case .blocked(let why): return why
                } }()
                // Sent to the headphones and open to the room: started, it would not stay in the headphones.
                let both = deck.pfl && booth.phonesOn && booth.through(deck) > 0.004
                let blocked: Bool = { if case .blocked = waiting { return true }; return false }()
                let note = blocked ? "" : both ? L("Started, it will be heard in the room too.") : waiting == .ready ? L("Play would start it over deck %@.", other.letter) : ""
                HStack(spacing: 8 * k) {
                    VStack(alignment: .leading, spacing: 1 * k) {
                        Text(title).font(.system(size: 13 * k, weight: .bold, design: skin.design)).foregroundStyle(skin.text)
                            .lineLimit(note.isEmpty ? 3 : 1).minimumScaleFactor(0.75)
                        if !note.isEmpty { Text(note).font(.system(size: 10.5 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(2).minimumScaleFactor(0.8) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if waiting == .ready || waiting == .reading || waiting == .queued {
                        Pad(label: L("Mix to %@", deck.letter), symbol: "bolt.fill", tint: tint, lit: true, role: .transport, width: 140, height: 34, fontSize: 12.5) { booth.mixNow() }
                            .hint(L("Mix to %@", deck.letter), L("Brings the other deck in right now and fades from one to the other by itself. When the two tempos are close it comes in on the beat; otherwise the two simply cross."),
                                  how: L("Take the crossfader at any moment to finish by hand."), key: BoothKeys.name(.mix, in: booth.keymap))
                    } else if waiting == .preparing {
                        Pad(label: L("Cancel"), symbol: "xmark", tint: skin.text, role: .transport, width: 110, height: 34) { booth.cancelTransition() }
                    }
                }
                .padding(.horizontal, 8 * k)
                .frame(height: 44 * k * skin.controlScale)
                .background(RoundedRectangle(cornerRadius: 8 * k, style: .continuous).fill(tint.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 8 * k, style: .continuous).strokeBorder(tint.opacity(0.5), lineWidth: 1))
            }
        }
    }

    private var platter: some View {
        Platter(deck: deck)
            .hint(deck.vinyl ? L("The record") : L("The wheel"),
                  deck.vinyl ? L("Turns with the music. Hold it and move it to hear the track under your hand, as on a turntable.")
                             : L("Turns with the music. Its top moves the track under your hand; its rim only pushes it or holds it back."),
                  how: L("Drag it round, or slide two fingers over it on the trackpad."))
    }

    private var overview: some View {
        OverviewWave(deck: deck)
            .hint(L("The whole track"), L("The track from its start to its end, with where it is now. Loud and quiet parts show where it changes."), how: L("Click to go there."))
    }

    /// The little screen of the deck: what plays, its tempo, where it is. The family of `displays`
    /// dresses its ground and its numerals; `typography` decides the type of its texts.
    private func info(_ tint: Color) -> some View {
        // The deck display belongs to its deck, even if the environment above DeckView says nothing.
        let deckZone: BoothZone = deck.number == 0 ? .deck_a : .deck_b
        let type = skin.typography(zone: deckZone)
        let ground = skin.displayGround(zone: deckZone)
        let bpmLook = skin.displayLook(zone: deckZone, role: .bpm)
        let timeLook = skin.displayLook(zone: deckZone, role: .time)
        let padH: CGFloat = ground.padding.map { CGFloat($0) } ?? 8
        let padV: CGFloat = ground.padding.map { CGFloat($0) * 0.62 } ?? 5
        let titleWeight = type.titleWeight?.weight ?? .bold
        let titleDesign = type.family?.design ?? skin.design
        let numericDesign: Font.Design = type.numericFamily == .monospaced ? .monospaced : skin.design
        let bpmColour = bpmLook.numericColor.map { skin.colour($0, deck: deck.number, tint: tint) } ?? tint
        let bpmInactive = bpmLook.inactiveColor.map { skin.colour($0, deck: deck.number, tint: tint) } ?? bpmColour.opacity(0.12)
        let timeNumeric = timeLook.numericColor.map { skin.colour($0, deck: deck.number, tint: tint) } ?? skin.screenText
        let timeInactive = timeLook.inactiveColor.map { skin.colour($0, deck: deck.number, tint: tint) } ?? timeNumeric.opacity(0.12)
        return HStack(spacing: 10 * k) {
            CoverThumbnail(image: deck.cover, side: 52 * k).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(deck.letter).font(.system(size: 13 * k, weight: .black, design: skin.design)).foregroundStyle(skin.screen)
                        .frame(width: 20 * k, height: 20 * k).background(tint, in: RoundedRectangle(cornerRadius: 5 * k, style: .continuous))
                    Text(deck.track == nil ? L("Deck %@", deck.letter) : deck.title)
                        .font(.system(size: 16 * k, weight: titleWeight, design: titleDesign))
                        .tracking(type.tracking)
                        .lineLimit(1)
                }
                Text(deck.track?.artist ?? L("No track")).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.screenText.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if deck.loading { ProgressView().controlSize(.small).tint(tint) }
            VStack(alignment: .trailing, spacing: 0) {
                if let bpm = deck.bpm {
                    let text = String(format: "%.1f", bpm)
                    let height = 24 * k * type.numericScale
                    if type.numericFamily == .digital {
                        DigitalText(text: text, height: height, color: bpmColour, inactive: bpmInactive)
                    } else {
                        Text(text).font(.system(size: height, weight: .heavy, design: numericDesign))
                            .foregroundStyle(bpmColour)
                    }
                } else {
                    Text(deck.track == nil ? "—" : deck.loading ? L("analysing…") : L("tempo unknown")).font(.system(size: 12 * k, weight: .semibold, design: skin.design)).foregroundStyle(skin.screenText.opacity(0.65))
                        .frame(height: 28 * k)
                }
                if let key = deck.effectiveKey {
                    Text(booth.keyText(key)).font(.system(size: 10.5 * k, weight: .bold, design: .monospaced)).foregroundStyle(tint)
                        .padding(.horizontal, 5 * k).padding(.vertical, 1 * k)
                        .background(tint.opacity(0.16), in: Capsule())
                        .overlay { Capsule().strokeBorder(tint.opacity(0.65), lineWidth: 0.7) }
                }
                Text(deck.track == nil ? " " : String(format: deck.bpm == nil ? "%+.1f %%" : "BPM · %+.1f %%", deck.pitch * deck.range * 100)).font(.system(size: 11 * k, weight: .semibold, design: .monospaced)).foregroundStyle(skin.screenText.opacity(0.65))
            }
            .fixedSize()
            .hint(L("Tempo and key of the track"), L("Beats per minute as it plays now, how far that is from the speed it was recorded at, and the key it is heard in. Two tracks at the same tempo can be laid over each other; two tracks in neighbouring keys mix well."),
                  how: L("Read twice too fast or too slow, or the beats marked beside the drum? Right-click to correct it. The grid also moves by 10 ms a click, or 1 ms with Shift held."))
            .contextMenu {
                if deck.grid != nil {
                    Button(L("Twice the tempo")) { deck.correctGrid { $0.doubled() } }
                    Button(L("Half the tempo")) { deck.correctGrid { $0.halved() } }
                    Button(L("The first beat is here")) { deck.correctGrid { $0.shifted(by: deck.status.position - $0.nearest(to: deck.status.position)) } }
                    Divider()
                    Button(L("The grid a little earlier")) { deck.nudgeGrid(NSEvent.modifierFlags.contains(.shift) ? -0.001 : -0.01) }
                    Button(L("The grid a little later")) { deck.nudgeGrid(NSEvent.modifierFlags.contains(.shift) ? 0.001 : 0.01) }
                }
            }
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let status = deck.status
                let seconds = showsRemaining ? max(0, status.duration - status.position) : status.position
                let ending = status.duration > 0 && status.duration - status.position < 30 && status.playing
                let text = (showsRemaining ? "-" : "") + Player.clock(seconds)
                let size = 20 * k * type.numericScale * (timeLook.timeEmphasis == .large ? 1.4 : 1)
                let ink = ending ? Color.red : timeNumeric
                // Bigger digits take a wider place, so that the time is never cut short.
                let wide = 76 * k * min(1.75, max(1, size / (20 * k)))
                // One character is 0.6 × its height: the room of the time never jumps.
                let room = wide / (0.6 * CGFloat(max(1, text.count)))
                VStack(alignment: .trailing, spacing: 0) {
                    if type.numericFamily == .digital {
                        DigitalText(text: text, height: min(size, room), color: ink,
                                    inactive: ending ? Color.red.opacity(0.12) : timeInactive)
                    } else {
                        Text(text).font(.system(size: size, weight: .heavy, design: numericDesign))
                            // The last thirty seconds are told: time to bring the other deck in.
                            .foregroundStyle(ink)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(ending ? L("ending") : showsRemaining ? L("left") : L("played")).font(.system(size: 11 * k, weight: .semibold, design: skin.design))
                        .foregroundStyle(ending ? Color.red : skin.screenText.opacity(0.65))
                }
                .frame(width: wide, alignment: .trailing)
            }
            .contentShape(Rectangle())
            .onTapGesture { showsRemaining.toggle() }
            .hint(L("Time"), L("How long the track still has to play, or how long it has played. In its last thirty seconds it turns red: time to bring the other deck in."), how: L("Click to switch between the two."))
        }
        .foregroundStyle(skin.screenText)
        .padding(.horizontal, padH * k).padding(.vertical, padV * k)
        .frame(height: 64 * k)
        .boothScreen(radius: min(8, skin.corner), clip: false,
                     display: ground.affectsGround ? ground : nil)
    }

    /// Where the deck stands, in words, and whatever is set on it that is not at rest.
    /// The pre-listening switch goes with the mixer strip when the deck is shown alone.
    private func states(_ tint: Color, showsPhones: Bool = true) -> some View {
        let active = deck.active
        // The labels slide sideways when there are more than the deck is wide: they never push it wider than its place.
        return HStack(spacing: 4 * k) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4 * k) {
            Pill(text: deck.track == nil ? L("empty") : deck.loading && !deck.status.loaded ? L("reading the file…") : deck.playing ? L("playing") : abs(deck.status.position - deck.cue) > 0.05 ? L("paused") : L("ready"),
                 symbol: deck.playing ? "play.fill" : nil, tint: deck.playing ? tint : skin.dim)
            if booth.inRoom(deck) {
                Pill(text: L("in the room"), symbol: "speaker.wave.2.fill", tint: tint, filled: true)
                    .hint(L("In the room"), L("This deck plays, and its volume and the crossfader let it through: the room should be hearing it."), how: L("Told from what is set, not measured from the sound."))
            }
            if booth.countdown != nil, let from = booth.outgoing, from !== deck, deck.track != nil, booth.transition != .running { Pill(text: L("up next"), symbol: "arrow.right", tint: skin.accent) }
            ForEach(active, id: \.self) { setting in
                Button { deck.rest(setting) } label: { Pill(text: name(setting), symbol: "xmark", tint: skin.accent) }
                    .buttonStyle(.plain)
                    .contextMenu { Button(L("Show this control")) { if case .effect = setting { booth.showEffects += 1 } else { booth.simple = false } } }
                    .hint(name(setting), L("This is set on the deck and changes what you hear, even when its control is not on screen."), how: L("Click to put it back to rest. Right-click to see its control."))
            }
            }
            }
            // Only when it has something to put back: a loop, the reverse and the key lock are not its business.
            if active.contains(where: { ![.loop, .reverse, .keylock, .keyShift, .slip].contains($0) }) {
                Button { deck.flatten() } label: { Pill(text: L("Reset"), symbol: "arrow.uturn.backward", tint: skin.text) }
                    .buttonStyle(.plain)
                    .hint(L("Reset"), L("Puts the tone, the filter, the gain and the effects of this deck back to rest, smoothly. The tempo, the place in the track and the volume are left alone."))
            }
            // Where the sound of the deck goes, when there are headphones: two switches under its title, by name.
            // Headphones lost while mixing: the Room switch stays, to bring a deck kept out back in.
            if booth.phonesOn || booth.phonesLost {
                Pad(label: L("Room"), symbol: deck.room ? "speaker.wave.2.fill" : "speaker.slash.fill", tint: tint, lit: deck.room, role: .toggle, height: 28) { deck.room.toggle() }
                    .fixedSize()
                    .accessibilityValue(deck.room ? L("On") : L("Off")).accessibilityAddTraits(deck.room ? .isSelected : [])
                    .hint(L("In the room"), L("Lets the room hear this deck. Put out, it is heard in the headphones only."))
                if showsPhones, booth.phonesOn { HeadphonePad(deck: deck, tint: tint) }
            }
        }
        .frame(height: (booth.phonesOn || booth.phonesLost ? 28 : 22) * k * skin.controlScale)
        .clipped()
    }

    private func name(_ setting: BoothDeck.Active) -> String {
        switch setting {
        case .gain: return L("gain %@", BoothUnit.decibels(deck.gain))
        case .low: return deck.low < 0.05 ? L("bass cut") : L("bass %@", BoothUnit.decibels(deck.low))
        case .mid: return deck.mid < 0.05 ? L("mids cut") : L("mids %@", BoothUnit.decibels(deck.mid))
        case .high: return deck.high < 0.05 ? L("treble cut") : L("treble %@", BoothUnit.decibels(deck.high))
        case .filter: return L("filter")
        case .loop: return L("loop %@", beats(deck.loopBeats))
        case .reverse: return L("backwards")
        case .keylock: return L("key locked")
        case .keyShift: return L("key %@", String(format: "%+.0f", deck.keyShift))
        case .slip: return L("slip")
        case .effect(let unit): return booth.effects[unit].kind.title
        }
    }

    /// An empty deck says what to do with it.
    private func firstSteps(_ tint: Color) -> some View {
        let other = booth.decks[1 - deck.number]
        return VStack(alignment: .leading, spacing: 10 * k) {
            if other.playing {
                Text(L("Get the next track ready here")).font(.system(size: 17 * k, weight: .bold, design: skin.design))
                Text(L("While deck %1$@ plays, choose what comes after it: pick a track below and press %2$@, or drag it here. Then “Mix now” goes from one to the other.", other.letter, deck.letter))
                    .font(.system(size: 13 * k, design: skin.design)).foregroundStyle(skin.dim).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array([L("Find a track in the music below."), L("Drag it here, or press %@ beside it.", deck.letter), L("Press Play.")].enumerated()), id: \.offset) { offset, text in
                    HStack(alignment: .firstTextBaseline, spacing: 10 * k) {
                        Text("\(offset + 1)").font(.system(size: 15 * k, weight: .black, design: skin.design)).foregroundStyle(skin.screen)
                            .frame(width: 26 * k, height: 26 * k).background(tint, in: Circle())
                        Text(text).font(.system(size: 15 * k, weight: .semibold, design: skin.design)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 14 * k)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// The tempo slider: down is faster, as on a deck.
    private func tempo(_ tint: Color) -> some View {
        VStack(spacing: 3 * k) {
            BoothLabel(text: L("Tempo"))
            Fader(value: Binding(get: { Float(deck.pitch) }, set: { deck.settling = nil; deck.pitch = Double($0); deck.synced = false }), range: -1...1, rest: 0, tint: tint, role: .tempo, marks: 9, flipped: true, cap: CGSize(width: 40, height: 22))
                .frame(width: 48 * k * skin.controlScale)
            BoothLabel(text: "±\(Int((deck.range * 100).rounded())) %")
            if !booth.simple {
                Pad(label: deck.tapBPM.map { String(format: "%.1f", $0) } ?? L("Tap"), tint: tint, lit: deck.tapBPM != nil, width: 48, height: 28, fontSize: 10) { deck.tap() }
                    .hint(L("Tap the tempo"), L("Tap the tempo with the beat: four taps are enough. The last eight are averaged, and the tempo found is proposed for the track."),
                          key: BoothKeys.name(deck.number == 0 ? .tapA : .tapB, in: booth.keymap))
                if deck.tapBPM != nil {
                    Pad(label: L("Keep"), tint: skin.accent, width: 48, height: 28, fontSize: 10) { deck.keepTapTempo() }
                        .hint(L("Keep this tempo"), L("Gives the track the tempo you tapped, on the beat where its first beat already sits."))
                }
            }
        }
        .hint(L("Tempo"), L("Makes the track play faster (down) or slower (up), to bring it to the tempo of the other deck."),
              how: L("Drag the cap. Double-click to come back to the speed of the track; Shift for fine steps. The range is chosen in the settings of the booth."))
    }

    /// Beside the platter: the whole track, the eight marks, the two ends of a loop made by hand, and the jumps.
    /// Shown alone, the deck gives the whole track the full width instead, above the record.
    private func side(_ tint: Color, showsOverview: Bool = true) -> some View {
        VStack(spacing: 2 * k * gapScale) {
            if showsOverview {
                // Twice as tall as before, in the room left above the marks: its lines run the whole height.
                overview.frame(height: 52 * k)
            }
            // Two rows of four: eight places to come back to.
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 4 * k) {
                    ForEach(0..<4, id: \.self) { column in
                        let slot = row * 4 + column
                        Pad(label: deck.markNames[slot].isEmpty ? "\(slot + 1)" : deck.markNames[slot],
                            tint: Platter.markColours[slot], assigned: deck.marks[slot] != nil, role: .pad, height: 34, fontSize: 14) { deck.mark(slot) }
                            .contextMenu {
                                Button(L("Name this mark…")) { markName = deck.markNames[slot]; naming = slot }
                                Button(L("Remove this mark")) { deck.removeMark(slot) }
                            }
                            .hint(L("Mark %@", "\(slot + 1)"), L("Remembers a place in the track. The first press sets it where the track is; the next ones jump back to it at once."),
                                  how: L("Right-click to name it or remove it."))
                            .popover(isPresented: Binding(get: { naming == slot }, set: { if !$0 { naming = nil } }), arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(L("Name this mark…")).font(.headline)
                                    TextField("", text: $markName, prompt: Text(L("Name")))
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit { deck.nameMark(slot, markName); naming = nil }
                                    HStack {
                                        Spacer()
                                        Button(L("Cancel")) { naming = nil }.buttonStyle(.plain)
                                        Button(L("Done")) { deck.nameMark(slot, markName); naming = nil }.buttonStyle(.plain)
                                    }
                                }
                                .padding(12)
                                .frame(width: 250)
                                .focusEffectDisabled()
                            }
                    }
                }
            }
            HStack(spacing: 4 * k) {
                Pad(label: L("In"), tint: tint, role: .loop, width: 58, height: 34, fontSize: 12) { deck.loopIn() }
                    .hint(L("In"), L("Sets the start of a loop where the track is, on the nearest beat when Quantize is on."))
                Pad(label: L("Out"), tint: tint, role: .loop, width: 58, height: 34, fontSize: 12) { deck.loopOut() }
                    .hint(L("Out"), L("Sets the end of the loop where the track is and starts it. The loop runs from In to Out."))
                Pad(label: L("Exit / Reloop"), tint: skin.accent, lit: deck.loop != nil, role: .loop, height: 34, fontSize: 11) { deck.exitOrReloop() }
                    .hint(L("Exit / Reloop"), L("Lets the loop go where the track is, on the nearest beat when Quantize is on; pressed with no loop, it brings the last manual loop back."))
            }
            HStack(spacing: 4 * k) {
                Pad(label: "◀", tint: tint, role: .transport, width: 36, height: 34, fontSize: 14) { deck.jump(by: -deck.jumpBeats) }
                    .hint(L("Jump back"), L("Goes back by the number of beats beside it, landing on the grid. Inside a loop, it moves the loop."))
                Menu {
                    ForEach([1.0, 2, 4, 8, 16, 32], id: \.self) { size in
                        Button(L("%@ beats", "\(Int(size))")) { deck.jumpBeats = size }
                    }
                } label: {
                    Text("\(Int(deck.jumpBeats))").font(.system(size: 12 * k, weight: .bold, design: skin.design))
                        .frame(width: 36 * k, height: 34 * k)
                        .background(skin.buttonFace, in: RoundedRectangle(cornerRadius: 6 * k, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 6 * k, style: .continuous).strokeBorder(tint.opacity(0.4)) }
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .focusEffectDisabled()
                .hint(L("Beats of a jump"), L("How many beats ◀ and ▶ jump by: 1, 2, 4, 8, 16 or 32."))
                Pad(label: "▶", tint: tint, role: .transport, width: 36, height: 34, fontSize: 14) { deck.jump(by: deck.jumpBeats) }
                    .hint(L("Jump forward"), L("Goes forward by the number of beats beside it, landing on the grid. Inside a loop, it moves the loop."))
                Pad(label: L("Slip"), tint: tint, lit: deck.slip, role: .toggle, height: 34, fontSize: 11) { deck.slip.toggle() }
                    .hint(L("Slip"), L("While a loop, a scratch, reverse or a brake holds the sound, the track goes on silently: let go, and it is found where it would have gone. Backwards with Slip is a censor."))
            }
        }
        .frame(minWidth: 220 * k * skin.controlScale, maxWidth: .infinity)
    }

    /// The eight marks alone, for a skin that orders the rows of a deck itself.
    private func marksRow() -> some View {
        VStack(spacing: 2 * k) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 4 * k) {
                    ForEach(0..<4, id: \.self) { column in
                        let slot = row * 4 + column
                        Pad(label: deck.markNames[slot].isEmpty ? "\(slot + 1)" : deck.markNames[slot],
                            tint: Platter.markColours[slot], assigned: deck.marks[slot] != nil, role: .pad, height: 34, fontSize: 14) { deck.mark(slot) }
                            .contextMenu {
                                Button(L("Name this mark…")) { markName = deck.markNames[slot]; naming = slot }
                                Button(L("Remove this mark")) { deck.removeMark(slot) }
                            }
                            .hint(L("Mark %@", "\(slot + 1)"), L("Remembers a place in the track. The first press sets it where the track is; the next ones jump back to it at once."),
                                  how: L("Right-click to name it or remove it."))
                            .popover(isPresented: Binding(get: { naming == slot }, set: { if !$0 { naming = nil } }), arrowEdge: .bottom) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(L("Name this mark…")).font(.headline)
                                    TextField("", text: $markName, prompt: Text(L("Name")))
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit { deck.nameMark(slot, markName); naming = nil }
                                    HStack {
                                        Spacer()
                                        Button(L("Cancel")) { naming = nil }.buttonStyle(.plain)
                                        Button(L("Done")) { deck.nameMark(slot, markName); naming = nil }.buttonStyle(.plain)
                                    }
                                }
                                .padding(12)
                                .frame(width: 250)
                                .focusEffectDisabled()
                            }
                    }
                }
            }
        }
    }

    /// The ends of a loop and the jumps alone, for a skin that orders the rows of a deck itself.
    private func jumpsRow(_ tint: Color) -> some View {
        VStack(spacing: 2 * k) {
            HStack(spacing: 4 * k) {
                Pad(label: L("In"), tint: tint, role: .loop, width: 58, height: 34, fontSize: 12) { deck.loopIn() }
                    .hint(L("In"), L("Sets the start of a loop where the track is, on the nearest beat when Quantize is on."))
                Pad(label: L("Out"), tint: tint, role: .loop, width: 58, height: 34, fontSize: 12) { deck.loopOut() }
                    .hint(L("Out"), L("Sets the end of the loop where the track is and starts it. The loop runs from In to Out."))
                Pad(label: L("Exit / Reloop"), tint: skin.accent, lit: deck.loop != nil, role: .loop, height: 34, fontSize: 11) { deck.exitOrReloop() }
                    .hint(L("Exit / Reloop"), L("Lets the loop go where the track is, on the nearest beat when Quantize is on; pressed with no loop, it brings the last manual loop back."))
            }
            HStack(spacing: 4 * k) {
                Pad(label: "◀", tint: tint, role: .transport, width: 36, height: 34, fontSize: 14) { deck.jump(by: -deck.jumpBeats) }
                    .hint(L("Jump back"), L("Goes back by the number of beats beside it, landing on the grid. Inside a loop, it moves the loop."))
                Menu {
                    ForEach([1.0, 2, 4, 8, 16, 32], id: \.self) { size in
                        Button(L("%@ beats", "\(Int(size))")) { deck.jumpBeats = size }
                    }
                } label: {
                    Text("\(Int(deck.jumpBeats))").font(.system(size: 12 * k, weight: .bold, design: skin.design))
                        .frame(width: 36 * k, height: 34 * k)
                        .background(skin.buttonFace, in: RoundedRectangle(cornerRadius: 6 * k, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 6 * k, style: .continuous).strokeBorder(tint.opacity(0.4)) }
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .focusEffectDisabled()
                .hint(L("Beats of a jump"), L("How many beats ◀ and ▶ jump by: 1, 2, 4, 8, 16 or 32."))
                Pad(label: "▶", tint: tint, role: .transport, width: 36, height: 34, fontSize: 14) { deck.jump(by: deck.jumpBeats) }
                    .hint(L("Jump forward"), L("Goes forward by the number of beats beside it, landing on the grid. Inside a loop, it moves the loop."))
                Pad(label: L("Slip"), tint: tint, lit: deck.slip, role: .toggle, height: 34, fontSize: 11) { deck.slip.toggle() }
                    .hint(L("Slip"), L("While a loop, a scratch, reverse or a brake holds the sound, the track goes on silently: let go, and it is found where it would have gone. Backwards with Slip is a censor."))
            }
        }
    }

    /// Under the record, across the deck: the loop, and every length it can have, each under its own button.
    private func loops(_ tint: Color) -> some View {
        HStack(spacing: 3 * k) {
            Pad(label: L("Loop") + " " + beats(deck.loopBeats), symbol: "repeat", tint: skin.accent, lit: deck.loop != nil, role: .loop, width: 124, height: 34) { deck.toggleLoop() }
                .hint(L("Loop"), L("Plays the next beats round and round, to make a passage last. Press again to let the track go on."),
                      how: L("A size beside it sets how long it is. The arrow brings back the last loop of the track."), key: BoothKeys.name(deck.number == 0 ? .loopA : .loopB, in: booth.keymap))
            // The length of the automatic loop, one pad per size; the one in use is lit.
            HStack(spacing: 3 * k) {
                ForEach([0.125, 0.25, 0.5, 1.0, 2, 4, 8, 16, 32], id: \.self) { size in
                    Pad(label: beats(size), tint: skin.accent, lit: abs(deck.loopBeats - size) < 0.001, role: .loop, height: 34, fontSize: 11) { deck.setLoopBeats(size) }
                }
            }
            .hint(L("Length of the loop"), L("How many beats the automatic loop lasts, from one eighth to thirty-two. The one lit is the loop that plays."))
            Pad(symbol: "arrow.uturn.backward", tint: skin.accent, role: .loop, width: 36, height: 34) { deck.restoreLoop() }
                .disabled(deck.suggestedLoop == nil)
                .hint(L("Last loop"), L("Brings back the loop last set on this track, where it was. It is not played until you press Loop."))
        }
        .frame(height: 34 * k * skin.controlScale)
    }

    /// Under the loop: the loops held under the finger, and the key.
    private func play(_ tint: Color) -> some View {
        // The key lock in words where the deck is wide enough for them, by its padlock alone otherwise.
        ViewThatFits(in: .horizontal) {
            play(tint, words: true)
            play(tint, words: false)
        }
        .frame(height: 34 * k * skin.controlScale)
    }

    private func play(_ tint: Color, words: Bool) -> some View {
        HStack(spacing: 4 * k) {
            HStack(spacing: 4 * k) {
                BoothLabel(text: L("Roll")).frame(width: 30 * k)
                ForEach([0.25, 0.5, 1.0, 2], id: \.self) { size in
                    let label = size >= 1 ? "\(Int(size))" : (size == 0.5 ? "½" : "¼")
                    Pad(label: label, tint: tint, role: .loop, width: 36, height: 34, fontSize: 12, hold: { down in
                        if down { deck.startRoll(size) } else { deck.endRoll() }
                    })
                }
            }
            .hint(L("Loop roll"), L("A loop of a quarter, half, one or two beats, for as long as the button is held, with Slip: let go, and the track is where it would have played."))
            Spacer(minLength: 4 * k)
            Group {
                if words {
                    Pad(label: L("Key lock"), symbol: deck.keylock ? "lock.fill" : "lock.open", tint: tint, lit: deck.keylock, role: .toggle, height: 34, fontSize: 11) { deck.keylock.toggle() }
                        .frame(minWidth: 110 * k).fixedSize()
                } else {
                    Pad(symbol: deck.keylock ? "lock.fill" : "lock.open", tint: tint, lit: deck.keylock, role: .toggle, width: 36, height: 34) { deck.keylock.toggle() }
                }
            }
            .accessibilityLabel(L("Key lock"))
            .hint(L("Key lock"), L("Keeps the notes and the voices at their pitch when the tempo changes. Without it, a faster track also sounds higher."))
            Pad(label: "−", tint: tint, width: 32, height: 34, fontSize: 14) { deck.keyShift = max(-6, deck.keyShift - 1) }
                .hint(L("Key shift"), L("Moves the notes of this deck up or down by whole semitones, without changing its tempo. It lights Key lock."))
            Pad(label: deck.keyShift == 0 ? "0" : String(format: "%+.0f", deck.keyShift), tint: tint, lit: deck.keyShift != 0, width: 40, height: 34, fontSize: 13) { deck.keyShift = 0 }
                .hint(L("Key shift"), L("The number of semitones the notes are moved by. Press to bring them back to the key of the track."))
            Pad(label: "+", tint: tint, width: 32, height: 34, fontSize: 14) { deck.keyShift = min(6, deck.keyShift + 1) }
                .hint(L("Key shift"), L("Moves the notes of this deck up or down by whole semitones, without changing its tempo. It lights Key lock."))
            Pad(label: L("Match key"), tint: skin.accent, width: 132, height: 34, fontSize: 11) { deck.matchKey() }
                .hint(L("Match key"), L("Moves the key of this deck by the smallest shift of two semitones at most that makes it mix with the other deck. Nothing changes when no such shift exists."))
        }
    }

    private func beats(_ value: Double) -> String {
        value >= 1 ? "\(Int(value))" : "1/\(Int((1 / value).rounded()))"
    }

    /// Cue, play and sync, in the same order on both decks.
    private func transport(_ tint: Color) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let sync = deck.syncState
            HStack(spacing: 6 * k) {
                if booth.simple { Spacer(minLength: 0) }
                Pad(label: L("Cue"), tint: skin.accent, lit: abs(deck.status.position - deck.cue) < 0.02 && deck.track != nil, role: .cue, width: booth.simple ? 64 : 60, height: 48, fontSize: 14, hold: { down in if down { deck.cueDown() } else { deck.cueUp() } })
                    .contextMenu { Button(L("Put the starting point back at the beginning")) { deck.cue = 0; deck.saveCue() }.disabled(deck.track == nil || deck.cue == 0) }
                    .hint(L("Cue: the starting point"), L("The place the track starts from. Stopped elsewhere, a press sets it here. Stopped on it, the track plays for as long as you hold. While it plays, a press goes back to it and stops."),
                          how: L("It is how a track is made ready: find its first beat, press Cue, and Play will start it right there."), key: BoothKeys.name(deck.number == 0 ? .cueA : .cueB, in: booth.keymap))
                Pad(symbol: deck.playing ? "pause.fill" : "play.fill", tint: tint, lit: deck.playing, role: .play, width: 72, height: 48, fontSize: 19) { deck.toggle() }
                    .hint(L("Play or pause"), L("Starts the track of this deck, or stops it where it is."), key: BoothKeys.name(deck.number == 0 ? .playA : .playB, in: booth.keymap))
                Pad(label: sync == .locked ? L("In step") : sync == .lost ? L("Realign") : sync == .tempo ? L("Same tempo") : L("Sync"), symbol: sync == .locked ? "checkmark" : sync == .lost ? "arrow.triangle.2.circlepath" : nil, tint: tint, lit: deck.synced, role: .sync, width: booth.simple ? 104 : 100, height: 48, fontSize: 13) {
                    deck.syncPressed()
                }
                .opacity(sync == .unavailable ? 0.45 : 1)
                .hint(L("Sync"), sync == .unavailable ? L("Not possible yet: the tempo of one of the two tracks is not known.")
                                                       : L("Takes the tempo of the other deck and keeps its beats on those of that deck. “Same tempo” says the speeds match; “In step” that their beats fall together too; “Realign” that they came too far apart, and that a press brings them back."),
                      how: L("Press again to give the tempo back to the slider."), key: BoothKeys.name(deck.number == 0 ? .syncA : .syncB, in: booth.keymap))
                Spacer(minLength: 0)
                if !booth.simple {
                    // The ways to end a track, beside what starts it.
                    Pad(symbol: "backward.fill", tint: tint, lit: deck.reverse, role: .transport, width: 38, height: 48) { deck.reverse.toggle() }
                        .hint(L("Backwards"), L("Plays the track backwards for as long as it is lit."))
                    Pad(label: L("Brake"), tint: tint, role: .transport, width: 58, height: 48, fontSize: 11) { deck.brake() }
                        .hint(L("Brake"), L("A way to end a track: it slows down to a stop, as a record does when its motor is cut."))
                    Pad(label: L("Spin"), tint: tint, role: .transport, width: 58, height: 48, fontSize: 11) { deck.spinBack() }
                        .hint(L("Spin back"), L("A way to end a track: the record is thrown backwards and stops."))
                    Spacer(minLength: 0)
                    Pad(symbol: "minus", tint: tint, role: .transport, width: 40, height: 48, hold: { down in deck.booth.engine.nudge(deck.number, by: down ? -0.06 : 0) })
                        .hint(L("Hold back"), L("Slows the track a little for as long as you press, to let the other deck catch up. The tempo itself is not changed."), key: BoothKeys.name(deck.number == 0 ? .slowA : .slowB, in: booth.keymap))
                    Pad(symbol: "plus", tint: tint, role: .transport, width: 40, height: 48, hold: { down in deck.booth.engine.nudge(deck.number, by: down ? 0.06 : 0) })
                        .hint(L("Push"), L("Speeds the track up a little for as long as you press, to catch up with the other deck. The tempo itself is not changed."), key: BoothKeys.name(deck.number == 0 ? .fastA : .fastB, in: booth.keymap))
                }
            }
        }
        .disabled(deck.track == nil)
        .frame(height: 48 * k * skin.controlScale)
    }
}

// MARK: - The mixer

struct MixerView: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject var booth: Booth
    /// The deck shown alone: only its channel, with the room and the crossfader.
    var only: BoothDeck? = nil
    /// The mixer in a band under the two decks: its channels lie side by side.
    var band = false
    @State private var crossing = false
    @State private var settling = 0

    var body: some View {
        if band {
            HStack(alignment: .center, spacing: 10 * k) {
                BandChannel(deck: booth.decks[0])
                centre
                BandChannel(deck: booth.decks[1])
                crossfader.frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
            .modifier(BoothPlate(padding: 8 * k))
            .environment(\.boothZone, BoothZone.mixer)
        } else {
            VStack(spacing: 6 * k) {
                HStack(alignment: .top, spacing: 4 * k) {
                    if let only {
                        MixerStrip(deck: only)
                        centre
                    } else {
                        MixerStrip(deck: booth.decks[0])
                        centre
                        MixerStrip(deck: booth.decks[1])
                    }
                }
                .frame(maxHeight: .infinity)
                crossfader
                if let only, booth.phonesOn {
                    HeadphonePad(deck: only, tint: skin.tint(only.number))
                }
            }
            .modifier(BoothPlate(padding: 8 * k))
            .environment(\.boothZone, BoothZone.mixer)
        }
    }


    private var centre: some View {
        VStack(spacing: 4 * k) {
            BoothLabel(text: L("Room"))
            HStack(alignment: .top, spacing: 3 * k) {
                LevelMeter(level: { booth.engine.meters.left }, role: .master, clipping: { booth.engine.meters.limiting }).frame(width: 8 * k)
                LevelMeter(level: { booth.engine.meters.right }, scale: true, role: .master, clipping: { booth.engine.meters.limiting }).frame(width: 30 * k)
            }
            .frame(maxHeight: .infinity)
            .hint(L("Level of the room"), L("How loud the mix goes out, left and right, in decibels. The red lamp at the top lights when it is too loud and the booth has to hold it back."),
                  how: L("Too often red? Turn the volume of the room down, or the gain of a deck."))
            Knob(value: $booth.mix.master, range: 0...1.5, rest: 1, label: L("Volume"), tint: skin.accent, role: .master, side: 40, shows: BoothUnit.decibels)
                .hint(L("Volume of the room"), L("How loud everything goes out to the loudspeakers."), how: L("Turn it round with the pointer. Double-click to come back to normal."))
            if !booth.simple {
                HStack(spacing: 6 * k) {
                    Knob(value: $booth.mix.cueMix, rest: 0, label: L("Cue/Mix"), tint: skin.accent, role: .cue_mix, side: 30, shows: { $0 < 0.02 ? L("pre-listening") : $0 > 0.98 ? L("room") : BoothUnit.percent($0) })
                        .hint(L("In the headphones"), L("What the headphones hear: fully left, only the decks sent to pre-listening; fully right, what the room hears; between the two, both."))
                    Knob(value: $booth.mix.cueVolume, range: 0...1.5, rest: 1, label: L("Level"), tint: skin.accent, role: .cue_level, side: 30, shows: BoothUnit.decibels)
                        .hint(L("Volume of the headphones"), L("How loud the headphones are. It changes nothing in the room."))
                }
                .opacity(booth.phonesOn ? 1 : 0.4)
                Pad(label: L("Quantize"), tint: skin.accent, lit: booth.quantize, role: .toggle, height: 28, fontSize: 11) { booth.quantize.toggle() }
                    .hint(L("Quantize"), L("Marks, loops and beat jumps land on the nearest beat when the tempo of the track is known. One switch for the whole booth."))
            }
        }
        .frame(width: 100 * k * skin.controlScale)
    }

    private var crossfader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8 * k) {
                Text("A").font(.system(size: 15 * k, weight: .black, design: skin.design)).foregroundStyle(skin.deckA)
                Fader(value: Binding(get: { booth.mix.crossfader }, set: { booth.takeCrossfader($0); crossing = true; settle() }), rest: 0.5, horizontal: true, tint: skin.text, role: .cross, marks: 5,
                      cap: CGSize(width: 40, height: 34), ends: (skin.deckA, skin.deckB))
                    .frame(height: 40 * k * skin.controlScale)
                Text("B").font(.system(size: 15 * k, weight: .black, design: skin.design)).foregroundStyle(skin.deckB)
            }
            let b = Int((booth.mix.crossfader * 100).rounded())
            BoothLabel(text: crossing ? "A \(100 - b) % · B \(b) %" : L("Crossfader"), tint: crossing ? skin.text : nil)
        }
        .hint(L("Crossfader"), L("Goes from one deck to the other: fully left the room hears only A, fully right only B, in the middle both."),
              how: L("Take its cap and slide it, slowly for a fade. Double-click to centre it. Taking it during an automatic transition gives you the hand."), key: "← →")
    }

    private func settle() {
        settling += 1
        let mine = settling
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if settling == mine { crossing = false } }
    }
}

/// One channel of the mixer: its tone, its fader and its lamps; in the advanced booth, its gain and its filter too.
struct MixerStrip: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var booth: Booth
    @ObservedObject var deck: BoothDeck

    @State private var held = false

    var body: some View {
        let tint = skin.tint(deck.number)
        HStack(alignment: .top, spacing: 2 * k) {
            if deck.number == 1 { fader(tint) }
            if !booth.simple, deck.number == 0 { extras(tint) }
            VStack(spacing: 2 * k) {
                Knob(value: $deck.high, range: 0...2, rest: 1, label: L("Treble"), tint: tint, role: .eq_high, shows: BoothUnit.decibels)
                    .hint(L("Treble"), L("The cymbals and the brightness of this deck: more to the right, less to the left, none at all fully left."), how: L("Turn it round with the pointer. Double-click to come back to neutral."))
                Knob(value: $deck.mid, range: 0...2, rest: 1, label: L("Mids"), tint: tint, role: .eq_mid, shows: BoothUnit.decibels)
                    .hint(L("Mids"), L("The voices and most instruments of this deck: more to the right, less to the left, none at all fully left."), how: L("Turn it round with the pointer. Double-click to come back to neutral."))
                Knob(value: $deck.low, range: 0...2, rest: 1, label: L("Bass"), tint: tint, role: .eq_low, shows: BoothUnit.decibels)
                    .hint(L("Bass"), L("The kick drum and the bass of this deck. Two tracks with their bass at full sound muddy together: turn one down while the other comes in."), how: L("Turn it round with the pointer. Double-click to come back to neutral."))
            }
            .frame(maxWidth: .infinity)
            if !booth.simple, deck.number == 1 { extras(tint) }
            if deck.number == 0 { fader(tint) }
        }
    }

    private func extras(_ tint: Color) -> some View {
        VStack(spacing: 2 * k) {
            Knob(value: $deck.gain, range: 0...2, rest: 1, label: L("Gain"), tint: tint, role: .gain, shows: BoothUnit.decibels)
                .hint(L("Gain"), L("Evens out a track recorded louder or quieter than the other, before its volume fader. The booth also balances each track by itself; this knob is yours: at the middle it adds nothing."),
                      how: L("Set it so that the lamps of the two decks rise about as high."))
            if booth.evenLevel, let balance = deck.balanceDB {
                // A whole number: the column is narrow, and a tenth of a decibel says nothing here.
                BoothLabel(text: L("auto %@", String(format: "%+.0f dB", balance)), tint: tint)
                    .fixedSize()
            }
            Knob(value: $deck.filter, range: -1...1, rest: 0, label: L("Filter"), tint: skin.accent, role: .filter, shows: BoothUnit.filter)
                .hint(L("Filter"), L("One knob to thin the sound out: to the left the highs go and the sound gets muffled, to the right the lows go and it gets thin. In the middle, nothing."), how: L("Sweep it slowly to bring a track in or take it out."))
        }
        .frame(maxWidth: .infinity)
    }

    private func fader(_ tint: Color) -> some View {
        VStack(spacing: 4 * k) {
            HStack(alignment: .top, spacing: 3 * k) {
                LevelMeter(level: { deck.status.peak }, role: .channel).frame(width: 8 * k)
                Fader(value: $deck.fader, rest: 1, tint: tint, role: .channel, marks: 6, cap: CGSize(width: 36, height: 22), holding: { held = $0 }).frame(width: 40 * k * skin.controlScale)
            }
            BoothLabel(text: held ? BoothUnit.decibels(deck.fader) : L("Volume %@", deck.letter), tint: held ? skin.text : tint)
        }
        .frame(width: 60 * k * skin.controlScale)
        .hint(L("Volume of deck %@", deck.letter), L("How loud this deck goes to the room: at the top it is at full, at the bottom it is silent. The lamps beside it show how loud the track itself is."),
              how: L("Take its cap and slide it. Double-click to put it back to full."))
    }
}

// MARK: - One deck across the booth

/// The deck chosen alone, its mixer strip and its list beside it, and the other deck in a thin band.
struct SingleDeckArea: View {
    @Environment(\.boothScale) private var k
    @Environment(\.boothSkin) private var skin
    let deck: BoothDeck
    let other: BoothDeck

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 8 * k) {
                DeckView(deck: deck, large: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 8 * k) {
                    // Its table settings, the room and the crossfader: the same views as in the pair.
                    MixerView(only: deck)
                    DeckList(deck: deck)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: 300 * k * skin.controlScale)
            }
            .frame(maxHeight: .infinity)
            OtherDeckBand(deck: other)
                .frame(height: 34 * k * skin.controlScale)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The deck that is not shown: what it plays, where it stands, and a way to start or stop it.
/// A click on the band brings the pair back.
private struct OtherDeckBand: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var booth: Booth
    @ObservedObject var deck: BoothDeck

    var body: some View {
        let tint = skin.tint(deck.number)
        let shape = RoundedRectangle(cornerRadius: skin.corner, style: .continuous)
        return TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let remaining = max(0, deck.status.duration - deck.status.position)
            HStack(spacing: 8 * k) {
                Text(deck.letter)
                    .font(.system(size: 13 * k, weight: .black, design: skin.design))
                    .foregroundStyle(skin.screen)
                    .frame(width: 22 * k, height: 22 * k)
                    .background(tint, in: RoundedRectangle(cornerRadius: 5 * k, style: .continuous))
                Text(deck.track == nil ? L("Deck %@", deck.letter) : deck.title)
                    .font(.system(size: 12 * k, weight: .bold, design: skin.design))
                    .foregroundStyle(skin.text).lineLimit(1)
                Text(state)
                    .font(.system(size: 11 * k, design: skin.design))
                    .foregroundStyle(skin.dim).lineLimit(1)
                Spacer(minLength: 6)
                Text(Player.clock(remaining))
                    .font(.system(size: 11 * k, weight: .semibold, design: .monospaced))
                    .foregroundStyle(skin.dim)
                // The room kept for the button drawn over the band.
                Color.clear.frame(width: 40 * k, height: 1)
            }
            .padding(.horizontal, 10 * k)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(tint.opacity(0.10)))
            .overlay(shape.strokeBorder(tint.opacity(0.45), lineWidth: 1))
            .contentShape(shape)
            .onTapGesture { booth.deckView = .both }
            .overlay(alignment: .trailing) {
                Pad(symbol: deck.playing ? "pause.fill" : "play.fill", tint: tint, role: .play, width: 34, height: 22, fontSize: 10) { deck.toggle() }
                    .disabled(deck.track == nil)
                    .padding(.trailing, 8 * k)
            }
            .hint(L("Show both decks"), L("Deck %@ keeps playing while it is not shown. Click the band to see both decks again.", deck.letter))
        }
    }

    private var state: String {
        if booth.inRoom(deck) { return L("plays in the room") }
        return deck.playing ? L("playing") : L("stopped")
    }
}

/// The pre-listening switch of a deck, in its line of states or in the strip of the mixer.
private struct HeadphonePad: View {
    @ObservedObject var deck: BoothDeck
    let tint: Color

    var body: some View {
        Pad(label: L("Headphones"), symbol: deck.pfl ? "headphones.circle.fill" : "headphones", tint: tint, lit: deck.pfl, role: .toggle, height: 28) { deck.pfl.toggle() }
            .fixedSize()
            .accessibilityValue(deck.pfl ? L("On") : L("Off")).accessibilityAddTraits(deck.pfl ? .isSelected : [])
            .hint(L("Pre-listening"), L("Sends this deck to your headphones, whatever its volume: to hear a track before the room does."))
    }
}

// MARK: - From one track to the next

/// The line between the decks and the music: what comes next, how the booth would go to it, and
/// the three ways to ask for it.
struct TransitionBar: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var booth: Booth

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let obstacle = booth.obstacle
            let running = booth.transition == .running
            HStack(spacing: 8 * k) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 16 * k, weight: .bold)).foregroundStyle(skin.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline).font(.system(size: 14 * k, weight: .bold, design: skin.design)).lineLimit(1)
                    if running {
                        ProgressView(value: booth.progress).tint(skin.accent).frame(maxWidth: 360 * k)
                    } else {
                        Text(detail(obstacle)).font(.system(size: 12 * k, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if running || booth.automatic || booth.urgent != nil {
                    Pad(label: L("Cancel"), symbol: "xmark", tint: skin.text, role: .transport, width: 110, height: 36) { booth.cancelTransition() }
                        .hint(L("Cancel"), running ? L("Comes back to the deck that was leaving, in a one-second fade. If that deck has reached its end, the transition goes on to its own end.")
                                                    : L("Drops the transition asked for: the track plays on, nothing else happens."))
                }
                // It says where it goes as soon as that is known, as the button on the deck that waits does.
                Pad(label: booth.incoming.map { L("Mix to %@", $0.letter) } ?? L("Mix now"), symbol: "bolt.fill", tint: skin.accent, role: .transport, width: 164, height: 36, fontSize: 13) { booth.mixNow() }
                    .disabled(obstacle != nil || running)
                    .hint(L("Mix now"), obstacle ?? L("Brings the other deck in right now and fades from one to the other by itself. When the two tempos are close it comes in on the beat; otherwise the two simply cross."),
                          how: obstacle == nil ? L("Take the crossfader at any moment to finish by hand.") : "", key: BoothKeys.name(.mix, in: booth.keymap))
                Pad(label: L("At the end of the track"), symbol: "clock", tint: skin.accent, lit: booth.once, role: .transport, width: 190, height: 36) { booth.arm() }
                    .disabled(running || booth.auto || !booth.once && booth.outgoing == nil)
                    .hint(L("At the end of the track"), booth.outgoing == nil && !booth.once ? L("Start a track first.") : L("Asks for one transition: the track plays almost to its end, then the other deck comes in by itself."), how: L("Press again to take the request back."))
                Pad(label: L("Auto mix"), symbol: "infinity", tint: skin.accent, lit: booth.auto, role: .toggle, width: 130, height: 36) { booth.auto.toggle() }
                    .hint(L("Continuous auto mix"), L("The booth plays by itself: at the end of each track it goes to the other deck, then loads the next track of the lists."), how: L("You keep the hand: every control still works while it is on."))
            }
            .padding(.horizontal, 12 * k)
            .frame(maxHeight: .infinity)
            .modifier(TransitionPlate(running: running))
        }
        .environment(\.boothZone, BoothZone.transition)
    }

    private var headline: String {
        switch booth.transition {
        case .running: return L("Going from one deck to the other…")
        case .done: return L("Transition done.")
        case .cancelled: return L("Transition cancelled.")
        case .failed(let why): return why
        case .preparing: return L("The next track is being read…")
        case .idle, .armed:
            guard let playing = booth.outgoing else { return L("From one track to the next") }
            let other = booth.decks[1 - playing.number]
            // Left at the end of its track, what it brings in is the next one of its list.
            let waiting = booth.spent(other) ? other.following.map { other.list[$0] } : other.track
            guard let waiting else { return L("No next track yet") }
            let name = waiting.title.isEmpty ? (waiting.fileName as NSString).deletingPathExtension : waiting.title
            return L("Next: “%1$@” (%2$@ → %3$@)", name, playing.letter, other.letter)
        }
    }

    private func detail(_ obstacle: String?) -> String {
        if case .failed = booth.transition { return L("The track that plays goes on.") }
        if let obstacle { return obstacle }
        guard let plan = booth.plan() else { return "" }
        let length = plan.beats.map { L("%1$@ beats (about %2$@ s)", "\(Int($0))", "\(Int(plan.seconds.rounded()))") } ?? L("%@ seconds", "\(Int(plan.seconds.rounded()))")
        let manner = plan.rate != nil ? L("on the beat, tempos married") : booth.decks.contains { $0.track != nil && $0.grid == nil } ? L("simple fade: a tempo is not known") : L("simple fade: the tempos are too far apart")
        var text = manner + " · " + length
        if let wait = booth.countdown { text += " · " + L("starts in %@", Player.clock(wait)) }
        return text
    }
}

/// The plate of the transition bar. A skin that says nothing about surfaces keeps the drawing it
/// had before this lot; one that says anything takes the new panel, shadow and all.
private struct TransitionPlate: ViewModifier {
    @Environment(\.boothSkin) private var skin
    let running: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let look = skin.surfaceLook(.panel, zone: .transition)
        if skin.usesV2, look.customized {
            content
                .modifier(BoothPlate(padding: 0))
                .overlay {
                    if running {
                        SkinShape(kind: look.shape.skinKind, corner: look.corner ?? skin.corner,
                                  chamfer: look.chamfer)
                            .strokeBorder(skin.accent, lineWidth: 2)
                    }
                }
        } else {
            content.background {
                let shape = RoundedRectangle(cornerRadius: skin.corner, style: .continuous)
                shape.fill(LinearGradient(colors: skin.plate, startPoint: .top, endPoint: .bottom))
                    .overlay { shape.strokeBorder(running ? skin.accent : skin.edge, lineWidth: running ? 2 : 1) }
            }
        }
    }
}

/// The small lit button of a large waveform, for its own deck.
private struct ScratchPad: View {
    @ObservedObject var deck: BoothDeck
    let tint: Color

    var body: some View {
        Pad(label: L("Scratch"), tint: tint, lit: deck.waveScratch, role: .toggle, height: 22, fontSize: 10) { deck.waveScratch.toggle() }
            .fixedSize()
            .opacity(deck.waveScratch ? 1 : 0.85)
    }
}

/// One channel as the band lays it out: its three tone knobs over its volume.
private struct BandChannel: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @ObservedObject var deck: BoothDeck

    var body: some View {
        let tint = skin.tint(deck.number)
        VStack(spacing: 2 * k) {
            HStack(spacing: 2 * k) {
                Knob(value: $deck.high, range: 0...2, rest: 1, label: L("Treble"), tint: tint, role: .eq_high, side: 24, shows: BoothUnit.decibels)
                Knob(value: $deck.mid, range: 0...2, rest: 1, label: L("Mids"), tint: tint, role: .eq_mid, side: 24, shows: BoothUnit.decibels)
                Knob(value: $deck.low, range: 0...2, rest: 1, label: L("Bass"), tint: tint, role: .eq_low, side: 24, shows: BoothUnit.decibels)
                // The band keeps the gain and the filter of the channel: a skin moves the mixer, it takes nothing away.
                Knob(value: $deck.gain, range: 0...2, rest: 1, label: L("Gain"), tint: tint, role: .gain, side: 24, shows: BoothUnit.decibels)
                Knob(value: $deck.filter, range: -1...1, rest: 0, label: L("Filter"), tint: skin.accent, role: .filter, side: 24, shows: BoothUnit.filter)
                LevelMeter(level: { deck.status.peak }, role: .channel).frame(width: 8 * k, height: 44 * k)
            }
            HStack(spacing: 4 * k) {
                BoothLabel(text: deck.letter, tint: tint)
                Fader(value: $deck.fader, rest: 1, horizontal: true, tint: tint, role: .channel, cap: CGSize(width: 24, height: 18))
                    .frame(height: 28 * k * skin.controlScale)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
