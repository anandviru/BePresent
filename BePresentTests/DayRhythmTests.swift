import SwiftUI
import UIKit
import XCTest

/// First and last pickup, longest break and the week-over-week change, plus
/// snapshots of Today and History with them. Real data needs an iPhone.
@MainActor
final class DayRhythmTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
    }

    private lazy var now = date(2026, 12, 3, 15)

    /// (hour, minutes used, pickups, minute of first pickup). Hour 24 is
    /// just after midnight.
    private let pattern: [(Int, Int, Int, Int)] = [
        (7, 15, 3, 12), (8, 25, 4, 5), (9, 10, 2, 30), (12, 20, 3, 10), (13, 15, 2, 0),
        (17, 10, 2, 45), (18, 30, 4, 2), (20, 45, 5, 0), (21, 40, 4, 0), (22, 30, 3, 0), (23, 15, 2, 20),
    ]

    /// Nov 9 to Dec 3, 3 PM. The last 7 full days use 15% less than the 7
    /// before. Tuesdays skip noon to 2 PM; every third day runs past midnight.
    private func entries() -> [HourEntry] {
        var result: [HourEntry] = []
        var day = date(2026, 11, 9)
        var index = 0
        while day <= now {
            defer {
                day = calendar.date(byAdding: .day, value: 1, to: day)!
                index += 1
            }
            let isTuesday = calendar.component(.weekday, from: day) == 3
            var hours = pattern.filter { !(isTuesday && ($0.0 == 12 || $0.0 == 13)) }
            if index % 3 == 0 { hours.append((24, 10, 1, 15)) }
            for (hour, minutes, pickups, first) in hours {
                let start = calendar.date(byAdding: .hour, value: hour, to: day)!
                guard start <= now else { continue }
                let scale = start >= date(2026, 11, 26) ? 0.85 : 1.0
                result.append(HourEntry(start: start, duration: Double(minutes) * 60 * scale, pickups: pickups,
                                        firstPickup: start.addingTimeInterval(Double(first) * 60)))
            }
        }
        return result
    }

    private func history() -> HistoryData {
        HistoryData(now: now, hours: entries(), lastUpdated: now, screenTimeGoal: 4 * 3600, pickupGoal: 40,
                    calendar: calendar)
    }

    // MARK: Model

    func testFirstPickupLastUseAndBreak() throws {
        let data = history()
        // Thu Nov 26: a regular day that doesn't run past midnight.
        let rhythm = try XCTUnwrap(data.rhythm(for: date(2026, 11, 26)))
        XCTAssertEqual(rhythm.firstPickup, date(2026, 11, 26, 7, 12))
        XCTAssertEqual(rhythm.lastUse, date(2026, 11, 26, 23, 20), "First pickup in the last hour")
        // 2 PM to the 5:45 PM pickup is the longest gap.
        XCTAssertEqual(rhythm.longestBreak, DateInterval(start: date(2026, 11, 26, 14), end: date(2026, 11, 26, 17, 45)))
        XCTAssertEqual(rhythm.activeHours.count, pattern.count)
    }

    func testLateNightBelongsToTheDayBefore() throws {
        let data = history()
        // Index 0 is Nov 9, so Nov 27 (index 18) runs past midnight.
        let rhythm = try XCTUnwrap(data.rhythm(for: date(2026, 11, 27)))
        XCTAssertEqual(rhythm.lastUse, date(2026, 11, 28, 0, 15))
        XCTAssertEqual(try XCTUnwrap(data.rhythm(for: date(2026, 11, 28))).firstPickup, date(2026, 11, 28, 7, 12))
    }

    func testTuesdayHasTheLongestBreak() throws {
        let data = history()
        let longest = try XCTUnwrap(data.longestBreakThisWeek)
        XCTAssertEqual(longest.day, date(2026, 12, 1))
        XCTAssertEqual(longest.interval, DateInterval(start: date(2026, 12, 1, 10), end: date(2026, 12, 1, 17, 45)))
    }

    func testTodaySoFar() throws {
        let data = history()
        XCTAssertEqual(data.currentRhythmDay, date(2026, 12, 3))
        let today = try XCTUnwrap(data.rhythm(for: data.currentRhythmDay))
        XCTAssertEqual(today.longestBreak?.duration, 2 * 3600 + 10 * 60, "10 AM to the 12:10 PM pickup")
        XCTAssertLessThanOrEqual(today.lastUse, now)
    }

    /// Hours with under a minute and no pickups are background noise: they
    /// mustn't start the day or cut a break short. Mirrors a real morning:
    /// 4, 5 and 9 AM each had <1 min and 0 pickups.
    func testBackgroundSecondsDontCountAsUse() throws {
        let day = date(2026, 12, 7)
        func hour(_ h: Int, _ seconds: Double, _ pickups: Int, first: Int? = nil) -> HourEntry {
            let start = date(2026, 12, 7, h)
            return HourEntry(start: start, duration: seconds, pickups: pickups,
                             firstPickup: first.map { start.addingTimeInterval(Double($0) * 60) },
                             longestActivity: DateInterval(start: start.addingTimeInterval(53 * 60), duration: seconds))
        }
        let entries = [
            hour(4, 20, 0), hour(5, 15, 0), hour(6, 29 * 60, 4, first: 5), hour(7, 26 * 60, 8, first: 0),
            hour(8, 31 * 60, 4, first: 2), hour(9, 25, 0), hour(10, 10 * 60, 1, first: 30),
        ]
        let rhythm = try XCTUnwrap(DayRhythm(day: day, entries: entries, now: date(2026, 12, 7, 10, 40),
                                             calendar: calendar))
        XCTAssertEqual(rhythm.firstPickup, date(2026, 12, 7, 6, 5), "4 AM had no pickup")
        XCTAssertEqual(rhythm.longestBreak, DateInterval(start: date(2026, 12, 7, 9), end: date(2026, 12, 7, 10, 30)),
                       "End of the 8 AM hour to the 10:30 pickup, not 10 to 10:30")
        XCTAssertEqual(rhythm.activeHours.count, 4)
    }

    func testScreenTimeNoiseReadsAsZero() {
        let start = date(2026, 12, 7, 2)
        let quiet = HourEntry.screenTime(start: start, duration: 25, pickups: 0,
                                         firstPickup: start.addingTimeInterval(53 * 60),
                                         longestActivity: DateInterval(start: start, duration: 25))
        XCTAssertEqual(quiet.duration, 0, "A notification lighting the screen isn't use")
        XCTAssertNil(quiet.firstPickup)
        XCTAssertNil(quiet.longestActivity)
        let real = HourEntry.screenTime(start: start, duration: 25, pickups: 1,
                                        firstPickup: start.addingTimeInterval(60), longestActivity: nil)
        XCTAssertEqual(real.duration, 25, "A quick check with a pickup still counts")
        let running = HourEntry.screenTime(start: start, duration: 20 * 60, pickups: 0,
                                           firstPickup: start, longestActivity: nil)
        XCTAssertEqual(running.duration, 20 * 60, "A session running on from the hour before")
        XCTAssertNil(running.firstPickup)
    }

    func testBefore4AMIsStillYesterday() {
        let data = HistoryData(now: date(2026, 12, 3, 2), hours: entries(), lastUpdated: nil, calendar: calendar)
        XCTAssertEqual(data.currentRhythmDay, date(2026, 12, 2))
    }

    func testWeekTrend() throws {
        let trend = try XCTUnwrap(history().weekTrend)
        XCTAssertEqual(trend.direction, .down)
        XCTAssertTrue((-20 ... -10).contains(trend.percent), "Got \(trend.percent)")
        XCTAssertEqual(WeekTrend(recent: 100, previous: 100).headline, "About the same as last week")
        XCTAssertEqual(WeekTrend(recent: 86, previous: 100).headline, "Down 14% from last week")
        XCTAssertEqual(WeekTrend(recent: 109, previous: 100).headline, "Up 9% from last week")
    }

    func testNoTrendWithoutTwoWeeks() {
        let recentOnly = entries().filter { $0.start >= date(2026, 11, 24) }
        let data = HistoryData(now: now, hours: recentOnly, lastUpdated: now, calendar: calendar)
        XCTAssertNil(data.weekTrend)
        XCTAssertNil(HistoryData(now: now, hours: [], lastUpdated: nil, calendar: calendar).rhythm(for: date(2026, 12, 2)))
    }

    // MARK: Snapshots

    func testSnapshots() throws {
        let data = history()
        var hours: [Int: TimeInterval] = [:]
        var pickups: [Int: Int] = [:]
        for entry in entries() where entry.start >= date(2026, 12, 3) {
            let hour = calendar.component(.hour, from: entry.start)
            hours[hour, default: 0] += entry.duration
            pickups[hour, default: 0] += entry.pickups
        }
        let usage = TodayUsage(dayStart: date(2026, 12, 3), hours: hours, hourPickups: pickups, lastUpdated: now,
                               busiestHour: data.busiestHour, history: data,
                               screenTimeGoal: 4 * 3600, pickupGoal: 40)
        try render("today-rhythm-dark", TodayPageContent(usage: usage, fixedNow: now), width: 390, size: .large)
        try render("today-rhythm-se-dark", TodayPageContent(usage: usage, fixedNow: now), width: 320, size: .large)
        try render("history-rhythm-dark", HistoryPageContent(data: data), width: 390, size: .large)
        try render("history-rhythm-xxxl-dark", HistoryPageContent(data: data), width: 375, size: .xxxLarge)
    }

    private func render<V: View>(_ name: String, _ content: V, width: CGFloat, size: DynamicTypeSize) throws {
        let view = content
            .bePresentAppearance()
            .frame(width: width)
            .background(Theme.page)
            .environment(\.dynamicTypeSize, size)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "Rendering \(name) failed")
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], !directory.isEmpty {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
    }
}
