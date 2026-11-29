import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Request builders for the xAI OIDC server. No client secret is sent.
public enum OAuthRequests {
    public static func authorizationURL(clientID: String = OAuthEndpoints.clientID, pkce: PKCE, state: String, nonce: String) -> URL {
        var components = URLComponents(url: OAuthEndpoints.authorization, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: OAuthEndpoints.redirectURI),
            URLQueryItem(name: "scope", value: OAuthEndpoints.scope),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "plan", value: OAuthEndpoints.plan),
        ]
        return components.url!
    }

    public static func authorizationCodeToken(clientID: String = OAuthEndpoints.clientID, code: String, pkce: PKCE) -> URLRequest {
        form(url: OAuthEndpoints.token, items: [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", OAuthEndpoints.redirectURI),
            ("client_id", clientID),
            ("code_verifier", pkce.verifier),
        ])
    }

    public static func refresh(clientID: String = OAuthEndpoints.clientID, refreshToken: String) -> URLRequest {
        form(url: OAuthEndpoints.token, items: [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
        ])
    }

    public static func deviceCode(clientID: String = OAuthEndpoints.clientID) -> URLRequest {
        form(url: OAuthEndpoints.deviceAuthorization, items: [
            ("client_id", clientID),
            ("scope", OAuthEndpoints.scope),
        ])
    }

    public static func devicePoll(clientID: String = OAuthEndpoints.clientID, deviceCode: String) -> URLRequest {
        form(url: OAuthEndpoints.token, items: [
            ("grant_type", OAuthEndpoints.deviceCodeGrant),
            ("device_code", deviceCode),
            ("client_id", clientID),
        ])
    }

    public static func revoke(clientID: String = OAuthEndpoints.clientID, token: String, hint: String?) -> URLRequest {
        var items = [
            ("token", token),
            ("client_id", clientID),
        ]
        if let hint, !hint.isEmpty {
            items.append(("token_type_hint", hint))
        }
        return form(url: OAuthEndpoints.revocation, items: items)
    }

    private static func form(url: URL, items: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("grok-usage", forHTTPHeaderField: "User-Agent")
        request.httpBody = FormBody.encode(items)
        return request
    }
}

public enum TokenResponseParser {
    public static func tokenSet(status: Int, body: Data) throws -> TokenSet {
        let json = JSONValues.object(from: body)
        if (200..<300).contains(status) {
            guard let access = JSONValues.string(json?["access_token"]) else {
                throw OAuthError.badResponse
            }
            return TokenSet(
                accessToken: access,
                refreshToken: JSONValues.string(json?["refresh_token"]),
                expiresIn: JSONValues.double(json?["expires_in"]),
                tokenType: JSONValues.string(json?["token_type"]),
                scope: JSONValues.string(json?["scope"])
            )
        }
        throw OAuthError.rejected(status: status, code: JSONValues.string(json?["error"]))
    }

    public static func deviceAuthorization(status: Int, body: Data, now: Date) throws -> DeviceAuthorization {
        guard (200..<300).contains(status), let json = JSONValues.object(from: body) else {
            let json = JSONValues.object(from: body)
            throw OAuthError.rejected(status: status, code: JSONValues.string(json?["error"]))
        }
        guard
            let deviceCode = JSONValues.string(json["device_code"]),
            let userCode = JSONValues.string(json["user_code"]),
            let verification = JSONValues.string(json["verification_uri"]).flatMap(URL.init(string:))
        else {
            throw OAuthError.badResponse
        }
        let complete = JSONValues.string(json["verification_uri_complete"]).flatMap(URL.init(string:))
        let interval = JSONValues.double(json["interval"]) ?? 5
        let expiresIn = JSONValues.double(json["expires_in"]) ?? 300
        return DeviceAuthorization(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURI: verification,
            verificationURIComplete: complete,
            interval: max(interval, 1),
            expiresAt: now.addingTimeInterval(expiresIn)
        )
    }

    /// RFC 8628 polling result. `authorization_pending` and `slow_down` are not errors.
    public static func devicePoll(status: Int, body: Data) -> DevicePoll {
        let json = JSONValues.object(from: body)
        if (200..<300).contains(status) {
            guard let access = JSONValues.string(json?["access_token"]) else {
                return .failed(status: status, code: nil)
            }
            return .success(TokenSet(
                accessToken: access,
                refreshToken: JSONValues.string(json?["refresh_token"]),
                expiresIn: JSONValues.double(json?["expires_in"]),
                tokenType: JSONValues.string(json?["token_type"]),
                scope: JSONValues.string(json?["scope"])
            ))
        }
        switch JSONValues.string(json?["error"]) {
        case "authorization_pending":
            return .pending
        case "slow_down":
            return .slowDown
        case "access_denied", "authorization_denied":
            return .denied
        case "expired_token":
            return .expired
        default:
            return .failed(status: status, code: JSONValues.string(json?["error"]))
        }
    }
}
