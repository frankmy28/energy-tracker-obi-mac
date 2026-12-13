import Foundation
import Testing
@testable import ObiEnergyTracker

/// Checks the compiled German strings in the app bundle (the test host).
struct LocalizationTests {
    private func strings(_ language: String, table: String = "Localizable") throws -> [String: String] {
        let url = try #require(Bundle.main.url(forResource: table, withExtension: "strings", subdirectory: nil, localization: language))
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func placeholders(_ text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:lld|ld|d|@|lf|f)")
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { String(text[Range($0.range, in: text)!]) }
            .sorted()
    }

    @Test func everyStringHasAGermanTranslationWithMatchingPlaceholders() throws {
        let german = try strings("de")
        #expect(german.count >= 80)
        for (key, value) in german {
            #expect(!value.isEmpty, "empty German text for \(key)")
            #expect(placeholders(key) == placeholders(value), "placeholders differ for \(key)")
        }
    }

    @Test func sampleTranslations() throws {
        let german = try strings("de")
        #expect(german["Meter reading"] == "Zählerstand")
        #expect(german["Per year (projected)"] == "Pro Jahr (hochgerechnet)")
        #expect(german["Day"] == "Tag")
        #expect(german["Email or password is missing. Open Settings to enter them."] != nil)
    }

    @Test func appNameIsLocalized() throws {
        let german = try strings("de", table: "InfoPlist")
        #expect(german["CFBundleDisplayName"] == "Energy Tracker für OBI")
        #expect(german["CFBundleName"] == "Energy Tracker für OBI")
    }
}

struct AppLanguageTests {
    @Test func systemUsesPrimaryLanguageWhenSupported() {
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["de-DE", "en-US"]) == "de")
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["de"]) == "de")
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["en-GB", "de-DE"]) == "en")
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["de-AT"]) == "de")
    }

    @Test func systemFallsBackToEnglishForOtherLanguages() {
        // Only the primary language counts, even if German appears later in the list.
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["fr-FR", "de-DE"]) == "en")
        #expect(AppLanguage.system.effectiveCode(systemLanguages: ["zh-Hans-CN"]) == "en")
        #expect(AppLanguage.system.effectiveCode(systemLanguages: []) == "en")
    }

    @Test func explicitChoiceWins() {
        #expect(AppLanguage.english.effectiveCode(systemLanguages: ["de-DE"]) == "en")
        #expect(AppLanguage.german.effectiveCode(systemLanguages: ["fr-FR"]) == "de")
    }

    @Test func settingsStoreChoiceAndWriteAppleLanguagesOverride() throws {
        let suite = "LanguageSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = LanguageSettings(defaults: defaults, systemLanguages: { ["fr-FR"] })
        #expect(settings.preference == .system) // default
        #expect(settings.effectiveCode == "en")

        settings.preference = .german
        #expect(LanguageSettings(defaults: defaults, systemLanguages: { ["fr-FR"] }).preference == .german)
        #expect(defaults.stringArray(forKey: LanguageSettings.appleLanguagesKey) == ["de"])

        settings.preference = .system
        #expect(defaults.stringArray(forKey: LanguageSettings.appleLanguagesKey) == ["en"])
    }

    @Test func unknownStoredValueMeansSystem() throws {
        let suite = "LanguageSettingsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("klingon", forKey: LanguageSettings.preferenceKey)
        #expect(LanguageSettings(defaults: defaults, systemLanguages: { ["de"] }).preference == .system)
    }
}
