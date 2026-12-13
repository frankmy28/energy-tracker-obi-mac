# OBI Energy Tracker for macOS

A personal, non-commercial macOS app (SwiftUI, macOS 14+) that polls meter readings from the
OBI Energy Tracker cloud (heyOBI backend), stores them locally with SwiftData, and shows them in a
dashboard and in the menu bar.

> ⚠️ **Unofficial API.** OBI does not document or support this API. The endpoints were reverse
> engineered by the community (see `docs/api-notes.md`) and may change or stop working at any time.
> OBI's OAuth2 login only accepts the client registered for Home Assistant, so this app signs in with
> that client id and Home Assistant's redirect address (see *Sign-in* below). OBI could block this, or
> switch off the older email/password login, without notice. Use at your own risk, for personal use only.

## Features

- **Settings** (⌘,): sign-in method, poll interval (default 300 s, min 60 s), language.
  **Test connection** saves, signs in and reads your bridge/sensor.
- **Sign-in**, two methods:
  - **OBI login (OAuth2)**, the default: OBI's own login page opens in a sheet (Authorization Code +
    PKCE against `auth.obi.com`). Only the resulting refresh token is kept, in the Keychain; the app
    never sees your password. Keycloak accepts only Home Assistant's redirect address
    (`https://my.home-assistant.io/redirect/oauth`), so the sheet intercepts that redirect and never
    loads it. **Sign out** ends the OBI session and deletes the token.
  - **Email and password**, the older login: email, password (Keychain only) and country
    (default `DE`). Installs that already used it keep it until you switch.
- **Polling** every interval with exponential backoff on network errors. The first run backfills
  30 days; later runs fetch only the gap since the newest stored reading. Readings are deduplicated
  by device and timestamp.
- **Dashboard**: status card (latest reading, feed-in, online state, battery, signal, time since
  last record), range controls (Start date, then Day / 7 Days / Month / Custom; Custom shows an
  End date of at least Start + 1 day; ranges cover whole days), a "Selected range" card (start/end
  reading, consumed, per day, projected per year), a Swift Charts line chart, a daily consumption
  list (last − first reading per local day), and **Export CSV**. A Start date older than the
  stored data offers **Load older data from OBI**, which fetches history backwards in 30-day chunks.
- **Menu bar**: latest meter reading, online status, Open Dashboard, Refresh Now, Settings, Quit.

Battery, online state and signal are only reported by the API for "now", so they are stored on the
newest reading of each poll; backfilled readings leave them empty.

## Open the project

```bash
open ObiEnergyTracker.xcodeproj
```

The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(a build-time tool only; the app uses Apple frameworks exclusively). After changing `project.yml`
or adding files, regenerate it:

```bash
xcodegen generate
```

Signing is set to "Sign to Run Locally". To avoid repeated Keychain prompts after rebuilds, pick
your own team under *Signing & Capabilities*.

## First run

1. Select the **ObiEnergyTracker** scheme and **My Mac**, then press **⌘R**.
2. Open **Settings** (⌘, or from the menu bar bolt icon).
3. Leave **Sign-in method** on **OBI login (OAuth2)**, click **Sign in with OBI…** and log in on
   OBI's page. (Or choose **Email and password** and enter your heyOBI login.)
4. Click **Test connection**. On success polling starts immediately.

Data lives in the app's sandbox container
(`~/Library/Containers/local.personal.ObiEnergyTracker/Data/Library/Application Support/`).
Logs are in Console.app under subsystem `local.personal.ObiEnergyTracker`; passwords and tokens are
never logged.

## Run the tests

In Xcode press **⌘U**, or from the terminal:

```bash
xcodebuild -project ObiEnergyTracker.xcodeproj -scheme ObiEnergyTracker -destination 'platform=macOS,arch=arm64' test
```

The tests use Swift Testing and a mocked `HTTPClient`; they never contact the real API. They cover
JWT decoding, deduplication, daily consumption, retry/backoff, CSV export, the API client (login,
bridge discovery, re-login on 401 and on token expiry) and the polling window.

## Localisation

The UI is available in English and German. All UI text lives in the String Catalog
`ObiEnergyTracker/Localizable.xcstrings` (the app name in `InfoPlist.xcstrings`). Building in
Xcode adds new strings to the catalog automatically; translate them in Xcode's catalog editor.
To try the German UI without changing the system language, add `-AppleLanguages (de)` under
*Edit Scheme… → Run → Arguments*.

## App icon

The icon is drawn in code by `tools/make_icon.swift`. To change it, edit the script and regenerate
the PNGs in the asset catalog:

```bash
swift tools/make_icon.swift ObiEnergyTracker/Assets.xcassets/AppIcon.appiconset
```

## Project layout

```
ObiEnergyTracker/
  App/          App entry, AppModel (wiring + UI state), logging
  Networking/   HTTPClient protocol, endpoints, AuthService, ObiAPIClient, JSON parsing, JWT
  Services/     PollingService, backoff/retry, Keychain, settings
  Persistence/  SwiftData Reading model and store
  Domain/       Snapshots + dedup, daily consumption, CSV export
  ViewModels/   Dashboard and settings logic
  Views/        SwiftUI views, NSSavePanel export
ObiEnergyTrackerTests/
docs/api-notes.md   API findings
```

## License and credits

API knowledge comes from
[mla157/hacs-obienergytracker-integration](https://github.com/mla157/hacs-obienergytracker-integration)
(MIT). Its code is not included; the needed calls were re-implemented in Swift. Keep this project
personal and non-commercial.
