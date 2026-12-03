import DeviceActivity
import FamilyControls
import SwiftUI

struct PickupsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var dailyReportHeight = 760.0
    @ScaledMetric(relativeTo: .body) private var hourlyReportHeight = 285.0
    @State private var authorization = AuthorizationCenter.shared.authorizationStatus
    @State private var isRequesting = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if authorization == .approved {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        let period = PickupReportingPeriod(now: timeline.date)
                        if let month = period.month, let week = period.week {
                            DeviceActivityReport(.pickups, filter: DeviceActivityFilter(segment: .daily(during: month)))
                                .id(month.start)
                                .frame(height: dailyReportHeight)

                            DeviceActivityReport(.pickupHours, filter: DeviceActivityFilter(segment: .hourly(during: week)))
                                .frame(height: hourlyReportHeight)
                        }
                    }
                } else {
                    Text("Allow Screen Time access to see pickup history on this iPhone.")
                    Button("Allow Screen Time Access") {
                        Task { await requestAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRequesting)
                    if let errorMessage {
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
        .onAppear { refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshAuthorization() }
        }
    }

    private func refreshAuthorization() {
        authorization = AuthorizationCenter.shared.authorizationStatus
    }

    private func requestAccess() async {
        isRequesting = true
        errorMessage = nil
        defer {
            isRequesting = false
            refreshAuthorization()
        }
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        } catch {
            errorMessage = "Screen Time access couldn’t be enabled. Check your Screen Time settings and try again."
        }
    }
}
