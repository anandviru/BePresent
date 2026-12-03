import Charts
import DeviceActivity
import SwiftUI

@main
struct PickupReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        DailyPickupReport { DailyPickupView(counts: $0) }
        HourlyPickupReport { HourlyPickupView(counts: $0) }
        CalendarPickupReport { CalendarPickupView(counts: $0) }
        TodayUsageReport { TodayUsageReportView(usage: $0) }
    }
}

struct DailyPickupReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .pickups
    let content: ([Date: Int]) -> DailyPickupView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> [Date: Int] {
        let calendar = Calendar.current
        return await pickupCounts(in: data) { calendar.startOfDay(for: $0) }
    }
}

struct CalendarPickupReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .pickupCalendar
    let content: ([Date: Int]) -> CalendarPickupView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> [Date: Int] {
        let calendar = Calendar.current
        return await pickupCounts(in: data) { calendar.startOfDay(for: $0) }
    }
}

struct HourlyPickupReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .pickupHours
    let content: ([Int: Int]) -> HourlyPickupView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> [Int: Int] {
        let calendar = Calendar.current
        return await pickupCounts(in: data) { calendar.component(.hour, from: $0) }
    }
}

private func pickupCounts<Bucket: Hashable>(
    in data: DeviceActivityResults<DeviceActivityData>,
    bucket: (Date) -> Bucket
) async -> [Bucket: Int] {
    var counts: [Bucket: Int] = [:]
    for await device in data {
        for await segment in device.activitySegments {
            var count = segment.totalPickupsWithoutApplicationActivity
            for await category in segment.categories {
                for await application in category.applications {
                    count += application.numberOfPickups
                }
            }
            counts[bucket(segment.dateInterval.start), default: 0] += count
        }
    }
    return counts
}

private let pickupSage = Color(red: 0.42, green: 0.68, blue: 0.52)

struct DailyPickupView: View {
    let counts: [Date: Int]
    private let period = PickupReportingPeriod(now: .now)

    private var recentDays: [Date] { period.days(count: PickupReportingPeriod.weekDays) }

    var body: some View {
        VStack(spacing: 16) {
            todayCard
            weekCard
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var todayCard: some View {
        ScreenTimeCard("Today’s pickups") {
            if let count = counts[period.today] {
                Text(count.formatted())
                    .font(.largeTitle.bold().monospacedDigit())
            } else {
                Text("No Screen Time data yet")
                    .foregroundStyle(.secondary)
            }
            Text("Reported by Screen Time")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var weekCard: some View {
        let dailyCounts = recentDays.compactMap { counts[$0] }
        let highest = dailyCounts.max() ?? 0
        let busiest = recentDays.filter { highest > 0 && counts[$0] == highest }

        return ScreenTimeCard("Last 7 days") {
            if let latest = busiest.last {
                Text("Peak: \(latest.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) · \(highest.formatted()) pickups")
                    .font(.subheadline.weight(.semibold))
                if busiest.count > 1 {
                    Text("\(busiest.count) days tied for the most pickups.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(dailyCounts.isEmpty ? "No daily data yet" : "No pickups recorded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Chart(recentDays, id: \.self) { day in
                let count = counts[day]
                BarMark(
                    x: .value("Day", day.formatted(.dateTime.weekday(.abbreviated))),
                    y: .value("Pickups", count ?? 0)
                )
                .foregroundStyle(busiest.contains(day) ? pickupSage : pickupSage.opacity(0.45))
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()))
                .accessibilityValue(count.map { $0.formatted() } ?? "No data")
                if count == 0 {
                    PointMark(
                        x: .value("Day", day.formatted(.dateTime.weekday(.abbreviated))),
                        y: .value("Pickups", 0)
                    )
                    .foregroundStyle(pickupSage)
                    .symbolSize(12)
                    .accessibilityHidden(true)
                }
            }
            .chartYScale(domain: 0...max(1, highest))
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plotFrame = proxy.plotFrame {
                        let plot = geometry[plotFrame]
                        ForEach(recentDays, id: \.self) { day in
                            if let count = counts[day],
                               let x = proxy.position(forX: day.formatted(.dateTime.weekday(.abbreviated))),
                               let y = proxy.position(forY: count),
                               let baseline = proxy.position(forY: 0) {
                                let fitsInside = baseline - y >= 17
                                Text(count.formatted())
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .fixedSize()
                                    .position(x: plot.minX + x, y: plot.minY + y + (fitsInside ? 8 : -8))
                            }
                        }
                    }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
            .frame(height: 145)
            Text("Includes today so far. A blank day has no data.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

}

struct CalendarPickupView: View {
    let counts: [Date: Int]
    private let period = PickupReportingPeriod(now: .now)
    @ScaledMetric(relativeTo: .caption) private var calendarCellHeight = 35.0

    var body: some View {
        let calendar = period.calendar
        let days = period.days(count: PickupReportingPeriod.monthDays)
        let firstWeekday = days.first.map { calendar.component(.weekday, from: $0) } ?? calendar.firstWeekday
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7)
        let peak = max(1, days.compactMap { counts[$0] }.max() ?? 0)

        return ScreenTimeCard("Last 30 days") {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<7) { column in
                    let weekday = (calendar.firstWeekday - 1 + column) % 7
                    Text(calendar.veryShortStandaloneWeekdaySymbols[weekday])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                ForEach(0..<leading, id: \.self) { _ in
                    Color.clear.frame(height: calendarCellHeight)
                        .accessibilityHidden(true)
                }
                ForEach(days, id: \.self) { day in
                    calendarCell(day, peak: peak)
                }
            }
            Text("Stronger color shows more pickups. A dash means no data.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func calendarCell(_ day: Date, peak: Int) -> some View {
        let count = counts[day]
        let isToday = day == period.today
        let shade = count.map { 0.15 + 0.65 * Double($0) / Double(peak) } ?? 0
        return VStack(spacing: 1) {
            Text(day.formatted(.dateTime.day()))
                .font(.caption2)
            Text(count.map { $0.formatted() } ?? "–")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity)
        .frame(height: calendarCellHeight)
        .foregroundStyle(count == nil ? Color.secondary : (shade > 0.58 ? Color.black : Color.primary))
        .background(count == nil ? Color.secondary.opacity(0.1) : pickupSage.opacity(shade),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if isToday {
                RoundedRectangle(cornerRadius: 6).strokeBorder(pickupSage, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()))
        .accessibilityValue(count.map { "\($0.formatted()) pickups" } ?? "No data")
    }
}

struct HourlyPickupView: View {
    let counts: [Int: Int]

    var body: some View {
        let highest = counts.values.max() ?? 0
        let peakHours = (0..<24).filter { highest > 0 && counts[$0] == highest }
        let days = Double(PickupReportingPeriod.weekDays)

        ScreenTimeCard("Busiest hour") {
            if let hour = peakHours.first {
                let average = (Double(highest) / days).formatted(.number.precision(.fractionLength(1...2)))
                Text("\(hourLabel(hour))–\(hourLabel((hour + 1) % 24)) · \(average) pickups/day")
                    .font(.subheadline.weight(.semibold))
                if peakHours.count > 1 {
                    Text("\(peakHours.count) hours tied for the most pickups.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(counts.isEmpty ? "No hourly data yet" : "No pickups recorded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Chart(counts.keys.sorted(), id: \.self) { hour in
                let count = counts[hour, default: 0]
                let average = Double(count) / days
                BarMark(x: .value("Hour", Double(hour)), y: .value("Average pickups", average))
                    .foregroundStyle(peakHours.contains(hour) ? pickupSage : pickupSage.opacity(0.45))
                    .accessibilityLabel(hourLabel(hour))
                    .accessibilityValue("\(average.formatted(.number.precision(.fractionLength(1...2)))) pickups per day")
            }
            .chartXScale(domain: -0.5...23.5)
            .chartYScale(domain: 0...max(1, Double(highest) / days))
            .chartXAxis {
                AxisMarks(values: [0.0, 6.0, 12.0, 18.0]) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let hour = value.as(Double.self) {
                            Text(hourLabel(Int(hour)))
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .frame(height: 130)
            Text("Average reported pickups by local hour over the last 7 full days.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func hourLabel(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = .gmt
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: Date(timeIntervalSince1970: Double(hour) * 3_600))
    }
}

struct ScreenTimeCard<Content: View>: View {
    let title: LocalizedStringKey
    let content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}
