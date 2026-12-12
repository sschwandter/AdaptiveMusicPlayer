import AdaptiveMusicPlayerCore
import SwiftUI

/// Menu commands for file opening and playback control.
///
/// File pickers require the player window and therefore use `@FocusedValue`.
/// Playback commands read `player.commandCapabilities` (which updates only when
/// availability or the toggle action changes, never on 10 Hz progress ticks) so controls stay
/// active even when the window is closed while audio keeps playing.
struct PlaybackCommands: Commands {
    let player: AudioPlayer
    @FocusedValue(\.windowFilePickerActions) private var filePickerActions

    var body: some Commands {
        let capabilities = player.commandCapabilities

        CommandGroup(after: .newItem) {
            Button("Open Audio File...") {
                filePickerActions?.openFilePicker()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(filePickerActions == nil)

            Button("Open Folder...") {
                filePickerActions?.openFolderPicker()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(filePickerActions == nil)

            Divider()

            Button("Show in Finder") {
                player.send(.revealCurrentTrackInFinder)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!capabilities.canRevealCurrentTrackInFinder)
        }

        CommandMenu("Playback") {
            Button(capabilities.toggleAction.title) {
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
                guard player.commandCapabilities.canSeek else { return }
                player.send(.skipBackward)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .disabled(!capabilities.canSeek)

            Button("Skip Forward") {
                guard player.commandCapabilities.canSeek else { return }
                player.send(.skipForward)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .disabled(!capabilities.canSeek)

            Divider()

            Button("Previous Track") {
                guard player.commandCapabilities.canPlayPreviousTrack else { return }
                player.send(.navigatePlaylist(next: false))
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(!capabilities.canPlayPreviousTrack)

            Button("Next Track") {
                guard player.commandCapabilities.canPlayNextTrack else { return }
                player.send(.navigatePlaylist(next: true))
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(!capabilities.canPlayNextTrack)
        }
    }
}
