import AppKit
import Sparkle

/// Compiled only by test-updates.py. Never linked into the product.
@MainActor
final class LocalDriver: NSObject, SPUUserDriver {
    let mode: String
    var busy = false
    init(_ mode: String) { self.mode = mode }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        fatalError("unexpected startup prompt")
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        precondition(item.versionString == "2" && item.itemDescription?.contains("Second build") == true)
        precondition(mode != "bad-feed" && mode != "offline")
        if mode == "cancel" {
            reply(.dismiss)
            print("dismissed")
            exit(0)
        }
        reply(.install)
    }
    func showUpdateReleaseNotes(with data: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) { fatalError("unexpected external notes") }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        print("No applicable update", error)
        acknowledgement()
        exit(1)
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        print("rejected", mode, (error as NSError).code, error)
        acknowledgement()
        exit(["bad-feed", "bad-archive", "offline"].contains(mode) ? 0 : 1)
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        precondition(mode == "install")
        busy = true
        reply(.install)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            print("deferred")
            fflush(stdout)
            self.busy = false
        }
    }
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() {}
}

@main @MainActor
enum LocalApp {
    static var controller: ReleaseUpdater?
    static func main() throws {
        let bundle = Bundle.main
        precondition(bundle.bundleIdentifier?.hasPrefix("org.tunemender.updateprobe.") == true)
        let settings = UserDefaults.standard
        let home = bundle.bundleURL.deletingLastPathComponent()
        let marker = home.appendingPathComponent("upgraded.txt")
        let session = home.appendingPathComponent("Session.json")
        guard let info = bundle.infoDictionary, let policy = UpdatePolicy(info: info, allowLocal: true),
              policy.local else { fatalError("missing local settings") }
        let bytes = Data(#"{"queue":["synthetic.wav"],"position":18}"#.utf8)
        if policy.build == 2 {
            let previous = try Data(contentsOf: session)
            precondition(previous == bytes && LaunchWindow.load(settings) == .miniPlayer &&
                         settings.integer(forKey: "volume") == 37)
            try "session preferences launchWindow".write(to: marker, atomically: true, encoding: .utf8)
            settings.removePersistentDomain(forName: bundle.bundleIdentifier!)
            settings.synchronize()
            return
        }
        let mode = CommandLine.arguments.last!
        LaunchWindow.miniPlayer.save(settings)
        settings.set(37, forKey: "volume")
        settings.synchronize()
        try bytes.write(to: session)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let driver = LocalDriver(mode)
        controller = try ReleaseUpdater(policy: policy, driver: driver) { driver.busy }
        for selector in ["updater:mayPerformUpdateCheck:error:", "updater:shouldProceedWithUpdate:updateCheck:error:",
                         "updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:"] {
            precondition(controller!.responds(to: NSSelectorFromString(selector)), selector)
        }
        precondition(!controller!.automatic)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if mode == "startup" { print("offline startup"); exit(0) }
            controller?.check()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { print("timeout"); exit(2) }
        app.run()
    }
}
