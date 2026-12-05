import DeviceActivity
import SwiftUI

/// History: the past 4 weeks (this Monday-to-Sunday week and the three
/// before it), drawn by the Screen Time report extension in its own scroll
/// view, like Today.
@MainActor
struct HistoryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundReloads = 0
    @State private var wasInBackground = false
    // Goals color the average rings, so a change rebuilds the report.
    @AppStorage(DailyGoals.screenTimeMinutesKey, store: DailyGoals.store) private var screenTimeGoal = 0
    @AppStorage(DailyGoals.pickupsKey, store: DailyGoals.store) private var pickupGoal = 0
    @AppStorage(Bedtime.minutesKey, store: DailyGoals.store) private var bedtime = Bedtime.defaultMinutes

    var body: some View {
        ScreenTimeContent(promptPadding: Theme.pagePadding) {
            EmptyView()
        } content: {
            // Rebuild hourly so today's numbers stay current, and at midnight.
            TimelineView(.everyMinute) { timeline in
                let calendar = UsagePeriod.calendar
                let hour = calendar.dateInterval(of: .hour, for: timeline.date)?.start ?? timeline.date
                let current = UsagePeriod.containing(timeline.date, kind: .week, calendar: calendar)
                // Four weeks, matching HistoryData.weekCount in the report.
                let first = current.shifted(by: -3, calendar: calendar)
                let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: timeline.date)) ?? current.end
                ZStack(alignment: .top) {
                    ProgressView()
                        .padding(.top, 80)
                        .accessibilityHidden(true)
                    DeviceActivityReport(.history, filter: DeviceActivityFilter(
                        segment: .hourly(during: DateInterval(start: first.start, end: end))))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .id(ReportKey(hour: hour, reload: foregroundReloads,
                              screenTimeGoal: screenTimeGoal, pickupGoal: pickupGoal, bedtime: bedtime))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.page.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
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
