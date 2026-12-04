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
                                             filter: DeviceActivityFilter(segment: .daily(during: period.interval)))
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

            HStack(spacing: 20) {
                Button {
                    period = period.shifted(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Previous \(unitName)")

                Text(period.label())
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minWidth: 180)

                Button {
                    period = period.shifted(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!period.canGoForward())
                .accessibilityLabel("Next \(unitName)")
            }
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.primary)
            .tint(.primary)

            HStack(spacing: 24) {
                ForEach(UsagePeriodKind.allCases) { kind in
                    Button {
                        period = period.switched(to: kind)
                    } label: {
                        VStack(spacing: 6) {
                            Text(kind.title)
                                .font(.system(size: 17))
                                .foregroundStyle(kind == period.kind ? Color.primary : Color.secondary)
                            Capsule()
                                .fill(kind == period.kind ? Theme.accent : .clear)
                                .frame(width: 52, height: 3)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(kind == period.kind ? [.isSelected] : [])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.pagePadding)
        }
        .padding(.bottom, 10)
    }

    private var unitName: String {
        switch period.kind {
        case .week: return "week"
        case .month: return "month"
        case .year: return "year"
        }
    }

    private struct ReportKey: Hashable {
        let period: UsagePeriod
        let day: Date
        let reload: Int
    }
}
