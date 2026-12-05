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

/// One week of app usage: the Mon–Sun grid of the top apps, and the top apps
/// in each part of the day.
struct AppsWeek {
    let table: UsageTable<AppIdentity>
    let parts: [DayPart: [PartApp<AppIdentity>]]
    let now: Date

    /// Apps in each time-of-day list.
    static let topCount = 5
    /// Apps in the "Most used" ranking. The grid lists every app.
    static let rankingCount = 3

    /// The week that holds today.
    var isCurrentWeek: Bool { table.period.end > now }

    /// The most-used apps of the week, from the same rows as the grid.
    var ranking: [UsageTable<AppIdentity>.Row] { Array(table.rows.prefix(Self.rankingCount)) }

    /// Whether a part of the day has begun on at least one day of the week.
    func hasStarted(_ part: DayPart, calendar: Calendar = UsagePeriod.calendar) -> Bool {
        let firstStart = calendar.date(byAdding: .hour, value: part.hours[0], to: table.period.start) ?? table.period.start
        return firstStart <= now
    }
}

/// What the Apps page needs from Screen Time, or why it has nothing to show.
enum AppsReportContent {
    case week(AppsWeek)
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
        var partUsage: [AppIdentity: [DayPart: TimeInterval]] = [:]
        var names: [AppIdentity: String] = [:]
        var segmentDays = Set<Date>()
        var lastUpdated: Date?

        // The host asks for hourly segments, so each one sits in exactly one
        // day and one part of the day.
        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                let day = calendar.startOfDay(for: start)
                let part = DayPart(hour: calendar.component(.hour, from: start))
                segmentDays.insert(day)
                for await category in segment.categories {
                    for await activity in category.applications {
                        guard activity.totalActivityDuration > 0,
                              let id = AppIdentity(application: activity.application) else { continue }
                        usage[id, default: [:]][day, default: 0] += activity.totalActivityDuration
                        partUsage[id, default: [:]][part, default: 0] += activity.totalActivityDuration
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

        let table = UsageTable(period: period, now: now, usage: usage, names: names,
                               coveredDays: covered, calendar: calendar)
        return .week(AppsWeek(table: table,
                              parts: topApps(byPart: partUsage, names: names, limit: AppsWeek.topCount),
                              now: now))
    }
}

// MARK: - Page

/// The Apps page below the week navigator: the top apps grid, then the top
/// apps in each part of the day. One vertical scroll view for both.
struct AppsGridView: View {
    let content: AppsReportContent

    var body: some View {
        Group {
            switch content {
            case .noData:
                AppsMessage(
                    title: "No Screen Time data for this week",
                    detail: "iOS keeps about 4 weeks of Screen Time history on this iPhone."
                )
            case let .week(week):
                if week.table.rows.isEmpty {
                    AppsMessage(
                        title: week.table.hasCoverage ? "No app usage recorded" : "No Screen Time data for this week",
                        detail: week.table.hasCoverage ? "Apps you use this week will appear here." :
                            "iOS keeps about 4 weeks of Screen Time history on this iPhone."
                    )
                } else {
                    GeometryReader { proxy in
                        ScrollView(.vertical) {
                            AppsWeekContent(week: week, width: proxy.size.width)
                        }
                        .scrollIndicators(.visible)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct AppsWeekContent: View {
    let week: AppsWeek
    let width: CGFloat

    @State private var part: DayPart

    init(week: AppsWeek, width: CGFloat, initialPart: DayPart? = nil) {
        self.week = week
        self.width = width
        // Start on the part of the day it is now.
        _part = State(initialValue: initialPart ?? DayPart(hour: Calendar.current.component(.hour, from: week.now)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MostUsedCard(rows: week.ranking, isCurrentWeek: week.isCurrentWeek)
                .padding(.horizontal, Theme.pagePadding)

            heading("Daily usage", subtitle: "Every app you used, by day")
            if week.table.isPartial {
                Text("Screen Time only has part of this week. Cells marked – have no data; iOS keeps about 4 weeks of history.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.bottom, 8)
            }
            UsageGrid(table: week.table, width: width)

            heading("Time of day", subtitle: "Top apps in each part of the day")
            VStack(alignment: .leading, spacing: 12) {
                CapsulePicker(options: DayPart.allCases.map { ($0.title, $0) }, selection: $part)
                PartAppList(part: part, apps: week.parts[part] ?? [], hasStarted: week.hasStarted(part))
            }
            .padding(.horizontal, Theme.pagePadding)
        }
        .frame(width: width, alignment: .topLeading)
        // Room above the tab bar.
        .padding(.bottom, 40)
    }

    private func heading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 28)
        .padding(.bottom, 12)
    }
}

/// The week's three most-used apps on one shared scale: the leader fills
/// the track.
struct MostUsedCard: View {
    let rows: [UsageTable<AppIdentity>.Row]
    let isCurrentWeek: Bool

    var body: some View {
        let leader = max(rows.first?.total ?? 0, 1)
        VStack(alignment: .leading, spacing: 14) {
            Text(isCurrentWeek ? "Most used this week" : "Most used that week")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        AppIcon(key: row.key, size: 28)
                        AppTitle(key: row.key, name: row.name)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(shortDuration(row.total))
                            .font(.body.weight(.semibold).monospacedDigit())
                            .layoutPriority(1)
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.neutralTile)
                            Capsule().fill(Theme.accent)
                                .frame(width: max(4, proxy.size.width * row.total / leader))
                        }
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(spokenDuration(row.total))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The selected part of the day's top apps, full width.
struct PartAppList: View {
    let part: DayPart
    let apps: [PartApp<AppIdentity>]
    let hasStarted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(part.range)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
            if !hasStarted {
                Text("This part of the day hasn't started yet.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if apps.isEmpty {
                Text("No app use").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(Array(apps.enumerated()), id: \.offset) { index, app in
                    HStack(spacing: 10) {
                        AppIcon(key: app.key, size: 26)
                        AppTitle(key: app.key, name: app.name)
                            .font(.body)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(shortDuration(app.duration))
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                    .frame(minHeight: 40)
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(part.title), \(part.range)")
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
    static let headerFont = Font.system(size: 13)
    static let nameFont = Font.system(size: 13)
    static let cellFont = Font.system(size: 14).monospacedDigit()
}

/// The week grid: app column on the left, Mon–Sun across, one row per app.
/// With five apps and seven days it always fits, so nothing scrolls inside it.
struct UsageGrid: View {
    let table: UsageTable<AppIdentity>
    let width: CGFloat

    private typealias M = AppsGridMetrics

    private var columnWidth: CGFloat {
        max(M.minColumnWidth, ((width - M.nameWidth) / CGFloat(max(table.columns.count, 1))).rounded(.down))
    }

    /// Whether the seven day columns fit beside the app column.
    private var fits: Bool { M.nameWidth + M.minColumnWidth * CGFloat(table.columns.count) <= width }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // The app column stays put; the days scroll when they don't fit.
            VStack(spacing: 0) {
                Text("App")
                    .font(M.headerFont)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
                    .frame(width: M.nameWidth, height: M.headerHeight, alignment: .leading)
                    .overlay(alignment: .bottom) { divider(vertical: false) }
                    .accessibilityHidden(true)
                ForEach(table.rows) { row in
                    AppNameCell(row: row)
                        .frame(width: M.nameWidth, height: M.rowHeight, alignment: .leading)
                        .overlay(alignment: .bottom) { divider(vertical: false) }
                }
            }
            .background(Theme.panel.background(Theme.page))
            .overlay(alignment: .trailing) { divider(vertical: true) }

            if fits {
                dayColumns
            } else {
                ScrollView(.horizontal) { dayColumns }
                    .scrollIndicators(.visible)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    private var dayColumns: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(table.columns, id: \.self) { column in
                    Text(column.start.formatted(.dateTime.weekday(.abbreviated)))
                        .font(M.headerFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: columnWidth, height: M.headerHeight)
                        .overlay(alignment: .trailing) { divider(vertical: true) }
                }
            }
            .background(Theme.panel.background(Theme.page))
            .overlay(alignment: .bottom) { divider(vertical: false) }
            .accessibilityHidden(true)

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
    }

    private func divider(vertical: Bool) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }

    private func spokenLabel(row: UsageTable<AppIdentity>.Row, column: UsageTable<AppIdentity>.Column,
                             cell: UsageTable<AppIdentity>.Cell) -> String {
        let name = row.name ?? "App"
        let date = column.start.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let value: String
        switch cell {
        case let .value(duration): value = spokenDuration(duration)
        case .unavailable: value = "no Screen Time data"
        case .future: value = "upcoming"
        }
        return "\(name), \(date), \(value)"
    }
}

/// An app's real icon when Screen Time gives a token, else a placeholder.
struct AppIcon: View {
    let key: AppIdentity
    var size: CGFloat = 26

    var body: some View {
        Group {
            switch key {
            case let .token(token):
                Label(token).labelStyle(.iconOnly).font(.system(size: size - 2))
            case .bundleIdentifier, .name:
                Image(systemName: "app.fill").resizable().foregroundStyle(Theme.accent)
            }
        }
        .frame(width: size, height: size)
    }
}

/// An app's name as Screen Time knows it.
struct AppTitle: View {
    let key: AppIdentity
    let name: String?

    var body: some View {
        switch key {
        case let .token(token):
            Label(token).labelStyle(.titleOnly)
        case let .bundleIdentifier(identifier):
            Text(name ?? identifier)
        case let .name(name):
            Text(name)
        }
    }
}

struct AppNameCell: View {
    let row: UsageTable<AppIdentity>.Row

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(key: row.key)
            AppTitle(key: row.key, name: row.name)
                .font(AppsGridMetrics.nameFont)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(spokenDuration(row.total)) total")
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
        guard duration > 0 else { return Theme.neutralTile }
        let intensity = min(1, duration / max(peak, 60))
        // Brighter green for more use, still dark enough for white text.
        return Theme.accent.opacity(0.22 + 0.68 * intensity)
    }
}
