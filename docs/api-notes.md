# OBI Energy Tracker (heyOBI) API notes

Source: `reference/hacs-obienergytracker-integration` at commit `29cb3cf` (v1.8.0, 2026-12-11),
files `bruno/**` and `custom_components/obi_energy_tracker/{api,coordinator,sensor,const,oauth2,session}.py`.

> **Unofficial API.** Endpoints were captured from app traffic and may change at any time.

## Differences from the original brief

| Brief said | The repo shows |
|---|---|
| License is PolyForm Noncommercial | `LICENSE` is **MIT** (2026, mla157). The project stays personal and non-commercial anyway. |
| Log in with email/password | The **current integration uses OAuth2 Authorization Code + PKCE** against Keycloak (`auth.obi.com`). Email/password login exists **only in the Bruno collection**, and the integration migrates old password-based setups to OAuth2. |
| Battery/online/etc. come from meter data | They come from the **user/bridge** endpoint (`GET /users/{userId}`), not the meter endpoint. |
| Meter reading in kWh | The API returns **Wh** (cumulative since installation). Divide by 1000 for kWh. |

## Base URLs

| Name | URL |
|---|---|
| `authBaseUrl` (legacy password login) | `https://www.obi.de/regi/auth/api/public` |
| `energyBaseUrl` (all data calls) | `https://energy-tracking-backend.prod-eks.dbs.obi.solutions` |
| Keycloak OIDC (current integration) | `https://auth.obi.com/auth/realms/energy-tracker-clients/protocol/openid-connect` (`/auth`, `/token`, `/logout`) |
| Live mode (not needed) | `https://api.obi.com/energytracker/api`, `wss://api.obi.com/energytracker/api-livemode/retrieving` |

## 1. Login (Bruno `Login.bru`, password-based)

`POST {authBaseUrl}/login`

Headers:
```
Content-Type: application/json
Accept-Encoding: gzip
Connection: Keep-Alive
x-app-type: b2c
x-obi-locale: de-DE
User-Agent: heyOBI APP / Android Phone 30
```
Body:
```json
{ "email": "<email>", "password": "<password>", "country": "DE" }
```
Response: JSON with field **`token`** (a JWT).

**User-Agent matters (verified 2026-12-13 with a fake account):** with
`User-Agent: heyOBI APP / Android Phone 30` the endpoint answers 401 for bad credentials; with any
other value tried (`ObiEnergyTrackerMac/1.0 …`, `HomeAssistant-ObiEnergyTracker-Integration`) it
answers **404**, over HTTP/2 and HTTP/1.1, with or without ALPN. The app therefore sends the heyOBI
value on the login request only; all data requests use `ObiEnergyTrackerMac/1.0 (personal, non-commercial)`.

`userId` = JWT payload (2nd dot-separated segment, Base64URL, pad with `=`) → JSON → **`accountId`**.
The Python code falls back to **`sub`** if `accountId` is missing.

Token use: `Authorization: Bearer <token>` on every energy-backend call. The token expiry is the
standard JWT `exp` claim (seconds since epoch); the repo does not document lifetime.

Note from `session.py`: the `www.obi.de` CDN returned **404** to TLS handshakes that offer ALPN
`http/1.1` only; with no ALPN it reached the login handler (401 on bad creds). URLSession offers
`h2` + `http/1.1`, which the comment says the server accepts (it selects h2).

### OAuth2 alternative (current integration)
Authorization Code + PKCE, `client_id=home-assistant-user`, scopes `openid email profile offline_access`.
That client id is registered for Home Assistant's redirect URIs, so a Mac app cannot reuse it as-is.

## 2. Get bridge info → `bridgeId`, `deviceId`, device status

`GET {energyBaseUrl}/users/{userId}`

Headers:
```
Accept: application/vnd.obi.companion.energy-tracking.user.v1+json
Accept-Encoding: gzip
Authorization: Bearer <token>
User-Agent: HomeAssistant-ObiEnergyTracker-Integration   (Bruno: app_client)
Connection: Keep-Alive
```
Response (fields used):
- `bridges[]` (array) — or legacy `bridge` (single object). Take the first bridge.
  - `bridgeId` = `bridges[0].id`
  - `bridges[0].firmwareVersion`, `bridges[0].hardwareVersion`
  - `bridges[0].sensors[]` → `deviceId` = `sensors[0].id` (first linked sensor)
  - per sensor: `batteryLevel`, `isOnline`, `connectionStrength`, `lastRecordReceivedAt` (ISO‑8601, `Z`),
    `firmwareVersion`, `hardwareVersion`, `otaStatus`, `otaProgress`, `uploadInterval`

## 3. Get meter data (cumulative meter reading)

`GET {energyBaseUrl}/historical-data/{bridgeId}/{deviceId}/meter`

Query:
- `duration` = ISO‑8601 interval `<startUTC>/PT<minutes>M`, start formatted `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`.
  Integration uses a 15‑minute window ending now (`…/PT15M`); for history it uses 30 days (`PT43200M`).
- `measures` = `energy,negative_energy` (Bruno: `energy` only)

Headers: same as above but `Accept: application/vnd.obi.companion.energy-tracking.historical-record.v1+json`.

Response: a **list of records** (or a single object in older shapes). Each record:
- `measure`: `"energy"` (grid consumption, Wh) or `"negative_energy"` (feed-in, Wh)
- `value`: number, cumulative Wh
- `time` (fallback `recordedAt`): ISO‑8601 timestamp
- Legacy shape: record without `measure`, with `energy` or `value` key.

Older history: the app requests past windows of at most 30 days each
(`<start>/PT43200M`), walking backwards, and stops after 3 empty windows in a row. The repo only
ever requests windows ending "now", so how far back OBI keeps data is not documented.

## 4. Get hourly data

`GET {energyBaseUrl}/historical-data/{bridgeId}/{deviceId}/hourly`

Query: `duration=<start>/PT<hours>H` (Bruno: start = today 23:00 UTC, `PT168H`), `measures=energy,negative_energy`.
Headers: same as meter data. Response shape is not documented beyond "hourly energy values";
the integration itself does not call this endpoint.

## Errors / re-auth
Non-200 responses are treated as failure. The repo does not special-case 401/403; we re-login on those.
