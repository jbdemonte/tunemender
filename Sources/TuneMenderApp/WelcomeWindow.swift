import SwiftUI
import TuneMenderCore

func launchTrace(_ message: @autoclosure () -> String) {
    #if DEBUG
    FileHandle.standardError.write(Data("LAUNCH \(message())\n".utf8))
    #endif
}

@MainActor
private final class WelcomeChoice: ObservableObject {
    enum Focus: Int, CaseIterable { case main, miniPlayer, onTop, start }
    @Published var window = LaunchWindow.main {
        didSet { focus = window == .main ? .main : .miniPlayer }
    }
    @Published var focus = Focus.main
    @Published var keyboardFocus = false

    func tab(back: Bool) {
        let count = Focus.allCases.count
        focus = Focus(rawValue: (focus.rawValue + (back ? count - 1 : 1)) % count) ?? .main
    }

    @Published var onTop: Bool
    init(onTop: Bool) { self.onTop = onTop }
}

/// Own the draft until Start. Closing for an incoming file or termination bypasses cancellation.
final class WelcomeWindow: NSWindow, NSWindowDelegate {
    private let choice: WelcomeChoice
    private var answer: ((LaunchWindow?, Bool) -> Void)?

    init(onTop: Bool, answer: @escaping (LaunchWindow?, Bool) -> Void) {
        choice = WelcomeChoice(onTop: onTop)
        self.answer = answer
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("welcome")
        title = L("Welcome to TuneMender")
        isReleasedWhenClosed = false
        delegate = self
        var area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["TUNEMENDER_WELCOME_AREA"] {
            let size = NSSizeFromString(text)
            if size.width > 0, size.height > 0 {
                area.size = NSSize(width: min(size.width, area.width), height: min(size.height, area.height))
            }
        }
        #endif
        let width = min(area.width, 640)
        let contentWidth = max(592, width) // Two 260-point cards, their gap and the outer padding.
        let body = LaunchChoiceView(choice: choice) { [weak self] in self?.start() }
            .frame(width: contentWidth).fixedSize(horizontal: false, vertical: true)
            .focusEffectDisabled().tint(Color.brand)
        let host = NSHostingView(rootView: body)
        let height = ceil(host.fittingSize.height)
        let limit = contentRect(forFrameRect: area).height
        if height > limit || contentWidth > width {
            let axes: Axis.Set = contentWidth > width ? [.horizontal, .vertical] : .vertical
            contentView = NSHostingView(rootView: ScrollView(axes) { body }.frame(width: width, height: min(limit, height)))
        } else {
            contentView = host
        }
        setContentSize(NSSize(width: width, height: min(limit, height)))
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    func present() {
        bringForward()
        launchTrace("welcome \(windowNumber) \(frame)")
        #if DEBUG
        if let steps = ProcessInfo.processInfo.environment["TUNEMENDER_WELCOME"] {
            Task { @MainActor in
                for step in steps.split(separator: ";") {
                    try? await Task.sleep(for: .milliseconds(150))
                    let model = AppModel.shared
                    switch step {
                    case "mini": choice.window = .miniPlayer
                    case "main": choice.window = .main
                    case "ontop:on": choice.onTop = true
                    case "ontop:off": choice.onTop = false
                    case "start": start()
                    case "close": performClose(nil)
                    case "escape": cancelOperation(nil)
                    case "cmdw", "cmdw-cyrillic", "tab", "space", "return":
                        let key: (UInt16, String) = step.hasPrefix("cmdw") ? (13, "w") : step == "tab" ? (48, "\t") :
                            step == "space" ? (49, " ") : (36, "\r")
                        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                       modifierFlags: step.hasPrefix("cmdw") ? .command : [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: windowNumber, context: nil,
                                                       characters: key.1, charactersIgnoringModifiers: step == "cmdw-cyrillic" ? "ц" : key.1,
                                                       isARepeat: false, keyCode: key.0) {
                            NSApp.sendEvent(event)
                        }
                    case "quit": NSApp.terminate(nil)
                    case "reopen": _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: true)
                    case "print":
                        let visual = model.player.visual
                        launchTrace("welcome visible \(isVisible) launch \(model.launch) launchWindow \(LaunchWindow.load(.standard)?.rawValue ?? "-") flyingOnTop \(visual.flyingOnTop) playerDetached \(visual.playerDetached) soloByChoice \(visual.soloByChoice) playing \(model.player.isPlaying)")
                    default: break
                    }
                }
            }
        }
        #endif
    }

    func dismiss() {
        answer = nil
        delegate = nil
        close()
    }

    private func start() { answer?(choice.window, choice.onTop) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        answer?(nil, choice.onTop)
        return false
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "w" || event.characters?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            choice.keyboardFocus = true
            switch event.keyCode {
            case 123: choice.window = .main
            case 124: choice.window = .miniPlayer
            case 48: choice.tab(back: event.modifierFlags.contains(.shift))
            case 49:
                switch choice.focus {
                case .main: choice.window = .main
                case .miniPlayer: choice.window = .miniPlayer
                case .onTop: choice.onTop.toggle()
                case .start: start()
                }
            case 36, 76: start()
            case 53: cancelOperation(nil)
            default: super.sendEvent(event)
            }
        } else { super.sendEvent(event) }
    }
}

private struct LaunchChoiceView: View {
    @ObservedObject var choice: WelcomeChoice
    let start: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Text(L("How do you want TuneMender to open?"))
                .font(.title2.bold()).multilineTextAlignment(.center)
            HStack(spacing: 16) {
                card(.main, "macwindow", L("The main window"),
                     L("Your library, playlists, the mixing booth and your drives, in one window, with the player at the bottom."))
                card(.miniPlayer, "rectangle.inset.topright.filled", L("The mini player"),
                     L("A small player on its own, with a queue and an equaliser you can show beside it. The main window opens from the Dock icon whenever you need it."))
            }
            .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $choice.onTop) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Keep the mini player above other windows")).fontWeight(.medium)
                    Text(L("On by default. You can change it later.")).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).overlay { focusRing(.onTop) }
            Divider()
            HStack {
                Text(L("You can change both later in Settings › General.")).foregroundStyle(.secondary)
                Spacer()
                Button(L("Start"), action: start).keyboardShortcut(.defaultAction)
                    .controlSize(.large).buttonStyle(.borderedProminent).overlay { focusRing(.start) }
            }
        }.padding(28)
    }

    @ViewBuilder private func focusRing(_ focus: WelcomeChoice.Focus) -> some View {
        if choice.focus == focus {
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brand, lineWidth: 2)
                .padding(-5).allowsHitTesting(false)
        }
    }

    private func card(_ mode: LaunchWindow, _ icon: String, _ title: String, _ detail: String) -> some View {
        let selected = choice.window == mode
        let shape = RoundedRectangle(cornerRadius: 14)
        return Button {
            choice.keyboardFocus = false
            choice.window = mode
        } label: {
            VStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 32)).foregroundStyle(Color.brand)
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .top)
            .background(selected ? Color.brand.opacity(0.08) : Color.primary.opacity(0.035), in: shape)
            .overlay(shape.strokeBorder(selected ? Color.brand : Color.secondary.opacity(0.25), lineWidth: selected ? 2 : 1))
            .overlay {
                if choice.keyboardFocus && choice.focus == (mode == .main ? .main : .miniPlayer) {
                    shape.strokeBorder(Color.brand, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .padding(-5).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
