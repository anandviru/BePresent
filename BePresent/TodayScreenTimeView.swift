import DeviceActivity
import SwiftUI

/// The Today page. Once Screen Time access is granted, the goal rings and the
/// hourly grid are drawn by the report extension inside its own scroll view,
/// so they scroll together and taps on hour tiles reach the report.
@MainActor
struct TodayView: View {
    var body: some View {
        ScreenTimeContent(promptPadding: Theme.pagePadding) {
            EmptyView()
        } content: {
            TodayScreenTimeView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.page.ignoresSafeArea())
        // No title: the summary card sits right below the top safe area.
        .toolbar(.hidden, for: .navigationBar)
    }
}

@MainActor
struct TodayScreenTimeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundReloads = 0
    @State private var wasInBackground = false
    // Goals live in the App Group so the report extension can read them.
    @AppStorage(DailyGoals.screenTimeMinutesKey, store: DailyGoals.store) private var screenTimeGoal = 0
    @AppStorage(DailyGoals.pickupsKey, store: DailyGoals.store) private var pickupGoal = 0
    @AppStorage(Bedtime.minutesKey, store: DailyGoals.store) private var bedtime = Bedtime.defaultMinutes

    var body: some View {
        // Rebuild the report at each local hour, at local midnight, when the
        // app returns to the foreground and when a goal changes. The report
        // also moves the current-hour border on its own clock.
        TimelineView(.everyMinute) { timeline in
            let calendar = Calendar.current
            if let day = calendar.dateInterval(of: .day, for: timeline.date),
               let hour = calendar.dateInterval(of: .hour, for: timeline.date) {
                ZStack(alignment: .top) {
                    ProgressView()
                        .padding(.top, 80)
                        .accessibilityHidden(true)
                    // Today and the 28 full days before it: the busiest-hour card
                    // (last 7 days), the 4 Monday-to-Sunday weeks the report keeps
                    // for its history cards, and the time-of-day habits.
                    let start = calendar.date(byAdding: .day, value: -28, to: day.start) ?? day.start
                    DeviceActivityReport(.todayUsage, filter: DeviceActivityFilter(
                        segment: .hourly(during: DateInterval(start: start, end: day.end))))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .id(ReportKey(hour: hour.start, reload: foregroundReloads,
                              screenTimeGoal: screenTimeGoal, pickupGoal: pickupGoal, bedtime: bedtime))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                wasInBackground = true
            case .active where wasInBackground:
                wasInBackground = false
                foregroundReloads += 1
            default:
                break
            }
        }
    }

    private struct ReportKey: Hashable {
        let hour: Date
        let reload: Int
        let screenTimeGoal: Int
        let pickupGoal: Int
        let bedtime: Int
    }
}
