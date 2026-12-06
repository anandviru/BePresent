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

/// The Weekly tab of the Apps page, below the week navigator.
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

/// The Weekly tab below the week navigator: the week's top apps, each with
/// a bar per day.
struct AppsWeekContent: View {
    let week: AppsWeek
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if week.table.isPartial {
                Text("Screen Time only has part of this week. iOS keeps about 4 weeks of history.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TopAppsWeekCard(table: week.table, isCurrentWeek: week.isCurrentWeek)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 4)
        .frame(width: width, alignment: .topLeading)
        // Room above the tab bar.
        .padding(.bottom, 40)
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
