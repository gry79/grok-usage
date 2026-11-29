import Foundation

/// xAI OIDC endpoints taken from `https://auth.x.ai/.well-known/openid-configuration`
/// (checked while this client was written):
/// authorize, token, device code, userinfo, and revoke. The server advertises
/// PKCE `S256`, public clients (`token_endpoint_auth_methods` includes `none`),
/// and the device-code grant.
///
/// There is no official third-party "Sign in with xAI" program. Community
/// clients reuse the public Grok CLI client id (no secret). `accounts.x.ai`
/// rejects loopback OAuth unless `plan=generic` is set. The registered
/// loopback redirect used by those clients is `http://127.0.0.1:56121/callback`.
/// Change `redirectPort` / `redirectPath` in this one place if that registration
/// changes. A random port is not a fallback; the fallback is the device-code grant.
public enum OAuthEndpoints {
    public static let issuer = URL(string: "https://auth.x.ai")!
    public static let authorization = URL(string: "https://auth.x.ai/oauth2/authorize")!
    public static let deviceAuthorization = URL(string: "https://auth.x.ai/oauth2/device/code")!
    public static let token = URL(string: "https://auth.x.ai/oauth2/token")!
    public static let userInfo = URL(string: "https://auth.x.ai/oauth2/userinfo")!
    public static let revocation = URL(string: "https://auth.x.ai/oauth2/revoke")!

    /// Public Grok CLI OAuth client. Not a secret. `oauthClientId` in config.json
    /// overrides this when set.
    public static let clientID = "b1a00492-073a-47ea-816f-4c329264a828"

    public static let redirectHost = "127.0.0.1"
    public static let redirectPort = 56121
    public static let redirectPath = "/callback"
    public static var redirectURI: String {
        "http://\(redirectHost):\(redirectPort)\(redirectPath)"
    }

    /// Same scope set the Grok CLI device-code login asks for, so the
    /// cli-chat-proxy billing route accepts the access token.
    public static let scope = [
        "openid",
        "profile",
        "email",
        "offline_access",
        "grok-cli:access",
        "api:access",
        "conversations:read",
        "conversations:write",
        "workspaces:read",
        "workspaces:write",
    ].joined(separator: " ")

    public static let plan = "generic"
    public static let deviceCodeGrant = "urn:ietf:params:oauth:grant-type:device_code"
    public static let refreshLeeway: TimeInterval = 5 * 60
}
