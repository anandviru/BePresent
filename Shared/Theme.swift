import SwiftUI
import UIKit

/// Colors and sizes shared by the app and the Screen Time report extension.
/// They follow the manual-break card: muted green #548C6B, and a panel of that
/// green at 14% opacity (#0C130F over the black dark-mode page).
enum Theme {
    /// Muted green accent (#548C6B), also the tab tint and current-hour border.
    static let accent = Color(red: 84 / 255, green: 140 / 255, blue: 107 / 255)
    /// Rounded forest panel behind the goal rings.
    static let panel = accent.opacity(0.14)
    /// Page background: #000000 in dark mode.
    static let page = Color(uiColor: .systemBackground)
    /// Neutral tile fill for upcoming hours.
    static let neutralTile = Color(uiColor: .secondarySystemBackground)
    /// Thin ring track when no threshold applies.
    static let track = Color(uiColor: .systemGray4)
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
