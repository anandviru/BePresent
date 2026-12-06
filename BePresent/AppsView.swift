import DeviceActivity
import SwiftUI

/// The Apps page: a Summary tab (today's top apps and the last 4 weeks) and a
/// Details tab with Weekly (week navigator) and Monthly (treemap). Every chart
/// is drawn by the Screen Time report extension.
@MainActor
struct AppsView: View {
    enum Tab: Hashable { case summary, details }
    enum Detail: Hashable { case weekly, monthly }

    @State private var tab = Tab.summary
    @State private var detail = Detail.weekly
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
                        report(day: day)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    // A new report for every tab and range, so what's shown
                    // always matches the controls.
                    .id(ReportKey(tab: tab, detail: detail, period: period, day: day,
                                  reload: foregroundReloads))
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

    @ViewBuilder private func report(day: Date) -> some View {
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        switch (tab, detail) {
        case (.summary, _):
            // Today and the 27 days before it, one segment per day.
            let start = calendar.date(byAdding: .day, value: -27, to: day) ?? day
            DeviceActivityReport(.appsSummary, filter: DeviceActivityFilter(
                segment: .daily(during: DateInterval(start: start, end: dayEnd))))
        case (.details, .weekly):
            DeviceActivityReport(.appsWeek, filter: DeviceActivityFilter(segment: .hourly(during: period.interval)))
        case (.details, .monthly):
            // The last 30 days, today included, by hour for the parts of the day.
            let start = calendar.date(byAdding: .day, value: -29, to: day) ?? day
            DeviceActivityReport(.appsMonth, filter: DeviceActivityFilter(
                segment: .hourly(during: DateInterval(start: start, end: dayEnd))))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Apps")
                .font(.system(size: 30, weight: .bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)

            Picker("View", selection: $tab) {
                Text("Summary").tag(Tab.summary)
                Text("Details").tag(Tab.details)
            }
            .pickerStyle(.segmented)

            if tab == .details {
                detailPicker
                if detail == .weekly {
                    weekNavigator
                }
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.bottom, 12)
    }

    private var detailPicker: some View {
        HStack(spacing: 4) {
            ForEach([(String("Weekly"), Detail.weekly), (String("Monthly"), Detail.monthly)], id: \.1) { option in
                let selected = detail == option.1
                Button {
                    detail = option.1
                } label: {
                    Text(option.0)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if selected { Capsule().fill(Theme.accent) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Theme.neutralTile, in: Capsule())
    }

    // Weekly only: the chevrons move one Monday-to-Sunday week.
    private var weekNavigator: some View {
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
        let tab: Tab
        let detail: Detail
        let period: UsagePeriod
        let day: Date
        let reload: Int
    }
}
