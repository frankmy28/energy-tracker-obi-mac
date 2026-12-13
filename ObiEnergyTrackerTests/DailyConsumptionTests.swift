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
