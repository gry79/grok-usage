import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Undocumented Grok endpoints. Field names were taken from community clients
/// that already call them (kDolphin/grok-usage, AstroQore/vibe-bar) and can
/// change without notice. The debug probe writes redacted bodies so the names
/// can be checked against a real account.
public enum GrokAPI {
    public static let billing = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    public static let user = URL(string: "https://cli-chat-proxy.grok.com/v1/user?include=subscription")!
    public static let settings = URL(string: "https://cli-chat-proxy.grok.com/v1/settings")!
    public static let subscriptions = URL(string: "https://grok.com/rest/subscriptions")!

    /// CLI-style headers the billing proxy has been observed to require.
    /// `0.2.111` matches the client version shipped with the reference menu-bar app.
    /// Bump this constant if the proxy starts rejecting it.
    public static let cliClientVersion = "0.2.111"
    public static let cliUserAgent = "xai-grok-cli/\(cliClientVersion)"
    public static let cliIdentifier = "grok-usage-menubar"

    public enum HeaderStyle {
        case cli
        case web
    }

    public static func get(url: URL, token: String, style: HeaderStyle) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch style {
        case .cli:
            request.setValue(cliUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue(cliClientVersion, forHTTPHeaderField: "x-grok-client-version")
            request.setValue("cli", forHTTPHeaderField: "x-grok-client-mode")
            request.setValue(cliIdentifier, forHTTPHeaderField: "x-grok-client-identifier")
        case .web:
            request.setValue("grok-usage", forHTTPHeaderField: "User-Agent")
            request.setValue("https://grok.com", forHTTPHeaderField: "Origin")
            request.setValue("https://grok.com/", forHTTPHeaderField: "Referer")
        }
        return request
    }
}
