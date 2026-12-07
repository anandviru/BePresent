import SwiftUI

// MARK: - Model

/// One waking day, from 4 AM to 4 AM the next morning, so a late night still
/// belongs to the day it started in. Built from hourly Screen Time segments.
struct DayRhythm: Equatable {
    /// Hour a rhythm day starts at, so 1 AM use counts as the night before.
    static let startHour = 4

    struct ActiveHour: Equatable {
        let start: Date
        let duration: TimeInterval
    }

    /// The calendar day this rhythm starts on.
    let day: Date
    /// 4 AM on `day`; the strip runs 24 hours from here.
    let windowStart: Date
    let windowEnd: Date
    /// First pickup of the day, to the minute when Screen Time reports it.
    let firstPickup: Date
    /// Latest moment we know the phone was in use. Screen Time only says
    /// when an hour's first pickup was, so this can be a little early.
    let lastUse: Date
    /// Screen Time logs a few seconds of background activity in hours
    /// nobody touched the phone. An hour counts as used only with a pickup
    /// or at least this much screen time (a session running on from the
    /// hour before has no pickup of its own).
    static let minimumActiveDuration: TimeInterval = 60

    /// Hours with real use, oldest first.
    let activeHours: [ActiveHour]
    /// Longest stretch without the phone between the first and last use.
    /// Counted from the end of a used hour, so it never overstates the break.
    let longestBreak: DateInterval?
    /// Screen time and pickups over the whole 4 AM-to-4 AM day.
    let duration: TimeInterval
    let pickups: Int

    /// Time awake with the phone around: first pickup to last use, at least
    /// an hour so a single early check doesn't read as a frantic rate.
    var awake: TimeInterval { max(3_600, lastUse.timeIntervalSince(firstPickup)) }

    init?(day: Date, entries: [HourEntry], now: Date, calendar: Calendar) {
        guard let start = calendar.date(byAdding: .hour, value: Self.startHour, to: day),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let active = entries
            .filter { $0.start >= start && $0.start < end && $0.start <= now && Self.isUsed($0) }
            .sorted { $0.start < $1.start }
        guard let first = active.first, let last = active.last else { return nil }
        self.day = day
        windowStart = start
        windowEnd = end
        activeHours = active.map { ActiveHour(start: $0.start, duration: $0.duration) }
        duration = active.reduce(0) { $0 + $1.duration }
        pickups = active.reduce(0) { $0 + $1.pickups }
        firstPickup = first.firstPickup ?? first.longestActivity?.start ?? first.start

        // Use lasts at least `duration` into the hour, and through the
        // longest session and the first pickup.
        let hourEnd = last.start.addingTimeInterval(3_600)
        let known = [last.start.addingTimeInterval(last.duration), last.longestActivity?.end, last.firstPickup]
            .compactMap { $0 }.max() ?? last.start
        lastUse = min(known, hourEnd, max(now, last.start))

        var longest: DateInterval?
        for (previous, next) in zip(active, active.dropFirst()) {
            let breakStart = previous.start.addingTimeInterval(3_600)
            let breakEnd = next.firstPickup ?? next.start
            guard breakEnd > breakStart else { continue }
            let gap = DateInterval(start: breakStart, end: breakEnd)
            if gap.duration > (longest?.duration ?? 0) { longest = gap }
        }
        longestBreak = longest
    }

    static func isUsed(_ entry: HourEntry) -> Bool {
        entry.pickups > 0 || entry.duration >= minimumActiveDuration
    }

    /// Position of a time along the 24-hour strip, 0...1.
    func position(of date: Date) -> CGFloat {
        CGFloat(min(1, max(0, date.timeIntervalSince(windowStart) / windowEnd.timeIntervalSince(windowStart))))
    }

    /// Minutes after 4 AM, for averaging times that cross midnight.
    func minutesIntoDay(_ date: Date) -> Double {
        date.timeIntervalSince(windowStart) / 60
    }
}

/// Daily screen time over the last 7 full days against the 7 before.
struct WeekTrend: Equatable {
    /// Days needed in each week before comparing them.
    static let minimumDays = 4

    let recent: TimeInterval
    let previous: TimeInterval

    /// Whole percent change, negative when down.
    var percent: Int {
        guard previous > 0 else { return 0 }
        return Int(((recent - previous) / previous * 100).rounded())
    }

    enum Direction { case down, same, up }

    var direction: Direction {
        if abs(percent) < 3 { return .same }
        return percent < 0 ? .down : .up
    }

    /// "Down 14% from last week".
    var headline: String {
        switch direction {
        case .down: return "Down \(abs(percent))% from last week"
        case .up: return "Up \(percent)% from last week"
        case .same: return "About the same as last week"
        }
    }

    var color: Color {
        switch direction {
        case .down: return Theme.calm
        case .same: return Color.secondary
        case .up: return Theme.amber
        }
    }

    var symbol: String {
        switch direction {
        case .down: return "arrow.down.right"
        case .same: return "equal"
        case .up: return "arrow.up.right"
        }
    }
}

extension HistoryData {
    /// The rhythm day that holds `now`: before 4 AM that is yesterday.
    var currentRhythmDay: Date {
        let shifted = now.addingTimeInterval(-Double(DayRhythm.startHour) * 3_600)
        return calendar.startOfDay(for: shifted)
    }

    func rhythm(for day: Date) -> DayRhythm? {
        DayRhythm(day: day, entries: rhythmEntries, now: now, calendar: calendar)
    }

    /// The last 7 rhythm days, ending with the current one.
    var recentRhythmDays: [Date] {
        (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: currentRhythmDay) }
            .map { calendar.startOfDay(for: $0) }
    }

    /// Average first pickup and last use over the finished days of the last
    /// 7, as minutes after 4 AM. Nil without any finished day.
    var rhythmAverages: (firstPickup: Date, lastUse: Date)? {
        let finished = recentRhythmDays.filter { $0 < currentRhythmDay }.compactMap { rhythm(for: $0) }
        guard !finished.isEmpty else { return nil }
        let count = Double(finished.count)
        let first = finished.reduce(0) { $0 + $1.minutesIntoDay($1.firstPickup) } / count
        let last = finished.reduce(0) { $0 + $1.minutesIntoDay($1.lastUse) } / count
        // Show them on the current day's clock face.
        let base = calendar.date(byAdding: .hour, value: DayRhythm.startHour, to: currentRhythmDay) ?? currentRhythmDay
        return (base.addingTimeInterval(first * 60), base.addingTimeInterval(last * 60))
    }

    /// Longest break over the last 7 days, and the day it was on.
    var longestBreakThisWeek: (interval: DateInterval, day: Date)? {
        recentRhythmDays.compactMap { day in rhythm(for: day)?.longestBreak.map { ($0, day) } }
            .max { $0.0.duration < $1.0.duration }
    }

    /// Last 7 full days against the 7 before, or nil with too little data.
    var weekTrend: WeekTrend? {
        func window(_ offset: Int) -> [Date] {
            (1...7).compactMap { calendar.date(byAdding: .day, value: -($0 + offset), to: today) }
                .map { calendar.startOfDay(for: $0) }
        }
        let recent = completedDays(in: window(0))
        let previous = completedDays(in: window(7))
        guard recent.count >= WeekTrend.minimumDays, previous.count >= WeekTrend.minimumDays,
              let recentAverage = dailyAverage(over: recent)?.duration,
              let previousAverage = dailyAverage(over: previous)?.duration,
              previousAverage > 0 else { return nil }
        return WeekTrend(recent: recentAverage, previous: previousAverage)
    }
}

// MARK: - Views

/// "↘ Down 14% from last week" as a small capsule.
struct WeekTrendPill: View {
    let trend: WeekTrend

    var body: some View {
        Label(trend.headline, systemImage: trend.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(trend.color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(trend.color.opacity(0.14), in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

/// A 4 AM-to-4 AM strip: green blocks for each used hour, a light line under
/// the longest break, and optional sun and moon marks at the ends of the day.
struct RhythmStrip: View {
    let rhythm: DayRhythm?
    var height: CGFloat = 12
    var showsEnds = false
    /// Off while the day is still going, so the moon doesn't mark "now".
    var dayIsOver = true
    /// Bedtime for this day: a tick on the strip, and use after it in amber.
    var bedtime: Date? = nil

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Theme.neutralTile)
                    .frame(height: height)
                if let rhythm {
                    // Awake span, first pickup to last use.
                    let first = rhythm.position(of: rhythm.firstPickup) * width
                    let last = rhythm.position(of: rhythm.lastUse) * width
                    Rectangle()
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: max(2, last - first), height: height)
                        .offset(x: first)
                    ForEach(rhythm.activeHours, id: \.start) { hour in
                        let x = rhythm.position(of: hour.start) * width
                        let blockWidth = max(1.5, width / 24 - 1)
                        let strength = 0.35 + 0.65 * min(1, hour.duration / 1_800)
                        Rectangle()
                            .fill(Theme.accent.opacity(strength))
                            .frame(width: blockWidth, height: height)
                            .offset(x: x)
                        // The part of the hour after bedtime turns amber.
                        if let bedtime, hour.start.addingTimeInterval(3_600) > bedtime {
                            let lateX = max(x, rhythm.position(of: bedtime) * width)
                            Rectangle()
                                .fill(Theme.amber.opacity(strength))
                                .frame(width: max(1, x + blockWidth - lateX), height: height)
                                .offset(x: lateX)
                        }
                    }
                    if let gap = rhythm.longestBreak {
                        let start = rhythm.position(of: gap.start) * width
                        let end = rhythm.position(of: gap.end) * width
                        Capsule()
                            .fill(Theme.calm)
                            .frame(width: max(3, end - start), height: 3)
                            .offset(x: start, y: height + 3)
                    }
                    if let bedtime {
                        Rectangle()
                            .fill(Color.white.opacity(0.55))
                            .frame(width: 1.5, height: height + 6)
                            .offset(x: rhythm.position(of: bedtime) * width - 0.75, y: -3)
                    }
                    if showsEnds {
                        endMark("sun.max.fill", at: first)
                        if dayIsOver { endMark("moon.fill", at: last) }
                    }
                }
            }
        }
        .frame(height: height + 6)
        .accessibilityHidden(true)
    }

    private func endMark(_ symbol: String, at x: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Theme.page)
            .frame(width: 16, height: 16)
            .background(Theme.calm, in: Circle())
            .offset(x: x - 8, y: (height - 16) / 2)
    }
}

/// 4 AM, 10 AM, 4 PM, 10 PM, 4 AM under a strip.
struct RhythmAxis: View {
    private static let hours = [4, 10, 16, 22, 4]

    var body: some View {
        HStack {
            ForEach(Array(Self.hours.enumerated()), id: \.offset) { index, hour in
                if index > 0 { Spacer(minLength: 0) }
                Text(hourText(hour, uppercase: true))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One labeled figure: icon, value, caption.
struct RhythmFigure: View {
    let symbol: String
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.calm)
            Text(value)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

func figures(_ items: [RhythmFigure], stacked: Bool) -> some View {
    Group {
        if stacked {
            VStack(spacing: 14) { ForEach(items.indices, id: \.self) { items[$0] } }
        } else {
            HStack(alignment: .top, spacing: 8) { ForEach(items.indices, id: \.self) { items[$0] } }
        }
    }
}

/// Today's "Your day" card: first pickup, longest break so far, last use
/// last night, over today's strip.
struct TodayRhythmCard: View {
    let data: HistoryData
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let day = data.currentRhythmDay
        let today = data.rhythm(for: day)
        let yesterday = data.calendar.date(byAdding: .day, value: -1, to: day).flatMap { data.rhythm(for: $0) }

        VStack(alignment: .leading, spacing: 14) {
            Text("Your day")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            figures([
                RhythmFigure(symbol: "sun.max.fill",
                             value: today.map { clockText($0.firstPickup, calendar: data.calendar) } ?? "—",
                             caption: "First pickup"),
                RhythmFigure(symbol: "pause.circle.fill",
                             value: today?.longestBreak.map { compactDuration($0.duration) } ?? "—",
                             caption: "Longest break"),
                RhythmFigure(symbol: "moon.fill",
                             value: yesterday.map { clockText($0.lastUse, calendar: data.calendar) } ?? "—",
                             caption: "Last night"),
            ], stacked: typeSize.isAccessibilitySize)
            VStack(spacing: 6) {
                RhythmStrip(rhythm: today, height: 22, showsEnds: true, dayIsOver: false,
                            bedtime: data.bedtimeStart(for: day))
                RhythmAxis()
            }
            RhythmLegend(showsBedtime: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// History's "Day rhythm": one strip per day for the last 7 days, and the
/// week's typical first pickup, last use and longest break.
struct WeekRhythmSection: View {
    let data: HistoryData
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let days = data.recentRhythmDays
        let averages = data.rhythmAverages
        let longest = data.longestBreakThisWeek

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Day rhythm")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Last 7 days, 4 AM to 4 AM")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                figures([
                    RhythmFigure(symbol: "sun.max.fill",
                                 value: averages.map { clockText($0.firstPickup, calendar: data.calendar) } ?? "—",
                                 caption: "Usual first pickup"),
                    RhythmFigure(symbol: "pause.circle.fill",
                                 value: longest.map { compactDuration($0.interval.duration) } ?? "—",
                                 caption: longest.map { "Longest break, \($0.day.formatted(.dateTime.weekday(.abbreviated)))" }
                                     ?? "Longest break"),
                    RhythmFigure(symbol: "moon.fill",
                                 value: averages.map { clockText($0.lastUse, calendar: data.calendar) } ?? "—",
                                 caption: "Usual last use"),
                ], stacked: typeSize.isAccessibilitySize)
                VStack(spacing: 8) {
                    ForEach(days, id: \.self) { day in
                        HStack(spacing: 10) {
                            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .leading)
                            RhythmStrip(rhythm: data.rhythm(for: day), bedtime: data.bedtimeStart(for: day))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide)))
                        .accessibilityValue(spoken(data.rhythm(for: day)))
                    }
                    HStack(spacing: 10) {
                        Color.clear.frame(width: 34, height: 1)
                        RhythmAxis()
                    }
                }
                RhythmLegend(showsBedtime: true)
                let late = data.lateNightCount
                if late.nights > 0 {
                    Label(late.late == 0 ? "Off the phone by bedtime every night"
                                         : "Past bedtime on \(late.late) of the last \(late.nights) nights",
                          systemImage: "moon.zzz.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(late.late == 0 ? Theme.calm : Theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(Theme.neutralTile.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .padding(.top, 4)
    }

    private func spoken(_ rhythm: DayRhythm?) -> String {
        guard let rhythm else { return "No data" }
        var value = "First pickup \(clockText(rhythm.firstPickup, calendar: data.calendar)), last use \(clockText(rhythm.lastUse, calendar: data.calendar))"
        if let gap = rhythm.longestBreak { value += ", longest break \(usageDuration(gap.duration))" }
        return value
    }
}

/// Green = phone use, light line = longest break, amber = after bedtime.
struct RhythmLegend: View {
    var showsBedtime = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { items }
            VStack(alignment: .leading, spacing: 6) { items }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var items: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 12, height: 10)
            Text("Phone use")
        }
        HStack(spacing: 6) {
            Capsule().fill(Theme.calm).frame(width: 14, height: 3)
            Text("Longest break")
        }
        if showsBedtime {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.amber).frame(width: 12, height: 10)
                Text("After bedtime")
            }
        }
    }
}

/// "7:12 AM" in the data's time zone.
func clockText(_ date: Date, calendar: Calendar) -> String {
    var style = Date.FormatStyle(date: .omitted, time: .shortened)
    style.timeZone = calendar.timeZone
    return date.formatted(style)
}
