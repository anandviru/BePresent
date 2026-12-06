import SwiftUI
import UIKit
import XCTest

/// Apps Summary and Monthly tabs: ordering, per-day math, weekly averages,
/// parts of the day, the treemap layout, plus snapshots with sample data.
/// Real data needs a physical iPhone.
@MainActor
final class AppsOverviewTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = UsagePeriod.calendar
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func app(_ name: String, minutes: Double, opens: Int = 0) -> AppTotal {
        AppTotal(key: .name(name), name: name, duration: minutes * 60, opens: opens)
    }

    private var summary: AppsSummary {
        AppsSummary(
            today: [app("Safari", minutes: 22, opens: 11), app("Instagram", minutes: 54, opens: 18),
                    app("YouTube", minutes: 41, opens: 4), app("WhatsApp", minutes: 18, opens: 9),
                    app("Messages", minutes: 9, opens: 6), app("Notes", minutes: 3, opens: 1),
                    app("Clock", minutes: 0, opens: 1)],
            apps: [app("Instagram", minutes: 70 * 28), app("YouTube", minutes: 52 * 28),
                   app("WhatsApp", minutes: 31 * 28), app("Safari", minutes: 24 * 28),
                   app("Messages", minutes: 12 * 28), app("Mail", minutes: 5 * 28),
                   app("Google Maps", minutes: 30), app("Wallet", minutes: 2), app("Clock", minutes: 0)],
            dayCount: 28)
    }

    /// Nov 6 to Dec 5, 2026 (Dec 5 is today, so not a full day).
    private var month: AppsMonth {
        let weights: [(String, Double, [DayPart: Double])] = [
            ("Instagram", 70, [.morning: 0.22, .afternoon: 0.24, .evening: 0.52, .overnight: 0.02]),
            ("YouTube", 52, [.morning: 0.06, .afternoon: 0.18, .evening: 0.73, .overnight: 0.03]),
            ("WhatsApp", 31, [.morning: 0.46, .afternoon: 0.33, .evening: 0.2, .overnight: 0.01]),
            ("Safari", 24, [.morning: 0.38, .afternoon: 0.4, .evening: 0.2, .overnight: 0.02]),
            ("Messages", 12, [.morning: 0.25, .afternoon: 0.3, .evening: 0.45]),
            ("Google Maps", 8, [.afternoon: 1]),
            ("Mail", 5, [.morning: 1]),
            ("Photos", 4, [.evening: 1]),
            ("Spotify", 3, [.morning: 1]),
            ("Clock", 1, [.overnight: 1]),
        ]
        let days = (0..<30).map { calendar.date(byAdding: .day, value: $0, to: date(2026, 11, 6))! }
        var daily: [AppIdentity: [Date: TimeInterval]] = [:]
        var parts: [AppIdentity: [DayPart: TimeInterval]] = [:]
        var names: [AppIdentity: String] = [:]
        for (name, minutes, split) in weights {
            let key = AppIdentity.name(name)
            names[key] = name
            for (index, day) in days.enumerated() {
                // A little slower each week, so the latest week shows a drop.
                daily[key, default: [:]][day] = minutes * 60 * (1.1 - Double(index / 7) * 0.05)
            }
            let total = daily[key]!.values.reduce(0, +)
            parts[key] = split.mapValues { $0 * total }
        }
        return AppsMonth(daily: daily, parts: parts, names: names,
                         fullDays: Set(days.dropLast()), calendar: calendar)
    }

    func testSummaryOrdering() {
        let summary = self.summary
        XCTAssertEqual(summary.today.map(\.name), ["Instagram", "YouTube", "Safari", "WhatsApp", "Messages"],
                       "Top 5 today, most first")
        XCTAssertEqual(summary.today[0].perOpen ?? 0, 3 * 60, accuracy: 0.001)
        XCTAssertEqual(summary.mostUsed.map(\.name), ["Instagram", "YouTube", "WhatsApp", "Safari", "Messages"])
        XCTAssertEqual(summary.leastUsed.map(\.name), ["Wallet", "Google Maps", "Mail"],
                       "Every other used app, least first; zero use is left out")
        XCTAssertEqual(summary.mostUsed.count + summary.leastUsed.count, summary.apps.count)
        XCTAssertEqual(summary.perDay(summary.apps[0]), 70 * 60, accuracy: 0.001)
    }

    func testDurations() {
        XCTAssertEqual(longDuration(80 * 60), "1 hr 20 min")
        XCTAssertEqual(longDuration(45 * 60), "45 min")
        XCTAssertEqual(longDuration(2 * 3_600), "2 hr")
    }

    func testTreemapBoxes() {
        let month = self.month
        let boxes = month.boxes
        XCTAssertEqual(boxes.count, AppsMonth.boxLimit + 1, "Top 5, then Other")
        XCTAssertNil(boxes.last?.app)
        XCTAssertEqual(boxes.last?.count, 5)
        XCTAssertEqual(boxes.map(\.share).reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertTrue(boxes.dropLast().allSatisfy { $0.share >= AppsMonth.minimumShare })
    }

    func testWeeklyAveragesAndParts() {
        let month = self.month
        let weeks = month.weeklyAverages(for: .name("Instagram"))
        XCTAssertEqual(weeks.count, AppsMonth.weekCount)
        XCTAssertEqual(weeks.last?.weekStart, date(2026, 11, 30), "Latest week starts Monday Nov 30")
        XCTAssertEqual(weeks.map(\.weekStart), weeks.map(\.weekStart).sorted())
        XCTAssertLessThan(AppsMonth.change(weeks) ?? 0, 0, "Use dropped")

        let shares = month.partShares(for: .name("YouTube"))
        XCTAssertEqual(shares.values.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(AppsMonth.partLabel(shares), "Mostly evenings")
        XCTAssertEqual(AppsMonth.partLabel(month.partShares(for: .name("Safari"))), "Mornings and afternoons")
    }

    func testSquarifyFillsTheRect() {
        let rect = CGRect(x: 0, y: 0, width: 318, height: 340)
        let values = month.boxes.map(\.duration)
        let frames = squarify(values, in: rect)
        XCTAssertEqual(frames.count, values.count)
        let total = values.reduce(0, +)
        for (frame, value) in zip(frames, values) {
            XCTAssertEqual(Double(frame.width * frame.height), value / total * Double(rect.width * rect.height),
                           accuracy: 1, "Area in proportion to time")
            XCTAssertTrue(rect.insetBy(dx: -0.5, dy: -0.5).contains(frame), "Inside the card")
        }
        XCTAssertEqual(squarify([], in: rect), [])
    }

    func testSnapshots() throws {
        try snapshot("apps-summary-dark", width: 390, AppsSummaryContent(summary: summary))
        try snapshot("apps-summary-least-dark", width: 390,
                     AppsSummaryContent(summary: summary, initialFilter: .leastUsed))
        try snapshot("apps-summary-se-dark", width: 320, AppsSummaryContent(summary: summary))
        try snapshot("apps-month-dark", width: 390, AppsMonthContent(month: month))
        try snapshot("apps-month-se-dark", width: 320, AppsMonthContent(month: month))
    }

    private func snapshot<Content: View>(_ name: String, width: CGFloat, _ content: Content) throws {
        let view = content
            .bePresentAppearance()
            .frame(width: width, alignment: .top)
            .background(Theme.page)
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
