import Foundation

/// Strips secrets from probe bodies while leaving field names and usage
/// numbers in place. Token values, emails, JWTs, and any string equal to a
/// known secret are replaced with `<redacted>`.
public enum Redaction {
    public static let placeholder = "<redacted>"

    public static func redactJSON(_ data: Data, secrets: [String] = []) -> Data {
        let secretSet = Set(secrets.filter { $0.count >= 8 })
        if let object = try? JSONSerialization.jsonObject(with: data) {
            let cleaned = redact(object, key: nil, secrets: secretSet)
            if let encoded = try? JSONSerialization.data(withJSONObject: cleaned, options: [.prettyPrinted, .sortedKeys]) {
                return encoded
            }
        }
        let text = redactText(String(decoding: data, as: UTF8.self), secrets: secretSet)
        return Data(text.utf8)
    }

    private static func redact(_ value: Any, key: String?, secrets: Set<String>) -> Any {
        if let key, keyIsSensitive(key) {
            if value is [String: Any] || value is [Any] {
                return placeholder
            }
            return placeholder
        }
        if let dictionary = value as? [String: Any] {
            var copy: [String: Any] = [:]
            for (childKey, child) in dictionary {
                copy[childKey] = redact(child, key: childKey, secrets: secrets)
            }
            return copy
        }
        if let array = value as? [Any] {
            return array.map { redact($0, key: key, secrets: secrets) }
        }
        if let string = value as? String {
            if secrets.contains(string) { return placeholder }
            return redactText(string, secrets: secrets)
        }
        return value
    }

    private static func keyIsSensitive(_ key: String) -> Bool {
        let lower = key.lowercased()
        if lower == "sub" || lower == "email" || lower == "user_id" || lower == "userid"
            || lower == "xuserid" || lower == "principal_id" || lower == "principalid"
        {
            return true
        }
        let parts = ["token", "secret", "password", "authorization", "cookie", "session"]
        return parts.contains { lower.contains($0) }
    }

    private static func redactText(_ text: String, secrets: Set<String>) -> String {
        var result = text
        for secret in secrets where result.contains(secret) {
            result = result.replacingOccurrences(of: secret, with: placeholder)
        }
        if let jwt = try? NSRegularExpression(pattern: #"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#) {
            result = jwt.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: placeholder
            )
        }
        if let email = try? NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: [.caseInsensitive]) {
            result = email.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: placeholder
            )
        }
        return result
    }
}
