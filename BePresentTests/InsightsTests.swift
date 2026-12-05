import SwiftUI
import XCTest

/// Usual pickup pattern, peak hour and the weekly trend points.
@MainActor
final class InsightsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: Pickup pattern

    func testPeakAndCaptionNameTheSameHour() {
        // 7 AM and 9 PM tie; the earliest wins.
        let pattern = PickupPattern(hourTotals: [7: 49, 21: 49, 12: 14], dayCount: 7)
        XCTAssertEqual(pattern.peakHour, 7)
        XCTAssertEqual(pattern.averages[7], 7)
        XCTAssertEqual(pattern.peakText, "7–8 AM · 7 pickups on average")
    }

    func testZeroAndEmptyPatterns() {
        let zero = PickupPattern(hourTotals: [:], dayCount: 7)
        XCTAssertTrue(zero.hasData)
        XCTAssertNil(zero.peakHour, "Recorded zero shows no peak")
        XCTAssertEqual(zero.averages, Array(repeating: 0, count: 24))
        let empty = PickupPattern(hourTotals: [:], dayCount: 0)
        XCTAssertFalse(empty.hasData)
        XCTAssertEqual(averagePickupsText(0.3), "<1 pickup")
    }

    func testHourRanges() {
        XCTAssertEqual(hourRangeText(0), "12–1 AM")
        XCTAssertEqual(hourRangeText(7), "7–8 AM")
        XCTAssertEqual(hourRangeText(11), "11 AM–12 PM")
        XCTAssertEqual(hourRangeText(12), "12–1 PM")
        XCTAssertEqual(hourRangeText(23), "11 PM–12 AM")
    }

    func testBoundaryHoursStartTheirPart() {
        XCTAssertEqual(DayPart(hour: 6), .morning)
        XCTAssertEqual(DayPart(hour: 12), .afternoon)
        XCTAssertEqual(DayPart(hour: 18), .evening)
        XCTAssertEqual(DayPart.allCases.flatMap(\.hours).count, 24, "Each hour counted once")
    }

    /// Zero-pickup days covered by Screen Time still count in the average.
    func testPatternIncludesConfirmedZeroDays() {
        let now = date(2026, 12, 3, 15)
        var hours: [HourEntry] = []
        // Pickups at 8 AM on Nov 26–Nov 30; Dec 1 and Dec 2 have no
        // segments but Screen Time updated past them.
        for day in 26...30 {
            hours.append(HourEntry(start: date(2026, 11, day, 8), duration: 600, pickups: 7))
        }
        hours.append(HourEntry(start: date(2026, 12, 3, 9), duration: 60, pickups: 50))  // today, left out
        let data = HistoryData(now: now, hours: hours, lastUpdated: now, calendar: calendar)
        let pattern = data.pickupPattern(over: data.lastSevenFullDays)
        XCTAssertEqual(pattern.dayCount, 7)
        XCTAssertEqual(pattern.averages[8], 5, accuracy: 0.0001, "35 pickups over 7 days")
        XCTAssertEqual(pattern.peakHour, 8)
        XCTAssertEqual(pattern.averages[9], 0, "Today is left out")
    }

    // MARK: Weekly trend

    func testWeekPointsMatchTheTable() throws {
        let now = date(2026, 12, 3, 15)  // Thursday
        var hours: [HourEntry] = []
        var day = date(2026, 11, 16)
        while day <= now {
            hours.append(HourEntry(start: calendar.date(byAdding: .hour, value: 10, to: day)!,
                                   duration: day >= date(2026, 11, 30) ? 1_800 : 3_600, pickups: 10))
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        let data = HistoryData(now: now, hours: hours, lastUpdated: now, calendar: calendar)
        let points = data.weekPoints
        XCTAssertEqual(points.count, 4)
        XCTAssertNil(points[0].duration, "Nov 9 week has no data: a gap")
        XCTAssertEqual(points[1].duration, 3_600)
        XCTAssertEqual(points[2].pickups, 10)
        XCTAssertTrue(points[3].isCurrent)
        XCTAssertEqual(points[3].duration, 1_800, "Mon–Wed only; today is left out")
        for point in points where point.duration != nil {
            let average = try XCTUnwrap(data.dailyAverage(over: data.days(in: point.week)))
            XCTAssertEqual(point.duration, average.duration)
        }
        XCTAssertEqual(TrendMetric.screenTime.value(points[1]), 1)
        XCTAssertEqual(TrendMetric.screenTime.label(1.5), "1h 30m")
        XCTAssertEqual(TrendMetric.pickups.label(10), "10")
    }

    func testCurrentWeekWithoutFullDays() {
        let monday = date(2026, 11, 30, 15)
        let hours = [HourEntry(start: date(2026, 11, 23, 9), duration: 600, pickups: 3),
                     HourEntry(start: date(2026, 11, 30, 9), duration: 600, pickups: 3)]
        let data = HistoryData(now: monday, hours: hours, lastUpdated: monday, calendar: calendar)
        let current = data.weekPoints.last!
        XCTAssertTrue(current.isCurrent)
        XCTAssertNil(current.duration, "No completed day yet, so no point")
    }
}
