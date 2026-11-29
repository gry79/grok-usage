import Foundation

public struct ProbeFile: Equatable, Sendable {
    public var name: String
    public var statusCode: Int?
}

public struct ProbeReport: Equatable, Sendable {
    public var directory: URL
    public var files: [ProbeFile]
    public var updatedCredentials: StoredCredentials?
    public var signedOut: Bool
}

/// Fetches the undocumented endpoints and writes redacted JSON under
/// `~/.grok-usage/probe/`. This does not clear the session. A near-expiry
/// access token is refreshed and returned so the caller can persist the
/// rotated refresh token.
public struct ProbeRunner {
    public static func run(
        credentials: StoredCredentials?,
        client: any HTTPClient,
        directory: URL,
        oauthClientID: String = OAuthEndpoints.clientID,
        now: Date = Date()
    ) async -> ProbeReport {
        guard var credentials, !credentials.accessToken.isEmpty else {
            return ProbeReport(directory: directory, files: [], updatedCredentials: nil, signedOut: true)
        }
        var updated: StoredCredentials?
        if credentials.needsRefresh(at: now), let refresh = credentials.refreshToken, !refresh.isEmpty {
            let auth = XaiOAuthProvider(client: client, clientID: oauthClientID)
            if let tokens = try? await auth.refresh(refreshToken: refresh) {
                credentials = tokens.stored(now: now, previous: credentials)
                updated = credentials
            }
        }

        let targets: [(String, URL, GrokAPI.HeaderStyle)] = [
            ("billing", GrokAPI.billing, .cli),
            ("subscriptions", GrokAPI.subscriptions, .web),
            ("user", GrokAPI.user, .cli),
            ("settings", GrokAPI.settings, .cli),
        ]
        var files: [ProbeFile] = []
        let secrets = [credentials.accessToken, credentials.refreshToken].compactMap { $0 }
        for target in targets {
            let record = await fetch(target: target, token: credentials.accessToken, client: client, secrets: secrets)
            let url = directory.appendingPathComponent("\(target.0).json")
            try? SecureFile.write(record.body, to: url)
            files.append(ProbeFile(name: target.0, statusCode: record.status))
        }
        let manifest: [String: Any] = [
            "fetchedAt": ISO8601DateFormatter().string(from: now),
            "files": files.map { file -> [String: Any] in
                var row: [String: Any] = ["name": file.name]
                if let status = file.statusCode { row["status"] = status }
                return row
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
            try? SecureFile.write(data, to: directory.appendingPathComponent("manifest.json"))
        }
        return ProbeReport(directory: directory, files: files, updatedCredentials: updated, signedOut: false)
    }

    private static func fetch(
        target: (String, URL, GrokAPI.HeaderStyle),
        token: String,
        client: any HTTPClient,
        secrets: [String]
    ) async -> (status: Int?, body: Data) {
        let request = GrokAPI.get(url: target.1, token: token, style: target.2)
        do {
            let result = try await client.send(request)
            return (result.statusCode, Redaction.redactJSON(result.body, secrets: secrets))
        } catch let error as HTTPClientError {
            let reason: String = {
                switch error {
                case .timedOut: return "timedOut"
                case .transport: return "transport"
                case .notHTTP: return "notHTTP"
                }
            }()
            let payload = #"{"url":"\#(target.1.absoluteString)","error":"\#(reason)"}"#
            return (nil, Data(payload.utf8))
        } catch {
            let payload = #"{"url":"\#(target.1.absoluteString)","error":"transport"}"#
            return (nil, Data(payload.utf8))
        }
    }
}
