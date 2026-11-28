import SwiftUI

struct PlaybackTheme {
    let colorScheme: ColorScheme

    var backgroundGradientColors: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.08, green: 0.11, blue: 0.16),
                Color(red: 0.11, green: 0.15, blue: 0.22),
                Color(red: 0.17, green: 0.20, blue: 0.27)
            ]
        }

        return [
            Color(red: 0.92, green: 0.95, blue: 0.98),
            Color(red: 0.84, green: 0.90, blue: 0.96),
            Color(red: 0.95, green: 0.91, blue: 0.86)
        ]
    }

    var backgroundVeilColor: Color {
        colorScheme == .dark ? .black.opacity(0.08) : .white.opacity(0.18)
    }

    var primaryTextColor: Color {
        colorScheme == .dark ? .white.opacity(0.92) : .black.opacity(0.78)
    }

    var secondaryTextColor: Color {
        colorScheme == .dark ? .white.opacity(0.78) : .black.opacity(0.60)
    }

    var tertiaryTextColor: Color {
        colorScheme == .dark ? .white.opacity(0.72) : .black.opacity(0.52)
    }

    var sliderTintColor: Color {
        colorScheme == .dark ? .white.opacity(0.92) : .black.opacity(0.72)
    }

    var cardFillColor: AnyShapeStyle {
        if colorScheme == .dark {
            return AnyShapeStyle(.regularMaterial.opacity(0.78))
        }

        return AnyShapeStyle(.white.opacity(0.42))
    }

    var cardStrokeColor: Color {
        colorScheme == .dark ? .white.opacity(0.09) : .white.opacity(0.45)
    }

    var cardShadowColor: Color {
        colorScheme == .dark ? .black.opacity(0.18) : .cyan.opacity(0.10)
    }

    var auxiliaryFillColor: Color {
        colorScheme == .dark ? .white.opacity(0.08) : .white.opacity(0.20)
    }

    var auxiliaryStrokeColor: Color {
        colorScheme == .dark ? .white.opacity(0.10) : .white.opacity(0.35)
    }

    var currentTrackFillColor: Color {
        colorScheme == .dark ? .white.opacity(0.12) : .white.opacity(0.30)
    }

    var trackFillColor: Color {
        colorScheme == .dark ? .white.opacity(0.05) : .white.opacity(0.18)
    }

    var trackStrokeColor: Color {
        colorScheme == .dark ? .white.opacity(0.06) : .white.opacity(0.26)
    }

    var cardBackground: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(cardFillColor)
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(cardStrokeColor, lineWidth: 1)
            )
            .shadow(color: cardShadowColor, radius: colorScheme == .dark ? 24 : 18, y: 14)
    }

    var auxiliaryControlBackground: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(auxiliaryFillColor)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(auxiliaryStrokeColor, lineWidth: 1)
            )
    }
}

struct PlaybackBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var theme: PlaybackTheme {
        PlaybackTheme(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: theme.backgroundGradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.cyan.opacity(colorScheme == .dark ? 0.16 : 0.22))
                .blur(radius: colorScheme == .dark ? 70 : 90)
                .frame(width: 220, height: 220)
                .offset(x: -150, y: -170)

            Circle()
                .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.18))
                .blur(radius: colorScheme == .dark ? 90 : 110)
                .frame(width: 260, height: 260)
                .offset(x: 180, y: 210)

            Rectangle()
                .fill(theme.backgroundVeilColor)
        }
        .ignoresSafeArea()
    }
}
