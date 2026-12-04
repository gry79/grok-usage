import Foundation

enum JSONValues {
    static func object(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func string(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        // JSON booleans are `__NSCFBoolean`. On Linux, JSON 0 and 1 also
        // satisfy `is Bool`, so the boolean check has to use the real type.
        if String(describing: type(of: value)).contains("Boolean") {
            return nil
        }
        if let string = value as? String {
            return Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let number = value as? NSNumber {
            let double = number.doubleValue
            return double.isFinite ? double : nil
        }
        if let number = value as? Double {
            return number.isFinite ? number : nil
        }
        if let number = value as? Int {
            return Double(number)
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        guard let double = double(value), double.isFinite else { return nil }
        return Int(double.rounded())
    }

    /// JSON `true` / `false` only. Numbers are not booleans; on Linux `0` and `1`
    /// also satisfy `is Bool`, so the type name is the check.
    static func bool(_ value: Any?) -> Bool? {
        guard let value, !(value is NSNull) else { return nil }
        let typeName = String(describing: type(of: value))
        guard typeName.contains("Boolean"), let number = value as? NSNumber else { return nil }
        return number.boolValue
    }
}
