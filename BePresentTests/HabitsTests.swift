import SwiftUI
import UIKit
import XCTest

/// Checks or scrolls, late night after bedtime and the focus score, plus
/// snapshots of Today and History with them. Real data needs an iPhone.
@MainActor
final class HabitsTests: XCTestCase {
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
        (7, 6, 4, 12), (8, 10, 6, 5), (9, 4, 3, 30), (12, 20, 3, 10), (13, 6, 4, 0),
        (17, 5, 3, 45), (18, 12, 5, 2), (20, 40, 4, 0), (21, 35, 3, 0), (22, 30, 3, 0), (23, 20, 2, 20),
    ]

    /// Nov 9 to Dec 3, 3 PM. Every fourth day is put down by 10 PM; every
    /// third day runs past midnight.
    private func entries() -> [HourEntry] {
        var result: [HourEntry] = []
        var day = date(2026, 11, 9)
        var index = 0
        while day <= now {
            defer {
                day = calendar.date(byAdding: .day, value: 1, to: day)!
                index += 1
            }
            var hours = pattern
            if index % 4 == 1 { hours.removeAll { $0.0 >= 22 } }
            if index % 3 == 0 { hours.append((24, 10, 1, 15)) }
            for (hour, minutes, pickups, first) in hours {
                let start = calendar.date(byAdding: .hour, value: hour, to: day)!
                guard start <= now else { continue }
                result.append(HourEntry(start: start, duration: Double(minutes) * 60, pickups: pickups,
                                        firstPickup: start.addingTimeInterval(Double(first) * 60)))
            }
        }
        return result
    }

    private func history(bedtime: Int = 22 * 60 + 30) -> HistoryData {
        HistoryData(now: now, hours: entries(), lastUpdated: now, screenTimeGoal: 4 * 3600, pickupGoal: 40,
                    bedtimeMinutes: bedtime, calendar: calendar)
    }

    // MARK: Checks or scrolls

    func testSessionStyle() throws {
        // Nov 28 is index 19: a regular day.
        let style = try XCTUnwrap(history().sessionStyle(for: [date(2026, 11, 28)]))
        // 188 minutes over 40 pickups, awake 7:12 AM to 11:20 PM.
        XCTAssertEqual(style.averageSession, 188.0 * 60 / 40, accuracy: 0.01)
        XCTAssertEqual(style.pickupsPerHour, 40 / (16 + 8.0 / 60), accuracy: 0.01)
        XCTAssertEqual(style.rateText, "2 an hour")
        XCTAssertEqual(style.sessionText, "4 min")
        XCTAssertEqual(style.kind, .mixed)

        XCTAssertEqual(SessionStyle(duration: 30 * 60, pickups: 30, awake: 10 * 3600)?.kind, .quickChecks)
        XCTAssertEqual(SessionStyle(duration: 3 * 3600, pickups: 10, awake: 10 * 3600)?.kind, .longSessions)
        XCTAssertNil(SessionStyle(duration: 60, pickups: 0, awake: 3600))
        XCTAssertEqual(SessionStyle(duration: 10, pickups: 1, awake: 3600)!.position, 0)
        XCTAssertEqual(SessionStyle(duration: 3600, pickups: 1, awake: 3600)!.position, 1)
    }

    // MARK: Late night

    func testLateNightSplitsTheBedtimeHour() throws {
        let night = try XCTUnwrap(history().lateNight(for: date(2026, 11, 28)))
        XCTAssertEqual(night.bedtime, date(2026, 11, 28, 22, 30))
        XCTAssertEqual(night.end, date(2026, 11, 29, 4))
        // Half of 10 PM's 30 minutes, then all 20 of 11 PM.
        XCTAssertEqual(night.duration, 35 * 60, accuracy: 0.5)
        XCTAssertTrue(night.isLate)
        XCTAssertFalse(night.inProgress)
    }

    func testEarlyNightIsOnTime() throws {
        // Nov 22 is index 13: down by 10 PM, and no use after midnight.
        let night = try XCTUnwrap(history().lateNight(for: date(2026, 11, 22)))
        XCTAssertEqual(night.duration, 0)
        XCTAssertFalse(night.isLate)
    }

    func testBedtimeAfterMidnight() throws {
        // Nov 27 is index 18 and runs past midnight: 10 minutes from 12:15 AM.
        let data = history(bedtime: 30)
        let night = try XCTUnwrap(data.lateNight(for: date(2026, 11, 27)))
        XCTAssertEqual(night.bedtime, date(2026, 11, 28, 0, 30))
        XCTAssertEqual(night.duration, 10.0 * 60 * 30 / 45, accuracy: 0.5)
    }

    func testTonightAndLastNight() {
        let data = history()
        XCTAssertEqual(data.latestNightDay, date(2026, 12, 2), "Before bedtime: last night")
        XCTAssertNil(data.lateNight(for: date(2026, 12, 3)), "Tonight hasn't started")
        let late = HistoryData(now: date(2026, 12, 3, 23), hours: entries(), lastUpdated: date(2026, 12, 3, 23),
                               bedtimeMinutes: 22 * 60 + 30, calendar: calendar)
        XCTAssertEqual(late.latestNightDay, date(2026, 12, 3))
        XCTAssertEqual(late.lateNight(for: date(2026, 12, 3))?.inProgress, true)
        XCTAssertEqual(data.recentNightDays.count, 7)
        // Nov 26 to Dec 2: only Nov 26 (index 17) is down by 10 PM; Nov 30
        // is too, but picks the phone up again after midnight.
        XCTAssertEqual(data.lateNightCount.nights, 7)
        XCTAssertEqual(data.lateNightCount.late, 6)
    }

    func testBedtimeText() {
        XCTAssertEqual(Bedtime.text(23 * 60), "11:00 PM")
        XCTAssertEqual(Bedtime.text(30), "12:30 AM")
        XCTAssertEqual(Bedtime.text(22 * 60 + 30), "10:30 PM")
        XCTAssertEqual(Bedtime.choices.first, 20 * 60)
        XCTAssertEqual(Bedtime.choices.last, 2 * 60)
    }

    // MARK: Focus score

    func testFocusScoreRanges() {
        XCTAssertEqual(FocusScore(duration: 3600, pickups: 20, lateNight: 0).value, 100)
        XCTAssertEqual(FocusScore(duration: 30 * 60, pickups: 5, lateNight: 0).value, 100)
        XCTAssertEqual(FocusScore(duration: 6 * 3600, pickups: 150, lateNight: 3600).value, 0)
        XCTAssertEqual(FocusScore(duration: 3.5 * 3600, pickups: 85, lateNight: 30 * 60).value, 50)
        XCTAssertEqual(FocusScore.band(for: 75), .strong)
        XCTAssertEqual(FocusScore.band(for: 74), .good)
        XCTAssertEqual(FocusScore.band(for: 49), .fair)
        XCTAssertEqual(FocusScore.band(for: 24), .low)
        let average = FocusScore.average([FocusScore(duration: 3600, pickups: 20, lateNight: 0),
                                          FocusScore(duration: 6 * 3600, pickups: 150, lateNight: 3600)])
        XCTAssertEqual(average?.value, 50)
    }

    func testFocusScoreForADay() throws {
        let data = history()
        let score = try XCTUnwrap(data.focusScore(for: date(2026, 11, 28)))
        // 3h 8m, 40 pickups, 35 min after bedtime.
        let expected = (1 - (188.0 / 60 - 1) / 5) * 50 + (1 - 20.0 / 130) * 30 + (1 - 35.0 / 60) * 20
        XCTAssertEqual(score.value, Int(expected.rounded()))
        XCTAssertNil(data.focusScore(for: date(2026, 12, 3)), "Today isn't over")
        XCTAssertEqual(data.finishedRhythmDays.last, date(2026, 12, 2))
        XCTAssertEqual(data.finishedRhythmDays.count, 7)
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
        try render("habits-today-dark", TodayPageContent(usage: usage, fixedNow: now), width: 390, size: .large)
        try render("habits-today-se-dark", TodayPageContent(usage: usage, fixedNow: now), width: 320, size: .large)
        try render("habits-cards-ax3-dark", VStack(spacing: 20) {
            FocusScoreCard(data: data, scope: .yesterday)
            SessionStyleCard(data: data, scope: .today)
            LateNightCard(data: data)
        }.padding(.horizontal, Theme.pagePadding), width: 375, size: .accessibility3)
        try render("habits-history-dark", HistoryPageContent(data: data), width: 390, size: .large)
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
