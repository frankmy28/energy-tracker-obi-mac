import Foundation
import Testing
@testable import ObiEnergyTracker

struct PollingServiceTests {
    let now = date("2026-12-13T20:00:00Z")

    @Test func windowBackfills30DaysOnFirstRun() {
        let window = PollingService.meterWindow(latest: nil, now: now)
        #expect(window.start == now.addingTimeInterval(-30 * 24 * 3600))
        #expect(window.minutes == 30 * 24 * 60)
    }

    @Test func windowStartsJustBeforeNewestReadingButAtLeast15Minutes() {
        let recent = PollingService.meterWindow(latest: now.addingTimeInterval(-60), now: now)
        #expect(recent.minutes == 15)
        let older = PollingService.meterWindow(latest: now.addingTimeInterval(-3600), now: now)
        #expect(older.minutes == 65)
        let ancient = PollingService.meterWindow(latest: now.addingTimeInterval(-90 * 24 * 3600), now: now)
        #expect(ancient.minutes == 30 * 24 * 60)
    }

    @Test func pollStoresOnlyNewReadings() async throws {
        let source = MockSource()
        source.records = [
            record(MeterRecord.energy, 1_000_000, "2026-12-13T19:50:00Z"),
            record(MeterRecord.energy, 1_000_100, "2026-12-13T19:55:00Z"),
        ]
        let sink = MockSink()
        let service = PollingService(source: source, sink: sink, interval: { 300 }, sleep: { _ in }, now: { self.now })

        let first = try await service.pollOnce()
        #expect(first.inserted == 2)
        let second = try await service.pollOnce()
        #expect(second.inserted == 0)
        #expect(await sink.stored.count == 2)
        #expect(source.meterCalls.last?.minutes == 15)
    }

    @Test func pollWithRetryRecoversFromTransientErrorsAndNeverThrows() async {
        let source = MockSource()
        source.records = [record(MeterRecord.energy, 1, "2026-12-13T19:55:00Z")]
        source.failures = [URLError(.timedOut), APIError.http(status: 502)]
        let recorder = SleepRecorder()
        let service = PollingService(
            source: source, sink: MockSink(), interval: { 300 },
            backoff: BackoffPolicy(initialDelay: 1, multiplier: 2, maxDelay: 10, maxAttempts: 4, jitter: 0),
            sleep: { await recorder.record($0) }, now: { self.now }
        )
        let result = await service.pollWithRetry()
        #expect(result?.inserted == 1)
        #expect(await recorder.delays.count == 2)

        source.failures = [APIError.invalidCredentials]
        #expect(await service.pollWithRetry() == nil) // reported, not thrown
    }
}
