import SwiftUI
import UIKit
import XCTest

/// Apps page: period math, table totals, sorting and cell states, plus
/// snapshots with sample data. Real data needs a physical iPhone.
@MainActor
final class AppsPageTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let english = Locale(identifier: "en_US")

    // MARK: Periods

    func testWeekRunsMondayToSunday() {
        let week = UsagePeriod.containing(date(2026, 11, 26, 15), kind: .week, calendar: calendar)
        XCTAssertEqual(week.start, date(2026, 11, 23))
        XCTAssertEqual(week.end, date(2026, 11, 30))
        XCTAssertEqual(week.label(calendar: calendar, locale: english), "Nov 23–29, 2026")
    }

    func testLabelsAcrossBoundaries() {
        let crossMonth = UsagePeriod.containing(date(2026, 12, 2), kind: .week, calendar: calendar)
        XCTAssertEqual(crossMonth.label(calendar: calendar, locale: english), "Nov 30 – Dec 6, 2026")
        let crossYear = UsagePeriod.containing(date(2026, 12, 30), kind: .week, calendar: calendar)
        XCTAssertEqual(crossYear.label(calendar: calendar, locale: english), "Dec 28, 2026 – Jan 3, 2027")
        XCTAssertEqual(UsagePeriod.containing(date(2026, 11, 5), kind: .month, calendar: calendar)
            .label(calendar: calendar, locale: english), "November 2026")
        XCTAssertEqual(UsagePeriod.containing(date(2026, 11, 5), kind: .year, calendar: calendar)
            .label(calendar: calendar, locale: english), "2026")
    }

    func testNavigationAndSwitching() {
        let now = date(2026, 12, 4, 10)
        let week = UsagePeriod.containing(date(2026, 11, 25), kind: .week, calendar: calendar)
        XCTAssertEqual(week.shifted(by: 1, calendar: calendar).start, date(2026, 11, 30))
        XCTAssertEqual(week.shifted(by: -5, calendar: calendar).start, date(2026, 10, 19))

        let month = week.switched(to: .month, now: now, calendar: calendar)
        XCTAssertEqual(month.start, date(2026, 11, 1))
        let year = month.switched(to: .year, now: now, calendar: calendar)
        XCTAssertEqual(year.start, date(2026, 1, 1))

        // Month lengths and leap years.
        XCTAssertEqual(calendar.dateComponents([.day], from: UsagePeriod.containing(date(2028, 2, 10), kind: .month, calendar: calendar).start,
                                               to: UsagePeriod.containing(date(2028, 2, 10), kind: .month, calendar: calendar).end).day, 29)
        XCTAssertEqual(UsagePeriod.containing(date(2026, 12, 15), kind: .month, calendar: calendar).shifted(by: 1, calendar: calendar).start,
                       date(2027, 1, 1))

        // Forward stops at the current period.
        let thisWeek = UsagePeriod.containing(now, kind: .week, calendar: calendar)
        XCTAssertFalse(thisWeek.canGoForward(now: now))
        XCTAssertTrue(thisWeek.shifted(by: -1, calendar: calendar).canGoForward(now: now))
        XCTAssertFalse(UsagePeriod.containing(now, kind: .year, calendar: calendar).canGoForward(now: now))
    }

    func testDaylightSavingWeekHasSevenDays() {
        // US clocks change on Nov 1, 2026.
        let week = UsagePeriod.containing(date(2026, 11, 1, 12), kind: .week, calendar: calendar)
        let table = UsageTable<String>(period: week, now: date(2026, 12, 4), usage: [:], names: [:],
                                       coveredDays: [], calendar: calendar)
        XCTAssertEqual(table.columns.count, 7)
    }

    // MARK: Table

    private func sampleWeek(now: Date) -> UsageTable<String> {
        let week = UsagePeriod.containing(date(2026, 11, 23), kind: .week, calendar: calendar)
        let days = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: week.start)! }
        func row(_ minutes: [Int]) -> [Date: TimeInterval] {
            Dictionary(uniqueKeysWithValues: zip(days, minutes.map { TimeInterval($0 * 60) }).filter { $0.1 > 0 })
        }
        let usage: [String: [Date: TimeInterval]] = [
            "Safari": row([30, 25, 35, 20, 40, 25, 35]),
            "YouTube": row([20, 15, 25, 10, 35, 20, 15]),
            "Maps": row([0, 10, 5, 0, 15, 20, 5]),
            "Notes": row([0, 0, 0, 0, 0, 0, 0]),
            "Clock": [days[2]: 30],  // Brief, one day only.
            "Books": row([0, 0, 0, 0, 0, 0, 55]),
            "Atlas": row([0, 0, 0, 0, 0, 0, 55]),
        ]
        return UsageTable(period: week, now: now, usage: usage,
                          names: Dictionary(uniqueKeysWithValues: usage.keys.map { ($0, $0) }),
                          coveredDays: Set(days), calendar: calendar)
    }

    func testTotalsAndSorting() {
        let table = sampleWeek(now: date(2026, 12, 4))
        let safari = table.rows.first { $0.key == "Safari" }!
        XCTAssertEqual(safari.total, TimeInterval(210 * 60))
        XCTAssertEqual(shortDuration(safari.total), "3h 30m")
        XCTAssertEqual(table.rows.map(\.key), ["Safari", "YouTube", "Atlas", "Books", "Maps", "Clock"],
                       "Highest total first, name breaks ties, and apps with no usage are left out")
        let clock = table.rows.first { $0.key == "Clock" }!
        XCTAssertEqual(shortDuration(clock.total), "<1m")
        XCTAssertEqual(table.rows.first { $0.key == "Maps" }!.cells[0], .value(0), "Confirmed zero")
    }

    func testFutureTodayAndUnavailable() {
        let now = date(2026, 11, 26, 15)  // Thursday
        let week = UsagePeriod.containing(now, kind: .week, calendar: calendar)
        let days = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: week.start)! }
        let usage = ["Safari": [days[1]: TimeInterval(600), days[3]: 300]]
        // Monday has no data; Tue–Thu do.
        let table = UsageTable(period: week, now: now, usage: usage, names: ["Safari": "Safari"],
                               coveredDays: Set(days[1...3]), calendar: calendar)
        let cells = table.rows[0].cells
        XCTAssertEqual(cells[0], .unavailable)
        XCTAssertEqual(cells[2], .value(0))
        XCTAssertEqual(cells[3], .value(300), "Today shows usage so far")
        XCTAssertEqual(cells[4], .future)
        XCTAssertEqual(cells[6], .future)
        XCTAssertTrue(table.isPartial)
    }

    func testYearSumsMonths() {
        let now = date(2026, 12, 4, 9)
        let year = UsagePeriod.containing(now, kind: .year, calendar: calendar)
        let usage = ["Safari": [date(2026, 11, 1): TimeInterval(3_600), date(2026, 11, 20): 1_800,
                                date(2026, 12, 1): 600]]
        let covered = Set((0..<30).map { calendar.date(byAdding: .day, value: -$0, to: date(2026, 12, 4))! })
        let table = UsageTable(period: year, now: now, usage: usage, names: [:], coveredDays: covered, calendar: calendar)
        XCTAssertEqual(table.columns.count, 12)
        let cells = table.rows[0].cells
        XCTAssertEqual(cells[0], .unavailable, "January is outside Screen Time's history")
        XCTAssertEqual(cells[10], .value(1_800), "Only November days iOS still has count")
        XCTAssertTrue(table.columns[10].isPartial)
        XCTAssertEqual(cells[11], .value(600))
        XCTAssertEqual(table.rows[0].total, 2_400)
        XCTAssertTrue(table.isPartial)
    }

    func testDurationLabels() {
        XCTAssertEqual(shortDuration(5 * 60), "5m")
        XCTAssertEqual(shortDuration(45 * 60), "45m")
        XCTAssertEqual(shortDuration(3_600), "1h")
        XCTAssertEqual(shortDuration(75 * 60), "1h 15m")
        XCTAssertEqual(shortDuration(20), "<1m")
        XCTAssertEqual(shortDuration(0), "0m")
    }

    // MARK: Snapshots

    func testSnapshots() throws {
        let sample = sampleWeek(now: date(2026, 12, 4))
        // Re-key the sample to app identities by name for rendering.
        let week = sample.period
        let days = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: week.start)! }
        func row(_ minutes: [Int]) -> [Date: TimeInterval] {
            Dictionary(uniqueKeysWithValues: zip(days, minutes.map { TimeInterval($0 * 60) }))
        }
        let apps: [(String, [Int])] = [
            ("Safari", [30, 25, 35, 20, 40, 25, 35]), ("YouTube", [20, 15, 25, 10, 35, 20, 15]),
            ("Instagram", [15, 10, 20, 15, 10, 20, 15]), ("Messages", [10, 10, 5, 15, 10, 10, 10]),
            ("Maps", [0, 10, 5, 0, 15, 20, 5]), ("Mail", [5, 10, 5, 10, 5, 5, 5]),
            ("Chess", [5, 0, 5, 10, 0, 10, 5]), ("Notes", [0, 5, 0, 5, 5, 0, 5]),
            ("A very long app name indeed", [75, 0, 0, 0, 0, 0, 0]),
        ]
        var usage: [AppIdentity: [Date: TimeInterval]] = [:]
        var names: [AppIdentity: String] = [:]
        for (name, minutes) in apps {
            usage[.name(name)] = row(minutes)
            names[.name(name)] = name
        }
        let weekTable = UsageTable(period: week, now: date(2026, 12, 4), usage: usage, names: names,
                                   coveredDays: Set(days), calendar: calendar)
        try snapshot("apps-week-dark", table: weekTable, width: 390, size: .large, scheme: .dark)
        try snapshot("apps-week-compact-dark", table: weekTable, width: 375, size: .large, scheme: .dark)
        try snapshot("apps-week-xxxl-dark", table: weekTable, width: 390, size: .xxxLarge, scheme: .dark)
        // The phone in Light appearance: still black and green.
        try snapshot("apps-week-light-locked", table: weekTable, width: 390, size: .large, scheme: .light)

        let thisWeek = UsagePeriod.containing(date(2026, 12, 3, 15), kind: .week, calendar: calendar)
        let thisDays = (0..<7).map { calendar.date(byAdding: .day, value: $0, to: thisWeek.start)! }
        let current = UsageTable<AppIdentity>(period: thisWeek, now: date(2026, 12, 3, 15),
                                 usage: [.name("Safari"): [thisDays[0]: 1_800, thisDays[2]: 900]],
                                 names: [.name("Safari"): "Safari"],
                                 coveredDays: Set(thisDays[1...2]), calendar: calendar)
        try snapshot("apps-week-partial-future-dark", table: current, width: 390, size: .large, scheme: .dark)
    }

    private func snapshot(_ name: String, table: UsageTable<AppIdentity>, width: CGFloat,
                          size: DynamicTypeSize, scheme: ColorScheme) throws {
        let view = UsageGrid(table: table, fixedWidth: width)
            .bePresentAppearance()
            .frame(width: width, height: 620, alignment: .top)
            .background(Theme.page)
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme)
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
