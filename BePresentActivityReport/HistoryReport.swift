import Charts
import DeviceActivity
import SwiftUI

/// History: the current Monday-to-Sunday week and the three before it, drawn
/// like the Today page. Built from hourly segments so the time-of-day blocks
/// and the day totals come from the same numbers.
struct HistoryReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .history
    let content: (HistoryData) -> HistoryPageView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> HistoryData {
        var hours: [HourEntry] = []
        var lastUpdated: Date?
        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                hours.append(HourEntry(start: segment.dateInterval.start,
                                       duration: segment.totalActivityDuration,
                                       // Same pickup count as Today.
                                       pickups: await pickups(in: segment),
                                       firstPickup: segment.firstPickup,
                                       longestActivity: segment.longestActivity))
            }
        }
        let goals = DailyGoals.store
        let screenGoal = goals.integer(forKey: DailyGoals.screenTimeMinutesKey)
        let pickupGoal = goals.integer(forKey: DailyGoals.pickupsKey)
        return HistoryData(now: Date(), hours: hours, lastUpdated: lastUpdated,
                           screenTimeGoal: screenGoal > 0 ? TimeInterval(screenGoal * 60) : nil,
                           pickupGoal: pickupGoal > 0 ? pickupGoal : nil)
    }
}

/// One hourly Screen Time segment.
struct HourEntry {
    let start: Date
    let duration: TimeInterval
    let pickups: Int
    /// When the first pickup in this hour happened, if any.
    var firstPickup: Date? = nil
    /// The longest continuous session in this hour, if any.
    var longestActivity: DateInterval? = nil
}

struct HistoryData {
    enum Day: Equatable {
        case value(duration: TimeInterval, pickups: Int)
        /// Screen Time has nothing for this day.
        case unavailable
        case future
    }

    /// How many weeks History covers, including the current one.
    static let weekCount = 4

    let now: Date
    let calendar: Calendar
    /// Oldest first; the last one is the current week.
    let weeks: [UsagePeriod]
    /// Every day of those weeks, oldest first.
    let days: [Date]
    let today: Date
    let screenTimeGoal: TimeInterval?
    let pickupGoal: Int?

    /// Every hour from the first week on, for the day rhythm strips.
    let rhythmEntries: [HourEntry]

    private let durations: [Date: TimeInterval]
    private let pickupCounts: [Date: Int]
    private let covered: Set<Date>
    private let partDurations: [Date: [DayPart: TimeInterval]]
    private let partPickups: [Date: [DayPart: Int]]
    private let hourPickups: [Date: [Int: Int]]

    init(now: Date, hours: [HourEntry], lastUpdated: Date?,
         screenTimeGoal: TimeInterval? = nil, pickupGoal: Int? = nil,
         calendar: Calendar = UsagePeriod.calendar) {
        self.now = now
        self.calendar = calendar
        self.screenTimeGoal = screenTimeGoal
        self.pickupGoal = pickupGoal
        let current = UsagePeriod.containing(now, kind: .week, calendar: calendar)
        weeks = (0..<Self.weekCount).reversed().map { current.shifted(by: -$0, calendar: calendar) }
        var days: [Date] = []
        var day = weeks[0].start
        while day < current.end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        self.days = days
        let today = calendar.startOfDay(for: now)
        self.today = today

        var durations: [Date: TimeInterval] = [:]
        var pickupCounts: [Date: Int] = [:]
        var partDurations: [Date: [DayPart: TimeInterval]] = [:]
        var partPickups: [Date: [DayPart: Int]] = [:]
        var hourPickups: [Date: [Int: Int]] = [:]
        var segmentDays = Set<Date>()
        for entry in hours {
            let day = calendar.startOfDay(for: entry.start)
            guard day >= weeks[0].start, day <= today, entry.start <= now else { continue }
            let hour = calendar.component(.hour, from: entry.start)
            let part = DayPart(hour: hour)
            hourPickups[day, default: [:]][hour, default: 0] += entry.pickups
            segmentDays.insert(day)
            durations[day, default: 0] += entry.duration
            pickupCounts[day, default: 0] += entry.pickups
            partDurations[day, default: [:]][part, default: 0] += entry.duration
            partPickups[day, default: [:]][part, default: 0] += entry.pickups
        }
        // A day without segments still counts as a confirmed zero when it sits
        // between the first reported day and Screen Time's last update.
        var covered = segmentDays
        if let first = segmentDays.min(), let lastUpdated {
            let lastDay = min(calendar.startOfDay(for: lastUpdated), today)
            var day = first
            while day <= lastDay {
                covered.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = calendar.startOfDay(for: next)
            }
        }
        self.durations = durations
        let firstWeekStart = weeks[0].start
        rhythmEntries = hours.filter { $0.start >= firstWeekStart && $0.start <= now }
        self.pickupCounts = pickupCounts
        self.covered = covered
        self.partDurations = partDurations
        self.partPickups = partPickups
        self.hourPickups = hourPickups
    }

    /// Busiest pickup hour over the full days with data.
    var busiestHour: BusiestHour {
        let full = completedDays()
        var totals: [Int: Int] = [:]
        for day in full {
            for (hour, count) in hourPickups[day] ?? [:] { totals[hour, default: 0] += count }
        }
        return BusiestHour(hourPickups: totals, dayCount: full.count)
    }

    /// The last 7 days, ending today.
    var recentDays: [Date] {
        Array(days.filter { $0 <= today }.suffix(7))
    }

    var hasData: Bool { !covered.isEmpty }

    func day(_ day: Date) -> Day {
        if day > today { return .future }
        guard covered.contains(day) else { return .unavailable }
        return .value(duration: durations[day] ?? 0, pickups: pickupCounts[day] ?? 0)
    }

    /// Full days with data, used for averages. Today is left out because it
    /// isn't over yet.
    func completedDays(in range: [Date]? = nil) -> [Date] {
        (range ?? days).filter { $0 < today && covered.contains($0) }
    }

    func days(in week: UsagePeriod) -> [Date] {
        days.filter { $0 >= week.start && $0 < week.end }
    }

    /// Average screen time and pickups per completed day, or nil without any.
    func dailyAverage(over range: [Date]? = nil) -> (duration: TimeInterval, pickups: Double)? {
        let full = completedDays(in: range)
        guard !full.isEmpty else { return nil }
        let count = Double(full.count)
        let duration = full.reduce(0) { $0 + (durations[$1] ?? 0) } / count
        let pickups = Double(full.reduce(0) { $0 + (pickupCounts[$1] ?? 0) }) / count
        return (duration, pickups)
    }

    /// Average per completed day for one part of the day. Durations are summed
    /// before dividing or rounding.
    func partAverage(_ part: DayPart) -> DayPartSummary {
        let full = completedDays()
        guard !full.isEmpty else { return DayPartSummary(phase: .completed, duration: nil, pickups: nil) }
        let count = Double(full.count)
        let duration = full.reduce(0) { $0 + (partDurations[$1]?[part] ?? 0) } / count
        let pickups = Double(full.reduce(0) { $0 + (partPickups[$1]?[part] ?? 0) }) / count
        return DayPartSummary(phase: .completed, duration: duration, pickups: Int(pickups.rounded()))
    }
}

// MARK: - Page

struct HistoryPageView: View {
    let data: HistoryData

    var body: some View {
        ScrollView(.vertical) {
            HistoryPageContent(data: data)
        }
        .scrollIndicators(.visible)
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct HistoryPageContent: View {
    let data: HistoryData

    var initialSelection: Date?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            summaryPanel
            if !data.hasData {
                Text("No Screen Time data for the past 4 weeks yet. iOS keeps about 4 weeks of history on this iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let trend = data.weekTrend {
                WeekTrendCard(trend: trend)
            }
            WeekRhythmSection(data: data)
            BusiestHourCard(busiest: data.busiestHour,
                            caption: "Daily average for this hour over the past 4 weeks, full days only.")
            section("Weekly averages", subtitle: "Per day, full days only") { weekRows }
            section("Last 7 days", subtitle: "Pickups each day, including today so far") {
                PickupWeekChart(days: data.recentDays, counts: recentCounts)
            }
            section("Time of day", subtitle: "Average per day") { partGrid }
            DailyUsageCalendar(data: data, initialSelection: initialSelection)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 12)
        // Room for the last section above the tab bar.
        .padding(.bottom, 40)
    }

    private var recentCounts: [Date: Int] {
        var counts: [Date: Int] = [:]
        for day in data.recentDays {
            if case let .value(_, pickups) = data.day(day) { counts[day] = pickups }
        }
        return counts
    }

    private func section<Content: View>(_ title: LocalizedStringKey, subtitle: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(.top, 4)
    }

    // MARK: Summary

    private var summaryPanel: some View {
        let average = data.dailyAverage()
        let pickups = average.map { Int($0.pickups.rounded()) }
        let screenTime = GoalRing(
            value: average.map { compactDuration($0.duration) },
            label: "Screen time a day",
            state: GoalRingState(actual: average?.duration ?? 0, goal: data.screenTimeGoal),
            spokenValue: average.map { usageDuration($0.duration) + " a day on average" }
        )
        let pickupRing = GoalRing(
            value: pickups.map { $0.formatted() },
            label: "Pickups a day",
            state: GoalRingState(actual: Double(pickups ?? 0), goal: data.pickupGoal.map(Double.init)),
            spokenValue: pickups.map { "\($0.formatted()) a day on average" }
        )
        return VStack(spacing: 14) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 24) { screenTime; pickupRing }
                } else {
                    HStack(alignment: .top, spacing: 20) { screenTime; pickupRing }
                }
            }
            Text("Daily average · past 4 weeks")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Weeks

    private var weekRows: some View {
        let averages = data.weeks.map { data.dailyAverage(over: data.days(in: $0)) }
        let peak = averages.compactMap { $0?.duration }.max() ?? 0
        return VStack(spacing: 8) {
            ForEach(Array(zip(data.weeks, averages).enumerated()), id: \.offset) { _, pair in
                WeekRow(week: pair.0, average: pair.1, peak: peak, calendar: data.calendar,
                        isCurrent: pair.0.end > data.now)
            }
        }
    }

    // MARK: Time of day

    private var partGrid: some View {
        let summaries = DayPart.allCases.map { data.partAverage($0) }
        let peak = summaries.compactMap(\.duration).max() ?? 0
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12),
                            count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(DayPart.allCases.enumerated()), id: \.element) { index, part in
                DayPartTile(part: part, summary: summaries[index], peak: peak)
            }
        }
    }
}

/// One day in the 4-week calendar: date and screen time, shaded by use.
struct HistoryDayTile: View {
    let date: Date
    let state: HistoryData.Day
    let peak: TimeInterval
    let goal: TimeInterval?
    let isSelected: Bool

    private let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    var body: some View {
        VStack(spacing: 2) {
            Text(date.formatted(.dateTime.day()))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(valueText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(state == .future ? Color.secondary : Color.primary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                shape.fill(Theme.neutralTile)
                shape.fill(Theme.accent.opacity(shading))
            }
        }
        .overlay(alignment: .topTrailing) {
            // Over the daily screen time goal.
            if case let .value(duration, _) = state, let goal, duration > goal {
                Circle().fill(Theme.red).frame(width: 5, height: 5).padding(4)
            }
        }
        .overlay {
            if isSelected { shape.strokeBorder(Theme.accent, lineWidth: 1.5) }
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var valueText: String {
        switch state {
        case let .value(duration, _): return shortDuration(duration)
        case .unavailable: return "–"
        case .future: return " "
        }
    }

    private var shading: Double {
        guard case let .value(duration, _) = state, duration > 0 else { return 0 }
        return 0.15 + 0.45 * min(1, duration / max(peak, 3_600))
    }

    private var spokenValue: String {
        switch state {
        case let .value(duration, pickups):
            var value = "\(usageDuration(duration)), \(pickupText(pickups))"
            if let goal, duration > goal { value += ", over daily goal" }
            return value
        case .unavailable: return "No Screen Time data"
        case .future: return "Upcoming"
        }
    }
}

/// One week's daily averages with a bar against the busiest week.
struct WeekRow: View {
    let week: UsagePeriod
    let average: (duration: TimeInterval, pickups: Double)?
    let peak: TimeInterval
    let calendar: Calendar
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(isCurrent ? "This week" : shortLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let average {
                    Text(compactDuration(average.duration))
                        .font(.headline.monospacedDigit())
                    Text("· \(pickupText(Int(average.pickups.rounded())))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("—").font(.headline).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track.opacity(0.5))
                    if let average, peak > 0 {
                        Capsule().fill(Theme.accent)
                            .frame(width: max(4, proxy.size.width * average.duration / peak))
                    }
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .padding(14)
        .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCurrent ? "This week" : week.label(calendar: calendar))
        .accessibilityValue(average.map {
            "\(usageDuration($0.duration)) and \(pickupText(Int($0.pickups.rounded()))) a day on average"
        } ?? "No full days with data")
    }

    /// "Nov 16–22" or "Nov 30 – Dec 6".
    private var shortLabel: String {
        let last = calendar.date(byAdding: .day, value: -1, to: week.end) ?? week.end
        let start = week.start.formatted(.dateTime.month(.abbreviated).day())
        if calendar.component(.month, from: week.start) == calendar.component(.month, from: last) {
            return "\(start)–\(last.formatted(.dateTime.day()))"
        }
        return "\(start) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// Pickups for each of the last 7 days as bars, busiest day highlighted.
/// Moved from the old Pickups tab.
struct PickupWeekChart: View {
    let days: [Date]
    /// Pickups per day; a missing day has no Screen Time data.
    let counts: [Date: Int]

    var body: some View {
        let highest = days.compactMap { counts[$0] }.max() ?? 0
        let busiest = days.filter { highest > 0 && counts[$0] == highest }

        VStack(alignment: .leading, spacing: 10) {
            if let latest = busiest.last {
                Text("Peak: \(latest.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) · \(pickupText(highest))")
                    .font(.subheadline.weight(.semibold))
                if busiest.count > 1 {
                    Text("\(busiest.count) days tied for the most pickups.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(counts.isEmpty ? "No daily data yet" : "No pickups recorded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Chart(days, id: \.self) { day in
                let count = counts[day]
                BarMark(
                    x: .value("Day", day.formatted(.dateTime.weekday(.abbreviated))),
                    y: .value("Pickups", count ?? 0)
                )
                .foregroundStyle(busiest.contains(day) ? Theme.accent : Theme.accent.opacity(0.45))
                .cornerRadius(4)
                .annotation(position: .top, spacing: 2) {
                    if let count {
                        Text(count.formatted())
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()))
                .accessibilityValue(count.map { pickupText($0) } ?? "No data")
            }
            .chartYScale(domain: 0...max(1, Double(highest) * 1.15))
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .frame(height: 150)
            Text("A blank day has no data.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// "Daily usage": the 4-week calendar of days, shaded by screen time, with a
/// detail line for the tapped day. The last section on Today and History.
struct DailyUsageCalendar: View {
    let data: HistoryData
    @State private var selectedDay: Date?

    init(data: HistoryData, initialSelection: Date? = nil) {
        self.data = data
        _selectedDay = State(initialValue: initialSelection)
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 7)
        let peak = data.days.compactMap { day -> TimeInterval? in
            if case let .value(duration, _) = data.day(day) { return duration }
            return nil
        }.max() ?? 0
        let shown = selectedDay ?? data.today

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Daily usage")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(rangeLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    Text(data.days[index].formatted(.dateTime.weekday(.narrow)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
                ForEach(data.days, id: \.self) { day in
                    Button {
                        selectedDay = day
                    } label: {
                        HistoryDayTile(date: day, state: data.day(day), peak: peak,
                                       goal: data.screenTimeGoal, isSelected: shown == day)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(detail(for: shown))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var rangeLabel: String {
        guard let first = data.days.first, let last = data.days.last else { return "" }
        return UsagePeriod(kind: .week, start: first,
                           end: data.calendar.date(byAdding: .day, value: 1, to: last) ?? last)
            .label(calendar: data.calendar)
    }

    private func detail(for day: Date) -> String {
        let label = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        switch data.day(day) {
        case .future:
            return label
        case .unavailable:
            return "\(label) · No Screen Time data"
        case let .value(duration, pickups):
            let suffix = day == data.today ? " so far" : ""
            return "\(label) · \(usageDuration(duration)) · \(pickupText(pickups))\(suffix)"
        }
    }
}
