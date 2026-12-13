import Foundation
import Testing
@testable import ObiEnergyTracker

struct DeduplicationTests {
    private func snapshot(_ iso: String, device: String = "s1", kwh: Double = 1) -> ReadingSnapshot {
        ReadingSnapshot(timestamp: date(iso), deviceId: device, meterReadingKwh: kwh)
    }

    @Test func skipsReadingsAlreadyStored() {
        let existing = snapshot("2026-12-01T10:00:00Z")
        let incoming = [existing, snapshot("2026-12-01T10:05:00Z")]
        let result = ReadingDeduplicator.newSnapshots(incoming, existingKeys: [existing.dedupKey])
        #expect(result.map(\.timestamp) == [date("2026-12-01T10:05:00Z")])
    }

    @Test func removesDuplicatesWithinBatchAndSorts() {
        let incoming = [
            snapshot("2026-12-01T10:10:00Z", kwh: 3),
            snapshot("2026-12-01T10:00:00Z", kwh: 1),
            snapshot("2026-12-01T10:00:00Z", kwh: 99),
        ]
        let result = ReadingDeduplicator.newSnapshots(incoming, existingKeys: [])
        #expect(result.count == 2)
        #expect(result.first?.timestamp == date("2026-12-01T10:00:00Z"))
        #expect(result.last?.timestamp == date("2026-12-01T10:10:00Z"))
    }

    @Test func sameTimestampOnDifferentDevicesIsKept() {
        let incoming = [snapshot("2026-12-01T10:00:00Z", device: "a"), snapshot("2026-12-01T10:00:00Z", device: "b")]
        #expect(ReadingDeduplicator.newSnapshots(incoming, existingKeys: []).count == 2)
    }

    @Test func keyUsesMillisecondPrecision() {
        let a = date("2026-12-01T10:00:00.123Z")
        let b = date("2026-12-01T10:00:00.124Z")
        #expect(ReadingKey.make(deviceId: "x", timestamp: a) != ReadingKey.make(deviceId: "x", timestamp: b))
        #expect(ReadingKey.make(deviceId: "x", timestamp: a) == "x|\(Int64(a.timeIntervalSince1970 * 1000 + 0.5))")
    }

    @Test func snapshotBuilderJoinsMeasuresConvertsUnitsAndTagsNewest() {
        let device = DeviceStatus(bridgeId: "b", deviceId: "s1", batteryLevel: 77, isOnline: true,
                                  connectionStrength: "-70", lastRecordReceivedAt: nil, rawSensorJSON: "{\"id\":\"s1\"}")
        let records = [
            record(MeterRecord.energy, 1_500_000, "2026-12-01T10:05:00Z"),
            record(MeterRecord.negativeEnergy, 2_000, "2026-12-01T10:05:00Z"),
            record(MeterRecord.energy, 1_499_000, "2026-12-01T10:00:00Z"),
            record(MeterRecord.negativeEnergy, 9_999, "2026-12-01T09:55:00Z"), // feed-in only: skipped
        ]
        let snapshots = SnapshotBuilder.build(records: records, device: device)
        #expect(snapshots.count == 2)
        #expect(snapshots[0].meterReadingKwh == 1_499)
        #expect(snapshots[0].feedInKwh == nil)
        #expect(snapshots[0].batteryLevel == nil)
        #expect(snapshots[1].meterReadingKwh == 1_500)
        #expect(snapshots[1].feedInKwh == 2)
        #expect(snapshots[1].batteryLevel == 77)
        #expect(snapshots[1].isOnline == true)
        let raw = try? JSONSerialization.jsonObject(with: Data(snapshots[1].rawJSON.utf8)) as? [String: Any]
        #expect((raw?["meter"] as? [Any])?.count == 2)
        #expect(raw?["sensor"] != nil)
    }
}
