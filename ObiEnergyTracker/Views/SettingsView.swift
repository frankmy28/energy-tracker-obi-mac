import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var viewModel = SettingsViewModel()

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("OBI account") {
                Picker("Sign-in method", selection: $settings.signInMethod) {
                    ForEach(SignInMethod.allCases) { method in
                        Text(method.title).tag(method)
                    }
                }
                switch settings.signInMethod {
                case .oauth:
                    LabeledContent("Status") {
                        if settings.hasRefreshToken {
                            Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Text("Not signed in").foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button(settings.hasRefreshToken ? "Sign in again…" : "Sign in with OBI…") {
                            viewModel.showingOAuthLogin = true
                        }
                        if settings.hasRefreshToken {
                            Button("Sign out", role: .destructive) {
                                Task { await viewModel.signOut(model: model) }
                            }
                        }
                    }
                    Text("Opens OBI's login page. The app stores only a sign-in token in your Keychain, not your password.")
                        .font(.caption).foregroundStyle(.secondary)
                case .password:
                    TextField("Email", text: $settings.email)
                        .textContentType(.username)
                    SecureField("Password", text: $viewModel.passwordInput,
                                prompt: Text(settings.hasPassword ? "Stored in Keychain – type to replace" : "Required"))
                        .textContentType(.password)
                    TextField("Country", text: $settings.country, prompt: Text("DE"))
                }
            }
            Section("Language") {
                Picker("Language", selection: $viewModel.languagePreference) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(verbatim: option == .system ? viewModel.systemLanguageLabel : option.displayName).tag(option)
                    }
                }
                if viewModel.languageNeedsRestart {
                    HStack {
                        Text("The new language is used after a restart.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart now") { viewModel.restartForLanguage() }
                    }
                }
            }
            Section("Polling") {
                Stepper(value: $settings.pollInterval, in: SettingsStore.minimumPollInterval...3600, step: 60) {
                    Text("Every \(Int(settings.pollInterval)) seconds")
                }
                Text("Minimum 60 seconds. The sensor uploads about every 5 minutes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Save") { viewModel.save(model: model) }
                        .keyboardShortcut(.defaultAction)
                    Button("Test connection") { Task { await viewModel.testConnection(model: model) } }
                        .disabled(viewModel.testState == .running)
                    if settings.signInMethod == .password, settings.hasPassword {
                        Button("Forget password", role: .destructive) { viewModel.forgetPassword(model: model) }
                    }
                }
                testResult
                if let error = viewModel.saveError {
                    Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
            } footer: {
                Text("Passwords and sign-in tokens are stored only in your Keychain. The OBI API is unofficial and may change.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.signInMethod) {
            viewModel.passwordInput = ""
            model.credentialsDidChange()
        }
        .sheet(isPresented: $viewModel.showingOAuthLogin) {
            OAuthLoginView().environment(model)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var testResult: some View {
        switch viewModel.testState {
        case .idle: EmptyView()
        case .running: ProgressView("Testing…").controlSize(.small)
        case .success(let message): Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failure(let message): Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }
}
