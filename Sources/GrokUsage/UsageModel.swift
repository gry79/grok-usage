#if canImport(AppKit)
import AppKit
import Foundation
import GrokUsageCore
import Observation

@MainActor
@Observable
final class UsageModel {
    var snapshot: UsageSnapshot?
    var isSignedIn = false
    var isRefreshing = false
    var banner: String?
    var launchAtLogin = false
    var signingIn = false
    var browserURL: URL?
    var deviceCode: String?
    var deviceURL: URL?
    var codeCopied = false
    /// Resolved reset pattern from `config.json`. Reloaded on every refresh.
    var dateFormat = AppConfig.defaultDateFormat
    /// Resolved renewal pattern from `config.json`. Reloaded on every refresh.
    var renewalDateFormat = AppConfig.defaultRenewalDateFormat
    /// The row directly above Quit. A known update replaces the manual check.
    var updateRow: UpdateRow = .check

    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let client: URLSessionHTTPClient
    @ObservationIgnored private let credentials: CredentialStore
    @ObservationIgnored private let cache: CacheStore
    @ObservationIgnored private let config: ConfigStore
    @ObservationIgnored private let service: UsageService
    @ObservationIgnored private var auth: XaiOAuthProvider
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var loginTask: Task<Void, Never>?
    @ObservationIgnored private var updateNoticeTask: Task<Void, Never>?
    @ObservationIgnored private var manualUpdateGeneration = 0

    init(paths: AppPaths = .live()) {
        self.paths = paths
        let client = URLSessionHTTPClient()
        self.client = client
        self.credentials = CredentialStore(paths: paths)
        self.cache = CacheStore(paths: paths)
        self.config = ConfigStore(paths: paths)
        self.service = UsageService(
            client: client,
            credentials: credentials,
            cache: cache,
            oauthClientID: { [config] in
                (try? await config.load())?.resolvedOAuthClientId ?? OAuthEndpoints.clientID
            }
        )
        self.auth = XaiOAuthProvider(client: client)
    }

    func bootstrap() async {
        launchAtLogin = LaunchAtLogin.isEnabled
        await reloadDateFormats()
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

    /// Re-reads `dateFormat` and `renewalDateFormat` so an edit applies on the next refresh.
    func reloadDateFormats() async {
        let loaded = try? await config.load()
        dateFormat = loaded?.dateFormat ?? AppConfig.defaultDateFormat
        renewalDateFormat = loaded?.renewalDateFormat ?? AppConfig.defaultRenewalDateFormat
    }

    func refresh() async {
        await reloadDateFormats()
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
        log("Sign-in cancelled")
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
        guard let browserURL else { return }
        let opened = openExternal(browserURL)
        log(opened ? "Opened the system browser again" : "The system browser did not open")
        if !opened {
            banner = L.tr(
                "The system browser did not open.",
                comment: "Shown when NSWorkspace cannot open the authorization page."
            )
        }
    }

    func openDevicePage() {
        guard let deviceURL else { return }
        let opened = openExternal(deviceURL)
        log(opened ? "Opened the device verification page" : "The device verification page did not open")
        if !opened {
            banner = L.tr(
                "The verification page did not open.",
                comment: "Shown when the device-code verification page cannot be opened."
            )
        }
    }

    /// Manual check. Runs even when `updateCheck` is false.
    func checkForUpdateManually() async {
        await checkForUpdate(manual: true)
    }

    /// Automatic check. Skipped when `updateCheck` is false. Failures stay in the log.
    func checkForUpdateAutomatically() async {
        await checkForUpdate(manual: false)
    }

    func openUpdate() {
        let url: URL
        if case .available(_, let page) = updateRow {
            url = page
        } else {
            url = UpdateCheck.releasesPageURL
        }
        let opened = openExternal(url)
        log(opened ? "Opened the release page" : "The release page did not open")
    }

    func currentUpdateIntervalHours() async -> Int {
        (try? await config.load())?.updateCheckIntervalHours ?? AppConfig.defaultUpdateCheckIntervalHours
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func checkForUpdate(manual: Bool) async {
        if !manual {
            let enabled = (try? await config.load())?.updateCheck ?? true
            guard enabled else { return }
            if case .checking = updateRow { return }
        }
        let token: Int
        if manual {
            manualUpdateGeneration += 1
            token = manualUpdateGeneration
            updateNoticeTask?.cancel()
            updateRow = .checking
        } else {
            token = manualUpdateGeneration
        }
        let outcome = await fetchLatestRelease()
        guard token == manualUpdateGeneration else { return }
        switch outcome {
        case .newer(let release):
            updateNoticeTask?.cancel()
            updateRow = .available(tag: release.displayTag, url: release.pageURL)
            log("Update available \(release.displayTag)")
        case .current:
            if manual {
                updateRow = .upToDate
                revertUpdateNotice(token: token)
            } else if case .available = updateRow {
                updateRow = .check
            }
            log("Update check: this version is current")
        case .failed(let message):
            log(message)
            if manual {
                updateRow = .failed
                revertUpdateNotice(token: token)
            }
        }
    }

    private func revertUpdateNotice(token: Int) {
        updateNoticeTask?.cancel()
        updateNoticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, token == manualUpdateGeneration else { return }
            switch updateRow {
            case .upToDate, .failed:
                updateRow = .check
            default:
                break
            }
        }
    }

    private func fetchLatestRelease() async -> UpdateFetchOutcome {
        do {
            let result = try await client.send(UpdateCheck.request())
            guard result.statusCode == 200 else {
                return .failed("Update check failed (HTTP \(result.statusCode))")
            }
            if let release = UpdateCheck.newerRelease(current: AppVersion.marketing, body: result.body) {
                return .newer(release)
            }
            if UpdateCheck.decode(result.body) != nil {
                return .current
            }
            return .failed("Update check failed (the release list could not be read)")
        } catch {
            return .failed("Update check failed")
        }
    }

    private func runSignIn() async {
        log("Sign-in started")
        let clientID = await currentOAuthClientID()
        auth = XaiOAuthProvider(client: client, clientID: clientID)
        log(clientID == OAuthEndpoints.clientID
            ? "Using the built-in OAuth client id"
            : "Using oauthClientId from config.json")

        let pkce = PKCE.generate()
        let state = Base64URL.encode(Data(RandomBytes.generate(count: 16)))
        let nonce = Base64URL.encode(Data(RandomBytes.generate(count: 16)))
        let url = auth.authorizationURL(pkce: pkce, state: state, nonce: nonce)
        browserURL = url
        banner = nil
        log("Starting loopback listener on \(OAuthEndpoints.redirectHost):\(OAuthEndpoints.redirectPort)")
        let logFile = paths.logFile
        let callbackTask = Task { @MainActor in
            try await LoopbackOAuthServer.waitForCallback { message in
                AuthLog.append(message, to: logFile)
            }
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        if Task.isCancelled {
            callbackTask.cancel()
            log("Sign-in cancelled before the browser opened")
            return
        }
        let opened = openExternal(url)
        log(opened ? "Opened the system browser for authorization" : "The system browser did not open")
        if !opened {
            banner = L.tr(
                "The system browser did not open.",
                comment: "Shown when NSWorkspace cannot open the authorization page."
            )
        }

        let callback: OAuthCallback
        do {
            callback = try await callbackTask.value
        } catch LoopbackOAuthError.bindFailed {
            if Task.isCancelled { return }
            log("Loopback bind failed; switching to device-code sign-in")
            await runDeviceSignIn(reason: L.tr(
                "Browser sign-in could not start. Switching to a device code.",
                comment: "Shown when the loopback redirect is unavailable and device-code login starts."
            ))
            return
        } catch LoopbackOAuthError.timedOut {
            if Task.isCancelled { return }
            log("Loopback sign-in timed out; switching to device-code sign-in")
            await runDeviceSignIn(reason: L.tr(
                "Browser sign-in could not start. Switching to a device code.",
                comment: "Shown when the loopback redirect is unavailable and device-code login starts."
            ))
            return
        } catch LoopbackOAuthError.accessDenied {
            log("Authorization denied")
            finishSignInFailure(L.tr("Sign-in was denied.", comment: "Shown when the account owner denies the OAuth request."))
            return
        } catch LoopbackOAuthError.missingCode {
            log("Loopback callback did not include an authorization code")
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
            return
        } catch is CancellationError {
            log("Sign-in cancelled")
            return
        } catch {
            log("Loopback sign-in failed")
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
            return
        }

        log("Loopback callback received")
        guard callback.state == state else {
            log("OAuth state did not match")
            finishSignInFailure(L.tr(
                "The sign-in response did not match this request. Try again.",
                comment: "Shown when the OAuth state parameter does not match."
            ))
            return
        }
        await exchangeAndSave(code: callback.code, pkce: pkce)
    }

    private func runDeviceSignIn(reason: String) async {
        banner = reason
        log("Starting device-code sign-in")
        do {
            let pending = try await auth.beginDeviceAuthorization(now: Date())
            deviceCode = pending.userCode
            deviceURL = pending.browserURL
            let opened = openExternal(pending.browserURL)
            log(opened ? "Opened the device verification page" : "The device verification page did not open")
            if !opened {
                banner = L.tr(
                    "The verification page did not open.",
                    comment: "Shown when the device-code verification page cannot be opened."
                )
            } else {
                banner = L.tr("Enter this code", comment: "Label above the device-code user code.")
            }
            log("Waiting for device-code approval")
            let tokens = try await auth.pollDeviceAuthorization(pending)
            await saveAndRefresh(tokens)
        } catch is CancellationError {
            log("Device-code sign-in cancelled")
        } catch let error as OAuthError {
            log("Device-code sign-in failed: \(error.safeLogDescription)")
            finishSignInFailure(message(for: error))
        } catch {
            log("Device-code sign-in failed")
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
        }
    }

    private func exchangeAndSave(code: String, pkce: PKCE) async {
        log("Exchanging authorization code")
        do {
            let tokens = try await auth.exchangeAuthorizationCode(code, pkce: pkce)
            await saveAndRefresh(tokens)
        } catch is CancellationError {
            log("Sign-in cancelled during token exchange")
        } catch let error as OAuthError {
            log("Token exchange failed: \(error.safeLogDescription)")
            finishSignInFailure(message(for: error))
        } catch {
            log("Token exchange failed")
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
        }
    }

    private func saveAndRefresh(_ tokens: TokenSet) async {
        log("Token exchange succeeded (hasRefreshToken: \(tokens.refreshToken?.isEmpty == false))")
        do {
            try await credentials.save(tokens.stored(now: Date(), previous: nil))
        } catch {
            log("Could not save credentials")
            finishSignInFailure(L.tr("Sign-in could not be completed.", comment: "Generic sign-in failure."))
            return
        }
        log("Saved credentials")
        log("Starting usage refresh")
        await finishSignInSuccess()
    }

    private func currentOAuthClientID() async -> String {
        (try? await config.load())?.resolvedOAuthClientId ?? OAuthEndpoints.clientID
    }

    @discardableResult
    private func openExternal(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    private func log(_ message: String) {
        AuthLog.append(message, to: paths.logFile)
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

enum AppVersion {
    /// `CFBundleShortVersionString`, or `0` when the bundle has none.
    static var marketing: String {
        let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "0" : trimmed
    }
}

enum UpdateRow: Equatable {
    case check
    case checking
    case upToDate
    case failed
    case available(tag: String, url: URL)
}

private enum UpdateFetchOutcome {
    case newer(LatestRelease)
    case current
    case failed(String)
}

@MainActor
final class UpdateScheduler {
    private let model: UsageModel
    private var task: Task<Void, Never>?

    init(model: UsageModel) {
        self.model = model
    }

    func start() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.checkForUpdateAutomatically()
            while !Task.isCancelled {
                let hours = await self.model.currentUpdateIntervalHours()
                let nanos = UInt64(max(1, hours)) * 3_600_000_000_000
                do {
                    try await Task.sleep(nanoseconds: nanos)
                } catch {
                    break
                }
                if Task.isCancelled { break }
                await self.model.checkForUpdateAutomatically()
            }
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
