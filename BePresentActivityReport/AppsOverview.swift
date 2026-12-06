import DeviceActivity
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

/// "1 hr 20 min", "45 min", "2 hr".
func longDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1 min" }
    let minutes = Int(duration / 60)
    let hours = minutes / 60
    let rest = minutes % 60
    if hours == 0 { return "\(rest) min" }
    return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
}

/// The Summary tab: today's top apps, and every app over the last 4 weeks.
struct AppsSummary {
    /// Today plus the 27 days before it.
    static let windowDays = 28
    static let todayCount = 5
    /// Apps under Most used; every other app is under Least used.
    static let mostUsedCount = 5

    /// Today's most-used apps, most first.
    let today: [AppTotal]
    /// Every app with use in the window, most first.
    let apps: [AppTotal]
    /// Days Screen Time reported in the window.
    let dayCount: Int

    var mostUsed: [AppTotal] { Array(apps.prefix(Self.mostUsedCount)) }
    /// Every app not under Most used, least first.
    var leastUsed: [AppTotal] { Array(apps.dropFirst(Self.mostUsedCount).reversed()) }

    func perDay(_ app: AppTotal) -> TimeInterval { app.duration / Double(max(dayCount, 1)) }

    init(today: [AppTotal], apps: [AppTotal], dayCount: Int) {
        self.today = Array(sortedByUse(today).filter { $0.duration > 0 }.prefix(Self.todayCount))
        self.apps = sortedByUse(apps).filter { $0.duration > 0 }
        self.dayCount = dayCount
    }
}

/// The Monthly tab: each app's time over the last 30 days, by day and by
/// part of the day.
struct AppsMonth {
    static let dayCount = 30
    /// Apps with their own treemap box; the rest share Other.
    static let boxLimit = 5
    /// Below this share an app goes into Other even if it's in the top 5, so
    /// every box is big enough for its full name.
    static let minimumShare = 0.04
    /// Apps in the weekly averages and time-of-day cards.
    static let topCount = 5
    /// Weeks in the weekly averages card.
    static let weekCount = 4

    let apps: [AppTotal]
    /// Time per app per local day.
    let daily: [AppIdentity: [Date: TimeInterval]]
    /// Time per app per part of the day.
    let parts: [AppIdentity: [DayPart: TimeInterval]]
    /// Local days that have ended and that Screen Time reported.
    let fullDays: Set<Date>
    let calendar: Calendar

    var total: TimeInterval { apps.reduce(0) { $0 + $1.duration } }
    var top: [AppTotal] { Array(apps.prefix(Self.topCount)) }

    init(daily: [AppIdentity: [Date: TimeInterval]], parts: [AppIdentity: [DayPart: TimeInterval]],
         names: [AppIdentity: String], fullDays: Set<Date>, calendar: Calendar = UsagePeriod.calendar) {
        self.apps = sortedByUse(daily.map { key, days in
            AppTotal(key: key, name: names[key], duration: days.values.reduce(0, +))
        }).filter { $0.duration > 0 }
        self.daily = daily
        self.parts = parts
        self.fullDays = fullDays
        self.calendar = calendar
    }

    struct Box {
        /// nil for "Other".
        let app: AppTotal?
        let duration: TimeInterval
        let share: Double
        /// Apps in Other.
        var count = 1
    }

    /// The treemap boxes, biggest first, with the rest grouped as "Other".
    var boxes: [Box] {
        let total = self.total
        guard total > 0 else { return [] }
        var boxes: [Box] = []
        var other: TimeInterval = 0
        var otherCount = 0
        for app in apps {
            let share = app.duration / total
            if boxes.count < Self.boxLimit && share >= Self.minimumShare {
                boxes.append(Box(app: app, duration: app.duration, share: share))
            } else {
                other += app.duration
                otherCount += 1
            }
        }
        if other > 0 { boxes.append(Box(app: nil, duration: other, share: other / total, count: otherCount)) }
        return boxes
    }

    /// One week's average time per full day.
    struct WeekAverage: Equatable {
        let weekStart: Date
        let perDay: TimeInterval
    }

    /// Up to the last 4 Monday-to-Sunday weeks with full days, oldest first:
    /// the app's time per full day in each.
    func weeklyAverages(for key: AppIdentity) -> [WeekAverage] {
        var days: [Date: [Date]] = [:]
        for day in fullDays {
            let start = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
            days[start, default: []].append(day)
        }
        let usage = daily[key] ?? [:]
        return days.keys.sorted().suffix(Self.weekCount).map { start in
            let weekDays = days[start] ?? []
            let total = weekDays.reduce(0) { $0 + (usage[$1] ?? 0) }
            return WeekAverage(weekStart: start, perDay: total / Double(max(weekDays.count, 1)))
        }
    }

    /// Change from the previous week to the latest, as a fraction; nil
    /// without two weeks or with no use in the earlier one.
    static func change(_ weeks: [WeekAverage]) -> Double? {
        guard weeks.count >= 2 else { return nil }
        let previous = weeks[weeks.count - 2].perDay
        guard previous > 0 else { return nil }
        return (weeks[weeks.count - 1].perDay - previous) / previous
    }

    /// Share of an app's time in each part of the day.
    func partShares(for key: AppIdentity) -> [DayPart: Double] {
        let times = parts[key] ?? [:]
        let total = times.values.reduce(0, +)
        guard total > 0 else { return [:] }
        return times.mapValues { $0 / total }
    }

    /// "Mostly evenings" or "Mornings and afternoons".
    static func partLabel(_ shares: [DayPart: Double]) -> String? {
        let ranked = DayPart.allCases.sorted { (shares[$0] ?? 0) > (shares[$1] ?? 0) }
        guard let first = ranked.first, (shares[first] ?? 0) > 0 else { return nil }
        if (shares[first] ?? 0) >= 0.45 { return "Mostly \(first.pluralName)" }
        let second = ranked[1]
        let pair = DayPart.allCases.filter { $0 == first || $0 == second }
        return "\(pair[0].pluralName.capitalized) and \(pair[1].pluralName)"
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
        func list(_ totals: [AppIdentity: (TimeInterval, Int)]) -> [AppTotal] {
            totals.map { AppTotal(key: $0.key, name: names[$0.key], duration: $0.value.0, opens: $0.value.1) }
        }
        return AppsSummary(today: list(todays), apps: list(window), dayCount: days.count)
    }
}

struct AppsMonthReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .appsMonth
    let content: (AppsMonth?) -> AppsMonthPage

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> AppsMonth? {
        let calendar = UsagePeriod.calendar
        let today = calendar.startOfDay(for: Date())
        var daily: [AppIdentity: [Date: TimeInterval]] = [:]
        var parts: [AppIdentity: [DayPart: TimeInterval]] = [:]
        var names: [AppIdentity: String] = [:]
        var days = Set<Date>()
        // The host asks for hourly segments over the last 30 days, so each
        // one sits in one day and one part of the day.
        for await device in data {
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                let day = calendar.startOfDay(for: start)
                let part = DayPart(hour: calendar.component(.hour, from: start))
                days.insert(day)
                for await category in segment.categories {
                    for await activity in category.applications {
                        let duration = activity.totalActivityDuration
                        guard duration > 0, let id = AppIdentity(application: activity.application) else { continue }
                        daily[id, default: [:]][day, default: 0] += duration
                        parts[id, default: [:]][part, default: 0] += duration
                        if names[id] == nil, let name = activity.application.localizedDisplayName {
                            names[id] = name
                        }
                    }
                }
            }
        }
        guard !days.isEmpty else { return nil }
        return AppsMonth(daily: daily, parts: parts, names: names,
                         fullDays: days.filter { $0 < today }, calendar: calendar)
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
            AppsUsedCard(summary: summary, initialFilter: initialFilter)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 4)
        // Room above the tab bar.
        .padding(.bottom, 40)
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
        VStack(spacing: 16) {
            AppsTreemapCard(month: month)
            AppWeeklyAveragesCard(month: month)
            AppPartsOfDayCard(month: month)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 4)
        .padding(.bottom, 40)
    }
}

// MARK: - Cards

/// A thin bar on a shared scale: the leader fills the track.
struct AppShareBar: View {
    let fraction: Double
    var color: Color = Theme.calm

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.neutralTile)
                Capsule().fill(color)
                    .frame(width: max(4, proxy.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// An app's icon and full name; the name wraps rather than truncating.
struct AppNameLabel: View {
    let key: AppIdentity
    let name: String?
    var iconSize: CGFloat = 24
    var font: Font = .subheadline.weight(.semibold)

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(key: key, size: iconSize)
            AppTitle(key: key, name: name)
                .font(font)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Today's top 5 apps: time, times opened, and minutes per opening.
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
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(opensText(app))
                            .font(TodayType.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        AppShareBar(fraction: app.duration / leader)
                            .padding(.top, 2)
                    }
                    Text(compactDuration(app.duration))
                        .font(TodayType.value.monospacedDigit())
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                .padding(.vertical, 9)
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
    case mostUsed, leastUsed

    var title: String {
        switch self {
        case .mostUsed: return "Most used"
        case .leastUsed: return "Least used"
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

/// Most used and least used apps over the last 4 weeks: the top 5, then
/// every other app.
struct AppsUsedCard: View {
    let summary: AppsSummary
    @State private var filter: AppFilter

    init(summary: AppsSummary, initialFilter: AppFilter = .mostUsed) {
        self.summary = summary
        _filter = State(initialValue: initialFilter)
    }

    var body: some View {
        let apps = filter == .mostUsed ? summary.mostUsed : summary.leastUsed
        let leader = max(apps.map(\.duration).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 0) {
            AppFilterPicker(selection: $filter)
            Text("Last 4 weeks · top \(AppsSummary.mostUsedCount) under Most used, every other app under Least used")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            if apps.isEmpty {
                Text(filter == .mostUsed ? "No app use recorded." : "Every app you used is under Most used.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            }
            ForEach(apps) { app in
                HStack(spacing: 12) {
                    AppIcon(key: app.key, size: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        AppTitle(key: app.key, name: app.name)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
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
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Last 30 days as a treemap: bigger, brighter box = more time. The top 5
/// apps get boxes with their full names; the rest share Other.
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
        default: return Color(red: 46 / 255, green: 90 / 255, blue: 62 / 255)
        }
    }

    var body: some View {
        let width = max(0, frame.width - gap * 2)
        let height = max(0, frame.height - gap * 2)
        let bright = box.app != nil && box.share >= 0.25
        let large = width > 110 && height > 60
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if let app = box.app {
                    AppTitle(key: app.key, name: app.name)
                } else {
                    Text("Other · \(box.count) \(box.count == 1 ? "app" : "apps")")
                }
            }
            .font(.system(size: large ? 15 : 12, weight: .semibold))
            // Wrap, then shrink, but never cut the name off.
            .lineLimit(3)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
            Text("\(roundedDuration(box.duration)) · \(Int((box.share * 100).rounded()))%")
                .font(.system(size: large ? 12 : 10).monospacedDigit())
                .opacity(0.85)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(bright ? Color.black : Color.white)
        .padding(6)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(box.app == nil ? Theme.neutralTile : Self.fill(share: box.share),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipped()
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

/// Each top app's time per full day in each of the last 4 weeks, and the
/// change against the week before.
struct AppWeeklyAveragesCard: View {
    let month: AppsMonth

    var body: some View {
        let peak = max(month.top.flatMap { month.weeklyAverages(for: $0.key).map(\.perDay) }.max() ?? 0, 60)
        VStack(alignment: .leading, spacing: 0) {
            Text("Weekly averages by app")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Time per day for your top \(AppsMonth.topCount) apps, full days only")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            ForEach(month.top) { app in
                let weeks = month.weeklyAverages(for: app.key)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        AppNameLabel(key: app.key, name: app.name)
                        Spacer(minLength: 8)
                        changeText(AppsMonth.change(weeks))
                            .font(TodayType.caption)
                    }
                    HStack(spacing: 8) {
                        ForEach(weeks.indices, id: \.self) { index in
                            let latest = index == weeks.count - 1
                            VStack(spacing: 4) {
                                Text(longDuration(weeks[index].perDay))
                                    .font(.system(size: 11, weight: latest ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(latest ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                AppShareBar(fraction: weeks[index].perDay / peak,
                                            color: latest ? Theme.calm : Theme.accent)
                                Text(weeks[index].weekStart.formatted(.dateTime.month(.abbreviated).day()))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private func changeText(_ change: Double?) -> some View {
        if let change {
            let percent = Int((abs(change) * 100).rounded())
            if percent == 0 {
                Text("Same as last week").foregroundStyle(.secondary)
            } else {
                Text("\(change < 0 ? "↓" : "↑") \(percent)% vs last week")
                    .foregroundStyle(change < 0 ? Theme.calm : Theme.amber)
            }
        }
    }
}

/// Each top app's time split by part of the day.
struct AppPartsOfDayCard: View {
    let month: AppsMonth

    static func color(_ part: DayPart) -> Color {
        switch part {
        case .overnight: return Color(red: 58 / 255, green: 74 / 255, blue: 107 / 255)
        case .morning: return Color(red: 201 / 255, green: 165 / 255, blue: 74 / 255)
        case .afternoon: return Theme.accent
        case .evening: return Theme.calm
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("When you use your top apps")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text("Share of each app's time by part of day · last \(AppsMonth.dayCount) days")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            ForEach(month.top) { app in
                let shares = month.partShares(for: app.key)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        AppNameLabel(key: app.key, name: app.name)
                        Spacer(minLength: 8)
                        if let label = AppsMonth.partLabel(shares) {
                            Text(label)
                                .font(TodayType.caption)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    shareBar(shares)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
            .padding(.top, 6)
            HStack(spacing: 12) {
                ForEach(DayPart.allCases) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).fill(Self.color(part)).frame(width: 12, height: 10)
                        Text(part.title)
                    }
                }
            }
            .font(TodayType.chartLabel)
            .foregroundStyle(.secondary)
            .padding(.top, 10)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func shareBar(_ shares: [DayPart: Double]) -> some View {
        GeometryReader { proxy in
            let parts = DayPart.allCases.filter { (shares[$0] ?? 0) > 0 }
            let gaps = CGFloat(max(parts.count - 1, 0))
            HStack(spacing: 1) {
                ForEach(parts) { part in
                    let share = shares[part] ?? 0
                    let width = max(2, (proxy.size.width - gaps) * share)
                    ZStack {
                        Rectangle().fill(Self.color(part))
                        if share >= 0.12 {
                            Text("\(Int((share * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(part == .overnight || part == .afternoon ? Color.white : Color.black)
                        }
                    }
                    .frame(width: width)
                }
            }
        }
        .frame(height: 20)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityLabel(DayPart.allCases.map { "\($0.title) \(Int(((shares[$0] ?? 0) * 100).rounded())) percent" }
            .joined(separator: ", "))
    }
}

/// The week's top 5 apps, each with a bar and minutes for every day.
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
            Text("Time per day, Monday to Sunday")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        AppNameLabel(key: row.key, name: row.name)
                        Spacer(minLength: 8)
                        Text(longDuration(row.total))
                            .font(TodayType.caption.monospacedDigit())
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    dayBars(row: row, peak: peak)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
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
        let barHeight: CGFloat = 38
        return VStack(spacing: 3) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(row.cells.indices, id: \.self) { index in
                    let cell = row.cells[index]
                    let duration = Self.value(cell)
                    VStack(spacing: 2) {
                        switch cell {
                        case .value:
                            Text(shortDuration(duration))
                                .font(.system(size: 10).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        case .unavailable:
                            Text("–").font(.system(size: 10)).foregroundStyle(.secondary)
                        case .future:
                            Text(" ").font(.system(size: 10))
                        }
                        RoundedRectangle(cornerRadius: 3)
                            .fill(duration > 0 ? Theme.accent : Theme.neutralTile)
                            .frame(height: max(2, barHeight * duration / peak))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: barHeight + 16, alignment: .bottom)
            HStack(spacing: 5) {
                ForEach(table.columns.indices, id: \.self) { index in
                    Text(table.columns[index].start.formatted(.dateTime.weekday(.narrow)))
                        .frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: 10))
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
