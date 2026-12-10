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

    private func row(_ title: String, _ action: Key, _ tint: Color) -> some View {
        let listening = keyboard.listening == action
        let name = Self.name(action, in: booth.keymap)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(title).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Button { keyboard.listen(for: action, booth) } label: {
                    Text(name)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6).frame(minWidth: 34).frame(height: 28)
                        .background(tint.opacity(listening ? 0.4 : 0.2), in: Capsule())
                        .overlay { Capsule().strokeBorder(tint.opacity(0.7)) }
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(title + " · " + name)
                .accessibilityValue(listening ? L("Press a key…") : name)
                Button { keyboard.reset(action, booth) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .help(L("Restore default key"))
                .accessibilityLabel(L("Restore default key") + " · " + title)
                .disabled(booth.keymap.key(for: action) == BoothKeymap.factory.key(for: action))
            }
            if listening {
                Text(keyboard.refusal ?? L("Press a key…")).font(.caption).foregroundStyle(skin.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: keyboard.flashes[action, default: 0]) { content, opacity in
            content.background(tint.opacity(opacity), in: RoundedRectangle(cornerRadius: 6))
        } keyframes: { _ in
            LinearKeyframe(0.5, duration: 0.1)
            LinearKeyframe(0, duration: 0.35)
        }
    }

    private func deck(_ side: Int) -> some View {
        let a = side == 0, tint = skin.tint(side)
        return VStack(alignment: .leading, spacing: 4) {
            Text(a ? L("Deck A") : L("Deck B")).font(.headline).foregroundStyle(tint)
            row(L("Cue"), a ? .cueA : .cueB, tint)
            row(L("Play or pause"), a ? .playA : .playB, tint)
            row(L("Sync"), a ? .syncA : .syncB, tint)
            row(L("Loop"), a ? .loopA : .loopB, tint)
            row(L("Tap the tempo"), a ? .tapA : .tapB, tint)
            row(L("Hold back"), a ? .slowA : .slowB, tint)
            row(L("Push"), a ? .fastA : .fastB, tint)
            row(L("Loop in"), a ? .loopInA : .loopInB, tint)
            row(L("Loop out"), a ? .loopOutA : .loopOutB, tint)
            row(L("Exit / Reloop"), a ? .loopExitA : .loopExitB, tint)
            row(L("Jump back"), a ? .jumpBackA : .jumpBackB, tint)
            row(L("Jump forward"), a ? .jumpForwardA : .jumpForwardB, tint)
            row(L("Slip"), a ? .slipA : .slipB, tint)
            row(L("Loop roll ¼"), a ? .rollQuarterA : .rollQuarterB, tint)
            row(L("Loop roll ½"), a ? .rollHalfA : .rollHalfB, tint)
            row(L("Loop roll 1"), a ? .rollOneA : .rollOneB, tint)
            row(L("Loop roll 2"), a ? .rollTwoA : .rollTwoB, tint)
        }
        .frame(maxWidth: .infinity)
    }

    private func line(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 8) {
            Text(keys).font(.system(.callout, design: .monospaced).bold()).frame(minWidth: 56, alignment: .leading)
            Text(what).font(.callout)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 16) { deck(0); Divider(); deck(1) }
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Pads")).font(.headline).foregroundStyle(skin.accent)
                        ForEach(0..<Self.padActions.count, id: \.self) { index in
                            row(L("Pad %@", "\(index + 1)"), Self.padActions[index], skin.accent)
                        }
                    }
                    Divider()
                    row(L("Mix now"), .mix, skin.accent)
                    row(L("Quantize"), .quantize, skin.accent)
                    Divider()
                    line("← →", L("Crossfader, towards A or B"))
                    line("⌘F", L("Search the music"))
                    line("↑ ↓", L("Walk through the music"))
                    line("⇧← ⇧→", L("Put the track chosen on A or B"))
                    line("↩", L("Add it to what plays next"))
                    line("Esc", L("Back to the music"))
                }
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            Button(L("Restore all defaults")) { keyboard.resetAll(booth) }
                .disabled(booth.keymap == .factory)
        }
        .padding(14)
        .frame(width: 590, height: 475)
    }
}
