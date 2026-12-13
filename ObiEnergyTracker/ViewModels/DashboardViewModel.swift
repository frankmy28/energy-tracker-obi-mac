import Foundation

enum TimeRange: String, CaseIterable, Identifiable {
    case day = "24h", week = "7d", month = "30d", all = "All"

    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        case .month: 30 * 24 * 3600
        case .all: nil
        }
    }
}

/// Pure calculations behind the dashboard, so views stay thin and logic is testable.
struct DashboardViewModel {
    static let maxChartPoints = 1_000

    let samples: [MeterSample]
    let range: TimeRange
    let now: Date

    init(readings: [any ReadingRecord], range: TimeRange, now: Date = Date()) {
        self.samples = readings
            .map { MeterSample(timestamp: $0.timestamp, kwh: $0.meterReadingKwh) }
            .sorted { $0.timestamp < $1.timestamp }
        self.range = range
        self.now = now
    }

    var samplesInRange: [MeterSample] {
        guard let interval = range.interval else { return samples }
        let from = now.addingTimeInterval(-interval)
        return samples.filter { $0.timestamp >= from }
    }

    var chartPoints: [MeterSample] { Self.downsample(samplesInRange, maxPoints: Self.maxChartPoints) }

    var dailyConsumption: [DailyConsumption] { DailyConsumptionCalculator.compute(samplesInRange) }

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
