import XCTest
@testable import GrokUsageCore

final class ParsingTests: XCTestCase {
    func testAbsentCreditUsagePercentIsZero() throws {
        let json = """
        {"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","start":"2026-11-24T00:00:00Z","end":"2026-12-01T00:00:00Z"}}}
        """.data(using: .utf8)!
        let parsed = try BillingParser.parse(json)
        XCTAssertEqual(parsed.usedPercent, 0)
        XCTAssertEqual(parsed.periodType, "USAGE_PERIOD_TYPE_WEEKLY")
        XCTAssertEqual(
            UsagePeriodKind.resolve(type: parsed.periodType, start: parsed.periodStart, end: parsed.periodEnd),
            .weekly
        )
    }

    func testBillingProductsDatesAndMicroseconds() throws {
        let json = """
        {
          "config": {
            "creditUsagePercent": 6,
            "currentPeriod": {
              "type": "USAGE_PERIOD_TYPE_WEEKLY",
              "start": "2026-11-24T00:00:00Z",
              "end": "2026-12-01T00:00:00.187121+00:00"
            },
            "billingPeriodEnd": "2026-12-08T00:00:00Z",
            "productUsage": [
              {"product": "GrokBot", "usagePercent": 1},
              {"product": "GrokChat", "usagePercent": 4},
              {"product": "GrokBuild", "usagePercent": 1},
              {"product": "GrokImagine"},
              {"product": ""}
            ]
          }
        }
        """.data(using: .utf8)!
        let parsed = try BillingParser.parse(json)
        XCTAssertEqual(parsed.usedPercent, 6)
        XCTAssertEqual(parsed.products.map(\.product), ["GrokBot", "GrokChat", "GrokBuild", "GrokImagine"])
        XCTAssertEqual(parsed.products[3].usagePercent, 0)
        let expected = ISO8601Parsing.date(from: "2026-12-01T00:00:00Z")!
        XCTAssertEqual(parsed.periodEnd!.timeIntervalSince(expected), 0, accuracy: 1)
        XCTAssertNotEqual(parsed.periodEnd, ISO8601Parsing.date(from: "2026-12-08T00:00:00Z"))

        let shares = ProductCatalog.visibleShares(parsed.products)
        XCTAssertEqual(shares.map(\.label), ["Chat", "Grok Bot", "Grok Build"])
        XCTAssertEqual(shares.map(\.kind), [.chat, .bot, .build])
        let segments = ProductCatalog.barSegments(products: parsed.products)
        XCTAssertEqual(segments.map(\.kind), [.chat, .bot, .build])
        XCTAssertEqual(segments.map(\.fraction), [0.04, 0.01, 0.01])
    }

    func testCursorKeysMapToGrokBuildAndMerge() {
        XCTAssertEqual(ProductCatalog.kind(for: "Cursor"), .build)
        XCTAssertEqual(ProductCatalog.kind(for: "GrokCursor"), .build)
        XCTAssertEqual(ProductCatalog.kind(for: "10"), .build)
        XCTAssertEqual(ProductCatalog.kind(for: "GrokBuild"), .build)
        XCTAssertEqual(ProductCatalog.label(for: "Cursor", kind: .build), "Grok Build")
        let shares = ProductCatalog.visibleShares([
            ProductUsage(product: "GrokBuild", usagePercent: 1),
            ProductUsage(product: "GrokChat", usagePercent: 4),
            ProductUsage(product: "GrokBot", usagePercent: 2),
            ProductUsage(product: "Cursor", usagePercent: 20),
            ProductUsage(product: "Mystery", usagePercent: 3),
        ])
        XCTAssertEqual(shares.map(\.label), ["Grok Build", "Chat", "Mystery", "Grok Bot"])
        XCTAssertEqual(shares.map(\.kind), [.build, .chat, .unknown, .bot])
        XCTAssertEqual(shares.first?.usagePercent, 21)
        let segments = ProductCatalog.barSegments(products: [
            ProductUsage(product: "Cursor", usagePercent: 20),
            ProductUsage(product: "GrokBuild", usagePercent: 1),
        ])
        XCTAssertEqual(segments.map(\.kind), [.build])
        XCTAssertEqual(segments.map(\.fraction), [0.21])
        let numeric = try? BillingParser.parse(Data(#"{"config":{"productUsage":[{"product":10,"usagePercent":20}]}}"#.utf8))
        XCTAssertEqual(numeric?.products.first?.product, "10")
        XCTAssertEqual(ProductCatalog.kind(for: numeric?.products.first?.product ?? ""), .build)
    }

    func testUnknownProductSplitsCamelCase() {
        let shares = ProductCatalog.shares([ProductUsage(product: "GrokImagine", usagePercent: 2)])
        XCTAssertEqual(shares.first?.kind, .unknown)
        XCTAssertEqual(shares.first?.label, "Grok Imagine")
        XCTAssertEqual(ProductCatalog.label(for: "GROK_SOMETHING", kind: .unknown), "GROK SOMETHING")
    }

    func testGrokVoiceMatchesDashboardNameAndOrder() {
        XCTAssertEqual(ProductCatalog.kind(for: "GrokVoice"), .voice)
        XCTAssertEqual(ProductCatalog.kind(for: "GROK_VOICE"), .voice)
        XCTAssertEqual(ProductCatalog.kind(for: "grok voice"), .voice)
        XCTAssertEqual(ProductCatalog.label(for: "GrokVoice", kind: .voice), "Voice")
        let shares = ProductCatalog.visibleShares([
            ProductUsage(product: "GrokBot", usagePercent: 1),
            ProductUsage(product: "GrokVoice", usagePercent: 1),
            ProductUsage(product: "GrokChat", usagePercent: 1),
        ])
        XCTAssertEqual(shares.map(\.label), ["Chat", "Voice", "Grok Bot"])
        XCTAssertEqual(shares.map(\.kind), [.chat, .voice, .bot])
        let segments = ProductCatalog.barSegments(products: [
            ProductUsage(product: "GrokVoice", usagePercent: 1),
            ProductUsage(product: "GrokChat", usagePercent: 1),
            ProductUsage(product: "GrokBot", usagePercent: 1),
        ])
        XCTAssertEqual(segments.map(\.kind), [.chat, .voice, .bot])
    }

    func testStringAndIntegerPercents() throws {
        let json = """
        {"config":{"creditUsagePercent":"6.4","productUsage":[{"product":"Chat","usagePercent":1}]}}
        """.data(using: .utf8)!
        let parsed = try BillingParser.parse(json)
        XCTAssertEqual(parsed.usedPercent, 6.4, accuracy: 0.001)
        XCTAssertEqual(ProductCatalog.kind(for: "Chat"), .chat)
    }

    func testNegativePercentClampedAndMissingConfigRejected() {
        let negative = #"{"config":{"creditUsagePercent":-4}}"#.data(using: .utf8)!
        XCTAssertEqual(try BillingParser.parse(negative).usedPercent, 0)
        XCTAssertThrowsError(try BillingParser.parse(Data("{}".utf8))) { error in
            XCTAssertEqual(error as? ParseError, .badPayload)
        }
    }

    func testSubscriptionPicksNewestActiveAndSurfaceDisplay() throws {
        let json = """
        {
          "subscriptions": [
            {
              "tier": "SUBSCRIPTION_TIER_OLD",
              "status": "SUBSCRIPTION_STATUS_ACTIVE",
              "billingSystem": "BILLING_SYSTEM_LEGACY",
              "createTime": "2025-01-01T00:00:00Z",
              "billingPeriodEnd": "2026-01-01T00:00:00Z"
            },
            {
              "tier": "SUBSCRIPTION_TIER_PREMIUM",
              "status": "SUBSCRIPTION_STATUS_INACTIVE",
              "createTime": "2026-11-01T00:00:00Z",
              "billingPeriodEnd": "2027-01-01T00:00:00Z"
            },
            {
              "tier": "SUBSCRIPTION_TIER_PREMIUM",
              "status": "SUBSCRIPTION_STATUS_ACTIVE",
              "billingSystem": "BILLING_SYSTEM_COMMERCE",
              "createTime": "2026-10-13T00:00:00Z",
              "billingPeriodEnd": "2027-10-13T00:00:00.187121+00:00"
            }
          ],
          "dominantPlan": {"surfaceNames": {"SURFACE_DISPLAY": "Premium", "SURFACE_CLI": "premium"}}
        }
        """.data(using: .utf8)!
        let parsed = try XCTUnwrap(SubscriptionParser.parse(json))
        XCTAssertEqual(parsed.planName, "Premium")
        XCTAssertEqual(parsed.tier, "SUBSCRIPTION_TIER_PREMIUM")
        XCTAssertEqual(parsed.billingSystem, "BILLING_SYSTEM_COMMERCE")
        let renews = try XCTUnwrap(parsed.renewsAt)
        XCTAssertEqual(renews.timeIntervalSince(ISO8601Parsing.date(from: "2027-10-13T00:00:00Z")!), 0, accuracy: 1)
    }

    func testPlanNameOrderAndRawTier() {
        XCTAssertEqual(
            PlanNameResolver.resolve(surfaceDisplay: "Premium", settingsDisplay: "SuperGrok", userTier: "GrokPro", subscriptionTier: "SUBSCRIPTION_TIER_PREMIUM"),
            "Premium"
        )
        XCTAssertEqual(
            PlanNameResolver.resolve(surfaceDisplay: "  ", settingsDisplay: "SuperGrok Heavy", userTier: "GrokPro", subscriptionTier: "TIER"),
            "SuperGrok Heavy"
        )
        XCTAssertEqual(
            PlanNameResolver.resolve(surfaceDisplay: nil, settingsDisplay: nil, userTier: "GrokPro", subscriptionTier: "SUBSCRIPTION_TIER_PREMIUM"),
            "GrokPro"
        )
        XCTAssertEqual(
            PlanNameResolver.resolve(surfaceDisplay: nil, settingsDisplay: nil, userTier: nil, subscriptionTier: "SUBSCRIPTION_TIER_UNKNOWN"),
            "SUBSCRIPTION_TIER_UNKNOWN"
        )
        XCTAssertEqual(SettingsParser.displayName(from: Data(#"{"subscription_tier_display":"SuperGrok Heavy"}"#.utf8)), "SuperGrok Heavy")
        XCTAssertEqual(UserParser.tier(from: Data(#"{"subscriptionTier":"GrokPro"}"#.utf8)), "GrokPro")
    }

    func testPeriodInference() {
        let start = ISO8601Parsing.date(from: "2026-11-24T00:00:00Z")!
        let end = ISO8601Parsing.date(from: "2026-12-01T00:00:00Z")!
        XCTAssertEqual(UsagePeriodKind.resolve(type: nil, start: start, end: end), .weekly)
        XCTAssertEqual(UsagePeriodKind.resolve(type: "USAGE_PERIOD_TYPE_MONTHLY", start: start, end: end), .monthly)
        XCTAssertEqual(UsagePeriodKind.resolve(type: "USAGE_PERIOD_TYPE_SOMETHING_ELSE", start: nil, end: nil), .unspecified)
    }

    func testResetTimestampKeepsClockTime() throws {
        let raw = "2026-12-01T16:58:30.187121+00:00"
        let parsed = try BillingParser.parse(Data("""
        {"config":{"currentPeriod":{"end":"\(raw)"}}}
        """.utf8))
        let instant = try XCTUnwrap(parsed.periodEnd)
        let wholeSecond = try XCTUnwrap(ISO8601Parsing.date(from: "2026-12-01T16:58:30Z"))
        XCTAssertEqual(instant.timeIntervalSince(wholeSecond), 0, accuracy: 1)
        XCTAssertNil(ISO8601Parsing.date(from: "2026-12-01"))

        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let posix = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(
            UsageDateFormat.resets(instant, locale: posix, timeZone: berlin),
            "01.12.2026 17:58"
        )
        XCTAssertEqual(
            UsageDateFormat.resets(instant, pattern: "dd.MM.yyyy HH:mm:ss", locale: posix, timeZone: berlin),
            "01.12.2026 17:58:30"
        )
        XCTAssertEqual(
            UsageDateFormat.resets(instant, pattern: "not a date", locale: posix, timeZone: berlin),
            "01.12.2026 17:58"
        )
        XCTAssertEqual(
            UsageDateFormat.resets(instant, pattern: "   ", locale: posix, timeZone: berlin),
            "01.12.2026 17:58"
        )
    }

    func testRenewalFormatAndLocalizedMonthName() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let renews = try XCTUnwrap(ISO8601Parsing.date(from: "2027-10-13T00:00:00.187121+00:00"))
        let posix = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(UsageDateFormat.renews(renews, locale: posix, timeZone: utc), "13.10.2027")
        XCTAssertEqual(
            UsageDateFormat.renews(renews, pattern: "yyyy-MM-dd HH:mm", locale: posix, timeZone: utc),
            "2027-10-13 00:00"
        )

        let english = UsageDateFormat.renews(
            renews,
            pattern: "d MMM yyyy",
            locale: Locale(identifier: "en_US"),
            timeZone: utc
        )
        let french = UsageDateFormat.renews(
            renews,
            pattern: "d MMM yyyy",
            locale: Locale(identifier: "fr_FR"),
            timeZone: utc
        )
        XCTAssertEqual(english, "13 Oct 2027")
        XCTAssertNotEqual(english, french)
        XCTAssertTrue(french.lowercased().contains("oct"))
    }

    func testDateFormatConfigFallsBack() throws {
        let missing = try XCTUnwrap(ConfigStore.parse(Data(#"{"pollIntervalSeconds":300}"#.utf8)))
        XCTAssertEqual(missing.dateFormat, AppConfig.defaultDateFormat)
        XCTAssertEqual(missing.renewalDateFormat, AppConfig.defaultRenewalDateFormat)

        let custom = try XCTUnwrap(ConfigStore.parse(Data(
            #"{"dateFormat":"yyyy-MM-dd HH:mm","renewalDateFormat":"'on' d MMM yyyy"}"#.utf8
        )))
        XCTAssertEqual(custom.dateFormat, "yyyy-MM-dd HH:mm")
        XCTAssertEqual(custom.renewalDateFormat, "'on' d MMM yyyy")

        let blank = try XCTUnwrap(ConfigStore.parse(Data(#"{"dateFormat":"  ","renewalDateFormat":"hello"}"#.utf8)))
        XCTAssertEqual(blank.dateFormat, "dd.MM.yyyy HH:mm")
        XCTAssertEqual(blank.renewalDateFormat, "dd.MM.yyyy")
    }

    func testBelowOnePercent() {
        XCTAssertTrue(PercentDisplay.isBelowOne(0.4))
        XCTAssertFalse(PercentDisplay.isBelowOne(0.5))
        XCTAssertEqual(PercentDisplay.roundedWhole(6.6), 7)
    }
}
