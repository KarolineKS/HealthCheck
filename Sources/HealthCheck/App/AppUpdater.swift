import Foundation
import Observation
import Sparkle

/// Keeps the app up to date from the versions published on GitHub. Sparkle checks once a day, only accepts what was
/// signed with the project's key and installs when the app quits. HealthCheck lives in the menu bar and may go weeks
/// without quitting, so a version that is ready also shows a button to restart right away.
@MainActor @Observable
final class AppUpdater: NSObject {
    static let shared = AppUpdater()
    static let releasesPage = URL(string: "https://github.com/KarolineKS/HealthCheck/releases")!

    /// Set when a new version is downloaded and waiting for a restart.
    private(set) var readyVersion: String?
    private(set) var canCheck = false
    /// The user's choice; Sparkle stores it in the app's preferences.
    var isAutomatic = false {
        didSet {
            guard let updater = controller?.updater, isAutomatic != oldValue else { return }
            updater.automaticallyChecksForUpdates = isAutomatic
            updater.automaticallyDownloadsUpdates = isAutomatic
        }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var installNow: (() -> Void)?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// False in `swift run`, in tests and in any copy built without an update address.
    var isAvailable: Bool { controller != nil }

    nonisolated static func isConfigured(_ info: [String: Any]?) -> Bool {
        guard let feed = info?["SUFeedURL"] as? String, URL(string: feed)?.scheme != nil,
              let key = info?["SUPublicEDKey"] as? String else { return false }
        return Data(base64Encoded: key)?.count == 32
    }

    /// Called only when the app opens with a window: the command line modes never look for updates.
    func start() {
        guard controller == nil, Self.isConfigured(Bundle.main.infoDictionary) else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        isAutomatic = controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
        }
    }

    func check() { controller?.checkForUpdates(nil) }

    func restartToUpdate() { installNow?() }
}

extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        installNow = immediateInstallHandler
        readyVersion = item.displayVersionString
        return true
    }
}
