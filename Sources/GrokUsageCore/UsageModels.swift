import Foundation

public struct ProductUsage: Equatable, Sendable, Codable, Identifiable {
    public var product: String
    public var usagePercent: Double

    public var id: String { product }

    public init(product: String, usagePercent: Double) {
        self.product = product
        self.usagePercent = usagePercent
    }
}

public struct BillingCredits: Equatable, Sendable {
    public var usedPercent: Double
    public var periodType: String?
    public var periodStart: Date?
    public var periodEnd: Date?
    public var products: [ProductUsage]

    public init(
        usedPercent: Double,
        periodType: String?,
        periodStart: Date?,
        periodEnd: Date?,
        products: [ProductUsage]
    ) {
        self.usedPercent = usedPercent
        self.periodType = periodType
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.products = products
    }
}

public struct SubscriptionDetails: Equatable, Sendable {
    public var planName: String?
    public var tier: String?
    public var billingSystem: String?
    public var status: String?
    public var renewsAt: Date?

    public init(
        planName: String? = nil,
        tier: String? = nil,
        billingSystem: String? = nil,
        status: String? = nil,
        renewsAt: Date? = nil
    ) {
        self.planName = planName
        self.tier = tier
        self.billingSystem = billingSystem
        self.status = status
        self.renewsAt = renewsAt
    }
}

public struct UsageSnapshot: Equatable, Sendable, Codable {
    public var usedPercent: Double
    public var periodType: String?
    public var periodStart: Date?
    public var periodEnd: Date?
    public var products: [ProductUsage]
    public var planName: String?
    public var renewsAt: Date?
    public var tier: String?
    public var billingSystem: String?
    public var fetchedAt: Date

    public init(
        usedPercent: Double,
        periodType: String? = nil,
        periodStart: Date? = nil,
        periodEnd: Date? = nil,
        products: [ProductUsage] = [],
        planName: String? = nil,
        renewsAt: Date? = nil,
        tier: String? = nil,
        billingSystem: String? = nil,
        fetchedAt: Date
    ) {
        self.usedPercent = usedPercent
        self.periodType = periodType
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.products = products
        self.planName = planName
        self.renewsAt = renewsAt
        self.tier = tier
        self.billingSystem = billingSystem
        self.fetchedAt = fetchedAt
    }

    public var periodKind: UsagePeriodKind {
        UsagePeriodKind.resolve(type: periodType, start: periodStart, end: periodEnd)
    }
}

public enum UsagePeriodKind: String, Equatable, Sendable {
    case weekly
    case monthly
    case daily
    case unspecified

    public static func resolve(type: String?, start: Date?, end: Date?) -> UsagePeriodKind {
        switch type {
        case "USAGE_PERIOD_TYPE_WEEKLY":
            return .weekly
        case "USAGE_PERIOD_TYPE_MONTHLY":
            return .monthly
        case "USAGE_PERIOD_TYPE_DAILY":
            return .daily
        default:
            break
        }
        if let start, let end {
            let days = end.timeIntervalSince(start) / 86_400
            if days >= 6 && days <= 8 { return .weekly }
            if days >= 27 && days <= 32 { return .monthly }
            if days > 0 && days <= 1.5 { return .daily }
        }
        return .unspecified
    }
}

public enum ProductKind: String, Equatable, Sendable {
    case chat
    case voice
    case build
    case bot
    case unknown
}

public struct ProductShare: Equatable, Sendable, Identifiable {
    public var key: String
    public var usagePercent: Double
    public var kind: ProductKind
    /// English product label. Known products use the dashboard names.
    /// Unknown products use a spaced reading of the API key.
    public var label: String

    public var id: String { key }
}

public struct BarSegment: Equatable, Sendable {
    public var kind: ProductKind
    /// Fraction of the full 0...100% track, already capped so the row fits.
    public var fraction: Double
}

public enum ProductCatalog {
    public static func kind(for raw: String) -> ProductKind {
        let normalized = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        switch normalized {
        case "grokchat", "chat":
            return .chat
        // The dashboard renamed Cursor to Grok Build. Older payloads still send
        // "Cursor", "GrokCursor", or the numeric product code 10.
        case "grokbuild", "build", "cursor", "grokcursor", "10":
            return .build
        case "grokbot", "bot":
            return .bot
        // The credits payload names this product "GrokVoice". Underscores and
        // spaces collapse to the same key.
        case "grokvoice", "voice":
            return .voice
        default:
            return .unknown
        }
    }

    public static func label(for raw: String, kind: ProductKind) -> String {
        switch kind {
        case .chat: return "Chat"
        case .voice: return "Voice"
        case .build: return "Grok Build"
        case .bot: return "Grok Bot"
        case .unknown: return readableName(raw)
        }
    }

    /// `GrokImagine` becomes `Grok Imagine`. Separators such as `_` become spaces.
    static func readableName(_ raw: String) -> String {
        var spaced = ""
        var previous: Character?
        for character in raw.trimmingCharacters(in: .whitespacesAndNewlines) {
            if character == "_" || character == "-" {
                spaced.append(" ")
                previous = " "
                continue
            }
            if let previous, previous.isLetter, character.isUppercase, previous.isLowercase {
                spaced.append(" ")
            }
            spaced.append(character)
            previous = character
        }
        return spaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Equal shares follow the grok.com legend: Chat, Voice, Grok Bot, then the rest.
    private static func displayRank(_ kind: ProductKind) -> Int {
        switch kind {
        case .chat: return 0
        case .voice: return 1
        case .bot: return 2
        case .build: return 3
        case .unknown: return 4
        }
    }

    public static func shares(_ products: [ProductUsage]) -> [ProductShare] {
        // Known products merge when two API keys name the same category, so a
        // transition payload with both "Cursor" and "GrokBuild" shows one
        // "Grok Build" row whose percent is the sum. Unknown keys stay separate.
        var merged: [String: ProductShare] = [:]
        var order: [String] = []
        for product in products {
            let kind = kind(for: product.product)
            let id = kind == .unknown ? "unknown:\(product.product)" : kind.rawValue
            if var existing = merged[id] {
                existing.usagePercent += product.usagePercent
                merged[id] = existing
            } else {
                order.append(id)
                merged[id] = ProductShare(
                    key: id,
                    usagePercent: product.usagePercent,
                    kind: kind,
                    label: label(for: product.product, kind: kind)
                )
            }
        }
        return order.compactMap { merged[$0] }
        .sorted { lhs, rhs in
            if lhs.usagePercent != rhs.usagePercent {
                return lhs.usagePercent > rhs.usagePercent
            }
            let leftRank = displayRank(lhs.kind)
            let rightRank = displayRank(rhs.kind)
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    public static func visibleShares(_ products: [ProductUsage]) -> [ProductShare] {
        shares(products).filter { $0.usagePercent > 0 }
    }

    /// Segment widths as a fraction of the full bar. Product shares above 100%
    /// are scaled down so they still fit. An empty list means "draw one
    /// undifferentiated segment from `usedPercent`" — the caller does that.
    public static func barSegments(products: [ProductUsage]) -> [BarSegment] {
        let visible = visibleShares(products)
        let sum = visible.reduce(0) { $0 + $1.usagePercent }
        guard sum > 0 else { return [] }
        let scale = sum > 100 ? 100 / sum : 1
        return visible.map { share in
            BarSegment(kind: share.kind, fraction: (share.usagePercent / 100) * scale)
        }
    }
}

public enum PercentDisplay {
    public static func roundedWhole(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(value.rounded())
    }

    public static func isBelowOne(_ value: Double) -> Bool {
        value > 0 && value < 0.5
    }
}

public enum PlanNameResolver {
    public static func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Display order: grok.com `SURFACE_DISPLAY`, then settings
    /// `subscription_tier_display`, then the raw `/v1/user` tier, then the raw
    /// subscription tier enum. Unknown values are returned unchanged.
    public static func resolve(
        surfaceDisplay: String?,
        settingsDisplay: String?,
        userTier: String?,
        subscriptionTier: String?
    ) -> String? {
        nonempty(surfaceDisplay)
            ?? nonempty(settingsDisplay)
            ?? nonempty(userTier)
            ?? nonempty(subscriptionTier)
    }
}

/// Unicode date patterns from `config.json`. An empty or unusable pattern
/// falls back. Display uses the pattern literally (the locale does not reorder
/// it) and the local time zone. Month names and AM/PM follow `locale`.
public enum DatePatterns {
    public static func normalized(_ raw: String?, fallback: String) -> String {
        guard let raw else { return fallback }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isUsable(trimmed) else { return fallback }
        return trimmed
    }

    static func isUsable(_ pattern: String) -> Bool {
        let body = unquoted(pattern)
        let hasDate = body.contains(where: { "yYuqQMLdD".contains($0) })
        let hasHour = body.contains(where: { "HhK".contains($0) })
        let hasMinute = body.contains("m")
        let hasSecond = body.contains("s")
        guard hasDate || (hasHour && (hasMinute || hasSecond)) else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        formatter.calendar = calendar
        formatter.dateFormat = pattern
        return !formatter.string(from: Date(timeIntervalSince1970: 1_700_000_000)).isEmpty
    }

    /// Drops single-quoted literals so a pattern of only text is rejected.
    static func unquoted(_ pattern: String) -> String {
        var result = ""
        var quoted = false
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            if character == "'" {
                let next = pattern.index(after: index)
                if quoted, next < pattern.endIndex, pattern[next] == "'" {
                    index = pattern.index(after: next)
                    continue
                }
                quoted.toggle()
            } else if !quoted {
                result.append(character)
            }
            index = pattern.index(after: index)
        }
        return result
    }
}

public enum UsageDateFormat {
    public static func renews(
        _ date: Date,
        pattern: String? = nil,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        format(date, pattern: pattern, fallback: AppConfig.defaultRenewalDateFormat, locale: locale, timeZone: timeZone)
    }

    public static func resets(
        _ date: Date,
        pattern: String? = nil,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> String {
        format(date, pattern: pattern, fallback: AppConfig.defaultDateFormat, locale: locale, timeZone: timeZone)
    }

    public static func clockTime(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func format(
        _ date: Date,
        pattern: String?,
        fallback: String,
        locale: Locale,
        timeZone: TimeZone
    ) -> String {
        let chosen = DatePatterns.normalized(pattern, fallback: fallback)
        let formatter = DateFormatter()
        formatter.locale = locale
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = chosen
        return formatter.string(from: date)
    }
}
