import CryptoKit
import Foundation
import Security

/// OBI's Keycloak (OAuth2 Authorization Code + PKCE). See `docs/api-notes.md`.
///
/// Keycloak only knows the Home Assistant client: it accepts no redirect URI other than Home
/// Assistant's. The app therefore shows the login page in its own web view and intercepts that
/// redirect before it is loaded (`OAuthLoginView`).
enum OAuthConfig {
    static let baseURL = URL(string: "https://auth.obi.com/auth/realms/energy-tracker-clients/protocol/openid-connect")!
    static var authorizeURL: URL { baseURL.appending(path: "auth") }
    static var tokenURL: URL { baseURL.appending(path: "token") }
    static var logoutURL: URL { baseURL.appending(path: "logout") }
    static let clientId = "home-assistant-user"
    static let scopes = "openid email profile offline_access"
    static let redirectURI = URL(string: "https://my.home-assistant.io/redirect/oauth")!

    /// Whether a navigation goes to the redirect URI (and carries the result).
    static func isRedirect(_ url: URL) -> Bool {
        url.scheme == redirectURI.scheme && url.host == redirectURI.host && url.path == redirectURI.path
    }
}

/// PKCE (RFC 7636) with the S256 method.
struct PKCE: Sendable, Equatable {
    let verifier: String
    let challenge: String

    init(verifier: String = PKCE.randomString(byteCount: 48)) {
        self.verifier = verifier
        self.challenge = PKCE.challenge(for: verifier)
    }

    static func challenge(for verifier: String) -> String {
        JWTPayload.base64URLEncode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// Random bytes as Base64URL (48 bytes → 64 characters).
    static func randomString(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        if SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) != errSecSuccess {
            bytes = (0..<byteCount).map { _ in UInt8.random(in: .min ... .max) }
        }
        return JWTPayload.base64URLEncode(Data(bytes))
    }
}

enum OAuthError: Error, Equatable, LocalizedError {
    case stateMismatch
    case missingCode
    case server(String)

    var errorDescription: String? {
        switch self {
        case .stateMismatch: String(localized: "The sign-in answer did not match this request. Please try again.")
        case .missingCode: String(localized: "The sign-in answer contained no authorization code.")
        case .server(let message): String(localized: "OBI sign-in failed: \(message)")
        }
    }
}

enum OAuthCallback {
    /// The authorization code from the redirect URL, after checking `state`.
    static func parse(url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        if let error = value("error") {
            throw OAuthError.server(value("error_description") ?? error)
        }
        guard value("state") == expectedState else { throw OAuthError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw OAuthError.missingCode }
        return code
    }
}

struct OAuthTokens: Sendable, Equatable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval?
}

/// Token requests against Keycloak. A public client: no client secret, PKCE instead.
struct OAuthClient: Sendable {
    let http: HTTPClient

    static func authorizationURL(state: String, challenge: String) -> URL {
        var components = URLComponents(url: OAuthConfig.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: OAuthConfig.clientId),
            URLQueryItem(name: "redirect_uri", value: OAuthConfig.redirectURI.absoluteString),
            URLQueryItem(name: "scope", value: OAuthConfig.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        return components.url!
    }

    func exchange(code: String, verifier: String) async throws -> OAuthTokens {
        try await tokenRequest([
            "grant_type": "authorization_code",
            "client_id": OAuthConfig.clientId,
            "code": code,
            "redirect_uri": OAuthConfig.redirectURI.absoluteString,
            "code_verifier": verifier,
        ])
    }

    func refresh(refreshToken: String) async throws -> OAuthTokens {
        try await tokenRequest([
            "grant_type": "refresh_token",
            "client_id": OAuthConfig.clientId,
            "refresh_token": refreshToken,
        ])
    }

    /// Ends the Keycloak session. Best effort: failures are only logged.
    func logout(refreshToken: String) async {
        let request = Self.formRequest(OAuthConfig.logoutURL, ["client_id": OAuthConfig.clientId, "refresh_token": refreshToken])
        do {
            let (_, response) = try await http.data(for: request)
            if !(200..<300).contains(response.statusCode) {
                Log.auth.warning("OAuth logout returned HTTP \(response.statusCode, privacy: .public)")
            }
        } catch {
            Log.auth.warning("OAuth logout failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> OAuthTokens {
        let (data, response) = try await http.data(for: Self.formRequest(OAuthConfig.tokenURL, fields))

        struct TokenResponse: Decodable {
            let access_token: String?
            let refresh_token: String?
            let expires_in: Double?
            let error: String?
            let error_description: String?
        }
        let body = try? JSONDecoder().decode(TokenResponse.self, from: data)
        let grantRejected = (400...401).contains(response.statusCode)
            && (body?.error == "invalid_grant" || body?.error == "invalid_client")

        switch response.statusCode {
        case 200..<300:
            guard let accessToken = body?.access_token, !accessToken.isEmpty else {
                throw APIError.decoding("token response has no access_token")
            }
            return OAuthTokens(accessToken: accessToken, refreshToken: body?.refresh_token, expiresIn: body?.expires_in)
        case _ where grantRejected:
            // Refresh token expired or revoked, or the code was used: the user must sign in again.
            Log.auth.error("OAuth token request rejected: \(body?.error ?? "", privacy: .public)")
            throw APIError.signInRequired
        default:
            Log.auth.error("OAuth token request failed with HTTP \(response.statusCode, privacy: .public)")
            throw APIError.http(status: response.statusCode)
        }
    }

    static func formRequest(_ url: URL, _ fields: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ObiEndpoints.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = Data(formEncode(fields).utf8)
        return request
    }

    /// `application/x-www-form-urlencoded`, keys sorted for stable output.
    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}
