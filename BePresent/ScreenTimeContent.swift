import DeviceActivity
import FamilyControls
import SwiftUI

@MainActor
struct ScreenTimeContent<Header: View, Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var authorizationCenter = AuthorizationCenter.shared
    @StateObject private var access = ScreenTimeAccess.shared
    private let header: () -> Header
    private let content: () -> Content
    private let promptPadding: CGFloat

    /// `header` is shown above the access prompt and the progress indicator,
    /// which get `promptPadding` on each side.
    init(promptPadding: CGFloat = 0,
         @ViewBuilder header: @escaping () -> Header,
         @ViewBuilder content: @escaping () -> Content) {
        self.promptPadding = promptPadding
        self.header = header
        self.content = content
    }

    var body: some View {
        Group {
            if access.isAuthorized {
                content()
            } else if access.isRequesting || access.shouldRestore {
                VStack(alignment: .leading, spacing: 16) {
                    header()
                    ProgressView("Checking Screen Time access…")
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, promptPadding)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    header()
                    Text("Allow Screen Time access to see activity on this iPhone.")
                    Button("Allow Screen Time Access") { access.requestAccess() }
                        .buttonStyle(.borderedProminent)
                    if let errorMessage = access.errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, promptPadding)
            }
        }
        .task { access.restoreIfNeeded() }
        .onChange(of: authorizationCenter.authorizationStatus, initial: true) { _, status in
            access.record(status)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { access.restoreIfNeeded() }
        }
    }
}

extension ScreenTimeContent where Header == EmptyView {
    init(@ViewBuilder content: @escaping () -> Content) {
        self.init(header: { EmptyView() }, content: content)
    }
}

struct ScreenTimeReport: View {
    let context: DeviceActivityReport.Context
    let segment: DeviceActivityFilter.SegmentInterval
    let height: CGFloat

    var body: some View {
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
private final class ScreenTimeAccess: ObservableObject {
    static let shared = ScreenTimeAccess()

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
