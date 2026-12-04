import DeviceActivity
import SwiftUI

extension DeviceActivityReport.Context {
    static let todayUsage = Self("BePresent Today Usage")
    static let pickups = Self("BePresent Pickups")
    static let pickupCalendar = Self("BePresent Pickup Calendar")
    static let pickupHours = Self("BePresent Pickup Hours")
    static let history = Self("BePresent History")
}

struct PickupReportingPeriod {
    static let monthDays = 30
    static let weekDays = 7

    let now: Date
    var calendar = Calendar.current

    var today: Date { calendar.startOfDay(for: now) }

    var month: DateInterval? { includingToday(count: Self.monthDays) }
    var recent: DateInterval? { includingToday(count: Self.weekDays) }

    var completedWeek: DateInterval? {
        guard let start = calendar.date(byAdding: .day, value: -Self.weekDays, to: today) else { return nil }
        return DateInterval(start: start, end: today)
    }

    private func includingToday(count: Int) -> DateInterval? {
        guard let start = days(count: count).first,
              let end = calendar.dateInterval(of: .day, for: today)?.end else { return nil }
        return DateInterval(start: start, end: end)
    }

    func days(count: Int) -> [Date] {
        ((1 - count)...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
        }
    }
}
