import Foundation

/// Remaining time until a usage reset, at minute resolution.
///
/// The interval is measured from `now`, not from the last fetch. Whole minutes
/// are floored. A positive remainder under one minute is `lessThanAMinute`.
/// A reset that is now or already past is `hidden`.
public enum ResetCountdown {
    public enum Unit: Equatable, Sendable {
        case days(Int)
        case hours(Int)
        case minutes(Int)
    }

    public enum Display: Equatable, Sendable {
        case hidden
        case lessThanAMinute
        case units([Unit])
    }

    public static func display(until reset: Date, now: Date) -> Display {
        let remaining = reset.timeIntervalSince(now)
        if remaining <= 0 {
            return .hidden
        }
        if remaining < 60 {
            return .lessThanAMinute
        }
        let totalMinutes = Int(remaining / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return .units([.days(days), .hours(hours), .minutes(minutes)])
        }
        if hours > 0 {
            return .units([.hours(hours), .minutes(minutes)])
        }
        return .units([.minutes(minutes)])
    }

    /// English source string for `display`. The app localizes the same cases.
    public static func english(until reset: Date, now: Date) -> String? {
        english(display(until: reset, now: now))
    }

    public static func english(_ display: Display) -> String? {
        switch display {
        case .hidden:
            return nil
        case .lessThanAMinute:
            return "< 1 minute"
        case .units(let units):
            return units.map(englishUnit).joined(separator: ", ")
        }
    }

    private static func englishUnit(_ unit: Unit) -> String {
        switch unit {
        case .days(let value):
            return value == 1 ? "1 day" : "\(value) days"
        case .hours(let value):
            return value == 1 ? "1 hour" : "\(value) hours"
        case .minutes(let value):
            return value == 1 ? "1 minute" : "\(value) minutes"
        }
    }
}
