import Foundation

/// Popover version label. Release builds write `CFBundleShortVersionString`
/// from the tag (`VERSION=v1.0.8 ./build.sh` stores `1.0.8`). A bundle with
/// no short version, such as `swift run` outside `Grok Usage.app`, has none.
public enum AppVersionLabel {
    /// `v` plus the marketing version, or `nil` when the bundle has none.
    public static func display(shortVersion: String?) -> String? {
        let trimmed = shortVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return nil }
        let bare: String
        if trimmed.first == "v" || trimmed.first == "V" {
            bare = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            bare = trimmed
        }
        guard !bare.isEmpty else { return nil }
        return "v" + bare
    }
}
