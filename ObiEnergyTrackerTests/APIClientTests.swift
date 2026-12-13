import Foundation
import Testing
@testable import ObiEnergyTracker

/// End-to-end client tests against a scripted mock: login, bridge discovery, meter parsing, re-login.
struct APIClientTests {
    static let userJSON = Data("""
    {"bridges":[{"id":"bridge-9","firmwareVersion":"1.2","sensors":[
      {"id":"sensor-7","batteryLevel":91,"isOnline":true,"connectionStrength":-55,
       "lastRecordReceivedAt":"2026-12-13T19:40:00.000Z","uploadInterval":300}]}]}
    """.utf8)

    static let meterJSON = Data("""
    [{"measure":"energy","value":1500000,"time":"2026-12-13T19:35:00.000Z"},
     {"measure":"negative_energy","value":2500,"time":"2026-12-13T19:35:00.000Z"},
     {"measure":"energy","value":1500100,"time":"2026-12-13T19:40:00Z"},
     {"measure":"energy","time":"2026-12-13T19:45:00Z"}]
    """.utf8)

    private func loginBody(accountId: String = "acc-1", exp: TimeInterval = Date().timeIntervalSince1970 + 3600) -> Data {
        try! JSONSerialization.data(withJSONObject: ["token": TestJWT.make(["accountId": accountId, "exp": exp])])
    }

    private func makeClient(_ http: MockHTTPClient, password: String = "secret") -> (AuthService, ObiAPIClient) {
        let auth = AuthService(http: http, configuration: { .password(Credentials(email: "me@example.com", password: password, country: "DE")) })
        return (auth, ObiAPIClient(http: http, auth: auth))
    }

    @Test func loginRequestMatchesAPINotes() async throws {
        let http = MockHTTPClient { _ in (200, self.loginBody()) }
        let (auth, _) = makeClient(http)
        let session = try await auth.login()
        #expect(session.userId == "acc-1")

        let request = try #require(http.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://www.obi.de/regi/auth/api/public/login")
        #expect(request.value(forHTTPHeaderField: "x-app-type") == "b2c")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == ObiEndpoints.loginUserAgent)
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: String]
        #expect(body == ["email": "me@example.com", "password": "secret", "country": "DE"])
    }

    @Test func discoversBridgeAndParsesMeterRecords() async throws {
        let http = MockHTTPClient { request in
            switch request.url!.path {
            case "/regi/auth/api/public/login": (200, self.loginBody())
            case "/users/acc-1": (200, Self.userJSON)
            case "/historical-data/bridge-9/sensor-7/meter": (200, Self.meterJSON)
            default: (404, Data())
            }
        }
        let (_, client) = makeClient(http)
        let device = try await client.fetchDeviceStatus()
        #expect(device.bridgeId == "bridge-9")
        #expect(device.deviceId == "sensor-7")
        #expect(device.batteryLevel == 91)
        #expect(device.isOnline == true)
        #expect(device.connectionStrength == "-55")
        #expect(device.lastRecordReceivedAt == date("2026-12-13T19:40:00Z"))

        let start = date("2026-12-13T19:30:00Z")
        let records = try await client.fetchMeterRecords(bridgeId: device.bridgeId, deviceId: device.deviceId, start: start, minutes: 15)
        #expect(records.count == 3) // record without value is skipped
        #expect(records.filter { $0.measure == MeterRecord.negativeEnergy }.map(\.valueWh) == [2500])

        let meterRequest = try #require(http.requests.last)
        let query = URLComponents(url: meterRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(query.first { $0.name == "duration" }?.value == "2026-12-13T19:30:00.000Z/PT15M")
        #expect(query.first { $0.name == "measures" }?.value == "energy,negative_energy")
        #expect(meterRequest.value(forHTTPHeaderField: "Accept") == ObiEndpoints.Accept.historicalRecord)
        #expect(meterRequest.value(forHTTPHeaderField: "User-Agent") == ObiEndpoints.userAgent)
        #expect(meterRequest.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
        #expect(http.requests.filter { $0.httpMethod == "POST" }.count == 1) // token reused
    }

    @Test func reLoginsOnceAfter401() async throws {
        var userCalls = 0
        let http = MockHTTPClient { request in
            if request.httpMethod == "POST" { return (200, self.loginBody()) }
            userCalls += 1
            return userCalls == 1 ? (401, Data()) : (200, Self.userJSON)
        }
        let (_, client) = makeClient(http)
        _ = try await client.fetchDeviceStatus()
        #expect(http.requests.filter { $0.httpMethod == "POST" }.count == 2)
        #expect(userCalls == 2)
    }

    @Test func reLoginsWhenTokenExpired() async throws {
        let http = MockHTTPClient { request in
            if request.httpMethod == "POST" { return (200, self.loginBody(exp: Date().timeIntervalSince1970 + 30)) } // inside leeway
            return (200, Self.userJSON)
        }
        let (_, client) = makeClient(http)
        _ = try await client.fetchDeviceStatus()
        _ = try await client.fetchDeviceStatus()
        #expect(http.requests.filter { $0.httpMethod == "POST" }.count == 2)
    }

    @Test func badCredentialsAndMissingPassword() async {
        let http = MockHTTPClient { _ in (401, Data()) }
        await #expect(throws: APIError.invalidCredentials) { try await makeClient(http).0.login() }
        await #expect(throws: APIError.missingCredentials) { try await makeClient(http, password: "").0.login() }
    }

    @Test func legacyMeterShapesAreAccepted() throws {
        let single = try ObiParser.meterRecords(from: Data(#"{"energy":1000,"recordedAt":"2026-12-13T19:40:00Z"}"#.utf8))
        #expect(single.count == 1)
        #expect(single[0].measure == MeterRecord.energy)
        #expect(single[0].valueWh == 1000)
        #expect(throws: APIError.noSensor) { try ObiParser.deviceStatus(from: Data(#"{"bridge":{"id":"b","sensors":[]}}"#.utf8)) }
        #expect(throws: APIError.noBridge) { try ObiParser.deviceStatus(from: Data(#"{"bridges":[]}"#.utf8)) }
    }
}
