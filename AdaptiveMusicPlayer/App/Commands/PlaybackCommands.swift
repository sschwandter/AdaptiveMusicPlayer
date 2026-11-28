import AdaptiveMusicPlayerCore
import SwiftUI

/// Menu commands for file opening and playback control.
///
/// File pickers require the player window and therefore use `@FocusedValue`.
/// Playback commands read `player.commandCapabilities` (which updates only when
/// command availability changes, never on 10 Hz progress ticks) so controls stay
/// active even when the window is closed while audio keeps playing.
struct PlaybackCommands: Commands {
    let player: AudioPlayer
    @FocusedValue(\.playbackCommandActions) private var windowActions

    var body: some Commands {
        let capabilities = player.commandCapabilities

        CommandGroup(after: .newItem) {
            Button("Open Audio File...") {
                windowActions?.openFilePicker()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(windowActions == nil)

            Button("Open Folder...") {
                windowActions?.openFolderPicker()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(windowActions == nil)

            Divider()

            Button("Show in Finder") {
                player.send(.revealCurrentTrackInFinder)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!capabilities.canRevealCurrentTrackInFinder)
        }

        CommandMenu("Playback") {
            Button("Play/Pause") {
                guard player.commandCapabilities.canTogglePlayPause else { return }
                player.send(.togglePlayPause)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!capabilities.canTogglePlayPause)

            Button("Stop") {
                guard player.commandCapabilities.canStopPlayback else { return }
                player.send(.stop)
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!capabilities.canStopPlayback)

            Divider()

            Button("Skip Backward") {
                guard player.commandCapabilities.canSkipBackward else { return }
                player.send(.skipBackward)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .disabled(!capabilities.canSkipBackward)

            Button("Skip Forward") {
                guard player.commandCapabilities.canSkipForward else { return }
                player.send(.skipForward)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .disabled(!capabilities.canSkipForward)

            Divider()

            Button("Previous Track") {
                guard player.commandCapabilities.canPlayPreviousTrack else { return }
                player.send(.navigatePlaylist(next: false, autoplay: true))
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(!capabilities.canPlayPreviousTrack)

            Button("Next Track") {
                guard player.commandCapabilities.canPlayNextTrack else { return }
                player.send(.navigatePlaylist(next: true, autoplay: true))
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(!capabilities.canPlayNextTrack)
        }
    }
}
