import Charts
import SwiftUI

// MARK: - Usual pickup pattern

/// Average pickups in each hour of the day over some full days. Hours
/// without pickups on a covered day count as zero.
struct PickupPattern: Equatable {
    /// Average pickups per day for hours 0–23.
    let averages: [Double]
    /// Full days the averages cover.
    let dayCount: Int

    init(hourTotals: [Int: Int], dayCount: Int) {
        self.dayCount = dayCount
        averages = (0..<24).map { hour in
            dayCount > 0 ? Double(hourTotals[hour] ?? 0) / Double(dayCount) : 0
        }
    }

    var hasData: Bool { dayCount > 0 }

    /// The hour with the highest average; the earliest one when tied. Nil
    /// without data or when no pickups were recorded.
    var peakHour: Int? {
        guard hasData, let highest = averages.max(), highest > 0 else { return nil }
        return averages.firstIndex(of: highest)
    }

    /// "7–8 AM · 7 pickups on average".
    var peakText: String? {
        guard let hour = peakHour else { return nil }
        return "\(hourRangeText(hour)) · \(averagePickupsText(averages[hour])) on average"
    }
}

/// "7–8 AM", "11 AM–12 PM", "12–1 AM".
func hourRangeText(_ hour: Int) -> String {
    let next = (hour + 1) % 24
    let startText = hourText(hour, uppercase: true)
    let endText = hourText(next, uppercase: true)
    let sameHalf = (hour < 12) == (next < 12) && next != 0
    if sameHalf, let number = startText.split(separator: " ").first {
        return "\(number)–\(endText)"
    }
    return "\(startText)–\(endText)"
}

/// "7 pickups", "1 pickup", "<1 pickup" for an average.
func averagePickupsText(_ value: Double) -> String {
    let rounded = Int(value.rounded())
    if rounded == 0 && value > 0 { return "<1 pickup" }
    return pickupText(rounded)
}

/// "When do I usually pick up my phone?": 24 bars from midnight, the peak
/// hour brighter with a marker, and the same hour named underneath.
struct PickupPatternCard: View {
    let pattern: PickupPattern

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Usual pickup pattern")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if pattern.hasData {
                chart
                Text(pattern.peakText ?? "No pickups recorded")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(pattern.peakText == nil ? Color.secondary : Theme.calm)
            } else {
                Text("Not enough history yet. Your pattern appears after the first full day.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var subtitle: String {
        switch pattern.dayCount {
        case 7: return "Hourly average · last 7 full days"
        case 1: return "Hourly average · last full day"
        case 0: return "Hourly average"
        default: return "Hourly average · last \(pattern.dayCount) full days"
        }
    }

    private var chart: some View {
        let peak = pattern.peakHour
        let top = max(1, pattern.averages.max() ?? 0)
        return Chart(0..<24, id: \.self) { hour in
            BarMark(x: .value("Hour", hourText(hour, uppercase: true)),
                    y: .value("Pickups", pattern.averages[hour]))
                .foregroundStyle(hour == peak ? Theme.calm : Theme.accent.opacity(0.55))
                .cornerRadius(2)
                .annotation(position: .top, spacing: 3) {
                    if hour == peak {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Theme.calm)
                    }
                }
                .accessibilityLabel(hourRangeText(hour))
                .accessibilityValue("\(averagePickupsText(pattern.averages[hour])) on average")
        }
        .chartXScale(domain: (0..<24).map { hourText($0, uppercase: true) })
        .chartYScale(domain: 0...(top * 1.25))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 96)
        .overlay(alignment: .bottomLeading) {
            // 12 AM, 6 AM, Noon, 6 PM under the first bar of each quarter.
            GeometryReader { proxy in
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(hour == 12 ? "Noon" : hourText(hour, uppercase: true))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .offset(x: proxy.size.width * CGFloat(hour) / 24, y: proxy.size.height + 4)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.bottom, 18)
    }
}

/// "Peak pickup hour" on History: the hour range and its average.
struct PeakHourCard: View {
    let pattern: PickupPattern

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Peak pickup hour")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let text = pattern.peakText {
                Text(text)
                    .font(.title3.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(pattern.hasData ? "No pickups recorded" : "No full days yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Past 4 weeks · full days only")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Weekly trend

/// One week's daily averages for the History chart and table.
struct WeekPoint: Equatable {
    let week: UsagePeriod
    /// Average over the week's full days, nil when it has none.
    let duration: TimeInterval?
    let pickups: Double?
    let isCurrent: Bool
}

enum TrendMetric: Hashable {
    case screenTime, pickups

    var title: String {
        switch self {
        case .screenTime: return "Screen time"
        case .pickups: return "Pickups"
        }
    }

    func value(_ point: WeekPoint) -> Double? {
        switch self {
        case .screenTime: return point.duration.map { $0 / 3_600 }
        case .pickups: return point.pickups
        }
    }

    /// Axis and spoken text for a plotted value.
    func label(_ value: Double) -> String {
        switch self {
        case .screenTime: return shortDuration(value * 3_600)
        case .pickups: return Int(value.rounded()).formatted()
        }
    }

    func spoken(_ value: Double) -> String {
        switch self {
        case .screenTime: return "\(usageDuration(value * 3_600)) a day"
        case .pickups: return "\(pickupText(Int(value.rounded()))) a day"
        }
    }
}

/// "Nov 16" for a week's start.
func weekStartText(_ week: UsagePeriod, calendar: Calendar) -> String {
    var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
    style.timeZone = calendar.timeZone
    return week.start.formatted(style)
}

/// Capsule picker shared by the trend chart and the Apps time-of-day list.
struct CapsulePicker<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = selection == option.1
                Button {
                    selection = option.1
                } label: {
                    Text(option.0)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if selected { Capsule().fill(Theme.accent) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(Theme.neutralTile, in: Capsule())
    }
}

/// Weekly trend: one point per week, solid for finished weeks and dotted to
/// the week in progress, with a Screen time / Pickups switch.
struct WeeklyTrendCard: View {
    let points: [WeekPoint]
    let trend: WeekTrend?
    let calendar: Calendar
    @State private var metric: TrendMetric = .screenTime

    private struct Plot: Identifiable {
        let id: String
        let x: String
        let y: Double
        let series: String
        let isCurrent: Bool
        let dashed: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Weekly trend")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let trend {
                WeekTrendPill(trend: trend)
            }
            CapsulePicker(options: [("Screen time", TrendMetric.screenTime), ("Pickups", .pickups)],
                          selection: $metric)
            if plots.isEmpty {
                Text("No full days in the past 4 weeks yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                chart
            }
            Text("Daily average per week, full days only")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// Solid segments between finished weeks, broken at gaps, and a dotted
    /// segment from the last finished week to the current one.
    private var plots: [Plot] {
        var result: [Plot] = []
        var series = 0
        var previous: (x: String, y: Double)?
        for point in points {
            let x = weekStartText(point.week, calendar: calendar)
            guard let y = metric.value(point) else {
                series += 1
                previous = nil
                continue
            }
            if point.isCurrent {
                if let previous {
                    result.append(Plot(id: "dash-start", x: previous.x, y: previous.y, series: "progress",
                                       isCurrent: false, dashed: true))
                    result.append(Plot(id: "dash-end", x: x, y: y, series: "progress", isCurrent: true, dashed: true))
                } else {
                    result.append(Plot(id: x, x: x, y: y, series: "progress", isCurrent: true, dashed: true))
                }
            } else {
                result.append(Plot(id: x, x: x, y: y, series: "s\(series)", isCurrent: false, dashed: false))
                previous = (x, y)
            }
        }
        return result
    }

    private var chart: some View {
        let data = plots
        let top = max(metric == .screenTime ? 1 : 5, data.map(\.y).max() ?? 0)
        let weekLabels = points.map { weekStartText($0.week, calendar: calendar) }
        return Chart(data) { plot in
            LineMark(x: .value("Week", plot.x), y: .value(metric.title, plot.y),
                     series: .value("Segment", plot.series))
                .foregroundStyle(Theme.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: plot.dashed ? [4, 5] : []))
                .accessibilityHidden(true)
            if !plot.dashed || plot.isCurrent {
                PointMark(x: .value("Week", plot.x), y: .value(metric.title, plot.y))
                    .symbol {
                        if plot.isCurrent {
                            Circle().strokeBorder(Theme.calm, lineWidth: 2).background(Circle().fill(Theme.page))
                                .frame(width: 11, height: 11)
                        } else {
                            Circle().fill(Theme.calm).frame(width: 9, height: 9)
                        }
                    }
                    .annotation(position: .top, spacing: 6) {
                        if plot.isCurrent {
                            Text("Week in progress")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .accessibilityLabel("Week of \(plot.x)\(plot.isCurrent ? ", in progress" : "")")
                    .accessibilityValue(metric.spoken(plot.y))
            }
        }
        .chartXScale(domain: weekLabels)
        .chartYScale(domain: 0...(top * 1.3))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text(metric.label(number)) }
                }
            }
        }
        .frame(height: 170)
        .accessibilityLabel("\(metric.title), daily average by week")
    }
}

/// Week | Screen time/day | Pickups/day, matching the chart's points.
struct WeeklyAveragesTable: View {
    let points: [WeekPoint]
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Weekly averages")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Week of")
                    Text("Screen time/day").gridColumnAlignment(.trailing)
                    Text("Pickups/day").gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                Divider().overlay(Color.white.opacity(0.1))
                ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                    GridRow {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(weekStartText(point.week, calendar: calendar))
                            if point.isCurrent {
                                Text("In progress")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.calm)
                            }
                        }
                        Text(point.duration.map(compactDuration) ?? "—")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(point.pickups.map { Int($0.rounded()).formatted() } ?? "—")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.subheadline.monospacedDigit())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Week of \(weekLabel(point.week))\(point.isCurrent ? ", in progress" : "")")
                    .accessibilityValue(spoken(point))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.neutralTile.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// "Nov 16–22" or "Nov 30 – Dec 6".
    private func weekLabel(_ week: UsagePeriod) -> String {
        var month = Date.FormatStyle.dateTime.month(.abbreviated).day()
        month.timeZone = calendar.timeZone
        var day = Date.FormatStyle.dateTime.day()
        day.timeZone = calendar.timeZone
        let last = calendar.date(byAdding: .day, value: -1, to: week.end) ?? week.end
        if calendar.component(.month, from: week.start) == calendar.component(.month, from: last) {
            return "\(week.start.formatted(month))–\(last.formatted(day))"
        }
        return "\(week.start.formatted(month)) – \(last.formatted(month))"
    }

    private func spoken(_ point: WeekPoint) -> String {
        guard let duration = point.duration, let pickups = point.pickups else { return "No full days with data" }
        return "\(usageDuration(duration)) and \(pickupText(Int(pickups.rounded()))) a day on average"
    }
}
