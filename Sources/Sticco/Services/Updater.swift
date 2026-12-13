import AppKit
import Sparkle

/// Installs a new release from inside Sticco, with Sparkle: it shows what's new, downloads the release from GitHub,
/// checks its EdDSA signature and its Apple code signature, replaces the app and relaunches it.
///
/// Sparkle only runs when the user asks (the update notice, or Check for Updates…). Its own scheduled checks are off
/// (`SUEnableAutomaticChecks` is false in Info.plist): the daily "is there a newer version?" stays with `UpdateChecker`,
/// so on its own Sticco still asks only when it starts and once a day, and not at all when that is turned off.
@MainActor
final class Updater {
    static let shared = Updater()
    nonisolated static let releasesPage = URL(string: "https://github.com/tail-s/sticco/releases/latest")!
    private var controller: SPUStandardUpdaterController?

    /// False for `swift run` builds and builds without an update key: those open the release page instead.
    var isAvailable: Bool { controller != nil }

    /// Whether a bundle has what Sparkle needs: a feed to read and the public key downloads are checked against.
    nonisolated static func canUpdate(_ info: [String: Any]) -> Bool {
        let key = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
        return !key.isEmpty && (feed?.scheme == "https" || feed?.host == "127.0.0.1" || feed?.host == "localhost")
    }

    func start() {
        guard Bundle.main.bundleIdentifier != nil, Self.canUpdate(Bundle.main.infoDictionary ?? [:]) else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        do {
            try controller.updater.start()
            self.controller = controller
        } catch {
            NSLog("Sticco: in-app updates are off, the updater did not start: \(error.localizedDescription)")
        }
    }

    /// Sparkle's window for the newest release, or `fallback` in the browser where Sparkle isn't available.
    func showUpdate(orOpen fallback: URL = releasesPage) {
        if let controller { controller.checkForUpdates(nil) } else { NSWorkspace.shared.open(fallback) }
    }
}
