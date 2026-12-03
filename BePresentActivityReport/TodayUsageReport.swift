import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI

struct TodayUsageReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .todayUsage
    let content: (TodayUsage) -> TodayPageView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> TodayUsage {
        let now = Date()
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        var hours: [Int: TimeInterval] = [:]
        var apps: [AppUsage.ID: AppUsage] = [:]
        var pickupCount: Int?
        var lastUpdated: Date?

        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                guard start >= dayStart, start <= now else { continue }
                let hour = calendar.component(.hour, from: start)
                hours[hour, default: 0] += segment.totalActivityDuration

                // Same pickup calculation as the Pickups tab (see `pickups(in:)`):
                // pickups without app activity plus each app's pickups.
                var segmentPickups = segment.totalPickupsWithoutApplicationActivity
                for await category in segment.categories {
                    for await activity in category.applications {
                        segmentPickups += activity.numberOfPickups
                        guard activity.totalActivityDuration > 0,
                              let id = AppUsage.ID(application: activity.application) else { continue }
                        let app = activity.application
                        let order = apps.count
                        apps[id, default: AppUsage(id: id, name: app.localizedDisplayName, order: order)]
                            .duration += activity.totalActivityDuration
                    }
                }
                pickupCount = (pickupCount ?? 0) + segmentPickups
            }
        }

        let topApps = apps.values.sorted {
            if $0.duration == $1.duration { return $0.order < $1.order }
            return $0.duration > $1.duration
        }.prefix(5)

        return TodayUsage(
            dayStart: dayStart,
            hours: hours,
            pickups: pickupCount,
            lastUpdated: lastUpdated,
            topApps: Array(topApps)
        )
    }
}

struct TodayUsage {
    let dayStart: Date
    /// Screen Time per local hour of the day, keyed 0–23.
    let hours: [Int: TimeInterval]
    /// Pickups today, or nil when Screen Time reported no segments for today.
    let pickups: Int?
    /// When Screen Time last updated this device's data.
    let lastUpdated: Date?
    let topApps: [AppUsage]

    var hasData: Bool { !hours.isEmpty }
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

// MARK: - Hour states

enum HourPhase {
    case completed
    case current
    case future
}

/// Works out each hour tile's state from the device's current local time.
struct HourClock {
    let now: Date
    let usage: TodayUsage
    var calendar = Calendar.current

    func start(of hour: Int) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: usage.dayStart) ?? usage.dayStart
    }

    func phase(of hour: Int) -> HourPhase {
        let hourStart = start(of: hour)
        let hourEnd = start(of: hour + 1)
        if now >= hourEnd { return .completed }
        if now >= hourStart { return .current }
        return .future
    }

    /// Recorded usage for an hour that has started, or nil when Screen Time
    /// hasn't reported that hour yet. A missing hour only counts as zero once
    /// Screen Time's data has been updated past it.
    func duration(of hour: Int) -> TimeInterval? {
        if let recorded = usage.hours[hour] { return recorded }
        guard let updated = usage.lastUpdated else { return nil }
        switch phase(of: hour) {
        case .completed: return updated >= start(of: hour + 1) ? 0 : nil
        case .current: return updated >= start(of: hour) ? 0 : nil
        case .future: return nil
        }
    }
}

// MARK: - Page

/// The whole Today page as one vertical scroll view.
struct TodayPageView: View {
    let usage: TodayUsage

    var body: some View {
        ScrollView(.vertical) {
            TodayPageContent(usage: usage)
        }
        .scrollIndicators(.visible)
        .background(Theme.page.ignoresSafeArea())
    }
}

struct TodayPageContent: View {
    let usage: TodayUsage
    /// Pins the clock for snapshots and tests; nil follows the device clock.
    var fixedNow: Date?
    var initialSelection: Int?

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedHour: Int?

    init(usage: TodayUsage, fixedNow: Date? = nil, initialSelection: Int? = nil) {
        self.usage = usage
        self.fixedNow = fixedNow
        self.initialSelection = initialSelection
        _selectedHour = State(initialValue: initialSelection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BrandHeader()
                .padding(.top, 4)
            summary
            appsCard
            TimelineView(.everyMinute) { timeline in
                hourlyCard(clock: HourClock(now: fixedNow ?? timeline.date, usage: usage))
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 8)
        // Room for the last grid row and its detail above the tab bar.
        .padding(.bottom, 32)
        .foregroundStyle(Theme.text)
    }

    // MARK: Daily summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize >= .xxxLarge {
                VStack(spacing: 10) {
                    screenTimeCard
                    pickupsCard
                }
            } else {
                SplitRow(leadingFraction: 0.6, spacing: 10) {
                    screenTimeCard
                    pickupsCard
                }
            }
            Text("Reported by Screen Time for this iPhone")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 4)
        }
    }

    private var screenTimeCard: some View {
        SummaryCard(
            label: "Screen time today",
            value: usage.hasData ? usageDuration(usage.total) : nil
        )
    }

    private var pickupsCard: some View {
        SummaryCard(
            label: "Pickups today",
            value: usage.pickups.map { $0.formatted() }
        )
    }

    // MARK: Top apps

    private var appsCard: some View {
        ContentCard {
            CardTitle("Top apps today")
            if usage.topApps.isEmpty {
                Text("No app usage reported yet")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(usage.topApps.enumerated()), id: \.element.id) { index, app in
                        if index > 0 {
                            Rectangle()
                                .fill(Theme.hairline)
                                .frame(height: 1)
                                .padding(.leading, AppRow.textInset)
                        }
                        AppRow(app: app, duration: usageDuration(app.duration))
                    }
                }
            }
        }
    }

    // MARK: Usage by hour

    private var columnCount: Int {
        switch typeSize {
        case ...DynamicTypeSize.xLarge: return 6
        case .xxLarge, .xxxLarge: return 4
        case .accessibility1, .accessibility2: return 3
        default: return 2
        }
    }

    private func hourlyCard(clock: HourClock) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: columnCount)
        let peak = max(1, (0..<24).compactMap { clock.phase(of: $0) == .future ? nil : clock.duration(of: $0) }.max() ?? 0)
        let currentHour = (0..<24).first { clock.phase(of: $0) == .current }

        return ContentCard {
            VStack(alignment: .leading, spacing: 2) {
                CardTitle("Usage by hour")
                Text("Minutes of phone use each hour.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<24, id: \.self) { hour in
                    let phase = clock.phase(of: hour)
                    Button {
                        selectedHour = hour
                    } label: {
                        HourTile(
                            hour: hour,
                            phase: phase,
                            duration: phase == .future ? nil : clock.duration(of: hour),
                            peak: peak,
                            isSelected: selectedHour == hour
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            if let hour = selectedHour ?? currentHour {
                Text(detail(for: hour, clock: clock))
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    private func detail(for hour: Int, clock: HourClock) -> String {
        let range = "\(hourText(hour, uppercase: true))–\(hourText((hour + 1) % 24, uppercase: true))"
        switch clock.phase(of: hour) {
        case .future:
            return range
        case .completed, .current:
            guard let duration = clock.duration(of: hour) else { return "\(range) · No data yet" }
            return "\(range) · \(usageDuration(duration))"
        }
    }
}

// MARK: - Pieces

/// Places two views side by side, giving the first `leadingFraction` of the
/// width after the gap, and makes both as tall as the taller one.
struct SplitRow: Layout {
    var leadingFraction: CGFloat
    var spacing: CGFloat

    private func widths(for total: CGFloat) -> (CGFloat, CGFloat) {
        let available = max(0, total - spacing)
        let leading = (available * leadingFraction).rounded()
        return (leading, available - leading)
    }

    private func height(for subviews: Subviews, width: CGFloat) -> CGFloat {
        let (leading, trailing) = widths(for: width)
        let proposals = [leading, trailing]
        return zip(subviews, proposals).map { view, w in
            view.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
        }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: height(for: subviews, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (leading, trailing) = widths(for: bounds.width)
        let height = bounds.height
        var x = bounds.minX
        for (view, width) in zip(subviews, [leading, trailing]) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: height))
            x += width + spacing
        }
    }
}

struct SummaryCard: View {
    let label: LocalizedStringKey
    let value: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(.subheadline, design: .serif, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let value {
                Text(value)
                    .font(.system(.title, design: .serif, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            } else {
                Text("No Screen Time data yet")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(Theme.summary, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct AppRow: View {
    static let iconSize: CGFloat = 28
    static let spacing: CGFloat = 12
    static var textInset: CGFloat { iconSize + spacing }

    let app: AppUsage
    let duration: String

    @ScaledMetric(relativeTo: .body) private var minHeight = 36.0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: Self.spacing) {
            icon
                .frame(width: Self.iconSize, height: Self.iconSize)
            if typeSize.isAccessibilitySize {
                // Too wide for one line: put the duration under the name.
                VStack(alignment: .leading, spacing: 2) {
                    name
                        .font(.body)
                        .lineLimit(2)
                    Text(duration)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                name
                    .font(.body)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(duration)
                    .font(.body.monospacedDigit())
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .foregroundStyle(Theme.text)
        .frame(minHeight: minHeight)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        switch app.id {
        case let .token(token):
            Label(token)
                .labelStyle(.iconOnly)
                .font(.system(size: Self.iconSize))
        case .bundleIdentifier, .name:
            Image(systemName: "app.fill")
                .resizable()
                .foregroundStyle(Theme.sage)
        }
    }

    @ViewBuilder
    private var name: some View {
        switch app.id {
        case let .token(token):
            Label(token).labelStyle(.titleOnly)
        case let .bundleIdentifier(identifier):
            Text(app.name ?? identifier)
        case let .name(name):
            Text(name)
        }
    }
}

struct HourTile: View {
    let hour: Int
    let phase: HourPhase
    let duration: TimeInterval?
    let peak: TimeInterval
    let isSelected: Bool

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        VStack(spacing: 1) {
            Text(hourText(hour, uppercase: false))
                .font(.footnote.weight(.semibold))
            // The second line always takes up space, even when it is blank.
            Text(minutesText ?? " ")
                .font(.caption2.monospacedDigit())
                .opacity(minutesText == nil ? 0 : 1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(phase == .future ? Theme.secondaryText : Theme.text)
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background(fill, in: shape)
        .overlay {
            if phase == .current {
                shape.strokeBorder(Theme.accent, lineWidth: 2.5)
            } else if isSelected {
                shape.strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1.5)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hourText(hour, uppercase: false))
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var minutesText: String? {
        guard phase != .future else { return nil }
        guard let duration else { return "–" }
        return usageMinutes(duration)
    }

    private var fill: Color {
        guard phase != .future, let duration else { return Theme.neutralTile }
        // Relative to the busiest hour, but a quiet day never looks heavy.
        let intensity = min(1, max(0, duration / max(peak, 1_800)))
        return Theme.sage.opacity(0.18 + 0.62 * intensity)
    }

    private var spokenValue: String {
        switch phase {
        case .future:
            return "Upcoming"
        case .completed:
            return duration.map(usageDuration) ?? "No data yet"
        case .current:
            return "\(duration.map(usageDuration) ?? "No data yet") so far, current hour"
        }
    }
}

// MARK: - Formatting

/// "12 am", "9 am", "12 pm" (or "12 AM" when uppercase).
func hourText(_ hour: Int, uppercase: Bool) -> String {
    let twelve = hour % 12 == 0 ? 12 : hour % 12
    let suffix = hour < 12 ? "am" : "pm"
    return "\(twelve) \(uppercase ? suffix.uppercased() : suffix)"
}

func usageMinutes(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1 min" }
    return "\(Int(duration / 60)) min"
}

func usageDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1 min" }
    let minutes = Int(duration / 60)
    let hours = minutes / 60
    if hours == 0 { return "\(minutes) min" }
    return "\(hours) hr \(minutes % 60) min"
}
