import Foundation

/// Dates from cli-chat-proxy often use six fractional digits
/// (`2026-10-08T19:27:46.187121+00:00`). `ISO8601DateFormatter` rejects that
/// length, so the fraction is trimmed to milliseconds and then dropped.
public enum ISO8601Parsing {
    public static func date(from raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withFraction = formatter(fractional: true)
        if let date = withFraction.date(from: trimmed) { return date }
        let milliseconds = trimmingFraction(trimmed, maxDigits: 3)
        if milliseconds != trimmed, let date = withFraction.date(from: milliseconds) {
            return date
        }
        let plain = formatter(fractional: false)
        let stripped = strippingFraction(trimmed)
        if let date = plain.date(from: stripped) { return date }
        return plain.date(from: trimmed)
    }

    static func trimmingFraction(_ raw: String, maxDigits: Int) -> String {
        guard let range = fractionRange(in: raw) else { return raw }
        let digits = raw[range]
        guard digits.count > maxDigits else { return raw }
        let kept = digits.prefix(maxDigits)
        return String(raw[..<range.lowerBound]) + kept + String(raw[range.upperBound...])
    }

    static func strippingFraction(_ raw: String) -> String {
        guard let range = fractionRange(in: raw) else { return raw }
        let dot = raw.index(before: range.lowerBound)
        return String(raw[..<dot]) + String(raw[range.upperBound...])
    }

    private static func fractionRange(in raw: String) -> Range<String.Index>? {
        guard let t = raw.firstIndex(of: "T"),
              let dot = raw[t...].firstIndex(of: "."),
              let zone = raw[raw.index(after: dot)...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" })
        else { return nil }
        let digits = raw.index(after: dot)..<zone
        guard !digits.isEmpty else { return nil }
        return digits
    }

    private static func formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter
    }
}
