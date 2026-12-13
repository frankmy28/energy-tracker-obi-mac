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

    @Test func dashboardRangeFilterAndDownsample() {
        let now = date("2026-12-10T12:00:00Z")
        let readings: [any ReadingRecord] = (0..<48).map { hour in
            ReadingSnapshot(timestamp: now.addingTimeInterval(Double(-hour) * 3600), deviceId: "s", meterReadingKwh: Double(1000 - hour))
        }
        let vm = DashboardViewModel(readings: readings, range: .day, now: now)
        #expect(vm.samplesInRange.count == 25) // 0...24 hours back inclusive
        #expect(DashboardViewModel(readings: readings, range: .all, now: now).samplesInRange.count == 48)

        let many = (0..<5000).map { MeterSample(timestamp: Date(timeIntervalSince1970: Double($0)), kwh: Double($0)) }
        let down = DashboardViewModel.downsample(many, maxPoints: 1000)
        #expect(down.count <= 1001)
        #expect(down.first == many.first)
        #expect(down.last == many.last)
    }
}

struct CustomDateRangeTests {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func readings(_ isos: [String]) -> [any ReadingRecord] {
        isos.enumerated().map { index, iso in
            ReadingSnapshot(timestamp: date(iso), deviceId: "s", meterReadingKwh: Double(100 + index))
        }
    }

    @Test func includesBothEndDaysInFull() {
        let all = readings([
            "2026-12-01T22:59:00Z", // Dec 1 23:59 Berlin: before range
            "2026-12-01T23:00:00Z", // Dec 2 00:00 Berlin: first included
            "2026-12-03T12:00:00Z",
            "2026-12-04T22:59:59Z", // Dec 4 23:59:59 Berlin: last included
            "2026-12-04T23:00:00Z", // Dec 5 00:00 Berlin: after range
        ])
        // Pickers return arbitrary times of day; only the dates count.
        let vm = DashboardViewModel(readings: all, range: .custom,
                                    customFrom: date("2026-12-02T15:30:00Z"), customTo: date("2026-12-04T08:00:00Z"),
                                    calendar: berlin)
        #expect(vm.samplesInRange.map(\.kwh) == [101, 102, 103])
        #expect(vm.dailyConsumption.map(\.day) == [
            berlin.startOfDay(for: date("2026-12-04T12:00:00Z")),
            berlin.startOfDay(for: date("2026-12-03T12:00:00Z")),
            berlin.startOfDay(for: date("2026-12-02T12:00:00Z")),
        ])
    }

    @Test func swappedBoundsAndSingleDayWork() {
        let all = readings(["2026-12-03T08:00:00Z", "2026-12-03T18:00:00Z", "2026-12-04T08:00:00Z"])
        let swapped = DashboardViewModel(readings: all, range: .custom,
                                         customFrom: date("2026-12-04T10:00:00Z"), customTo: date("2026-12-03T10:00:00Z"),
                                         calendar: berlin)
        #expect(swapped.samplesInRange.count == 3)
        let oneDay = DashboardViewModel(readings: all, range: .custom,
                                        customFrom: date("2026-12-03T20:00:00Z"), customTo: date("2026-12-03T01:00:00Z"),
                                        calendar: berlin)
        #expect(oneDay.samplesInRange.count == 2)
        #expect(oneDay.totalInRange == 1)
    }

    @Test func orderedRangeNeverTraps() {
        let a = date("2026-12-04T10:00:00Z"), b = date("2026-12-03T10:00:00Z")
        #expect(DateRangePicker.ordered(a, b) == b...a)
        #expect(DateRangePicker.ordered(b, a) == b...a)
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
        let now = date("2026-12-10T12:00:00Z")
        let readings: [any ReadingRecord] = (0...96).map { hour in
            ReadingSnapshot(timestamp: now.addingTimeInterval(Double(-hour) * 3600), deviceId: "s", meterReadingKwh: Double(1_000 - hour) * 0.5)
        }
        let day = try #require(DashboardViewModel(readings: readings, range: .day, now: now).summary)
        #expect(day.consumedKwh == 12) // 24 h × 0.5 kWh
        #expect(day.perDayKwh == 12)
        let all = try #require(DashboardViewModel(readings: readings, range: .all, now: now).summary)
        #expect(all.consumedKwh == 48)
        #expect(all.perDayKwh == 12)
    }
}
