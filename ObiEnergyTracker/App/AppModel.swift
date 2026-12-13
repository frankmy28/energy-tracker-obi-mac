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
    @ObservationIgnored let oauth: OAuthClient
    @ObservationIgnored private var poller: PollingService?

    private(set) var device: DeviceStatus?
    private(set) var isPolling = false
    private(set) var lastSuccess: Date?
    private(set) var lastError: String?
    private(set) var latestReading: ReadingSnapshot?
    private(set) var historyImport: HistoryImportState = .idle
    @ObservationIgnored private var historyTask: Task<Void, Never>?

    enum HistoryImportState: Equatable {
        case idle
        case running(HistoryImportProgress?)
        case finished(String)
        case failed(String)

        var isRunning: Bool { if case .running = self { true } else { false } }
    }

    init(settings: SettingsStore, container: ModelContainer, http: HTTPClient) {
        self.settings = settings
        self.container = container
        self.store = SwiftDataReadingStore(container: container)
        self.oauth = OAuthClient(http: http)
        self.auth = AuthService(
            http: http,
            configuration: { [settings] in
                try await MainActor.run { try settings.authConfiguration() }
            },
            onRefreshTokenRotated: { [settings] token in
                await MainActor.run {
                    // Ignore a late rotation after the user signed out or switched method.
                    guard settings.signInMethod == .oauth, settings.hasRefreshToken else { return }
                    do { try settings.setRefreshToken(token) } catch {
                        Log.auth.error("Could not store the new refresh token: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        )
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
            startupError = String(localized: "Could not open the database; readings are kept in memory only. (\(error.localizedDescription))")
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
            lastError = notConfiguredError.localizedDescription
            return
        }
        Task { await poller?.restart() }
    }

    private var notConfiguredError: APIError {
        settings.signInMethod == .oauth ? .signInRequired : .missingCredentials
    }

    /// Stores the refresh token from a completed OAuth sign-in and starts using it.
    func didSignIn(with tokens: OAuthTokens) throws {
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else {
            throw APIError.decoding("token response has no refresh_token")
        }
        try settings.setRefreshToken(refreshToken)
        settings.signInMethod = .oauth
        lastError = nil
        credentialsDidChange()
    }

    /// Ends the OBI session (best effort), deletes the refresh token and stops polling.
    func signOut() async throws {
        let token = try settings.refreshToken()
        try settings.setRefreshToken(nil)
        credentialsDidChange()
        if let token { await oauth.logout(refreshToken: token) }
    }

    /// Call after email, password, country or sign-in changes: drop the token and restart polling.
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
        let online = status.isOnline.map { $0 ? String(localized: "online") : String(localized: "offline") } ?? String(localized: "status unknown")
        return String(localized: "Connected. Bridge \(status.bridgeId), sensor \(status.deviceId) (\(online)).")
    }

    /// Loads readings older than the oldest stored one, back to the start of `from`'s day.
    func importHistory(from: Date) {
        guard settings.isConfigured else {
            historyImport = .failed(notConfiguredError.localizedDescription)
            return
        }
        guard historyTask == nil else { return }
        let target = Calendar.current.startOfDay(for: from)
        let before = store.oldestReading()?.timestamp ?? Date()
        guard target < before else { return }
        historyImport = .running(nil)
        let importer = HistoryImporter(source: api, sink: store)
        let onProgress: @Sendable (HistoryImportProgress) async -> Void = { [weak self] progress in
            await self?.updateHistoryProgress(progress)
        }
        historyTask = Task { [weak self] in
            do {
                let result = try await importer.importHistory(from: target, before: before, progress: onProgress)
                let day = result.reachedDate.formatted(date: .abbreviated, time: .omitted)
                self?.historyImport = .finished(result.stoppedAtEmptyHistory
                    ? String(localized: "Loaded \(result.inserted) readings. OBI has no data before about \(day).")
                    : String(localized: "Loaded \(result.inserted) readings back to \(day)."))
            } catch is CancellationError {
                self?.historyImport = .idle
            } catch {
                Log.polling.error("History import failed: \(error.localizedDescription, privacy: .public)")
                self?.historyImport = .failed(error.localizedDescription)
            }
            self?.historyTask = nil
        }
    }

    func cancelHistoryImport() {
        historyTask?.cancel()
    }

    private func updateHistoryProgress(_ progress: HistoryImportProgress) {
        if historyImport.isRunning { historyImport = .running(progress) }
    }

    var menuBarTitle: String {
        guard let kwh = latestReading?.meterReadingKwh else { return "–" }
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

    /// Whole kWh, for large values such as yearly projections.
    static func kwhWhole(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + " kWh"
    }
}
