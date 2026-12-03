import DeviceActivity
import SwiftUI

@MainActor
struct PickupsView: View {
    @ScaledMetric(relativeTo: .body) private var dailyReportHeight = 430.0
    @ScaledMetric(relativeTo: .body) private var hourlyReportHeight = 310.0
    @ScaledMetric(relativeTo: .body) private var calendarReportHeight = 365.0

    var body: some View {
        ScrollView {
            ScreenTimeContent {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let period = PickupReportingPeriod(now: timeline.date)
                    if let recent = period.recent, let week = period.completedWeek, let month = period.month {
                        VStack(spacing: 0) {
                            ScreenTimeReport(context: .pickups, segment: .daily(during: recent), height: dailyReportHeight)
                            ScreenTimeReport(context: .pickupHours, segment: .hourly(during: week), height: hourlyReportHeight)
                            ScreenTimeReport(context: .pickupCalendar, segment: .daily(during: month), height: calendarReportHeight)
                        }
                        .id(period.today)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Pickups")
    }
}
