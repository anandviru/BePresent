# Phone Time

Less screen. More life.

Native SwiftUI iPhone app — feasibility milestone 0.1.

## Scope
Phone Time (formerly BePresent; the code and bundle ID keep that name) aims to encourage time away from the phone. The experimental mode records UIKit protected-data availability events only when delivered to the app. These events are not reliable system-wide pickup or lock/unlock telemetry. iOS may suspend or terminate the app and omit events; a physical pickup is not an unlock. Observed intervals are not proof of continuous device inactivity. Manual breaks are an explicit fallback and are labeled separately.

## Build
The project uses XcodeGen and iOS 17+. On macOS, run `brew install xcodegen`, `xcodegen generate`, then open BePresent.xcodeproj. CI compiles an unsigned device build on every pull request. Every merge into `main` also signs the app and uploads it to TestFlight for internal testing; see [docs/testflight-setup.md](docs/testflight-setup.md) for the one-time secrets setup. Building needs Xcode 26.4 or later.

## Testing
Open Diagnostics, allow notifications, lock and unlock the device with BePresent open, then repeat after returning to the Home Screen, waiting 1 and 10 minutes, using other apps, and force-quitting. Compare events with a written timestamp log. Missing events are expected. A manual break is independent of the experimental mode. No private APIs, background-mode abuse, or server.

## Privacy
All session data and diagnostic events are stored locally. Clear them in Settings. No analytics SDK or account required.
