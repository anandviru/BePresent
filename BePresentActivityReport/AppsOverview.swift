import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

// MARK: - Model

/// One app's time over a stretch of days, and how often a pickup started in it.
struct AppTotal: Identifiable {
    let key: AppIdentity
    let name: String?
    let duration: TimeInterval
    var opens: Int = 0
    var id: AppIdentity { key }

    /// Minutes per opening, when Screen Time counted any.
    var perOpen: TimeInterval? { opens > 0 ? duration / Double(opens) : nil }
}

/// Apps used most first; ties by name so the order is stable.
func sortedByUse(_ totals: [AppTotal]) -> [AppTotal] {
    totals.sorted {
        if $0.duration != $1.duration { return $0.duration > $1.duration }
        return ($0.name ?? $0.key.description) < ($1.name ?? $1.key.description)
    }
}

/// The Summary tab: today's top apps, and every app over the last 4 weeks.
struct AppsSummary {
    /// Today plus the 27 days before it.
    static let windowDays = 28
    static let todayCount = 3
    static let listCount = 5

    /// Today's most-used apps, most first.
    let today: [AppTotal]
    /// Every app with use in the window, most first.
    let apps: [AppTotal]
    /// Days Screen Time reported in the window.
    let dayCount: Int
    /// How many apps were picked under "Choose apps to check"; nil before any pick.
    let checkedCount: Int?
    /// Picked apps with no recorded use in the window.
    let unused: [ApplicationToken]

    var mostUsed: [AppTotal] { Array(apps.prefix(Self.listCount)) }
    var leastUsed: [AppTotal] { Array(apps.reversed().prefix(Self.listCount)) }

    func perDay(_ app: AppTotal) -> TimeInterval { app.duration / Double(max(dayCount, 1)) }

    init(today: [AppTotal], apps: [AppTotal], dayCount: Int, checked: [ApplicationToken]?) {
        let used = sortedByUse(apps).filter { $0.duration > 0 }
        self.today = Array(sortedByUse(today).filter { $0.duration > 0 }.prefix(Self.todayCount))
        self.apps = used
        self.dayCount = dayCount
        self.checkedCount = checked?.count
        let usedTokens = Set(used.compactMap { app -> ApplicationToken? in
            if case let .token(token) = app.key { return token }
            return nil
        })
        self.unused = (checked ?? []).filter { !usedTokens.contains($0) }
    }
}

/// The Monthly tab: each app's time over the last 30 days.
struct AppsMonth {
    static let dayCount = 30
    /// Boxes in the treemap before the rest become "Other".
    static let boxLimit = 9
    /// Apps under this share of the total go into "Other".
    static let minimumShare = 0.01

    let apps: [AppTotal]
    var total: TimeInterval { apps.reduce(0) { $0 + $1.duration } }

    init(apps: [AppTotal]) {
        self.apps = sortedByUse(apps).filter { $0.duration > 0 }
    }

    struct Box {
        /// nil for "Other".
        let app: AppTotal?
        let duration: TimeInterval
        let share: Double
    }

    /// The treemap boxes, biggest first, with small apps grouped as "Other".
    var boxes: [Box] {
        let total = self.total
        guard total > 0 else { return [] }
        var boxes: [Box] = []
        var other: TimeInterval = 0
        for app in apps {
            let share = app.duration / total
            if boxes.count < Self.boxLimit && share >= Self.minimumShare {
                boxes.append(Box(app: app, duration: app.duration, share: share))
            } else {
                other += app.duration
            }
        }
        if other > 0 { boxes.append(Box(app: nil, duration: other, share: other / total)) }
        return boxes
    }
}

/// Squarified treemap: rectangles for `values` (largest first) that fill
/// `rect`, each with an area in proportion to its value and as close to
/// square as the order allows.
func squarify(_ values: [Double], in rect: CGRect) -> [CGRect] {
    let total = values.reduce(0, +)
    guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
    let scale = Double(rect.width * rect.height) / total
    var areas = values.map { $0 * scale }
    var result: [CGRect] = []
    var free = rect

    func worst(_ row: [Double], side: Double) -> Double {
        let sum = row.reduce(0, +)
        guard let largest = row.max(), let smallest = row.min(), sum > 0, smallest > 0 else { return .infinity }
        return max(side * side * largest / (sum * sum), sum * sum / (side * side * smallest))
    }

    while !areas.isEmpty {
        let side = Double(min(free.width, free.height))
        var row: [Double] = [areas.removeFirst()]
        while let next = areas.first, worst(row + [next], side: side) <= worst(row, side: side) {
            row.append(areas.removeFirst())
        }
        let sum = row.reduce(0, +)
        if free.width >= free.height {
            // A column on the left.
            let width = free.height > 0 ? CGFloat(sum) / free.height : 0
            var y = free.minY
            for area in row {
                let height = width > 0 ? CGFloat(area) / width : 0
                result.append(CGRect(x: free.minX, y: y, width: width, height: height))
                y += height
            }
            free = CGRect(x: free.minX + width, y: free.minY, width: max(0, free.width - width), height: free.height)
        } else {
            // A row along the top.
            let height = free.width > 0 ? CGFloat(sum) / free.width : 0
            var x = free.minX
            for area in row {
                let width = height > 0 ? CGFloat(area) / height : 0
                result.append(CGRect(x: x, y: free.minY, width: width, height: height))
                x += width
            }
            free = CGRect(x: free.minX, y: free.minY + height, width: free.width, height: max(0, free.height - height))
        }
    }
    return result
}

// MARK: - Reports

/// Adds up each app in daily segments: total time and pickups that began in it.
private func appTotals(in data: DeviceActivityResults<DeviceActivityData>,
                       calendar: Calendar) async -> (totals: [AppIdentity: (TimeInterval, Int)], names: [AppIdentity: String], days: Set<Date>) {
    var totals: [AppIdentity: (TimeInterval, Int)] = [:]
    var names: [AppIdentity: String] = [:]
    var days = Set<Date>()
    for await device in data {
        for await segment in device.activitySegments {
            let day = calendar.startOfDay(for: segment.dateInterval.start)
            days.insert(day)
            for await category in segment.categories {
                for await activity in category.applications {
                    guard let id = AppIdentity(application: activity.application) else { continue }
                    let current = totals[id] ?? (0, 0)
                    totals[id] = (current.0 + activity.totalActivityDuration, current.1 + activity.numberOfPickups)
                    if names[id] == nil, let name = activity.application.localizedDisplayName {
                        names[id] = name
                    }
                }
            }
        }
    }
    return (totals, names, days)
}

private func appList(_ totals: [AppIdentity: (TimeInterval, Int)], names: [AppIdentity: String]) -> [AppTotal] {
    totals.map { AppTotal(key: $0.key, name: names[$0.key], duration: $0.value.0, opens: $0.value.1) }
}

struct AppsSummaryReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .appsSummary
    let content: (AppsSummary?) -> AppsSummaryPage

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> AppsSummary? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var window: [AppIdentity: (TimeInterval, Int)] = [:]
        var todays: [AppIdentity: (TimeInterval, Int)] = [:]
        var names: [AppIdentity: String] = [:]
        var days = Set<Date>()
        // The host asks for daily segments: today and the 27 days before it.
        for await device in data {
            for await segment in device.activitySegments {
                let day = calendar.startOfDay(for: segment.dateInterval.start)
                days.insert(day)
                for await category in segment.categories {
                    for await activity in category.applications {
                        guard let id = AppIdentity(application: activity.application) else { continue }
                        let duration = activity.totalActivityDuration
                        let opens = activity.numberOfPickups
                        let current = window[id] ?? (0, 0)
                        window[id] = (current.0 + duration, current.1 + opens)
                        if day == today {
                            let now = todays[id] ?? (0, 0)
                            todays[id] = (now.0 + duration, now.1 + opens)
                        }
                        if names[id] == nil, let name = activity.application.localizedDisplayName {
                            names[id] = name
                        }
                    }
                }
            }
        }
        guard !days.isEmpty else { return nil }
        let checked = AppsToCheck.load().map { Array($0.applicationTokens) }
        return AppsSummary(today: appList(todays, names: names), apps: appList(window, names: names),
                           dayCount: days.count, checked: checked)
    }
}

struct AppsMonthReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .appsMonth
    let content: (AppsMonth?) -> AppsMonthPage

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> AppsMonth? {
        let result = await appTotals(in: data, calendar: Calendar.current)
        guard !result.days.isEmpty else { return nil }
        return AppsMonth(apps: appList(result.totals, names: result.names))
    }
}

// MARK: - Pages

struct AppsSummaryPage: View {
    let summary: AppsSummary?

    var body: some View {
        Group {
            if let summary {
                ScrollView(.vertical) { AppsSummaryContent(summary: summary) }
            } else {
                AppsMessage(title: "No Screen Time data yet",
                            detail: "iOS keeps about 4 weeks of Screen Time history on this iPhone.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct AppsSummaryContent: View {
    let summary: AppsSummary
    var initialFilter: AppFilter = .mostUsed

    var body: some View {
        VStack(spacing: 16) {
            MostUsedTodayCard(apps: summary.today)
            YourAppsCard(summary: summary, initialFilter: initialFilter)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 4)
        // Room above the button and tab bar.
        .padding(.bottom, 32)
    }
}

struct AppsMonthPage: View {
    let month: AppsMonth?

    var body: some View {
        Group {
            if let month, !month.apps.isEmpty {
                ScrollView(.vertical) { AppsMonthContent(month: month) }
            } else {
                AppsMessage(title: "No app use in the last 30 days",
                            detail: "iOS keeps about 4 weeks of Screen Time history on this iPhone.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct AppsMonthContent: View {
    let month: AppsMonth

    var body: some View {
        AppsTreemapCard(month: month)
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 4)
            .padding(.bottom, 40)
    }
}

// MARK: - Cards

/// A thin bar on a shared scale: the leader fills the track.
struct AppShareBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.neutralTile)
                Capsule().fill(Theme.calm)
                    .frame(width: max(4, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Today's top 3 apps: time, times opened, and minutes per opening.
struct MostUsedTodayCard: View {
    let apps: [AppTotal]

    var body: some View {
        let leader = max(apps.first?.duration ?? 0, 1)
        VStack(alignment: .leading, spacing: 0) {
            Text("Most used today")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Opened = pickups that started in the app")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            if apps.isEmpty {
                Text("No app use yet today.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
            ForEach(Array(apps.enumerated()), id: \.offset) { index, app in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    AppIcon(key: app.key, size: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        AppTitle(key: app.key, name: app.name)
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                        Text(opensText(app))
                            .font(TodayType.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        AppShareBar(fraction: app.duration / leader)
                            .padding(.top, 2)
                    }
                    Text(compactDuration(app.duration))
                        .font(TodayType.value.monospacedDigit())
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                }
                .padding(.top, index == 0 ? 6 : 0)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func opensText(_ app: AppTotal) -> String {
        guard let perOpen = app.perOpen else { return "Not opened from a pickup" }
        let times = app.opens == 1 ? "once" : "\(app.opens) times"
        return "Opened \(times) · \(usageMinutes(perOpen)) each"
    }
}

enum AppFilter: Hashable, CaseIterable {
    case mostUsed, leastUsed, unused

    var title: String {
        switch self {
        case .mostUsed: return "Most used"
        case .leastUsed: return "Least used"
        case .unused: return "Unused"
        }
    }
}

/// The light-green segmented switch from the Your apps design.
struct AppFilterPicker: View {
    @Binding var selection: AppFilter

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppFilter.allCases, id: \.self) { filter in
                let selected = filter == selection
                Button {
                    selection = filter
                } label: {
                    Text(filter.title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.black : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.calm)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

/// Most used, least used and unused apps over the last 4 weeks.
struct YourAppsCard: View {
    let summary: AppsSummary
    @State private var filter: AppFilter

    init(summary: AppsSummary, initialFilter: AppFilter = .mostUsed) {
        self.summary = summary
        _filter = State(initialValue: initialFilter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your apps")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text("Last 4 weeks")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            AppFilterPicker(selection: $filter)
                .padding(.top, 12)
            switch filter {
            case .mostUsed: usedList(summary.mostUsed)
            case .leastUsed: usedList(summary.leastUsed)
            case .unused: unusedList
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private func usedList(_ apps: [AppTotal]) -> some View {
        let leader = max(apps.map(\.duration).max() ?? 0, 1)
        if apps.isEmpty {
            Text("No app use recorded.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 14)
        }
        VStack(spacing: 0) {
            ForEach(apps) { app in
                HStack(spacing: 12) {
                    AppIcon(key: app.key, size: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        AppTitle(key: app.key, name: app.name)
                            .font(.body)
                            .lineLimit(1)
                        AppShareBar(fraction: app.duration / leader)
                    }
                    Text("\(shortDuration(summary.perDay(app))) / day")
                        .font(.subheadline.monospacedDigit())
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var unusedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let checked = summary.checkedCount, checked > 0 {
                if summary.unused.isEmpty {
                    Text("Every app you picked was used")
                        .font(.title3.weight(.bold))
                    Text("\(checked) selected \(checked == 1 ? "app" : "apps")")
                        .font(TodayType.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else {
                    Text("No recorded use in \(AppsSummary.windowDays) days")
                        .font(.title3.weight(.bold))
                    Text("\(summary.unused.count) of \(checked) selected apps")
                        .font(TodayType.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    ForEach(Array(summary.unused.enumerated()), id: \.offset) { index, token in
                        HStack(spacing: 12) {
                            AppIcon(key: .token(token), size: 34)
                            AppTitle(key: .token(token), name: nil)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("0 min")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 9)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                        }
                        .padding(.top, index == 0 ? 8 : 0)
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("iPhone doesn't let one app delete another. To remove an app, press and hold its icon on the Home Screen and tap Remove App.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            } else {
                Text("Find apps you never open")
                    .font(.title3.weight(.bold))
                Text("Screen Time only reports apps you used, so pick the apps to watch with Choose apps to check below.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
        .padding(.top, 14)
    }
}

/// Last 30 days as a treemap: bigger, brighter box = more time.
struct AppsTreemapCard: View {
    let month: AppsMonth
    static let height: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Where your time went")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Last \(AppsMonth.dayCount) days · bigger box = more time")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            GeometryReader { proxy in
                let boxes = month.boxes
                let frames = squarify(boxes.map(\.duration),
                                      in: CGRect(origin: .zero, size: proxy.size))
                ZStack(alignment: .topLeading) {
                    ForEach(boxes.indices, id: \.self) { index in
                        TreemapBox(box: boxes[index], frame: frames[index])
                    }
                }
            }
            .frame(height: Self.height)
            .padding(.top, 12)
            HStack(spacing: 6) {
                Text("Less")
                ForEach([0.0, 0.06, 0.12, 0.3], id: \.self) { share in
                    RoundedRectangle(cornerRadius: 3).fill(TreemapBox.fill(share: share))
                        .frame(width: 16, height: 10)
                }
                Text("More")
            }
            .font(TodayType.chartLabel)
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct TreemapBox: View {
    let box: AppsMonth.Box
    let frame: CGRect
    private let gap: CGFloat = 1.5

    static func fill(share: Double) -> Color {
        switch share {
        case 0.25...: return Theme.calm
        case 0.1...: return Theme.accent
        case 0.05...: return Color(red: 46 / 255, green: 90 / 255, blue: 62 / 255)
        default: return Color(red: 31 / 255, green: 58 / 255, blue: 41 / 255)
        }
    }

    var body: some View {
        let width = max(0, frame.width - gap * 2)
        let height = max(0, frame.height - gap * 2)
        let bright = box.app != nil && box.share >= 0.25
        VStack(alignment: .leading, spacing: 2) {
            if width > 46 && height > 26 {
                Group {
                    if let app = box.app {
                        AppTitle(key: app.key, name: app.name)
                    } else {
                        Text("Other")
                    }
                }
                .font(.system(size: width > 90 && height > 50 ? 15 : 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            if width > 70 && height > 46 {
                Text("\(roundedDuration(box.duration)) · \(Int((box.share * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .opacity(0.85)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(bright ? Color.black : Color.white)
        .padding(7)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(box.app == nil ? Theme.neutralTile : Self.fill(share: box.share),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .offset(x: frame.minX + gap, y: frame.minY + gap)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(spokenDuration(box.duration)), \(Int((box.share * 100).rounded())) percent")
    }
}

/// "35h", "6h", "45m": whole hours from 1 hour up.
func roundedDuration(_ duration: TimeInterval) -> String {
    if duration >= 3_600 { return "\(Int((duration / 3_600).rounded()))h" }
    return shortDuration(duration)
}

/// The week's top 5 apps, each with a small bar per day.
struct TopAppsWeekCard: View {
    let table: UsageTable<AppIdentity>
    let isCurrentWeek: Bool
    static let count = 5

    var body: some View {
        let rows = Array(table.rows.prefix(Self.count))
        let peak = max(rows.flatMap { $0.cells.map(Self.value) }.max() ?? 0, 60)
        VStack(alignment: .leading, spacing: 0) {
            Text(isCurrentWeek ? "Top apps this week" : "Top apps that week")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Each bar is one day, Monday to Sunday")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    AppIcon(key: row.key, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        AppTitle(key: row.key, name: row.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        Text(shortDuration(row.total))
                            .font(TodayType.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    dayBars(row: row, peak: peak)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityValue("\(spokenDuration(row.total)) this week")
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private static func value(_ cell: UsageTable<AppIdentity>.Cell) -> TimeInterval {
        if case let .value(duration) = cell { return duration }
        return 0
    }

    private func dayBars(row: UsageTable<AppIdentity>.Row, peak: TimeInterval) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(row.cells.indices, id: \.self) { index in
                    let duration = Self.value(row.cells[index])
                    RoundedRectangle(cornerRadius: 2)
                        .fill(duration > 0 ? Theme.accent : Theme.neutralTile)
                        .frame(width: 11, height: max(2, 26 * duration / peak))
                }
            }
            .frame(height: 26, alignment: .bottom)
            HStack(spacing: 3) {
                ForEach(table.columns.indices, id: \.self) { index in
                    Text(table.columns[index].start.formatted(.dateTime.weekday(.narrow)))
                        .frame(width: 11)
                }
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Time-of-day habits (Today page)

/// For the top apps of the last 28 full days: on how many days each was used
/// in each part of the day.
struct TimeOfDayHabits {
    struct Row: Identifiable {
        let key: AppIdentity
        let name: String?
        let days: [DayPart: Int]
        var id: AppIdentity { key }
    }

    static let windowDays = 28
    static let rowCount = 3

    let rows: [Row]
    /// Full days Screen Time reported in the window.
    let dayCount: Int

    /// - Parameters:
    ///   - totals: each app's time over the window, to pick the top apps.
    ///   - partDays: the local days each app was used, per part of the day.
    init(totals: [AppIdentity: TimeInterval], partDays: [AppIdentity: [DayPart: Set<Date>]],
         names: [AppIdentity: String], dayCount: Int) {
        let top = sortedByUse(totals.map { AppTotal(key: $0.key, name: names[$0.key], duration: $0.value) })
            .filter { $0.duration > 0 }
            .prefix(Self.rowCount)
        rows = top.map { app in
            Row(key: app.key, name: app.name,
                days: (partDays[app.key] ?? [:]).mapValues(\.count))
        }
        self.dayCount = dayCount
    }

    /// "WhatsApp appeared on 23 of 28 mornings." for the fullest cell, when
    /// that app's name is known.
    var headline: String? {
        var best: (Row, DayPart, Int)?
        for row in rows {
            for part in DayPart.allCases {
                let count = row.days[part] ?? 0
                if count > (best?.2 ?? 0) { best = (row, part, count) }
            }
        }
        guard let best, let name = best.0.name, dayCount > 0 else { return nil }
        return "\(name) appeared on \(best.2) of \(dayCount) \(best.1.pluralName)."
    }
}

extension DayPart {
    /// Column heading in the habits grid.
    var shortTitle: String {
        switch self {
        case .overnight: return "Night"
        case .morning: return "AM"
        case .afternoon: return "PM"
        case .evening: return "Eve"
        }
    }

    var pluralName: String {
        switch self {
        case .overnight: return "nights"
        case .morning: return "mornings"
        case .afternoon: return "afternoons"
        case .evening: return "evenings"
        }
    }
}

struct TimeOfDayHabitsCard: View {
    let habits: TimeOfDayHabits

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Time-of-day habits")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Days with use · last \(habits.dayCount) complete days")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(DayPart.allCases) { part in
                        Text(part.shortTitle)
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(habits.rows) { row in
                    GridRow {
                        AppTitle(key: row.key, name: row.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .frame(width: 84, alignment: .leading)
                        ForEach(DayPart.allCases) { part in
                            cell(row.days[part] ?? 0)
                                .accessibilityLabel("\(part.title), \(row.days[part] ?? 0) days")
                        }
                    }
                }
            }
            .padding(.top, 12)
            if let headline = habits.headline {
                Text(headline)
                    .font(TodayType.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
            Text("Night 12–6 AM · AM 6–12 · PM 12–6 · Eve 6–12")
                .font(TodayType.chartLabel)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func cell(_ count: Int) -> some View {
        let share = Double(count) / Double(max(habits.dayCount, 1))
        let (fill, dark): (Color, Bool) = {
            switch share {
            case 0.7...: return (Color(red: 168 / 255, green: 227 / 255, blue: 184 / 255), true)
            case 0.5...: return (Color(red: 124 / 255, green: 197 / 255, blue: 143 / 255), true)
            case 0.35...: return (Color(red: 63 / 255, green: 117 / 255, blue: 82 / 255), false)
            case 0.18...: return (Color(red: 43 / 255, green: 74 / 255, blue: 53 / 255), false)
            default: return (Color(red: 27 / 255, green: 45 / 255, blue: 33 / 255), false)
            }
        }()
        return Text("\(count)")
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundStyle(dark ? Color.black : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
