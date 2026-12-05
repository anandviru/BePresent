import Foundation

/// The Apps page grid for one period: one row per app, one column per day
/// (Weekly, Monthly) or month (Yearly). Built from per-app, per-day durations
/// so row totals and cells always reconcile.
struct UsageTable<Key: Hashable> {
    enum Cell: Equatable {
        /// Recorded usage, including a confirmed zero.
        case value(TimeInterval)
        /// Screen Time has no data for this day (or any day of this month).
        case unavailable
        /// Hasn't happened yet.
        case future
    }

    struct Column: Hashable {
        let start: Date
        let end: Date
        let isFuture: Bool
        /// Some earlier days in this month have no data (Yearly only).
        let isPartial: Bool
    }

    struct Row: Identifiable {
        let key: Key
        let name: String?
        let total: TimeInterval
        let cells: [Cell]
        var id: Key { key }
    }

    let period: UsagePeriod
    let columns: [Column]
    let rows: [Row]
    /// True when at least one past day in the period has data.
    let hasCoverage: Bool
    /// True when some past days in the period have no data.
    let isPartial: Bool
    /// Highest single cell, for one consistent shading scale.
    let peak: TimeInterval

    /// - Parameters:
    ///   - usage: duration per app per local day start.
    ///   - coveredDays: local day starts Screen Time has data for.
    ///   - rowLimit: keep only this many of the most-used apps.
    init(period: UsagePeriod,
         now: Date,
         usage: [Key: [Date: TimeInterval]],
         names: [Key: String],
         coveredDays: Set<Date>,
         rowLimit: Int? = nil,
         calendar: Calendar = UsagePeriod.calendar) {
        self.period = period
        let today = calendar.startOfDay(for: now)

        var days: [Date] = []
        var day = period.start
        while day < period.end {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        let pastDays = days.filter { $0 <= today }
        hasCoverage = pastDays.contains { coveredDays.contains($0) }
        isPartial = hasCoverage && pastDays.contains { !coveredDays.contains($0) }

        // Columns: each day, or each month for Yearly.
        var columns: [Column] = []
        var columnDays: [[Date]] = []
        if period.kind == .year {
            var monthStart = period.start
            while monthStart < period.end {
                let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? period.end
                let monthDays = days.filter { $0 >= monthStart && $0 < monthEnd }
                let past = monthDays.filter { $0 <= today }
                columns.append(Column(
                    start: monthStart, end: monthEnd,
                    isFuture: monthStart > now,
                    isPartial: past.contains { coveredDays.contains($0) } && past.contains { !coveredDays.contains($0) }
                ))
                columnDays.append(monthDays)
                monthStart = monthEnd
            }
        } else {
            for day in days {
                let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                columns.append(Column(start: day, end: end, isFuture: day > today, isPartial: false))
                columnDays.append([day])
            }
        }
        self.columns = columns

        var rows: [Row] = []
        for (key, perDay) in usage {
            var total: TimeInterval = 0
            var cells: [Cell] = []
            for (column, daysInColumn) in zip(columns, columnDays) {
                if column.isFuture {
                    cells.append(.future)
                    continue
                }
                let covered = daysInColumn.filter { $0 <= today && coveredDays.contains($0) }
                if covered.isEmpty {
                    cells.append(.unavailable)
                    continue
                }
                let value = covered.reduce(0) { $0 + (perDay[$1] ?? 0) }
                total += value
                cells.append(.value(value))
            }
            // Every app with recorded usage in the period gets a row.
            guard total > 0 else { continue }
            rows.append(Row(key: key, name: names[key], total: total, cells: cells))
        }
        rows.sort { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            let left = lhs.name ?? "", right = rhs.name ?? ""
            if left != right { return left.localizedStandardCompare(right) == .orderedAscending }
            return String(describing: lhs.key) < String(describing: rhs.key)
        }
        if let rowLimit { rows = Array(rows.prefix(rowLimit)) }
        self.rows = rows
        peak = rows.flatMap(\.cells).compactMap { cell -> TimeInterval? in
            if case let .value(value) = cell { return value }
            return nil
        }.max() ?? 0
    }
}

/// "5m", "45m", "1h", "1h 15m", "<1m".
func shortDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "<1m" }
    let minutes = Int(duration / 60)
    let hours = minutes / 60
    if hours == 0 { return "\(minutes)m" }
    if minutes % 60 == 0 { return "\(hours)h" }
    return "\(hours)h \(minutes % 60)m"
}

/// "30 minutes", "1 hour 15 minutes" for VoiceOver.
func spokenDuration(_ duration: TimeInterval) -> String {
    if duration > 0 && duration < 60 { return "less than a minute" }
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.hour, .minute]
    formatter.unitsStyle = .full
    return formatter.string(from: (duration / 60).rounded(.down) * 60) ?? shortDuration(duration)
}

/// One app's share of a part of the day.
struct PartApp<Key: Hashable>: Identifiable {
    let key: Key
    let name: String?
    let duration: TimeInterval
    var id: Key { key }
}

/// The most-used apps in each part of the day, most first, then by name.
/// - Parameter usage: duration per app per part of the day, over the period.
func topApps<Key: Hashable>(byPart usage: [Key: [DayPart: TimeInterval]],
                            names: [Key: String],
                            limit: Int = 3) -> [DayPart: [PartApp<Key>]] {
    var result: [DayPart: [PartApp<Key>]] = [:]
    for part in DayPart.allCases {
        let apps = usage.compactMap { key, parts -> PartApp<Key>? in
            guard let duration = parts[part], duration > 0 else { return nil }
            return PartApp(key: key, name: names[key], duration: duration)
        }
        result[part] = Array(apps.sorted { lhs, rhs in
            if lhs.duration != rhs.duration { return lhs.duration > rhs.duration }
            let left = lhs.name ?? "", right = rhs.name ?? ""
            if left != right { return left.localizedStandardCompare(right) == .orderedAscending }
            return String(describing: lhs.key) < String(describing: rhs.key)
        }.prefix(limit))
    }
    return result
}
