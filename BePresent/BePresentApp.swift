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

private let sage = Color(red: 0.33, green: 0.55, blue: 0.42)

struct RootView: View {
    @ObservedObject var tracker: Tracker

    var body: some View {
        TabView {
            NavigationStack { TodayView(tracker: tracker) }
                .tabItem { Label("Today", systemImage: "leaf") }
            NavigationStack { HistoryView(tracker: tracker) }
                .tabItem { Label("History", systemImage: "chart.bar.xaxis") }
            NavigationStack { PickupsView() }
                .tabItem { Label("Pickups", systemImage: "iphone") }
            NavigationStack { DiagnosticsView(tracker: tracker) }
                .tabItem { Label("Diagnostics", systemImage: "waveform.path") }
            NavigationStack { SettingsView(tracker: tracker) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(sage)
    }
}

struct TodayView: View {
    @ObservedObject var tracker: Tracker
    private var manualToday: [BreakSession] {
        tracker.state.sessions.filter {
            $0.source == .manual && Calendar.current.isDateInToday($0.end)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Less screen.\nMore life.")
                        .font(.largeTitle.weight(.semibold))
                    Text("Make a little room for what matters.")
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 16) {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(sage)
                        .accessibilityHidden(true)
                    if let start = tracker.state.manualStart {
                        Text("Manual break in progress").font(.subheadline)
                        Text(start, style: .timer)
                            .font(.system(.largeTitle, design: .rounded).weight(.light))
                            .monospacedDigit()
                        Button("End break") { tracker.finishManual() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text("Last recorded manual break").font(.subheadline)
                        Text(tracker.state.sessions.first(where: { $0.source == .manual }).map { durationText($0.seconds) } ?? "—")
                            .font(.system(size: 52, weight: .light, design: .rounded))
                            .minimumScaleFactor(0.5)
                        Button("Start a break") { tracker.startManual() }
                            .buttonStyle(.borderedProminent)
                    }
                    Text("Manual breaks are self-reported, not measured screen inactivity.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(sage.opacity(0.14), in: RoundedRectangle(cornerRadius: 28))
                Text("Today's manual breaks").font(.headline)
                HStack(alignment: .top, spacing: 12) {
                    metric("Recorded time", durationText(manualToday.reduce(0) { $0 + $1.seconds }))
                    metric("Breaks ended", "\(manualToday.count)")
                }
                Text("Totals include complete manual breaks ending today.")
                    .font(.caption).foregroundStyle(.secondary)
                Label("Automatic tracking is experimental. See Diagnostics for observed events.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .navigationTitle("BePresent")
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct HistoryView: View {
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
        .navigationTitle("History")
    }
}

struct DiagnosticsView: View {
    @ObservedObject var tracker: Tracker

    var body: some View {
        List {
            Section {
                Text("This build logs protected-data availability and app lifecycle callbacks when iOS delivers them. It does not detect physical pickups or guarantee lock/unlock coverage. Missing events are expected when the app is suspended or terminated.")
                    .font(.subheadline)
                Button("Log test marker") { tracker.event("User test marker") }
                ShareLink(item: tracker.state.events.reversed().map { "\($0.date.ISO8601Format()) | \($0.label)" }.joined(separator: "\n")) {
                    Label("Share event log", systemImage: "square.and.arrow.up")
                }
                .disabled(tracker.state.events.isEmpty)
            } header: {
                Text("Feasibility test")
            }
            Section("Latest events") {
                ForEach(tracker.state.events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(event.label)
                        Text(event.date.formatted(.iso8601))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
    }
}

struct SettingsView: View {
    @ObservedObject var tracker: Tracker
    @State private var confirmClear = false
    @State private var requesting = false

    var body: some View {
        Form {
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
                Text("BePresent · 0.1 feasibility build")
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
