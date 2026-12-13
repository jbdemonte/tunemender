import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TuneMenderCore

// MARK: - The three windows of the booth bar

/// What the "?", keyboard and sliders buttons of the booth open: one window each, built alike.
enum BoothSheetKind: String, Identifiable {
    case guide, keys, settings
    var id: String { rawValue }

    /// For screen captures while developing: TUNEMENDER_BOOTH_SHEET=guide, keys or settings opens that window
    /// over the booth, and "settings:2" opens it on its third topic.
    static var captured: (kind: BoothSheetKind, topic: Int)? {
        #if DEBUG
        guard let wanted = ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_SHEET"] else { return nil }
        let parts = wanted.split(separator: ":")
        guard let first = parts.first, let kind = BoothSheetKind(rawValue: String(first)) else { return nil }
        return (kind, parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        #else
        return nil
        #endif
    }

    /// "keys:0:demo" shows the keys with one of them changed and another waiting for its key; "settings:0:demo" opens a list.
    static var capturedDemo: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["TUNEMENDER_BOOTH_SHEET"]?.hasSuffix(":demo") == true
        #else
        return false
        #endif
    }

    static func capturedTopic(_ kind: BoothSheetKind) -> Int {
        guard let captured, captured.kind == kind else { return 0 }
        return captured.topic
    }
}

/// One topic of a window: a row on its left.
struct BoothTopic: Identifiable {
    let id: Int
    let title: String
    let symbol: String
}

/// The frame the guide, the keys and the settings share: a title, the topics on the left, one page on the right.
/// Nothing scrolls: a topic is a page.
struct BoothSheetFrame<Trailing: View, Page: View>: View {
    @Environment(\.boothSkin) private var skin
    @Environment(\.dismiss) private var dismiss
    let symbol: String
    let title: String
    let subtitle: String
    let topics: [BoothTopic]
    @Binding var topic: Int
    var footnote = ""
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var page: () -> Page

    /// As large as the window of the booth lets it be, from the smallest that holds a page to a roomy one; what
    /// it shows is drawn a little larger with it, and the rest of the room is left as air round the page.
    @State private var room: CGSize = {
        let window = (NSApp.mainWindow ?? NSApp.windows.filter(\.isVisible).max { $0.frame.width < $1.frame.width })?.contentLayoutRect.size ?? CGSize(width: 1000, height: 640)
        return CGSize(width: min(1240, max(900, window.width - 120)), height: min(780, max(548, window.height - 110)))
    }()
    private var zoom: CGFloat { min(1.18, room.width / 900, room.height / 548) }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(skin.accent)
                    .frame(width: 40, height: 40)
                    .background(skin.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: min(10, skin.corner), style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 19, weight: .heavy, design: skin.design)).foregroundStyle(skin.text)
                    Text(subtitle).font(.system(size: 12, design: skin.design)).foregroundStyle(skin.dim).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                trailing()
                Pad(label: L("Done"), tint: skin.accent, lit: true, role: .navigation, width: 92, height: 34, fontSize: 13) { dismiss() }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(topics) { item in
                        BoothTopicRow(title: item.title, symbol: item.symbol, lit: topic == item.id) { topic = item.id }
                    }
                    Spacer(minLength: 6)
                    if !footnote.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "lightbulb.fill").font(.system(size: 11)).foregroundStyle(skin.accent)
                            Text(footnote).font(.system(size: 11, design: skin.design)).foregroundStyle(skin.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 4).padding(.bottom, 4)
                    }
                }
                .frame(width: 206)
                page()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(BoothPlate(padding: 22))
            }
        }
        .padding(20)
        .frame(width: room.width / zoom, height: room.height / zoom)
        .scaleEffect(zoom)
        .frame(width: room.width, height: room.height)
        .background(LinearGradient(colors: skin.backdrop, startPoint: .top, endPoint: .bottom))
        // Escape closes the window, as it does everywhere else.
        .background { Button("") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .foregroundStyle(skin.text)
        .environment(\.colorScheme, skin.scheme)
        .focusEffectDisabled()
    }
}

/// A topic on the left of a window: lit when its page is shown. Large enough for a hand in a hurry.
private struct BoothTopicRow: View {
    @Environment(\.boothSkin) private var skin
    let title: String
    let symbol: String
    let lit: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(8, skin.corner / 2 + 3), style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold)).frame(width: 20)
                Text(title).font(.system(size: 12.5, weight: .bold, design: skin.design)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .foregroundStyle(lit ? (skin.scheme == .dark || skin.glow > 0.5 ? Color.black.opacity(0.88) : .white) : (hovered ? skin.accent : skin.text))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity).frame(height: 32)
            .background {
                shape.fill(lit ? AnyShapeStyle(skin.accent.gradient) : AnyShapeStyle(skin.buttonFace))
                    .overlay { shape.strokeBorder(lit ? skin.accent : skin.accent.opacity(hovered ? 0.9 : 0.3), lineWidth: 1) }
                    .shadow(color: lit ? skin.accent.opacity(skin.glow * 0.6) : .clear, radius: 5)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

/// The title of a page, with a line under it that says what the page is about.
struct BoothPageTitle: View {
    @Environment(\.boothSkin) private var skin
    let title: String
    var lead = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 18, weight: .heavy, design: skin.design)).foregroundStyle(skin.accent)
            if !lead.isEmpty {
                Text(lead).font(.system(size: 12, design: skin.design)).foregroundStyle(skin.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - The guide

/// The guide of the booth: a topic at a time, each with a drawing and a few short lines.
struct BoothGuide: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject private var booth: Booth
    @State private var topic = BoothSheetKind.capturedTopic(.guide)

    struct Point {
        var mark: Int?
        let title: String
        let text: String
    }

    struct Page {
        let symbol: String
        /// The few words of the list on the left, and the title of the page.
        let short: String
        let title: String
        let lead: String
        let sketch: BoothSketch.Kind
        let points: [Point]
    }

    static var pages: [Page] {
        [
            Page(symbol: "play.fill", short: L("Start here"), title: L("From one track to the next"),
                 lead: L("Three steps are enough. The line under the decks always says what comes next."), sketch: .overview, points: [
                    Point(mark: 1, title: L("Put a track on deck A"), text: L("In Music, under the decks, press A beside a track, or drag it onto the left deck. Then press Play.")),
                    Point(mark: 2, title: L("Get the next one ready on B"), text: L("While A plays, find the next track and press B beside it.")),
                    Point(mark: 3, title: L("Mix to %@", "B"), text: L("Deck B comes in, the crossfader goes across by itself, and deck A stops.")),
                    Point(title: L("Simple or advanced"), text: L("Simple shows what is needed to go from one track to the next. Advanced adds gain, filter, marks, loops, key lock and the headphones."))
                 ]),
            Page(symbol: "opticaldisc.fill", short: L("Decks"), title: L("Decks"),
                 lead: L("A deck plays one track. There are two, so that one can come in while the other goes out."), sketch: .deck, points: [
                    Point(mark: 1, title: L("Play or pause"), text: L("Starts the track of this deck, or stops it where it is.")),
                    Point(mark: 2, title: L("Cue: the starting point"), text: L("It is how a track is made ready: find its first beat, press Cue, and Play will start it right there.")),
                    Point(mark: 3, title: L("The record"), text: L("Turns with the music. Hold it and move it to hear the track under your hand, as on a turntable.")),
                    Point(mark: 4, title: L("Tempo"), text: L("Makes the track play faster (down) or slower (up), to bring it to the tempo of the other deck.")),
                    Point(mark: 5, title: L("Sync"), text: L("Takes the tempo of the other deck by itself, and keeps the beats of the two together.")),
                    Point(title: L("One deck at a time"), text: L("A + B shows both decks. A or B shows one deck across the booth and keeps the other one in a thin band, still playing. Line B up in the headphones while A plays, then come back to A + B to mix."))
                 ]),
            Page(symbol: "waveform", short: L("Waveforms"), title: L("The two waveforms"),
                 lead: L("At the top of the booth, the two tracks slide by, one above the other."), sketch: .wave, points: [
                    Point(mark: 1, title: L("The fixed line"), text: L("What is under the line is what plays now. What is on its right is about to come.")),
                    Point(mark: 2, title: L("Beats"), text: L("A thin line marks each beat, and a number each bar. When the lines of the two tracks fall together, the tracks are in step.")),
                    Point(mark: 3, title: L("Colours"), text: L("Lows, mids and highs each have their colour. Tall means loud: a quiet passage is seen before it is heard.")),
                    Point(title: L("Scratch on the waveforms"), text: L("Off, dragging a waveform moves its track in silence, to rewind it by hand. On, the track is heard under your hand, as a record is."))
                 ]),
            Page(symbol: "slider.vertical.3", short: L("Mixer"), title: L("Mixer"),
                 lead: L("Between the decks: how loud each one is, and which one the room hears. A double-click puts a knob or a fader back to rest."), sketch: .mixer, points: [
                    Point(mark: 1, title: L("Volume"), text: L("How loud this deck goes to the room: at the top it is at full, at the bottom it is silent. The lamps beside it show how loud the track itself is.")),
                    Point(mark: 2, title: L("Bass"), text: L("The kick drum and the bass of this deck. Two tracks with their bass at full sound muddy together: turn one down while the other comes in.")),
                    Point(mark: 3, title: L("Crossfader"), text: L("Goes from one deck to the other: fully left the room hears only A, fully right only B, in the middle both.")),
                    Point(mark: 4, title: L("Level of the room"), text: L("How loud the mix goes out, left and right, in decibels. The red lamp at the top lights when it is too loud and the booth has to hold it back."))
                 ]),
            Page(symbol: "arrow.left.arrow.right", short: L("Next track"), title: L("Going to the next track"),
                 lead: L("Three buttons on the line under the decks. The booth does the fade; never a silence between two tracks."), sketch: .transition, points: [
                    Point(mark: 1, title: L("Mix now"), text: L("Brings the other deck in right now and fades from one to the other by itself. When the two tempos are close it comes in on the beat; otherwise the two simply cross.")),
                    Point(mark: 2, title: L("At the end of the track"), text: L("Asks for one transition: the track plays almost to its end, then the other deck comes in by itself.")),
                    Point(mark: 3, title: L("Auto mix"), text: L("The booth plays by itself: at the end of each track it goes to the other deck, then loads the next track of the lists.")),
                    Point(title: L("By hand"), text: L("Take the crossfader at any moment to finish by hand."))
                 ]),
            Page(symbol: "music.note.list", short: L("Music"), title: L("Finding music"),
                 lead: L("Under the decks, the Music tab lists your collection. The booth only reads it: nothing is written into your music."), sketch: .library, points: [
                    Point(mark: 1, title: L("Search"), text: L("Type a few letters of a title, an artist or an album: the table keeps what matches, in what is opened on the left.")),
                    Point(mark: 2, title: L("A or B"), text: L("With the pointer on a row, press A or B to put the track on that deck. It can also be dragged onto a deck.")),
                    Point(mark: 3, title: L("Up next on %@", "A"), text: L("Drop tracks here, or press ↩ on one: they will play on deck %@ one after the other.", "A")),
                    Point(title: L("Goes well next"), text: L("The filter beside the search keeps the tracks close in tempo to a deck, in a key that mixes with what the room hears."))
                 ]),
            Page(symbol: "headphones", short: L("Headphones"), title: L("Headphones"),
                 lead: L("To hear a track before the room does. The two outputs are chosen in the settings of the booth, under Sound."), sketch: .phones, points: [
                    Point(title: L("A second sound output"), text: L("Pre-listening needs a second sound output: a screen with sound, a USB sound card or USB headphones. The loudspeakers of the Mac and its headphone jack are one and the same output.")),
                    Point(mark: 1, title: L("Pre-listening"), text: L("Sends this deck to your headphones, whatever its volume: to hear a track before the room does.")),
                    Point(mark: 2, title: L("Room"), text: L("Lets the room hear this deck. Put out, it is heard in the headphones only.")),
                    Point(title: L("Cue/Mix"), text: L("What the headphones hear: fully left, only the decks sent to pre-listening; fully right, what the room hears; between the two, both."))
                 ]),
            Page(symbol: "repeat", short: L("Marks and loops"), title: L("Marks, loops and jumps"),
                 lead: L("These controls show on a deck once the booth is in Advanced."), sketch: .loops, points: [
                    Point(mark: 1, title: L("Marks 1 to 8"), text: L("Remembers a place in the track. The first press sets it where the track is; the next ones jump back to it at once.")),
                    Point(mark: 2, title: L("Loop"), text: L("Plays the next beats round and round, to make a passage last. Press again to let the track go on.")),
                    Point(mark: 3, title: L("Jump forward"), text: L("Goes forward by the number of beats beside it, landing on the grid. Inside a loop, it moves the loop.")),
                    Point(title: L("Quantize"), text: L("Marks, loops and beat jumps land on the nearest beat when the tempo of the track is known. One switch for the whole booth."))
                 ]),
            Page(symbol: "wand.and.rays", short: L("Effects and pads"), title: L("Effects, microphone and pads"),
                 lead: L("In the tabs under the decks, beside Music."), sketch: .effects, points: [
                    Point(mark: 1, title: L("Two effects"), text: L("Choose what the effect is on (a deck, the microphone or everything), which effect, its length in beats and how much of it is heard. Then turn it on.")),
                    Point(mark: 2, title: L("Microphone"), text: L("Opens the microphone. It is only listened to while it is on.") + " " + L("Talkover lowers the music while someone speaks.")),
                    Point(mark: 3, title: L("Pads"), text: L("Drop a sound from the Finder or the music table onto a pad. The copy stays in the booth's folder, and the first thirty seconds are played."))
                 ]),
            Page(symbol: "record.circle", short: L("Recording"), title: L("Recording and what was played"),
                 lead: L("The booth remembers the evening for you."), sketch: .record, points: [
                    Point(mark: 1, title: L("Record the mix"), text: L("Records what the room hears, microphone included, in a file you choose (M4A or WAV)")),
                    Point(mark: 2, title: L("Track list"), text: L("When Rec stops, a text file and a cue sheet naming each track are written beside the sound file.")),
                    Point(title: L("Already played"), text: L("What the room heard, evening after evening. An evening ends after more than two hours of silence; the last sixty are kept."))
                 ]),
            Page(symbol: "keyboard", short: L("Keys and controller"), title: L("Keyboard and controller"),
                 lead: L("The booth can be played without the mouse."), sketch: .keys, points: [
                    Point(mark: 1, title: L("Keys"), text: L("Each deck has its keys for Cue, Play, Sync and Loop. The keyboard button at the top of the booth shows them all and lets you change them.")),
                    Point(mark: 2, title: L("Crossfader"), text: L("The left and right arrows move the crossfader, towards A or B.")),
                    Point(title: L("Controller"), text: L("A controller plugged into a USB port can drive the booth. Its buttons and faders are linked to the commands in the settings of the booth, under Controller."))
                 ])
        ]
    }

    var body: some View {
        let pages = Self.pages
        let page = pages[min(max(topic, 0), pages.count - 1)]
        BoothSheetFrame(symbol: "questionmark", title: L("Guide"), subtitle: L("The booth explained, one topic at a time."),
                        topics: pages.enumerated().map { BoothTopic(id: $0.offset, title: $0.element.short, symbol: $0.element.symbol) },
                        topic: $topic, footnote: L("In the booth, rest the pointer on any control: it explains itself."),
                        trailing: { EmptyView() }) {
            VStack(alignment: .leading, spacing: 10) {
                BoothSketch(kind: page.sketch)
                    .frame(maxWidth: .infinity).frame(height: 150)
                    .background(skin.well, in: RoundedRectangle(cornerRadius: min(12, skin.corner), style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: min(12, skin.corner), style: .continuous).strokeBorder(skin.edge) }
                    .accessibilityHidden(true)
                BoothPageTitle(title: page.title, lead: page.lead)
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 9) {
                    ForEach(0..<(page.points.count + 1) / 2, id: \.self) { row in
                        GridRow {
                            point(page.points[row * 2])
                            if row * 2 + 1 < page.points.count { point(page.points[row * 2 + 1]) } else { Color.clear.frame(height: 1) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .id(topic)
        }
    }

    private func point(_ point: Point) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let mark = point.mark { SketchBadge(number: mark) } else {
                Image(systemName: "info").font(.system(size: 10, weight: .heavy)).foregroundStyle(skin.dim)
                    .frame(width: 20, height: 20).background(skin.dim.opacity(0.18), in: Circle())
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(point.title).font(.system(size: 13, weight: .bold, design: skin.design)).foregroundStyle(skin.text)
                Text(point.text).font(.system(size: 11.5, design: skin.design)).foregroundStyle(skin.text.opacity(0.78))
                    .lineSpacing(1).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - The drawings of the guide

/// A number in a disc: on a drawing, and before the line that explains what it points at.
struct SketchBadge: View {
    @Environment(\.boothSkin) private var skin
    let number: Int

    var body: some View {
        Text("\(number)").font(.system(size: 11, weight: .heavy, design: .rounded))
            .foregroundStyle(skin.scheme == .dark || skin.glow > 0.5 ? Color.black.opacity(0.88) : .white)
            .frame(width: 20, height: 20)
            .background(skin.accent, in: Circle())
            .overlay { Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5) }
    }
}

/// Small drawings of the booth, in the colours of its skin: a deck, the mixer, the waveforms…
/// They are pictures: nothing in them is clicked.
struct BoothSketch: View {
    enum Kind { case overview, deck, wave, mixer, transition, library, phones, loops, effects, record, keys }
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject private var booth: Booth
    let kind: Kind

    var body: some View {
        Group {
            switch kind {
            case .overview: overview
            case .deck: deck
            case .wave: wave
            case .mixer: mixer
            case .transition: transition
            case .library: library
            case .phones: phones
            case .loops: loops
            case .effects: effects
            case .record: record
            case .keys: keys
            }
        }
        .padding(12)
        .allowsHitTesting(false)
    }

    // The pieces.

    private func plate<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(10, skin.corner), style: .continuous)
        return content().padding(8)
            .background { shape.fill(LinearGradient(colors: skin.plate, startPoint: .top, endPoint: .bottom)).overlay { shape.strokeBorder(skin.edge) } }
    }

    private func disc(_ tint: Color, side: CGFloat) -> some View {
        ZStack {
            Circle().fill(RadialGradient(colors: skin.disc, center: .center, startRadius: 0, endRadius: side / 2))
            Circle().strokeBorder(LinearGradient(colors: skin.metal, startPoint: .top, endPoint: .bottom), lineWidth: 2)
            Circle().strokeBorder(skin.groove, lineWidth: 1).padding(side * 0.12)
            Circle().strokeBorder(skin.groove, lineWidth: 1).padding(side * 0.22)
            Circle().fill(tint).frame(width: side * 0.34, height: side * 0.34)
            Capsule().fill(Color.white.opacity(0.9)).frame(width: 2, height: side * 0.15).offset(y: -side * 0.08).rotationEffect(.degrees(35))
        }
        .frame(width: side, height: side)
    }

    private func knob(_ side: CGFloat = 20, turn: Double = 0) -> some View {
        Circle().fill(LinearGradient(colors: skin.knob, startPoint: .top, endPoint: .bottom))
            .overlay { Circle().strokeBorder(skin.edge) }
            .overlay(alignment: .top) { Capsule().fill(skin.knobMark).frame(width: 2, height: side * 0.38).padding(.top, 1) }
            .rotationEffect(.degrees(turn))
            .frame(width: side, height: side)
    }

    /// A fader standing up: `at` is where its cap sits, 0 at the bottom and 1 at the top.
    private func fader(_ tint: Color, height: CGFloat, at: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Capsule().fill(skin.slot).frame(width: 4, height: height)
            RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: skin.cap, startPoint: .top, endPoint: .bottom))
                .overlay { Rectangle().fill(tint).frame(height: 2) }
                .frame(width: 20, height: 11)
                .offset(y: (height - 11) * (1 - at))
        }
        .frame(width: 22, height: height)
    }

    private func crossfader(width: CGFloat, at: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(LinearGradient(colors: [skin.deckA, skin.deckB], startPoint: .leading, endPoint: .trailing).opacity(0.55)).frame(width: width, height: 4)
            RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: skin.cap, startPoint: .leading, endPoint: .trailing))
                .overlay { Rectangle().fill(skin.text.opacity(0.5)).frame(width: 1.5) }
                .frame(width: 12, height: 20)
                .offset(x: (width - 12) * at)
        }
        .frame(width: width, height: 20)
    }

    private func meter(_ lamps: Int, lit: Int) -> some View {
        VStack(spacing: 2) {
            ForEach(0..<lamps, id: \.self) { lamp in
                let on = lamps - lamp <= lit
                RoundedRectangle(cornerRadius: 1).fill(on ? (lamp == 0 ? Color.red : lamp < 3 ? Color.yellow : Color.green) : skin.slot)
                    .frame(width: 6, height: 5)
            }
        }
    }

    private func letter(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.system(size: 13, weight: .heavy, design: skin.design)).foregroundStyle(tint)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5, weight: .semibold, design: skin.design)).foregroundStyle(skin.dim).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func arrow(_ width: CGFloat = 34, tint: Color? = nil) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(tint ?? skin.dim).frame(width: width, height: 2)
            Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8)).foregroundStyle(tint ?? skin.dim)
        }
    }

    /// A stretch of music, as the booth draws it: lows, mids and highs, one over the other. Made up, and always the same.
    private func music(seed: Double, line: Bool = true, tint: Color, beats: Bool = true, numbers: Bool = false) -> some View {
        Canvas { context, size in
            let middle = size.height / 2
            var x: CGFloat = 0
            var column = 0.0
            while x < size.width {
                let slow = 0.55 + 0.45 * sin(column * 0.045 + seed)
                let kick = pow(abs(sin(column * 0.196 + seed * 2)), 6)
                let low = (0.25 + 0.6 * kick) * slow
                let mid = (0.18 + 0.3 * abs(sin(column * 0.61 + seed * 3))) * slow
                let high = (0.06 + 0.16 * abs(sin(column * 1.7 + seed))) * slow
                for (level, colour) in [(low, skin.waveLow), (mid, skin.waveMid), (high, skin.waveHigh)] {
                    let tall = max(1, CGFloat(level) * size.height * 0.92)
                    context.fill(Path(CGRect(x: x, y: middle - tall / 2, width: 1.4, height: tall)), with: .color(colour))
                }
                x += 2; column += 1
            }
            if beats {
                var beat = 0
                var at = size.width / 2 - 32 * 9
                while at < size.width {
                    let bar = beat % 4 == 1
                    if at > 0 {
                        context.fill(Path(CGRect(x: at, y: bar ? 0 : size.height * 0.12, width: 1, height: bar ? size.height : size.height * 0.76)), with: .color(skin.text.opacity(bar ? 0.55 : 0.25)))
                        if numbers, bar {
                            context.draw(Text("\(beat / 4 + 7)").font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundColor(skin.text.opacity(0.7)), at: CGPoint(x: at + 3, y: size.height - 6), anchor: .leading)
                        }
                    }
                    at += 32; beat += 1
                }
            }
            if line { context.fill(Path(CGRect(x: size.width / 2 - 1, y: 0, width: 2, height: size.height)), with: .color(tint)) }
        }
        .background(skin.screen)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private func button(_ label: String = "", symbol: String? = nil, tint: Color? = nil, lit: Bool = false, width: CGFloat? = nil, height: CGFloat = 24) -> some View {
        Pad(label: label, symbol: symbol, tint: tint, lit: lit, width: width, height: height, fontSize: 10.5).fixedSize()
    }

    // The drawings.

    private func smallDeck(_ side: Int, playing: Bool, badge: Int) -> some View {
        plate {
            VStack(spacing: 6) {
                HStack(spacing: 6) { letter(side == 0 ? "A" : "B", skin.tint(side)); Spacer(minLength: 0) }
                disc(skin.tint(side), side: 58)
                button(symbol: playing ? "pause.fill" : "play.fill", tint: skin.tint(side), lit: playing, width: 44, height: 20)
            }
            .frame(width: 96)
        }
        .overlay(alignment: .topTrailing) { SketchBadge(number: badge).padding(5) }
    }

    private var overview: some View {
        HStack(spacing: 10) {
            smallDeck(0, playing: true, badge: 1)
            plate {
                VStack(spacing: 8) {
                    HStack(spacing: 18) {
                        fader(skin.deckA, height: 62, at: 0.9)
                        meter(9, lit: 6)
                        fader(skin.deckB, height: 62, at: 0.9)
                    }
                    HStack(spacing: 5) {
                        letter("A", skin.deckA)
                        crossfader(width: 110, at: 0.3)
                        letter("B", skin.deckB)
                    }
                    HStack(spacing: 4) { arrow(60, tint: skin.accent); SketchBadge(number: 3) }
                }
                .frame(width: 170)
            }
            smallDeck(1, playing: false, badge: 2)
        }
    }

    private var deck: some View {
        plate {
            HStack(spacing: 18) {
                VStack(spacing: 4) {
                    words(L("Tempo"))
                    fader(skin.deckA, height: 74, at: 0.55)
                    SketchBadge(number: 4)
                }
                disc(skin.deckA, side: 104).overlay(alignment: .topTrailing) { SketchBadge(number: 3) }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        letter("A", skin.deckA)
                        RoundedRectangle(cornerRadius: 2).fill(skin.text.opacity(0.7)).frame(width: 90, height: 6)
                        RoundedRectangle(cornerRadius: 2).fill(skin.dim.opacity(0.6)).frame(width: 40, height: 6)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        VStack(spacing: 4) { button(L("Cue"), width: 60, height: 36); SketchBadge(number: 2) }
                        VStack(spacing: 4) { button(symbol: "play.fill", tint: skin.deckA, lit: true, width: 60, height: 36); SketchBadge(number: 1) }
                        VStack(spacing: 4) { button(L("Sync"), tint: skin.deckA, width: 60, height: 36); SketchBadge(number: 5) }
                    }
                }
            }
            .padding(.horizontal, 10)
        }
    }

    private var wave: some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topLeading) {
                music(seed: 0.4, tint: skin.deckA, numbers: true)
                letter("A", skin.deckA).padding(4)
            }
            .overlay(alignment: .top) { SketchBadge(number: 1).offset(y: -4) }
            .overlay(alignment: .bottom) { SketchBadge(number: 2).offset(x: 32 * 3 + 12, y: 2) }
            ZStack(alignment: .topLeading) {
                music(seed: 2.1, tint: skin.deckB, numbers: true)
                letter("B", skin.deckB).padding(4)
            }
            .overlay(alignment: .leading) { SketchBadge(number: 3).offset(x: 70) }
        }
    }

    private func tone(_ tint: Color) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) { knob(17, turn: 20); words(L("Treble")).frame(width: 50, alignment: .leading) }
            HStack(spacing: 5) { knob(17); words(L("Mids")).frame(width: 50, alignment: .leading) }
            HStack(spacing: 5) { knob(17, turn: -70); words(L("Bass")).frame(width: 50, alignment: .leading) }
        }
    }

    private var mixer: some View {
        plate {
            VStack(spacing: 6) {
                HStack(alignment: .center, spacing: 14) {
                    tone(skin.deckA).overlay(alignment: .bottomLeading) { SketchBadge(number: 2).offset(x: -24, y: 2) }
                    HStack(spacing: 4) { meter(10, lit: 6); fader(skin.deckA, height: 70, at: 0.85) }
                        .overlay(alignment: .topLeading) { SketchBadge(number: 1).offset(x: -24, y: -2) }
                    VStack(spacing: 3) {
                        words(L("Room"))
                        HStack(spacing: 2) { meter(10, lit: 7); meter(10, lit: 8) }
                    }
                    .overlay(alignment: .top) { SketchBadge(number: 4).offset(y: -24) }
                    HStack(spacing: 4) { fader(skin.deckB, height: 70, at: 0.3); meter(10, lit: 5) }
                    tone(skin.deckB)
                }
                HStack(spacing: 6) {
                    letter("A", skin.deckA)
                    crossfader(width: 230, at: 0.5)
                    letter("B", skin.deckB)
                    SketchBadge(number: 3)
                }
            }
            .padding(.horizontal, 26).padding(.top, 14)
        }
    }

    private var transition: some View {
        VStack(spacing: 8) {
            // The volume of each deck through a transition: A goes out while B comes in.
            Canvas { context, size in
                func curve(_ rising: Bool) -> Path {
                    var path = Path()
                    let from = size.width * 0.3, to = size.width * 0.7, top = 6.0, bottom = size.height - 6
                    path.move(to: CGPoint(x: 0, y: rising ? bottom : top))
                    path.addLine(to: CGPoint(x: from, y: rising ? bottom : top))
                    path.addCurve(to: CGPoint(x: to, y: rising ? top : bottom), control1: CGPoint(x: from + (to - from) * 0.5, y: rising ? bottom : top),
                                  control2: CGPoint(x: from + (to - from) * 0.5, y: rising ? top : bottom))
                    path.addLine(to: CGPoint(x: size.width, y: rising ? top : bottom))
                    return path
                }
                context.fill(Path(CGRect(x: size.width * 0.3, y: 0, width: size.width * 0.4, height: size.height)), with: .color(skin.accent.opacity(0.10)))
                context.stroke(curve(false), with: .color(skin.deckA), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                context.stroke(curve(true), with: .color(skin.deckB), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .overlay(alignment: .topLeading) { letter("A", skin.deckA).padding(.leading, 6).padding(.top, 10) }
            .overlay(alignment: .topTrailing) { letter("B", skin.deckB).padding(.trailing, 6).padding(.top, 10) }
            .frame(width: 400, height: 62)
            .background(skin.screen, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            HStack(spacing: 8) {
                HStack(spacing: 4) { SketchBadge(number: 1); button(L("Mix now"), symbol: "bolt.fill", lit: true, height: 28) }
                HStack(spacing: 4) { SketchBadge(number: 2); button(L("At the end of the track"), symbol: "clock", height: 28) }
                HStack(spacing: 4) { SketchBadge(number: 3); button(L("Auto mix"), symbol: "infinity", height: 28) }
            }
        }
    }

    private func line(_ width: CGFloat, strong: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(strong ? skin.text.opacity(0.75) : skin.dim.opacity(0.55)).frame(width: width, height: 5)
    }

    private func queue(_ side: Int) -> some View {
        plate {
            VStack(alignment: .leading, spacing: 7) {
                letter(side == 0 ? "A" : "B", skin.tint(side))
                ForEach(0..<4, id: \.self) { row in line([46, 34, 52, 40][row], strong: row == 0) }
                Spacer(minLength: 0)
            }
            .frame(width: 62)
        }
    }

    private var library: some View {
        HStack(spacing: 8) {
            queue(0).overlay(alignment: .topTrailing) { SketchBadge(number: 3).padding(5) }
            plate {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .bold)).foregroundStyle(skin.dim)
                            line(60)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 7).frame(width: 200, height: 20)
                        .background(skin.screen, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        SketchBadge(number: 1)
                        Spacer(minLength: 0)
                    }
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill([skin.deckA, skin.accent, skin.deckB, skin.dim][row].opacity(0.7)).frame(width: 16, height: 16)
                            line([92, 70, 104, 80][row], strong: true)
                            line([60, 74, 50, 66][row])
                            Spacer(minLength: 0)
                            if row == 1 {
                                button("A", tint: skin.deckA, width: 26, height: 18)
                                button("B", tint: skin.deckB, width: 26, height: 18)
                                SketchBadge(number: 2)
                            } else {
                                line(22)
                            }
                        }
                        .padding(.horizontal, 5).frame(height: 21)
                        .background(row == 1 ? skin.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                .frame(width: 370)
            }
            queue(1)
        }
    }

    private var phones: some View {
        HStack(spacing: 14) {
            VStack(spacing: 4) { disc(skin.deckB, side: 76); letter("B", skin.deckB) }
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    arrow(tint: skin.deckB)
                    button(symbol: "headphones", tint: skin.deckB, lit: true, width: 40, height: 28)
                    SketchBadge(number: 1)
                    arrow(tint: skin.deckB)
                    Image(systemName: "headphones").font(.system(size: 26, weight: .semibold)).foregroundStyle(skin.text).frame(width: 40)
                    words(L("Headphones"))
                }
                HStack(spacing: 8) {
                    arrow()
                    button(symbol: "speaker.slash.fill", tint: skin.deckB, width: 40, height: 28)
                    SketchBadge(number: 2)
                    arrow()
                    Image(systemName: "hifispeaker.2.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(skin.dim).frame(width: 40)
                    words(L("Room"))
                }
            }
        }
    }

    private var loops: some View {
        VStack(spacing: 8) {
            music(seed: 1.3, tint: skin.deckA)
                .overlay {
                    GeometryReader { box in
                        let from = box.size.width / 2 - 32, wide = 32.0 * 4
                        Rectangle().fill(skin.accent.opacity(0.22))
                            .overlay(alignment: .leading) { Rectangle().fill(skin.accent).frame(width: 2) }
                            .overlay(alignment: .trailing) { Rectangle().fill(skin.accent).frame(width: 2) }
                            .frame(width: wide).offset(x: from)
                        ForEach(0..<2, id: \.self) { mark in
                            Text("\(mark + 1)").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black.opacity(0.85))
                                .frame(width: 13, height: 13).background([skin.deckB, skin.waveMid][mark], in: RoundedRectangle(cornerRadius: 3))
                                .offset(x: [box.size.width / 2 - 32 * 6, box.size.width / 2 + 32 * 6][mark] - 6)
                        }
                    }
                }
                .frame(height: 58)
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    SketchBadge(number: 1)
                    button("1", tint: skin.deckB, lit: true, width: 30); button("2", tint: skin.waveMid, lit: true, width: 30); button("3", width: 30); button("4", width: 30)
                }
                HStack(spacing: 4) {
                    SketchBadge(number: 2)
                    button(L("Loop") + " 4", symbol: "repeat", lit: true); button("2", width: 28); button("4", lit: true, width: 28); button("8", width: 28)
                }
                HStack(spacing: 4) {
                    button(symbol: "arrowtriangle.left.fill", width: 30)
                    Text("4").font(.system(size: 11, weight: .bold, design: skin.design)).foregroundStyle(skin.deckA)
                    button(symbol: "arrowtriangle.right.fill", width: 30)
                    SketchBadge(number: 3)
                }
            }
        }
    }

    private var effects: some View {
        HStack(spacing: 10) {
            plate {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) { SketchBadge(number: 1); letter(L("Effect %@", "1"), skin.accent) }
                    // A sound and its echoes, each fainter than the one before.
                    Canvas { context, size in
                        for echo in 0..<4 {
                            for bar in 0..<5 {
                                let tall = size.height * [0.5, 0.95, 0.7, 0.4, 0.2][bar]
                                let x = CGFloat(echo) * size.width / 4 + CGFloat(bar) * 5
                                context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - tall) / 2, width: 3, height: tall), cornerRadius: 1.5),
                                             with: .color(skin.accent.opacity([1, 0.55, 0.3, 0.14][echo])))
                            }
                        }
                    }
                    .frame(width: 150, height: 40)
                    HStack(spacing: 4) { button(L("Echo"), lit: true); button(L("Reverb")); button(L("On"), lit: true) }
                }
            }
            plate {
                VStack(spacing: 8) {
                    HStack(spacing: 5) { SketchBadge(number: 2); Spacer(minLength: 0) }
                    Image(systemName: "mic.fill").font(.system(size: 30, weight: .semibold)).foregroundStyle(skin.text)
                    button(L("Talk"), symbol: "hand.tap.fill", tint: .red, height: 26)
                }
                .frame(width: 96)
            }
            plate {
                VStack(alignment: .leading, spacing: 5) {
                    SketchBadge(number: 3)
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(0..<4, id: \.self) { column in
                                button("\(row * 4 + column + 1)", lit: row == 0 && column == 2, width: 38, height: 34)
                            }
                        }
                    }
                }
            }
        }
    }

    private func file(_ symbol: String, _ name: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 34, weight: .regular)).foregroundStyle(skin.text)
            Text(name).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(skin.dim)
        }
        .frame(width: 96)
    }

    private var record: some View {
        HStack(spacing: 12) {
            VStack(spacing: 5) {
                button("12:40", symbol: "stop.fill", tint: .red, lit: true, width: 96, height: 32)
                SketchBadge(number: 1)
            }
            arrow(44)
            file("waveform", "mix.m4a")
            Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(skin.dim)
            VStack(spacing: 5) {
                file("list.bullet.rectangle.portrait", "mix.txt")
                SketchBadge(number: 2)
            }
        }
    }

    private func cap(_ action: BoothKeymap.Action, _ what: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(BoothKeys.name(action, in: booth.keymap)).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(skin.text)
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3)
                .frame(width: 44, height: 36)
                .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(skin.buttonFace).overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(tint.opacity(0.8), lineWidth: 1.5) } }
            words(what).frame(width: 50)
        }
    }

    private var keys: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 6) {
                HStack(spacing: 5) { SketchBadge(number: 1); letter(L("Deck A"), skin.deckA) }.frame(height: 20)
                HStack(spacing: 5) { cap(.cueA, L("Cue"), skin.deckA); cap(.playA, "▶", skin.deckA); cap(.syncA, L("Sync"), skin.deckA); cap(.loopA, L("Loop"), skin.deckA) }
            }
            VStack(spacing: 6) {
                HStack(spacing: 5) { SketchBadge(number: 2); letter("A", skin.deckA); letter("B", skin.deckB) }.frame(height: 20)
                HStack(spacing: 5) {
                    ForEach(["←", "→"], id: \.self) { key in
                        Text(key).font(.system(size: 14, weight: .bold)).foregroundStyle(skin.text).frame(width: 44, height: 36)
                            .background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(skin.buttonFace).overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(skin.accent.opacity(0.8), lineWidth: 1.5) } }
                    }
                }
                words(L("Crossfader"))
            }
            VStack(spacing: 6) {
                letter(L("Deck B"), skin.deckB).frame(height: 20)
                HStack(spacing: 5) { cap(.cueB, L("Cue"), skin.deckB); cap(.playB, "▶", skin.deckB); cap(.syncB, L("Sync"), skin.deckB); cap(.loopB, L("Loop"), skin.deckB) }
            }
        }
    }
}

// MARK: - The settings

/// One option of the settings: its name, one line that says what it does, and its control on the right.
struct BoothOption<Control: View>: View {
    @Environment(\.boothSkin) private var skin
    let title: String
    let note: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .bold, design: skin.design)).foregroundStyle(skin.text)
                Text(note).font(.system(size: 11.5, design: skin.design)).foregroundStyle(skin.dim)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, 9)
        .frame(minHeight: 54)
        .overlay(alignment: .bottom) { Rectangle().fill(skin.edge).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
}

/// A switch of the settings: a lit button that says On or Off in letters.
struct BoothSwitch: View {
    @Environment(\.boothSkin) private var skin
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Pad(label: isOn ? L("On") : L("Off"), tint: skin.accent, lit: isOn, role: .toggle, width: 72, height: 32, fontSize: 13) { isOn.toggle() }
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? L("On") : L("Off"))
    }
}

/// A choice among a few: every answer is a button, the one chosen is lit.
struct BoothChoice<Value: Hashable>: View {
    @Environment(\.boothSkin) private var skin
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var tint: Color?
    var minWidth: CGFloat = 58

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.value) { option in
                Pad(label: option.title, tint: tint ?? skin.accent, lit: selection == option.value, role: .toggle, height: 32, fontSize: 12.5) { selection = option.value }
                    .frame(minWidth: minWidth).fixedSize()
                    .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
    }
}

/// A choice in a longer list, such as the sound outputs: a button that says what is chosen and opens the list.
struct BoothMenu: View {
    @Environment(\.boothSkin) private var skin
    let title: String
    let options: [(id: String?, name: String)]
    @Binding var selection: String?
    @State private var shown = false
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(8, skin.corner / 2 + 3), style: .continuous)
        let current = options.first { $0.id == selection }?.name ?? options.first?.name ?? ""
        Button { shown.toggle() } label: {
            HStack(spacing: 6) {
                Text(current).font(.system(size: 12.5, weight: .bold, design: skin.design)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(skin.accent)
            }
            .foregroundStyle(skin.text)
            .padding(.horizontal, 10).frame(width: 260, height: 32)
            .background { shape.fill(skin.buttonFace).overlay { shape.strokeBorder(skin.accent.opacity(hovered ? 0.9 : 0.3), lineWidth: 1) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(current)
        .onAppear { if BoothSheetKind.capturedDemo, title == L("Room") { shown = true } }
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            VStack(spacing: 4) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    Pad(label: option.name, tint: skin.accent, lit: option.id == selection, role: .toggle, height: 32, fontSize: 12.5) { selection = option.id; shown = false }
                }
            }
            .padding(10)
            .frame(width: 300)
            .background(LinearGradient(colors: skin.backdrop, startPoint: .top, endPoint: .bottom))
            .environment(\.boothSkin, skin)
            .environment(\.colorScheme, skin.scheme)
            .focusEffectDisabled()
        }
    }
}

/// What is set once: where the sound goes, how the decks behave, how the booth mixes by itself, and what it looks like.
/// A topic is a page that fits the window: nothing is scrolled to find an option.
struct BoothSettings: View {
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject var booth: Booth
    @ObservedObject private var skins = BoothSkins.shared
    let midi: BoothMidi
    @State private var topic = BoothSheetKind.capturedTopic(.settings)
    /// A skin with warnings, shown when the user asks what is wrong with it.
    @State private var warned: (name: String, messages: [String])?

    private static var topics: [BoothTopic] {
        [
            BoothTopic(id: 0, title: L("Sound"), symbol: "hifispeaker.fill"),
            BoothTopic(id: 1, title: L("Decks"), symbol: "opticaldisc.fill"),
            BoothTopic(id: 2, title: L("Mixing"), symbol: "arrow.left.arrow.right"),
            BoothTopic(id: 3, title: L("Look"), symbol: "paintpalette.fill"),
            BoothTopic(id: 4, title: L("Controller"), symbol: "pianokeys")
        ]
    }

    /// What the room plays on when no output is chosen for it: the player's, when one is chosen there.
    private var roomDefault: String {
        guard let name = booth.playerOutputName else { return L("Output of the system") }
        // Followed, but it would not open: said beside it as a wireless output is.
        return L("Same as the player: %@", name) + (booth.roomDevice == nil && booth.roomFellBack ? " ⚠︎" : "")
    }

    /// The cards of the menu; a wireless output, and the one chosen that would not open (`failed`), are marked.
    private func devices(inputs: Bool, none: String, failed: String? = nil) -> [(id: String?, name: String)] {
        [(id: String?.none, name: none)] + booth.devices.filter { inputs ? $0.inputs > 0 : $0.outputs > 0 }.map {
            (id: String?.some($0.uid), name: $0.name + ($0.wireless || $0.uid == failed ? " ⚠︎" : ""))
        }
    }

    /// What the outputs chosen cannot do, said in words.
    private var advice: (text: String, warning: Bool)? {
        let outputs = booth.devices.filter { $0.outputs > 0 }
        // The headphones' own output left while Split cue was on: split waits to be asked for again.
        if booth.splitIsHeld {
            return (L("Split cue waits since the headphones left: turn it off and on again to hear the pre-listening on the right side of this output."), true)
        }
        // Split between the room and the headphones, the one output already offers the pre-listening.
        if booth.audio.splitInEffect { return nil }
        if outputs.count < 2 {
            return (L("Pre-listening needs a second sound output: a screen with sound, a USB sound card or USB headphones. The loudspeakers of the Mac and its headphone jack are one and the same output.")
                    + " " + L("Or, with this one output, turn on Split cue and use a Y cable."), false)
        } else if booth.phonesDevice != nil, booth.phonesFailed || booth.phonesLost {
            return (L("The output of the headphones cannot be opened: plug them in again, or choose another one."), true)
        } else if booth.phonesDevice != nil, !booth.phonesOn {
            return (L("The headphones play on the same output as the room: choose another one."), true)
        } else if outputs.contains(where: { $0.wireless && ($0.uid == booth.phonesDevice || $0.uid == booth.roomDevice) }) {
            return (L("⚠︎ A wireless output plays late: too late to beat-match by ear."), true)
        }
        return nil
    }

    var body: some View {
        let topics = Self.topics
        BoothSheetFrame(symbol: "slider.horizontal.3", title: L("Settings of the booth"), subtitle: L("What is set once and then left alone. A change is heard or seen at once."),
                        topics: topics, topic: $topic, trailing: { EmptyView() }) {
            VStack(alignment: .leading, spacing: 4) {
                switch topic {
                case 1: decks
                case 2: mixing
                case 3: look
                case 4: controller
                default: sound
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            booth.refreshDevices()
            skins.reload(force: true)
        }
        .alert(L("What is wrong with “%@”", warned?.name ?? ""),
               isPresented: Binding(get: { warned != nil }, set: { if !$0 { warned = nil } })) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text((warned?.messages ?? []).joined(separator: "\n\n"))
        }
    }

    @ViewBuilder private var sound: some View {
        BoothPageTitle(title: L("Sound"), lead: L("Where the music goes out, and where the voice comes in."))
        BoothOption(title: L("Room"), note: L("The output the loudspeakers of the room are plugged into.")) {
            VStack(alignment: .leading, spacing: 4) {
                BoothMenu(title: L("Room"), options: devices(inputs: false, none: roomDefault, failed: booth.roomFellBack ? booth.roomDevice : nil),
                          selection: $booth.roomDevice)
                if booth.usesPlayerSound {
                    Text(L("Plays like the player: its equaliser, balance and volume."))
                        .font(.system(size: 11.5, design: skin.design)).foregroundStyle(skin.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 260, alignment: .leading)
                }
            }
        }
        BoothOption(title: L("Headphones"), note: L("A second output, to hear a track before the room does.")) {
            BoothMenu(title: L("Headphones"), options: devices(inputs: false, none: L("None"), failed: booth.phonesFailed ? booth.phonesDevice : nil),
                      selection: $booth.phonesDevice)
        }
        BoothOption(title: L("Split cue"), note: L("With one output only: the room on the left, the pre-listening on the right, for a Y cable.")) {
            BoothSwitch(title: L("Split cue"), isOn: $booth.splitCue)
        }
        BoothOption(title: L("Microphone"), note: L("The input the booth listens to when its microphone is opened.")) {
            BoothMenu(title: L("Microphone"), options: devices(inputs: true, none: L("Input of the system")), selection: $booth.micDevice)
        }
        if let advice {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: advice.warning ? "exclamationmark.triangle.fill" : "info.circle.fill").font(.system(size: 12))
                Text(advice.text).font(.system(size: 11.5, design: skin.design)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(advice.warning ? Color.orange : skin.dim)
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background((advice.warning ? Color.orange : skin.dim).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.top, 10)
        }
    }

    @ViewBuilder private var decks: some View {
        BoothPageTitle(title: L("Decks"), lead: L("How the two decks answer under the hand."))
        BoothOption(title: L("Vinyl or CD"), note: L("Vinyl: a record, held and moved by hand. CD: a wheel whose top moves the track and whose rim only pushes it.")) {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(booth.decks, id: \.number) { deck in DeckKind(deck: deck) }
            }
        }
        BoothOption(title: L("Range of the tempo"), note: L("How far the tempo sliders go. A small range is finer under the hand; ±8 % suits most music.")) {
            BoothChoice(options: [0.06, 0.08, 0.1, 0.16, 0.5].map { (value: $0, title: "±\(Int(($0 * 100).rounded())) %") },
                        selection: Binding(get: { booth.tempoRange }, set: { booth.tempoRange = $0 }), minWidth: 54)
        }
        BoothOption(title: L("Crossfader"), note: L("“Fades” goes smoothly from one deck to the other. “Cuts” opens a deck at once, for scratching.")) {
            BoothChoice(options: [(value: false, title: L("Fades")), (value: true, title: L("Cuts"))], selection: Binding(get: { booth.sharp }, set: { booth.sharp = $0 }), minWidth: 76)
        }
        BoothOption(title: L("Quantize"), note: L("Marks, loops and beat jumps land on the nearest beat, when the tempo of the track is known.")) {
            BoothSwitch(title: L("Quantize"), isOn: $booth.quantize)
        }
    }

    @ViewBuilder private var mixing: some View {
        BoothPageTitle(title: L("Mixing"), lead: L("What the booth does by itself, and what it keeps."))
        BoothOption(title: L("Length of a transition"), note: L("How long the booth takes to go from one track to the next. 16 beats is about eight seconds of dance music.")) {
            BoothChoice(options: [8.0, 16, 32, 64].map { (value: $0, title: L("%@ beats", "\(Int($0))")) }, selection: $booth.autoBeats, minWidth: 64)
        }
        BoothOption(title: L("Follow the beat"), note: L("While Sync is lit, the deck is nudged, never more than 1.5 %, so that its beats stay on those of the other deck.")) {
            BoothSwitch(title: L("Follow the beat"), isOn: $booth.follows)
        }
        BoothOption(title: L("Even out the level of the tracks"), note: L("Each track is turned up or down to about the same level. The gain knob stays yours.")) {
            BoothSwitch(title: L("Even out the level of the tracks"), isOn: $booth.evenLevel)
        }
        BoothOption(title: L("Keep the lists between sessions"), note: L("The Prepared list and the two Up next queues are found again at the next launch.")) {
            BoothSwitch(title: L("Keep the lists between sessions"), isOn: $booth.keepLists)
        }
        BoothOption(title: L("Write a track list beside the recording"), note: L("When Rec stops, a text file and a cue sheet naming each track are written beside the sound file.")) {
            BoothSwitch(title: L("Write a track list beside the recording"), isOn: $booth.recordingNotes)
        }
    }

    @ViewBuilder private var look: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                BoothPageTitle(title: L("Look"), lead: L("What the booth looks like, and how much it explains."))
                Text(L("Skin")).font(.system(size: 13.5, weight: .bold, design: skin.design))
                let chosen = SkinFile.chosenID(booth.skinID)
                // One list: the three drawn in code, then every file of the folder by name.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], spacing: 8) {
                    ForEach(BoothSkin.all) { item in
                        SkinTile(skin: item, chosen: chosen == item.id) { booth.skinID = item.id }
                    }
                    ForEach(skins.items) { item in
                        if let file = item.skin {
                            SkinTile(skin: file, chosen: chosen == item.id, warnings: item.warnings) { booth.skinID = item.id }
                                .contextMenu {
                                    Button(L("Show in the Finder")) { skins.showInFinder(item) }
                                    Button(L("Duplicate")) {
                                        if let id = skins.duplicate(file) { booth.skinID = id }
                                    }
                                    if !item.warnings.isEmpty {
                                        Button(L("Show what is wrong…")) { warned = (item.name, item.warnings) }
                                    }
                                    Button(L("Delete")) {
                                        if skins.delete(item), chosen == item.id { booth.skinID = BoothSkin.night.id }
                                    }
                                }
                        } else {
                            SkinErrorTile(item: item)
                                .contextMenu {
                                    Button(L("Show in the Finder")) { skins.showInFinder(item) }
                                    Button(L("Delete")) {
                                        if skins.delete(item), chosen == item.id { booth.skinID = BoothSkin.night.id }
                                    }
                                }
                        }
                    }
                }
                .padding(.vertical, 2)
                // In a skin with wide letters the four buttons do not fit on one line: they then take two,
                // rather than push the page out of the window.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { skinButton(0); skinButton(1); skinButton(2); skinButton(3) }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) { skinButton(0); skinButton(1) }
                        HStack(spacing: 6) { skinButton(2); skinButton(3) }
                    }
                    VStack(alignment: .leading, spacing: 6) { skinButton(0); skinButton(1); skinButton(2); skinButton(3) }
                }
                if let notice = skins.notice {
                    Text(notice).font(.system(size: 11, design: skin.design)).foregroundStyle(.orange).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Rectangle().fill(skin.edge).frame(height: 1).padding(.vertical, 4)
                BoothOption(title: L("Show keys as"), note: L("The musical key of a track: on the Camelot wheel (“8A”), in notes (“Am”), or both.")) {
                    BoothChoice(options: BoothKeyStyle.allCases.map { (value: $0, title: $0.title) }, selection: $booth.keyStyle, minWidth: 76)
                }
                BoothOption(title: L("Explain each control under the pointer"), note: L("Turned off, the explanations still come while the Option key is held.")) {
                    BoothSwitch(title: L("Explain each control under the pointer"), isOn: $booth.hints)
                }
            }
            .padding(.trailing, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The four buttons under the skins, by their place.
    @ViewBuilder private func skinButton(_ index: Int) -> some View {
        switch index {
        case 0:
            Pad(label: L("Duplicate this skin…"), symbol: "plus.square.on.square", tint: skin.accent, role: .navigation, height: 30, fontSize: 11) {
                if let id = skins.duplicate(skins.resolved(booth.skinID)) { booth.skinID = id }
            }
            .fixedSize()
        case 1:
            Pad(label: L("Import…"), symbol: "square.and.arrow.down", tint: skin.accent, role: .navigation, height: 30, fontSize: 11) { importSkin() }
                .fixedSize()
        case 2:
            Pad(label: L("Open the folder of skins"), symbol: "folder", tint: skin.accent, role: .navigation, height: 30, fontSize: 11) { BoothSkins.openFolder() }
                .fixedSize()
        default:
            Pad(label: L("Restore the supplied skins"), symbol: "arrow.counterclockwise", tint: skin.accent, role: .navigation, height: 30, fontSize: 11) { restoreSkins() }
                .fixedSize()
        }
    }

    /// A .tmskin chosen in the Finder, put in the folder of the skins and shown.
    private func importSkin() {
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: SkinFile.fileExtension) { panel.allowedContentTypes = [type] }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch skins.importFile(url) {
        case .added(let id), .replaced(let id), .alreadyThere(let id): booth.skinID = id
        case .cancelled, .failed: break
        }
    }

    /// Puts the supplied skins back. When some files of the folder differ from them, one
    /// confirmation first; "Keep mine" restores only the missing ones.
    private func restoreSkins() {
        let changed = skins.changedSupplied()
        guard !changed.isEmpty else {
            skins.restore(replacingChanged: true)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("Restore the supplied skins")
        alert.informativeText = L("%@ files you changed will be replaced.", "\(changed.count)")
        alert.addButton(withTitle: L("Replace"))
        alert.addButton(withTitle: L("Keep mine"))
        alert.addButton(withTitle: L("Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: skins.restore(replacingChanged: true)
        case .alertSecondButtonReturn: skins.restore(replacingChanged: false)
        default: return
        }
    }

    @ViewBuilder private var controller: some View {
        BoothPageTitle(title: L("Controller"), lead: L("Plug a controller into a USB port. It appears here the first time it is seen; “Learn…” links its buttons, faders and platters to the commands of the booth. No controller is preset, and no make is named."))
        // Controllers are few; a drawer full of them is the one page that may scroll.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { BoothControllerSettings(midi: midi) }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .padding(.top, 8)
    }
}

/// Record or CD player, for one deck.
private struct DeckKind: View {
    @Environment(\.boothSkin) private var skin
    @ObservedObject var deck: BoothDeck

    var body: some View {
        HStack(spacing: 8) {
            Text(deck.letter).font(.system(size: 13, weight: .heavy, design: skin.design)).foregroundStyle(skin.tint(deck.number))
                .accessibilityLabel(L("Deck %@", deck.letter))
            BoothChoice(options: [(value: true, title: L("Vinyl")), (value: false, title: L("CD"))], selection: $deck.vinyl, tint: skin.tint(deck.number), minWidth: 76)
        }
    }
}

/// A skin of the folder that cannot be read: greyed, with what is wrong with it, and not chosen.
private struct SkinErrorTile: View {
    @Environment(\.boothSkin) private var current
    let item: BoothSkins.Item

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.orange)
                Text(item.name).font(.system(size: 12.5, weight: .bold, design: current.design)).foregroundStyle(current.text).lineLimit(1)
            }
            Text(item.error ?? L("This skin cannot be read.")).font(.system(size: 10.5, design: current.design))
                .foregroundStyle(.orange).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(shape.fill(current.buttonFace))
        .overlay(shape.strokeBorder(current.text.opacity(0.18), lineWidth: 1))
        .opacity(0.6)
        .help(item.error ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L("Invalid skin %@", item.name))
    }
}

/// A skin, shown by its own colours: its ground, its two decks and its accent.
private struct SkinTile: View {
    @Environment(\.boothSkin) private var current
    let skin: BoothSkin
    let chosen: Bool
    var warnings: [String] = []
    let action: () -> Void
    @State private var hovered = false

    /// The description and the author of the file, when it says who wrote it and what it is.
    private var tooltip: String {
        var parts: [String] = []
        if let author = skin.metadata?.author, !author.isEmpty { parts.append(L("by %@", author)) }
        if let description = skin.metadata?.description, !description.isEmpty { parts.append(description) }
        return parts.joined(separator: "\n")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    Circle().fill(skin.deckA).frame(width: 11, height: 11)
                    Circle().fill(skin.deckB).frame(width: 11, height: 11)
                    Circle().fill(skin.accent).frame(width: 11, height: 11)
                }
                .padding(.horizontal, 7).padding(.vertical, 6)
                .background(LinearGradient(colors: skin.plate, startPoint: .top, endPoint: .bottom), in: Capsule())
                Text(skin.title).font(.system(size: 12.5, weight: .bold, design: skin.design)).foregroundStyle(skin.text).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(skin.accent) }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background { shape.fill(LinearGradient(colors: skin.backdrop, startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(chosen ? current.accent : current.text.opacity(hovered ? 0.6 : 0.22), lineWidth: chosen ? 2.5 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .overlay(alignment: .topTrailing) {
            if !warnings.isEmpty {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.orange)
                    .padding(5)
                    .help(warnings.joined(separator: "\n"))
            }
        }
        .onHover { hovered = $0 }
        .accessibilityLabel(skin.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
