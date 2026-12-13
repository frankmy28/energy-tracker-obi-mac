import Foundation
import Observation

enum SignInMethod: String, CaseIterable, Identifiable, Sendable {
    /// OBI's OAuth2 login page (Keycloak); only a refresh token is stored.
    case oauth
    /// The older email/password login.
    case password

    var id: String { rawValue }
    var title: LocalizedStringResource {
        switch self {
        case .oauth: "OBI login (OAuth2)"
        case .password: "Email and password"
        }
    }
}

/// Non-secret settings in UserDefaults; the password and OAuth refresh token only in the Keychain.
@MainActor
@Observable
final class SettingsStore {
    nonisolated static let minimumPollInterval: TimeInterval = 60
    nonisolated static let defaultPollInterval: TimeInterval = 300
    private static let passwordAccount = "obi-account-password"
    private static let refreshTokenAccount = "obi-oauth-refresh-token"

    private enum Keys {
        static let email = "obi.email"
        static let country = "obi.country"
        static let pollInterval = "obi.pollInterval"
        static let signInMethod = "obi.signInMethod"
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let secrets: SecretStore

    var email: String { didSet { defaults.set(email, forKey: Keys.email) } }
    var country: String { didSet { defaults.set(country, forKey: Keys.country) } }
    var pollInterval: TimeInterval {
        didSet {
            let clamped = Self.clamp(pollInterval)
            if clamped != pollInterval { pollInterval = clamped }
            defaults.set(pollInterval, forKey: Keys.pollInterval)
        }
    }
    var signInMethod: SignInMethod { didSet { defaults.set(signInMethod.rawValue, forKey: Keys.signInMethod) } }
    /// Whether a password is stored (the value itself is not kept in this object).
    private(set) var hasPassword: Bool
    /// Whether an OAuth refresh token is stored, i.e. the user is signed in.
    private(set) var hasRefreshToken: Bool

    init(defaults: UserDefaults = .standard, secrets: SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        email = defaults.string(forKey: Keys.email) ?? ""
        country = defaults.string(forKey: Keys.country) ?? "DE"
        let storedInterval = defaults.double(forKey: Keys.pollInterval)
        pollInterval = Self.clamp(storedInterval == 0 ? Self.defaultPollInterval : storedInterval)
        let storedPassword = ((try? secrets.read(account: Self.passwordAccount)) ?? nil)?.isEmpty == false
        hasPassword = storedPassword
        hasRefreshToken = ((try? secrets.read(account: Self.refreshTokenAccount)) ?? nil)?.isEmpty == false
        // OAuth is the default; installs that already log in with a password keep doing so.
        signInMethod = defaults.string(forKey: Keys.signInMethod).flatMap(SignInMethod.init(rawValue:))
            ?? (storedPassword ? .password : .oauth)
    }

    nonisolated static func clamp(_ interval: TimeInterval) -> TimeInterval {
        max(minimumPollInterval, interval)
    }

    var isConfigured: Bool {
        switch signInMethod {
        case .oauth: hasRefreshToken
        case .password: !email.isEmpty && hasPassword
        }
    }

    /// What `AuthService` needs to get a token with the chosen method.
    func authConfiguration() throws -> AuthConfiguration {
        switch signInMethod {
        case .password:
            return .password(try credentials())
        case .oauth:
            guard let token = try secrets.read(account: Self.refreshTokenAccount), !token.isEmpty else {
                throw APIError.signInRequired
            }
            return .oauth(refreshToken: token)
        }
    }

    func refreshToken() throws -> String? {
        try secrets.read(account: Self.refreshTokenAccount)
    }

    /// Stores (or with nil, deletes) the OAuth refresh token.
    func setRefreshToken(_ token: String?) throws {
        if let token, !token.isEmpty {
            try secrets.save(token, account: Self.refreshTokenAccount)
        } else {
            try secrets.delete(account: Self.refreshTokenAccount)
        }
        hasRefreshToken = token?.isEmpty == false
    }

    func setPassword(_ password: String) throws {
        if password.isEmpty {
            try secrets.delete(account: Self.passwordAccount)
        } else {
            try secrets.save(password, account: Self.passwordAccount)
        }
        hasPassword = !password.isEmpty
    }

    func credentials() throws -> Credentials {
        let password = try secrets.read(account: Self.passwordAccount) ?? ""
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, !password.isEmpty else { throw APIError.missingCredentials }
        let country = country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return Credentials(email: email, password: password, country: country.isEmpty ? "DE" : country)
    }
}
