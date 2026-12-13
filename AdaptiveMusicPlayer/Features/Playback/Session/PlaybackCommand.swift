import AdaptiveMusicPlayerCore
import Foundation

enum PlaybackCommand {
    case loadFile(url: URL, importerDismissalDelay: Duration)
    case loadFolder(url: URL, importerDismissalDelay: Duration)
    case loadStartupFolder
    case loadDroppedItems(urls: [URL])
    case reportFileSelectionError(String)
    case togglePlayPause
    case stop
    case seekStarted
    case seek(to: Double)
    case skipForward
    case skipBackward
    case navigatePlaylist(next: Bool)
    case selectPlaylistTrack(index: Int)
    case revealCurrentTrackInFinder
    case setVolume(Double)
}

