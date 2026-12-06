import SwiftUI
import UIKit
import XCTest

/// Apps Summary and Monthly tabs: ordering, per-day math, the treemap layout,
/// plus snapshots with sample data. Real data needs a physical iPhone.
@MainActor
final class AppsOverviewTests: XCTestCase {
    private func app(_ name: String, minutes: Double, opens: Int = 0) -> AppTotal {
        AppTotal(key: .name(name), name: name, duration: minutes * 60, opens: opens)
    }

    private var summary: AppsSummary {
        AppsSummary(
            today: [app("Safari", minutes: 22, opens: 11), app("Instagram", minutes: 54, opens: 18),
                    app("YouTube", minutes: 41, opens: 4), app("Notes", minutes: 3, opens: 1),
                    app("Clock", minutes: 0, opens: 1)],
            apps: [app("Instagram", minutes: 70 * 28), app("YouTube", minutes: 52 * 28),
                   app("WhatsApp", minutes: 31 * 28), app("Safari", minutes: 24 * 28),
                   app("Messages", minutes: 12 * 28), app("Mail", minutes: 5 * 28),
                   app("Wallet", minutes: 2), app("Clock", minutes: 0)],
            dayCount: 28, checked: nil)
    }

    private var month: AppsMonth {
        AppsMonth(apps: [app("Instagram", minutes: 35 * 60), app("YouTube", minutes: 26 * 60),
                         app("WhatsApp", minutes: 15.5 * 60), app("Safari", minutes: 12 * 60),
                         app("Messages", minutes: 6 * 60), app("Mail", minutes: 4.2 * 60),
                         app("Maps", minutes: 3 * 60), app("Photos", minutes: 2.4 * 60),
                         app("Spotify", minutes: 2 * 60), app("Notes", minutes: 1.5 * 60),
                         app("Clock", minutes: 20), app("Wallet", minutes: 10)])
    }

    func testSummaryOrdering() {
        let summary = self.summary
        XCTAssertEqual(summary.today.map(\.name), ["Instagram", "YouTube", "Safari"], "Top 3 today, most first")
        XCTAssertEqual(summary.today[0].perOpen ?? 0, 3 * 60, accuracy: 0.001)
        XCTAssertEqual(summary.mostUsed.map(\.name), ["Instagram", "YouTube", "WhatsApp", "Safari", "Messages"])
        XCTAssertEqual(summary.leastUsed.first?.name, "Wallet", "Zero use is left out")
        XCTAssertEqual(summary.perDay(summary.apps[0]), 70 * 60, accuracy: 0.001)
        XCTAssertNil(summary.checkedCount)
        XCTAssertTrue(summary.unused.isEmpty)
    }

    func testTreemapBoxes() {
        let boxes = month.boxes
        XCTAssertEqual(boxes.count, AppsMonth.boxLimit + 1, "Nine apps, then Other")
        XCTAssertNil(boxes.last?.app)
        XCTAssertEqual(boxes.map(\.share).reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(boxes.map(\.duration).reduce(0, +), month.total, accuracy: 0.001)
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
        XCTAssertEqual(frames.map { Double($0.width * $0.height) }.reduce(0, +),
                       Double(rect.width * rect.height), accuracy: 1)
        XCTAssertEqual(squarify([], in: rect), [])
    }

    func testSnapshots() throws {
        try snapshot("apps-summary-dark", width: 390, AppsSummaryContent(summary: summary))
        try snapshot("apps-summary-se-dark", width: 320, AppsSummaryContent(summary: summary))
        try snapshot("apps-summary-unused-dark", width: 390,
                     AppsSummaryContent(summary: summary, initialFilter: .unused))
        try snapshot("apps-month-dark", width: 390, AppsMonthContent(month: month))
        try snapshot("apps-month-se-dark", width: 320, AppsMonthContent(month: month))
    }

    private func snapshot<Content: View>(_ name: String, width: CGFloat, _ content: Content) throws {
        let view = content
            .bePresentAppearance()
            .frame(width: width, alignment: .top)
            .background(Theme.page)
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
