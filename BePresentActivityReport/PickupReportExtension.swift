import DeviceActivity
import SwiftUI

@main
struct PickupReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        DailyPickupReport { total in
            PickupReportView(total: total)
        }
    }
}

struct DailyPickupReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .pickups
    let content: (Int?) -> PickupReportView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> Int? {
        var total = 0
        var hasActivitySegment = false

        for await device in data {
            for await segment in device.activitySegments {
                hasActivitySegment = true
                total += segment.totalPickupsWithoutApplicationActivity
                for await category in segment.categories {
                    for await application in category.applications {
                        total += application.numberOfPickups
                    }
                }
            }
        }

        return hasActivitySegment ? total : nil
    }
}

struct PickupReportView: View {
    let total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Today’s pickups")
                .font(.headline)
            if let total {
                Text(total.formatted())
                    .font(.largeTitle.bold().monospacedDigit())
                Text("Reported by Screen Time")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("No Screen Time data is available yet.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}
