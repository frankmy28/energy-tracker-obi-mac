import Foundation

struct PollResult: Sendable, Equatable {
    let device: DeviceStatus
    let fetched: Int
    let inserted: Int
    let finishedAt: Date
}

enum PollEvent: Sendable {
    case started(Date)
    case succeeded(PollResult)
    case failed(message: String, at: Date)
}

/// Polls the backend every `interval` seconds (minimum 60) and stores new readings.
/// Errors are caught and reported; the loop only ends when `stop()` cancels it.
actor PollingService {
    /// First run (empty store) backfills this far back, matching the reference integration.
    static let backfillWindow: TimeInterval = 30 * 24 * 3600
    /// Shortest window requested; the sensor uploads about every 5 minutes.
    static let minimumWindow: TimeInterval = 15 * 60
    /// Re-request a little before the newest stored reading so late uploads are not missed.
    static let overlap: TimeInterval = 5 * 60

    private let source: EnergyDataSource
    private let sink: ReadingSink
    private let interval: @Sendable () async -> TimeInterval
    private let backoff: BackoffPolicy
    private let sleep: Sleeper
    private let now: @Sendable () -> Date
    private let onEvent: @Sendable (PollEvent) async -> Void

    private var loopTask: Task<Void, Never>?

    init(
        source: EnergyDataSource,
        sink: ReadingSink,
        interval: @escaping @Sendable () async -> TimeInterval,
        backoff: BackoffPolicy = BackoffPolicy(),
        sleep: @escaping Sleeper = Retry.taskSleep,
        now: @escaping @Sendable () -> Date = { Date() },
        onEvent: @escaping @Sendable (PollEvent) async -> Void = { _ in }
    ) {
        self.source = source
        self.sink = sink
        self.interval = interval
        self.backoff = backoff
        self.sleep = sleep
        self.now = now
        self.onEvent = onEvent
    }

    var isRunning: Bool { loopTask != nil }

    func start() {
        guard loopTask == nil else { return }
        Log.polling.info("Polling started")
        loopTask = Task { [weak self] in await self?.runLoop() }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    /// Cancels any wait and polls immediately.
    func restart() {
        stop()
        start()
    }

    private func runLoop() async {
        while !Task.isCancelled {
            await pollWithRetry()
            let seconds = max(SettingsStore.minimumPollInterval, await interval())
            do { try await sleep(seconds) } catch { break } // cancelled
        }
        Log.polling.info("Polling stopped")
    }

    /// One poll including retries; never throws.
    @discardableResult
    func pollWithRetry() async -> PollResult? {
        await onEvent(.started(now()))
        do {
            let result = try await Retry.run(
                policy: backoff,
                sleep: sleep,
                onRetry: { attempt, delay, error in
                    Log.polling.notice("Poll attempt \(attempt, privacy: .public) failed (\(error.localizedDescription, privacy: .public)); retrying in \(delay, format: .fixed(precision: 1), privacy: .public)s")
                },
                operation: { try await pollOnce() }
            )
            await onEvent(.succeeded(result))
            return result
        } catch is CancellationError {
            return nil
        } catch {
            if Task.isCancelled { return nil }
            Log.polling.error("Poll failed: \(error.localizedDescription, privacy: .public)")
            await onEvent(.failed(message: error.localizedDescription, at: now()))
            return nil
        }
    }

    func pollOnce() async throws -> PollResult {
        let device = try await source.fetchDeviceStatus()
        let latest = await sink.latestTimestamp(deviceId: device.deviceId)
        let window = Self.meterWindow(latest: latest, now: now())
        let records = try await source.fetchMeterRecords(
            bridgeId: device.bridgeId, deviceId: device.deviceId, start: window.start, minutes: window.minutes
        )
        let snapshots = SnapshotBuilder.build(records: records, device: device)
        let inserted = try await sink.insert(snapshots)
        Log.polling.info("Poll ok: \(records.count, privacy: .public) records, \(inserted, privacy: .public) new readings")
        return PollResult(device: device, fetched: snapshots.count, inserted: inserted, finishedAt: now())
    }

    /// Request window: from just before the newest stored reading (or 30 days back on first run) until now.
    static func meterWindow(latest: Date?, now: Date) -> (start: Date, minutes: Int) {
        let earliest = now.addingTimeInterval(-backfillWindow)
        let latestAllowed = now.addingTimeInterval(-minimumWindow)
        var start = latest.map { $0.addingTimeInterval(-overlap) } ?? earliest
        start = min(max(start, earliest), latestAllowed)
        let minutes = Int((now.timeIntervalSince(start) / 60).rounded(.up))
        return (start, minutes)
    }
}
