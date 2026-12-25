import SwiftUI

/// Dark minimalist Raycast × Braun instrument palette and shared styling primitives.
enum EmberTheme {
    static let background = Color(red: 0x12 / 255.0, green: 0x12 / 255.0, blue: 0x14 / 255.0)
    static let card = Color(red: 0x19 / 255.0, green: 0x19 / 255.0, blue: 0x1D / 255.0)
    static let cardElevated = Color(red: 0x22 / 255.0, green: 0x22 / 255.0, blue: 0x27 / 255.0)
    static let hairline = Color.white.opacity(0.08)
    static let hairlineStrong = Color.white.opacity(0.16)

    static let textPrimary = Color(red: 0xF3 / 255.0, green: 0xF3 / 255.0, blue: 0xF6 / 255.0)
    static let textSecondary = Color(red: 0x8E / 255.0, green: 0x8E / 255.0, blue: 0x98 / 255.0)
    static let textMuted = Color(red: 0x62 / 255.0, green: 0x62 / 255.0, blue: 0x6B / 255.0)

    static let emberOrange = Color(red: 0xFF / 255.0, green: 0x6B / 255.0, blue: 0x2B / 255.0)
    static let emberMid = Color(red: 0xFF / 255.0, green: 0x8C / 255.0, blue: 0x3B / 255.0)
    static let emberAmber = Color(red: 0xFF / 255.0, green: 0xB3 / 255.0, blue: 0x47 / 255.0)

    static let emberGradient = LinearGradient(
        colors: [emberOrange, emberAmber],
        startPoint: .leading,
        endPoint: .trailing
    )

    static func cardStyle<V: View>(_ content: V, padding: CGFloat = 10, cornerRadius: CGFloat = 9) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(card.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 1)
            )
    }
}

extension View {
    func emberCard(padding: CGFloat = 10, cornerRadius: CGFloat = 9) -> some View {
        EmberTheme.cardStyle(self, padding: padding, cornerRadius: cornerRadius)
    }
}
