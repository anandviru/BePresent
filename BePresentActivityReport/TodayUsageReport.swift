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
        var hourPickups: [Int: Int] = [:]
        // Today's time in short-video apps, by app name.
        var shortVideoTime: [String: TimeInterval] = [:]
        // Today's time per app, for the Top apps card.
        var appTime: [AppIdentity: TimeInterval] = [:]
        var appNames: [AppIdentity: String] = [:]
        // Pickups per hour of the day over the 7 full days before today, for
        // the busiest-hour card. The host asks for those days too.
        var weekPickups: [Int: Int] = [:]
        var weekDays = Set<Date>()
        // Every hour of the last 7 days and today, for the tiles and cards.
        var entries: [HourEntry] = []
        let weekStart = calendar.date(byAdding: .day, value: -BusiestHour.dayCount, to: dayStart) ?? dayStart
        // The tiles and cards only look back a week (yesterday for a day
        // that started before 4 AM), so fewer segments keep the page quick.
        let calendarStart = weekStart
        var lastUpdated: Date?

        for await device in data {
            lastUpdated = max(lastUpdated ?? device.lastUpdatedDate, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                let start = segment.dateInterval.start
                guard start <= now else { continue }
                // Hourly segments start on the hour, so each one lands in
                // exactly one hour (and one part of the day).
                let hour = calendar.component(.hour, from: start)
                // Same pickup calculation as the rings and History.
                let isToday = start >= dayStart
                let counts = await segmentCounts(in: segment, shortVideos: isToday)
                let count = counts.pickups
                let entry = HourEntry.screenTime(start: start, duration: segment.totalActivityDuration, pickups: count,
                                                 firstPickup: segment.firstPickup,
                                                 longestActivity: segment.longestActivity)
                if start >= calendarStart {
                    entries.append(entry)
                }
                if isToday {
                    shortVideoTime.merge(counts.shortVideoTime, uniquingKeysWith: +)
                    appTime.merge(counts.appTime, uniquingKeysWith: +)
                    appNames.merge(counts.appNames) { old, _ in old }
                    hours[hour, default: 0] += entry.duration
                    hourPickups[hour, default: 0] += count
                } else if start >= weekStart {
                    weekPickups[hour, default: 0] += count
                    weekDays.insert(calendar.startOfDay(for: start))
                }
            }
        }

        let goals = DailyGoals.store
        let screenGoal = goals.integer(forKey: DailyGoals.screenTimeMinutesKey)
        let pickupGoal = goals.integer(forKey: DailyGoals.pickupsKey)
        return TodayUsage(
            dayStart: dayStart,
            hours: hours,
            hourPickups: hourPickups,
            lastUpdated: lastUpdated,
            busiestHour: BusiestHour(hourPickups: weekPickups, dayCount: weekDays.count),
            history: HistoryData(now: now, hours: entries, lastUpdated: lastUpdated,
                                 screenTimeGoal: screenGoal > 0 ? TimeInterval(screenGoal * 60) : nil,
                                 pickupGoal: pickupGoal > 0 ? pickupGoal : nil,
                                 bedtimeMinutes: Bedtime.minutes),
            screenTimeGoal: screenGoal > 0 ? TimeInterval(screenGoal * 60) : nil,
            pickupGoal: pickupGoal > 0 ? pickupGoal : nil,
            shortVideos: ShortVideoTime(appTime: shortVideoTime),
            topApps: TopApps(appTime.map { AppTotal(key: $0.key, name: appNames[$0.key], duration: $0.value) })
        )
    }
}

/// Pickups in one Screen Time segment. Today and History both
/// count with this so their numbers agree.
func pickups(in segment: DeviceActivityData.ActivitySegment) async -> Int {
    await segmentCounts(in: segment, shortVideos: false).pickups
}

/// What one segment adds up to: its pickups and, when asked, today's time
/// per short-video app (apps and their websites) and per app.
struct SegmentCounts {
    var pickups = 0
    var shortVideoTime: [String: TimeInterval] = [:]
    var appTime: [AppIdentity: TimeInterval] = [:]
    var appNames: [AppIdentity: String] = [:]
}

/// Pickups in one segment and, when asked, its time per short-video app and
/// per app, in a single pass over the segment's apps and websites.
func segmentCounts(in segment: DeviceActivityData.ActivitySegment,
                   shortVideos: Bool) async -> SegmentCounts {
    var counts = SegmentCounts(pickups: segment.totalPickupsWithoutApplicationActivity)
    for await category in segment.categories {
        for await activity in category.applications {
            counts.pickups += activity.numberOfPickups
            guard shortVideos else { continue }
            let application = activity.application
            if let name = ShortVideoApps.name(bundleIdentifier: application.bundleIdentifier,
                                              displayName: application.localizedDisplayName) {
                counts.shortVideoTime[name, default: 0] += activity.totalActivityDuration
            }
            if let id = AppIdentity(application: application), activity.totalActivityDuration > 0 {
                counts.appTime[id, default: 0] += activity.totalActivityDuration
                if counts.appNames[id] == nil, let name = application.localizedDisplayName {
                    counts.appNames[id] = name
                }
            }
        }
        guard shortVideos else { continue }
        // Websites: Screen Time reports the site (youtube.com), never the
        // page, so a site's whole time counts, like the apps above.
        for await site in category.webDomains {
            if let name = ShortVideoApps.name(webDomain: site.webDomain.domain) {
                counts.shortVideoTime[name, default: 0] += site.totalActivityDuration
            }
        }
    }
    return counts
}

struct TodayUsage {
    let dayStart: Date
    /// Screen Time per local hour of the day, keyed 0–23.
    let hours: [Int: TimeInterval]
    /// Pickups per local hour of the day, keyed 0–23, from the same segments.
    let hourPickups: [Int: Int]
    /// When Screen Time last updated this device's data.
    let lastUpdated: Date?
    /// Busiest pickup hour over the 7 full days before today.
    var busiestHour = BusiestHour(hourPickups: [:], dayCount: 0)
    /// The 4-week day calendar at the bottom of the page.
    var history: HistoryData?
    /// Daily goals from Settings; nil when unset.
    var screenTimeGoal: TimeInterval?
    var pickupGoal: Int?
    /// Today's time in short-video apps, for the Short videos card.
    var shortVideos = ShortVideoTime(appTime: [:])
    /// Today's three most-used apps.
    var topApps = TopApps([])

    var hasData: Bool { !hours.isEmpty }
    /// Pickups by hour over the last 7 full days, for the Usual pickup
    /// pattern chart.
    var pickupPattern: PickupPattern {
        if let history { return history.pickupPattern(over: history.lastSevenFullDays) }
        return PickupPattern(hourTotals: busiestHour.hourPickups, dayCount: busiestHour.dayCount)
    }
    var total: TimeInterval { hours.values.reduce(0, +) }
    /// Pickups today, or nil when Screen Time reported no segments for today.
    var pickups: Int? { hourPickups.isEmpty ? nil : hourPickups.values.reduce(0, +) }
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

    /// Whether a started hour without a segment is a confirmed zero: Screen
    /// Time's data has been updated past it (or past its start, if current).
    private func confirmedEmpty(_ hour: Int) -> Bool {
        guard let updated = usage.lastUpdated else { return false }
        switch phase(of: hour) {
        case .completed: return updated >= start(of: hour + 1)
        case .current: return updated >= start(of: hour)
        case .future: return false
        }
    }

    /// Recorded usage for an hour that has started, or nil when Screen Time
    /// hasn't reported that hour yet.
    func duration(of hour: Int) -> TimeInterval? {
        if let recorded = usage.hours[hour] { return recorded }
        return confirmedEmpty(hour) ? 0 : nil
    }

    /// Recorded pickups for an hour that has started, or nil without data.
    func pickups(of hour: Int) -> Int? {
        if let recorded = usage.hourPickups[hour] { return recorded }
        return confirmedEmpty(hour) ? 0 : nil
    }

    /// Totals for a part of the day: so far for the current part, nil for a
    /// part that hasn't started or has no data at all. Durations are summed
    /// before any rounding.
    func summary(of part: DayPart) -> DayPartSummary {
        let started = part.hours.filter { phase(of: $0) != .future }
        guard !started.isEmpty else { return DayPartSummary(phase: .future, duration: nil, pickups: nil) }
        let partPhase: HourPhase = phase(of: part.hours.last!) == .completed ? .completed : .current
        let durations = started.compactMap { duration(of: $0) }
        let counts = started.compactMap { pickups(of: $0) }
        return DayPartSummary(
            phase: partPhase,
            duration: durations.isEmpty ? nil : durations.reduce(0, +),
            pickups: counts.isEmpty ? nil : counts.reduce(0, +)
        )
    }
}

/// The four six-hour blocks of the displayed day, in chronological (and
/// grid) order: left to right across each row.
enum DayPart: CaseIterable, Identifiable {
    case overnight, morning, afternoon, evening

    var id: Self { self }

    /// Local hours, each in exactly one part: noon belongs to Afternoon and
    /// Overnight is midnight to 6 AM of the displayed date.
    var hours: [Int] {
        switch self {
        case .overnight: return Array(0..<6)
        case .morning: return Array(6..<12)
        case .afternoon: return Array(12..<18)
        case .evening: return Array(18..<24)
        }
    }

    /// The part a local hour (0–23) falls in.
    init(hour: Int) {
        switch hour {
        case ..<6: self = .overnight
        case ..<12: self = .morning
        case ..<18: self = .afternoon
        default: self = .evening
        }
    }

    var title: String {
        switch self {
        case .overnight: return "Overnight"
        case .morning: return "Morning"
        case .afternoon: return "Afternoon"
        case .evening: return "Evening"
        }
    }

    var range: String {
        switch self {
        case .overnight: return "Midnight–6 AM"
        case .morning: return "6 AM–Noon"
        case .afternoon: return "Noon–6 PM"
        case .evening: return "6 PM–Midnight"
        }
    }
}

struct DayPartSummary: Equatable {
    let phase: HourPhase
    let duration: TimeInterval?
    let pickups: Int?
}

/// The two halves of the Today page below the rings.
enum TodaySection: Hashable {
    case overview
    case details
}

enum BreakdownMode: Hashable {
    case hourly
    case timeOfDay
}

// MARK: - Page

/// The whole Today page as one vertical scroll view. Overview is sized to
/// fit the visible height, so it only scrolls with very large text.
struct TodayPageView: View {
    let usage: TodayUsage

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                TodayPageContent(usage: usage, availableHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.page.ignoresSafeArea())
        .bePresentAppearance()
    }
}

struct TodayPageContent: View {
    /// Time of day comes first, then Hourly.
    static let defaultMode = BreakdownMode.timeOfDay

    /// Below this visible height (iPhone SE, mini) Overview drops the tile
    /// icons and the time ranges so it still fits without scrolling.
    static let compactHeight: CGFloat = 680

    let usage: TodayUsage
    /// Pins the clock for snapshots and tests; nil follows the device clock.
    var fixedNow: Date?
    /// The page's visible height; nil sizes Overview for a regular iPhone.
    var availableHeight: CGFloat?

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedHour: Int?
    @State private var mode: BreakdownMode
    @State private var section: TodaySection

    init(usage: TodayUsage, fixedNow: Date? = nil, availableHeight: CGFloat? = nil, initialSelection: Int? = nil,
         initialMode: BreakdownMode = TodayPageContent.defaultMode, initialSection: TodaySection = .overview) {
        self.usage = usage
        self.fixedNow = fixedNow
        self.availableHeight = availableHeight
        _selectedHour = State(initialValue: initialSelection)
        _mode = State(initialValue: initialMode)
        _section = State(initialValue: initialSection)
    }

    /// Overview's smaller sizes for short screens.
    private var isCompact: Bool { (availableHeight ?? .infinity) < Self.compactHeight }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 14) {
            ringsPanel
            TodaySectionSwitch(selection: $section)
            switch section {
            case .overview: overview
            case .details: details
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 8)
        // Details scrolls: room for its last card above the tab bar.
        .padding(.bottom, section == .details ? 32 : 8)
    }

    /// The three tiles, then the usage breakdown, sized to fit one screen.
    @ViewBuilder private var overview: some View {
        if let history = usage.history {
            TodayHabitTiles(usage: usage, data: history, compact: isCompact)
        }
        VStack(alignment: .leading, spacing: isCompact ? 10 : 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    breakdownTitle
                    Spacer(minLength: 0)
                    BreakdownPicker(mode: $mode).frame(width: 200)
                }
                VStack(alignment: .leading, spacing: 10) {
                    breakdownTitle
                    BreakdownPicker(mode: $mode)
                }
            }
            TimelineView(.everyMinute) { timeline in
                let clock = HourClock(now: fixedNow ?? timeline.date, usage: usage)
                switch mode {
                case .hourly: hourlySection(clock: clock)
                case .timeOfDay: timeOfDaySection(clock: clock)
                }
            }
        }
    }

    private var breakdownTitle: some View {
        Text("Usage breakdown")
            .font(.headline)
            .lineLimit(1)
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }

    /// Hour-by-hour charts, then today's top apps and short videos.
    @ViewBuilder private var details: some View {
        MinutesByHourCard(usage: usage)
        PickupsByHourCard(usage: usage)
        ChecksScrollsCard(data: usage.history?.checksAndScrolls)
        if usage.hasData {
            TopAppsTodayCard(top: usage.topApps)
            ShortVideosCard(time: usage.shortVideos)
        }
    }

    // MARK: Goal rings

    private var ringsPanel: some View {
        let diameter: CGFloat = isCompact ? 92 : 120
        let screenTime = GoalRing(
            value: usage.hasData ? compactDuration(usage.total) : nil,
            label: "Screen time",
            state: GoalRingState(actual: usage.total, goal: usage.screenTimeGoal),
            spokenValue: usage.hasData ? usageDuration(usage.total) + " today" : nil,
            diameter: diameter
        )
        let pickups = GoalRing(
            value: usage.pickups.map { $0.formatted() },
            label: "Pickups",
            state: GoalRingState(actual: Double(usage.pickups ?? 0), goal: usage.pickupGoal.map(Double.init)),
            spokenValue: usage.pickups.map { "\($0.formatted()) today" },
            diameter: diameter
        )
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 24) { screenTime; pickups }
            } else {
                HStack(alignment: .top, spacing: 20) { screenTime; pickups }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, isCompact ? 8 : 12)
        .padding(.horizontal, 16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Hourly

    /// Six columns of four rows so the day fits one screen; three at
    /// accessibility sizes so the minutes stay readable.
    private var columnCount: Int { typeSize.isAccessibilitySize ? 3 : 6 }

    private func hourlySection(clock: HourClock) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: columnCount)
        let peak = (0..<24).compactMap { clock.phase(of: $0) == .future ? nil : clock.duration(of: $0) }.max() ?? 0
        let currentHour = (0..<24).first { clock.phase(of: $0) == .current }
        let shown = selectedHour ?? currentHour

        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, spacing: isCompact ? 5 : 6) {
                ForEach(0..<24, id: \.self) { hour in
                    let phase = clock.phase(of: hour)
                    Button {
                        selectedHour = hour
                    } label: {
                        HourTile(
                            hour: hour,
                            phase: phase,
                            duration: phase == .future ? nil : clock.duration(of: hour),
                            pickups: phase == .future ? nil : clock.pickups(of: hour),
                            peak: peak,
                            isSelected: shown == hour
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            if let hour = shown {
                Text(detail(for: hour, clock: clock))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func detail(for hour: Int, clock: HourClock) -> String {
        let range = "\(hourText(hour, uppercase: true))–\(hourText((hour + 1) % 24, uppercase: true))"
        guard clock.phase(of: hour) != .future else { return range }
        let duration = clock.duration(of: hour)
        let pickups = clock.pickups(of: hour)
        if duration == nil && pickups == nil { return "\(range) · No data yet" }
        return "\(range) · \(duration.map(usageMinutes) ?? "–") · \(pickups.map(pickupText) ?? "– pickups")"
    }

    // MARK: Time of day

    private func timeOfDaySection(clock: HourClock) -> some View {
        let peak = DayPart.allCases.compactMap { clock.summary(of: $0).duration }.max() ?? 0
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10),
                            count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(DayPart.allCases) { part in
                DayPartTile(part: part, summary: clock.summary(of: part), peak: peak, compact: isCompact)
            }
        }
    }
}

/// Hourly / Time of day, as a dark capsule with a green selected pill.
struct BreakdownPicker: View {
    @Binding var mode: BreakdownMode

    var body: some View {
        HStack(spacing: 4) {
            option("Time of day", .timeOfDay)
            option("Hourly", .hourly)
        }
        .padding(4)
        .background(Theme.neutralTile, in: Capsule())
        .accessibilityElement(children: .contain)
    }

    private func option(_ title: LocalizedStringKey, _ value: BreakdownMode) -> some View {
        let selected = mode == value
        return Button {
            mode = value
        } label: {
            Text(title)
                .font(.body.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    if selected { Capsule().fill(Theme.accent) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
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
    /// Largest the ring grows; Today's are bigger than History's.
    var diameter: CGFloat = 104

    private let lineWidth: CGFloat = 2

    var body: some View {
        VStack(spacing: 8) {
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
                    .font(.system(size: diameter >= 160 ? 38 : diameter >= 120 ? 32 : 26, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(value == nil ? .secondary : .primary)
                    .padding(.horizontal, 12)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: diameter)
            Text(label)
                .font(.body)
                .foregroundStyle(.secondary)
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
    let pickups: Int?
    let peak: TimeInterval
    let isSelected: Bool

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(hourText(hour, uppercase: true))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(minutesText)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(phase == .future ? Color.secondary : Color.primary)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(Theme.neutralTile)
                shape.fill(Theme.accent.opacity(shading))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(Theme.accent, lineWidth: 1.5)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hourText(hour, uppercase: false))
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// "45m"; the selected hour's line below the grid adds pickups.
    private var minutesText: String {
        guard phase != .future, let duration else { return "—" }
        if duration > 0 && duration < 60 { return "<1m" }
        return "\(Int(duration / 60))m"
    }

    /// Subtle green by usage; none for upcoming or unknown hours.
    private var shading: Double {
        guard phase != .future, let duration, duration > 0 else { return 0 }
        // Relative to the busiest hour, but a quiet day never looks heavy.
        let intensity = min(1, duration / max(peak, 1_800))
        return 0.15 + 0.4 * intensity
    }

    private var spokenValue: String {
        guard phase != .future else { return "Upcoming" }
        guard duration != nil || pickups != nil else { return "No data yet" }
        let value = "\(duration.map(usageDuration) ?? "no usage data"), \(pickups.map(pickupText) ?? "no pickup data")"
        return phase == .current ? "\(value) so far, current hour" : value
    }
}

/// One of the four larger Time of day tiles.
struct DayPartTile: View {
    let part: DayPart
    let summary: DayPartSummary
    let peak: TimeInterval
    /// Short screens leave out the time range under the title.
    var compact = false

    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(part.title)
                .font(.headline)
            if !compact {
                Text(part.range)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(summary.duration.map(partDuration) ?? "—")
                .font(.system(.title2, weight: .bold).monospacedDigit())
                .foregroundStyle(summary.duration == nil ? Color.secondary : Color.primary)
                .padding(.top, 4)
            Text(summary.pickups.map(pickupText) ?? "—")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(Theme.neutralTile)
                shape.fill(Theme.accent.opacity(shading))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(part.title), \(part.range)")
        .accessibilityValue(spokenValue)
    }

    private var shading: Double {
        guard let duration = summary.duration, duration > 0 else { return 0 }
        return 0.15 + 0.4 * min(1, duration / max(peak, 3_600))
    }

    private var spokenValue: String {
        guard summary.phase != .future else { return "Upcoming" }
        guard summary.duration != nil || summary.pickups != nil else { return "No data yet" }
        let value = "\(summary.duration.map(usageDuration) ?? "no usage data"), \(summary.pickups.map(pickupText) ?? "no pickup data")"
        return summary.phase == .current ? "\(value) so far" : value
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

/// "1 pickup", "33 pickups".
func pickupText(_ count: Int) -> String {
    count == 1 ? "1 pickup" : "\(count.formatted()) pickups"
}

/// "16 min" under an hour, "3h 24m" from an hour.
func partDuration(_ duration: TimeInterval) -> String {
    duration < 3_600 ? usageMinutes(duration) : compactDuration(duration)
}

// MARK: - Busiest hour

/// The hour of the day with the most pickups, on average, over some days.
struct BusiestHour: Equatable {
    /// Full days the Today card looks back over.
    static let dayCount = 7

    /// Pickups per hour of the day (0–23), summed over `dayCount` days.
    let hourPickups: [Int: Int]
    /// Days with data the sums cover.
    let dayCount: Int

    /// The busiest hours, earliest first; more than one when tied. Empty
    /// without data or without any pickups.
    var hours: [Int] {
        let highest = hourPickups.values.max() ?? 0
        guard highest > 0 else { return [] }
        return (0..<24).filter { hourPickups[$0] == highest }
    }

    /// Average pickups a day in the busiest hour.
    var averagePerDay: Int? {
        guard let hour = hours.first, dayCount > 0 else { return nil }
        return Int((Double(hourPickups[hour] ?? 0) / Double(dayCount)).rounded())
    }
}
