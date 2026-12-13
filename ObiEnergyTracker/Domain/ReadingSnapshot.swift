import Foundation

/// Common read-only view of a stored or not-yet-stored reading (used by CSV export and metrics).
protocol ReadingRecord {
    var timestamp: Date { get }
    var deviceId: String { get }
    var meterReadingKwh: Double { get }
    var feedInKwh: Double? { get }
    var batteryLevel: Double? { get }
    var isOnline: Bool? { get }
    var connectionStrength: String? { get }
    var rawJSON: String { get }
}

/// A value-type reading built from API data, before it is persisted.
struct ReadingSnapshot: ReadingRecord, Sendable, Equatable {
    var timestamp: Date
    var deviceId: String
    var meterReadingKwh: Double
    var feedInKwh: Double?
    var batteryLevel: Double?
    var isOnline: Bool?
    var connectionStrength: String?
    var rawJSON: String = "{}"

    var dedupKey: String { ReadingKey.make(deviceId: deviceId, timestamp: timestamp) }
}

enum ReadingKey {
    /// Unique per device and millisecond timestamp.
    static func make(deviceId: String, timestamp: Date) -> String {
        "\(deviceId)|\(Int64((timestamp.timeIntervalSince1970 * 1000).rounded()))"
    }
}

enum SnapshotBuilder {
    /// Joins `energy` and `negative_energy` records by timestamp into one reading each (Wh → kWh).
    /// Device status (battery, online, signal) is only known for "now", so it is attached to the
    /// newest reading of the batch; older backfilled readings leave it empty.
    /// Pass `attachStatus: false` for historical imports, where the current status does not apply.
    static func build(records: [MeterRecord], device: DeviceStatus, attachStatus: Bool = true) -> [ReadingSnapshot] {
        let groups = Dictionary(grouping: records, by: \.time).sorted { $0.key < $1.key }
        let lastIndex = groups.count - 1
        return groups.enumerated().compactMap { index, entry in
            let (time, group) = entry
            guard let energy = group.last(where: { $0.measure == MeterRecord.energy }) else { return nil }
            let feedIn = group.last(where: { $0.measure == MeterRecord.negativeEnergy })
            let meterJSON = "[" + group.map(\.rawJSON).joined(separator: ",") + "]"
            var snapshot = ReadingSnapshot(
                timestamp: time,
                deviceId: device.deviceId,
                meterReadingKwh: energy.valueWh / 1000,
                feedInKwh: feedIn.map { $0.valueWh / 1000 },
                rawJSON: "{\"meter\":\(meterJSON)}"
            )
            if attachStatus, index == lastIndex {
                snapshot.batteryLevel = device.batteryLevel
                snapshot.isOnline = device.isOnline
                snapshot.connectionStrength = device.connectionStrength
                snapshot.rawJSON = "{\"meter\":\(meterJSON),\"sensor\":\(device.rawSensorJSON)}"
            }
            return snapshot
        }
    }
}

enum ReadingDeduplicator {
    /// Returns incoming snapshots whose (device, timestamp) key is not stored yet and not repeated
    /// earlier in the batch, sorted by timestamp.
    static func newSnapshots(_ incoming: [ReadingSnapshot], existingKeys: Set<String>) -> [ReadingSnapshot] {
        var seen = existingKeys
        var result: [ReadingSnapshot] = []
        for snapshot in incoming.sorted(by: { $0.timestamp < $1.timestamp }) {
            if seen.insert(snapshot.dedupKey).inserted { result.append(snapshot) }
        }
        return result
    }
}
