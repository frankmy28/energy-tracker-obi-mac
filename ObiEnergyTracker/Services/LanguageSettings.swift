import AppKit
import Foundation

/// The UI language the user picked in Settings.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case german = "de"

    static let supported = ["en", "de"]
    static let fallback = "en"

    var id: String { rawValue }

    /// The language code the UI should use. For `.system`, the Mac's primary language if the app
    /// supports it, otherwise English.
    func effectiveCode(systemLanguages: [String]) -> String {
        switch self {
        case .english, .german:
            return rawValue
        case .system:
            guard let primary = systemLanguages.first else { return Self.fallback }
            let code = Locale(identifier: primary).language.languageCode?.identifier ?? primary
            return Self.supported.contains(code) ? code : Self.fallback
        }
    }

    /// Names are shown in their own language, as macOS does.
    var displayName: String {
        switch self {
        case .system: String(localized: "System")
        case .english: "English"
        case .german: "Deutsch"
        }
    }
}

/// Stores the language choice and makes macOS load that localisation.
///
/// macOS picks an app's localisation when the app starts, from the `AppleLanguages` default. The
/// choice is written there, so it applies from the next launch; `relaunchIfNeeded` restarts the
/// app once when the running language does not match.
struct LanguageSettings {
    static let preferenceKey = "app.language"
    static let appleLanguagesKey = "AppleLanguages"
    /// Passed on a language relaunch so a failed switch can never cause a restart loop.
    static let relaunchArgument = "-languageRelaunch"

    let defaults: UserDefaults
    /// The Mac's preferred languages, read from the global domain so the app's own override
    /// does not hide them.
    let systemLanguages: () -> [String]

    init(defaults: UserDefaults = .standard, systemLanguages: @escaping () -> [String] = LanguageSettings.globalPreferredLanguages) {
        self.defaults = defaults
        self.systemLanguages = systemLanguages
    }

    var preference: AppLanguage {
        get { defaults.string(forKey: Self.preferenceKey).flatMap(AppLanguage.init(rawValue:)) ?? .system }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.preferenceKey)
            applyOverride()
        }
    }

    var effectiveCode: String { preference.effectiveCode(systemLanguages: systemLanguages()) }

    /// Writes `AppleLanguages = [effectiveCode]` into the app's own defaults.
    func applyOverride() {
        defaults.set([effectiveCode], forKey: Self.appleLanguagesKey)
    }

    static func globalPreferredLanguages() -> [String] {
        let value = CFPreferencesCopyValue(
            "AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        )
        return (value as? [String]) ?? Locale.preferredLanguages
    }

    /// The localisation the running app actually loaded.
    static var activeCode: String {
        Bundle.main.preferredLocalizations.first ?? AppLanguage.fallback
    }

    /// Call once at launch: stores the override and, if the running language differs from the
    /// wanted one, restarts the app in the right language. Returns true if a relaunch started.
    @MainActor
    @discardableResult
    func applyAtLaunch() -> Bool {
        applyOverride()
        let wanted = effectiveCode
        Log.ui.info("UI language: running \(Self.activeCode, privacy: .public), wanted \(wanted, privacy: .public)")
        guard Self.activeCode != wanted,
              !ProcessInfo.processInfo.arguments.contains(Self.relaunchArgument) else { return false }
        Log.ui.info("UI language is \(Self.activeCode, privacy: .public), wanted \(wanted, privacy: .public); relaunching")
        Self.relaunch(language: wanted)
        return true
    }

    /// Starts a new instance of the app in `language` and quits this one.
    @MainActor
    static func relaunch(language: String) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["-AppleLanguages", "(\(language))", relaunchArgument]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                Log.ui.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
