import DeviceActivity
import SwiftUI

/// "Time spent on Apps": which apps took the most time, and on which days.
/// The grid itself is drawn by the Screen Time report extension.
@MainActor
struct AppsView: View {
    @State private var period = UsagePeriod.containing(.now, kind: .week)
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundReloads = 0
    @State private var wasInBackground = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScreenTimeContent(promptPadding: Theme.pagePadding) {
                EmptyView()
            } content: {
                TimelineView(.everyMinute) { timeline in
                    // Today moves at midnight; keep the report's "now" fresh.
                    let day = Calendar.current.startOfDay(for: timeline.date)
                    ZStack(alignment: .top) {
                        ProgressView()
                            .padding(.top, 60)
                            .accessibilityHidden(true)
                        DeviceActivityReport(period.kind.context,
                                             filter: DeviceActivityFilter(segment: .hourly(during: period.interval)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    // A new report for every range, so what's shown always
                    // matches the header even when switching quickly.
                    .id(ReportKey(period: period, day: day, reload: foregroundReloads))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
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

    private var header: some View {
        VStack(spacing: 14) {
            Text("Time spent on Apps")
                .font(.system(size: 27, weight: .bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)

            // Weekly only: the chevrons move one Monday-to-Sunday week.
            HStack(spacing: 12) {
                chevron("chevron.left", label: "Previous week") {
                    period = period.shifted(by: -1)
                }

                Text(period.label())
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)

                chevron("chevron.right", label: "Next week", enabled: period.canGoForward()) {
                    period = period.shifted(by: 1)
                }
            }
            .padding(.horizontal, Theme.pagePadding)
        }
        .padding(.bottom, 12)
    }

    private func chevron(_ symbol: String, label: String, enabled: Bool = true,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 36)
                .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private struct ReportKey: Hashable {
        let period: UsagePeriod
        let day: Date
        let reload: Int
    }
}
