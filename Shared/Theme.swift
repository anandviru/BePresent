import SwiftUI
import UIKit

/// Sage & Ivory palette shared by the app and the Screen Time report extension.
enum Theme {
    /// Warm ivory page background.
    static let page = dynamic(light: 0xF7F5EF, dark: 0x0F1714)
    /// White content cards.
    static let card = dynamic(light: 0xFFFFFF, dark: 0x18221E)
    /// Pale sage summary cards.
    static let summary = dynamic(light: 0xE5EFE6, dark: 0x1E3128)
    /// Near-black forest text.
    static let text = dynamic(light: 0x172923, dark: 0xE9F0EA)
    /// Muted forest text for captions.
    static let secondaryText = dynamic(light: 0x5B6B64, dark: 0xA3B3AB)
    /// Deep forest-green accent.
    static let accent = dynamic(light: 0x215843, dark: 0x7CC29E)
    /// Usage shading for hour tiles; applied with opacity by intensity.
    static let sage = dynamic(light: 0x8DB894, dark: 0x5E9A72)
    /// Neutral fill for hours that have not happened yet.
    static let neutralTile = dynamic(light: 0xF2F0EA, dark: 0x202925)
    /// Subtle card outline and row dividers.
    static let hairline = dynamic(light: 0xE6E3DA, dark: 0x2A3631)

    static let pagePadding: CGFloat = 16
    static let cardRadius: CGFloat = 20

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Monk mark beside the serif "Be Present" wordmark.
struct BrandHeader: View {
    @ScaledMetric(relativeTo: .largeTitle) private var markSize = 52.0

    var body: some View {
        HStack(spacing: 12) {
            Image("MonkMark")
                .resizable()
                .interpolation(.high)
                .frame(width: markSize, height: markSize)
                .clipShape(RoundedRectangle(cornerRadius: markSize * 0.23, style: .continuous))
                .accessibilityHidden(true)
            Text("Be Present")
                .font(.system(.largeTitle, design: .serif, weight: .bold))
                .foregroundStyle(Theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// White rounded content card used on the Today page.
struct ContentCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        }
    }
}

/// Card title in the page's serif style.
struct CardTitle: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(.title2, design: .serif, weight: .bold))
            .foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
    }
}
