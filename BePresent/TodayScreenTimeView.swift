import DeviceActivity
import SwiftUI

@MainActor
struct TodayScreenTimeView: View {
    @ScaledMetric(relativeTo: .body) private var reportHeight = 670.0

    var body: some View {
        ScreenTimeContent {
            TimelineView(.periodic(from: .now, by: 300)) { timeline in
                if let day = Calendar.current.dateInterval(of: .day, for: timeline.date) {
                    ScreenTimeReport(context: .todayUsage, segment: .hourly(during: day), height: reportHeight)
                        .id(day.start)
                }
            }
        }
    }
}
