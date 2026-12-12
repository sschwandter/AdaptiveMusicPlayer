import SwiftUI

struct TransportControlsView: View {
    let transport: TransportControlsPresentation
    @Binding var volume: Double
    let onCommand: (PlaybackCommand) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var theme: PlaybackTheme {
        PlaybackTheme(colorScheme: colorScheme)
    }

    var body: some View {
        HStack(spacing: 16) {
            GlassEffectContainer {
                HStack(spacing: 12) {
                    Button(action: { onCommand(.navigatePlaylist(next: false)) }) {
                        Image(systemName: "backward.end.fill")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .help("Previous Track (⌘←)")
                    .disabled(!transport.canPlayPreviousTrack)

                    Button(action: { onCommand(.skipBackward) }) {
                        Image(systemName: "gobackward.10")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .help("Skip Backward 10s")
                    .disabled(!transport.canSkip)

                    Button(action: { onCommand(.togglePlayPause) }) {
                        Image(systemName: transport.toggleAction.symbolName)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityLabel(transport.toggleAction.title)
                    .help(transport.playPauseHelp)
                    .disabled(!transport.canPlayPause)

                    Button(action: { onCommand(.skipForward) }) {
                        Image(systemName: "goforward.10")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .help("Skip Forward 10s")
                    .disabled(!transport.canSkip)

                    Button(action: { onCommand(.navigatePlaylist(next: true)) }) {
                        Image(systemName: "forward.end.fill")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .help("Next Track (⌘→)")
                    .disabled(!transport.canPlayNextTrack)

                    Button(action: { onCommand(.stop) }) {
                        Image(systemName: "stop.fill")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .help("Stop")
                    .disabled(!transport.canStop)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 16)
                Slider(value: $volume, in: 0...1)
                    .tint(theme.sliderTintColor)
                    .disabled(!transport.canAdjustVolume)
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 16)
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(theme.auxiliaryControlBackground)
        }
    }
}
