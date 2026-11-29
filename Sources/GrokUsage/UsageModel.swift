#if canImport(AppKit)
import AppKit
import Foundation
import GrokUsageCore

@MainActor
final class UsageModel: ObservableObject {
    @Published var snapshot: UsageSnapshot?
    @Published var isSignedIn = false
    @Published var isRefreshing = false
    @Published var banner: String?
    @Published var launchAtLogin = false
    @Published var optionHeld = false
    @Published var signingIn = false
    @Published var browserURL: URL?
    @Published var deviceCode: String?
    @Published var deviceURL: URL?
    @Published var codeCopied = false

    private let paths: AppPaths
    private let client: URLSessionHTTPClient
    private let credentials: CredentialStore
    private let cache: CacheStore
    private let config: ConfigStore
    private let service: UsageService
    private let auth: XaiOAuthProvider
    private var refreshGeneration = 0
    private var loginTask: Task<Void, Never>?

    init(paths: AppPaths = .live()) {
        self.paths = paths
        let client = URLSessionHTTPClient()
        self.client = client
        self.credentials = CredentialStore(paths: paths)
        self.cache = CacheStore(paths: paths)
        self.config = ConfigStore(paths: paths)
        self.service = UsageService(client: client, credentials: credentials, cache: cache)
        self.auth = XaiOAuthProvider(client: client)
    }

    func bootstrap() async {
        launchAtLogin = LaunchAtLogin.isEnabled
        do {
            if let stored = try await credentials.load() {
                isSignedIn = !stored.accessToken.isEmpty
                snapshot = isSignedIn ? await cache.load() : nil
            } else {
                isSignedIn = false
                snapshot = nil
            }
        } catch {
            isSignedIn = false
            snapshot = nil
            banner = L.tr("Couldn't read saved credentials.", comment: "Shown when credentials.json cannot be read.")
        }
    }

    /// Re-reads `config.json` so a new poll interval takes effect without a restart.
    func currentPollInterval() async -> Int {
        (try? await config.load())?.pollIntervalSeconds ?? AppConfig.defaultPollIntervalSeconds
    }

    func refresh() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        isRefreshing = true
        let outcome = await service.refresh()
        guard generation == refreshGeneration else { return }
        isRefreshing = false
        apply(outcome)
    }

    func toggleLaunchAtLogin() {
        let next = !launchAtLogin
        do {
            try LaunchAtLogin.setEnabled(next)
            launchAtLogin = LaunchAtLogin.isEnabled
        } catch {
            launchAtLogin = LaunchAtLogin.isEnabled
            banner = L.tr(
                "Launch at login could not be changed.",
                comment: "Shown when SMAppService refuses to register or unregister the app."
            )
        }
    }

    func signIn() {
        loginTask?.cancel()
        refreshGeneration += 1
        isRefreshing = false
        signingIn = true
        banner = nil
        deviceCode = nil
        deviceURL = nil
        codeCopied = false
        loginTask = Task { @MainActor [weak self] in
            await self?.runSignIn()
        }
    }

    func cancelSignIn() {
        loginTask?.cancel()
        loginTask = nil
        signingIn = false
        browserURL = nil
        deviceCode = nil
        deviceURL = nil
        banner = L.tr("Sign-in was cancelled.", comment: "Shown when the user cancels browser or device sign-in.")
    }

    func signOut() {
        loginTask?.cancel()
        loginTask = nil
        refreshGeneration += 1
        isRefreshing = false
        signingIn = false
        browserURL = nil
        deviceCode = nil
        deviceURL = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let existing = try? await self.credentials.load()
            await self.service.invalidate()
            try? await self.credentials.clear()
            try? await self.cache.clear()
            if let existing {
                await self.auth.revoke(existing)
            }
            self.isSignedIn = false
            self.snapshot = nil
            self.banner = nil
        }
    }

    func copyDeviceCode() {
        guard let deviceCode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(deviceCode, forType: .string)
        codeCopied = true
    }

    func openBrowserAgain() {
        if let browserURL {
            NSWorkspace.shared.open(browserURL)
        }
    }

    func openDevicePage() {
        if let deviceURL {
            NSWorkspace.shared.open(deviceURL)
        }
    }

    func writeProbe() async {
        let stored = try? await credentials.load()
        let report = await ProbeRunner.run(
            credentials: stored ?? nil,
            client: client,
            directory: paths.probeDirectory
        )
        if let updated = report.updatedCredentials {
            try? await credentials.save(updated)
        }
        if report.signedOut {
            banner = L.tr(
                "Not signed in. Sign in from the menu bar, then run --probe again.",
                comment: "Probe stopped because no credentials are saved."
            )
            return
        }
        banner = L.format(
            "Wrote redacted responses to %@.",
            comment: "Probe finished. The argument is a folder path.",
            report.directory.path
        )
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func runSignIn() async {
        let pkce = PKCE.generate()
        let state = Base64URL.encode(Data(RandomBytes.generate(count: 16)))
        let nonce = Base64URL.encode(Data(RandomBytes.generate(count: 16)))
        let url = auth.authorizationURL(pkce: pkce, state: state, nonce: nonce)
        browserURL = url
        banner = L.tr("Waiting for the browser…", comment: "Shown while the loopback sign-in is in progress.")
        let callbackTask = Task { @MainActor in
            try await LoopbackOAuthServer.waitForCallback()
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        if Task.isCancelled {
            callbackTask.cancel()
            return
        }
        NSWorkspace.shared.open(url)
        do {
            let callback = try await callbackTask.value
            guard callback.state == state else {
                finishSignInFailure(L.tr(
                    "The sign-in response did not match this request. Try again.",
                    comment: "Shown when the OAuth state parameter does not match."
                ))
                return
            }
            let tokens = try await auth.exchangeAuthorizationCode(callback.code, pkce: pkce)
            try await credentials.save(tokens.stored(now: Date(), previous: nil))
            await finishSignInSuccess()
        } catch LoopbackOAuthError.bindFailed, LoopbackOAuthError.timedOut {
            if Task.isCancelled { return }
            banner = L.tr(
                "Browser sign-in could not start. Switching to a device code.",
                comment: "Shown when the loopback redirect is unavailable and device-code login starts."
            )
            await runDeviceSignIn()
        } catch LoopbackOAuthError.accessDenied {
            finishSignInFailure(L.tr("Sign-in was denied.", comment: "Shown when the account owner denies the OAuth request."))
        } catch is CancellationError {
            return
        } catch let error as OAuthError {
            finishSignInFailure(message(for: error))
        } catch {
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
        }
    }

    private func runDeviceSignIn() async {
        do {
            let pending = try await auth.beginDeviceAuthorization(now: Date())
            deviceCode = pending.userCode
            deviceURL = pending.browserURL
            NSWorkspace.shared.open(pending.browserURL)
            banner = L.tr("Enter this code", comment: "Label above the device-code user code.")
            let tokens = try await auth.pollDeviceAuthorization(pending)
            try await credentials.save(tokens.stored(now: Date(), previous: nil))
            await finishSignInSuccess()
        } catch is CancellationError {
            return
        } catch let error as OAuthError {
            finishSignInFailure(message(for: error))
        } catch {
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
        }
    }

    private func finishSignInSuccess() async {
        signingIn = false
        browserURL = nil
        deviceCode = nil
        deviceURL = nil
        banner = nil
        isSignedIn = true
        await refresh()
    }

    private func finishSignInFailure(_ message: String) {
        signingIn = false
        browserURL = nil
        deviceCode = nil
        deviceURL = nil
        banner = message
    }

    private func apply(_ outcome: RefreshOutcome) {
        switch outcome {
        case .signedOut(let reason):
            isSignedIn = false
            snapshot = nil
            if reason == .sessionCleared {
                banner = L.tr("The session expired. Sign in again.", comment: "Shown after three consecutive authorization failures.")
            }
        case .success(let snapshot):
            isSignedIn = true
            self.snapshot = snapshot
            if !signingIn {
                banner = nil
            }
        case .failure(let failure, let cached):
            if let cached {
                snapshot = cached
            }
            banner = message(for: failure)
        }
    }

    private func message(for failure: UsageFailure) -> String {
        switch failure {
        case .unauthorized:
            return L.tr("Couldn't refresh usage.", comment: "Shown when usage cannot be refreshed because authorization failed.")
        case .httpStatus(let code):
            return L.format(
                "The usage service refused the request (HTTP %lld).",
                comment: "Shown for an HTTP status other than 401. The argument is the status code.",
                code
            )
        case .badPayload:
            return L.tr("The usage response could not be read.", comment: "Shown when the billing JSON is missing the config object.")
        case .transport:
            return L.tr("The network request failed.", comment: "Shown when the usage request cannot connect.")
        case .timedOut:
            return L.tr("The usage request timed out.", comment: "Shown when the usage request times out.")
        case .unreadableCredentials:
            return L.tr("Couldn't read saved credentials.", comment: "Shown when credentials.json cannot be read.")
        }
    }

    private func message(for error: OAuthError) -> String {
        switch error {
        case .accessDenied:
            return L.tr("Sign-in was denied.", comment: "Shown when the account owner denies the OAuth request.")
        case .expired:
            return L.tr("Sign-in expired. Try again.", comment: "Shown when the device code expires before approval.")
        case .cancelled:
            return L.tr("Sign-in was cancelled.", comment: "Shown when the user cancels browser or device sign-in.")
        case .stateMismatch:
            return L.tr(
                "The sign-in response did not match this request. Try again.",
                comment: "Shown when the OAuth state parameter does not match."
            )
        case .timedOut:
            return L.tr("The usage request timed out.", comment: "Shown when the usage request times out.")
        default:
            return L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure.")
        }
    }
}

@MainActor
final class RefreshScheduler {
    private let model: UsageModel
    private var task: Task<Void, Never>?

    init(model: UsageModel) {
        self.model = model
    }

    func start() {
        restart()
    }

    /// Cancels the pending sleep and runs a refresh immediately.
    /// The next sleep uses whatever `config.json` says at the end of that refresh.
    func refreshNow() {
        restart()
    }

    private func restart() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                await self.model.refresh()
                let seconds = await self.model.currentPollInterval()
                do {
                    try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                } catch {
                    break
                }
            }
        }
    }
}
#endif
