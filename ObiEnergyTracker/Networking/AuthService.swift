import Foundation

struct Credentials: Sendable, Equatable {
    var email: String
    var password: String
    var country: String
}

/// How to obtain a token: the legacy email/password login, or an OAuth2 refresh token.
enum AuthConfiguration: Sendable, Equatable {
    case password(Credentials)
    case oauth(refreshToken: String)
}

struct AuthSession: Sendable, Equatable {
    let token: String
    let userId: String
    let expiresAt: Date?
}

/// Gets an access token (email/password login, or OAuth2 refresh), keeps it in memory only, and
/// gets a new one when it expires or when a caller reports it was rejected (401/403).
actor AuthService {
    typealias ConfigurationProvider = @Sendable () async throws -> AuthConfiguration
    /// Called with the new refresh token when Keycloak rotates it; it must be stored.
    typealias RefreshTokenHandler = @Sendable (String) async -> Void

    private let http: HTTPClient
    private let configurationProvider: ConfigurationProvider
    private let onRefreshTokenRotated: RefreshTokenHandler
    private let now: @Sendable () -> Date
    /// Treat the token as expired this long before `exp`.
    private let expiryLeeway: TimeInterval = 60

    private var session: AuthSession?
    private var loginTask: Task<AuthSession, Error>?

    init(
        http: HTTPClient,
        configuration: @escaping ConfigurationProvider,
        onRefreshTokenRotated: @escaping RefreshTokenHandler = { _ in },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.http = http
        self.configurationProvider = configuration
        self.onRefreshTokenRotated = onRefreshTokenRotated
        self.now = now
    }

    func validSession() async throws -> AuthSession {
        if let session, !isExpired(session) { return session }
        return try await login()
    }

    /// Drop the cached token, e.g. after a 401/403 or a credentials change.
    func invalidate() {
        session = nil
    }

    @discardableResult
    func login() async throws -> AuthSession {
        // Coalesce concurrent logins into one request.
        if let loginTask { return try await loginTask.value }
        let task = Task { try await performLogin() }
        loginTask = task
        defer { loginTask = nil }
        let newSession = try await task.value
        session = newSession
        return newSession
    }

    private func isExpired(_ session: AuthSession) -> Bool {
        guard let expiresAt = session.expiresAt else { return false }
        return now().addingTimeInterval(expiryLeeway) >= expiresAt
    }

    private func performLogin() async throws -> AuthSession {
        switch try await configurationProvider() {
        case .password(let credentials): return try await passwordLogin(credentials)
        case .oauth(let refreshToken): return try await oauthRefresh(refreshToken)
        }
    }

    private func oauthRefresh(_ refreshToken: String) async throws -> AuthSession {
        guard !refreshToken.isEmpty else { throw APIError.signInRequired }
        Log.auth.info("Refreshing OAuth access token")
        let tokens = try await OAuthClient(http: http).refresh(refreshToken: refreshToken)
        if let rotated = tokens.refreshToken, !rotated.isEmpty, rotated != refreshToken {
            await onRefreshTokenRotated(rotated)
        }
        let session = try Self.session(fromAccessToken: tokens.accessToken, expiresIn: tokens.expiresIn, now: now())
        Log.auth.info("OAuth token refresh succeeded")
        return session
    }

    /// Builds a session from an OAuth access token: user id from `accountId`/`sub`, expiry from
    /// `expires_in` (or the token's `exp`).
    static func session(fromAccessToken token: String, expiresIn: TimeInterval?, now: Date) throws -> AuthSession {
        let payload: JWTPayload
        do { payload = try JWTPayload.decode(token) } catch { throw APIError.decoding("access token is not a JWT") }
        guard let userId = payload.userId else { throw APIError.decoding("access token has no accountId") }
        let expiresAt = expiresIn.map { now.addingTimeInterval($0) } ?? payload.expiresAt
        return AuthSession(token: token, userId: userId, expiresAt: expiresAt)
    }

    private func passwordLogin(_ credentials: Credentials) async throws -> AuthSession {
        guard !credentials.email.isEmpty, !credentials.password.isEmpty else { throw APIError.missingCredentials }

        let request = try ObiEndpoints.login(email: credentials.email, password: credentials.password, country: credentials.country)
        Log.auth.info("Logging in")
        let (data, response) = try await http.data(for: request)

        switch response.statusCode {
        case 200..<300: break
        case 400, 401, 403:
            Log.auth.error("Login rejected with HTTP \(response.statusCode, privacy: .public)")
            throw APIError.invalidCredentials
        default:
            Log.auth.error("Login failed with HTTP \(response.statusCode, privacy: .public)")
            throw APIError.http(status: response.statusCode)
        }

        struct LoginResponse: Decodable { let token: String }
        guard let token = try? JSONDecoder().decode(LoginResponse.self, from: data).token, !token.isEmpty else {
            throw APIError.decoding("login response has no token")
        }
        let payload: JWTPayload
        do { payload = try JWTPayload.decode(token) } catch { throw APIError.decoding("token is not a JWT") }
        guard let userId = payload.userId else { throw APIError.decoding("token has no accountId") }

        Log.auth.info("Login succeeded")
        return AuthSession(token: token, userId: userId, expiresAt: payload.expiresAt)
    }
}
