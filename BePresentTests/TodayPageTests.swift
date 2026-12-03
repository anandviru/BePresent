import SwiftUI
import UIKit
import XCTest

/// Checks the Today page's hour states and renders snapshots of it with sample
/// data. Real Screen Time data needs a physical iPhone; these use made-up
/// numbers to check layout and the 2:35 pm acceptance case.
@MainActor
final class TodayPageTests: XCTestCase {
    private let calendar = Calendar.current
    private lazy var dayStart = calendar.startOfDay(for: Date())

    private func time(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(byAdding: .minute, value: hour * 60 + minute, to: dayStart)!
    }

    private func sampleUsage(now: Date, zeroAt: Set<Int> = [13]) -> TodayUsage {
        let minutes = [4, 0, 0, 0, 0, 2, 8, 15, 23, 27, 34, 30, 29, 22, 18]
        var hours: [Int: TimeInterval] = [:]
        let currentHour = calendar.component(.hour, from: now)
        for hour in 0...currentHour where hour < minutes.count {
            hours[hour] = Double(minutes[hour] * 60)
        }
        for hour in zeroAt { hours[hour] = nil }  // Missing segment, updated past it.
        let apps = [("ChatGPT", 84), ("Chrome", 43), ("Vikatan", 42), ("Chess", 38), ("BePresent", 18)]
            .enumerated()
            .map { index, app in
                AppUsage(id: .name(app.0), name: app.0, order: index, duration: Double(app.1 * 60))
            }
        return TodayUsage(dayStart: dayStart, hours: hours, pickups: 42, lastUpdated: now, topApps: apps)
    }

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
        let usage = sampleUsage(now: time(14, 35))
        let clock = HourClock(now: time(15, 0), usage: usage)
        XCTAssertEqual(clock.phase(of: 14), .completed)
        XCTAssertEqual(clock.phase(of: 15), .current)
        XCTAssertEqual(clock.phase(of: 16), .future)
    }

    func testNoZeroWithoutData() {
        let now = time(14, 35)
        var usage = sampleUsage(now: now)
        usage = TodayUsage(dayStart: usage.dayStart, hours: usage.hours, pickups: usage.pickups,
                           lastUpdated: time(12, 10), topApps: usage.topApps)
        let clock = HourClock(now: now, usage: usage)
        XCTAssertNil(clock.duration(of: 13), "Hour after Screen Time's last update has no data yet")
    }

    func testHourLabels() {
        XCTAssertEqual(hourText(0, uppercase: false), "12 am")
        XCTAssertEqual(hourText(9, uppercase: false), "9 am")
        XCTAssertEqual(hourText(12, uppercase: false), "12 pm")
        XCTAssertEqual(hourText(14, uppercase: true), "2 PM")
        XCTAssertEqual(usageDuration(6 * 3600 + 39 * 60), "6 hr 39 min")
    }

    func testSnapshots() throws {
        let now = time(14, 35)
        let usage = sampleUsage(now: now)
        // iPhone SE / mini width (compact), default and large text, light and dark.
        try snapshot("compact-default-light", usage: usage, now: now, width: 375, size: .large, scheme: .light)
        try snapshot("compact-default-dark", usage: usage, now: now, width: 375, size: .large, scheme: .dark)
        try snapshot("compact-xxxl-light", usage: usage, now: now, width: 375, size: .xxxLarge, scheme: .light)
        try snapshot("compact-ax3-light", usage: usage, now: now, width: 375, size: .accessibility3, scheme: .light)
        try snapshot("compact-2pm-selected", usage: usage, now: now, width: 375, size: .large, scheme: .light, selection: 14)
        try snapshot("compact-9am-selected", usage: usage, now: now, width: 375, size: .large, scheme: .light, selection: 9)
        try snapshot("compact-future-selected", usage: usage, now: now, width: 375, size: .large, scheme: .light, selection: 17)
        try snapshot("pro-max-default-light", usage: usage, now: now, width: 430, size: .large, scheme: .light)
    }

    private func snapshot(_ name: String, usage: TodayUsage, now: Date, width: CGFloat,
                          size: DynamicTypeSize, scheme: ColorScheme, selection: Int? = nil) throws {
        let view = TodayPageContent(usage: usage, fixedNow: now, initialSelection: selection)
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
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.pngData()).write(to: url)
        }
    }
}
