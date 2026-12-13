import Foundation

/// Bridge + first linked sensor, from `GET /users/{userId}`.
struct DeviceStatus: Sendable, Equatable {
    let bridgeId: String
    let deviceId: String
    let batteryLevel: Double?
    let isOnline: Bool?
    let connectionStrength: String?
    let lastRecordReceivedAt: Date?
    /// The sensor object as JSON, kept for fields this app does not model.
    let rawSensorJSON: String
}

/// One record from the meter endpoint. `value` is cumulative watt-hours.
struct MeterRecord: Sendable, Equatable {
    static let energy = "energy"
    static let negativeEnergy = "negative_energy"

    let measure: String
    let valueWh: Double
    let time: Date
    let rawJSON: String
}

/// Lenient parsing: the API is unofficial, so unknown or oddly typed fields are tolerated.
enum ObiParser {
    static func deviceStatus(from data: Data) throws -> DeviceStatus {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("user response is not an object")
        }
        var bridges = root["bridges"] as? [[String: Any]] ?? []
        if bridges.isEmpty, let single = root["bridge"] as? [String: Any] { bridges = [single] }
        guard let bridge = bridges.first, let bridgeId = string(bridge["id"]) else { throw APIError.noBridge }
        guard let sensor = (bridge["sensors"] as? [[String: Any]])?.first, let deviceId = string(sensor["id"]) else {
            throw APIError.noSensor
        }
        return DeviceStatus(
            bridgeId: bridgeId,
            deviceId: deviceId,
            batteryLevel: double(sensor["batteryLevel"]),
            isOnline: bool(sensor["isOnline"]),
            connectionStrength: string(sensor["connectionStrength"]),
            lastRecordReceivedAt: string(sensor["lastRecordReceivedAt"]).flatMap(parseDate),
            rawSensorJSON: jsonString(sensor)
        )
    }

    /// Accepts a list of records or a single record. Records without a usable value or time are skipped.
    static func meterRecords(from data: Data) throws -> [MeterRecord] {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw APIError.decoding("meter response is not JSON")
        }
        let objects: [[String: Any]]
        switch root {
        case let list as [Any]: objects = list.compactMap { $0 as? [String: Any] }
        case let object as [String: Any]: objects = [object]
        default: objects = []
        }
        return objects.compactMap { object in
            let measure = string(object["measure"]) ?? MeterRecord.energy // legacy shape has no measure
            guard let value = double(object["value"]) ?? double(object["energy"]),
                  let time = (string(object["time"]) ?? string(object["recordedAt"])).flatMap(parseDate)
            else { return nil }
            return MeterRecord(measure: measure, valueWh: value, time: time, rawJSON: jsonString(object))
        }
    }

    static func parseDate(_ string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }

    static func jsonString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s.isEmpty ? nil : s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }

    private static func double(_ value: Any?) -> Double? {
        switch value {
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }

    private static func bool(_ value: Any?) -> Bool? {
        switch value {
        case let n as NSNumber: return n.boolValue
        case let s as String: return ["true", "online", "1"].contains(s.lowercased()) ? true : (["false", "offline", "0"].contains(s.lowercased()) ? false : nil)
        default: return nil
        }
    }
}
