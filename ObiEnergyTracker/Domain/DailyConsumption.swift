import Foundation

struct MeterSample: Sendable, Equatable {
    let timestamp: Date
    let kwh: Double
}

struct DailyConsumption: Identifiable, Sendable, Equatable {
    /// Start of the day in the calendar's time zone.
    let day: Date
    let kwh: Double
    let firstReading: Double
    let lastReading: Double
    let sampleCount: Int

    var id: Date { day }
}

enum DailyConsumptionCalculator {
    /// kWh per day = last reading of the day − first reading of the day.
    /// Days with a single reading report 0. Result is sorted newest day first.
    static func compute(_ samples: [MeterSample], calendar: Calendar = .current) -> [DailyConsumption] {
        let byDay = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.timestamp) }
        return byDay.map { day, daySamples in
            let sorted = daySamples.sorted { $0.timestamp < $1.timestamp }
            let first = sorted.first!.kwh
            let last = sorted.last!.kwh
            return DailyConsumption(day: day, kwh: max(0, last - first), firstReading: first, lastReading: last, sampleCount: sorted.count)
        }
        .sorted { $0.day > $1.day }
    }
}
