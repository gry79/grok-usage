import Foundation
import GrokUsageCore

enum ProbeCLI {
    static func run() async -> Int32 {
        let paths = AppPaths.live()
        let store = CredentialStore(paths: paths)
        let credentials: StoredCredentials?
        do {
            credentials = try await store.load()
        } catch {
            fputs(L.tr("Couldn't read saved credentials.", comment: "Probe stopped because credentials.json could not be read.") + "\n", stderr)
            return 1
        }
        guard let credentials else {
            fputs(
                L.tr(
                    "Not signed in. Sign in from the menu bar, then run --probe again.",
                    comment: "Probe stopped because no credentials are saved."
                ) + "\n",
                stderr
            )
            return 2
        }
        let clientID = (try? await ConfigStore(paths: paths).load())?.resolvedOAuthClientId ?? OAuthEndpoints.clientID
        let report = await ProbeRunner.run(
            credentials: credentials,
            client: URLSessionHTTPClient(),
            directory: paths.probeDirectory,
            oauthClientID: clientID
        )
        if let updated = report.updatedCredentials {
            try? await store.save(updated)
        }
        if report.signedOut {
            fputs(
                L.tr(
                    "Not signed in. Sign in from the menu bar, then run --probe again.",
                    comment: "Probe stopped because no credentials are saved."
                ) + "\n",
                stderr
            )
            return 2
        }
        print(L.format(
            "Wrote redacted responses to %@.",
            comment: "Probe finished. The argument is a folder path.",
            report.directory.path
        ))
        return report.files.isEmpty ? 1 : 0
    }
}
