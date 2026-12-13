import SwiftUI
import UIKit
import XCTest

/// Checks the Today page's goal rings and hour states, and renders snapshots
/// of it with sample data. Real Screen Time data needs a physical iPhone.
@MainActor
final class TodayPageTests: XCTestCase {
    private let calendar = Calendar.current
    private lazy var dayStart = calendar.startOfDay(for: Date())

    private func time(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(byAdding: .minute, value: hour * 60 + minute, to: dayStart)!
    }

    /// Mirrors the reference: 2h 10m and `pickups` pickups by 2:35 pm, with
    /// 1 pm a confirmed zero.
    private func sampleUsage(now: Date, screenGoal: Int? = 180, pickupGoal: Int? = 30, pickups: Int = 24) -> TodayUsage {
        let minutes = [0, 0, 0, 0, 0, 0, 4, 8, 16, 10, 21, 17, 20, 0, 18]
        let counts = [0, 0, 0, 0, 0, 0, 1, 2, 3, 2, 4, 3, 3, 0, 2]  // 20 in all
        var hours: [Int: TimeInterval] = [:]
        var hourPickups: [Int: Int] = [:]
        for hour in 0...calendar.component(.hour, from: now) where hour < minutes.count {
            hours[hour] = Double(minutes[hour] * 60)
            hourPickups[hour] = counts[hour]
        }
        hours[13] = nil  // Missing segment, but Screen Time updated past it.
        hourPickups[13] = nil
        hours[12] = 20 * 60 + 16 * 60  // keep the total at 2h 10m
        hourPickups[8, default: 0] += pickups - 20
        return TodayUsage(dayStart: dayStart, hours: hours, hourPickups: hourPickups, lastUpdated: now,
                          busiestHour: BusiestHour(hourPickups: [8: 42, 12: 35, 21: 28], dayCount: 7),
                          screenTimeGoal: screenGoal.map { TimeInterval($0 * 60) },
                          pickupGoal: pickupGoal)
    }

    // MARK: Rings

    func testScreenTimeRing() {
        let goal = TimeInterval(3 * 3600)
        let used = GoalRingState(actual: TimeInterval(2 * 3600 + 10 * 60), goal: goal)
        XCTAssertEqual(used.level, .under)
        XCTAssertEqual(used.remainingFraction, 1 - 130.0 / 180.0, accuracy: 0.0001)  // about 28%
        XCTAssertEqual(compactDuration(TimeInterval(2 * 3600 + 10 * 60)), "2h 10m")
        XCTAssertEqual(compactDuration(45 * 60), "45m")

        XCTAssertEqual(GoalRingState(actual: TimeInterval(2 * 3600 + 23 * 60 + 59), goal: goal).level, .under)
        XCTAssertEqual(GoalRingState(actual: TimeInterval(2 * 3600 + 24 * 60), goal: goal).level, .near)

        let limit = GoalRingState(actual: goal, goal: goal)
        XCTAssertEqual(limit.level, .near)
        XCTAssertTrue(limit.atLimit)
        XCTAssertEqual(limit.remainingFraction, 0)
        XCTAssertEqual(limit.trackColor, Theme.amber)

        let over = GoalRingState(actual: goal + 1, goal: goal)
        XCTAssertEqual(over.level, .over)
        XCTAssertEqual(over.remainingFraction, 0)
        XCTAssertEqual(over.trackColor, Theme.red)
    }

    func testPickupRing() {
        XCTAssertEqual(GoalRingState(actual: 23, goal: 30).level, .under)
        XCTAssertEqual(GoalRingState(actual: 24, goal: 30).level, .near)
        XCTAssertEqual(GoalRingState(actual: 30, goal: 30).level, .near)
        XCTAssertTrue(GoalRingState(actual: 30, goal: 30).atLimit)
        XCTAssertEqual(GoalRingState(actual: 31, goal: 30).level, .over)
        XCTAssertEqual(GoalRingState(actual: 31, goal: 30).spokenStatus, "over daily goal")
        XCTAssertEqual(GoalRingState(actual: 0, goal: 30).remainingFraction, 1, "Full at zero usage")
    }

    func testClearedGoalIsNeutral() {
        let state = GoalRingState(actual: 50, goal: nil)
        XCTAssertEqual(state.level, .noGoal)
        XCTAssertEqual(state.trackColor, Theme.track)
        XCTAssertEqual(GoalRingState(actual: 50, goal: 0).level, .noGoal)
    }

    func testRingsAreIndependent() {
        let usage = sampleUsage(now: time(14, 35), pickups: 31)
        XCTAssertEqual(GoalRingState(actual: Double(usage.pickups!), goal: Double(usage.pickupGoal!)).level, .over)
        XCTAssertEqual(GoalRingState(actual: usage.total, goal: usage.screenTimeGoal).level, .under)
    }

    // MARK: Hours

    func testAcceptanceAt235pm() {
        let now = time(14, 35)
        let clock = HourClock(now: now, usage: sampleUsage(now: now))

        XCTAssertEqual(clock.phase(of: 13), .completed)
        XCTAssertEqual(clock.duration(of: 13), 0, "A completed hour Screen Time has updated past reads 0 min")
        XCTAssertEqual(usageMinutes(clock.duration(of: 13)!), "0 min")
        XCTAssertEqual(hourText(13, uppercase: false), "1 pm")

        XCTAssertEqual(clock.phase(of: 14), .current)
        XCTAssertEqual(clock.duration(of: 14), 18 * 60)

        for hour in 15..<24 {
            XCTAssertEqual(clock.phase(of: hour), .future, "\(hour) should be upcoming")
            XCTAssertNil(clock.duration(of: hour), "\(hour) must not show a value")
        }
    }

    func testBorderMovesAt3pm() {
        let clock = HourClock(now: time(15, 0), usage: sampleUsage(now: time(14, 35)))
        XCTAssertEqual(clock.phase(of: 14), .completed)
        XCTAssertEqual(clock.phase(of: 15), .current)
        XCTAssertEqual(clock.phase(of: 16), .future)
    }

    func testNoZeroWithoutData() {
        let now = time(14, 35)
        let sample = sampleUsage(now: now)
        let usage = TodayUsage(dayStart: sample.dayStart, hours: sample.hours, hourPickups: sample.hourPickups,
                               lastUpdated: time(12, 10))
        let clock = HourClock(now: now, usage: usage)
        XCTAssertNil(clock.duration(of: 13), "Hour after Screen Time's last update has no data yet")
        XCTAssertNil(clock.pickups(of: 13), "Pickups are never guessed for an hour without data")
    }

    func testHourlyPickups() {
        let now = time(14, 35)
        let clock = HourClock(now: now, usage: sampleUsage(now: now))
        XCTAssertEqual(clock.pickups(of: 8), 7)
        XCTAssertEqual(clock.pickups(of: 13), 0, "Confirmed zero")
        XCTAssertEqual(clock.pickups(of: 14), 2, "So far in the current hour")
        XCTAssertEqual(pickupText(1), "1 pickup")
        XCTAssertEqual(pickupText(5), "5 pickups")
        XCTAssertEqual((0..<24).compactMap { clock.pickups(of: $0) }.reduce(0, +), 24, "Hours add up to the ring")
    }

    // MARK: Busiest hour

    func testBusiestHour() {
        let busiest = BusiestHour(hourPickups: [8: 42, 12: 35, 21: 28], dayCount: 7)
        XCTAssertEqual(busiest.hours, [8])
        XCTAssertEqual(busiest.averagePerDay, 6)

        let tied = BusiestHour(hourPickups: [9: 14, 20: 14], dayCount: 7)
        XCTAssertEqual(tied.hours, [9, 20], "Ties listed earliest first")
        XCTAssertEqual(tied.averagePerDay, 2)

        XCTAssertEqual(BusiestHour(hourPickups: [:], dayCount: 0).hours, [])
        XCTAssertNil(BusiestHour(hourPickups: [3: 0], dayCount: 7).averagePerDay, "No pickups, no busiest hour")
    }

    func testTimeOfDayIsTheDefault() {
        XCTAssertEqual(BreakdownMode.timeOfDay, TodayPageContent.defaultMode)
    }

    // MARK: Time of day

    func testDayPartsCoverEachHourOnce() {
        let hours = DayPart.allCases.flatMap(\.hours).sorted()
        XCTAssertEqual(hours, Array(0..<24))
        XCTAssertEqual(DayPart.afternoon.hours.first, 12, "Noon belongs to Afternoon")
        XCTAssertEqual(DayPart.overnight.hours, Array(0..<6), "Overnight is midnight to 6 AM of the displayed date")
        XCTAssertEqual(DayPart.allCases, [.overnight, .morning, .afternoon, .evening], "Chronological, left to right")
        XCTAssertEqual(DayPart.overnight.title, "Overnight")
        XCTAssertEqual(DayPart.overnight.range, "Midnight–6 AM")
        XCTAssertEqual(DayPart.morning.range, "6 AM–Noon")
        XCTAssertEqual(DayPart.afternoon.range, "Noon–6 PM")
        XCTAssertEqual(DayPart.evening.range, "6 PM–Midnight")
        for hour in 0..<24 {
            XCTAssertTrue(DayPart(hour: hour).hours.contains(hour))
        }
    }

    func testTimeOfDayTotalsMatchHourly() {
        let now = time(14, 35)
        let usage = sampleUsage(now: now)
        let clock = HourClock(now: now, usage: usage)

        let night = clock.summary(of: .overnight)
        XCTAssertEqual(night.phase, .completed)
        XCTAssertEqual(night.duration, 0, "Confirmed zero, not a dash")
        XCTAssertEqual(night.pickups, 0)

        let morning = clock.summary(of: .morning)
        XCTAssertEqual(morning.duration, 76 * 60)
        XCTAssertEqual(morning.pickups, 19)

        let afternoon = clock.summary(of: .afternoon)
        XCTAssertEqual(afternoon.phase, .current)
        XCTAssertEqual(afternoon.duration, 54 * 60, "So far")
        XCTAssertEqual(afternoon.pickups, 5)

        let evening = clock.summary(of: .evening)
        XCTAssertEqual(evening, DayPartSummary(phase: .future, duration: nil, pickups: nil))

        let parts = DayPart.allCases.map { clock.summary(of: $0) }
        XCTAssertEqual(parts.compactMap(\.duration).reduce(0, +), usage.total)
        XCTAssertEqual(parts.compactMap(\.pickups).reduce(0, +), usage.pickups)
    }

    func testPartDurationsSumBeforeRounding() {
        // Six hours of 30.5 s each: 3 minutes in all, though each hour rounds to 0.
        var hours: [Int: TimeInterval] = [:]
        for hour in 6..<12 { hours[hour] = 30.5 }
        let usage = TodayUsage(dayStart: dayStart, hours: hours, hourPickups: [:], lastUpdated: time(23, 0))
        let morning = HourClock(now: time(23, 0), usage: usage).summary(of: .morning)
        XCTAssertEqual(partDuration(morning.duration!), "3 min")
        XCTAssertEqual(partDuration(16 * 60), "16 min")
        XCTAssertEqual(partDuration(3 * 3600 + 24 * 60), "3h 24m")
    }

    func testHourLabels() {
        XCTAssertEqual(hourText(0, uppercase: false), "12 am")
        XCTAssertEqual(hourText(9, uppercase: false), "9 am")
        XCTAssertEqual(hourText(12, uppercase: false), "12 pm")
        XCTAssertEqual(hourText(14, uppercase: true), "2 PM")
    }

    // MARK: Snapshots

    func testSnapshots() throws {
        let now = time(14, 35)
        var base = sampleUsage(now: now)
        base.shortVideos = ShortVideoTime(appTime: ["TikTok": 38 * 60, "Instagram": 21 * 60, "YouTube": 12 * 60])
        XCTAssertEqual(compactDuration(base.total), "2h 10m")
        try snapshot("compact-dark", usage: base, now: now, width: 375, size: .large, scheme: .dark)
        // The phone in Light appearance: still black and green.
        try snapshot("compact-light-locked", usage: base, now: now, width: 375, size: .large, scheme: .light)
        try snapshot("time-of-day-dark", usage: base, now: now, width: 375, size: .large, scheme: .dark, mode: .timeOfDay)
        try snapshot("se-dark", usage: base, now: now, width: 320, size: .large, scheme: .dark)
        try snapshot("compact-xxxl-dark", usage: base, now: now, width: 375, size: .xxxLarge, scheme: .dark)
        try snapshot("compact-ax3-dark", usage: base, now: now, width: 375, size: .accessibility3, scheme: .dark)
        try snapshot("compact-9am-selected-dark", usage: base, now: now, width: 375, size: .large, scheme: .dark,
                     selection: 9, mode: .hourly)
        try snapshot("hourly-dark", usage: base, now: now, width: 375, size: .large, scheme: .dark, mode: .hourly)
        var withCalendar = base
        withCalendar.history = HistoryData(
            now: now,
            hours: (1...20).flatMap { daysBack -> [HourEntry] in
                let day = calendar.date(byAdding: .day, value: -daysBack, to: dayStart)!
                return [9, 13, 20].map { hour in
                    HourEntry(start: calendar.date(byAdding: .hour, value: hour, to: day)!,
                              duration: Double(20 + (daysBack * 7) % 50) * 60, pickups: 4)
                }
            },
            lastUpdated: now, screenTimeGoal: 3 * 3600)
        try snapshot("today-with-calendar-dark", usage: withCalendar, now: now, width: 390, size: .large, scheme: .dark)
        try snapshot("over-and-at-limit-dark",
                     usage: sampleUsage(now: now, screenGoal: 130, pickupGoal: 20, pickups: 24),
                     now: now, width: 375, size: .large, scheme: .dark)
        try snapshot("no-goals-dark", usage: sampleUsage(now: now, screenGoal: nil, pickupGoal: nil),
                     now: now, width: 375, size: .large, scheme: .dark)
        try snapshot("pro-max-dark", usage: base, now: now, width: 430, size: .large, scheme: .dark)
        var details = fullUsage(now: now)
        details.shortVideos = ShortVideoTime(appTime: ["TikTok": 38 * 60, "YouTube web": 17 * 60, "Instagram": 21 * 60])
        try snapshot("details-dark", usage: details, now: now, width: 393, size: .large, scheme: .dark,
                     section: .details)
        for screen in Self.screens {
            for mode in [BreakdownMode.timeOfDay, .hourly] {
                try snapshot("overview-\(screen.name)-\(mode == .hourly ? "hourly" : "timeofday")",
                             usage: fullUsage(now: now), now: now, width: screen.width, size: .large,
                             scheme: .dark, mode: mode, availableHeight: screen.height)
            }
        }
    }

    /// Visible height of the Today page (screen less status bar and tab bar).
    private static let screens: [(name: String, width: CGFloat, height: CGFloat)] = [
        ("se", 375, 598),
        ("mini", 375, 679),
        ("iphone16", 393, 710),
        ("promax", 430, 790),
    ]

    /// The sample day with a week of history behind it, so the tiles show.
    private func fullUsage(now: Date) -> TodayUsage {
        var usage = sampleUsage(now: now)
        let today = usage.hours.map { hour, duration in
            HourEntry(start: calendar.date(byAdding: .hour, value: hour, to: dayStart)!, duration: duration,
                      pickups: usage.hourPickups[hour] ?? 0)
        }
        let past = (1...7).flatMap { daysBack -> [HourEntry] in
            let day = calendar.date(byAdding: .day, value: -daysBack, to: dayStart)!
            return [8, 12, 21].map { hour in
                HourEntry(start: calendar.date(byAdding: .hour, value: hour, to: day)!, duration: 30 * 60, pickups: 5)
            }
        }
        usage.history = HistoryData(now: now, hours: today + past, lastUpdated: now, screenTimeGoal: 3 * 3600)
        usage.topApps = TopApps([
            AppTotal(key: .name("Instagram"), name: "Instagram", duration: 41 * 60),
            AppTotal(key: .name("Safari"), name: "Safari", duration: 27 * 60),
            AppTotal(key: .name("Messages"), name: "Messages", duration: 18 * 60),
            AppTotal(key: .name("Mail"), name: "Mail", duration: 9 * 60),
        ])
        return usage
    }

    /// Overview fits each iPhone's visible height without scrolling.
    func testOverviewFitsOneScreen() throws {
        let now = time(14, 35)
        for screen in Self.screens {
            for mode in [BreakdownMode.timeOfDay, .hourly] {
                let view = TodayPageContent(usage: fullUsage(now: now), fixedNow: now, availableHeight: screen.height,
                                            initialMode: mode)
                    .bePresentAppearance()
                    .frame(width: screen.width)
                    .environment(\.dynamicTypeSize, .large)
                let height = UIHostingController(rootView: view)
                    .sizeThatFits(in: CGSize(width: screen.width, height: .infinity)).height
                print("OVERVIEW-HEIGHT \(screen.name) \(mode): \(Int(height)) of \(Int(screen.height))")
                XCTAssertLessThanOrEqual(height, screen.height, "\(screen.name) \(mode) scrolls")
            }
        }
    }

    // MARK: Details

    func testPickupsByHourAndTopApps() {
        let usage = sampleUsage(now: time(14, 35))
        XCTAssertEqual(mostPickupsHourToday(usage), 8, "8 AM has 3 + 4 extra pickups")
        XCTAssertNil(mostPickupsHourToday(TodayUsage(dayStart: dayStart, hours: [:], hourPickups: [:], lastUpdated: nil)))
        let top = TopApps([
            AppTotal(key: .name("A"), name: "A", duration: 10 * 60),
            AppTotal(key: .name("B"), name: "B", duration: 40 * 60),
            AppTotal(key: .name("C"), name: "C", duration: 30),
            AppTotal(key: .name("D"), name: "D", duration: 20 * 60),
            AppTotal(key: .name("E"), name: "E", duration: 5 * 60),
        ])
        XCTAssertEqual(top.apps.map(\.name), ["B", "D", "A"])
        XCTAssertEqual(usageMinutesShort(132 * 60), "132 min")
    }

    func testShortVideoWebsites() {
        XCTAssertEqual(ShortVideoApps.name(webDomain: "m.youtube.com"), "YouTube web")
        XCTAssertEqual(ShortVideoApps.name(webDomain: "www.TikTok.com"), "TikTok web")
        XCTAssertEqual(ShortVideoApps.name(webDomain: "instagram.com"), "Instagram web")
        XCTAssertEqual(ShortVideoApps.name(webDomain: "youtu.be"), "YouTube web")
        XCTAssertNil(ShortVideoApps.name(webDomain: "notyoutube.com"))
        XCTAssertNil(ShortVideoApps.name(webDomain: "apple.com"))
        XCTAssertNil(ShortVideoApps.name(webDomain: nil))
    }

    // MARK: Short videos

    func testShortVideoTime() {
        XCTAssertEqual(ShortVideoApps.name(bundleIdentifier: "com.zhiliaoapp.musically", displayName: nil), "TikTok")
        XCTAssertEqual(ShortVideoApps.name(bundleIdentifier: nil, displayName: "Instagram"), "Instagram")
        XCTAssertNil(ShortVideoApps.name(bundleIdentifier: "com.apple.mobilesafari", displayName: "Safari"))
        let time = ShortVideoTime(appTime: ["TikTok": 38 * 60, "Instagram": 21 * 60, "YouTube": 12 * 60])
        XCTAssertEqual(compactDuration(time.duration), "1h 11m")
        XCTAssertEqual(time.apps.map(\.name), ["TikTok", "Instagram", "YouTube"])
        XCTAssertEqual(ShortVideoTime(appTime: [:]).duration, 0)
        let many = ShortVideoTime(appTime: ["A": 50, "B": 40, "C": 30, "D": 20, "E": 10])
        XCTAssertEqual(many.barParts.map(\.name), ["A", "B", "C", "Other"])
        XCTAssertEqual(many.barParts.last?.duration, 30)
    }

    private func snapshot(_ name: String, usage: TodayUsage, now: Date, width: CGFloat,
                          size: DynamicTypeSize, scheme: ColorScheme, selection: Int? = nil,
                          mode: BreakdownMode = TodayPageContent.defaultMode, section: TodaySection = .overview,
                          availableHeight: CGFloat? = nil) throws {
        let view = TodayPageContent(usage: usage, fixedNow: now, availableHeight: availableHeight,
                                    initialSelection: selection, initialMode: mode, initialSection: section)
            .bePresentAppearance()
            .frame(width: width)
            .background(Theme.page)
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "Rendering \(name) failed")
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"], !directory.isEmpty {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try XCTUnwrap(image.pngData()).write(to: url)
        }
    }
}
