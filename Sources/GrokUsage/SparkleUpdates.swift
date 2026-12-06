#if canImport(AppKit)
import AppKit
import GrokUsageCore
import Sparkle

/// Sparkle 2 standard updater. Settings from `~/.grok-usage/config.json` are
/// applied before the updater starts, and again whenever that file is re-read.
@MainActor
final class SparkleUpdates {
    /// Placeholder in `App/Info.plist` until the public EdDSA key is pasted in.
    static let publicKeyPlaceholder = "REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY"

    private let controller: SPUStandardUpdaterController
    private let configured: Bool
    private var started = false

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        configured = !key.isEmpty && key != Self.publicKeyPlaceholder
    }

    /// Pushes the three update settings into Sparkle. The updater starts once
    /// `SUPublicEDKey` is a real key, so a placeholder build does not raise
    /// Sparkle's misconfiguration alert on every launch.
    func apply(_ config: AppConfig) {
        let updater = controller.updater
        let interval = TimeInterval(config.updateCheckIntervalHours) * 3600
        if !started || updater.automaticallyChecksForUpdates != config.updateCheck {
            updater.automaticallyChecksForUpdates = config.updateCheck
        }
        if !started || updater.updateCheckInterval != interval {
            updater.updateCheckInterval = interval
        }
        if !started || updater.automaticallyDownloadsUpdates != config.automaticallyDownloadsUpdates {
            updater.automaticallyDownloadsUpdates = config.automaticallyDownloadsUpdates
        }
        guard configured, !started else { return }
        controller.startUpdater()
        started = true
    }

    /// Manual check. Sparkle runs this when automatic checks are off.
    /// Returns false when `SUPublicEDKey` is still the placeholder.
    @discardableResult
    func checkForUpdates() -> Bool {
        guard configured else { return false }
        if !started {
            controller.startUpdater()
            started = true
        }
        controller.checkForUpdates(nil)
        return true
    }
}
#endif
