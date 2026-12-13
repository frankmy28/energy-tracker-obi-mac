import Foundation

enum JWTError: Error, Equatable {
    case malformed
    case invalidBase64
    case invalidJSON
}

/// The claims of a JWT payload this app cares about. The signature is not verified:
/// the token is only ever sent back to the server that issued it.
struct JWTPayload: Equatable, Sendable {
    let accountId: String?
    let subject: String?
    let expiresAt: Date?

    /// The OBI user id: `accountId`, falling back to `sub` (as the reference integration does).
    var userId: String? { accountId ?? subject }

    static func decode(_ token: String) throws -> JWTPayload {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[1].isEmpty else { throw JWTError.malformed }
        guard let data = base64URLDecode(String(parts[1])) else { throw JWTError.invalidBase64 }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let claims = object as? [String: Any] else { throw JWTError.invalidJSON }

        let exp: Date? = (claims["exp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return JWTPayload(
            accountId: stringClaim(claims["accountId"]),
            subject: stringClaim(claims["sub"]),
            expiresAt: exp
        )
    }

    /// Base64URL → Data, adding the `=` padding that JWTs strip.
    static func base64URLDecode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }

    /// Data → Base64URL without padding.
    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func stringClaim(_ value: Any?) -> String? {
        switch value {
        case let string as String where !string.isEmpty: return string
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}
