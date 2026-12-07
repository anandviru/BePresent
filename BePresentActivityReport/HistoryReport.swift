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
                hours.append(HourEntry.screenTime(start: segment.dateInterval.start,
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
                           pickupGoal: pickupGoal > 0 ? pickupGoal : nil,
                           bedtimeMinutes: Bedtime.minutes)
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

extension HourEntry {
    /// An hour as Screen Time reports it, minus background noise: with no
    /// pickup, under a minute of "use" is the screen lighting up for a
    /// notification or similar, so it counts as 0, and a first pickup in an
    /// hour with no pickups is ignored.
    static func screenTime(start: Date, duration: TimeInterval, pickups: Int,
                           firstPickup: Date?, longestActivity: DateInterval?) -> HourEntry {
        let noise = pickups == 0 && duration < DayRhythm.minimumActiveDuration
        return HourEntry(start: start, duration: noise ? 0 : duration, pickups: pickups,
                         firstPickup: pickups > 0 ? firstPickup : nil,
                         longestActivity: noise ? nil : longestActivity)
    }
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
    /// Bedtime from Settings, minutes after midnight.
    let bedtimeMinutes: Int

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
         bedtimeMinutes: Int = Bedtime.defaultMinutes,
         calendar: Calendar = UsagePeriod.calendar) {
        self.now = now
        self.bedtimeMinutes = bedtimeMinutes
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

    /// Pickups by hour of the day, averaged over the full days in a range.
    func pickupPattern(over range: [Date]? = nil) -> PickupPattern {
        let full = completedDays(in: range)
        var totals: [Int: Int] = [:]
        for day in full {
            for (hour, count) in hourPickups[day] ?? [:] { totals[hour, default: 0] += count }
        }
        return PickupPattern(hourTotals: totals, dayCount: full.count)
    }

    /// The 7 calendar days before today.
    var lastSevenFullDays: [Date] {
        (1...7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .map { calendar.startOfDay(for: $0) }
    }

    /// Each week's daily averages over its full days, oldest first. The
    /// chart and the table both read these.
    var weekPoints: [WeekPoint] {
        weeks.map { week in
            let average = dailyAverage(over: days(in: week))
            return WeekPoint(week: week, duration: average?.duration, pickups: average?.pickups,
                             isCurrent: week.end > now)
        }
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
            Text("History")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            summaryPanel
            if !data.hasData {
                Text("No Screen Time data for the past 4 weeks yet. iOS keeps about 4 weeks of history on this iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let points = data.weekPoints
            WeeklyTrendCard(points: points, trend: data.weekTrend, calendar: data.calendar)
            WeeklyAveragesTable(points: points, calendar: data.calendar)
            FocusScoreCard(data: data, scope: .week)
            PeakHourCard(pattern: data.pickupPattern())
            SessionStyleCard(data: data, scope: .week)
            WeekRhythmSection(data: data)
            DailyUsageCalendar(data: data, initialSelection: initialSelection)
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 12)
        // Room for the last section above the tab bar.
        .padding(.bottom, 40)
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
            Text("Daily average · past 4 weeks")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: 24) { screenTime; pickupRing }
                } else {
                    HStack(alignment: .top, spacing: 20) { screenTime; pickupRing }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
