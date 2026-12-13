import Foundation
import Observation

/// Non-secret settings in UserDefaults; the password only in the Keychain.
@MainActor
@Observable
final class SettingsStore {
    nonisolated static let minimumPollInterval: TimeInterval = 60
    nonisolated static let defaultPollInterval: TimeInterval = 300
    private static let passwordAccount = "obi-account-password"

    private enum Keys {
        static let email = "obi.email"
        static let country = "obi.country"
        static let pollInterval = "obi.pollInterval"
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
    /// Whether a password is stored (the value itself is not kept in this object).
    private(set) var hasPassword: Bool

    init(defaults: UserDefaults = .standard, secrets: SecretStore) {
        self.defaults = defaults
        self.secrets = secrets
        email = defaults.string(forKey: Keys.email) ?? ""
        country = defaults.string(forKey: Keys.country) ?? "DE"
        let storedInterval = defaults.double(forKey: Keys.pollInterval)
        pollInterval = Self.clamp(storedInterval == 0 ? Self.defaultPollInterval : storedInterval)
        hasPassword = ((try? secrets.read(account: Self.passwordAccount)) ?? nil)?.isEmpty == false
    }

    nonisolated static func clamp(_ interval: TimeInterval) -> TimeInterval {
        max(minimumPollInterval, interval)
    }

    var isConfigured: Bool { !email.isEmpty && hasPassword }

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
