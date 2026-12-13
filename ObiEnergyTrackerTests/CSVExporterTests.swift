import Foundation
import Testing
@testable import ObiEnergyTracker

struct CSVExporterTests {
    @Test func writesHeaderAndRowsOldestFirst() {
        let readings: [any ReadingRecord] = [
            ReadingSnapshot(timestamp: date("2026-12-01T10:05:00.250Z"), deviceId: "s1", meterReadingKwh: 1234.567,
                            feedInKwh: 2, batteryLevel: 80, isOnline: true, connectionStrength: "-60", rawJSON: "{}"),
            ReadingSnapshot(timestamp: date("2026-12-01T10:00:00Z"), deviceId: "s1", meterReadingKwh: 1234.5),
        ]
        let lines = CSVExporter.csv(for: readings).components(separatedBy: "\r\n")
        #expect(lines[0] == "timestamp_utc,device_id,meter_reading_kwh,feed_in_kwh,battery_level,is_online,connection_strength,raw_json")
        #expect(lines[1] == "2026-12-01T10:00:00.000Z,s1,1234.5,,,,,{}")
        #expect(lines[2] == "2026-12-01T10:05:00.250Z,s1,1234.567,2,80,true,-60,{}")
        #expect(lines[3] == "") // trailing CRLF
        #expect(lines.count == 4)
    }

    @Test func escapesCommasQuotesAndNewlines() {
        #expect(CSVExporter.escape("plain") == "plain")
        #expect(CSVExporter.escape("a,b") == "\"a,b\"")
        #expect(CSVExporter.escape("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CSVExporter.escape("line1\nline2") == "\"line1\nline2\"")
    }

    @Test func rawJSONIsQuotedSafely() {
        let reading = ReadingSnapshot(timestamp: date("2026-12-01T10:00:00Z"), deviceId: "s1", meterReadingKwh: 1,
                                      rawJSON: "{\"measure\":\"energy\",\"value\":1000}")
        let row = CSVExporter.csv(for: [reading]).components(separatedBy: "\r\n")[1]
        #expect(row.hasSuffix(",\"{\"\"measure\"\":\"\"energy\"\",\"\"value\"\":1000}\""))
    }

    @Test func emptyExportHasOnlyHeader() {
        #expect(CSVExporter.csv(for: []) == CSVExporter.header.joined(separator: ",") + "\r\n")
    }
}
