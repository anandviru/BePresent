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

/// Overview or Details, below the rings.
struct TodaySectionSwitch: View {
    @Binding var selection: TodaySection

    var body: some View {
        HStack(spacing: 2) {
            ForEach([("Overview", TodaySection.overview), ("Details", TodaySection.details)], id: \.1) { option in
                let selected = selection == option.1
                Button {
                    selection = option.1
                } label: {
                    Text(option.0)
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Theme.neutralTile, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// First pickup, longest break (with when), and the busiest hour.
struct TodayHabitTiles: View {
    let usage: TodayUsage
    let data: HistoryData
    /// Short screens drop the icons so Overview fits without scrolling.
    var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let rhythm = data.rhythm(for: data.currentRhythmDay)
        let busiest = busiestHourToday(usage)
        let tiles = [
            HabitTile(symbol: "sun.max.fill", showsIcon: !compact,
                      value: rhythm.map { clockText($0.firstPickup, calendar: data.calendar) },
                      caption: "First pickup", detail: nil),
            HabitTile(symbol: "pause.circle.fill", assetName: "Monk", showsIcon: !compact,
                      value: rhythm?.longestBreak.map { compactDuration($0.duration) },
                      caption: "Longest break",
                      detail: rhythm?.longestBreak.map { clockRangeText($0, calendar: data.calendar) }),
            HabitTile(symbol: "chart.bar.fill", showsIcon: !compact,
                      value: busiest.map(hourRangeText),
                      caption: "Busiest hour",
                      detail: busiest.map { usageMinutes(usage.hours[$0] ?? 0) }),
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
    /// An image from Monk.xcassets drawn instead of the SF Symbol.
    var assetName: String? = nil
    var showsIcon = true
    let value: String?
    let caption: String
    let detail: String?

    var body: some View {
        VStack(spacing: 2) {
            if showsIcon { icon }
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
                .foregroundStyle(detail == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        if let assetName {
            // The monk from the app icon; same height as a .title3 symbol row.
            Image(assetName, bundle: Bundle(for: ReportBundleToken.self))
                .resizable()
                .scaledToFit()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.calm)
        }
    }
}

/// Finds the bundle these views were compiled into (the report extension,
/// or the test bundle), where Monk.xcassets lives.
final class ReportBundleToken {}

// MARK: - Hour charts

/// Sizes shared by the three hourly charts so their hours line up.
enum HourChart {
    static let gap: CGFloat = 2

    /// Center of an hour's column across a width of 24 columns.
    static func center(_ hour: Int, width: CGFloat) -> CGFloat {
        (CGFloat(hour) + 0.5) * width / 24
    }
}

/// Every hour as a bare number (12, 1 … 11, 12, 1 … 11), a thin line at noon,
/// and AM and PM once under each half.
struct HourNumberAxis: View {
    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Text("\(hour % 12 == 0 ? 12 : hour % 12)")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 0) {
                Text("AM").frame(maxWidth: .infinity)
                Text("PM").frame(maxWidth: .infinity)
            }
            .font(TodayType.chartLabel)
            .foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }
}

/// The noon line drawn through a chart and its axis.
struct NoonDivider: View {
    var body: some View {
        GeometryReader { proxy in
            Rectangle()
                .fill(Theme.track)
                .frame(width: 1)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A chart area with the shared hour axis under it and the noon line through both.
struct HourChartFrame<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 4) {
            content()
                .frame(height: height, alignment: .bottom)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                }
            HourNumberAxis()
        }
        .overlay { NoonDivider() }
    }
}

/// One number per hour as 24 bars with the number inside each bar; the
/// highest hour is brightest. Minutes by hour and Pickups by hour share it.
struct HourBarsCard: View {
    let title: String
    let subtitle: String
    let emptyText: String
    /// Value per local hour, keyed 0–23.
    let values: [Int: Double]
    /// The bar drawn brightest, if any.
    let highlighted: Int?
    /// Smallest top of the scale, so a quiet day never looks busy.
    let minimumPeak: Double
    let spokenValue: (Int, Double) -> String

    private let chartHeight: CGFloat = 80

    var body: some View {
        let peak = max(values.values.max() ?? 0, minimumPeak)
        let hasData = values.values.contains { $0 > 0 }
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text(hasData ? subtitle : emptyText)
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HourChartFrame(height: chartHeight) {
                HStack(alignment: .bottom, spacing: HourChart.gap) {
                    ForEach(0..<24, id: \.self) { hour in
                        bar(hour: hour, peak: peak, isHighlighted: hour == highlighted)
                    }
                }
            }
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func bar(hour: Int, peak: Double, isHighlighted: Bool) -> some View {
        let value = values[hour] ?? 0
        if value > 0 {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isHighlighted ? Theme.calm : Theme.accent.opacity(0.6))
                .frame(height: max(16, chartHeight * value / peak))
                .overlay(alignment: .top) {
                    Text("\(max(1, Int(value.rounded())))")
                        .font(.system(size: 8, weight: .bold).monospacedDigit())
                        .foregroundStyle(isHighlighted ? Theme.page : Color.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(hourRangeText(hour))
                .accessibilityValue(spokenValue(hour, value))
        } else {
            Rectangle()
                .fill(Theme.neutralTile)
                .frame(height: 2)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }
}

/// Minutes of screen time in each of the 24 hours; the busiest hour is brightest.
struct MinutesByHourCard: View {
    let usage: TodayUsage

    var body: some View {
        HourBarsCard(title: "Minutes by hour",
                     subtitle: "Screen time in each hour today",
                     emptyText: "No phone use yet today",
                     values: usage.hours.mapValues { $0 / 60 },
                     highlighted: busiestHourToday(usage),
                     minimumPeak: 1,
                     spokenValue: { hour, _ in
                         "\(usageMinutes(usage.hours[hour] ?? 0)), \(pickupText(usage.hourPickups[hour] ?? 0))"
                     })
    }
}

/// Pickups in each of the 24 hours; the hour with the most is brightest.
struct PickupsByHourCard: View {
    let usage: TodayUsage

    var body: some View {
        HourBarsCard(title: "Pickups by hour",
                     subtitle: "Times you picked up your phone in each hour today",
                     emptyText: "No pickups yet today",
                     values: usage.hourPickups.mapValues(Double.init),
                     highlighted: mostPickupsHourToday(usage),
                     minimumPeak: 5,
                     spokenValue: { _, value in pickupText(Int(value)) })
    }
}

/// The hour with the most pickups so far today; the earlier hour wins a tie.
func mostPickupsHourToday(_ usage: TodayUsage) -> Int? {
    let highest = usage.hourPickups.values.max() ?? 0
    guard highest > 0 else { return nil }
    return usage.hourPickups.keys.sorted().first { usage.hourPickups[$0] == highest }
}

// MARK: - Top apps today

/// Today's three most-used apps, most first.
struct TopApps {
    static let count = 3
    let apps: [AppTotal]

    init(_ totals: [AppTotal]) {
        apps = Array(sortedByUse(totals).filter { $0.duration >= 60 }.prefix(Self.count))
    }
}

/// Today's top 3 apps as horizontal bars with the minutes used.
struct TopAppsTodayCard: View {
    let top: TopApps

    var body: some View {
        let leader = max(top.apps.first?.duration ?? 0, 1)
        VStack(alignment: .leading, spacing: 12) {
            Text("Top apps today")
                .font(TodayType.cardTitle)
                .accessibilityAddTraits(.isHeader)
            if top.apps.isEmpty {
                Text("No app use yet today")
                    .font(TodayType.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(top.apps.enumerated()), id: \.offset) { index, app in
                HStack(spacing: 10) {
                    AppIcon(key: app.key, size: 28)
                    VStack(alignment: .leading, spacing: 5) {
                        AppTitle(key: app.key, name: app.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.neutralTile)
                                Capsule().fill(index == 0 ? Theme.calm : Theme.accent.opacity(0.75))
                                    .frame(width: max(6, proxy.size.width * app.duration / leader))
                            }
                        }
                        .frame(height: 10)
                        .accessibilityHidden(true)
                    }
                    Text(usageMinutesShort(app.duration))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .frame(minWidth: 56, alignment: .trailing)
                        .layoutPriority(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(usageDuration(app.duration))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Whole minutes: "45 min", "132 min".
func usageMinutesShort(_ duration: TimeInterval) -> String {
    "\(max(1, Int((duration / 60).rounded()))) min"
}

/// Today's pickups split into quick checks and scrolls: one split bar for the
/// day, then a stacked bar for every hour (checks below, scrolls above) with
/// the counts inside.
struct ChecksScrollsCard: View {
    let data: ChecksAndScrolls?

    private let chartHeight: CGFloat = 96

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
                HourChartFrame(height: chartHeight) { bars(data) }
                    .padding(.top, 4)
                legend
                Text("A quick check is a pickup under 2 minutes; anything longer is a scroll.")
                    .font(TodayType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                        .foregroundStyle(Theme.page)
                        .padding(.leading, 10)
                        .frame(width: min(checkWidth, data.scrolls == 0 ? proxy.size.width : proxy.size.width - 72),
                               height: 26, alignment: .leading)
                        .background(Theme.calm)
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

    private func bars(_ data: ChecksAndScrolls) -> some View {
        let most = max(data.hours.map(\.pickups).max() ?? 1, 1)
        let unit = min(14, (chartHeight - 4) / CGFloat(most))
        return HStack(alignment: .bottom, spacing: HourChart.gap) {
            ForEach(0..<24, id: \.self) { hour in
                if let sessions = data.sessions(at: hour), sessions.pickups > 0 {
                    VStack(spacing: 1) {
                        segment(sessions.scrolls.count, unit: unit, fill: Theme.accent, text: .white)
                        segment(sessions.checks, unit: unit, fill: Theme.calm, text: Theme.page)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hourRangeText(hour))
                    .accessibilityValue("\(sessions.checks) quick \(sessions.checks == 1 ? "check" : "checks"), \(sessions.scrolls.count) \(sessions.scrolls.count == 1 ? "scroll" : "scrolls")")
                } else {
                    Rectangle()
                        .fill(Theme.neutralTile)
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder
    private func segment(_ count: Int, unit: CGFloat, fill: Color, text: Color) -> some View {
        if count > 0 {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(fill)
                .frame(height: CGFloat(count) * unit)
                .overlay {
                    if CGFloat(count) * unit >= 10 {
                        Text("\(count)")
                            .font(.system(size: 8, weight: .bold).monospacedDigit())
                            .foregroundStyle(text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                }
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.calm).frame(width: 12, height: 10)
                Text("Quick checks")
            }
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 12, height: 10)
                Text("Scrolls")
            }
        }
        .font(TodayType.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
