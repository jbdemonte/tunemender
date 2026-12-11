import Carbon.HIToolbox
import SwiftUI
import TuneMenderCore

/// One keyboard monitor serves the booth and its popover, including the release after a capture.
@MainActor
final class BoothKeyboard: ObservableObject {
    @Published private var input = BoothKeyInput()
    @Published private(set) var refusal: String?
    @Published private(set) var flashes: [BoothKeymap.Action: Int] = [:]
    var listening: BoothKeymap.Action? { input.listening }

    func listen(for action: BoothKeymap.Action, _ booth: Booth) {
        for held in input.listen(for: action) { Self.perform(held, down: false, booth) }
        refusal = nil
    }

    func endEditing(_ booth: Booth) {
        input.cancel()
        for held in input.releaseAll() { Self.perform(held, down: false, booth) }
        refusal = nil
    }

    func reset(_ action: BoothKeymap.Action, _ booth: Booth) {
        input.cancel()
        refusal = nil
        flashSwap(booth.keymap.reset(action), for: action)
    }

    func resetAll(_ booth: Booth) {
        input.cancel()
        refusal = nil
        booth.keymap = .factory
    }

    private func flashSwap(_ change: BoothKeymap.Change, for action: BoothKeymap.Action) {
        if case .swapped(let other) = change {
            flashes[action, default: 0] += 1
            flashes[other, default: 0] += 1
        }
    }

    func intercept(_ event: NSEvent, _ booth: Booth) -> Bool {
        let down = event.type == .keyDown
        let flags = event.modifierFlags
        let modified = !flags.intersection([.command, .option, .control, .shift]).isEmpty
            || (flags.contains(.function) && BoothKeymap.isAssignable(event.keyCode))
        switch input.intercept(event.keyCode, down: down, repeating: down && event.isARepeat, modified: modified) {
        case .pass: return false
        case .consumed: break
        case .release(let action):
            Self.perform(action, down: false, booth)
            // A fresh press after a lost release still belongs to the current responder.
            return !down
        case .assign(let action):
            refusal = nil
            flashSwap(booth.keymap.assign(event.keyCode, to: action), for: action)
        case .reserved: refusal = L("This key is reserved. Choose a letter, number or symbol.")
        case .modified: refusal = L("Press a key without holding a modifier.")
        }
        return true
    }

    func press(_ event: NSEvent, _ booth: Booth) -> Bool {
        if event.isARepeat { return booth.keymap.action(for: event.keyCode) != nil }
        guard let action = input.press(event.keyCode, in: booth.keymap) else { return false }
        Self.perform(action, down: true, booth)
        return true
    }

    /// The one place a command is pressed or released: the keys and the controller both come here.
    static func perform(_ action: BoothKeymap.Action, down: Bool, _ booth: Booth) {
        let a = booth.decks[0], b = booth.decks[1]
        if down {
            switch action {
            case .cueA: a.cueDown()
            case .cueB: b.cueDown()
            case .playA: a.toggle()
            case .playB: b.toggle()
            case .syncA: a.syncPressed()
            case .syncB: b.syncPressed()
            case .loopA: a.toggleLoop()
            case .loopB: b.toggleLoop()
            case .slowA: booth.engine.nudge(0, by: -0.06)
            case .fastA: booth.engine.nudge(0, by: 0.06)
            case .slowB: booth.engine.nudge(1, by: -0.06)
            case .fastB: booth.engine.nudge(1, by: 0.06)
            case .mix: booth.mixNow()
            case .loopInA: a.loopIn()
            case .loopOutA: a.loopOut()
            case .loopExitA: a.exitOrReloop()
            case .jumpBackA: a.jump(by: -a.jumpBeats)
            case .jumpForwardA: a.jump(by: a.jumpBeats)
            case .slipA: a.slip.toggle()
            case .rollQuarterA: a.startRoll(0.25)
            case .rollHalfA: a.startRoll(0.5)
            case .rollOneA: a.startRoll(1)
            case .rollTwoA: a.startRoll(2)
            case .loopInB: b.loopIn()
            case .loopOutB: b.loopOut()
            case .loopExitB: b.exitOrReloop()
            case .jumpBackB: b.jump(by: -b.jumpBeats)
            case .jumpForwardB: b.jump(by: b.jumpBeats)
            case .slipB: b.slip.toggle()
            case .rollQuarterB: b.startRoll(0.25)
            case .rollHalfB: b.startRoll(0.5)
            case .rollOneB: b.startRoll(1)
            case .rollTwoB: b.startRoll(2)
            case .quantize: booth.quantize.toggle()
            case .tapA: a.tap()
            case .tapB: b.tap()
            case .viewA: booth.deckView = .a
            case .viewBoth: booth.deckView = .both
            case .viewB: booth.deckView = .b
            case .pad1: booth.padDown(0)
            case .pad2: booth.padDown(1)
            case .pad3: booth.padDown(2)
            case .pad4: booth.padDown(3)
            case .pad5: booth.padDown(4)
            case .pad6: booth.padDown(5)
            case .pad7: booth.padDown(6)
            case .pad8: booth.padDown(7)
            }
        } else {
            switch action {
            case .cueA: a.cueUp()
            case .cueB: b.cueUp()
            case .slowA, .fastA: booth.engine.nudge(0, by: 0)
            case .slowB, .fastB: booth.engine.nudge(1, by: 0)
            case .rollQuarterA, .rollHalfA, .rollOneA, .rollTwoA: a.endRoll()
            case .rollQuarterB, .rollHalfB, .rollOneB, .rollTwoB: b.endRoll()
            case .pad1: booth.padUp(0)
            case .pad2: booth.padUp(1)
            case .pad3: booth.padUp(2)
            case .pad4: booth.padUp(3)
            case .pad5: booth.padUp(4)
            case .pad6: booth.padUp(5)
            case .pad7: booth.padUp(6)
            case .pad8: booth.padUp(7)
            default: break
            }
        }
    }
}

struct BoothKeys: View {
    typealias Key = BoothKeymap.Action
    static let padActions: [Key] = [.pad1, .pad2, .pad3, .pad4, .pad5, .pad6, .pad7, .pad8]
    @Environment(\.boothSkin) private var skin
    @EnvironmentObject private var booth: Booth
    @ObservedObject var keyboard: BoothKeyboard

    /// Translate the position with the current layout, including the printed accent of a dead key.
    static func name(_ action: Key, in map: BoothKeymap) -> String {
        guard let code = map.key(for: action) else { return L("None") }
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        let layout = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0, count = 0
        var chars = [UniChar](repeating: 0, count: 8)
        let result = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKey, chars.count, &count, &chars)
        guard result == noErr, count > 0 else { return "#\(code)" }
        let printed = String(utf16CodeUnits: chars, count: count)
        let uppercase = printed.uppercased()
        let label = uppercase.count == printed.count ? uppercase : printed
        switch code {
        case 65, 67, 69, 75, 78, 81...89, 91, 92, 95: return L("Keypad %@", label)
        default: return label
        }
    }

    @State private var topic = BoothSheetKind.capturedTopic(.keys)

    /// One command and its key. A click on the key waits for another; the arrow beside it, shown only once
    /// the key was changed, gives the original back.
    private func row(_ title: String, _ action: Key, _ tint: Color) -> some View {
        let listening = keyboard.listening == action
        let name = Self.name(action, in: booth.keymap)
        let changed = booth.keymap.key(for: action) != BoothKeymap.factory.key(for: action)
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold, design: skin.design)).foregroundStyle(skin.text).lineLimit(1).minimumScaleFactor(0.75)
                if listening {
                    Text(keyboard.refusal ?? L("Press a key…")).font(.system(size: 11, design: skin.design)).foregroundStyle(keyboard.refusal == nil ? tint : Color.orange)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 2)
            Pad(symbol: "arrow.counterclockwise", tint: skin.text, role: .navigation, width: 32, height: 30, fontSize: 11) { keyboard.reset(action, booth) }
                .help(L("Restore default key"))
                .accessibilityLabel(L("Restore default key") + " · " + title)
                .opacity(changed ? 1 : 0)
                .disabled(!changed)
            Pad(label: listening ? "…" : name, tint: tint, lit: listening, role: .toggle, height: 30, fontSize: 12.5) { keyboard.listen(for: action, booth) }
                .frame(minWidth: 62).fixedSize()
                .accessibilityLabel(title + " · " + name)
                .accessibilityValue(listening ? L("Press a key…") : name)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 40)
        .background(skin.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .keyframeAnimator(initialValue: 0.0, trigger: keyboard.flashes[action, default: 0]) { content, opacity in
            content.overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(opacity)).allowsHitTesting(false) }
        } keyframes: { _ in
            LinearKeyframe(0.5, duration: 0.1)
            LinearKeyframe(0, duration: 0.35)
        }
    }

    /// Rows side by side in two columns, read down the first and then down the second.
    private func columns(_ rows: [(String, Key)], _ tint: Color) -> some View {
        let half = (rows.count + 1) / 2
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) { ForEach(rows[..<half], id: \.1) { item in row(item.0, item.1, tint) } }
            VStack(spacing: 4) { ForEach(rows[half...], id: \.1) { item in row(item.0, item.1, tint) } }
        }
    }

    private func deck(_ side: Int) -> some View {
        let a = side == 0
        return columns([
            (L("Cue"), a ? .cueA : .cueB),
            (L("Play or pause"), a ? .playA : .playB),
            (L("Sync"), a ? .syncA : .syncB),
            (L("Tap the tempo"), a ? .tapA : .tapB),
            (L("Hold back"), a ? .slowA : .slowB),
            (L("Push"), a ? .fastA : .fastB),
            (L("Jump back"), a ? .jumpBackA : .jumpBackB),
            (L("Jump forward"), a ? .jumpForwardA : .jumpForwardB),
            (L("Slip"), a ? .slipA : .slipB),
            (L("Loop"), a ? .loopA : .loopB),
            (L("Loop in"), a ? .loopInA : .loopInB),
            (L("Loop out"), a ? .loopOutA : .loopOutB),
            (L("Exit / Reloop"), a ? .loopExitA : .loopExitB),
            (L("Loop roll ¼"), a ? .rollQuarterA : .rollQuarterB),
            (L("Loop roll ½"), a ? .rollHalfA : .rollHalfB),
            (L("Loop roll 1"), a ? .rollOneA : .rollOneB),
            (L("Loop roll 2"), a ? .rollTwoA : .rollTwoB)
        ], skin.tint(side))
    }

    /// A key that is not chosen: what it is, and what it does.
    private func line(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 10) {
            Text(keys).font(.system(size: 12.5, weight: .bold, design: .monospaced)).foregroundStyle(skin.text)
                .frame(minWidth: 62, minHeight: 26)
                .background { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(skin.dim.opacity(0.6)) }
            Text(what).font(.system(size: 13, design: skin.design)).foregroundStyle(skin.text)
            Spacer(minLength: 0)
        }
    }

    private static var topics: [BoothTopic] {
        [
            BoothTopic(id: 0, title: L("Deck A"), symbol: "a.circle.fill"),
            BoothTopic(id: 1, title: L("Deck B"), symbol: "b.circle.fill"),
            BoothTopic(id: 2, title: L("Pads"), symbol: "square.grid.2x2"),
            BoothTopic(id: 3, title: L("Mixing"), symbol: "arrow.left.arrow.right")
        ]
    }

    var body: some View {
        BoothSheetFrame(symbol: "keyboard", title: L("Keys"), subtitle: L("Click a key, then press the one you want. If another command already has it, the two swap keys. Escape cancels."),
                        topics: Self.topics, topic: Binding(get: { topic }, set: { keyboard.endEditing(booth); topic = $0 }),
                        footnote: L("The letters shown are those of your keyboard."),
                        trailing: {
            Pad(label: L("Restore all defaults"), symbol: "arrow.counterclockwise", tint: skin.text, role: .navigation, height: 34, fontSize: 12.5) { keyboard.resetAll(booth) }
                .fixedSize()
                .disabled(booth.keymap == .factory)
        }) {
            VStack(alignment: .leading, spacing: 10) {
                switch topic {
                case 1: deck(1)
                case 2:
                    BoothPageTitle(title: L("Pads"), lead: L("No pad has a key until you give it one."))
                    columns(Self.padActions.enumerated().map { (L("Pad %@", "\($0.offset + 1)"), $0.element) }, skin.accent)
                case 3:
                    columns([(L("Mix now"), .mix), (L("Quantize"), .quantize)], skin.accent)
                    BoothPageTitle(title: L("Which decks are shown"), lead: L("No key is set until you give one."))
                        .padding(.top, 8)
                    columns([(L("Show deck A"), .viewA), (L("Show both decks"), .viewBoth), (L("Show deck B"), .viewB)], skin.accent)
                    BoothPageTitle(title: L("Keys that stay as they are"), lead: L("These are the same on every keyboard and cannot be changed."))
                        .padding(.top, 8)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            line("← →", L("Crossfader, towards A or B"))
                            line("⌘F", L("Search the music"))
                            line("↑ ↓", L("Walk through the music"))
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            line("⇧← ⇧→", L("Put the track chosen on A or B"))
                            line("↩", L("Add it to what plays next"))
                            line("Esc", L("Back to the music"))
                        }
                    }
                default: deck(0)
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            // For screen captures while developing: one key changed, another waiting for its key.
            if BoothSheetKind.capturedDemo {
                _ = booth.keymap.assign(BoothKeymap.factory.key(for: .syncA) ?? 13, to: .playA)
                keyboard.listen(for: .tapA, booth)
            }
        }
    }
}
