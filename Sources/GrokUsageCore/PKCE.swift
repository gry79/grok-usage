import Foundation

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public enum RandomBytes {
    public static func generate(count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255)
        }
        return bytes
    }
}

/// PKCE (RFC 7636) with method S256, the only challenge method auth.x.ai advertises.
public struct PKCE: Equatable, Sendable {
    public var verifier: String
    public var challenge: String

    public init(verifier: String) {
        self.verifier = verifier
        self.challenge = Self.challenge(for: verifier)
    }

    public static func generate() -> PKCE {
        PKCE(verifier: Base64URL.encode(Data(RandomBytes.generate(count: 32))))
    }

    public static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(Data(verifier.utf8))
        return Base64URL.encode(Data(digest))
    }
}

public enum FormBody {
    public static func encode(_ items: [(String, String)]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let joined = items.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
        return Data(joined.utf8)
    }
}
