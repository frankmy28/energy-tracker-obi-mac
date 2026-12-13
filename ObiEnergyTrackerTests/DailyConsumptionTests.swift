import Foundation
import Testing
@testable import ObiEnergyTracker

struct DailyConsumptionTests {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func sample(_ iso: String, _ kwh: Double) -> MeterSample {
        MeterSample(timestamp: date(iso), kwh: kwh)
    }

    @Test func differenceBetweenFirstAndLastReadingPerDay() {
        let samples = [
            sample("2026-12-01T08:00:00Z", 100.0),
            sample("2026-12-01T20:00:00Z", 112.5),
            sample("2026-12-01T12:00:00Z", 105.0), // unsorted input
            sample("2026-12-02T08:00:00Z", 113.0),
            sample("2026-12-02T09:00:00Z", 114.0),
        ]
        let days = DailyConsumptionCalculator.compute(samples, calendar: berlin)
        #expect(days.count == 2)
        #expect(days[0].day == berlin.startOfDay(for: date("2026-12-02T08:00:00Z"))) // newest first
        #expect(days[0].kwh == 1.0)
        #expect(days[1].kwh == 12.5)
        #expect(days[1].sampleCount == 3)
        #expect(days[1].firstReading == 100.0)
        #expect(days[1].lastReading == 112.5)
    }

    @Test func groupsByLocalCalendarDay() {
        // 23:30 UTC on Dec 1 is already Dec 2 in Berlin (UTC+1).
        let samples = [sample("2026-12-01T22:00:00Z", 10), sample("2026-12-01T23:30:00Z", 11), sample("2026-12-02T10:00:00Z", 15)]
        let days = DailyConsumptionCalculator.compute(samples, calendar: berlin)
        #expect(days.count == 2)
        #expect(days[0].kwh == 4) // Dec 2: 11 → 15
        #expect(days[1].kwh == 0) // Dec 1: single reading
    }

    @Test func singleReadingDayIsZeroAndEmptyInputIsEmpty() {
        #expect(DailyConsumptionCalculator.compute([], calendar: berlin).isEmpty)
        let days = DailyConsumptionCalculator.compute([sample("2026-12-01T10:00:00Z", 50)], calendar: berlin)
        #expect(days.map(\.kwh) == [0])
    }

    @Test func meterResetNeverGivesNegativeConsumption() {
        let days = DailyConsumptionCalculator.compute([sample("2026-12-01T08:00:00Z", 500), sample("2026-12-01T09:00:00Z", 2)], calendar: berlin)
        #expect(days.first?.kwh == 0)
    }

    @Test func downsampleKeepsEndsAndLimitsPoints() {
        let many = (0..<5000).map { MeterSample(timestamp: Date(timeIntervalSince1970: Double($0)), kwh: Double($0)) }
        let down = DashboardViewModel.downsample(many, maxPoints: 1000)
        #expect(down.count <= 1001)
        #expect(down.first == many.first)
        #expect(down.last == many.last)
    }
}

struct DateRangeTests {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Midnight in Berlin on the given day of December 2026, or another month.
    private func berlinDay(_ day: Int, month: Int = 12, year: Int = 2026) -> Date {
        DateComponents(calendar: berlin, year: year, month: month, day: day).date!
    }

    private func interval(_ preset: RangePreset, start: Date, end: Date? = nil) -> Range<Date> {
        DateRangeCalculator.interval(start: start, preset: preset, customEnd: end ?? start, calendar: berlin)
    }

    @Test func presetsRunFromStartOfStartDayToEndOfLastDay() {
        let start = berlinDay(1).addingTimeInterval(15 * 3600) // time of day is ignored
        #expect(interval(.day, start: start) == berlinDay(1)..<berlinDay(2))
        #expect(interval(.week, start: start) == berlinDay(1)..<berlinDay(8))
        #expect(interval(.month, start: start) == berlinDay(1)..<berlinDay(1, month: 1, year: 2027))
        #expect(interval(.month, start: berlinDay(15, month: 2)) == berlinDay(15, month: 2)..<berlinDay(15, month: 3))
    }

    @Test func customIncludesEndDayAndIsAtLeastTwoDays() {
        #expect(interval(.custom, start: berlinDay(1), end: berlinDay(4).addingTimeInterval(3600)) == berlinDay(1)..<berlinDay(5))
        // End before or on the start day is raised to start + 1 day.
        #expect(interval(.custom, start: berlinDay(10), end: berlinDay(3)) == berlinDay(10)..<berlinDay(12))
        #expect(interval(.custom, start: berlinDay(10), end: berlinDay(10)) == berlinDay(10)..<berlinDay(12))
        #expect(DateRangeCalculator.minimumCustomEnd(start: berlinDay(10).addingTimeInterval(5000), calendar: berlin) == berlinDay(11))
        #expect(DateRangeCalculator.lastDay(of: berlinDay(1)..<berlinDay(8), calendar: berlin) == berlinDay(7))
    }

    @Test func dashboardFiltersReadingsToTheInterval() {
        let readings: [any ReadingRecord] = [
            berlinDay(1).addingTimeInterval(-1), berlinDay(1), berlinDay(4).addingTimeInterval(12 * 3600),
            berlinDay(8).addingTimeInterval(-1), berlinDay(8),
        ].enumerated().map { index, time in
            ReadingSnapshot(timestamp: time, deviceId: "s", meterReadingKwh: Double(100 + index))
        }
        let week = DashboardViewModel(readings: readings, start: berlinDay(1), preset: .week, calendar: berlin)
        #expect(week.samplesInRange.map(\.kwh) == [101, 102, 103])
        let day = DashboardViewModel(readings: readings, start: berlinDay(1), preset: .day, calendar: berlin)
        #expect(day.samplesInRange.map(\.kwh) == [101])
        let custom = DashboardViewModel(readings: readings, start: berlinDay(4), preset: .custom, customEnd: berlinDay(8), calendar: berlin)
        #expect(custom.samplesInRange.map(\.kwh) == [102, 103, 104])
        #expect(custom.dailyConsumption.count == 3)
    }

    @Test func orderedRangeNeverTraps() {
        let a = berlinDay(4), b = berlinDay(3)
        #expect(RangeControls.ordered(a, b) == b...a)
        #expect(RangeControls.ordered(b, a) == b...a)
    }
}


struct RangeSummaryTests {
    private func sample(_ iso: String, _ kwh: Double) -> MeterSample {
        MeterSample(timestamp: date(iso), kwh: kwh)
    }

    @Test func startEndConsumedAndPerDay() throws {
        let summary = try #require(RangeSummary(samples: [
            sample("2026-12-03T00:00:00Z", 1_020),
            sample("2026-12-01T00:00:00Z", 1_000), // unsorted input
            sample("2026-12-05T00:00:00Z", 1_040),
        ]))
        #expect(summary.startKwh == 1_000)
        #expect(summary.endKwh == 1_040)
        #expect(summary.startDate == date("2026-12-01T00:00:00Z"))
        #expect(summary.consumedKwh == 40)
        #expect(summary.days == 4)
        #expect(summary.perDayKwh == 10)
        #expect(summary.perYearKwh == 3_650)
    }

    @Test func emptyShortAndResetRanges() throws {
        #expect(RangeSummary(samples: []) == nil)
        let short = try #require(RangeSummary(samples: [sample("2026-12-01T10:00:00Z", 5), sample("2026-12-01T10:30:00Z", 6)]))
        #expect(short.consumedKwh == 1)
        #expect(short.perDayKwh == nil) // under an hour
        #expect(short.perYearKwh == nil)
        let reset = try #require(RangeSummary(samples: [sample("2026-12-01T00:00:00Z", 900), sample("2026-12-02T00:00:00Z", 3)]))
        #expect(reset.consumedKwh == 0)
    }

    @Test func dashboardSummaryFollowsSelectedRange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = date("2026-12-01T00:00:00Z")
        // One reading per hour for 10 days, 0.5 kWh per hour.
        let readings: [any ReadingRecord] = (0..<240).map { hour in
            ReadingSnapshot(timestamp: start.addingTimeInterval(Double(hour) * 3600), deviceId: "s", meterReadingKwh: 1_000 + Double(hour) * 0.5)
        }
        let day = try #require(DashboardViewModel(readings: readings, start: start, preset: .day, calendar: calendar).summary)
        #expect(day.startKwh == 1_000)
        #expect(day.consumedKwh == 11.5) // 00:00 → 23:00
        #expect(abs(try #require(day.perDayKwh) - 12) < 1e-9)
        let week = try #require(DashboardViewModel(readings: readings, start: start, preset: .week, calendar: calendar).summary)
        #expect(week.consumedKwh == 83.5) // 7 × 24 − 1 hours
        #expect(abs(try #require(week.perYearKwh) - 12 * 365) < 1e-6)
    }
}
