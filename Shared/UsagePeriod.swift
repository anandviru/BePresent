import DeviceActivity
import Foundation
import SwiftUI

extension DeviceActivityReport.Context {
    static let appsWeek = Self("BePresent Apps Week")
    static let appsMonth = Self("BePresent Apps Month")
    static let appsYear = Self("BePresent Apps Year")
    /// Summary tab: today's top apps and the last 4 weeks, in daily segments.
    static let appsSummary = Self("BePresent Apps Summary")
}

/// Weekly, Monthly or Yearly on the Apps page.
enum UsagePeriodKind: String, CaseIterable, Identifiable {
    case week, month, year

    var id: Self { self }

    var title: String {
        switch self {
        case .week: return "Weekly"
        case .month: return "Monthly"
        case .year: return "Yearly"
        }
    }

    var context: DeviceActivityReport.Context {
        switch self {
        case .week: return .appsWeek
        case .month: return .appsMonth
        case .year: return .appsYear
        }
    }

    var component: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }
}

/// One calendar week (Monday to Sunday), month or year in local time.
struct UsagePeriod: Hashable {
    let kind: UsagePeriodKind
    let start: Date
    let end: Date

    /// The local calendar with weeks starting on Monday.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    static func containing(_ date: Date, kind: UsagePeriodKind, calendar: Calendar = UsagePeriod.calendar) -> UsagePeriod {
        let interval = calendar.dateInterval(of: kind.component, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
        return UsagePeriod(kind: kind, start: interval.start, end: interval.end)
    }

    func shifted(by count: Int, calendar: Calendar = UsagePeriod.calendar) -> UsagePeriod {
        let moved = calendar.date(byAdding: kind.component, value: count, to: start) ?? start
        return .containing(moved, kind: kind, calendar: calendar)
    }

    /// The same moment in another view: the week of Nov 23 becomes November,
    /// then 2026.
    func switched(to kind: UsagePeriodKind, now: Date = .now, calendar: Calendar = UsagePeriod.calendar) -> UsagePeriod {
        // Keep "today" when the current period contains it, so This week ->
        // This month stays on the current month even across a month boundary.
        let anchor = now >= start && now < end ? now : start
        return .containing(anchor, kind: kind, calendar: calendar)
    }

    var interval: DateInterval { DateInterval(start: start, end: end) }

    /// Forward navigation stops once the whole next period is in the future.
    func canGoForward(now: Date = .now) -> Bool { end <= now }

    /// "Nov 23–29, 2026", "Nov 30 – Dec 6, 2026", "Dec 28, 2026 – Jan 3, 2027",
    /// "November 2026" or "2026".
    func label(calendar: Calendar = UsagePeriod.calendar, locale: Locale = .current) -> String {
        func format(_ template: String, _ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        switch kind {
        case .year:
            return format("y", start)
        case .month:
            return format("yMMMM", start)
        case .week:
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? end
            let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: last)
            let sameMonth = sameYear && calendar.component(.month, from: start) == calendar.component(.month, from: last)
            if sameMonth {
                return "\(format("MMMd", start))–\(format("d", last)), \(format("y", last))"
            } else if sameYear {
                return "\(format("MMMd", start)) – \(format("MMMd", last)), \(format("y", last))"
            } else {
                return "\(format("yMMMd", start)) – \(format("yMMMd", last))"
            }
        }
    }
}
