import Foundation
import SwiftData

@Model
final class Reading: ReadingRecord {
    /// `deviceId|epochMillis`; enforces deduplication at the store level too.
    @Attribute(.unique) var key: String
    /// Always UTC (Date is an absolute instant).
    var timestamp: Date
    var deviceId: String
    var meterReadingKwh: Double
    var feedInKwh: Double?
    var batteryLevel: Double?
    var isOnline: Bool?
    var connectionStrength: String?
    /// Original API JSON for this reading, so fields we do not model are not lost.
    var rawJSON: String

    init(snapshot: ReadingSnapshot) {
        key = snapshot.dedupKey
        timestamp = snapshot.timestamp
        deviceId = snapshot.deviceId
        meterReadingKwh = snapshot.meterReadingKwh
        feedInKwh = snapshot.feedInKwh
        batteryLevel = snapshot.batteryLevel
        isOnline = snapshot.isOnline
        connectionStrength = snapshot.connectionStrength
        rawJSON = snapshot.rawJSON
    }
}
