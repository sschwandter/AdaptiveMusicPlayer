import Foundation

/// Identifies why a track or playlist load was initiated so `PlaybackPolicy`
/// can apply consistent autoplay rules from one place.
enum PlaybackLoadTrigger: Equatable, Sendable {
    case openFile
    case openFolder
    case startupFolder
    case dropItems
    case navigatePlaylist
    case selectPlaylistTrack
    case trackFinished
}

/// Central app-level playback behavior rules.
enum PlaybackPolicy {
    static func shouldAutoplay(
        for trigger: PlaybackLoadTrigger,
        hasActivePlaybackIntent: Bool
    ) -> Bool {
        switch trigger {
        case .openFile, .openFolder, .dropItems, .navigatePlaylist, .trackFinished:
            return true
        case .startupFolder:
            return false
        case .selectPlaylistTrack:
            return hasActivePlaybackIntent
        }
    }
}
