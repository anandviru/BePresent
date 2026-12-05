import DeviceActivity
import SwiftUI

/// Report pages drawn by the Screen Time report extension. The Apps contexts
/// live in UsagePeriod.swift.
extension DeviceActivityReport.Context {
    static let todayUsage = Self("BePresent Today Usage")
    static let history = Self("BePresent History")
}
