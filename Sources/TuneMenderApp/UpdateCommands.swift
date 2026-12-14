#if TM_SPARKLE
import SwiftUI
import Sparkle
import TuneMenderCore

@MainActor
final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    @Published private(set) var automatic = false
    @Published private(set) var controller: ReleaseUpdater?
    private weak var app: AppModel?
    private var host = ""
    private var waiting: Task<Void, Never>?

    private var busy: Bool {
        guard let app else { return true }
        return app.launch == .undecided || app.player.isPlaying || app.booth.onAir ||
            app.booth.recording != nil || app.booth.decks.contains(where: { $0.playing }) ||
            app.isBusy || app.transfer.isActive || MP3InfoWindow.writing ||
            app.player.visual.classicImporting || app.player.visual.external.imports.progress != nil
    }

    func start(_ model: AppModel) {
        #if DEBUG
        let local = true
        #else
        let local = false
        #endif
        guard controller == nil, let info = Bundle.main.infoDictionary,
              let policy = UpdatePolicy(info: info, allowLocal: local) else { return }
        app = model
        host = policy.feed.host ?? ""
        let driver = SPUStandardUserDriver(hostBundle: .main, delegate: nil)
        do {
            controller = try ReleaseUpdater(policy: policy, driver: driver) { [weak self] in self?.busy ?? true }
            automatic = controller?.automatic == true
        } catch { NSLog("Sparkle startup: %@", error.localizedDescription) }
    }

    private func consent(_ action: String) -> Bool {
        let prompt = NSAlert()
        prompt.messageText = action
        prompt.informativeText = L("Checking for updates shares your IP address and app version with %@.", host) +
            (busy ? "\n" + L("The update will wait until playback, recording and file operations finish.") : "")
        prompt.addButton(withTitle: L("OK"))
        prompt.addButton(withTitle: L("Cancel"))
        return prompt.runModal() == .alertFirstButtonReturn
    }

    func check() {
        guard consent(L("Check for Updates…")) else { return }
        waiting?.cancel()
        waiting = Task {
            while busy {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            if !Task.isCancelled { controller?.check() }
        }
    }

    func setAutomatic(_ enabled: Bool) {
        guard !enabled || consent(L("Check for updates automatically")) else { return }
        controller?.automatic = enabled
        automatic = controller?.automatic == true
    }
}

struct UpdateCommands: View {
    @ObservedObject var updates = AppUpdates.shared
    var body: some View {
        if updates.controller != nil {
            Button(L("Check for Updates…")) { updates.check() }
            Toggle(L("Check for updates automatically"),
                   isOn: Binding(get: { updates.automatic }, set: updates.setAutomatic))
        }
    }
}
#endif
