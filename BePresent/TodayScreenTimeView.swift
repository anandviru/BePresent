import DeviceActivity
import SwiftUI

/// The Today page. Once Screen Time access is granted, the whole page
/// (header, summary, top apps, hourly grid) is drawn by the report extension
/// inside its own scroll view. That keeps everything scrolling as one page and
/// lets taps on hour tiles reach the report, which a fixed-height report
/// nested in the app's scroll view could not do.
@MainActor
struct TodayView: View {
    var body: some View {
        ScreenTimeContent(promptPadding: Theme.pagePadding) {
            BrandHeader()
                .padding(.top, 12)
        } content: {
            TodayScreenTimeView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.page.ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .toolbar(.hidden, for: .navigationBar)
    }
}

@MainActor
struct TodayScreenTimeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundReloads = 0
    @State private var wasInBackground = false

    var body: some View {
        // Rebuild the report at each local hour (fresh numbers for the hour
        // that just ended), at local midnight (a new day) and when the app
        // comes back to the foreground. The report also moves the current-hour
        // border on its own clock.
        TimelineView(.everyMinute) { timeline in
            let calendar = Calendar.current
            if let day = calendar.dateInterval(of: .day, for: timeline.date),
               let hour = calendar.dateInterval(of: .hour, for: timeline.date) {
                ZStack(alignment: .top) {
                    TodayLoadingPlaceholder()
                    DeviceActivityReport(.todayUsage, filter: DeviceActivityFilter(segment: .hourly(during: day)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .id(ReportKey(hour: hour.start, reload: foregroundReloads))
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
    }
}

/// Shown behind the report until the extension draws over it.
private struct TodayLoadingPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            BrandHeader()
                .padding(.top, 12)
            ProgressView()
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Theme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}
