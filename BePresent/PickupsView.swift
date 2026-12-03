import DeviceActivity
import FamilyControls
import SwiftUI

struct PickupsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorization = AuthorizationCenter.shared.authorizationStatus
    @State private var isRequesting = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if authorization == .approved {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        if let day = Calendar.current.dateInterval(of: .day, for: timeline.date) {
                            DeviceActivityReport(.pickups, filter: DeviceActivityFilter(segment: .daily(during: day)))
                                .id(day.start)
                                .frame(height: 150)
                        }
                    }
                } else {
                    Text("Allow Screen Time access to see today’s pickups on this iPhone.")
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
