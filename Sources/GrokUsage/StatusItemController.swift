#if canImport(AppKit)
import AppKit
import GrokUsageCore
import Observation
import SwiftUI

/// Holds a weak controller so notification and event callbacks can hop
/// back to the main actor. Those callbacks are `@Sendable` and cannot capture
/// the main-actor controller directly.
private final class ControllerBox: @unchecked Sendable {
    weak var controller: StatusItemController?
}

@MainActor
final class StatusItemController: NSObject {
    private let model: UsageModel
    private let scheduler: RefreshScheduler
    private let updateScheduler: UpdateScheduler
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<UsagePopoverView>?
    private let callbacks = ControllerBox()
    private var observers: [Any] = []
    private var outsideClickMonitor: Any?

    /// The model is built by the caller on the main actor. A default argument
    /// would be type-checked in a nonisolated context and cannot call this
    /// main-actor initializer.
    init(model: UsageModel) {
        self.model = model
        self.scheduler = RefreshScheduler(model: model)
        self.updateScheduler = UpdateScheduler(model: model)
        self.popover = NSPopover()
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        callbacks.controller = self
    }

    func start() {
        let host = NSHostingController(rootView: UsagePopoverView(model: model))
        host.sizingOptions = .preferredContentSize
        // Clearing the container safe area stops the inset from shifting the card up.
        host.safeAreaRegions = []
        host.view.wantsLayer = true
        hostingController = host
        popover.contentViewController = host
        popover.behavior = .applicationDefined
        popover.appearance = NSAppearance(named: .darkAqua)

        if let button = statusItem.button {
            let image = GrokMark.menuBarImage()
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleProportionallyDown
            button.imageHugsTitle = true
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let box = callbacks
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                box.controller?.scheduler.refreshNow()
            }
        })
        trackModel()

        Task { @MainActor in
            await model.bootstrap()
            applyStatus()
            scheduler.start()
            updateScheduler.start()
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
            return
        }
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
            return
        }
        showPopover(relativeTo: button)
    }

    private func showPopover(relativeTo button: NSStatusBarButton) {
        model.launchAtLogin = LaunchAtLogin.isEnabled
        NSApp.activate()
        // Stay open when the system browser becomes active during sign-in.
        popover.behavior = .applicationDefined
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        resizePopover()
        // Preferred size can settle after the popover is on screen.
        DispatchQueue.main.async { [weak self] in
            self?.resizePopover()
        }
        installOutsideClickMonitor()
    }

    private func closePopover() {
        popover.performClose(nil)
        removeOutsideClickMonitor()
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        let box = callbacks
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated {
                box.controller?.closePopoverIfIdle()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }

    fileprivate func closePopoverIfIdle() {
        guard popover.isShown, !model.signingIn else { return }
        closePopover()
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if model.signingIn {
            menu.addItem(menuItem(L.tr("Cancel", comment: "Cancels the sign-in that is in progress."), action: #selector(cancelSignInFromMenu(_:))))
        } else if model.isSignedIn {
            menu.addItem(menuItem(L.tr("Sign out", comment: "Deletes the saved session and revokes its tokens."), action: #selector(signOutFromMenu(_:))))
        } else {
            menu.addItem(menuItem(L.tr("Sign in", comment: "Starts browser sign-in."), action: #selector(signInFromMenu(_:))))
        }
        menu.addItem(menuItem(L.tr("Refresh now", comment: "Menu action that fetches usage immediately."), action: #selector(refreshFromMenu(_:))))
        let launch = menuItem(L.tr("Launch at login", comment: "Toggles launching the app when the user logs in."), action: #selector(toggleLaunchFromMenu(_:)))
        launch.state = model.launchAtLogin ? .on : .off
        menu.addItem(launch)
        menu.addItem(.separator())
        menu.addItem(updateMenuItem())
        menu.addItem(menuItem(L.tr("Quit", comment: "Quits the menu bar app."), action: #selector(quitFromMenu(_:))))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func updateMenuItem() -> NSMenuItem {
        switch model.updateRow {
        case .check:
            return menuItem(L.tr("Check for Updates", comment: "Looks for a newer GitHub release."), action: #selector(checkForUpdateFromMenu(_:)))
        case .checking:
            let item = menuItem(L.tr("Checking for Updates…", comment: "Shown while a manual update check is running."), action: nil)
            item.isEnabled = false
            return item
        case .upToDate:
            let item = menuItem(L.tr("You're up to date", comment: "Shown briefly after a manual update check finds no newer release."), action: nil)
            item.isEnabled = false
            return item
        case .failed:
            let item = menuItem(L.tr("Update check failed", comment: "Shown briefly when a manual update check cannot reach GitHub."), action: nil)
            item.isEnabled = false
            return item
        case .available(let tag, _):
            return menuItem(
                L.format("Update to %@", comment: "Opens the newer GitHub release. The argument is a tag such as v1.2.3.", tag),
                action: #selector(openUpdateFromMenu(_:))
            )
        }
    }

    private func menuItem(_ title: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func signInFromMenu(_ sender: Any?) {
        if let button = statusItem.button {
            showPopover(relativeTo: button)
        }
        model.signIn()
    }

    @objc private func signOutFromMenu(_ sender: Any?) {
        model.signOut()
    }

    @objc private func cancelSignInFromMenu(_ sender: Any?) {
        model.cancelSignIn()
    }

    @objc private func refreshFromMenu(_ sender: Any?) {
        Task { @MainActor in
            await model.refresh()
        }
    }

    @objc private func toggleLaunchFromMenu(_ sender: Any?) {
        model.toggleLaunchAtLogin()
    }

    @objc private func quitFromMenu(_ sender: Any?) {
        model.quit()
    }

    @objc private func checkForUpdateFromMenu(_ sender: Any?) {
        Task { @MainActor in
            await model.checkForUpdateManually()
        }
    }

    @objc private func openUpdateFromMenu(_ sender: Any?) {
        model.openUpdate()
    }

    fileprivate func applyStatus() {
        guard let button = statusItem.button else { return }
        if let snapshot = model.snapshot {
            button.title = " " + PercentText.menu(snapshot.usedPercent)
            if let end = snapshot.periodEnd {
                button.toolTip = PercentText.used(snapshot.usedPercent) + " · " + L.format(
                    "Resets %@",
                    comment: "Reset time. The argument is a local date and time such as 01.12.2026 17:58.",
                    UsageDateFormat.resets(end, pattern: model.dateFormat)
                )
            } else {
                button.toolTip = PercentText.used(snapshot.usedPercent)
            }
        } else if model.isSignedIn {
            button.title = ""
            button.toolTip = L.tr("Refreshing…", comment: "Shown while a usage refresh is in flight.")
        } else {
            button.title = ""
            button.toolTip = L.tr("Sign in to see your Grok usage.", comment: "Empty state in the popover and menu bar.")
        }
        if popover.isShown {
            resizePopover()
        }
    }

    fileprivate func resizePopover() {
        guard let host = hostingController else { return }
        host.view.layoutSubtreeIfNeeded()
        let size = measuredContentSize(of: host)
        guard size.width > 2, size.height > 2 else { return }
        if popover.contentSize != size {
            popover.contentSize = size
        }
    }

    /// Re-arm after every change. `withObservationTracking` fires once.
    private func trackModel() {
        withObservationTracking {
            _ = model.snapshot?.usedPercent
            _ = model.snapshot?.periodEnd
            _ = model.snapshot?.fetchedAt
            _ = model.isSignedIn
            _ = model.isRefreshing
            _ = model.signingIn
            _ = model.deviceCode
            _ = model.launchAtLogin
            _ = model.dateFormat
            _ = model.renewalDateFormat
            _ = model.updateRow
            _ = model.banner
            _ = model.codeCopied
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyStatus()
                self.resizePopover()
                self.trackModel()
            }
        }
    }

    private func measuredContentSize(of host: NSHostingController<UsagePopoverView>) -> NSSize {
        let preferred = host.preferredContentSize
        if preferred.width > 2, preferred.height > 2 {
            return preferred
        }
        return host.view.fittingSize
    }
}

/// The Grok mark as a monochrome template. Source artwork is the homarr-labs
/// dashboard icon; fills are black so macOS can tint the image.
@MainActor
enum GrokMark {
    /// viewBox width / height from the source SVG (33.33 × 32).
    static let aspect: CGFloat = 33.33 / 32.0
    static let menuBarHeight: CGFloat = 16

    static func menuBarImage() -> NSImage {
        image(height: menuBarHeight)
    }

    static func image(height: CGFloat) -> NSImage {
        let sized = base.copy() as? NSImage ?? base
        sized.size = NSSize(width: height * aspect, height: height)
        sized.isTemplate = true
        sized.accessibilityDescription = L.tr("Grok", comment: "Accessibility label for the menu bar mark.")
        return sized
    }

    private static let base: NSImage = loadBase()

    private static func loadBase() -> NSImage {
        let candidates = [
            Bundle.main.url(forResource: "GrokMark", withExtension: "pdf"),
            Bundle.main.url(forResource: "GrokMark", withExtension: "pdf", subdirectory: "Resources"),
        ]
        for url in candidates.compactMap({ $0 }) {
            if let image = NSImage(contentsOf: url) {
                return image
            }
        }
        // The PDF is copied into the app bundle by build.sh. An empty image
        // keeps the percent label usable if that copy is missing.
        return NSImage(size: NSSize(width: menuBarHeight * aspect, height: menuBarHeight))
    }
}

struct GrokMarkView: View {
    var height: CGFloat = 16

    var body: some View {
        Image(nsImage: GrokMark.image(height: height))
            .renderingMode(.template)
            .resizable()
            .interpolation(.high)
            .frame(width: height * GrokMark.aspect, height: height)
            .accessibilityLabel(L.tr("Grok", comment: "Accessibility label for the menu bar mark."))
    }
}
#endif
