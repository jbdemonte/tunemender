import SwiftUI
import TuneMenderCore

/// The mixing booth, over the whole window: the two tracks sliding by, a deck on each side of the
/// mixer, and under them the lists, the effects and the screens.
struct BoothView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var booth: Booth
    @State private var tab = BoothTab(rawValue: ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_TAB"] ?? "") ?? .lists
    @State private var keys: Any?
    @State private var showsKeys = false
    @State private var showsSettings = false

    var body: some View {
        let skin = BoothSkin.named(booth.skinID)
        VStack(spacing: 8) {
            top(skin)
            VStack(spacing: 4) {
                ScrollingWave(deck: booth.decks[0]).frame(height: 44)
                ScrollingWave(deck: booth.decks[1]).frame(height: 44)
            }
            HStack(alignment: .top, spacing: 8) {
                DeckView(deck: booth.decks[0])
                MixerView().frame(width: 292)
                DeckView(deck: booth.decks[1])
            }
            .frame(height: 286)
            bottom(skin)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: skin.backdrop, startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.boothSkin, skin)
        .environment(\.colorScheme, skin.scheme)
        .foregroundStyle(skin.text)
        .onAppear { keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in handle(event) ? nil : event } }
        .onDisappear { if let keys { NSEvent.removeMonitor(keys) }; keys = nil; release() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in release() }
    }

    // MARK: The bar at the top

    private func top(_ skin: BoothSkin) -> some View {
        HStack(spacing: 10) {
            Pad(symbol: "chevron.left", tint: skin.text, width: 34, height: 28) { booth.shown = false }
                .help(L("Back to the music (Esc). What plays goes on."))
            Text(L("Mixing")).font(.system(size: 20, weight: .heavy, design: skin.design))
            if let problem = booth.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
            Spacer(minLength: 8)
            // The mix that makes itself.
            HStack(spacing: 4) {
                Pad(label: L("Auto mix"), symbol: "wand.and.stars", tint: skin.accent, lit: booth.auto, width: 112, height: 28) { booth.auto.toggle() }
                    .help(L("The two lists play by themselves: near the end of a track, the other deck comes in on the beat while the crossfader goes across."))
                ForEach([8.0, 16, 32], id: \.self) { beats in
                    Pad(label: "\(Int(beats))", tint: skin.accent, lit: booth.autoBeats == beats, width: 30, height: 28) { booth.autoBeats = beats }
                        .help(L("Length of the automatic fade, in beats"))
                }
            }
            RecordButton()
            Pad(symbol: "keyboard", tint: skin.text, lit: showsKeys, width: 34, height: 28) { showsKeys.toggle() }
                .help(L("The keys of the booth"))
                .popover(isPresented: $showsKeys, arrowEdge: .bottom) { BoothKeys().environment(\.boothSkin, skin) }
            Pad(symbol: "slider.horizontal.3", tint: skin.text, lit: showsSettings, width: 34, height: 28) { showsSettings.toggle() }
                .help(L("Outputs, decks and skin of the booth"))
                .popover(isPresented: $showsSettings, arrowEdge: .bottom) { BoothSettings().environmentObject(booth).environmentObject(booth.decks[0]).frame(width: 380) }
        }
        .frame(height: 30)
    }

    // MARK: Under the decks

    private func bottom(_ skin: BoothSkin) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(BoothTab.allCases, id: \.self) { item in
                    Pad(label: item.title, symbol: item.symbol, tint: skin.accent, lit: tab == item, width: 150, height: 24) { tab = item }
                }
                Spacer()
            }
            Group {
                switch tab {
                case .lists: BoothLists()
                case .effects: BoothEffects()
                case .screens: BoothScreens()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minHeight: 150)
    }

    // MARK: Keys

    /// The keys of the booth, by where they sit on the keyboard, whatever its layout. True when the key was for it.
    /// Lets go of whatever a key held: a key whose release is not seen must not keep pushing a deck.
    private func release() {
        for deck in booth.decks { booth.engine.nudge(deck.number, by: 0); deck.cueUp() }
    }

    private func handle(_ event: NSEvent) -> Bool {
        // A key that comes up lets go, wherever the keyboard has gone meanwhile.
        if event.type == .keyUp, let key = BoothKeys.Key(rawValue: event.keyCode) {
            switch key {
            case .cueA: booth.decks[0].cueUp()
            case .cueB: booth.decks[1].cueUp()
            case .slowA, .fastA: booth.engine.nudge(0, by: 0)
            case .slowB, .fastB: booth.engine.nudge(1, by: 0)
            default: break
            }
        }
        guard booth.shown, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }),
              event.windowNumber == window.windowNumber, window.attachedSheet == nil, !(window.firstResponder is NSText),
              event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        let down = event.type == .keyDown
        guard let key = BoothKeys.Key(rawValue: event.keyCode) else { return false }
        if event.isARepeat { return true }
        let a = booth.decks[0], b = booth.decks[1]
        switch key {
        case .escape: if down { booth.shown = false }
        case .cueA: down ? a.cueDown() : a.cueUp()
        case .cueB: down ? b.cueDown() : b.cueUp()
        case .playA: if down { a.toggle() }
        case .playB: if down { b.toggle() }
        case .syncA: if down { a.sync() }
        case .syncB: if down { b.sync() }
        case .loopA: if down { a.toggleLoop() }
        case .loopB: if down { b.toggleLoop() }
        case .slowA: booth.engine.nudge(0, by: down ? -0.06 : 0)
        case .fastA: booth.engine.nudge(0, by: down ? 0.06 : 0)
        case .slowB: booth.engine.nudge(1, by: down ? -0.06 : 0)
        case .fastB: booth.engine.nudge(1, by: down ? 0.06 : 0)
        case .left: if down { booth.mix.crossfader = max(0, booth.mix.crossfader - 0.05) }
        case .right: if down { booth.mix.crossfader = min(1, booth.mix.crossfader + 0.05) }
        case .centre: if down { booth.mix.crossfader = 0.5 }
        }
        return true
    }
}

enum BoothTab: String, CaseIterable {
    case lists, effects, screens

    var title: String {
        switch self {
        case .lists: return L("Lists")
        case .effects: return L("Effects & microphone")
        case .screens: return L("Screens")
        }
    }

    var symbol: String {
        switch self {
        case .lists: return "music.note.list"
        case .effects: return "wand.and.rays"
        case .screens: return "rectangle.on.rectangle"
        }
    }
}

/// The keys of the booth, shown with the letters of the keyboard in use.
struct BoothKeys: View {
    @Environment(\.boothSkin) private var skin

    /// Keys by their place on the keyboard: the same hands on any layout.
    enum Key: UInt16 {
        case escape = 53
        case cueA = 18, playA = 12, syncA = 13, loopA = 14, slowA = 0, fastA = 1
        case cueB = 28, playB = 34, syncB = 31, loopB = 35, slowB = 40, fastB = 37
        case left = 123, right = 124, centre = 125
    }

    /// What is written on a key of the keyboard in use.
    static func name(_ key: Key) -> String {
        switch key {
        case .escape: return "Esc"
        case .left: return "←"
        case .right: return "→"
        case .centre: return "↓"
        default: break
        }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: true) else { return "?" }
        event.flags = []
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &characters)
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }

    private func row(_ what: String, _ a: Key, _ b: Key) -> some View {
        HStack(spacing: 10) {
            keycap(BoothKeys.name(a), skin.deckA)
            Text(what).font(.callout).frame(maxWidth: .infinity)
            keycap(BoothKeys.name(b), skin.deckB)
        }
    }

    private func keycap(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.system(size: 13, weight: .bold, design: .monospaced)).frame(width: 34, height: 26)
            .background(tint.opacity(0.22), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(tint.opacity(0.7)) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack { Text(L("Deck A")).font(.headline); Spacer(); Text(L("Deck B")).font(.headline) }
            row(L("Cue"), .cueA, .cueB)
            row(L("Play or pause"), .playA, .playB)
            row(L("Sync"), .syncA, .syncB)
            row(L("Loop"), .loopA, .loopB)
            row(L("Hold back"), .slowA, .slowB)
            row(L("Push"), .fastA, .fastB)
            Divider()
            HStack(spacing: 10) {
                keycap("←", skin.accent); keycap("↓", skin.accent); keycap("→", skin.accent)
                Text(L("Crossfader: towards A, centre, towards B")).font(.callout)
            }
            HStack(spacing: 10) { keycap("Esc", skin.accent); Text(L("Back to the music")).font(.callout); Spacer() }
        }
        .padding(16)
        .frame(width: 330)
    }
}

// MARK: - One deck

struct DeckView: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck
    @AppStorage("boothRemaining") private var showsRemaining = true

    private var mirrored: Bool { deck.number == 1 }

    var body: some View {
        let tint = skin.tint(deck.number)
        VStack(spacing: 6) {
            info(tint)
            HStack(spacing: 8) {
                if !mirrored { tempo(tint) }
                Platter(deck: deck).frame(maxHeight: .infinity)
                side(tint)
                if mirrored { tempo(tint) }
            }
            .environment(\.layoutDirection, .leftToRight)
            transport(tint)
        }
        .modifier(BoothPlate(padding: 8))
        .overlay(alignment: .top) {
            // The colour of the deck, along its top edge.
            Capsule().fill(tint).frame(height: 2).padding(.horizontal, 20).shadow(color: tint.opacity(skin.glow), radius: 4)
        }
    }

    /// The little screen of the deck: what plays, its tempo, where it is.
    private func info(_ tint: Color) -> some View {
        HStack(spacing: 8) {
            CoverThumbnail(image: deck.cover, side: 36).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(deck.track == nil ? L("No track") : deck.title).font(.system(size: 13, weight: .bold, design: skin.design)).lineLimit(1)
                Text(deck.track?.artist ?? L("Load one from the lists below")).font(.system(size: 10, design: skin.design)).foregroundStyle(skin.screenText.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if deck.loading { ProgressView().controlSize(.small).tint(tint) }
            VStack(alignment: .trailing, spacing: 0) {
                Text(deck.bpm.map { String(format: "%.1f", $0) } ?? "—").font(.system(size: 17, weight: .heavy, design: .monospaced)).foregroundStyle(tint)
                Text(String(format: "%+.1f %%", deck.pitch * deck.range * 100)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(skin.screenText.opacity(0.6))
            }
            .help(deck.grid == nil ? L("The tempo is found once the track is read") : L("Beats per minute as it plays now, and how far from the tempo of the track"))
            .contextMenu {
                if deck.grid != nil {
                    Button(L("Twice the tempo")) { deck.grid = deck.grid?.doubled() }
                    Button(L("Half the tempo")) { deck.grid = deck.grid?.halved() }
                    Button(L("The first beat is here")) { if let grid = deck.grid { deck.grid = grid.shifted(by: deck.status.position - grid.nearest(to: deck.status.position)) } }
                }
            }
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let status = deck.status
                let seconds = showsRemaining ? max(0, status.duration - status.position) : status.position
                Text((showsRemaining ? "-" : "") + Player.clock(seconds)).font(.system(size: 17, weight: .heavy, design: .monospaced))
                    .frame(width: 66, alignment: .trailing)
                    // The last thirty seconds are told: time to bring the other deck in.
                    .foregroundStyle(status.duration > 0 && status.duration - status.position < 30 && status.playing ? Color.red : skin.screenText)
            }
            .onTapGesture { showsRemaining.toggle() }
            .help(L("Click: time left or time played"))
        }
        .foregroundStyle(skin.screenText)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(skin.screen, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous).strokeBorder(skin.edge) }
    }

    /// The tempo slider: down is faster, as on a deck.
    private func tempo(_ tint: Color) -> some View {
        VStack(spacing: 3) {
            BoothLabel(text: L("Tempo"))
            Fader(value: Binding(get: { Float(deck.pitch) }, set: { deck.pitch = Double($0); deck.synced = false }), range: -1...1, rest: 0, tint: tint, marks: 9, flipped: true, cap: CGSize(width: 30, height: 18))
                .frame(width: 36)
            Pad(label: "±\(Int(deck.range * 100))", tint: tint, width: 36, height: 18, fontSize: 9) {
                // The slider keeps its place: the tempo is kept across the change of range.
                let tempo = deck.pitch * deck.range
                let next = deck.range == 0.08 ? 0.16 : deck.range == 0.16 ? 0.5 : 0.08
                deck.range = next
                deck.pitch = max(-1, min(1, tempo / next))
            }
            .help(L("Range of the tempo slider, in percent"))
        }
    }

    /// Beside the platter: the whole track, the marks, the loop, and how the deck behaves.
    private func side(_ tint: Color) -> some View {
        VStack(spacing: 5) {
            OverviewWave(deck: deck).frame(height: 30)
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { slot in
                    Pad(label: "\(slot + 1)", tint: Platter.markColours[slot], lit: deck.marks[slot] != nil, height: 24) { deck.mark(slot) }
                        .contextMenu { Button(L("Forget this mark")) { deck.marks[slot] = nil } }
                        .help(L("A mark: set where the track is, then a press comes back to it. Right-click to forget it."))
                }
            }
            HStack(spacing: 4) {
                Pad(label: "½", tint: skin.accent, width: 30, height: 24) { deck.resizeLoop(0.5) }
                Pad(label: L("Loop") + " " + beats(deck.loopBeats), symbol: "repeat", tint: skin.accent, lit: deck.loop != nil, height: 24) { deck.toggleLoop() }
                    .help(L("Plays this many beats round and round, from here"))
                Pad(label: "2×", tint: skin.accent, width: 30, height: 24) { deck.resizeLoop(2) }
            }
            HStack(spacing: 4) {
                Pad(label: L("Key"), symbol: "lock.fill", tint: tint, lit: deck.keylock, height: 24) { deck.keylock.toggle() }
                    .help(L("Keeps the pitch when the tempo changes"))
                Pad(symbol: "backward.fill", tint: tint, lit: deck.reverse, width: 34, height: 24) { deck.reverse.toggle() }
                    .help(L("Plays backwards"))
            }
            HStack(spacing: 4) {
                Pad(label: L("Brake"), tint: tint, height: 24) { deck.brake() }
                    .help(L("Stops as a record does when its motor is cut"))
                Pad(label: L("Spin"), symbol: "arrow.counterclockwise", tint: tint, height: 24) { deck.spinBack() }
                    .help(L("Throws the record backwards"))
            }
            Pad(label: deck.vinyl ? L("Vinyl") : L("CD"), symbol: deck.vinyl ? "record.circle" : "opticaldisc", tint: skin.text, height: 22) { deck.vinyl.toggle() }
                .help(L("A record, with the inertia of its platter, or a CD player: its rim pushes and holds, its top scratches"))
        }
        .frame(width: 138)
    }

    private func beats(_ value: Double) -> String {
        value >= 1 ? "\(Int(value))" : "1/\(Int((1 / value).rounded()))"
    }

    private func transport(_ tint: Color) -> some View {
        HStack(spacing: 6) {
            Pad(label: L("Cue"), tint: skin.accent, lit: abs(deck.status.position - deck.cue) < 0.02 && deck.track != nil, width: 58, height: 34, fontSize: 12, hold: { down in down ? deck.cueDown() : deck.cueUp() })
                .help(L("Stopped: sets the cue point here, or plays from it while held. Playing: goes back to it and stops."))
            Pad(symbol: deck.playing ? "pause.fill" : "play.fill", tint: tint, lit: deck.playing, width: 70, height: 34, fontSize: 15) { deck.toggle() }
                .help(L("Play or pause"))
            Pad(label: L("Sync"), tint: tint, lit: deck.synced, width: 58, height: 34, fontSize: 12) {
                if deck.synced { deck.synced = false } else { deck.sync() }
            }
            .help(L("Takes the tempo of the other deck and falls in step with its beat"))
            Spacer(minLength: 0)
            Pad(symbol: "minus", tint: tint, width: 32, height: 34, hold: { down in deck.booth.engine.nudge(deck.number, by: down ? -0.06 : 0) })
                .help(L("Holds the track back a little while pressed"))
            Pad(symbol: "plus", tint: tint, width: 32, height: 34, hold: { down in deck.booth.engine.nudge(deck.number, by: down ? 0.06 : 0) })
                .help(L("Pushes the track a little while pressed"))
        }
    }
}

// MARK: - The mixer

struct MixerView: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var booth: Booth

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                MixerStrip(deck: booth.decks[0])
                centre
                MixerStrip(deck: booth.decks[1])
            }
            .frame(maxHeight: .infinity)
            crossfader
        }
        .modifier(BoothPlate(padding: 8))
    }

    private var centre: some View {
        VStack(spacing: 5) {
            BoothLabel(text: L("Master"))
            HStack(spacing: 3) {
                LevelMeter(level: { booth.engine.meters.left }).frame(width: 6)
                LevelMeter(level: { booth.engine.meters.right }).frame(width: 6)
            }
            .frame(height: 74)
            Knob(value: $booth.mix.master, range: 0...1.5, rest: 1, label: L("Volume"), tint: skin.accent, side: 32)
            Spacer(minLength: 0)
            // The headphones: what they hear, and how loud.
            Image(systemName: "headphones").font(.system(size: 11, weight: .bold)).foregroundStyle(booth.phonesOn ? skin.accent : skin.dim)
                .help(booth.phonesOn ? L("Pre-listening goes to the headphones") : L("No second output is chosen for the headphones: see the settings of the booth"))
            Knob(value: $booth.mix.cueMix, rest: 0, label: L("Cue/Mix"), tint: skin.accent, side: 28)
                .help(L("In the headphones: from what is pre-listened to what the room hears"))
            Knob(value: $booth.mix.cueVolume, range: 0...1.5, rest: 1, label: L("Level"), tint: skin.accent, side: 28)
        }
        .frame(width: 52)
        .opacity(1)
    }

    private var crossfader: some View {
        HStack(spacing: 6) {
            Text("A").font(.system(size: 11, weight: .black, design: skin.design)).foregroundStyle(skin.deckA)
            Fader(value: $booth.mix.crossfader, rest: 0.5, horizontal: true, tint: skin.accent, marks: 5, cap: CGSize(width: 22, height: 30))
                .frame(height: 30)
            Text("B").font(.system(size: 11, weight: .black, design: skin.design)).foregroundStyle(skin.deckB)
            Pad(symbol: booth.mix.sharp ? "square.split.2x1" : "line.diagonal", tint: skin.accent, lit: booth.mix.sharp, width: 30, height: 24) { booth.mix.sharp.toggle() }
                .help(booth.mix.sharp ? L("Sharp: both decks at full almost all the way, for cutting") : L("Smooth: one deck fades as the other rises"))
        }
    }
}

/// One channel of the mixer: its gain, its three bands, its filter, its fader and its lamps.
struct MixerStrip: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck

    var body: some View {
        let tint = skin.tint(deck.number)
        HStack(alignment: .top, spacing: 4) {
            if deck.number == 1 { fader(tint) }
            VStack(spacing: 3) {
                Knob(value: $deck.gain, range: 0...2, rest: 1, label: L("Gain"), tint: tint, side: 30)
                Knob(value: $deck.high, range: 0...2, rest: 1, label: L("Treble"), tint: tint, side: 30)
                Knob(value: $deck.mid, range: 0...2, rest: 1, label: L("Mids"), tint: tint, side: 30)
                Knob(value: $deck.low, range: 0...2, rest: 1, label: L("Bass"), tint: tint, side: 30)
                Knob(value: $deck.filter, range: -1...1, rest: 0, label: L("Filter"), tint: skin.accent, side: 30)
            }
            .frame(width: 44)
            if deck.number == 0 { fader(tint) }
        }
    }

    private func fader(_ tint: Color) -> some View {
        VStack(spacing: 4) {
            Pad(symbol: "headphones", tint: tint, lit: deck.pfl, width: 44, height: 22) { deck.pfl.toggle() }
                .help(L("Heard in the headphones, whatever its fader"))
            HStack(spacing: 3) {
                LevelMeter(level: { deck.status.peak }).frame(width: 6)
                Fader(value: $deck.fader, rest: 1, tint: tint, marks: 6, cap: CGSize(width: 26, height: 16)).frame(width: 32)
            }
            Text(deck.letter).font(.system(size: 13, weight: .black, design: skin.design)).foregroundStyle(tint)
        }
        .frame(width: 48)
    }
}

// MARK: - The lists

/// The list of each deck, and between them the collection to pick from.
struct BoothLists: View {
    @EnvironmentObject var booth: Booth

    var body: some View {
        HStack(spacing: 8) {
            DeckList(deck: booth.decks[0])
            BoothBrowser()
            DeckList(deck: booth.decks[1])
        }
    }
}

struct DeckList: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var model: AppModel
    @ObservedObject var deck: BoothDeck
    @State private var hovered: Int?
    @State private var carried: Int?
    @State private var over: Int?

    var body: some View {
        let tint = skin.tint(deck.number)
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(L("Deck %@", deck.letter)).font(.system(size: 12, weight: .heavy, design: skin.design)).foregroundStyle(tint)
                Text(counted(deck.list.count, "track", "tracks")).font(.system(size: 10, design: skin.design)).foregroundStyle(skin.dim)
                Spacer()
                Pad(symbol: "arrow.right.to.line", tint: tint, lit: deck.continues, width: 28, height: 20) { deck.continues.toggle() }
                    .help(deck.continues ? L("At the end of a track, the next of the list starts by itself") : L("At the end of a track, the deck stops"))
                Menu {
                    ForEach(model.playlists.all) { list in
                        Button(list.name) { deck.add(model.playlists.tracks(of: list)) }
                    }
                    if model.playlists.all.isEmpty { Text(L("No playlist yet")) }
                    Divider()
                    Button(L("Empty the list"), role: .destructive) { deck.clearList() }.disabled(deck.list.isEmpty)
                } label: { Image(systemName: "text.badge.plus").font(.system(size: 11, weight: .bold)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(L("Add a playlist to this deck"))
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(deck.list.enumerated()), id: \.offset) { offset, track in
                        let current = deck.index == offset
                        HStack(spacing: 6) {
                            Group {
                                if current { Image(systemName: deck.playing ? "speaker.wave.2.fill" : "record.circle").foregroundStyle(tint) }
                                else if hovered == offset { Image(systemName: "arrow.up.circle.fill").foregroundStyle(tint) }
                                else { Text("\(offset + 1)").foregroundStyle(skin.dim) }
                            }
                            .font(.system(size: 10, weight: .semibold, design: .monospaced)).frame(width: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 11.5, weight: current ? .bold : .medium, design: skin.design))
                                    .foregroundStyle(current ? tint : skin.text).lineLimit(1)
                                Text(track.artist).font(.system(size: 9.5, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if let grid = BeatCache.grid(for: BeatCache.key(track)) {
                                Text(String(format: "%.0f", grid.bpm)).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(skin.dim)
                            }
                            if hovered == offset {
                                Button { deck.remove(at: offset) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .black)).frame(width: 16, height: 16).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).foregroundStyle(skin.dim).help(L("Remove from the list"))
                            }
                            Text(Player.clock(Double(track.duration) / 1000)).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(skin.dim)
                        }
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(current ? tint.opacity(0.16) : hovered == offset ? skin.text.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(alignment: .top) { if over == offset, carried != offset { Capsule().fill(tint).frame(height: 2).offset(y: -1) } }
                        .contentShape(Rectangle())
                        .onHover { hovered = $0 ? offset : (hovered == offset ? nil : hovered) }
                        .onTapGesture(count: 2) { deck.load(at: offset) }
                        .help(L("Double-click to put it on the deck; drag to reorder"))
                        .onDrag { carried = offset; return NSItemProvider(object: "deck:\(offset)" as NSString) }
                        .onDrop(of: [.text], isTargeted: Binding(get: { over == offset }, set: { over = $0 ? offset : (over == offset ? nil : over) })) { _ in
                            guard let carried else { return false }
                            deck.move(from: carried, to: offset)
                            self.carried = nil
                            return true
                        }
                    }
                }
                .padding(3)
            }
            .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
            .overlay {
                if deck.list.isEmpty {
                    Text(L("Nothing on this deck yet: pick tracks in the middle, or add a playlist.")).font(.system(size: 10.5, design: skin.design))
                        .foregroundStyle(skin.dim).multilineTextAlignment(.center).padding(12)
                }
            }
        }
        .modifier(BoothPlate(padding: 7))
    }
}

/// The collection, to search, and the playlists: each track goes to one deck or the other.
struct BoothBrowser: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var booth: Booth
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var playlists: Playlists
    @State private var search = ""
    @State private var source: UUID?
    @State private var hovered: String?

    /// The tracks shown: those of the playlist chosen, or of the whole collection, narrowed by the words typed.
    private var found: [LibraryTrack] {
        func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let pool = playlists.playlist(source).map(playlists.tracks(of:)) ?? library.tracks
        let words = plain(search).split(separator: " ")
        guard !words.isEmpty else { return Array(pool.prefix(300)) }
        var result: [LibraryTrack] = []
        for track in pool {
            let text = plain(track.title + " " + track.artist + " " + track.album)
            if words.allSatisfy({ text.contains($0) }) { result.append(track); if result.count == 300 { break } }
        }
        return result
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Menu {
                    Button(L("The whole collection")) { source = nil }
                    if !playlists.all.isEmpty { Divider() }
                    ForEach(playlists.all) { list in Button(list.name) { source = list.id } }
                } label: {
                    Label(playlists.playlist(source)?.name ?? L("Collection"), systemImage: source == nil ? "music.note.house" : "music.note.list")
                        .font(.system(size: 11, weight: .bold, design: skin.design))
                }
                .menuStyle(.borderlessButton).fixedSize()
                SearchField(text: $search, prompt: L("Title, artist or album"))
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(found) { track in
                        HStack(spacing: 6) {
                            Pad(label: "A", tint: skin.deckA, width: 22, height: 20) { booth.decks[0].add([track]) }
                                .help(L("Add to the list of deck A"))
                            VStack(alignment: .leading, spacing: 0) {
                                Text(track.title.isEmpty ? (track.fileName as NSString).deletingPathExtension : track.title).font(.system(size: 11.5, weight: .medium, design: skin.design)).lineLimit(1)
                                Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — ")).font(.system(size: 9.5, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if let grid = BeatCache.grid(for: BeatCache.key(track)) {
                                Text(String(format: "%.0f", grid.bpm)).font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(skin.dim)
                            }
                            Text(Player.clock(Double(track.duration) / 1000)).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(skin.dim)
                            Pad(label: "B", tint: skin.deckB, width: 22, height: 20) { booth.decks[1].add([track]) }
                                .help(L("Add to the list of deck B"))
                        }
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(hovered == track.id ? skin.text.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .onHover { hovered = $0 ? track.id : (hovered == track.id ? nil : hovered) }
                    }
                }
                .padding(3)
            }
            .background(skin.well, in: RoundedRectangle(cornerRadius: min(8, skin.corner), style: .continuous))
            .overlay {
                if found.isEmpty {
                    Text(library.tracks.isEmpty ? L("The collection is empty: add a music folder first.") : L("Nothing matches “%@”.", search))
                        .font(.system(size: 10.5, design: skin.design)).foregroundStyle(skin.dim).padding(12)
                }
            }
        }
        .modifier(BoothPlate(padding: 7))
        .frame(minWidth: 300)
    }
}
