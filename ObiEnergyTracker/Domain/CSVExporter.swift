import Foundation

enum CSVExporter {
    static let header = [
        "timestamp_utc", "device_id", "meter_reading_kwh", "feed_in_kwh",
        "battery_level", "is_online", "connection_strength", "raw_json",
    ]

    /// RFC 4180 CSV, oldest reading first, timestamps in ISO-8601 UTC, numbers with a `.` decimal point.
    static func csv(for readings: [any ReadingRecord]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")

        var lines = [header.joined(separator: ",")]
        for reading in readings.sorted(by: { $0.timestamp < $1.timestamp }) {
            let fields: [String] = [
                formatter.string(from: reading.timestamp),
                reading.deviceId,
                number(reading.meterReadingKwh),
                reading.feedInKwh.map(number) ?? "",
                reading.batteryLevel.map(number) ?? "",
                reading.isOnline.map { $0 ? "true" : "false" } ?? "",
                reading.connectionStrength ?? "",
                reading.rawJSON,
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}
