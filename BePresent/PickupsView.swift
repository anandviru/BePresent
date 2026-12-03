import DeviceActivity
import SwiftUI

@MainActor
struct PickupsView: View {
    private enum Section: Hashable {
        case overview
        case calendar
    }

    @State private var section = Section.overview
    @ScaledMetric(relativeTo: .body) private var dailyReportHeight = 430.0
    @ScaledMetric(relativeTo: .body) private var hourlyReportHeight = 150.0
    @ScaledMetric(relativeTo: .body) private var calendarReportHeight = 365.0

    var body: some View {
        ScreenTimeContent {
            VStack(spacing: 0) {
                Picker("Pickup history", selection: $section) {
                    Text("Overview").tag(Section.overview)
                    Text("30-day calendar").tag(Section.calendar)
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 8)

                ScrollView {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        let period = PickupReportingPeriod(now: timeline.date)
                        switch section {
                        case .overview:
                            if let recent = period.recent, let week = period.completedWeek {
                                VStack(spacing: 12) {
                                    ScreenTimeReport(context: .pickups, segment: .daily(during: recent), height: dailyReportHeight)
                                    ScreenTimeReport(context: .pickupHours, segment: .hourly(during: week), height: hourlyReportHeight)
                                }
                                .id(period.today)
                            }
                        case .calendar:
                            if let month = period.month {
                                ScreenTimeReport(context: .pickupCalendar, segment: .daily(during: month), height: calendarReportHeight)
                                    .id(period.today)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom)
                }
                .id(section)
            }
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .navigationTitle("Pickups")
    }
}
