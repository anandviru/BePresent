import SwiftUI

// Pickup habits (how often and how long), late-night use after the bedtime
// chosen in Settings, and the 0-100 focus score. All of them read the same
// 4 AM-to-4 AM rhythm days as "Your day" and "Day rhythm".

// MARK: - Checks or scrolls

/// How often the phone comes out while awake, and how long each pickup lasts
/// on average, so quick checks read differently from long scrolls.
struct SessionStyle: Equatable {
    /// Shorter than this on average reads as quick checks.
    static let quickLimit: TimeInterval = 2 * 60
    /// Longer than this on average reads as long sessions.
    static let longLimit: TimeInterval = 6 * 60
    /// Ends of the Quick checks to Long scrolls scale.
    static let scale: ClosedRange<TimeInterval> = 30...(20 * 60)

    let pickupsPerHour: Double
    let averageSession: TimeInterval

    init?(duration: TimeInterval, pickups: Int, awake: TimeInterval) {
        guard pickups > 0, awake > 0 else { return nil }
        pickupsPerHour = Double(pickups) / (awake / 3_600)
        averageSession = duration / Double(pickups)
    }

    enum Kind { case quickChecks, mixed, longSessions }

    var kind: Kind {
        if averageSession < Self.quickLimit { return .quickChecks }
        if averageSession <= Self.longLimit { return .mixed }
        return .longSessions
    }

    var headline: String {
        switch kind {
        case .quickChecks: return "Mostly quick checks"
        case .mixed: return "A mix of checks and longer sessions"
        case .longSessions: return "Mostly long sessions"
        }
    }

    /// Where the average session sits on the scale, 0...1, on a log scale so
    /// 1 minute and 10 minutes are both easy to tell apart.
    var position: CGFloat {
        let low = log(Self.scale.lowerBound), high = log(Self.scale.upperBound)
        let value = log(min(max(averageSession, Self.scale.lowerBound), Self.scale.upperBound))
        return CGFloat((value - low) / (high - low))
    }

    /// "5 an hour", "<1 an hour".
    var rateText: String {
        let rounded = Int(pickupsPerHour.rounded())
        return rounded == 0 ? "<1 an hour" : "\(rounded) an hour"
    }

    /// "4 min", "<1 min".
    var sessionText: String { usageMinutes(averageSession) }
}

// MARK: - Late night

/// Phone use from bedtime to 4 AM on one night.
struct LateNight: Equatable {
    /// Use under a minute (a glance at a notification) doesn't count as late.
    static let threshold: TimeInterval = 60

    /// The rhythm day the night ends: bedtime on Mon evening belongs to Mon.
    let day: Date
    let bedtime: Date
    let end: Date
    let duration: TimeInterval
    let inProgress: Bool

    var isLate: Bool { duration >= Self.threshold }
}

// MARK: - Focus score

/// A 0-100 score for one day: higher is better. Built from screen time,
/// pickups and late-night use against fixed ranges, never personal goals or
/// hours, so friends can compare scores fairly without seeing their usage.
struct FocusScore: Equatable {
    /// Full marks at or under the low end, none at or past the high end.
    static let screenRange: ClosedRange<Double> = 3_600...(6 * 3_600)
    static let pickupRange: ClosedRange<Double> = 20...150
    static let lateRange: ClosedRange<Double> = 0...3_600
    static let screenWeight = 50.0
    static let pickupWeight = 30.0
    static let lateWeight = 20.0

    /// Each part's share of its points, 0...1, 1 being best.
    let screen: Double
    let pickups: Double
    let lateNight: Double

    init(screen: Double, pickups: Double, lateNight: Double) {
        self.screen = screen
        self.pickups = pickups
        self.lateNight = lateNight
    }

    init(duration: TimeInterval, pickups: Double, lateNight: TimeInterval) {
        self.init(screen: Self.share(duration, Self.screenRange),
                  pickups: Self.share(pickups, Self.pickupRange),
                  lateNight: Self.share(lateNight, Self.lateRange))
    }

    private static func share(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        1 - min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
    }

    /// The average of some days' scores, part by part.
    static func average(_ scores: [FocusScore]) -> FocusScore? {
        guard !scores.isEmpty else { return nil }
        let count = Double(scores.count)
        return FocusScore(screen: scores.reduce(0) { $0 + $1.screen } / count,
                          pickups: scores.reduce(0) { $0 + $1.pickups } / count,
                          lateNight: scores.reduce(0) { $0 + $1.lateNight } / count)
    }

    var value: Int {
        Int((screen * Self.screenWeight + pickups * Self.pickupWeight + lateNight * Self.lateWeight).rounded())
    }

    enum Band { case strong, good, fair, low }

    var band: Band { Self.band(for: value) }

    static func band(for value: Int) -> Band {
        switch value {
        case 75...: return .strong
        case 50..<75: return .good
        case 25..<50: return .fair
        default: return .low
        }
    }

    static func title(_ band: Band) -> String {
        switch band {
        case .strong: return "Strong"
        case .good: return "Good"
        case .fair: return "Fair"
        case .low: return "Low"
        }
    }

    static func color(_ band: Band) -> Color {
        switch band {
        case .strong: return Theme.calm
        case .good: return Theme.accent
        case .fair, .low: return Theme.amber
        }
    }
}

// MARK: - Data

extension HistoryData {
    /// The 7 finished rhythm days before the current one, oldest first.
    var finishedRhythmDays: [Date] {
        (1...7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: currentRhythmDay) }
            .map { calendar.startOfDay(for: $0) }
    }

    /// Pickup habits over some rhythm days together.
    func sessionStyle(for days: [Date]) -> SessionStyle? {
        let rhythms = days.compactMap { rhythm(for: $0) }
        return SessionStyle(duration: rhythms.reduce(0) { $0 + $1.duration },
                            pickups: rhythms.reduce(0) { $0 + $1.pickups },
                            awake: rhythms.reduce(0) { $0 + $1.awake })
    }

    /// Bedtime on the evening of a rhythm day; a bedtime before 4 AM falls
    /// on the next calendar date.
    func bedtimeStart(for day: Date) -> Date? {
        let date = bedtimeMinutes < DayRhythm.startHour * 60
            ? calendar.date(byAdding: .day, value: 1, to: day) ?? day
            : day
        return calendar.date(bySettingHour: bedtimeMinutes / 60, minute: bedtimeMinutes % 60, second: 0, of: date)
    }

    /// 4 AM after a rhythm day's night.
    func nightEnd(for day: Date) -> Date? {
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
        return calendar.date(bySettingHour: DayRhythm.startHour, minute: 0, second: 0, of: next)
    }

    /// Use after bedtime on a rhythm day's night. Nil before bedtime or
    /// without Screen Time data for the evening.
    func lateNight(for day: Date) -> LateNight? {
        guard let start = bedtimeStart(for: day), let end = nightEnd(for: day), now >= start,
              case .value = self.day(calendar.startOfDay(for: start)) else { return nil }
        var total: TimeInterval = 0
        for entry in rhythmEntries where entry.duration > 0 {
            let hourEnd = entry.start.addingTimeInterval(3_600)
            guard hourEnd > start, entry.start < end else { continue }
            if entry.start >= start {
                total += entry.duration
                continue
            }
            // Bedtime falls inside this hour: count the share of its use after
            // bedtime, taking use as spread evenly from the hour's first pickup.
            let activeStart = min(max(entry.firstPickup ?? entry.start, entry.start), hourEnd.addingTimeInterval(-60))
            let span = hourEnd.timeIntervalSince(activeStart)
            let after = hourEnd.timeIntervalSince(max(start, activeStart))
            total += min(entry.duration, entry.duration * after / span)
        }
        return LateNight(day: day, bedtime: start, end: end, duration: total, inProgress: now < end)
    }

    /// Tonight once bedtime has passed, otherwise last night.
    var latestNightDay: Date {
        if let start = bedtimeStart(for: currentRhythmDay), now >= start { return currentRhythmDay }
        return calendar.date(byAdding: .day, value: -1, to: currentRhythmDay).map { calendar.startOfDay(for: $0) }
            ?? currentRhythmDay
    }

    /// 7 nights ending with the latest one, oldest first.
    var recentNightDays: [Date] {
        (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: latestNightDay) }
            .map { calendar.startOfDay(for: $0) }
    }

    /// Finished nights of the last 7 with data, and how many went past bedtime.
    var lateNightCount: (late: Int, nights: Int) {
        let nights = finishedRhythmDays.compactMap { lateNight(for: $0) }.filter { !$0.inProgress }
        return (nights.filter(\.isLate).count, nights.count)
    }

    /// The focus score of a finished rhythm day with use.
    func focusScore(for day: Date) -> FocusScore? {
        guard let rhythm = rhythm(for: day), rhythm.windowEnd <= now else { return nil }
        return FocusScore(duration: rhythm.duration, pickups: Double(rhythm.pickups),
                          lateNight: lateNight(for: day)?.duration ?? 0)
    }
}

/// "M", "T" for a day, in the data's time zone.
private func weekdayLetter(_ day: Date, calendar: Calendar) -> String {
    var style = Date.FormatStyle.dateTime.weekday(.narrow)
    style.timeZone = calendar.timeZone
    return day.formatted(style)
}

private func weekdayName(_ day: Date, calendar: Calendar) -> String {
    var style = Date.FormatStyle.dateTime.weekday(.wide)
    style.timeZone = calendar.timeZone
    return day.formatted(style)
}

private struct CardHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Focus score card

enum FocusScope { case yesterday, week }

/// A dial with the score, three bars for what it's made of, and on History
/// a bar for each of the last 7 days.
struct FocusScoreCard: View {
    let data: HistoryData
    let scope: FocusScope
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let days = data.finishedRhythmDays
        let daily = days.map { (day: $0, score: data.focusScore(for: $0)) }
        let score = scope == .yesterday ? daily.last?.score : FocusScore.average(daily.compactMap(\.score))

        VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: "Focus score",
                       subtitle: scope == .yesterday ? "Yesterday · out of 100" : "Daily average · last 7 days")
            if let score {
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 16) { FocusDial(score: score); parts(score) }
                    } else {
                        HStack(spacing: 20) { FocusDial(score: score); parts(score) }
                    }
                }
                if scope == .week {
                    weekBars(daily)
                }
            } else {
                Text("Your score appears after your first full day.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Made from screen time, pickups and late nights, never hours, so friends can compare scores.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func parts(_ score: FocusScore) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FocusPartBar(title: "Screen time", share: score.screen)
            FocusPartBar(title: "Pickups", share: score.pickups)
            FocusPartBar(title: "Late night", share: score.lateNight)
        }
        .frame(maxWidth: .infinity)
    }

    private func weekBars(_ daily: [(day: Date, score: FocusScore?)]) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(daily, id: \.day) { item in
                VStack(spacing: 4) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(Theme.neutralTile)
                        if let score = item.score {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(FocusScore.color(score.band))
                                .frame(height: max(3, 44 * CGFloat(score.value) / 100))
                        }
                    }
                    .frame(height: 44)
                    Text(weekdayLetter(item.day, calendar: data.calendar))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(weekdayName(item.day, calendar: data.calendar))
                .accessibilityValue(item.score.map { "Focus score \($0.value)" } ?? "No data")
            }
        }
    }
}

/// Three-quarter dial filled to the score, the number in the middle.
struct FocusDial: View {
    let score: FocusScore

    var body: some View {
        let color = FocusScore.color(score.band)
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Theme.track, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * CGFloat(score.value) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
            VStack(spacing: 0) {
                Text("\(score.value)")
                    .font(.system(size: 36, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(FocusScore.title(score.band))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 14)
        }
        .frame(width: 112, height: 112)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus score")
        .accessibilityValue("\(score.value) out of 100, \(FocusScore.title(score.band))")
    }
}

/// A part of the score: the fuller the bar, the better.
struct FocusPartBar: View {
    let title: String
    let share: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.neutralTile)
                    Capsule()
                        .fill(share >= 0.5 ? Theme.calm : Theme.amber)
                        .frame(width: max(6, proxy.size.width * CGFloat(share)))
                }
            }
            .frame(height: 7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(share >= 0.75 ? "Strong" : share >= 0.5 ? "Good" : share >= 0.25 ? "Fair" : "Low")
    }
}

// MARK: - Checks or scrolls card

enum HabitScope { case today, week }

/// "Checks or scrolls?": pickups an hour while awake, minutes per pickup,
/// and a Quick checks to Long scrolls scale with a marker.
struct SessionStyleCard: View {
    let data: HistoryData
    let scope: HabitScope
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let finished = data.finishedRhythmDays
        let main = scope == .today ? data.sessionStyle(for: [data.currentRhythmDay]) : data.sessionStyle(for: finished)
        let usual = scope == .today ? data.sessionStyle(for: finished) : nil
        let dots = scope == .week ? finished.compactMap { data.sessionStyle(for: [$0]) } : []

        VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: "Checks or scrolls?",
                       subtitle: scope == .today ? "Today so far, while awake" : "Last 7 days, while awake")
            if let main {
                figures([
                    RhythmFigure(symbol: "hand.tap.fill", value: main.rateText, caption: "Pickups"),
                    RhythmFigure(symbol: "timer", value: main.sessionText, caption: "Each pickup, on average"),
                ], stacked: typeSize.isAccessibilitySize)
                SessionScale(main: main, usual: usual, dots: dots)
                Text(main.headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.calm)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(scope == .today ? "No pickups yet today." : "No pickups in the last 7 days.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// The scale: faint dots for single days, a ring for the usual, and a solid
/// dot for the main value.
struct SessionScale: View {
    let main: SessionStyle
    var usual: SessionStyle?
    var dots: [SessionStyle] = []

    private let height: CGFloat = 10
    private let marker: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width - marker
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [Theme.calm.opacity(0.55), Theme.accent.opacity(0.9)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(height: height)
                        .padding(.horizontal, marker / 2)
                    ForEach(dots.indices, id: \.self) { index in
                        Circle()
                            .fill(Color.white.opacity(0.4))
                            .frame(width: 7, height: 7)
                            .offset(x: marker / 2 - 3.5 + dots[index].position * width)
                    }
                    if let usual {
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 2)
                            .frame(width: marker - 2, height: marker - 2)
                            .offset(x: 1 + usual.position * width)
                    }
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().strokeBorder(Theme.page, lineWidth: 2))
                        .frame(width: marker, height: marker)
                        .offset(x: main.position * width)
                }
                .frame(height: marker)
            }
            .frame(height: marker)
            HStack {
                Text("Quick checks")
                Spacer()
                Text("Long scrolls")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if usual != nil || !dots.isEmpty {
                HStack(spacing: 14) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.white).frame(width: 9, height: 9)
                        Text(usual != nil ? "Today" : "7-day average")
                    }
                    if usual != nil {
                        HStack(spacing: 5) {
                            Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: 9, height: 9)
                            Text("Usual")
                        }
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(Color.white.opacity(0.4)).frame(width: 7, height: 7)
                            Text("Each day")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quick checks to long scrolls")
        .accessibilityValue(main.headline)
    }
}

// MARK: - Late night card

/// Last night (or tonight, once bedtime has passed): time on the phone after
/// bedtime, and a bar for each of the last 7 nights.
struct LateNightCard: View {
    let data: HistoryData

    var body: some View {
        let latest = data.latestNightDay
        let night = data.lateNight(for: latest)
        let nights = data.recentNightDays.map { (day: $0, night: data.lateNight(for: $0)) }
        let peak = max(3_600, nights.compactMap { $0.night?.duration }.max() ?? 0)

        VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: "Late night",
                       subtitle: "After bedtime, \(Bedtime.text(data.bedtimeMinutes)), until 4 AM")
            HStack(spacing: 10) {
                Image(systemName: night?.isLate == true ? "moon.fill" : "moon.zzz.fill")
                    .font(.title3)
                    .foregroundStyle(color(night))
                VStack(alignment: .leading, spacing: 1) {
                    Text(night?.inProgress == true ? "Tonight so far" : "Last night")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(headline(night))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(color(night))
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(nights, id: \.day) { item in
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            Color.clear
                            if let night = item.night {
                                if night.isLate {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Theme.amber.opacity(item.day == latest ? 1 : 0.7))
                                        .frame(height: max(4, 40 * CGFloat(night.duration / peak)))
                                } else {
                                    Circle().fill(Theme.calm).frame(width: 7, height: 7)
                                }
                            } else {
                                Capsule().fill(Theme.track).frame(width: 8, height: 2)
                            }
                        }
                        .frame(height: 40)
                        Text(weekdayLetter(item.day, calendar: data.calendar))
                            .font(.caption2.weight(item.day == latest ? .bold : .regular))
                            .foregroundStyle(item.day == latest ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(weekdayName(item.day, calendar: data.calendar)) night")
                    .accessibilityValue(item.night.map { $0.isLate ? "\(usageDuration($0.duration)) after bedtime" : "Off by bedtime" }
                                        ?? "No data")
                }
            }
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.amber).frame(width: 10, height: 10)
                    Text("After bedtime")
                }
                HStack(spacing: 5) {
                    Circle().fill(Theme.calm).frame(width: 7, height: 7)
                    Text("Off on time")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Text("Change your bedtime in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func headline(_ night: LateNight?) -> String {
        guard let night else { return "No data yet" }
        return night.isLate ? "\(usageDuration(night.duration)) after bedtime" : "Off the phone by bedtime"
    }

    private func color(_ night: LateNight?) -> Color {
        guard let night else { return .secondary }
        return night.isLate ? Theme.amber : Theme.calm
    }
}
