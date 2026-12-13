import Foundation
import Observation
import SwiftData

/// Wires settings, auth, API, polling and storage together and exposes UI state.
@MainActor
@Observable
final class AppModel {
    let settings: SettingsStore
    @ObservationIgnored let container: ModelContainer
    @ObservationIgnored let store: SwiftDataReadingStore
    @ObservationIgnored private let auth: AuthService
    @ObservationIgnored private let api: ObiAPIClient
    @ObservationIgnored private var poller: PollingService?

    private(set) var device: DeviceStatus?
    private(set) var isPolling = false
    private(set) var lastSuccess: Date?
    private(set) var lastError: String?
    private(set) var latestReading: ReadingSnapshot?

    init(settings: SettingsStore, container: ModelContainer, http: HTTPClient) {
        self.settings = settings
        self.container = container
        self.store = SwiftDataReadingStore(container: container)
        self.auth = AuthService(http: http, credentials: { [settings] in
            try await MainActor.run { try settings.credentials() }
        })
        self.api = ObiAPIClient(http: http, auth: auth)
        self.poller = PollingService(
            source: api,
            sink: store,
            interval: { [settings] in await MainActor.run { settings.pollInterval } },
            onEvent: { [weak self] event in await self?.handle(event) }
        )
        refreshLatestReading()
    }

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static func live() -> AppModel {
        let settings = SettingsStore(secrets: KeychainStore(service: "local.personal.ObiEnergyTracker"))
        let container: ModelContainer
        var startupError: String?
        do {
            container = try SwiftDataReadingStore.makeContainer(inMemory: isRunningTests)
        } catch {
            Log.store.error("Could not open the database: \(error.localizedDescription, privacy: .public)")
            startupError = "Could not open the database; readings are kept in memory only. (\(error.localizedDescription))"
            // An in-memory container for a single plain model cannot reasonably fail.
            container = try! SwiftDataReadingStore.makeContainer(inMemory: true)
        }
        let model = AppModel(settings: settings, container: container, http: URLSessionHTTPClient())
        model.lastError = startupError
        return model
    }

    /// Starts polling if credentials are configured (and we are not under unit tests).
    func start() {
        guard !Self.isRunningTests, settings.isConfigured else { return }
        Task { await poller?.start() }
    }

    func refreshNow() {
        guard settings.isConfigured else {
            lastError = APIError.missingCredentials.localizedDescription
            return
        }
        Task { await poller?.restart() }
    }

    /// Call after email, password or country change: drop the token and restart polling.
    func credentialsDidChange() {
        Task {
            await auth.invalidate()
            if settings.isConfigured { await poller?.restart() } else { await poller?.stop() }
        }
    }

    /// Logs in and reads the bridge info. Returns a human-readable summary.
    func testConnection() async throws -> String {
        await auth.invalidate()
        try await auth.login()
        let status = try await api.fetchDeviceStatus()
        device = status
        let online = status.isOnline.map { $0 ? "online" : "offline" } ?? "status unknown"
        return "Connected. Bridge \(status.bridgeId), sensor \(status.deviceId) (\(online))."
    }

    var menuBarTitle: String {
        guard let kwh = latestReading?.meterReadingKwh else { return "OBI" }
        return Formatters.kwh(kwh)
    }

    private func handle(_ event: PollEvent) {
        switch event {
        case .started:
            isPolling = true
        case .succeeded(let result):
            isPolling = false
            device = result.device
            lastSuccess = result.finishedAt
            lastError = nil
            refreshLatestReading()
        case .failed(let message, _):
            isPolling = false
            lastError = message
        }
    }

    private func refreshLatestReading() {
        latestReading = store.latestReading().map {
            ReadingSnapshot(
                timestamp: $0.timestamp, deviceId: $0.deviceId, meterReadingKwh: $0.meterReadingKwh,
                feedInKwh: $0.feedInKwh, batteryLevel: $0.batteryLevel, isOnline: $0.isOnline,
                connectionStrength: $0.connectionStrength, rawJSON: ""
            )
        }
    }
}

enum Formatters {
    static func kwh(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2))) + " kWh"
    }
}
