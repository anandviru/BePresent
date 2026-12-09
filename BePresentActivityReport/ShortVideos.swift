import SwiftUI

// MARK: - Model

/// Apps where most viewing is short, swipeable videos. iOS reports only time
/// per app, never what was watched, so the card estimates a count from it.
enum ShortVideoApps {
    /// Average time spent on one short video, including the quick skips.
    static let secondsPerVideo: TimeInterval = 25

    /// Bundle identifier to the name shown on the card.
    static let byBundleIdentifier: [String: String] = [
        "com.zhiliaoapp.musically": "TikTok",
        "com.ss.iphone.ugc.Aweme": "Douyin",
        "com.burbn.instagram": "Instagram",
        "com.google.ios.youtube": "YouTube",
        "com.toyopagroup.picaboo": "Snapchat",
        "com.facebook.Facebook": "Facebook",
    ]

    /// Used when Screen Time leaves out the bundle identifier.
    private static let names = Set(byBundleIdentifier.values.map { $0.lowercased() })

    /// The card's name for an app, or nil when it isn't a short-video app.
    static func name(bundleIdentifier: String?, displayName: String?) -> String? {
        if let bundleIdentifier, let name = byBundleIdentifier[bundleIdentifier] { return name }
        if let displayName, names.contains(displayName.lowercased()) { return displayName }
        return nil
    }
}

/// Today's time in short-video apps and the estimated videos it adds up to.
struct ShortVideoEstimate: Equatable {
    struct App: Equatable {
        let name: String
        let duration: TimeInterval
    }

    /// Largest share first.
    let apps: [App]

    init(appTime: [String: TimeInterval]) {
        apps = appTime.filter { $0.value >= 1 }
            .map { App(name: $0.key, duration: $0.value) }
            .sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.name < $1.name }
    }

    var duration: TimeInterval { apps.reduce(0) { $0 + $1.duration } }

    /// Rough count: exact under 20, then to the nearest 5, from 100 the
    /// nearest 10, so it never looks more precise than it is.
    var videos: Int {
        let raw = Int((duration / ShortVideoApps.secondsPerVideo).rounded())
        switch raw {
        case ..<20: return raw
        case ..<100: return Int((Double(raw) / 5).rounded()) * 5
        default: return Int((Double(raw) / 10).rounded()) * 10
        }
    }

    /// Up to three apps, then the rest together, for the split bar.
    var barParts: [App] {
        guard apps.count > 4 else { return apps }
        let rest = apps.dropFirst(3).reduce(0) { $0 + $1.duration }
        return Array(apps.prefix(3)) + [App(name: "Other", duration: rest)]
    }
}

// MARK: - Card

/// "About 170 short videos today", with a bar of which apps they came from.
struct ShortVideosCard: View {
    let estimate: ShortVideoEstimate

    private static let colors: [Color] = [Theme.accent, Theme.calm, Theme.accent.opacity(0.55), Theme.track]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label("Short videos", systemImage: "play.rectangle.on.rectangle.fill")
                    .font(TodayType.cardTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Estimate")
                    .font(TodayType.chartLabel.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.neutralTile, in: Capsule())
            }
            if estimate.duration >= 1 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("About \(estimate.videos.formatted())")
                        .font(.system(.largeTitle, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("watched today")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                splitBar
                legend
            } else {
                Text("None yet today")
                    .font(TodayType.value)
                    .foregroundStyle(.secondary)
            }
            Text("Based on your time in TikTok, Reels, Shorts and similar apps, at about \(Int(ShortVideoApps.secondsPerVideo)) seconds a video.")
                .font(TodayType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var splitBar: some View {
        let parts = estimate.barParts
        let total = max(estimate.duration, 1)
        return GeometryReader { proxy in
            let gaps = CGFloat(max(parts.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { index in
                    Rectangle()
                        .fill(Self.colors[index % Self.colors.count])
                        .frame(width: max(4, (proxy.size.width - gaps) * parts[index].duration / total))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private var legend: some View {
        let parts = estimate.barParts
        let layout = FlowingLegend()
        return layout {
            ForEach(parts.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    Circle()
                        .fill(Self.colors[index % Self.colors.count])
                        .frame(width: 8, height: 8)
                    Text(parts[index].name)
                        .font(TodayType.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Lays legend items in rows, wrapping when they don't fit.
private struct FlowingLegend: Layout {
    var spacing: CGFloat = 14
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += rowHeight + rowSpacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + rowSpacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
