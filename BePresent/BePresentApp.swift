import SwiftUI
import UIKit
import UserNotifications

enum BreakSource: String, Codable {
    case manual = "Manual break"
    case protectedData = "Observed protection interval"
}

struct BreakSession: Identifiable, Codable {
    var id = UUID()
    let start: Date
    let end: Date
    let source: BreakSource
    var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

struct DeviceEvent: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let label: String
}

struct SavedState: Codable {
    var sessions: [BreakSession] = []
    var events: [DeviceEvent] = []
    var manualStart: Date?
    var alerts = false
    var minimumMinutes = 0
}

@MainActor
final class Tracker: ObservableObject {
    @Published private(set) var state: SavedState
    // Never join protection events across process launches. Missing callbacks
    // or delayed protection changes can still make an interval incomplete.
    private var observedStart: Date?
    private let key = "BePresent.state.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            state = saved
        } else {
            state = SavedState()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func event(_ label: String, at date: Date = .now) {
        state.events.insert(DeviceEvent(date: date, label: label), at: 0)
        state.events = Array(state.events.prefix(300))
        persist()
    }

    func startManual() {
        guard state.manualStart == nil else { return }
        state.manualStart = .now
        persist()
    }

    func finishManual() {
        guard let start = state.manualStart else { return }
        state.manualStart = nil
        record(start: start, end: .now, source: .manual)
    }

    func protectionWillChange() {
        let now = Date()
        event("Protected data will become unavailable", at: now)
        observedStart = now
    }

    func protectionAvailable() {
        let now = Date()
        event("Protected data became available", at: now)
        guard let start = observedStart else {
            event("No paired start in this process", at: now)
            return
        }
        observedStart = nil
        record(start: start, end: now, source: .protectedData)
    }

    private func record(start: Date, end: Date, source: BreakSource) {
        guard end >= start else {
            event("Interval discarded: device clock moved backwards")
            persist()
            return
        }
        let session = BreakSession(start: start, end: end, source: source)
        state.sessions.insert(session, at: 0)
        persist()
        guard state.alerts, session.seconds >= Double(state.minimumMinutes * 60) else { return }
        let content = UNMutableNotificationContent()
        content.title = source == .manual ? "Welcome back" : "Observed break ended"
        content.body = source == .manual
            ? "You recorded a \(durationText(session.seconds)) break."
            : "Observed interval: \(durationText(session.seconds)). Experimental, not verified phone-free time."
        let request = UNNotificationRequest(identifier: session.id.uuidString, content: content, trigger: nil)
        Task {
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                event("Notification failed: \(error.localizedDescription)")
            }
        }
    }

    func setAlerts(_ enabled: Bool) async {
        if enabled {
            do {
                state.alerts = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge])
                if !state.alerts { event("Notification authorization declined") }
            } catch {
                state.alerts = false
                event("Notification authorization failed")
            }
        } else {
            state.alerts = false
        }
        persist()
    }

    func setMinimum(_ minutes: Int) {
        state.minimumMinutes = minutes
        persist()
    }

    func clear() {
        observedStart = nil
        let alerts = state.alerts
        let minimum = state.minimumMinutes
        state = SavedState()
        state.alerts = alerts
        state.minimumMinutes = minimum
        persist()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}

func durationText(_ seconds: TimeInterval) -> String {
    let n = max(0, Int(seconds))
    if n < 60 { return "\(n)s" }
    let minutes = n / 60
    if minutes < 60 { return "\(minutes)m" }
    return "\(minutes / 60)h \(minutes % 60)m"
}

final class NotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}

@main
struct BePresentApp: App {
    @UIApplicationDelegateAdaptor(NotificationDelegate.self) private var delegate
    @StateObject private var tracker = Tracker()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(tracker: tracker)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                    tracker.protectionWillChange()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                    tracker.protectionAvailable()
                }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active: tracker.event("Scene active")
                    case .inactive: tracker.event("Scene inactive")
                    case .background: tracker.event("Scene background")
                    @unknown default: break
                    }
                }
        }
    }
}

struct RootView: View {
    @ObservedObject var tracker: Tracker

    var body: some View {
        TabView {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "leaf") }
            NavigationStack { AppsView() }
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
            NavigationStack { HistoryView() }
                .tabItem { Label("History", systemImage: "chart.bar.xaxis") }
            NavigationStack { PickupsView() }
                .tabItem { Label("Pickups", systemImage: "iphone") }
            NavigationStack { SettingsView(tracker: tracker) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(Theme.accent)
        // Black and green whatever the phone's Light/Dark setting; sheets and
        // the tab bar follow this too.
        .bePresentAppearance()
    }
}

/// Start or end a self-reported manual break. It lives in Settings now that
/// History shows Screen Time trends.
struct ManualBreakSection: View {
    @ObservedObject var tracker: Tracker

    private var manualToday: [BreakSession] {
        tracker.state.sessions.filter {
            $0.source == .manual && Calendar.current.isDateInToday($0.end)
        }
    }

    var body: some View {
        Section {
            if let start = tracker.state.manualStart {
                LabeledContent("Manual break in progress") {
                    Text(start, style: .timer).monospacedDigit()
                }
                Button("End break") { tracker.finishManual() }
            } else {
                Button("Start a break") { tracker.startManual() }
            }
        } header: {
            Text("Manual break")
        } footer: {
            Text("Today: \(manualToday.count) ended · \(durationText(manualToday.reduce(0) { $0 + $1.seconds })). Manual breaks are self-reported, not measured screen inactivity.")
        }
    }
}

/// Every recorded manual or observed break, newest first.
struct BreakHistoryView: View {
    @ObservedObject var tracker: Tracker

    var body: some View {
        List {
            if tracker.state.sessions.isEmpty {
                ContentUnavailableView("No breaks yet", systemImage: "leaf", description: Text("Your recorded breaks will appear here."))
            }
            ForEach(tracker.state.sessions) { session in
                VStack(alignment: .leading, spacing: 5) {
                    Text(durationText(session.seconds)).font(.title3.weight(.medium))
                    Text(session.source.rawValue).font(.subheadline)
                    Text(session.end.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                    if session.source == .protectedData {
                        Text("Experimental · may be incomplete").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Breaks")
    }
}

/// Private daily goals for the Today rings. Zero means no goal. Stored in the
/// App Group so the Screen Time report extension can read them.
struct DailyGoalsSection: View {
    @AppStorage(DailyGoals.screenTimeMinutesKey, store: DailyGoals.store) private var screenTimeMinutes = 0
    @AppStorage(DailyGoals.pickupsKey, store: DailyGoals.store) private var pickups = 0
    @State private var lastScreenTimeMinutes = 180
    @State private var lastPickups = 30

    var body: some View {
        Section {
            Toggle("Screen time goal", isOn: Binding(
                get: { screenTimeMinutes > 0 },
                set: { on in
                    if on {
                        screenTimeMinutes = max(lastScreenTimeMinutes, 5)
                    } else {
                        lastScreenTimeMinutes = screenTimeMinutes
                        screenTimeMinutes = 0
                    }
                }
            ))
            if screenTimeMinutes > 0 {
                Picker("Hours", selection: Binding(
                    get: { screenTimeMinutes / 60 },
                    set: { screenTimeMinutes = max(5, $0 * 60 + screenTimeMinutes % 60) }
                )) {
                    ForEach(0...16, id: \.self) { Text("\($0) hr").tag($0) }
                }
                Picker("Minutes", selection: Binding(
                    get: { screenTimeMinutes % 60 },
                    set: { screenTimeMinutes = max(5, (screenTimeMinutes / 60) * 60 + $0) }
                )) {
                    ForEach(Array(stride(from: 0, through: 55, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                }
            }

            Toggle("Pickups goal", isOn: Binding(
                get: { pickups > 0 },
                set: { on in
                    if on {
                        pickups = max(lastPickups, 1)
                    } else {
                        lastPickups = pickups
                        pickups = 0
                    }
                }
            ))
            if pickups > 0 {
                Stepper(value: Binding(get: { pickups }, set: { pickups = max(1, $0) }), in: 1...999) {
                    HStack {
                        Text("Pickups per day")
                        Spacer()
                        TextField("Pickups", value: Binding(get: { pickups }, set: { pickups = max(1, min(999, $0)) }),
                                  format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(maxWidth: 70)
                    }
                }
            }
        } header: {
            Text("Daily goals")
        } footer: {
            Text("Goals stay on this iPhone. Today's rings turn amber at 80% of a goal and red once you go over it.")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var tracker: Tracker
    @State private var confirmClear = false
    @State private var requesting = false

    var body: some View {
        Form {
            DailyGoalsSection()
            ManualBreakSection(tracker: tracker)
            Section {
                NavigationLink("Break history") { BreakHistoryView(tracker: tracker) }
            }
            Section("Notifications") {
                Toggle("Break reminders", isOn: Binding(
                    get: { tracker.state.alerts },
                    set: { value in
                        requesting = true
                        Task {
                            await tracker.setAlerts(value)
                            requesting = false
                        }
                    }
                ))
                .disabled(requesting)
                Picker("Minimum duration", selection: Binding(
                    get: { tracker.state.minimumMinutes },
                    set: { tracker.setMinimum($0) }
                )) {
                    Text("Any duration").tag(0)
                    ForEach([1, 5, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                }
                Text("Alerts are requested when a recorded break ends. iOS notification settings and Focus can suppress them.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Open iOS settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
            Section("Privacy") {
                Text("Break history and diagnostic events stay on this device unless you choose to share the log.")
                Button("Clear local activity", role: .destructive) { confirmClear = true }
            }
            Section("About") {
                Text("Phone Time · 0.1 feasibility build")
                Text("No account. No analytics SDK. No background tracking guarantees.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Clear all activity?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear activity", role: .destructive) { tracker.clear() }
        } message: {
            Text("This deletes all recorded breaks and diagnostic events on this device.")
        }
    }
}
