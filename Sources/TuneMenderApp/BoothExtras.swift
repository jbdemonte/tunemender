import SwiftUI
import UniformTypeIdentifiers
import TuneMenderCore

/// Records what the room hears: a click chooses the file and starts, another ends.
struct RecordButton: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var booth: Booth

    var body: some View {
        if let recording = booth.recording {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Pad(label: Player.clock(context.date.timeIntervalSince(recording.since)), symbol: "stop.fill", tint: .red, lit: true, role: .record, width: 96, height: 32) { booth.toggleRecording() }
                    .hint(L("Stop recording"), L("Ends the recording of the mix: %@", recording.url.lastPathComponent))
            }
        } else {
            Pad(label: L("Rec"), symbol: "record.circle", tint: .red, role: .record, width: 76, height: 32) { booth.toggleRecording() }
                .hint(L("Record the mix"), L("Records what the room hears, microphone included, in a file you choose (M4A or WAV)"))
        }
    }
}

// MARK: - Effects and microphone

struct BoothEffects: View {
    @Environment(\.boothScale) private var k
    @EnvironmentObject var booth: Booth

    var body: some View {
        // The three plates share the width; where the window is narrow the microphone goes under the two effects.
        // Only up and down is ever scrolled, and only in a window too low for them.
        ScrollView(.vertical) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    EffectUnit(unit: 0).frame(minWidth: 330 * k)
                    EffectUnit(unit: 1).frame(minWidth: 330 * k)
                    MicrophoneStrip().frame(minWidth: 330 * k, maxWidth: 420 * k)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        EffectUnit(unit: 0)
                        EffectUnit(unit: 1)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    MicrophoneStrip(wide: true)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

extension EffectKind {
    var title: String {
        switch self {
        case .echo: return L("Echo")
        case .reverb: return L("Reverb")
        case .flanger: return L("Flanger")
        case .phaser: return L("Phaser")
        case .filter: return L("Sweep")
        case .crusher: return L("Crusher")
        case .roll: return L("Roll")
        case .gate: return L("Gate")
        case .pingPong: return L("Delay ping-pong")
        case .freeze: return L("Reverb freeze")
        case .transform: return L("Transform")
        }
    }

    var hint: String {
        switch self {
        case .echo: return L("Repeats the sound, on the beat")
        case .reverb: return L("The sound of a large room")
        case .flanger: return L("A jet plane passing through the sound")
        case .phaser: return L("A slow swirl in the sound")
        case .filter: return L("A filter that opens and closes by itself, on the beat")
        case .crusher: return L("Crushes the sound, as an old sampler does")
        case .roll: return L("Repeats the last beats over and over")
        case .gate: return L("Cuts the sound in and out, on the beat")
        case .pingPong: return L("An echo that goes from one side to the other")
        case .freeze: return L("Holds the tail of the reverb for as long as it is on")
        case .transform: return L("Cuts the sound in time, from a quarter note to a sixteenth note")
        }
    }
}

/// One of the two effects: which, on what, how long and how much.
struct EffectUnit: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject var booth: Booth
    let unit: Int

    /// What an effect is on, in a word.
    static func name(_ target: EffectSettings.Target) -> String {
        switch target {
        case .a: return "A"
        case .b: return "B"
        case .mic: return L("Mic")
        case .master: return L("Everything")
        }
    }

    private func tint(_ target: EffectSettings.Target) -> Color {
        switch target {
        case .a: return skin.deckA
        case .b: return skin.deckB
        case .mic: return skin.text
        case .master: return skin.accent
        }
    }

    var body: some View {
        let settings = booth.effects[unit]
        VStack(spacing: 6 * k) {
            HStack(spacing: 4 * k) {
                Text(L("Effect %@", "\(unit + 1)")).font(.system(size: 13 * k, weight: .heavy, design: skin.design)).foregroundStyle(skin.accent).fixedSize()
                Spacer(minLength: 4)
                BoothLabel(text: L("on"))
                HStack(spacing: 3 * k) {
                    ForEach(EffectSettings.Target.allCases, id: \.self) { item in
                        // As wide as its word: "Everything" is longer in some languages than in others.
                        Pad(label: EffectUnit.name(item), tint: tint(item), lit: settings.target == item, role: .toggle, height: 28, fontSize: 11) { booth.effects[unit].target = item }
                            .frame(minWidth: 32 * k).fixedSize()
                    }
                }
                .hint(L("What the effect is on"), L("One deck, the microphone, or everything the room hears."))
            }
            // Each effect by its whole name, on as many rows as it takes.
            BoothFlow(spacing: 4 * k) {
                ForEach(EffectKind.allCases, id: \.self) { kind in
                    Pad(label: kind.title, tint: skin.accent, lit: settings.kind == kind, role: .toggle, height: 30, fontSize: 11) { booth.effects[unit].kind = kind }
                        .hint(kind.title, kind.hint)
                }
            }
            HStack(spacing: 8 * k) {
                VStack(spacing: 3 * k) {
                    HStack(spacing: 3 * k) {
                        ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { beats in
                            Pad(label: beats >= 1 ? "\(Int(beats))" : (beats == 0.5 ? "½" : "¼"), tint: skin.accent, lit: settings.beats == beats, role: .toggle, width: 32, height: 30) { booth.effects[unit].beats = beats }
                        }
                    }
                    BoothLabel(text: L("Beats"))
                }
                .hint(L("Length of the effect"), L("How long one turn of the effect lasts, counted in beats of the track: an echo every beat, every half beat…"))
                Spacer(minLength: 0)
                Knob(value: $booth.effects[unit].wet, rest: 0.5, label: L("Amount"), tint: skin.accent, side: 40, shows: BoothUnit.percent)
                    .hint(L("Amount"), L("How much of the effect is heard over the sound itself."), how: L("Turn it round with the pointer. Double-click for half."))
                Pad(label: settings.on ? L("On") : L("Off"), tint: skin.accent, lit: settings.on, role: .toggle, height: 44, fontSize: 14) { booth.effects[unit].on.toggle() }
                    .frame(minWidth: 76 * k).fixedSize()
                    .hint(L("Effect on or off"), L("Turns the effect on. Turned off, an echo or a reverb rings out by itself."))
            }
            Spacer(minLength: 0)
        }
        .modifier(BoothPlate(padding: 8 * k))
    }
}

// MARK: - Pads

extension PadMode {
    var title: String {
        switch self {
        case .oneShot: return L("One shot")
        case .whileHeld: return L("While held")
        case .loop: return L("Loop")
        }
    }
}

/// The eight pads: a sound each, played with the mouse or a key, kept in the booth's folder.
struct BoothPads: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject var booth: Booth

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            ScrollView {
                VStack(alignment: .leading, spacing: 8 * k) {
                    Text(L("Drop a sound from the Finder or the music table onto a pad. The copy stays in the booth's folder, and the first thirty seconds are played."))
                        .font(.system(size: 11 * k, design: skin.design)).foregroundStyle(skin.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8 * k), count: 4), spacing: 8 * k) {
                        ForEach(booth.pads.indices, id: \.self) { index in
                            BoothPadTile(index: index)
                        }
                    }
                }
                .padding(8 * k)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct BoothPadTile: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject private var booth: Booth
    let index: Int
    @State private var over = false
    @State private var naming = false
    @State private var draft = ""

    var body: some View {
        let pad = booth.pads[index]
        let name = pad.name.isEmpty ? L("Pad %@", "\(index + 1)") : pad.name
        VStack(spacing: 4 * k) {
            Pad(label: name, symbol: pad.file == nil ? "plus" : nil, tint: pad.file == nil ? skin.dim : skin.accent,
                lit: booth.padSounding(index), role: .pad, height: 78, fontSize: 13,
                hold: { down in if down { booth.padDown(index) } else { booth.padUp(index) } })
                .hint(name, pad.file == nil ? L("Drop a sound here, from the Finder or the music table.")
                                           : L("Plays the sound. Right-click to name it, change its mode or level, or empty it."))
            HStack(spacing: 5 * k) {
                Text(pad.mode.title).font(.system(size: 10 * k, weight: .semibold, design: skin.design)).foregroundStyle(skin.dim)
                if pad.file != nil {
                    Text("\(Int((pad.volume * 100).rounded())) %").font(.system(size: 10 * k, design: skin.design)).foregroundStyle(skin.dim)
                }
            }
        }
        .padding(6 * k)
        .background {
            RoundedRectangle(cornerRadius: 8 * k, style: .continuous)
                .strokeBorder(over ? skin.accent : skin.edge, lineWidth: over ? 2 : 1)
        }
        .onDrop(of: [.fileURL, .text], isTargeted: $over) { providers in
            booth.attachPad(index, providers: providers)
            return true
        }
        .contextMenu {
            Button(L("Name…")) { draft = pad.name; naming = true }
            Menu(L("Mode")) {
                ForEach(PadMode.allCases, id: \.self) { mode in
                    Button { booth.setPadMode(index, mode) } label: {
                        if pad.mode == mode { Label(mode.title, systemImage: "checkmark") } else { Text(mode.title) }
                    }
                }
            }
            Menu(L("Volume")) {
                ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { value in
                    Button { booth.setPadVolume(index, Float(value)) } label: {
                        if abs(Double(pad.volume) - value) < 0.01 {
                            Label("\(Int(value * 100)) %", systemImage: "checkmark")
                        } else {
                            Text("\(Int(value * 100)) %")
                        }
                    }
                }
            }
            Button(L("Empty"), role: .destructive) { booth.clearPad(index) }
                .disabled(pad.file == nil)
        }
        .alert(L("Name the pad"), isPresented: $naming) {
            TextField(L("Name"), text: $draft)
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Name")) { booth.renamePad(index, draft) }
        }
    }
}

/// The microphone: its level, its tone, and how much the music gives way to the voice.
struct MicrophoneStrip: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.boothScale) private var k
    @EnvironmentObject var booth: Booth
    /// Laid along one line, under the two effects, where the window is too narrow for three plates side by side.
    var wide = false

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 14 * k) {
                    VStack(alignment: .leading, spacing: 6 * k) { title; refusal }.frame(minWidth: 150 * k, maxWidth: .infinity)
                    knobs.fixedSize()
                    switches.fixedSize()
                }
            } else {
                VStack(spacing: 6 * k) {
                    title
                    refusal
                    knobs
                    switches
                    Spacer(minLength: 0)
                }
            }
        }
        .modifier(BoothPlate(padding: 8 * k))
    }

    private var title: some View {
        HStack(spacing: 6 * k) {
            Text(L("Microphone")).font(.system(size: 13 * k, weight: .heavy, design: skin.design)).foregroundStyle(skin.accent).fixedSize()
            LevelMeter(level: { booth.engine.meters.mic }, lamps: 10, horizontal: true, role: .channel).frame(height: 6)
            Pad(symbol: "headphones", tint: skin.text, lit: booth.mix.micCue, role: .toggle, width: 34, height: 28) { booth.mix.micCue.toggle() }
                .hint(L("Microphone in the headphones"), L("Lets you hear the microphone in the headphones."))
        }
    }

    @ViewBuilder private var refusal: some View {
        if booth.micRefused {
            VStack(spacing: 4) {
                Text(L("macOS does not let TuneMender listen to the microphone.")).font(.system(size: 12 * k, design: skin.design)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Pad(label: L("Open the privacy settings"), tint: skin.accent, role: .navigation, height: 28) { Booth.openMicrophoneSettings() }
            }
            .foregroundStyle(skin.dim)
        }
    }

    private var knobs: some View {
        HStack(spacing: 2 * k) {
            Knob(value: $booth.mix.micGain, range: 0...2, rest: 1, label: L("Level"), tint: skin.accent, side: 36, shows: BoothUnit.decibels)
                .hint(L("Level of the microphone"), L("How loud the voice goes to the room."))
            Knob(value: $booth.mix.micLow, range: 0.1...3, rest: 1, label: L("Bass"), tint: skin.accent, side: 36, shows: BoothUnit.decibels)
                .hint(L("Bass of the voice"), L("More or less depth in the voice."))
            Knob(value: $booth.mix.micHigh, range: 0.1...3, rest: 1, label: L("Treble"), tint: skin.accent, side: 36, shows: BoothUnit.decibels)
                .hint(L("Treble of the voice"), L("More or less clarity in the voice."))
            Knob(value: $booth.mix.talkover, rest: 0, label: L("Talkover"), tint: skin.deckB, side: 36, shows: BoothUnit.percent)
                .hint(L("Talkover"), L("How much the music gives way when someone speaks"))
            Knob(value: $booth.mix.talkRelease, range: 0.2...3, rest: 0.8, label: L("Return"), tint: skin.deckB, side: 36, shows: BoothUnit.seconds)
                .hint(L("Return of the music"), L("How long the music takes to come back, in seconds"))
        }
    }

    /// Each as wide as its words: none is squeezed where a language says it at greater length.
    private var switches: some View {
        HStack(spacing: 4 * k) {
            Pad(label: booth.mix.micOn ? L("On") : L("Off"), symbol: booth.mix.micOn ? "mic.fill" : "mic.slash.fill", tint: .red, lit: booth.mix.micOn, role: .toggle, height: 40, fontSize: 13) { booth.setMicrophone(!booth.mix.micOn) }
                .frame(minWidth: 96 * k).fixedSize(horizontal: wide, vertical: false)
                .hint(L("Microphone on or off"), L("Opens the microphone. It is only listened to while it is on."))
            Pad(label: L("Talk"), symbol: "hand.tap.fill", tint: .red, height: 40, fontSize: 12, hold: { down in booth.talk(down) })
                .frame(minWidth: 96 * k).fixedSize()
                .hint(L("Talk"), L("On for as long as it is held"))
            Pad(label: L("Low cut"), tint: skin.accent, lit: booth.mix.micCut, role: .toggle, height: 40) { booth.mix.micCut.toggle() }
                .frame(minWidth: 96 * k).fixedSize()
                .hint(L("Low cut"), L("Takes the rumble out from under the voice"))
        }
    }
}

// MARK: - The screens

/// The panels on the other screens, seen and led from here: nothing shows on a projected screen but its scene.
struct BoothScreens: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var booth: Booth
    @EnvironmentObject var visual: Visual

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Screens")).font(.system(size: 12, weight: .heavy, design: skin.design)).foregroundStyle(skin.accent)
                ForEach(visual.screenNames, id: \.id) { screen in
                    HStack(spacing: 4) {
                        Text(screen.name).font(.system(size: 12, weight: .medium, design: skin.design)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Pad(symbol: "macwindow.badge.plus", tint: skin.accent, role: .navigation, width: 30, height: 28) { visual.newPanel(onScreen: screen.id, full: false) }
                            .help(L("Opens a panel on this screen"))
                        Pad(symbol: "arrow.up.left.and.arrow.down.right", tint: skin.accent, role: .navigation, width: 30, height: 28) { visual.newPanel(onScreen: screen.id, full: true) }
                            .help(L("Opens a panel that fills this screen"))
                    }
                }
                Spacer(minLength: 0)
                Pad(label: L("Fade between visualizations"), tint: skin.accent, lit: visual.fades, role: .toggle, height: 28) { visual.fades.toggle() }
                    .help(L("A screen goes from one visualization to the next through a fade rather than at a cut"))
                let hasScreens = !visual.panels.isEmpty || visual.studioOpen
                let allDark = hasScreens && (!visual.studioOpen || visual.studioDark)
                    && visual.panels.allSatisfy { visual.dark.contains($0.id) }
                Pad(label: L("All to black"), symbol: "moon.fill", tint: skin.text, lit: allDark, role: .toggle, height: 28) {
                    visual.dark = allDark ? [] : Set(visual.panels.map(\.id))
                    visual.studioDark = visual.studioOpen && !allDark
                }
                .disabled(!hasScreens)
            }
            .frame(width: 240)
            .modifier(BoothPlate(padding: 8))
            if visual.panels.isEmpty {
                Text(booth.onAir || visual.sounding ? L("No panel is open. Open one on a screen from the list on the left: it shows the visualization and nothing else.")
                     : L("Start a track, then open a panel on a screen: it shows the visualization and nothing else."))
                    .font(.system(size: 13, design: skin.design)).foregroundStyle(skin.dim).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(BoothPlate(padding: 8))
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) { ForEach(visual.panels) { panel in ScreenTile(panel: panel) } }
                }
            }
        }
    }
}

/// One panel as the booth sees it: what it shows, live and small, and what leads it.
private struct ScreenTile: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var visual: Visual
    let panel: ScenePanel
    @State private var choosing = false
    @State private var search = ""

    private var found: [SceneFile] {
        func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = plain(search).split(separator: " ")
        return words.isEmpty ? visual.offered : visual.offered.filter { item in words.allSatisfy { plain(item.name + " " + item.author).contains($0) } }
    }

    var body: some View {
        let dark = visual.dark.contains(panel.id)
        let title = visual.panelTitle(panel)
        let selected = visual.nativeSceneID(for: panel)
        let screen = visual.screenNames.first { $0.id == panel.screen }?.name ?? ""
        VStack(spacing: 5) {
            ZStack {
                if visual.followsExternal(panel) {
                    EngineThumbnail()
                } else {
                    SceneView(scene: panel.shownScene, framesPerSecond: 20, small: true)
                }
                Color.black.opacity(dark ? 0.85 : 0)
                if dark { Image(systemName: "moon.fill").font(.title2).foregroundStyle(.white.opacity(0.8)) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(skin.edge) }
            HStack(spacing: 4) {
                Pad(symbol: "chevron.left", tint: skin.accent, role: .navigation, width: 30, height: 28) { visual.stepPanel(panel.id, -1) }.help(L("Previous visualization"))
                Pad(label: title, tint: skin.accent, role: .navigation, height: 28, fontSize: 11) { choosing = true }
                    .help(title + " · " + L("Choose the visualization"))
                    .popover(isPresented: $choosing, arrowEdge: .top) { Group {
                        VStack(spacing: 6) {
                            SearchField(text: $search, prompt: L("Search"), focusOnAppear: true)
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 1) {
                                    ForEach(found) { item in
                                        Button { visual.choose(item.id, for: panel.id); choosing = false } label: {
                                            Text(item.name).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .background(item.id == selected ? Color.brand.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
                                    }
                                }
                            }
                        }
                        .padding(10).frame(width: 260, height: 320)
                    }.focusEffectDisabled() }
                Pad(symbol: "chevron.right", tint: skin.accent, role: .navigation, width: 30, height: 28) { visual.stepPanel(panel.id, 1) }.help(L("Next visualization"))
            }
            HStack(spacing: 4) {
                Pad(symbol: panel.mode == .own ? "shuffle" : panel.mode == .follow ? "link" : "pin.fill", tint: skin.accent, lit: panel.mode == .own, role: .toggle, width: 32, height: 28) {
                    visual.setMode(panel.id, panel.mode == .own ? .fixed : .own)
                }
                .help(panel.mode == .follow ? L("Like the player") : panel.mode == .own ? L("Changes visualization by itself") : L("Keeps its visualization: click to let it change by itself"))
                Pad(symbol: "moon.fill", tint: skin.text, lit: dark, role: .toggle, width: 32, height: 28) { if dark { visual.dark.remove(panel.id) } else { visual.dark.insert(panel.id) } }
                    .help(L("Sends this screen to black, and brings it back"))
                Pad(symbol: panel.full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", tint: skin.accent, lit: panel.full, role: .toggle, width: 32, height: 28) { visual.setFull(panel.id, !panel.full) }
                    .help(panel.full ? L("Leave full screen") : L("Full screen"))
                Text(screen).font(.system(size: 13, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1).frame(maxWidth: .infinity)
                Pad(symbol: "xmark", tint: skin.text, role: .navigation, width: 30, height: 28) { visual.dark.remove(panel.id); visual.closePanel(panel.id) }.help(L("Close"))
            }
        }
        .frame(width: 250)
        .modifier(BoothPlate(padding: 7))
    }
}

/// At the bottom of the window while the booth plays behind it: the player of the app, led by the booth.
/// Same height, same material, same cover, same line of the track and same round play button as the
/// player: the two bars replace each other without the page moving. It shows the deck the room hears,
/// or both side by side while both sound, each in its colour.
struct BoothBar: View {
    @EnvironmentObject var booth: Booth
    @ObservedObject private var skins = BoothSkins.shared

    var body: some View {
        if booth.onAir, !booth.shown {
            // Looked at again twice a second: a deck that comes into the room during a transition takes its place here.
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let decks = heard
                let skin = skins.resolved(booth.skinID)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(decks, id: \.number) { deck in
                        BoothBarDeck(deck: deck, tint: skin.tint(deck.number), alone: decks.count == 1)
                        if deck.number != decks.last?.number {
                            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).padding(.vertical, 4)
                        }
                    }
                    // Where the player has its own buttons: the way back to the booth, and the end of the music.
                    VStack(alignment: .trailing, spacing: 10) {
                        HStack(spacing: 4) {
                            Button { booth.open() } label: { Label(L("Open the booth"), systemImage: "dial.medium.fill").lineLimit(1).fixedSize() }
                                .buttonStyle(.pill(.primary))
                                .disabled(AppModel.current?.isBusy == true)
                            PlayerButton(icon: "xmark", size: 12, tint: .secondary, help: L("Back to the player: the music goes on there")) { booth.backToPlayer() }
                        }
                        LevelMeter(level: { booth.engine.meters.left }, lamps: 14, horizontal: true, role: .master).frame(width: 120, height: 5).padding(.trailing, 10)
                    }
                    .padding(.top, 4)
                }
                .padding(.leading, 12).padding(.trailing, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 164)
                .background {
                    // The colours of the cover, washed out, behind the controls: as under the player.
                    Rectangle().fill(.regularMaterial)
                        .overlay {
                            if let cover = decks.first?.cover {
                                Image(decorative: cover, scale: 1).resizable().aspectRatio(contentMode: .fill)
                                    .blur(radius: 50).opacity(0.3).allowsHitTesting(false)
                            }
                        }
                        .clipped()
                }
                .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
                .shadow(color: .black.opacity(0.3), radius: 14, y: -4)
            }
        }
    }

    /// The decks the room hears; failing that those that play, then those that hold a track.
    private var heard: [BoothDeck] {
        let inRoom = booth.decks.filter { booth.inRoom($0) }
        if !inRoom.isEmpty { return inRoom }
        let playing = booth.decks.filter(\.playing)
        if !playing.isEmpty { return playing }
        let loaded = booth.decks.filter { $0.track != nil }
        return loaded.isEmpty ? Array(booth.decks.prefix(1)) : loaded
    }
}

/// One deck in the bar, drawn as the player draws its track: the cover, the title over the artist, the line
/// of the track between its two times, and the round button under it.
private struct BoothBarDeck: View {
    @EnvironmentObject private var booth: Booth
    @ObservedObject var deck: BoothDeck
    let tint: Color
    /// Alone in the bar, it has the large cover of the player; beside the other deck, a smaller one.
    let alone: Bool

    var body: some View {
        HStack(spacing: 14) {
            Button { booth.open() } label: {
                CoverThumbnail(image: deck.cover, side: alone ? 140 : 104)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(AppModel.current?.isBusy == true)
            .help(L("Open the booth"))
            .accessibilityLabel(L("Open the booth"))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(deck.letter).font(.callout.weight(.heavy)).foregroundStyle(.black.opacity(0.85))
                        .frame(width: 22, height: 22).background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(deck.track == nil ? "—" : deck.title).font(.title3.weight(.semibold)).lineLimit(1)
                        Text(deck.track?.artist ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let status = deck.status
                    HStack(spacing: 8) {
                        clock(Player.clock(status.position))
                        BoothBarLine(deck: deck, tint: tint)
                        clock("-" + Player.clock(max(0, status.duration - status.position)))
                    }
                }
                Button { deck.toggle() } label: {
                    ZStack {
                        Circle().fill(tint.gradient).shadow(color: tint.opacity(0.5), radius: 8, y: 2)
                        Image(systemName: deck.playing ? "pause.fill" : "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                            .offset(x: deck.playing ? 0 : 1.5)
                    }
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(deck.track == nil)
                .help(L("Play or pause"))
                .accessibilityLabel(L("Play or pause"))
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func clock(_ text: String) -> some View {
        Text(text).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
    }
}

/// The shape of the track of a deck, drawn as the player draws its own: a bar every three points, what
/// has been played in the colour of the deck. Clicked or dragged, it moves in the track.
private struct BoothBarLine: View {
    @ObservedObject var deck: BoothDeck
    let tint: Color
    @State private var hovered = false

    var body: some View {
        GeometryReader { box in
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let status = deck.status
                Canvas { context, size in
                    let step: CGFloat = 3
                    let count = max(1, Int(size.width / step))
                    let done = status.duration > 0 ? status.position / status.duration : 0
                    let slice = status.duration > 0 ? deck.wave?.overview(columns: count, total: Int(status.duration * WaveData.perSecond)) : nil
                    var played = Path(), ahead = Path()
                    for bar in 0..<count {
                        // Until the track is read, the plain line of the player.
                        let level = slice.map { CGFloat($0.loud[bar]) / 255 } ?? 0.02
                        let tall = max(2, level * size.height)
                        let x = CGFloat(bar) * step
                        let rect = Path(roundedRect: CGRect(x: x, y: (size.height - tall) / 2, width: step - 1, height: tall), cornerRadius: 1)
                        if Double(x / size.width) < done { played.addPath(rect) } else { ahead.addPath(rect) }
                    }
                    context.fill(played, with: .color(tint))
                    context.fill(ahead, with: .color(Color.primary.opacity(hovered ? 0.32 : 0.22)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let duration = deck.status.duration
                if duration > 0 { deck.seek(to: Double(min(1, max(0, drag.location.x / box.size.width))) * duration) }
            })
            .onHover { hovered = $0 }
        }
        .frame(height: 40)
    }
}
