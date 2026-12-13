import Foundation
import Testing
@testable import ObiEnergyTracker

struct HistoryImporterTests {
    let day: TimeInterval = 24 * 3600
    let before = date("2026-11-13T20:00:00Z")

    /// One reading per day between `firstDay` and `before`, returned only for the window asked for.
    private func source(dataFrom firstDay: Date) -> MockSource {
        let source = MockSource()
        source.meterHandler = { start, minutes in
            let end = start.addingTimeInterval(Double(minutes) * 60)
            var records: [MeterRecord] = []
            var t = max(start, firstDay)
            while t < end && t < self.before {
                records.append(MeterRecord(measure: MeterRecord.energy, valueWh: t.timeIntervalSince1970, time: t, rawJSON: "{}"))
                t += self.day
            }
            return records
        }
        return source
    }

    @Test func walksBackwardsInThirtyDayChunksToTheTarget() async throws {
        let target = before.addingTimeInterval(-75 * day)
        let source = source(dataFrom: .distantPast)
        let sink = MockSink()
        let importer = HistoryImporter(source: source, sink: sink, sleep: { _ in })

        let result = try await importer.importHistory(from: target, before: before)

        #expect(source.meterCalls.map(\.start) == [before - 30 * day, before - 60 * day, target])
        #expect(source.meterCalls.map(\.minutes) == [30 * 24 * 60, 30 * 24 * 60, 15 * 24 * 60])
        #expect(result.reachedDate == target)
        #expect(!result.stoppedAtEmptyHistory)
        #expect(result.inserted == 75)
        #expect(await sink.stored.allSatisfy { $0.batteryLevel == nil && $0.isOnline == nil }) // no "now" status on old data
    }

    @Test func stopsAfterThreeEmptyChunks() async throws {
        let firstData = before.addingTimeInterval(-40 * day)
        let source = source(dataFrom: firstData)
        let importer = HistoryImporter(source: source, sink: MockSink(), sleep: { _ in })

        let result = try await importer.importHistory(from: before.addingTimeInterval(-5 * 365 * day), before: before)

        #expect(result.stoppedAtEmptyHistory)
        #expect(source.meterCalls.count == 5) // 2 chunks with data, then 3 empty ones
        #expect(result.inserted == 40)
    }

    @Test func doesNothingWhenTargetIsNotOlder() async throws {
        let source = source(dataFrom: .distantPast)
        let result = try await HistoryImporter(source: source, sink: MockSink(), sleep: { _ in })
            .importHistory(from: before, before: before)
        #expect(source.meterCalls.isEmpty)
        #expect(result.inserted == 0)
    }

    @Test func retriesTransientFailures() async throws {
        let source = source(dataFrom: .distantPast)
        source.failures = [URLError(.networkConnectionLost)]
        let result = try await HistoryImporter(source: source, sink: MockSink(), sleep: { _ in })
            .importHistory(from: before.addingTimeInterval(-10 * day), before: before)
        #expect(result.inserted == 10)
    }
}
