import DeviceActivity
import SwiftUI

extension DeviceActivityReport.Context {
    static let pickups = Self("BePresent Pickups")
    static let pickupHours = Self("BePresent Pickup Hours")
}

struct PickupReportingPeriod {
    static let monthDays = 30
    static let weekDays = 7

    let now: Date
    var calendar = Calendar.current

    var today: Date { calendar.startOfDay(for: now) }

    var month: DateInterval? {
        guard let start = days(count: Self.monthDays).first,
              let end = calendar.dateInterval(of: .day, for: today)?.end else { return nil }
        return DateInterval(start: start, end: end)
    }

    var week: DateInterval? {
        guard let start = days(count: Self.weekDays).first else { return nil }
        return DateInterval(start: start, end: now)
    }

    func days(count: Int) -> [Date] {
        ((1 - count)...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).map { calendar.startOfDay(for: $0) }
        }
    }
}
