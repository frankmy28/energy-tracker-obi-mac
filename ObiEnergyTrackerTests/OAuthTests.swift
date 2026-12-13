import Foundation
import Testing
@testable import ObiEnergyTracker

/// OAuth2 sign-in: PKCE, authorization URL, callback, token requests and the AuthService path.
struct OAuthTests {
    private func form(_ request: URLRequest) -> [String: String] {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            result[parts[0]] = parts.count > 1 ? parts[1].removingPercentEncoding : ""
        }
        return result
    }

    private func tokenBody(accountId: String = "acc-1", refreshToken: String? = "refresh-2", expiresIn: Double = 300) -> Data {
        var object: [String: Any] = [
            "access_token": TestJWT.make(["sub": "kc-subject", "accountId": accountId]),
            "expires_in": expiresIn,
            "token_type": "Bearer",
        ]
        if let refreshToken { object["refresh_token"] = refreshToken }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    @Test func pkceMatchesRFC7636Example() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func randomVerifierIsLongEnoughAndURLSafe() {
        let verifier = PKCE().verifier
        #expect(verifier.count == 64) // RFC 7636: 43...128
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(PKCE().verifier != verifier)
    }

    @Test func authorizationURLHasPKCEAndHomeAssistantRedirect() throws {
        let url = OAuthClient.authorizationURL(state: "st-1", challenge: "ch-1")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(components.host == "auth.obi.com")
        #expect(components.path == "/auth/realms/energy-tracker-clients/protocol/openid-connect/auth")
        #expect(items == [
            "response_type": "code",
            "client_id": "home-assistant-user",
            "redirect_uri": "https://my.home-assistant.io/redirect/oauth",
            "scope": "openid email profile offline_access",
            "state": "st-1",
            "code_challenge": "ch-1",
            "code_challenge_method": "S256",
        ])
    }

    @Test func recognisesOnlyTheRedirectURI() {
        #expect(OAuthConfig.isRedirect(URL(string: "https://my.home-assistant.io/redirect/oauth?code=a&state=b")!))
        #expect(!OAuthConfig.isRedirect(URL(string: "https://my.home-assistant.io/redirect/other")!))
        #expect(!OAuthConfig.isRedirect(URL(string: "https://auth.obi.com/auth/realms/x?redirect_uri=https://my.home-assistant.io/redirect/oauth")!))
    }

    @Test func callbackParsing() throws {
        let ok = URL(string: "https://my.home-assistant.io/redirect/oauth?state=st-1&session_state=x&code=the-code")!
        #expect(try OAuthCallback.parse(url: ok, expectedState: "st-1") == "the-code")

        #expect(throws: OAuthError.stateMismatch) {
            try OAuthCallback.parse(url: ok, expectedState: "other")
        }
        let denied = URL(string: "https://my.home-assistant.io/redirect/oauth?error=access_denied&error_description=User%20cancelled&state=st-1")!
        #expect(throws: OAuthError.server("User cancelled")) {
            try OAuthCallback.parse(url: denied, expectedState: "st-1")
        }
        let noCode = URL(string: "https://my.home-assistant.io/redirect/oauth?state=st-1")!
        #expect(throws: OAuthError.missingCode) {
            try OAuthCallback.parse(url: noCode, expectedState: "st-1")
        }
    }

    @Test func codeExchangeRequest() async throws {
        let http = MockHTTPClient { _ in (200, self.tokenBody()) }
        let tokens = try await OAuthClient(http: http).exchange(code: "c o+de", verifier: "ver-1")
        #expect(tokens.refreshToken == "refresh-2")
        #expect(tokens.expiresIn == 300)

        let request = try #require(http.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url == OAuthConfig.tokenURL)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == ObiEndpoints.userAgent)
        #expect(form(request) == [
            "grant_type": "authorization_code",
            "client_id": "home-assistant-user",
            "code": "c o+de",
            "redirect_uri": "https://my.home-assistant.io/redirect/oauth",
            "code_verifier": "ver-1",
        ])
    }

    @Test func invalidGrantMeansSignInRequiredAndIsNotRetried() async {
        let http = MockHTTPClient { _ in (400, Data(#"{"error":"invalid_grant","error_description":"Token is not active"}"#.utf8)) }
        await #expect(throws: APIError.signInRequired) {
            try await OAuthClient(http: http).refresh(refreshToken: "old")
        }
        #expect(!APIError.signInRequired.isRetryable)
    }

    @Test func otherTokenErrorsKeepTheirStatus() async {
        let http = MockHTTPClient { _ in (503, Data()) }
        await #expect(throws: APIError.http(status: 503)) {
            try await OAuthClient(http: http).refresh(refreshToken: "old")
        }
        let badRequest = MockHTTPClient { _ in (400, Data(#"{"error":"invalid_request"}"#.utf8)) }
        await #expect(throws: APIError.http(status: 400)) {
            try await OAuthClient(http: badRequest).refresh(refreshToken: "old")
        }
    }

    @Test func authServiceRefreshesAndReportsRotatedToken() async throws {
        let http = MockHTTPClient { _ in (200, self.tokenBody(accountId: "acc-9", refreshToken: "refresh-new")) }
        let rotated = Box<String?>(nil)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let auth = AuthService(
            http: http,
            configuration: { .oauth(refreshToken: "refresh-old") },
            onRefreshTokenRotated: { rotated.value = $0 },
            now: { now }
        )
        let session = try await auth.login()
        #expect(session.userId == "acc-9")
        #expect(session.expiresAt == now.addingTimeInterval(300))
        #expect(rotated.value == "refresh-new")

        let request = try #require(http.requests.first)
        #expect(form(request) == ["grant_type": "refresh_token", "client_id": "home-assistant-user", "refresh_token": "refresh-old"])
    }

    @Test func unchangedOrMissingRefreshTokenIsNotReported() async throws {
        let calls = Box(0)
        for body in [tokenBody(refreshToken: "same"), tokenBody(refreshToken: nil)] {
            let http = MockHTTPClient { _ in (200, body) }
            let auth = AuthService(http: http, configuration: { .oauth(refreshToken: "same") },
                                   onRefreshTokenRotated: { _ in calls.value += 1 })
            _ = try await auth.login()
        }
        #expect(calls.value == 0)
    }

    @Test func authServiceRefreshesAgainWhenExpired() async throws {
        let http = MockHTTPClient { _ in (200, self.tokenBody(expiresIn: 300)) }
        let clock = Box(Date(timeIntervalSince1970: 1_000_000))
        let auth = AuthService(http: http, configuration: { .oauth(refreshToken: "r") }, now: { clock.value })
        _ = try await auth.validSession()
        _ = try await auth.validSession()
        #expect(http.requests.count == 1)
        clock.value = clock.value.addingTimeInterval(250) // within the 60 s leeway of expiry
        _ = try await auth.validSession()
        #expect(http.requests.count == 2)
    }

    @Test func sessionFallsBackToSubAndExp() throws {
        let token = TestJWT.make(["sub": "kc-1", "exp": 2_000_000])
        let session = try AuthService.session(fromAccessToken: token, expiresIn: nil, now: Date())
        #expect(session.userId == "kc-1")
        #expect(session.expiresAt == Date(timeIntervalSince1970: 2_000_000))
    }
}

@MainActor
struct SignInSettingsTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "SignInSettingsTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func newInstallDefaultsToOAuth() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        #expect(settings.signInMethod == .oauth)
        #expect(!settings.isConfigured)
        #expect(throws: APIError.signInRequired) { try settings.authConfiguration() }

        try settings.setRefreshToken("rt-1")
        #expect(settings.isConfigured)
        #expect(try settings.authConfiguration() == .oauth(refreshToken: "rt-1"))
        try settings.setRefreshToken(nil)
        #expect(!settings.hasRefreshToken)
    }

    @Test func existingPasswordUserKeepsPasswordLogin() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = InMemorySecretStore()
        try secrets.save("pw", account: "obi-account-password")
        defaults.set("me@example.com", forKey: "obi.email")

        let settings = SettingsStore(defaults: defaults, secrets: secrets)
        #expect(settings.signInMethod == .password)
        #expect(settings.isConfigured)
        #expect(try settings.authConfiguration() == .password(Credentials(email: "me@example.com", password: "pw", country: "DE")))

        settings.signInMethod = .oauth
        #expect(SettingsStore(defaults: defaults, secrets: secrets).signInMethod == .oauth) // choice persists
    }
}

/// Mutable value shared with `@Sendable` closures in tests.
final class Box<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
