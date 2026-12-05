import SwiftUI
import UIKit

/// Colors and sizes shared by the app and the Screen Time report extension.
/// The app is always black and green, whatever the phone's appearance: muted
/// green #548C6B, and a panel of that green at 14% over black (#0C130F).
enum Theme {
    /// The one appearance the app uses, set at the app root and on every report.
    static let colorScheme = ColorScheme.dark
    /// Muted green accent (#548C6B), also the tab tint and current-hour border.
    static let accent = Color(red: 84 / 255, green: 140 / 255, blue: 107 / 255)
    /// Rounded forest panel behind the goal rings.
    static let panel = accent.opacity(0.14)
    /// Page background, #000000.
    static let page = Color.black
    /// Neutral dark tile fill (#1C1C1E) for empty and upcoming tiles.
    static let neutralTile = Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
    /// Thin ring track when no threshold applies (#3A3A3C).
    static let track = Color(red: 58 / 255, green: 58 / 255, blue: 60 / 255)
    /// Light green for time away from the phone: breaks and the day's ends.
    static let calm = Color(red: 150 / 255, green: 214 / 255, blue: 170 / 255)
    /// 80% through 100% of a goal.
    static let amber = Color(red: 1, green: 179 / 255, blue: 64 / 255)
    /// Over a goal.
    static let red = Color(red: 1, green: 90 / 255, blue: 95 / 255)

    static let pagePadding: CGFloat = 20
    static let panelRadius: CGFloat = 28
    static let panelPadding: CGFloat = 24
}

/// The two private daily goals, stored in the App Group so the Screen Time
/// report extension can read them. Zero means no goal.
enum DailyGoals {
    static let appGroup = "group.com.anandviru.bepresent"
    static let screenTimeMinutesKey = "goals.screenTimeMinutes"
    static let pickupsKey = "goals.pickups"

    static var store: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    static var screenTimeMinutes: Int { store.integer(forKey: screenTimeMinutesKey) }
    static var pickups: Int { store.integer(forKey: pickupsKey) }
}

/// How a ring looks for an actual total against an optional goal.
struct GoalRingState: Equatable {
    enum Level: Equatable {
        /// No positive goal: neutral ring, no threshold colors.
        case noGoal
        /// Under 80% of the goal used.
        case under
        /// 80% through 100% used.
        case near
        /// More than 100% used.
        case over
    }

    let level: Level
    /// Share of the daily allowance left, 0...1. Drives the colored arc.
    let remainingFraction: Double
    /// True at exactly 100% used, when the arc has no length.
    let atLimit: Bool

    init(actual: Double, goal: Double?) {
        guard let goal, goal > 0 else {
            level = .noGoal
            remainingFraction = 0
            atLimit = false
            return
        }
        // Compare the raw values (5·actual vs 4·goal) so 80% is exact.
        if actual > goal {
            level = .over
        } else if actual * 5 >= goal * 4 {
            level = .near
        } else {
            level = .under
        }
        atLimit = actual == goal
        remainingFraction = min(1, max(0, 1 - actual / goal))
    }

    var arcColor: Color {
        switch level {
        case .noGoal, .under: return Theme.accent
        case .near: return Theme.amber
        case .over: return Theme.red
        }
    }

    var trackColor: Color {
        switch level {
        case .over: return Theme.red
        case .near where atLimit: return Theme.amber
        default: return Theme.track
        }
    }

    var spokenStatus: String {
        switch level {
        case .noGoal: return "no daily goal set"
        case .under: return "under daily goal"
        case .near: return atLimit ? "at daily goal" : "near daily goal"
        case .over: return "over daily goal"
        }
    }
}

extension View {
    /// Locks a screen or report to the app's black-and-green appearance.
    func bePresentAppearance() -> some View {
        environment(\.colorScheme, Theme.colorScheme)
            .preferredColorScheme(Theme.colorScheme)
    }
}
