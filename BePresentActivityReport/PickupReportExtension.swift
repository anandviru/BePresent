import DeviceActivity
import SwiftUI

@main
struct PickupReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        TodayUsageReport { TodayPageView(usage: $0) }
        AppsUsageReport(kind: .week) { AppsGridView(content: $0) }
        HistoryReport { HistoryPageView(data: $0) }
    }
}
