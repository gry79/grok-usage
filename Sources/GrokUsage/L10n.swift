import Foundation
import GrokUsageCore

/// English UI copy. Every `L.tr` / `L.format` literal is a String Catalog key.
/// On macOS the catalog (compiled to `Localizable.strings` by `build.sh`) is
/// the lookup table. The literal itself is the English fallback.
enum L {
    static func tr(_ key: String, comment: StaticString = "") -> String {
        #if canImport(AppKit)
        String(localized: String.LocalizationValue(stringLiteral: key))
        #else
        key
        #endif
    }

    static func format(_ key: String, comment: StaticString = "", _ args: CVarArg...) -> String {
        String(format: tr(key, comment: comment), locale: Locale.current, arguments: args)
    }
}

enum PercentText {
    static func menu(_ value: Double) -> String {
        if PercentDisplay.isBelowOne(value) {
            return L.tr("<1%", comment: "Usage greater than zero and below half a percent.")
        }
        return L.format("%lld%%", comment: "Menu bar usage percentage.", PercentDisplay.roundedWhole(value))
    }

    static func used(_ value: Double) -> String {
        if PercentDisplay.isBelowOne(value) {
            return L.tr("Less than 1% used", comment: "Headline when usage is greater than zero and below half a percent.")
        }
        return L.format(
            "%lld%% used",
            comment: "Large usage headline. The argument is a whole-number percent.",
            PercentDisplay.roundedWhole(value)
        )
    }
}

enum PeriodText {
    static func footer(_ kind: UsagePeriodKind) -> String {
        switch kind {
        case .weekly:
            return L.tr("Weekly included usage", comment: "Footer when the allowance period is weekly.")
        case .monthly:
            return L.tr("Monthly included usage", comment: "Footer when the allowance period is monthly.")
        case .daily:
            return L.tr("Daily included usage", comment: "Footer when the allowance period is daily.")
        case .unspecified:
            return L.tr("Included usage", comment: "Footer when the allowance period type is unknown.")
        }
    }
}

enum ProductText {
    static func label(_ share: ProductShare) -> String {
        switch share.kind {
        case .chat:
            return L.tr("Chat", comment: "Chat share of included usage.")
        case .build:
            return L.tr("Grok Build", comment: "Grok Build share of included usage.")
        case .bot:
            return L.tr("Grok Bot", comment: "Grok Bot share of included usage.")
        case .cursor:
            return L.tr("Cursor", comment: "Cursor share of included usage.")
        case .unknown:
            return share.label
        }
    }
}

enum HelpText {
    static var text: String {
        [
            L.tr("Grok Usage", comment: "Application name."),
            "",
            L.tr("Usage: GrokUsage [--probe] [--help]", comment: "Command-line synopsis."),
            L.tr("--probe  Fetch usage endpoints and write redacted responses.", comment: "Help text for the --probe flag."),
            L.tr("--help   Show this help.", comment: "Help text for the --help flag."),
        ].joined(separator: "\n")
    }
}
