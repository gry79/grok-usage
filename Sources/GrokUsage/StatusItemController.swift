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
    private let callbacks = ControllerBox()
    private var observers: [Any] = []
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
        host.view.wantsLayer = true
        popover.contentViewController = host
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentSize = NSSize(width: 320, height: 360)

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
            }
        }

        Task { @MainActor in
            await model.bootstrap()
            applyStatus()
            scheduler.start()
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        model.optionHeld = NSEvent.modifierFlags.contains(.option)
        model.launchAtLogin = LaunchAtLogin.isEnabled
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        resizePopover()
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

    private func resizePopover() {
        guard let host = popover.contentViewController else { return }
        host.view.frame.size.width = 320
        host.view.layoutSubtreeIfNeeded()
        let fitted = host.view.fittingSize.height
        let height = fitted > 120 ? fitted : 360
        popover.contentSize = NSSize(width: 320, height: min(height, 640))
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
