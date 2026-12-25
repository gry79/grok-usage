#if canImport(AppKit)
import AppKit
import GrokUsageCore
import SwiftUI

@MainActor
struct UsagePopoverView: View {
    var model: UsageModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            card
            Divider().background(Color.white.opacity(0.08))
            actions
        }
        .frame(width: 360)
        .background(GrokPalette.background)
    }

    @ViewBuilder
    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot = model.snapshot {
                usageCard(snapshot)
            } else if model.isSignedIn {
                Text(L.tr("Refreshing…", comment: "Shown while a usage refresh is in flight."))
                    .font(.headline)
                    .foregroundStyle(GrokPalette.primary)
            } else if model.signingIn {
                signInProgress
            } else {
                signedOutPrompt
            }
            statusLine
        }
        .padding(16)
    }

    private func usageCard(_ snapshot: UsageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                GrokMarkView(height: 16)
                Text(snapshot.planName ?? L.tr("Grok", comment: "Accessibility label for the menu bar mark."))
                    .font(.headline)
                    .foregroundStyle(GrokPalette.primary)
                Spacer(minLength: 8)
                if let renews = snapshot.renewsAt {
                    Text(L.format(
                        "Renews %@",
                        comment: "Subscription renewal date. The argument is a local date such as 13.10.2027.",
                        UsageDateFormat.renews(renews, pattern: model.renewalDateFormat)
                    ))
                    .font(.subheadline)
                    .foregroundStyle(GrokPalette.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(PercentText.used(snapshot.usedPercent))
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(GrokPalette.primary)
                    Spacer(minLength: 8)
                    if let resets = snapshot.periodEnd {
                        Text(L.format(
                            "Resets %@",
                            comment: "Reset time. The argument is a local date and time such as 01.12.2026 17:58.",
                            UsageDateFormat.resets(resets, pattern: model.dateFormat)
                        ))
                        .font(.subheadline)
                        .foregroundStyle(GrokPalette.secondary)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let resets = snapshot.periodEnd {
                    // Minute ticks keep the countdown current while the popover stays open.
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        if let line = ResetCountdownText.line(until: resets, now: context.date) {
                            Text(line)
                                .font(.caption)
                                .foregroundStyle(GrokPalette.secondary)
                                .multilineTextAlignment(.trailing)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            UsageBar(snapshot: snapshot)
            legend(snapshot)
            Text(PeriodText.footer(snapshot.periodKind))
                .font(.footnote)
                .foregroundStyle(GrokPalette.secondary)
        }
    }

    private func legend(_ snapshot: UsageSnapshot) -> some View {
        let shares = ProductCatalog.visibleShares(snapshot.products)
        return FlowLayout(spacing: 10, lineSpacing: 6) {
            ForEach(shares) { share in
                HStack(spacing: 5) {
                    Circle()
                        .fill(GrokPalette.color(for: share.kind))
                        .frame(width: 7, height: 7)
                    Text(ProductText.label(share))
                        .foregroundStyle(GrokPalette.secondary)
                    Text(PercentText.menu(share.usagePercent))
                        .foregroundStyle(GrokPalette.primary)
                }
                .font(.caption)
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let banner = model.banner {
            Text(banner)
                .font(.caption)
                .foregroundStyle(GrokPalette.error)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.isRefreshing {
            Text(L.tr("Refreshing…", comment: "Shown while a usage refresh is in flight."))
                .font(.caption)
                .foregroundStyle(GrokPalette.secondary)
        } else if let fetched = model.snapshot?.fetchedAt {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(L.format(
                    "Updated %@",
                    comment: "Last successful refresh. The argument is a short time.",
                    UsageDateFormat.clockTime(fetched)
                ))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 8)
                versionLabel
            }
            .font(.caption)
            .foregroundStyle(GrokPalette.secondary)
        }
    }

    /// `v` plus `CFBundleShortVersionString`. Release tags set that string in
    /// `build.sh`. A bundle without it shows the localized fallback.
    private var versionLabel: some View {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return Group {
            if let version = AppVersionLabel.display(shortVersion: shortVersion) {
                Text(verbatim: version)
            } else {
                Text(L.tr("dev", comment: "Shown when the app bundle has no CFBundleShortVersionString."))
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
    }

    private var signedOutPrompt: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                GrokMarkView(height: 18)
                Text(L.tr("Sign in to see your Grok usage.", comment: "Empty state in the popover and menu bar."))
                    .font(.headline)
                    .foregroundStyle(GrokPalette.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(L.tr("Sign in", comment: "Starts browser sign-in.")) {
                model.signIn()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var signInProgress: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let code = model.deviceCode {
                Text(L.tr("Enter this code", comment: "Label above the device-code user code."))
                    .font(.caption)
                    .foregroundStyle(GrokPalette.secondary)
                Text(verbatim: code)
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .foregroundStyle(GrokPalette.primary)
                    .textSelection(.enabled)
                HStack {
                    Button(L.tr("Open verification page", comment: "Opens the device-code verification page.")) {
                        model.openDevicePage()
                    }
                    Button(model.codeCopied
                        ? L.tr("Copied", comment: "Shown after the device code is copied.")
                        : L.tr("Copy code", comment: "Copies the device-code user code.")) {
                        model.copyDeviceCode()
                    }
                }
                .buttonStyle(.borderless)
            } else {
                Text(L.tr("Waiting for browser sign-in…", comment: "Shown while the loopback sign-in is in progress."))
                    .font(.headline)
                    .foregroundStyle(GrokPalette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L.tr("Open the browser again", comment: "Re-opens the loopback sign-in page.")) {
                    model.openBrowserAgain()
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            actionRow(L.tr("Refresh now", comment: "Menu action that fetches usage immediately.")) {
                Task { await model.refresh() }
            }
            actionRow(L.tr("Launch at login", comment: "Toggles launching the app when the user logs in."), checked: model.launchAtLogin) {
                model.toggleLaunchAtLogin()
            }
            if model.signingIn {
                actionRow(L.tr("Cancel", comment: "Cancels the sign-in that is in progress.")) {
                    model.cancelSignIn()
                }
            } else if model.isSignedIn {
                actionRow(L.tr("Sign out", comment: "Deletes the saved session and revokes its tokens.")) {
                    model.signOut()
                }
            } else {
                actionRow(L.tr("Sign in", comment: "Starts browser sign-in.")) {
                    model.signIn()
                }
            }
            actionRow(L.tr("Check for Updates…", comment: "Asks Sparkle to look for an update.")) {
                model.checkForUpdates()
            }
            actionRow(L.tr("Quit", comment: "Quits the menu bar app.")) {
                model.quit()
            }
        }
        .padding(.vertical, 6)
    }

    private func actionRow(_ title: String, checked: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if checked {
                    Image(systemName: "checkmark")
                }
            }
            .font(.body)
            .foregroundStyle(GrokPalette.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct UsageBar: View {
    var snapshot: UsageSnapshot

    var body: some View {
        GeometryReader { geo in
            let segments = ProductCatalog.barSegments(products: snapshot.products)
            ZStack(alignment: .leading) {
                Capsule().fill(GrokPalette.track)
                if segments.isEmpty {
                    if snapshot.usedPercent > 0 {
                        Capsule()
                            .fill(GrokPalette.unknown)
                            .frame(width: width(snapshot.usedPercent / 100, total: geo.size.width))
                    }
                } else {
                    HStack(spacing: 2) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            Capsule()
                                .fill(GrokPalette.color(for: segment.kind))
                                .frame(width: width(segment.fraction, total: geo.size.width))
                        }
                    }
                }
            }
        }
        .frame(height: 6)
        .accessibilityLabel(PercentText.used(snapshot.usedPercent))
    }

    private func width(_ fraction: Double, total: CGFloat) -> CGFloat {
        let clamped = min(max(fraction, 0), 1)
        return max(0, total * clamped)
    }
}

enum GrokPalette {
    static let background = Color(red: 0.09, green: 0.09, blue: 0.10)
    static let primary = Color.white
    static let secondary = Color(white: 0.62)
    static let track = Color(white: 0.18)
    static let error = Color(red: 0.95, green: 0.47, blue: 0.36)
    /// #905AFE. Same sRGB value in light and dark mode.
    static let chat = Color(red: 144.0 / 255.0, green: 90.0 / 255.0, blue: 254.0 / 255.0)
    /// #22C55E. Green, so it is not the Voice teal.
    static let build = Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0)
    /// #FF9800.
    static let bot = Color(red: 255.0 / 255.0, green: 152.0 / 255.0, blue: 0.0 / 255.0)
    /// #14B8A6. Teal, distinct from Cursor blue.
    static let voice = Color(red: 20.0 / 255.0, green: 184.0 / 255.0, blue: 166.0 / 255.0)
    /// #0D84FE.
    static let cursor = Color(red: 13.0 / 255.0, green: 132.0 / 255.0, blue: 254.0 / 255.0)
    static let unknown = Color(white: 0.55)

    static func color(for kind: ProductKind) -> Color {
        switch kind {
        case .chat: return chat
        case .voice: return voice
        case .build: return build
        case .bot: return bot
        case .cursor: return cursor
        case .unknown: return unknown
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 288
        let rows = rows(maxWidth: maxWidth, subviews: subviews)
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(width: size.width, height: size.height)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Subviews.Index]
        var height: CGFloat
    }

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current: [Subviews.Index] = []
        var x: CGFloat = 0
        var height: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.isEmpty && x + size.width > maxWidth {
                rows.append(Row(indices: current, height: height))
                current = []
                x = 0
                height = 0
            }
            current.append(index)
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !current.isEmpty {
            rows.append(Row(indices: current, height: height))
        }
        return rows
    }
}
#endif
