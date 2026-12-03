import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

struct TodayUsageReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .todayUsage
    let content: (TodayUsage) -> TodayUsageReportView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> TodayUsage {
        let now = Date()
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        var hours: [Int: TimeInterval] = [:]
        var apps: [AppUsage.ID: AppUsage] = [:]

        for await device in data {
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                guard start >= dayStart, start <= now else { continue }
                let hour = calendar.component(.hour, from: start)
                hours[hour, default: 0] += segment.totalActivityDuration

                for await category in segment.categories {
                    for await activity in category.applications {
                        guard activity.totalActivityDuration > 0,
                              let id = AppUsage.ID(application: activity.application) else { continue }
                        let app = activity.application
                        let order = apps.count
                        apps[id, default: AppUsage(id: id, name: app.localizedDisplayName, order: order)]
                            .duration += activity.totalActivityDuration
                    }
                }
            }
        }

        let topApps = apps.values.sorted {
            if $0.duration == $1.duration { return $0.order < $1.order }
            return $0.duration > $1.duration
        }.prefix(5)

        return TodayUsage(
            currentHour: calendar.component(.hour, from: now),
            hours: hours,
            topApps: Array(topApps)
        )
    }
}

struct TodayUsage {
    let currentHour: Int
    let hours: [Int: TimeInterval]
    let topApps: [AppUsage]

    var total: TimeInterval { hours.values.reduce(0, +) }
}

struct AppUsage: Identifiable {
    enum ID: Hashable {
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
    }

    let id: ID
    let name: String?
    let order: Int
    var duration: TimeInterval = 0
}

struct TodayUsageReportView: View {
    let usage: TodayUsage

    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 5), count: 6)
    private let accent = Color(red: 0.26, green: 0.55, blue: 0.40)

    private var peakHours: [Int] {
        guard let highest = usage.hours.values.max(), highest > 0 else { return [] }
        return (0..<24).filter { usage.hours[$0] == highest }
    }

    var body: some View {
        VStack(spacing: 16) {
            totalCard
            appsCard
            hourlyCard
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var totalCard: some View {
        ScreenTimeCard("Screen time today") {
            if usage.hours.isEmpty {
                Text("No Screen Time data yet")
                    .foregroundStyle(.secondary)
            } else {
                Text(usageDuration(usage.total))
                    .font(.largeTitle.bold().monospacedDigit())
            }
            Text("Reported by Screen Time for this iPhone")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var appsCard: some View {
        ScreenTimeCard("Top apps today") {
            if usage.topApps.isEmpty {
                Text("No app usage reported yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(usage.topApps) { app in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        appLabel(app)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(usageDuration(app.duration))
                            .monospacedDigit()
                            .layoutPriority(1)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private func appLabel(_ app: AppUsage) -> some View {
        switch app.id {
        case let .token(token):
            Label(token)
        case let .bundleIdentifier(identifier):
            Label(app.name ?? identifier, systemImage: "app")
        case let .name(name):
            Label(name, systemImage: "app")
        }
    }

    private var hourlyCard: some View {
        let peaks = peakHours

        return ScreenTimeCard("Usage by hour") {
            if let peak = peaks.first, let duration = usage.hours[peak] {
                Text("Peak hour: \(hourLabel(peak)) · \(usageDuration(duration))\(peaks.count > 1 ? " (tie)" : "")")
                    .font(.subheadline.weight(.semibold))
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(0..<24) { hour in
                    hourCell(hour, isPeak: peaks.contains(hour))
                }
            }
            Text("Local time, in minutes. Darker cells show more use. A dash means no data or an upcoming hour.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func hourCell(_ hour: Int, isPeak: Bool) -> some View {
        let duration = usage.hours[hour]
        let intensity = min(1, max(0, (duration ?? 0) / 3_600))
        let minutes = duration.map(hourMinutes) ?? "–"
        let spokenDuration = duration.map(usageDuration) ?? (hour > usage.currentHour ? "Upcoming" : "No data")

        return VStack(spacing: 3) {
            Text(String(format: "%02d", hour))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(minutes)
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            duration == nil ? Color.secondary.opacity(0.08) : accent.opacity(0.12 + 0.45 * intensity),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            if isPeak {
                RoundedRectangle(cornerRadius: 8).strokeBorder(accent, lineWidth: 1.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hourLabel(hour))
        .accessibilityValue(isPeak ? "\(spokenDuration), peak hour" : spokenDuration)
    }

    private func hourLabel(_ hour: Int) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = .gmt
        formatter.setLocalizedDateFormatFromTemplate("j")
        return formatter.string(from: Date(timeIntervalSince1970: Double(hour) * 3_600))
    }

    private func hourMinutes(_ duration: TimeInterval) -> String {
        if duration > 0 && duration < 60 { return "<1" }
        return Int(duration / 60).formatted()
    }

    private func usageDuration(_ duration: TimeInterval) -> String {
        if duration > 0 && duration < 60 { return "<1 min" }
        let minutes = Int(duration / 60)
        let hours = minutes / 60
        if hours == 0 { return "\(minutes) min" }
        return "\(hours) hr \(minutes % 60) min"
    }
}
