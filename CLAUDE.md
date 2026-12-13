# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A personal, non-commercial macOS app ("Energy Tracker for OBI", SwiftUI, macOS 14+) that polls meter
readings from the **unofficial** heyOBI backend, stores them in SwiftData, and shows a dashboard
plus a menu bar extra. UI in English and German.

Project rules set by the owner:
- Apple frameworks only (URLSession, SwiftData, Swift Charts, Security, AppKit). No third-party
  packages without asking. XcodeGen is a build-time tool only.
- The repo is public on GitHub (`origin` = `frankmy28/energy-tracker-obi-mac`, branch `main`).
  Commit and push only when asked, and keep anything private (local data, `reference/`,
  credentials) out of it.
- `reference/` holds the Home Assistant integration the API was learned from. It is git-ignored
  research material: read it, never copy code from it or ship it.
- `docs/api-notes.md` is the source of truth for endpoints, headers and JSON fields. Update it when
  you learn something new about the API.

## Commands

The `.xcodeproj` is generated from `project.yml`. After adding, removing or renaming files, or
changing build settings, edit `project.yml` and regenerate; never hand-edit `project.pbxproj`.

```bash
xcodegen generate
xcodebuild -project ObiEnergyTracker.xcodeproj -scheme ObiEnergyTracker -destination 'platform=macOS,arch=arm64' build
xcodebuild -project ObiEnergyTracker.xcodeproj -scheme ObiEnergyTracker -destination 'platform=macOS,arch=arm64' test
# One suite or one test (Swift Testing):
xcodebuild ... test -only-testing:ObiEnergyTrackerTests/JWTTests
xcodebuild ... test -only-testing:'ObiEnergyTrackerTests/JWTTests/decodesAccountIdAndExpiry()'
# Sync new UI strings into the String Catalog (then add German translations):
xcodebuild -exportLocalizations -project ObiEnergyTracker.xcodeproj -localizationPath /tmp/loc -exportLanguage de
# Regenerate the app icon PNGs:
swift tools/make_icon.swift ObiEnergyTracker/Assets.xcassets/AppIcon.appiconset
```

The build is currently warning-free (Swift 5 language mode); keep it that way.

## Architecture

**Wiring.** `AppModel` (`@MainActor @Observable`) builds the whole graph and holds UI state:
`SettingsStore` (UserDefaults + Keychain password) → `AuthService` (actor, login + JWT in memory)
→ `ObiAPIClient` (actor, implements `EnergyDataSource`) → `PollingService` (actor loop) →
`SwiftDataReadingStore` (implements `ReadingSink`). `HistoryImporter` reuses the same source/sink to
fetch older data backwards in 30-day chunks.

**Data flow per poll.** `GET /users/{userId}` gives bridge/sensor ids and current device status →
meter endpoint for the window since the newest stored reading (30-day backfill on first run) →
`SnapshotBuilder` joins `energy`/`negative_energy` records by timestamp into `ReadingSnapshot`s →
store inserts only new ones (dedup key `deviceId|epochMillis`, also `@Attribute(.unique)`).

Non-obvious points:
- **Two sign-in methods** (`SignInMethod`, `AuthConfiguration`): OAuth2 (default) and the older
  email/password login. OBI's Keycloak accepts only the Home Assistant client and its redirect URI
  (`OAuthConfig`), so `OAuthLoginView` loads the login page in a `WKWebView` and cancels the
  navigation to that redirect to read the code. Only the refresh token is stored (Keychain); store
  the rotated one after each refresh (`onRefreshTokenRotated`). `invalid_grant` → `APIError.signInRequired`.
- **Login User-Agent:** the password login endpoint returns 404 unless the User-Agent is the heyOBI app's
  (`ObiEndpoints.loginUserAgent`); the owner approved that for login only. Data calls send the
  honest `ObiEndpoints.userAgent`. Don't unify them.
- **Units:** the API returns cumulative **Wh**; everything stored and shown is kWh.
- **Device status** (battery, online, signal) only exists for "now", so it is attached to the newest
  reading of a poll only; historical readings leave it nil.
- **Store on the main context:** the store runs on `container.mainContext` so `@Query` views refresh
  immediately. A background `ModelActor` was avoided on purpose.
- **Re-auth:** `ObiAPIClient.authorizedData` retries once after 401/403 by invalidating the token;
  `AuthService` also re-logs in shortly before JWT `exp`. `Retry`/`BackoffPolicy` handle transient
  errors; the polling loop never throws.
- **Views stay thin:** range and summary logic lives in `DashboardViewModel`, `DateRangeCalculator`
  (Start date + Day / 7 Days / Month / Custom, whole days, half-open intervals) and `RangeSummary`,
  all pure and unit-tested.

**Testability seams:** `HTTPClient`, `EnergyDataSource`, `ReadingSink`, `SecretStore` and injectable
`Sleeper`/`now` closures. Mocks are in `ObiEnergyTrackerTests/TestSupport.swift`. Tests never hit
the network.

## Gotchas

- **Names:** the product name is "Energy Tracker for OBI" (`Energy Tracker for OBI.app`), but the
  Swift module is `ObiEnergyTracker` (`@testable import ObiEnergyTracker`), and the bundle id
  `local.personal.ObiEnergyTracker` must not change (it keys the sandbox container, stored data and
  Keychain item). `TEST_HOST` in `project.yml` hard-codes the product name; update both together.
- **Tests run hosted in the app.** `AppModel.isRunningTests` keeps the test host from polling, using
  the on-disk store, or doing the language relaunch.
- **Localisation:** string literals in SwiftUI views are localized automatically. Strings built in
  code must use `String(localized:)`, and view parameters that take plain `String` titles are not
  translated (use `LocalizedStringKey`/`LocalizedStringResource`). Every key in
  `Localizable.xcstrings` needs a German entry; `LocalizationTests` checks this, including matching
  `%@`/`%lld` placeholders. The app name is localized in `InfoPlist.xcstrings`.
- **Language picker:** macOS chooses the localisation at launch. `LanguageSettings` writes an
  `AppleLanguages` override and relaunches the app if the running language is wrong
  (`-languageRelaunch` guards against loops). "System" means the Mac's *primary* language if it is
  en/de, else English.
- **Icon not showing** in the Dock/Finder after an icon change is a LaunchServices cache issue,
  not a build issue: `lsregister -f "<app>"`, then `killall Dock`.
