import Foundation

public enum ParseError: Error, Equatable {
    case badPayload
}

public enum BillingParser {
    /// `creditUsagePercent` omitted means 0 (the credits payload drops the
    /// proto3 zero). A body without a `config` object is rejected.
    public static func parse(_ data: Data) throws -> BillingCredits {
        guard let root = JSONValues.object(from: data),
              let config = root["config"] as? [String: Any]
        else {
            throw ParseError.badPayload
        }

        let current = config["currentPeriod"] as? [String: Any]
        let periodType = JSONValues.string(current?["type"])
        let periodStart = ISO8601Parsing.date(from: JSONValues.string(current?["start"]))
            ?? ISO8601Parsing.date(from: JSONValues.string(config["billingPeriodStart"]))
        let periodEnd = ISO8601Parsing.date(from: JSONValues.string(current?["end"]))
            ?? ISO8601Parsing.date(from: JSONValues.string(config["billingPeriodEnd"]))

        let used = nonnegative(JSONValues.double(config["creditUsagePercent"]) ?? 0)
        var products: [ProductUsage] = []
        if let rows = config["productUsage"] as? [[String: Any]] {
            products = rows.compactMap { row in
                guard let name = productName(row["product"]) else { return nil }
                let percent = nonnegative(JSONValues.double(row["usagePercent"]) ?? 0)
                return ProductUsage(product: name, usagePercent: percent)
            }
        } else if let rows = config["productUsage"] as? [Any] {
            products = rows.compactMap { item in
                guard let row = item as? [String: Any], let name = productName(row["product"]) else {
                    return nil
                }
                let percent = nonnegative(JSONValues.double(row["usagePercent"]) ?? 0)
                return ProductUsage(product: name, usagePercent: percent)
            }
        }

        return BillingCredits(
            usedPercent: used,
            periodType: periodType,
            periodStart: periodStart,
            periodEnd: periodEnd,
            products: products
        )
    }

    /// Product keys are strings (`GrokBuild`, `GrokChat`, or the older `Cursor`) or a numeric product code (`10`).
    private static func productName(_ value: Any?) -> String? {
        if let name = JSONValues.string(value) { return name }
        if let number = JSONValues.double(value), number.isFinite, number == number.rounded() {
            return String(Int(number))
        }
        return nil
    }

    private static func nonnegative(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }
}

public enum SubscriptionParser {
    public static let activeStatus = "SUBSCRIPTION_STATUS_ACTIVE"

    /// Tolerant read of `GET https://grok.com/rest/subscriptions`.
    /// The newest active row supplies the renewal date and tier. The plan
    /// label is `dominantPlan.surfaceNames.SURFACE_DISPLAY` when present.
    public static func parse(_ data: Data) -> SubscriptionDetails? {
        let rootObject = JSONValues.object(from: data)
        let rows = subscriptionRows(root: rootObject, data: data)
        guard rootObject != nil || rows != nil else { return nil }

        let active = (rows ?? [])
            .filter { JSONValues.string($0["status"]) == activeStatus }
            .sorted { createTime($0) > createTime($1) }
        let chosen = active.first
        let surface = surfaceDisplay(rootObject)
        return SubscriptionDetails(
            planName: surface,
            tier: JSONValues.string(chosen?["tier"]),
            billingSystem: JSONValues.string(chosen?["billingSystem"])
                ?? JSONValues.string(chosen?["billing_system"]),
            status: JSONValues.string(chosen?["status"]),
            renewsAt: ISO8601Parsing.date(from: JSONValues.string(chosen?["billingPeriodEnd"]))
                ?? ISO8601Parsing.date(from: JSONValues.string(chosen?["billing_period_end"]))
        )
    }

    private static func subscriptionRows(root: [String: Any]?, data: Data) -> [[String: Any]]? {
        if let rows = root?["subscriptions"] as? [[String: Any]] {
            return rows
        }
        if let rows = root?["subscriptions"] as? [Any] {
            return rows.compactMap { $0 as? [String: Any] }
        }
        if let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            return rows
        }
        return root == nil ? nil : []
    }

    private static func surfaceDisplay(_ root: [String: Any]?) -> String? {
        let dominant = (root?["dominantPlan"] as? [String: Any]) ?? (root?["dominant_plan"] as? [String: Any])
        let names = (dominant?["surfaceNames"] as? [String: Any]) ?? (dominant?["surface_names"] as? [String: Any])
        return JSONValues.string(names?["SURFACE_DISPLAY"])
    }

    private static func createTime(_ row: [String: Any]) -> String {
        JSONValues.string(row["createTime"]) ?? JSONValues.string(row["create_time"]) ?? ""
    }
}

public enum SettingsParser {
    public static func displayName(from data: Data) -> String? {
        guard let root = JSONValues.object(from: data) else { return nil }
        return JSONValues.string(root["subscription_tier_display"])
            ?? JSONValues.string(root["subscriptionTierDisplay"])
    }
}

public enum UserParser {
    public static func tier(from data: Data) -> String? {
        guard let root = JSONValues.object(from: data) else { return nil }
        return JSONValues.string(root["subscriptionTier"])
            ?? JSONValues.string(root["subscription_tier"])
    }
}
