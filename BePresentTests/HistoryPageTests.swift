import SwiftUI
import UIKit
import XCTest

/// History: 4-week coverage, averages and time-of-day blocks, plus snapshots
/// with sample data. Real Screen Time data needs a physical iPhone.
@MainActor
final class HistoryPageTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    /// Data from Mon Nov 16 to Thu Dec 3, 3 PM. Nov 25 has no segments but
    /// Screen Time updated past it, so it is a confirmed zero.
    private func sample(goal: TimeInterval? = 3 * 3600) -> HistoryData {
        let now = date(2026, 12, 3, 15)
        var hours: [HourEntry] = []
        var day = date(2026, 11, 16)
        var index = 0
        while day <= now {
            defer {
                day = calendar.date(byAdding: .day, value: 1, to: day)!
                index += 1
            }
            if calendar.component(.day, from: day) == 25 { continue }
            let scale = 1 + Double(index % 4) * 0.25
            for (hour, minutes, pickups) in [(1, 10, 1), (8, 30, 5), (13, 45, 6), (20, 60, 8)] {
                let start = calendar.date(byAdding: .hour, value: hour, to: day)!
                hours.append(HourEntry(start: start, duration: Double(minutes) * 60 * scale, pickups: pickups))
            }
        }
        return HistoryData(now: now, hours: hours, lastUpdated: now,
                           screenTimeGoal: goal, pickupGoal: 20, calendar: calendar)
    }

    func testFourMondayWeeks() {
        let data = sample()
        XCTAssertEqual(data.weeks.count, 4)
        XCTAssertEqual(data.weeks.first?.start, date(2026, 11, 9))
        XCTAssertEqual(data.weeks.last?.end, date(2026, 12, 7))
        XCTAssertEqual(data.days.count, 28)
    }

    func testDayStates() {
        let data = sample()
        XCTAssertEqual(data.day(date(2026, 11, 10)), .unavailable, "Before Screen Time's history")
        XCTAssertEqual(data.day(date(2026, 11, 25)), .value(duration: 0, pickups: 0), "Confirmed zero")
        XCTAssertEqual(data.day(date(2026, 12, 4)), .future)
        // Today so far: entries at 1 AM, 8 AM and 1 PM, but not 8 PM.
        guard case let .value(_, pickups) = data.day(date(2026, 12, 3)) else { return XCTFail("Today has data") }
        XCTAssertEqual(pickups, 12)
    }

    func testAveragesUseFullDaysOnly() throws {
        let data = sample()
        let full = data.completedDays()
        XCTAssertEqual(full.count, 17, "Nov 16 to Dec 2, today left out")
        XCTAssertFalse(full.contains(date(2026, 12, 3)))
        let average = try XCTUnwrap(data.dailyAverage())
        // 16 days with 20 pickups and one zero day.
        XCTAssertEqual(average.pickups, 320.0 / 17, accuracy: 0.001)

        // The four blocks add back up to the daily average.
        let parts = DayPart.allCases.map { data.partAverage($0) }
        XCTAssertEqual(parts.compactMap(\.duration).reduce(0, +), average.duration, accuracy: 0.001)
        XCTAssertEqual(data.partAverage(.overnight).pickups, Int((16.0 / 17).rounded()))

        // A week before Screen Time's history has no average.
        XCTAssertNil(data.dailyAverage(over: data.days(in: data.weeks[0])))
    }

    func testBusiestHourAndLastSevenDays() {
        let data = sample()
        // 8 PM has 8 pickups on each of the 16 full days with data.
        XCTAssertEqual(data.busiestHour.hours, [20])
        XCTAssertEqual(data.busiestHour.dayCount, 17)
        XCTAssertEqual(data.busiestHour.averagePerDay, Int((128.0 / 17).rounded()))
        XCTAssertEqual(data.recentDays.count, 7)
        XCTAssertEqual(data.recentDays.first, date(2026, 11, 27))
        XCTAssertEqual(data.recentDays.last, date(2026, 12, 3), "Ends today")
    }

    func testNoData() {
        let data = HistoryData(now: date(2026, 12, 3, 15), hours: [], lastUpdated: nil, calendar: calendar)
        XCTAssertFalse(data.hasData)
        XCTAssertNil(data.dailyAverage())
        XCTAssertNil(data.partAverage(.morning).duration)
    }

    // MARK: Snapshots

    func testSnapshots() throws {
        let data = sample()
        try snapshot("history-dark", data: data, width: 375, size: .large, scheme: .dark)
        try snapshot("history-light-locked", data: data, width: 390, size: .large, scheme: .light,
                     selection: date(2026, 11, 25))
        try snapshot("history-xxxl-dark", data: data, width: 375, size: .xxxLarge, scheme: .dark)
        try snapshot("history-empty-dark",
                     data: HistoryData(now: date(2026, 12, 3, 15), hours: [], lastUpdated: nil, calendar: calendar),
                     width: 375, size: .large, scheme: .dark)
    }

    private func snapshot(_ name: String, data: HistoryData, width: CGFloat, size: DynamicTypeSize,
                          scheme: ColorScheme, selection: Date? = nil) throws {
        let view = HistoryPageContent(data: data, initialSelection: selection)
            .bePresentAppearance()
            .frame(width: width)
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
