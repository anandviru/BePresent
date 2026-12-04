import DeviceActivity
import SwiftUI

struct TodayUsageReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .todayUsage
    let content: (TodayUsage) -> TodayPageView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> TodayUsage {
        let now = Date()
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        var hours: [Int: TimeInterval] = [:]
        var pickupCount: Int?
        var lastUpdated: Date?

        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                guard start >= dayStart, start <= now else { continue }
                let hour = calendar.component(.hour, from: start)
                hours[hour, default: 0] += segment.totalActivityDuration
                // Same pickup calculation as the Pickups tab.
                pickupCount = (pickupCount ?? 0) + (await pickups(in: segment))
            }
        }

        let goals = DailyGoals.store
        let screenGoal = goals.integer(forKey: DailyGoals.screenTimeMinutesKey)
        let pickupGoal = goals.integer(forKey: DailyGoals.pickupsKey)
        return TodayUsage(
            dayStart: dayStart,
            hours: hours,
            pickups: pickupCount,
            lastUpdated: lastUpdated,
            screenTimeGoal: screenGoal > 0 ? TimeInterval(screenGoal * 60) : nil,
            pickupGoal: pickupGoal > 0 ? pickupGoal : nil
        )
    }
}

/// Pickups in one Screen Time segment. The Pickups tab and the Today page both
/// count with this so their numbers agree.
func pickups(in segment: DeviceActivityData.ActivitySegment) async -> Int {
    var count = segment.totalPickupsWithoutApplicationActivity
    for await category in segment.categories {
        for await application in category.applications {
            count += application.numberOfPickups
        }
    }
    return count
}

struct TodayUsage {
    let dayStart: Date
    /// Screen Time per local hour of the day, keyed 0–23.
    let hours: [Int: TimeInterval]
    /// Pickups today, or nil when Screen Time reported no segments for today.
    let pickups: Int?
    /// When Screen Time last updated this device's data.
    let lastUpdated: Date?
    /// Daily goals from Settings; nil when unset.
    var screenTimeGoal: TimeInterval?
    var pickupGoal: Int?

    var hasData: Bool { !hours.isEmpty }
    var total: TimeInterval { hours.values.reduce(0, +) }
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

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedHour: Int?

    init(usage: TodayUsage, fixedNow: Date? = nil, initialSelection: Int? = nil) {
        self.usage = usage
        self.fixedNow = fixedNow
        _selectedHour = State(initialValue: initialSelection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ringsPanel
            TimelineView(.everyMinute) { timeline in
                hourlySection(clock: HourClock(now: fixedNow ?? timeline.date, usage: usage))
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 16)
        // Room for the last grid row and its detail above the tab bar.
        .padding(.bottom, 40)
    }

    // MARK: Goal rings

    private var ringsPanel: some View {
        let screenTime = GoalRing(
            value: usage.hasData ? compactDuration(usage.total) : nil,
            label: "Screen time",
            state: GoalRingState(actual: usage.total, goal: usage.screenTimeGoal),
            spokenValue: usage.hasData ? usageDuration(usage.total) + " today" : nil
        )
        let pickups = GoalRing(
            value: usage.pickups.map { $0.formatted() },
            label: "Pickups",
            state: GoalRingState(actual: Double(usage.pickups ?? 0), goal: usage.pickupGoal.map(Double.init)),
            spokenValue: usage.pickups.map { "\($0.formatted()) today" }
        )
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 28) { screenTime; pickups }
            } else {
                HStack(alignment: .top, spacing: 24) { screenTime; pickups }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.panelPadding)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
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

    private func hourlySection(clock: HourClock) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: columnCount)
        let peak = (0..<24).compactMap { clock.phase(of: $0) == .future ? nil : clock.duration(of: $0) }.max() ?? 0
        let currentHour = (0..<24).first { clock.phase(of: $0) == .current }

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Usage by hour")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Minutes of phone use each hour")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, spacing: 8) {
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
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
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

/// A thin ring: the center shows the actual total, the arc shows the share of
/// the daily allowance left, starting at 12 o'clock.
struct GoalRing: View {
    let value: String?
    let label: LocalizedStringKey
    let state: GoalRingState
    let spokenValue: String?

    private let lineWidth: CGFloat = 2

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(state.trackColor, lineWidth: lineWidth)
                if state.level != .noGoal && state.remainingFraction > 0 {
                    Circle()
                        .trim(from: 0, to: state.remainingFraction)
                        .stroke(state.arcColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(value ?? "–")
                    .font(.system(size: 40, weight: .light))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                    .padding(.horizontal, 16)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 220)
            Text(label)
                .font(.title3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spokenValue.map { "\($0), \(state.spokenStatus)" } ?? "No Screen Time data yet")
    }
}

struct HourTile: View {
    let hour: Int
    let phase: HourPhase
    let duration: TimeInterval?
    let peak: TimeInterval
    let isSelected: Bool

    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        VStack(spacing: 4) {
            Text(hourText(hour, uppercase: false))
                .font(.callout)
                .foregroundStyle(.primary)
            // The second line always takes up space, even when it is blank.
            Text(minutesText ?? " ")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .opacity(minutesText == nil ? 0 : 1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .background {
            ZStack {
                shape.fill(Theme.neutralTile)
                shape.fill(Theme.accent.opacity(shading))
            }
        }
        .overlay {
            if phase == .current {
                shape.strokeBorder(Theme.accent, lineWidth: 2)
            } else if isSelected {
                shape.strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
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

    /// Subtle dark-green shading by usage; none for upcoming or unknown hours.
    private var shading: Double {
        guard phase != .future, let duration, duration > 0 else { return 0 }
        // Relative to the busiest hour, but a quiet day never looks heavy.
        let intensity = min(1, duration / max(peak, 1_800))
        return 0.12 + 0.33 * intensity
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

/// "2h 10m", "45m", "<1m".
func compactDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1m" }
    let minutes = Int(duration / 60)
    if minutes < 60 { return "\(minutes)m" }
    return "\(minutes / 60)h \(minutes % 60)m"
}

func usageDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1 min" }
    let minutes = Int(duration / 60)
    let hours = minutes / 60
    if hours == 0 { return "\(minutes) min" }
    return "\(hours) hr \(minutes % 60) min"
}
