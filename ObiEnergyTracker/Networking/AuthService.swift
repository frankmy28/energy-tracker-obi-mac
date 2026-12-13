import Foundation

struct Credentials: Sendable, Equatable {
    var email: String
    var password: String
    var country: String
}

struct AuthSession: Sendable, Equatable {
    let token: String
    let userId: String
    let expiresAt: Date?
}

/// Logs in with email/password, keeps the JWT in memory only, and logs in again when it
/// expires or when a caller reports it was rejected (401/403).
actor AuthService {
    typealias CredentialsProvider = @Sendable () async throws -> Credentials

    private let http: HTTPClient
    private let credentialsProvider: CredentialsProvider
    private let now: @Sendable () -> Date
    /// Treat the token as expired this long before `exp`.
    private let expiryLeeway: TimeInterval = 60

    private var session: AuthSession?
    private var loginTask: Task<AuthSession, Error>?

    init(http: HTTPClient, credentials: @escaping CredentialsProvider, now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http
        self.credentialsProvider = credentials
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
        let credentials = try await credentialsProvider()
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
