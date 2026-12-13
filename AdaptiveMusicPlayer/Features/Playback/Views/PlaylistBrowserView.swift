import SwiftUI

struct PlaylistBrowserView: View {
    private enum LayoutMetrics {
        static let cardPadding: CGFloat = 20
        static let trackSpacing: CGFloat = 8
        static let rowMinHeight: CGFloat = 56
        static let maxVisibleRowCount: Int = 5
    }

    let playlist: PlaylistBrowserPresentation
    let isPlaying: Bool
    @State private var availableHeight: CGFloat = .infinity
    let onCommand: (PlaybackCommand) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var theme: PlaybackTheme {
        PlaybackTheme(colorScheme: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Playlist", systemImage: "music.note.list")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))

                Spacer()

                if let playlistTrackPosition = playlist.positionDescription {
                    Text(playlistTrackPosition)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            let height = Self.minimumHeight(trackCount: playlist.tracks.count, available: availableHeight)
            // Allow a taller window only when there are more rows to show.
            let maximum = min(Self.rowsHeight(playlist.tracks.count), availableHeight)
            ScrollView {
                LazyVStack(spacing: LayoutMetrics.trackSpacing) {
                    ForEach(playlist.tracks) { track in
                        trackRow(track)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(minHeight: height, idealHeight: height, maxHeight: max(height, maximum))
            .background(PlaylistHeightReader { availableHeight = $0 })
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.automatic)
        }
        .padding(LayoutMetrics.cardPadding)
        .background(theme.cardBackground)
    }

    private func trackRow(_ track: PlaylistTrackRow) -> some View {
        Button(action: { onCommand(.selectPlaylistTrack(index: track.index)) }) {
            HStack(spacing: 12) {
                Text("\(track.index + 1)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(track.isCurrent ? theme.primaryTextColor : theme.secondaryTextColor)
                    .frame(width: 24, alignment: .trailing)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.callout.weight(track.isCurrent ? .semibold : .medium))
                        .lineLimit(1)

                    Text(track.subtitle)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(1)
                }

                Spacer()

                if track.isCurrent {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "music.note")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.cyan)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: LayoutMetrics.rowMinHeight)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(track.isCurrent ? theme.currentTrackFillColor : theme.trackFillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        track.isCurrent
                            ? .cyan.opacity(colorScheme == .dark ? 0.25 : 0.35)
                            : theme.trackStrokeColor,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if track.isCurrent {
                Button("Show in Finder") {
                    onCommand(.revealCurrentTrackInFinder)
                }
            }
        }
    }

    static func minimumHeight(trackCount: Int, available: CGFloat) -> CGFloat {
        let preferred = rowsHeight(min(trackCount, LayoutMetrics.maxVisibleRowCount))
        return max(LayoutMetrics.rowMinHeight, min(preferred, available))
    }

    private static func rowsHeight(_ count: Int) -> CGFloat {
        let rows = max(count, 1)
        return CGFloat(rows) * LayoutMetrics.rowMinHeight
            + CGFloat(rows - 1) * LayoutMetrics.trackSpacing
    }
}
