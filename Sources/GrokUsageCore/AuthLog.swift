import Foundation

/// Append-only auth trace at `~/.grok-usage/grok-usage.log`.
/// Lines never include access tokens, refresh tokens, authorization codes,
/// PKCE verifiers, or device codes. Query-shaped secrets are scrubbed anyway.
public enum AuthLog {
    private static let gate = AuthLogGate()

    public static func append(_ message: String, to fileURL: URL) {
        let line = "\(timestamp()) \(scrub(message))\n"
        gate.sync {
            try? SecureFile.append(Data(line.utf8), to: fileURL)
        }
    }

    static func scrub(_ line: String) -> String {
        var text = line
        let patterns = [
            #"code=[^&\s]+"#,
            #"refresh_token=[^&\s]+"#,
            #"access_token=[^&\s]+"#,
            #"device_code=[^&\s]+"#,
            #"code_verifier=[^&\s]+"#,
            #"code_challenge=[^&\s]+"#,
            #"Bearer\s+\S+"#,
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(
                of: pattern,
                with: "<redacted>",
                options: .regularExpression
            )
        }
        return text
    }

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }
}

/// Serializes log writes. `os_unfair_lock` is not used so this stays portable.
private final class AuthLogGate: @unchecked Sendable {
    private let lock = NSLock()

    func sync(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body()
    }
}
