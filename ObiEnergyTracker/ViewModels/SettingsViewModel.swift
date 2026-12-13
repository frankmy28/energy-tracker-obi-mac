import Foundation
import Observation

@MainActor
@Observable
final class SettingsViewModel {
    enum TestState: Equatable {
        case idle, running, success(String), failure(String)
    }

    var passwordInput = ""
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
