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

    /// Apps shown in the grid and in each time-of-day tile.
    static let topCount = 3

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
                               coveredDays: covered, rowLimit: AppsWeek.topCount, calendar: calendar)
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

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if week.table.isPartial {
                Text("Screen Time only has part of this week. Cells marked – have no data; iOS keeps about 4 weeks of history.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            UsageGrid(table: week.table, width: width)

            VStack(alignment: .leading, spacing: 4) {
                Text("Time of day")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Top apps in each part of the day this week")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 28)
            .padding(.bottom, 14)

            let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12, alignment: .top),
                                count: typeSize.isAccessibilitySize ? 1 : 2)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(DayPart.allCases) { part in
                    AppPartTile(part: part, apps: week.parts[part] ?? [], hasStarted: week.hasStarted(part))
                }
            }
            .padding(.horizontal, Theme.pagePadding)
        }
        .frame(width: width, alignment: .topLeading)
        // Room above the tab bar.
        .padding(.bottom, 40)
    }
}

/// One part of the day with its five most-used apps.
struct AppPartTile: View {
    let part: DayPart
    let apps: [PartApp<AppIdentity>]
    let hasStarted: Bool

    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(part.title)
                .font(.headline.weight(.bold))
            Text(part.range)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
            if !hasStarted {
                Text("—").font(.title3).foregroundStyle(.secondary)
            } else if apps.isEmpty {
                Text("No app use").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(apps) { app in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        AppIcon(key: app.key, size: 18)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                        // Full name, wrapping onto more lines when needed.
                        AppTitle(key: app.key, name: app.name)
                            .font(.footnote)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(shortDuration(app.duration))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .layoutPriority(1)
                    }
                    .frame(minHeight: 22)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                shape.fill(Theme.neutralTile)
                shape.fill(Theme.panel)
            }
        }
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
    static let nameFont = Font.system(size: 12, weight: .medium)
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("App")
                    .font(M.headerFont)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
                    .frame(width: M.nameWidth, height: M.headerHeight, alignment: .leading)
                    .overlay(alignment: .trailing) { divider(vertical: true) }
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
                    // Names wrap instead of truncating; the row grows to fit.
                    AppNameCell(row: row)
                        .padding(.vertical, 6)
                        .frame(width: M.nameWidth, alignment: .leading)
                        .frame(minHeight: M.rowHeight)
                        .frame(maxHeight: .infinity)
                        .background(Theme.panel.background(Theme.page))
                        .overlay(alignment: .trailing) { divider(vertical: true) }
                    ForEach(Array(zip(table.columns, row.cells).enumerated()), id: \.offset) { _, pair in
                        UsageCell(cell: pair.1, peak: table.peak)
                            .frame(width: columnWidth)
                            .frame(minHeight: M.rowHeight, maxHeight: .infinity)
                            .overlay(alignment: .trailing) { divider(vertical: true) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(spokenLabel(row: row, column: pair.0, cell: pair.1))
                    }
                }
                // Every cell takes the height of the tallest one in the row.
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .bottom) { divider(vertical: false) }
            }
        }
        .frame(width: width, alignment: .topLeading)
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
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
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
