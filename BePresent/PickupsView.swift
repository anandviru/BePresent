import DeviceActivity
import FamilyControls
import SwiftUI

@MainActor
struct PickupsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var authorizationCenter = AuthorizationCenter.shared
    @StateObject private var access = PickupScreenTimeAccess.shared
    @ScaledMetric(relativeTo: .body) private var dailyReportHeight = 430.0
    @ScaledMetric(relativeTo: .body) private var hourlyReportHeight = 310.0
    @ScaledMetric(relativeTo: .body) private var calendarReportHeight = 365.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if access.isAuthorized {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        let period = PickupReportingPeriod(now: timeline.date)
                        if let recent = period.recent, let week = period.completedWeek, let month = period.month {
                            VStack(spacing: 0) {
                                report(.pickups, segment: .daily(during: recent), height: dailyReportHeight)
                                report(.pickupHours, segment: .hourly(during: week), height: hourlyReportHeight)
                                report(.pickupCalendar, segment: .daily(during: month), height: calendarReportHeight)
                            }
                            .id(period.today)
                        }
                    }
                } else if access.isRequesting || access.shouldRestore {
                    ProgressView("Checking Screen Time access…")
                } else {
                    Text("Allow Screen Time access to see pickup history on this iPhone.")
                    Button("Allow Screen Time Access") { access.requestAccess() }
                        .buttonStyle(.borderedProminent)
                    if let errorMessage = access.errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Pickups")
        .task { access.restoreIfNeeded() }
        .onChange(of: authorizationCenter.authorizationStatus, initial: true) { _, status in
            access.record(status)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { access.restoreIfNeeded() }
        }
    }

    private func report(
        _ context: DeviceActivityReport.Context,
        segment: DeviceActivityFilter.SegmentInterval,
        height: CGFloat
    ) -> some View {
        DeviceActivityReport(context, filter: DeviceActivityFilter(segment: segment))
            .allowsHitTesting(false)
            .frame(height: height)
            .overlay {
                // Keep swipes on the app's scroll view, including over the remote report.
                Color.clear
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
    }
}

@MainActor
private final class PickupScreenTimeAccess: ObservableObject {
    static let shared = PickupScreenTimeAccess()

    @Published private(set) var isAuthorized = false
    @Published private(set) var isRequesting = false
    @Published private(set) var errorMessage: String?

    private let center = AuthorizationCenter.shared
    private let defaults = UserDefaults.standard
    private let approvalKey = "pickups.screenTimePreviouslyApproved"
    private var triedRestoring = false

    var shouldRestore: Bool {
        !triedRestoring && defaults.bool(forKey: approvalKey) && center.authorizationStatus == .notDetermined
    }

    private init() {
        record(center.authorizationStatus)
    }

    func record(_ status: AuthorizationStatus) {
        let approved: Bool
        if #available(iOS 26.4, *) {
            approved = status == .approved || status == .approvedWithDataAccess
        } else {
            approved = status == .approved
        }
        isAuthorized = approved
        if approved || status == .denied {
            defaults.set(approved, forKey: approvalKey)
        }
    }

    func restoreIfNeeded() {
        record(center.authorizationStatus)
        guard shouldRestore else { return }
        requestAccess()
    }

    func requestAccess() {
        guard !isRequesting && !isAuthorized else { return }
        isRequesting = true
        triedRestoring = true
        errorMessage = nil
        Task {
            defer {
                record(center.authorizationStatus)
                isRequesting = false
            }
            do {
                try await center.requestAuthorization(for: .individual)
            } catch {
                errorMessage = "Screen Time access couldn’t be enabled. Check your Screen Time settings and try again."
            }
        }
    }
}
