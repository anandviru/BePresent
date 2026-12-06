import SwiftUI
import UIKit
import XCTest

/// Today's pace against usual, habit tiles, busiest hour and checks or
/// scrolls, plus a snapshot of the revamped Today page.
@MainActor
final class TodayInsightsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
    }

    private lazy var now = date(2026, 12, 3, 14, 35)

    // MARK: Checks or scrolls

    func testHourSplits() throws {
        let checks = try XCTUnwrap(HourSessions(hour: 9, pickups: 5, duration: 4 * 60, longest: 90))
        XCTAssertEqual(checks.checks, 5)
        XCTAssertTrue(checks.scrolls.isEmpty)

        let oneScroll = try XCTUnwrap(HourSessions(hour: 10, pickups: 4, duration: 15 * 60, longest: 12 * 60))
        XCTAssertEqual(oneScroll.scrolls, [12 * 60])
        XCTAssertEqual(oneScroll.checks, 3, "3 minutes over 3 pickups are quick checks")

        let allScrolls = try XCTUnwrap(HourSessions(hour: 11, pickups: 3, duration: 30 * 60, longest: 14 * 60))
        XCTAssertEqual(allScrolls.scrolls, [14 * 60, 8 * 60, 8 * 60])
        XCTAssertEqual(allScrolls.checks, 0)
        XCTAssertEqual(allScrolls.pickups, 3)

        // 4 pickups, 16 minutes, longest 9: one more scroll (about 6m), 2 checks.
        let busy = try XCTUnwrap(HourSessions(hour: 8, pickups: 4, duration: 16 * 60, longest: 9 * 60))
        XCTAssertEqual(busy.checks, 2)
        XCTAssertEqual(busy.scrolls.count, 2)
        XCTAssertEqual(busy.scrolls[1], 16 * 60 - 9 * 60 - 90, accuracy: 0.001)

        XCTAssertNil(HourSessions(hour: 12, pickups: 0, duration: 600, longest: 600), "No pickup, nothing to split")
    }

    // MARK: Formatting and busiest hour

    func testClockRanges() {
        XCTAssertEqual(clockRangeText(DateInterval(start: date(2026, 12, 3, 13), end: date(2026, 12, 3, 14, 30)),
                                      calendar: calendar), "1–2:30 PM")
        XCTAssertEqual(clockRangeText(DateInterval(start: date(2026, 12, 3, 11, 15), end: date(2026, 12, 3, 13)),
                                      calendar: calendar), "11:15 AM–1 PM")
    }

    func testBusiestHourByMinutesThenPickups() {
        var usage = TodayUsage(dayStart: date(2026, 12, 3), hours: [9: 600, 12: 2_160, 14: 2_160],
                               hourPickups: [9: 9, 12: 3, 14: 5], lastUpdated: now)
        XCTAssertEqual(busiestHourToday(usage), 14, "Tie on minutes, more pickups wins")
        usage = TodayUsage(dayStart: date(2026, 12, 3), hours: [12: 2_160, 14: 2_160],
                           hourPickups: [12: 3, 14: 3], lastUpdated: now)
        XCTAssertEqual(busiestHourToday(usage), 12, "Full tie, earliest wins")
        XCTAssertNil(busiestHourToday(TodayUsage(dayStart: date(2026, 12, 3), hours: [:], hourPickups: [:],
                                                 lastUpdated: now)))
    }

    // MARK: Sample day

    /// Hours of a usual day: (hour, minutes, pickups, longest minutes, first pickup minute).
    private let day: [(Int, Int, Int, Int, Int)] = [
        (7, 3, 3, 1, 12), (8, 16, 4, 9, 5), (9, 2, 2, 1, 30), (10, 21, 4, 12, 0), (11, 21, 3, 11, 10),
        (12, 36, 3, 16, 2), (14, 18, 5, 12, 30), (18, 30, 4, 15, 0), (20, 40, 5, 20, 0),
    ]

    private func entries() -> [HourEntry] {
        var result: [HourEntry] = []
        var start = date(2026, 11, 9)
        var index = 0
        while start <= now {
            // Earlier days used a little more, so today reads below usual.
            let scale = calendar.isDate(start, inSameDayAs: now) ? 1.0 : 1.15 + Double(index % 3) * 0.05
            for (hour, minutes, pickups, longest, first) in day {
                let hourStart = calendar.date(byAdding: .hour, value: hour, to: start)!
                guard hourStart <= now else { continue }
                let pickup = hourStart.addingTimeInterval(Double(first) * 60)
                result.append(HourEntry(
                    start: hourStart, duration: Double(minutes) * 60 * scale, pickups: pickups, firstPickup: pickup,
                    longestActivity: longest > 0 ? DateInterval(start: pickup, duration: Double(longest) * 60) : nil))
            }
            start = calendar.date(byAdding: .day, value: 1, to: start)!
            index += 1
        }
        return result
    }

    private func sample() -> (TodayUsage, HistoryData) {
        let all = entries()
        let history = HistoryData(now: now, hours: all, lastUpdated: now, screenTimeGoal: 3 * 3_600,
                                  pickupGoal: 40, calendar: calendar)
        var hours: [Int: TimeInterval] = [:]
        var pickups: [Int: Int] = [:]
        for entry in all where entry.start >= date(2026, 12, 3) {
            let hour = calendar.component(.hour, from: entry.start)
            hours[hour, default: 0] += entry.duration
            pickups[hour, default: 0] += entry.pickups
        }
        var usage = TodayUsage(dayStart: date(2026, 12, 3), hours: hours, hourPickups: pickups, lastUpdated: now,
                               history: history, screenTimeGoal: 3 * 3_600, pickupGoal: 40)
        usage.habits = sampleHabits()
        return (usage, history)
    }

    /// WhatsApp most mornings, YouTube in the evening, Safari spread out.
    private func sampleHabits() -> TimeOfDayHabits {
        let days = (1...28).map { calendar.date(byAdding: .day, value: -$0, to: date(2026, 12, 3))! }
        func pick(_ count: Int) -> Set<Date> { Set(days.prefix(count)) }
        let partDays: [AppIdentity: [DayPart: Set<Date>]] = [
            .name("WhatsApp"): [.overnight: pick(2), .morning: pick(23), .afternoon: pick(12), .evening: pick(9)],
            .name("YouTube"): [.overnight: pick(1), .morning: pick(4), .afternoon: pick(7), .evening: pick(18)],
            .name("Safari"): [.overnight: pick(3), .morning: pick(14), .afternoon: pick(11), .evening: pick(8)],
            .name("Notes"): [.morning: pick(2)],
        ]
        return TimeOfDayHabits(
            totals: [.name("WhatsApp"): 40 * 3_600, .name("YouTube"): 30 * 3_600,
                     .name("Safari"): 20 * 3_600, .name("Notes"): 3_600],
            partDays: partDays,
            names: [.name("WhatsApp"): "WhatsApp", .name("YouTube"): "YouTube",
                    .name("Safari"): "Safari", .name("Notes"): "Notes"],
            dayCount: 28)
    }

    func testTimeOfDayHabits() {
        let habits = sampleHabits()
        XCTAssertEqual(habits.rows.map(\.key), [.name("WhatsApp"), .name("YouTube"), .name("Safari")],
                       "Top 3 apps by time")
        XCTAssertEqual(habits.rows[0].days[.morning], 23)
        XCTAssertEqual(habits.headline, "WhatsApp appeared on 23 of 28 mornings.")
    }

    func testSampleDay() throws {
        let (usage, history) = sample()
        let pace = try XCTUnwrap(history.usualPace)
        XCTAssertEqual(pace.direction, .less)
        XCTAssertEqual(pace.today, usage.total, accuracy: 0.5)
        XCTAssertEqual(busiestHourToday(usage), 12)

        let split = try XCTUnwrap(history.checksAndScrolls)
        XCTAssertEqual(split.pickups, usage.pickups)
        XCTAssertEqual(split.firstHour, 7)
        XCTAssertEqual(split.lastHour, 14)

        let rhythm = try XCTUnwrap(history.rhythm(for: history.currentRhythmDay))
        XCTAssertEqual(rhythm.firstPickup, date(2026, 12, 3, 7, 12))
        XCTAssertEqual(rhythm.longestBreak, DateInterval(start: date(2026, 12, 3, 13), end: date(2026, 12, 3, 14, 30)))
    }

    func testSnapshots() throws {
        let (usage, _) = sample()
        try render("today-revamp-dark", width: 390, size: .large, usage: usage)
        try render("today-revamp-se-dark", width: 320, size: .large, usage: usage)
        try render("today-revamp-xxxl-dark", width: 390, size: .xxxLarge, usage: usage)
    }

    private func render(_ name: String, width: CGFloat, size: DynamicTypeSize, usage: TodayUsage) throws {
        let view = TodayPageContent(usage: usage, fixedNow: now)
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
