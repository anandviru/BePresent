import SwiftUI

// Today's own insights: the pace against a usual day, the three habit tiles,
// the busiest hour, and checks or scrolls. Everything reads today's hourly
// Screen Time segments; "usual" is the last 7 full days.

// MARK: - Pace against usual

/// Today's screen time so far against the average of the last 7 full days
/// up to the same time of day.
struct UsualPace: Equatable {
    /// Full days needed before comparing.
    static let minimumDays = 4

    let today: TimeInterval
    let usual: TimeInterval
    let now: Date

    var percent: Int {
        guard usual > 0 else { return 0 }
        return Int(((today - usual) / usual * 100).rounded())
    }

    enum Direction { case less, same, more }

    var direction: Direction {
        if abs(percent) < 3 { return .same }
        return percent < 0 ? .less : .more
    }

    /// "14% less than usual by 2:35 PM".
    func headline(calendar: Calendar) -> String {
        let time = clockText(now, calendar: calendar)
        switch direction {
        case .less: return "\(abs(percent))% less than usual by \(time)"
        case .more: return "\(percent)% more than usual by \(time)"
        case .same: return "About usual for \(time)"
        }
    }

    var color: Color {
        switch direction {
        case .less: return Theme.calm
        case .same: return Color.secondary
        case .more: return Theme.amber
        }
    }

    var symbol: String {
        switch direction {
        case .less: return "arrow.down.right"
        case .same: return "equal"
        case .more: return "arrow.up.right"
        }
    }
}

// MARK: - Checks or scrolls

/// One hour's pickups split into quick checks and scrolls. Screen Time only
/// gives each hour's pickups, total time and longest session, so the longest
/// session is exact and the rest share the hour's remaining time.
struct HourSessions: Equatable {
    /// A pickup at least this long is a scroll; shorter is a quick check.
    static let scrollMinimum: TimeInterval = 2 * 60

    let hour: Int
    let checks: Int
    /// Each scroll's length, longest first.
    let scrolls: [TimeInterval]

    init(hour: Int, checks: Int, scrolls: [TimeInterval]) {
        self.hour = hour
        self.checks = checks
        self.scrolls = scrolls
    }

    /// What a quick check is assumed to take when sharing out an hour.
    static let checkLength: TimeInterval = 45

    init?(hour: Int, pickups: Int, duration: TimeInterval, longest: TimeInterval?) {
        guard pickups > 0 else { return nil }
        self.hour = hour
        // No session reached 2 minutes: every pickup was a quick check.
        if let longest, longest < Self.scrollMinimum {
            checks = pickups
            scrolls = []
            return
        }
        guard let longest else {
            // Unknown longest session: share the time out evenly.
            let average = duration / Double(pickups)
            checks = average >= Self.scrollMinimum ? 0 : pickups
            scrolls = average >= Self.scrollMinimum ? Array(repeating: average, count: pickups) : []
            return
        }
        // The longest session is exact. The other pickups are as few
        // scrolls as the leftover time needs (none longer than the longest),
        // and quick checks of about 45 seconds.
        var result = [min(longest, duration)]
        let others = pickups - 1
        let leftover = max(0, duration - longest)
        var scrollCount = 0
        if others > 0 {
            let needed = (leftover - Double(others) * Self.checkLength) / max(1, longest - Self.checkLength)
            let count = min(others, max(0, Int(needed.rounded(.up))))
            if count > 0 {
                let length = (leftover - Double(others - count) * Self.checkLength) / Double(count)
                if length >= Self.scrollMinimum {
                    result += Array(repeating: min(length, longest), count: count)
                    scrollCount = count
                }
            }
        }
        checks = others - scrollCount
        scrolls = result.sorted(by: >)
    }

    var pickups: Int { checks + scrolls.count }
}

/// Today's checks and scrolls, hour by hour, from the first pickup to now.
struct ChecksAndScrolls: Equatable {
    let hours: [HourSessions]
    /// First and last hour the timeline shows (the current hour).
    let firstHour: Int
    let lastHour: Int

    var checks: Int { hours.reduce(0) { $0 + $1.checks } }
    var scrolls: Int { hours.reduce(0) { $0 + $1.scrolls.count } }
    var pickups: Int { checks + scrolls }

    func sessions(at hour: Int) -> HourSessions? { hours.first { $0.hour == hour } }
}

// MARK: - Busiest hour today

/// The hour with the most minutes so far today; more pickups, then the
/// earlier hour, break ties.
func busiestHourToday(_ usage: TodayUsage) -> Int? {
    let used = usage.hours.filter { $0.value > 0 }
    guard !used.isEmpty else { return nil }
    return used.keys.sorted().max { lhs, rhs in
        let left = usage.hours[lhs] ?? 0, right = usage.hours[rhs] ?? 0
        if left != right { return left < right }
        let leftPickups = usage.hourPickups[lhs] ?? 0, rightPickups = usage.hourPickups[rhs] ?? 0
        if leftPickups != rightPickups { return leftPickups < rightPickups }
        return lhs > rhs
    }
}

// MARK: - Data

extension HistoryData {
    /// Today so far against the usual amount by this time, or nil with too
    /// little history.
    var usualPace: UsualPace? {
        let full = completedDays(in: lastSevenFullDays)
        guard full.count >= UsualPace.minimumDays else { return nil }
        let sinceMidnight = now.timeIntervalSince(today)
        func usedBy(_ day: Date, cutoff: TimeInterval) -> TimeInterval {
            rhythmEntries.reduce(0) { total, entry in
                let offset = entry.start.timeIntervalSince(day)
                guard offset >= 0, offset < 86_400, offset < cutoff else { return total }
                // The hour that holds the cutoff counts in proportion.
                let share = min(1, (cutoff - offset) / 3_600)
                return total + entry.duration * share
            }
        }
        let usual = full.reduce(0) { $0 + usedBy($1, cutoff: sinceMidnight) } / Double(full.count)
        let todaySoFar = usedBy(today, cutoff: .infinity)
        guard usual > 0 else { return nil }
        return UsualPace(today: todaySoFar, usual: usual, now: now)
    }

    /// Today's checks and scrolls, from the first pickup's hour to now.
    var checksAndScrolls: ChecksAndScrolls? {
        let todayEntries = rhythmEntries.filter { calendar.startOfDay(for: $0.start) == today && $0.start <= now }
        let hours = todayEntries.compactMap { entry in
            HourSessions(hour: calendar.component(.hour, from: entry.start), pickups: entry.pickups,
                         duration: entry.duration, longest: entry.longestActivity?.duration)
        }.sorted { $0.hour < $1.hour }
        guard let first = hours.first?.hour else { return nil }
        let current = calendar.component(.hour, from: now)
        return ChecksAndScrolls(hours: hours, firstHour: first, lastHour: max(current, hours.last?.hour ?? first))
    }
}

/// "1–2:30 PM", "11:15 AM–1 PM".
func clockRangeText(_ interval: DateInterval, calendar: Calendar) -> String {
    func parts(_ date: Date) -> (time: String, suffix: String) {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        return (minute == 0 ? "\(twelve)" : String(format: "%d:%02d", twelve, minute), hour < 12 ? "AM" : "PM")
    }
    let start = parts(interval.start), end = parts(interval.end)
    if start.suffix == end.suffix { return "\(start.time)–\(end.time) \(end.suffix)" }
    return "\(start.time) \(start.suffix)–\(end.time) \(end.suffix)"
}

// MARK: - Shared type scale

/// One set of sizes for every Today card so values and labels match.
enum TodayType {
    static let cardTitle = Font.headline
    static let value = Font.title3.weight(.bold)
    static let caption = Font.footnote
    static let chartLabel = Font.caption2
}

// MARK: - Views

/// "↘ 14% less than usual by 2:35 PM".
struct UsualPacePill: View {
    let pace: UsualPace
    let calendar: Calendar

    var body: some View {
        Label(pace.headline(calendar: calendar), systemImage: pace.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(pace.color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(pace.color.opacity(0.14), in: Capsule())
            .accessibilityElement(children: .combine)
    }
}

/// First pickup, longest break (with when), and time per pickup.
struct TodayHabitTiles: View {
    let usage: TodayUsage
    let data: HistoryData
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let rhythm = data.rhythm(for: data.currentRhythmDay)
        let perPickup = usage.pickups.flatMap { $0 > 0 ? usage.total / Double($0) : nil }
        let tiles = [
            HabitTile(symbol: "sun.max.fill",
                      value: rhythm.map { clockText($0.firstPickup, calendar: data.calendar) },
                      caption: "First pickup", detail: nil),
            HabitTile(symbol: "pause.circle.fill",
                      value: rhythm?.longestBreak.map { compactDuration($0.duration) },
                      caption: "Longest break",
                      detail: rhythm?.longestBreak.map { clockRangeText($0, calendar: data.calendar) }),
            HabitTile(symbol: "timer",
                      value: perPickup.map(usageMinutes),
                      caption: "Per pickup", detail: "on average"),
        ]
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10),
                            count: typeSize.isAccessibilitySize ? 1 : 3)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(tiles.indices, id: \.self) { tiles[$0] }
        }
    }
}

struct HabitTile: View {
    let symbol: String
    let value: String?
    let caption: String
    let detail: String?

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.calm)
            Text(value ?? "—")
                .font(TodayType.value.monospacedDigit())
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.top, 2)
            Text(caption)
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
            Text(detail ?? " ")
                .font(TodayType.caption.monospacedDigit())
                .foregroundStyle(detail == nil || caption != "Longest break" ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The busiest hour so far today by minutes, over 24 bars with each hour's
/// pickups printed at the top of its bar.
struct BusiestHourTodayCard: View {
    let usage: TodayUsage

    private let chartHeight: CGFloat = 76

    var body: some View {
        let busiest = busiestHourToday(usage)
        let peak = max(usage.hours.values.max() ?? 0, 60)
        VStack(alignment: .leading, spacing: 4) {
            Text("Busiest hour")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            if let hour = busiest {
                Text(hourRangeText(hour))
                    .font(TodayType.value.monospacedDigit())
                Text("\(usageMinutes(usage.hours[hour] ?? 0)) · \(pickupText(usage.hourPickups[hour] ?? 0))")
                    .font(TodayType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("No phone use yet today")
                    .font(TodayType.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    bar(hour: hour, peak: peak, isBusiest: hour == busiest)
                }
            }
            .frame(height: chartHeight, alignment: .bottom)
            .padding(.top, 10)
            HourAxis(hours: [0, 6, 12, 18, 24], span: 0...24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func bar(hour: Int, peak: TimeInterval, isBusiest: Bool) -> some View {
        let minutes = usage.hours[hour] ?? 0
        let pickups = usage.hourPickups[hour] ?? 0
        if minutes > 0 || pickups > 0 {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isBusiest ? Theme.calm : Theme.accent.opacity(0.6))
                .frame(height: max(16, chartHeight * minutes / peak))
                .overlay(alignment: .top) {
                    Text("\(pickups)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(isBusiest ? Theme.page : Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(hourRangeText(hour))
                .accessibilityValue("\(usageMinutes(minutes)), \(pickupText(pickups))")
        } else {
            Rectangle()
                .fill(Theme.neutralTile)
                .frame(height: 2)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }
}

/// Hour labels spread under a chart: 12 AM, 6 AM, Noon, 6 PM, 12 AM.
struct HourAxis: View {
    let hours: [Int]
    let span: ClosedRange<Int>

    var body: some View {
        GeometryReader { proxy in
            ForEach(hours, id: \.self) { hour in
                let fraction = CGFloat(hour - span.lowerBound) / CGFloat(max(1, span.upperBound - span.lowerBound))
                Text(label(hour))
                    .font(TodayType.chartLabel)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: min(max(fraction * proxy.size.width, 14), proxy.size.width - 14), y: 7)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private func label(_ hour: Int) -> String {
        let normalized = hour % 24
        return normalized == 12 ? "Noon" : hourText(normalized, uppercase: true)
    }
}

/// Today's pickups split into quick checks and scrolls: one split bar for the
/// day, then each hour's pickups stacked (scroll blocks with their minutes,
/// rings for checks) from the first pickup to now.
struct ChecksScrollsCard: View {
    let data: ChecksAndScrolls?

    private let ring: CGFloat = 10
    private let gap: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Checks or scrolls")
                    .font(TodayType.cardTitle)
                    .accessibilityAddTraits(.isHeader)
                if let data {
                    Text("Today's \(pickupText(data.pickups)), split by how long they lasted")
                        .font(TodayType.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let data, data.pickups > 0 {
                splitBar(data)
                timeline(data)
                legend
            } else {
                Text("No pickups yet today")
                    .font(TodayType.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func splitBar(_ data: ChecksAndScrolls) -> some View {
        GeometryReader { proxy in
            let total = CGFloat(max(data.pickups, 1))
            let checkWidth = data.scrolls == 0 ? proxy.size.width
                : data.checks == 0 ? 0 : max(70, (proxy.size.width - 2) * CGFloat(data.checks) / total)
            HStack(spacing: 2) {
                if data.checks > 0 {
                    Text("\(data.checks) \(data.checks == 1 ? "check" : "checks")")
                        .foregroundStyle(Theme.calm)
                        .padding(.leading, 10)
                        .frame(width: min(checkWidth, data.scrolls == 0 ? proxy.size.width : proxy.size.width - 72),
                               height: 26, alignment: .leading)
                        .background(Theme.calm.opacity(0.22))
                }
                if data.scrolls > 0 {
                    Text("\(data.scrolls) \(data.scrolls == 1 ? "scroll" : "scrolls")")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                        .background(Theme.accent)
                }
            }
            .font(TodayType.caption.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today's pickups")
        .accessibilityValue("\(data.checks) quick checks, \(data.scrolls) scrolls")
    }

    private func blockHeight(_ duration: TimeInterval) -> CGFloat {
        min(48, max(16, CGFloat(duration / 60) * 2.4))
    }

    private func columnHeight(_ sessions: HourSessions) -> CGFloat {
        let blocks = sessions.scrolls.reduce(0) { $0 + blockHeight($1) }
        let count = sessions.scrolls.count + sessions.checks
        return blocks + CGFloat(sessions.checks) * ring + CGFloat(max(0, count - 1)) * gap
    }

    private func timeline(_ data: ChecksAndScrolls) -> some View {
        let hours = Array(data.firstHour...data.lastHour)
        let tallest = data.hours.map(columnHeight).max() ?? 0
        return VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(hours, id: \.self) { hour in
                    column(data.sessions(at: hour))
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(hourRangeText(hour))
                        .accessibilityValue(spoken(data.sessions(at: hour)))
                }
            }
            .frame(height: max(60, tallest + 4), alignment: .bottom)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            }
            HourAxis(hours: axisHours(hours), span: data.firstHour...(data.lastHour + 1))
        }
    }

    /// Every other hour, or fewer on a long day, centered under its column.
    private func axisHours(_ hours: [Int]) -> [Int] {
        let step = hours.count > 12 ? 4 : 2
        return hours.enumerated().filter { $0.offset % step == 0 }.map { $0.element }
    }

    @ViewBuilder
    private func column(_ sessions: HourSessions?) -> some View {
        if let sessions {
            VStack(spacing: gap) {
                ForEach(0..<sessions.checks, id: \.self) { _ in
                    Circle().strokeBorder(Theme.calm, lineWidth: 2).frame(width: ring, height: ring)
                }
                ForEach(Array(sessions.scrolls.enumerated()), id: \.offset) { _, length in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Theme.accent)
                        .frame(maxWidth: 24)
                        .frame(height: blockHeight(length))
                        .overlay {
                            Text("\(max(2, Int((length / 60).rounded())))m")
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .padding(.horizontal, 1)
                        }
                }
            }
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle().strokeBorder(Theme.calm, lineWidth: 2).frame(width: ring, height: ring)
                Text("Quick check (under 2 min)")
            }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 12, height: 10)
                Text("Scroll")
            }
        }
        .font(TodayType.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityHidden(true)
    }

    private func spoken(_ sessions: HourSessions?) -> String {
        guard let sessions else { return "No pickups" }
        let minutes = sessions.scrolls.map { "\(max(2, Int(($0 / 60).rounded()))) minutes" }
        var parts = ["\(sessions.checks) quick \(sessions.checks == 1 ? "check" : "checks")"]
        if !minutes.isEmpty { parts.append("scrolls of \(minutes.joined(separator: ", "))") }
        return parts.joined(separator: ", ")
    }
}
