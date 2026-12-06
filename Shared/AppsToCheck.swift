import FamilyControls
import Foundation

/// The apps picked under "Choose apps to check", stored in the App Group so
/// the report extension can find the ones with no Screen Time use. iOS gives
/// no list of installed apps, so this selection is the only way to see apps
/// that were never opened.
enum AppsToCheck {
    static let selectionKey = "apps.checkSelection"

    static func load(from store: UserDefaults = DailyGoals.store) -> FamilyActivitySelection? {
        guard let data = store.data(forKey: selectionKey) else { return nil }
        return try? JSONDecoder().decode(FamilyActivitySelection.self, from: data)
    }

    static func save(_ selection: FamilyActivitySelection, to store: UserDefaults = DailyGoals.store) {
        guard let data = try? JSONEncoder().encode(selection) else { return }
        store.set(data, forKey: selectionKey)
    }
}
