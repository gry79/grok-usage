#if canImport(AppKit)
import AppKit
import Combine
import GrokUsageCore
import SwiftUI

/// Holds a weak controller so notification, event, and Combine callbacks can hop
/// back to the main actor. Those callbacks are `@Sendable` and cannot capture
/// the main-actor controller directly.
private final class ControllerBox: @unchecked Sendable {
    weak var controller: StatusItemController?
}

@MainActor
final class StatusItemController: NSObject {
    private let model: UsageModel
    private let scheduler: RefreshScheduler
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<UsagePopoverView>?
    private let callbacks = ControllerBox()
    private var observers: [Any] = []
    private var outsideClickMonitor: Any?
    private var cancellable: AnyCancellable?

    /// The model is built by the caller on the main actor. A default argument
    /// would be type-checked in a nonisolated context and cannot call this
    /// main-actor initializer.
    init(model: UsageModel) {
        self.model = model
        self.scheduler = RefreshScheduler(model: model)
        self.popover = NSPopover()
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        callbacks.controller = self
    }

    func start() {
        let host = NSHostingController(rootView: UsagePopoverView(model: model))
        // macOS 13.0+: keep preferredContentSize in sync with the SwiftUI layout.
        host.sizingOptions = .preferredContentSize
        // safeAreaRegions is macOS 13.3+. Clearing it stops the container inset
        // from shifting the card up. 13.0–13.2 size from fittingSize instead.
        if #available(macOS 13.3, *) {
            host.safeAreaRegions = []
        }
        host.view.wantsLayer = true
        hostingController = host
        popover.contentViewController = host
        popover.behavior = .applicationDefined
        popover.appearance = NSAppearance(named: .darkAqua)

        if let button = statusItem.button {
            let image = StatusIcon.image()
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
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
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { event in
            let held = event.modifierFlags.contains(.option)
            MainActor.assumeIsolated {
                box.controller?.model.optionHeld = held
            }
            return event
        }) {
            observers.append(monitor)
        }

        cancellable = model.objectWillChange.sink { _ in
            // objectWillChange runs before the new values are visible.
            Task { @MainActor in
                box.controller?.applyStatus()
                box.controller?.resizePopover()
            }
        }

        Task { @MainActor in
            await model.bootstrap()
            applyStatus()
            scheduler.start()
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
        model.optionHeld = NSEvent.modifierFlags.contains(.option)
        model.launchAtLogin = LaunchAtLogin.isEnabled
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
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
        menu.addItem(menuItem(L.tr("Quit", comment: "Quits the menu bar app."), action: #selector(quitFromMenu(_:))))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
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

    fileprivate func applyStatus() {
        guard let button = statusItem.button else { return }
        if let snapshot = model.snapshot {
            button.title = " " + PercentText.menu(snapshot.usedPercent)
            if let end = snapshot.periodEnd {
                button.toolTip = PercentText.used(snapshot.usedPercent) + " · " + L.format(
                    "Resets %@",
                    comment: "Reset date. The argument is a short date such as 1 Dec.",
                    UsageDateFormat.resets(end)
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

    /// 13.3+ uses the hosting controller's preferred size (safe area cleared).
    /// 13.0–13.2 use the view's fitting size, which does not need `safeAreaRegions`.
    private func measuredContentSize(of host: NSHostingController<UsagePopoverView>) -> NSSize {
        if #available(macOS 13.3, *) {
            let preferred = host.preferredContentSize
            if preferred.width > 2, preferred.height > 2 {
                return preferred
            }
        }
        return host.view.fittingSize
    }
}

@MainActor
enum StatusIcon {
    static func image() -> NSImage {
        let candidates = [
            Bundle.main.url(forResource: "GrokMark", withExtension: "pdf"),
            Bundle.main.url(forResource: "GrokMark", withExtension: "pdf", subdirectory: "Resources"),
        ]
        for url in candidates.compactMap({ $0 }) {
            if let image = NSImage(contentsOf: url) {
                image.size = NSSize(width: 16, height: 16)
                image.isTemplate = true
                image.accessibilityDescription = L.tr("Grok", comment: "Accessibility label for the menu bar mark.")
                return image
            }
        }
        let fallback = NSImage(
            systemSymbolName: "sparkle",
            accessibilityDescription: L.tr("Grok", comment: "Accessibility label for the menu bar mark.")
        ) ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }
}
#endif
