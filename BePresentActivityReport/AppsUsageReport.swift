import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

/// One app, identified the same way across days.
enum AppIdentity: Hashable, CustomStringConvertible {
    case token(ApplicationToken)
    case bundleIdentifier(String)
    case name(String)

    init?(application: Application) {
        if let token = application.token {
            self = .token(token)
        } else if let identifier = application.bundleIdentifier, !identifier.isEmpty {
            self = .bundleIdentifier(identifier)
        } else if let name = application.localizedDisplayName, !name.isEmpty {
            self = .name(name)
        } else {
            return nil
        }
    }

    var description: String {
        switch self {
        case let .token(token): return "token-\(token.hashValue)"
        case let .bundleIdentifier(identifier): return identifier
        case let .name(name): return name
        }
    }
}

/// What the Apps grid needs from Screen Time, or why it has nothing to show.
enum AppsReportContent {
    case table(UsageTable<AppIdentity>)
    case noData
}

struct AppsUsageReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context
    let kind: UsagePeriodKind
    let content: (AppsReportContent) -> AppsGridView

    init(kind: UsagePeriodKind, content: @escaping (AppsReportContent) -> AppsGridView) {
        self.kind = kind
        self.context = kind.context
        self.content = content
    }

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> AppsReportContent {
        let calendar = UsagePeriod.calendar
        let now = Date()
        var usage: [AppIdentity: [Date: TimeInterval]] = [:]
        var names: [AppIdentity: String] = [:]
        var segmentDays = Set<Date>()
        var lastUpdated: Date?

        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                let day = calendar.startOfDay(for: segment.dateInterval.start)
                segmentDays.insert(day)
                for await category in segment.categories {
                    for await activity in category.applications {
                        guard activity.totalActivityDuration > 0,
                              let id = AppIdentity(application: activity.application) else { continue }
                        usage[id, default: [:]][day, default: 0] += activity.totalActivityDuration
                        if names[id] == nil, let name = activity.application.localizedDisplayName {
                            names[id] = name
                        }
                    }
                }
            }
        }

        // The report is filtered to exactly one period, so any day in it tells
        // us which one. With no segments at all there is nothing to show.
        guard let first = segmentDays.min() else { return .noData }
        let period = UsagePeriod.containing(first, kind: kind, calendar: calendar)

        // A day counts as covered when Screen Time reported it, or when it falls
        // between the earliest reported day and Screen Time's last update.
        var covered = segmentDays
        if let lastUpdated {
            let lastDay = calendar.startOfDay(for: lastUpdated)
            var day = first
            while day <= lastDay && day < period.end {
                covered.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = calendar.startOfDay(for: next)
            }
        }

        return .table(UsageTable(period: period, now: now, usage: usage, names: names,
                                 coveredDays: covered, calendar: calendar))
    }
}

// MARK: - Grid

/// Shared usage grid: app column pinned on the left, date headers pinned on
/// top, and the cells scrolling in both directions underneath.
struct AppsGridView: View {
    let content: AppsReportContent

    var body: some View {
        Group {
            switch content {
            case .noData:
                AppsMessage(
                    title: "No Screen Time data for this period",
                    detail: "iOS keeps about 4 weeks of Screen Time history on this iPhone."
                )
            case let .table(table):
                if table.rows.isEmpty {
                    AppsMessage(
                        title: table.hasCoverage ? "No app usage recorded" : "No Screen Time data for this period",
                        detail: table.hasCoverage ? "Apps you use in this period will appear here." :
                            "iOS keeps about 4 weeks of Screen Time history on this iPhone."
                    )
                } else {
                    VStack(spacing: 0) {
                        if table.isPartial {
                            Text("Screen Time only has part of this period. Cells marked – have no data; iOS keeps about 4 weeks of history.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                        }
                        UsageGrid(table: table)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct AppsMessage: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// Sizes from the approved Apps mockup. They are fixed (not Dynamic Type) so
/// the seven-day week always fits beside the app column.
enum AppsGridMetrics {
    static let nameWidth: CGFloat = 118
    static let rowHeight: CGFloat = 50
    static let headerHeight: CGFloat = 36
    static let minColumnWidth: CGFloat = 36
    static let dateColumnWidth: CGFloat = 48
    static let headerFont = Font.system(size: 13)
    static let nameFont = Font.system(size: 13)
    static let cellFont = Font.system(size: 14).monospacedDigit()
    static let bottomClearance: CGFloat = 40
}

private struct GridScrollKey: PreferenceKey {
    // nil means "not measured", so views that don't report can't reset it.
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() ?? value }
}

/// App column on the left, date header on top, cells beneath. Names and cells
/// share one vertical scroll view, so rows always line up. Cells scroll
/// sideways (Monthly, Yearly) under a header that follows them.
struct UsageGrid: View {
    let table: UsageTable<AppIdentity>
    /// Pins the layout width for snapshots; nil measures the screen.
    var fixedWidth: CGFloat?

    /// Where the cells' leading edge sits relative to the grid.
    @State private var cellsMinX: CGFloat?

    private typealias M = AppsGridMetrics

    var body: some View {
        if let fixedWidth {
            grid(width: fixedWidth)
        } else {
            GeometryReader { proxy in grid(width: proxy.size.width) }
        }
    }

    private func columnWidth(for width: CGFloat) -> CGFloat {
        switch table.period.kind {
        case .week:
            return max(M.minColumnWidth, ((width - M.nameWidth) / 7).rounded(.down))
        case .month, .year:
            return M.dateColumnWidth
        }
    }

    private func grid(width: CGFloat) -> some View {
        let column = columnWidth(for: width)
        let shift = (cellsMinX ?? M.nameWidth) - M.nameWidth

        return VStack(spacing: 0) {
            // Header row, outside the vertical scroll so it stays visible.
            HStack(spacing: 0) {
                Text("App")
                    .font(M.headerFont)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
                    .frame(width: M.nameWidth, height: M.headerHeight, alignment: .leading)
                    .overlay(alignment: .trailing) { divider(vertical: true) }
                dateHeader(columnWidth: column)
                    .offset(x: shift)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
            }
            .frame(height: M.headerHeight)
            .background(Theme.panel.background(Theme.page))
            .overlay(alignment: .bottom) { divider(vertical: false) }
            .accessibilityHidden(true)

            if fixedWidth != nil {
                // Snapshots: ImageRenderer can't draw scroll views.
                rows(columnWidth: column)
                    .frame(width: width, alignment: .topLeading)
            } else {
                ScrollView(.vertical) {
                    rows(columnWidth: column)
                        .padding(.bottom, M.bottomClearance)
                }
                .scrollIndicators(.visible)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .coordinateSpace(name: "apps-grid")
        .onPreferenceChange(GridScrollKey.self) { value in
            if let value { cellsMinX = value }
        }
    }

    private func rows(columnWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                ForEach(table.rows) { row in
                    AppNameCell(row: row)
                        .frame(width: M.nameWidth, height: M.rowHeight, alignment: .leading)
                        .overlay(alignment: .trailing) { divider(vertical: true) }
                        .overlay(alignment: .bottom) { divider(vertical: false) }
                }
            }
            .background(Theme.panel.background(Theme.page))

            if fixedWidth != nil {
                cells(columnWidth: columnWidth)
            } else {
                ScrollView(.horizontal) {
                    cells(columnWidth: columnWidth)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: GridScrollKey.self,
                                                   value: proxy.frame(in: .named("apps-grid")).minX)
                        })
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    // MARK: Pieces

    private func divider(vertical: Bool) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }

    private func dateHeader(columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(table.columns, id: \.self) { column in
                VStack(spacing: 0) {
                    Text(headerTitle(column))
                    if table.period.kind == .month {
                        Text(column.start.formatted(.dateTime.day()))
                            .monospacedDigit()
                    }
                }
                .font(M.headerFont)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: columnWidth, height: M.headerHeight)
                .overlay(alignment: .trailing) { divider(vertical: true) }
            }
        }
        .fixedSize()
    }

    private func headerTitle(_ column: UsageTable<AppIdentity>.Column) -> String {
        switch table.period.kind {
        case .week, .month: return column.start.formatted(.dateTime.weekday(.abbreviated))
        case .year: return column.start.formatted(.dateTime.month(.abbreviated))
        }
    }

    private func cells(columnWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(table.rows) { row in
                HStack(spacing: 0) {
                    ForEach(Array(zip(table.columns, row.cells).enumerated()), id: \.offset) { _, pair in
                        UsageCell(cell: pair.1, peak: table.peak)
                            .frame(width: columnWidth, height: M.rowHeight)
                            .overlay(alignment: .trailing) { divider(vertical: true) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(spokenLabel(row: row, column: pair.0, cell: pair.1))
                    }
                }
                .overlay(alignment: .bottom) { divider(vertical: false) }
            }
        }
        .fixedSize()
    }

    private func spokenLabel(row: UsageTable<AppIdentity>.Row, column: UsageTable<AppIdentity>.Column,
                             cell: UsageTable<AppIdentity>.Cell) -> String {
        let name = row.name ?? "App"
        let date = table.period.kind == .year
            ? column.start.formatted(.dateTime.month(.wide).year())
            : column.start.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let value: String
        switch cell {
        case let .value(duration): value = spokenDuration(duration)
        case .unavailable: value = "no Screen Time data"
        case .future: value = "upcoming"
        }
        return "\(name), \(date), \(value)"
    }
}

struct AppNameCell: View {
    let row: UsageTable<AppIdentity>.Row

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 26, height: 26)
            name
                .font(AppsGridMetrics.nameFont)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(spokenDuration(row.total)) total")
    }

    @ViewBuilder
    private var icon: some View {
        switch row.key {
        case let .token(token):
            Label(token).labelStyle(.iconOnly).font(.system(size: 24))
        case .bundleIdentifier, .name:
            Image(systemName: "app.fill").resizable().foregroundStyle(Theme.accent)
        }
    }

    @ViewBuilder
    private var name: some View {
        switch row.key {
        case let .token(token):
            Label(token).labelStyle(.titleOnly)
        case let .bundleIdentifier(identifier):
            Text(row.name ?? identifier)
        case let .name(name):
            Text(name)
        }
    }
}

struct UsageCell: View {
    let cell: UsageTable<AppIdentity>.Cell
    let peak: TimeInterval

    var body: some View {
        ZStack {
            Rectangle().fill(fill)
            switch cell {
            case let .value(duration):
                ViewThatFits(in: .horizontal) {
                    Text(shortDuration(duration))
                    // "1h 15m" can stack as "1h" over "15m".
                    if duration >= 3_600 && Int(duration / 60) % 60 > 0 {
                        VStack(spacing: 0) {
                            Text("\(Int(duration / 3_600))h")
                            Text("\(Int(duration / 60) % 60)m")
                        }
                    }
                    Text(shortDuration(duration))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .font(AppsGridMetrics.cellFont)
                .foregroundStyle(.primary)
                .padding(.horizontal, 2)
            case .unavailable:
                Text("–").font(AppsGridMetrics.cellFont).foregroundStyle(.secondary)
            case .future:
                EmptyView()
            }
        }
    }

    /// One scale for the whole grid: the same duration gets the same green.
    private var fill: Color {
        guard case let .value(duration) = cell else { return Theme.page }
        guard duration > 0 else { return Color(uiColor: .tertiarySystemBackground).opacity(0.7) }
        let intensity = min(1, duration / max(peak, 60))
        // Brighter green for more use, still dark enough for white text.
        return Theme.accent.opacity(0.22 + 0.68 * intensity)
    }
}
