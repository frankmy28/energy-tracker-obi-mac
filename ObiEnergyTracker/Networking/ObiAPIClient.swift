import Foundation

/// What the polling service needs from the backend. Mocked in tests.
protocol EnergyDataSource: Sendable {
    func fetchDeviceStatus() async throws -> DeviceStatus
    func fetchMeterRecords(bridgeId: String, deviceId: String, start: Date, minutes: Int) async throws -> [MeterRecord]
}

actor ObiAPIClient: EnergyDataSource {
    private let http: HTTPClient
    private let auth: AuthService

    init(http: HTTPClient, auth: AuthService) {
        self.http = http
        self.auth = auth
    }

    func fetchDeviceStatus() async throws -> DeviceStatus {
        let data = try await authorizedData { session in
            ObiEndpoints.user(userId: session.userId, token: session.token)
        }
        return try ObiParser.deviceStatus(from: data)
    }

    func fetchMeterRecords(bridgeId: String, deviceId: String, start: Date, minutes: Int) async throws -> [MeterRecord] {
        let data = try await authorizedData { session in
            ObiEndpoints.meter(bridgeId: bridgeId, deviceId: deviceId, start: start, minutes: minutes, token: session.token)
        }
        return try ObiParser.meterRecords(from: data)
    }

    /// Sends a request with the current token; on 401/403 logs in again and retries once.
    private func authorizedData(_ makeRequest: (AuthSession) -> URLRequest) async throws -> Data {
        for attempt in 0..<2 {
            let session = try await auth.validSession()
            let request = makeRequest(session)
            let (data, response) = try await http.data(for: request)
            let path = request.url?.path ?? "?"
            switch response.statusCode {
            case 200..<300:
                return data
            case 401 where attempt == 0, 403 where attempt == 0:
                Log.api.notice("HTTP \(response.statusCode, privacy: .public) for \(path, privacy: .private); logging in again")
                await auth.invalidate()
            default:
                Log.api.error("HTTP \(response.statusCode, privacy: .public) for \(path, privacy: .private)")
                throw APIError.http(status: response.statusCode)
            }
        }
        throw APIError.invalidCredentials
    }
}
