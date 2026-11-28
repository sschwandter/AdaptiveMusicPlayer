import AdaptiveMusicPlayerCore
import SwiftUI

struct PlayerHeaderCardView: View {
    let viewState: ContentViewState
    let onOpenFile: () -> Void
    let onOpenFolder: () -> Void
    let onCommand: (AudioPlayerCommand) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var sliderPosition: Double = 0

    private var theme: PlaybackTheme {
        PlaybackTheme(colorScheme: colorScheme)
    }

    private var displayedTime: Double {
        viewState.isSeeking ? sliderPosition : viewState.currentTime
    }

    private var sliderUpperBound: Double {
        viewState.duration > 0 ? viewState.duration : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Adaptive Music Player")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(1.2)

                    VStack(alignment: .leading, spacing: 12) {
                        Group {
                            if let currentTrackTitle = viewState.currentTrackTitle {
                                Text(currentTrackTitle)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .contextMenu {
                                        Button("Show in Finder") {
                                            onCommand(.revealCurrentTrackInFinder)
                                        }
                                    }
                            } else {
                                Text("Choose an audio file or folder to begin")
                                    .foregroundStyle(theme.secondaryTextColor)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity, alignment: .leading)

                        SampleRateBannerView(
                            banner: viewState.sampleRateBanner,
                            isLoading: viewState.isLoading
                        )

                        GlassEffectContainer {
                            HStack(spacing: 8) {
                                libraryButton(
                                    systemImage: "waveform.badge.plus",
                                    action: onOpenFile,
                                    help: !viewState.hasLoadedFile
                                        ? "Open Audio File (⌘O)"
                                        : "Choose Another Audio File (⌘O)"
                                )

                                libraryButton(
                                    systemImage: "folder.badge.plus",
                                    action: onOpenFolder,
                                    help: "Open Folder (⇧⌘O)"
                                )
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        if let playlistTrackPosition = viewState.playlistTrackPosition {
                            Label("Track \(playlistTrackPosition)", systemImage: "music.note.list")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                    }
                }

                Spacer()
            }

            VStack(spacing: 10) {
                Slider(value: $sliderPosition, in: 0...sliderUpperBound) { isEditing in
                    if isEditing {
                        onCommand(.seekStarted)
                    } else {
                        onCommand(.seek(to: sliderPosition))
                    }
                }
                .tint(.white.opacity(0.95))
                .onChange(of: viewState.currentTime) { _, newValue in
                    if !viewState.isSeeking {
                        sliderPosition = newValue
                    }
                }
                .onChange(of: viewState.isSeeking) { _, isSeeking in
                    if !isSeeking {
                        sliderPosition = viewState.currentTime
                    }
                }

                HStack {
                    Label(TimeFormatter.format(displayedTime), systemImage: "clock")
                        .contentTransition(.numericText())
                    Spacer()
                    HStack(spacing: 10) {
                        Text(TimeFormatter.formatRemaining(currentTime: displayedTime, duration: viewState.duration))
                            .foregroundStyle(theme.secondaryTextColor)
                            .contentTransition(.numericText())
                        Text(TimeFormatter.format(viewState.duration))
                            .contentTransition(.numericText())
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.tertiaryTextColor)
                .monospacedDigit()
            }
            .disabled(!viewState.sliderIsEnabled)
            .opacity(viewState.sliderOpacity)
        }
        .padding(22)
        .background(theme.cardBackground)
        // A reopened window binds to in-flight playback; seed the slider from
        // session state because `onChange(of: currentTime)` only fires on
        // changes, which never come while playback is paused or stopped.
        .onAppear {
            sliderPosition = viewState.currentTime
        }
    }

    private func libraryButton(systemImage: String, action: @escaping () -> Void, help: String) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.glass)
        .help(help)
    }
}
