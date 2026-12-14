#if TM_SPARKLE
import AppKit
import Sparkle
#if !TM_UPDATER_TEST
import TuneMenderCore
#endif

/// Sparkle handles the signed feed and archive, validates the extracted app
/// and presents the version, release notes and installation consent.
@MainActor
final class ReleaseUpdater: NSObject, SPUUpdaterDelegate {
    private let policy: UpdatePolicy
    private let busy: () -> Bool
    private var updater: SPUUpdater!
    private var deferred: Task<Void, Never>?

    init(policy: UpdatePolicy, driver: SPUUserDriver, busy: @escaping () -> Bool) throws {
        self.policy = policy
        self.busy = busy
        super.init()
        updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        _ = updater.clearFeedURLFromUserDefaults()
        try updater.start()
    }

    var automatic: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { updater.automaticallyChecksForUpdates = newValue }
    }

    func check() {
        guard updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if busy() { throw CocoaError(.userCancelled) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard policy.accepts(version: item.versionString, archive: item.fileURL,
                             minimumSystem: item.minimumSystemVersion), !busy() else {
            throw CocoaError(.userCancelled)
        }
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard busy() else { return false }
        deferred?.cancel()
        deferred = Task { [weak self] in
            while self?.busy() == true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard self != nil, !Task.isCancelled else { return }
            installHandler()
        }
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        deferred?.cancel()
        deferred = nil
    }
}
#endif
