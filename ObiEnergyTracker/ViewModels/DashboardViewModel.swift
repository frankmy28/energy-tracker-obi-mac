import Foundation

/// How the end of the displayed range is found from the start date.
enum RangePreset: String, CaseIterable, Identifiable {
    case day = "Day", week = "7 Days", month = "Month", custom = "Custom"

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .day: "Day"
        case .week: "7 Days"
        case .month: "Month"
        case .custom: "Custom"
        }
    }
}

enum DateRangeCalculator {
    /// Displayed range as a half-open interval [start of `start`'s day, end of the last day).
    /// - Day: the start day only. 7 Days: start day + 6 more. Month: up to the day before the
    ///   same date next month (1 Dec → 31 Dec). Custom: through `customEnd`'s day, but never
    ///   before `minimumCustomEnd`.
    static func interval(start: Date, preset: RangePreset, customEnd: Date, calendar: Calendar) -> Range<Date> {
        let first = calendar.startOfDay(for: start)
        let end: Date
        switch preset {
        case .day: end = addDays(1, to: first, calendar)
        case .week: end = addDays(7, to: first, calendar)
        case .month: end = calendar.date(byAdding: .month, value: 1, to: first) ?? addDays(30, to: first, calendar)
        case .custom:
            let lastDay = max(calendar.startOfDay(for: customEnd), minimumCustomEnd(start: start, calendar: calendar))
            end = addDays(1, to: lastDay, calendar)
        }
        return first..<end
    }

    /// The earliest allowed custom end date: the day after the start date.
    static func minimumCustomEnd(start: Date, calendar: Calendar) -> Date {
        addDays(1, to: calendar.startOfDay(for: start), calendar)
    }

    /// The last day included in an interval from `interval(...)`.
    static func lastDay(of interval: Range<Date>, calendar: Calendar) -> Date {
        calendar.startOfDay(for: interval.upperBound.addingTimeInterval(-1))
    }

    private static func addDays(_ days: Int, to date: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 24 * 3600)
    }
}

/// Meter readings at the edges of the displayed range and what was consumed in between.
struct RangeSummary: Equatable {
    let startDate: Date
    let endDate: Date
    let startKwh: Double
    let endKwh: Double

    /// `nil` when there are no readings.
    init?(samples: [MeterSample]) {
        guard let first = samples.min(by: { $0.timestamp < $1.timestamp }),
              let last = samples.max(by: { $0.timestamp < $1.timestamp }) else { return nil }
        startDate = first.timestamp
        endDate = last.timestamp
        startKwh = first.kwh
        endKwh = last.kwh
    }

    /// End − start reading (never negative, e.g. after a meter reset).
    var consumedKwh: Double { max(0, endKwh - startKwh) }

    /// Time covered by the readings, in days.
    var days: Double { endDate.timeIntervalSince(startDate) / (24 * 3600) }

    /// Consumed kWh divided by the days between the first and last reading.
    /// `nil` when the readings span less than an hour, where a daily rate would be meaningless.
    var perDayKwh: Double? {
        guard endDate.timeIntervalSince(startDate) >= 3600 else { return nil }
        return consumedKwh / days
    }

    /// Projected yearly consumption: per-day consumption × 365.
    var perYearKwh: Double? { perDayKwh.map { $0 * 365 } }
}

/// Pure calculations behind the dashboard, so views stay thin and logic is testable.
struct DashboardViewModel {
    static let maxChartPoints = 1_000

    let samples: [MeterSample]
    let interval: Range<Date>
    let calendar: Calendar

    /// `customEnd` is only used for `.custom`.
    init(
        readings: [any ReadingRecord],
        start: Date,
        preset: RangePreset,
        customEnd: Date? = nil,
        calendar: Calendar = .current
    ) {
        self.samples = readings
            .map { MeterSample(timestamp: $0.timestamp, kwh: $0.meterReadingKwh) }
            .sorted { $0.timestamp < $1.timestamp }
        self.interval = DateRangeCalculator.interval(start: start, preset: preset, customEnd: customEnd ?? start, calendar: calendar)
        self.calendar = calendar
    }

    var samplesInRange: [MeterSample] {
        samples.filter { interval.contains($0.timestamp) }
    }

    var chartPoints: [MeterSample] { Self.downsample(samplesInRange, maxPoints: Self.maxChartPoints) }

    var dailyConsumption: [DailyConsumption] { DailyConsumptionCalculator.compute(samplesInRange, calendar: calendar) }

    var summary: RangeSummary? { RangeSummary(samples: samplesInRange) }

    var totalInRange: Double { dailyConsumption.reduce(0) { $0 + $1.kwh } }

    /// Keeps every n-th sample plus the last one, so the chart stays fast for long histories.
    static func downsample(_ samples: [MeterSample], maxPoints: Int) -> [MeterSample] {
        guard samples.count > maxPoints, maxPoints > 1 else { return samples }
        let stride = Int((Double(samples.count) / Double(maxPoints - 1)).rounded(.up))
        var result = Swift.stride(from: 0, to: samples.count, by: stride).map { samples[$0] }
        if result.last != samples.last, let last = samples.last { result.append(last) }
        return result
    }
}
