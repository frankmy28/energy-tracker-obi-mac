import Foundation
import Observation

@MainActor
@Observable
final class SettingsViewModel {
    enum TestState: Equatable {
        case idle, running, success(String), failure(String)
    }

    var passwordInput = ""
    var showingOAuthLogin = false
    @ObservationIgnored let language: LanguageSettings
    var languagePreference: AppLanguage {
        didSet { language.preference = languagePreference }
    }

    init(language: LanguageSettings = LanguageSettings()) {
        self.language = language
        self.languagePreference = language.preference
    }

    /// The chosen language differs from the one this app instance is running in.
    var languageNeedsRestart: Bool {
        languagePreference.effectiveCode(systemLanguages: language.systemLanguages()) != LanguageSettings.activeCode
    }

    /// Picker label for the System option, e.g. "System (Deutsch)".
    var systemLanguageLabel: String {
        let code = AppLanguage.system.effectiveCode(systemLanguages: language.systemLanguages())
        let name = (AppLanguage(rawValue: code) ?? .english).displayName
        return "\(AppLanguage.system.displayName) (\(name))"
    }

    func restartForLanguage() {
        LanguageSettings.relaunch(language: language.effectiveCode)
    }

    private(set) var testState: TestState = .idle
    private(set) var saveError: String?

    /// Saves a newly typed password to the Keychain (if any) and tells the app credentials changed.
    func save(model: AppModel) {
        saveError = nil
        if !passwordInput.isEmpty {
            do {
                try model.settings.setPassword(passwordInput)
                passwordInput = ""
            } catch {
                saveError = error.localizedDescription
                return
            }
        }
        model.credentialsDidChange()
    }

    func forgetPassword(model: AppModel) {
        do {
            try model.settings.setPassword("")
            model.credentialsDidChange()
        } catch {
            saveError = error.localizedDescription
        }
    }

    func signOut(model: AppModel) async {
        saveError = nil
        testState = .idle
        do {
            try await model.signOut()
        } catch {
            saveError = error.localizedDescription
        }
    }

    func testConnection(model: AppModel) async {
        save(model: model)
        guard saveError == nil else { return }
        testState = .running
        do {
            testState = .success(try await model.testConnection())
        } catch {
            testState = .failure(error.localizedDescription)
        }
    }
}
