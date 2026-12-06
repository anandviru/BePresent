import DeviceActivity
import SwiftUI

@main
struct PickupReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        TodayUsageReport { TodayPageView(usage: $0) }
        AppsSummaryReport { AppsSummaryPage(summary: $0) }
        AppsUsageReport(kind: .week) { AppsGridView(content: $0) }
        AppsMonthReport { AppsMonthPage(month: $0) }
        HistoryReport { HistoryPageView(data: $0) }
    }
}
