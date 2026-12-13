import Foundation

enum TimeRange: String, CaseIterable, Identifiable {
    case day = "24h", week = "7d", month = "30d", all = "All", custom = "Custom"

    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        case .month: 30 * 24 * 3600
        case .all, .custom: nil
        }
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
    let range: TimeRange
    let now: Date
    let customFrom: Date
    let customTo: Date
    let calendar: Calendar

    /// `customFrom`/`customTo` are only used for `.custom`; both days are included in full.
    init(
        readings: [any ReadingRecord],
        range: TimeRange,
        customFrom: Date? = nil,
        customTo: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        self.samples = readings
            .map { MeterSample(timestamp: $0.timestamp, kwh: $0.meterReadingKwh) }
            .sorted { $0.timestamp < $1.timestamp }
        self.range = range
        self.now = now
        self.customFrom = customFrom ?? now
        self.customTo = customTo ?? now
        self.calendar = calendar
    }

    /// Half-open interval [start of the earlier day, start of the day after the later day).
    static func customInterval(from: Date, to: Date, calendar: Calendar) -> Range<Date> {
        let first = calendar.startOfDay(for: min(from, to))
        let lastDay = calendar.startOfDay(for: max(from, to))
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay.addingTimeInterval(24 * 3600)
        return first..<end
    }

    var samplesInRange: [MeterSample] {
        if range == .custom {
            let interval = Self.customInterval(from: customFrom, to: customTo, calendar: calendar)
            return samples.filter { interval.contains($0.timestamp) }
        }
        guard let interval = range.interval else { return samples }
        let from = now.addingTimeInterval(-interval)
        return samples.filter { $0.timestamp >= from }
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
