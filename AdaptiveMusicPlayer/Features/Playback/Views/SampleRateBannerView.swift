import SwiftUI

struct SampleRateBannerView: View {
    let banner: SampleRateBannerPresentation
    let isLoading: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var theme: PlaybackTheme {
        PlaybackTheme(colorScheme: colorScheme)
    }

    var body: some View {
        let foregroundColor = foregroundColor(for: banner.style)

        HStack(spacing: 12) {
            Image(systemName: banner.iconName)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.caption.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(0.8)

                if let detail = banner.detail {
                    Text(detail)
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(banner.style == .error ? 2 : nil)
                }
            }

            Spacer()

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(foregroundColor)
            }
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(fillColor(for: banner.style))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(borderColor(for: banner.style), lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .help(banner.helpText)
    }

    private func foregroundColor(for style: SampleRateBannerPresentation.Style) -> Color {
        switch style {
        case .matched:
            return colorScheme == .dark ? Color(red: 0.82, green: 1.0, blue: 0.88) : Color(red: 0.07, green: 0.40, blue: 0.18)
        case .switching, .resampling:
            return colorScheme == .dark ? Color(red: 1.0, green: 0.93, blue: 0.70) : Color(red: 0.56, green: 0.34, blue: 0.00)
        case .unsupported, .error:
            return colorScheme == .dark ? Color(red: 1.0, green: 0.86, blue: 0.86) : Color(red: 0.62, green: 0.07, blue: 0.10)
        case .idle:
            return theme.primaryTextColor
        }
    }

    private func borderColor(for style: SampleRateBannerPresentation.Style) -> Color {
        switch style {
        case .matched:
            return colorScheme == .dark ? .green.opacity(0.55) : .green.opacity(0.35)
        case .switching, .resampling:
            return colorScheme == .dark ? .orange.opacity(0.60) : .orange.opacity(0.42)
        case .unsupported, .error:
            return colorScheme == .dark ? .red.opacity(0.70) : .red.opacity(0.42)
        case .idle:
            return colorScheme == .dark ? .white.opacity(0.12) : .black.opacity(0.10)
        }
    }

    private func fillColor(for style: SampleRateBannerPresentation.Style) -> Color {
        switch style {
        case .matched:
            return colorScheme == .dark ? .green.opacity(0.18) : .green.opacity(0.12)
        case .switching, .resampling:
            return colorScheme == .dark ? .orange.opacity(0.20) : .orange.opacity(0.13)
        case .unsupported, .error:
            return colorScheme == .dark ? .red.opacity(0.24) : .red.opacity(0.14)
        case .idle:
            return colorScheme == .dark ? .white.opacity(0.07) : .white.opacity(0.24)
        }
    }
}
