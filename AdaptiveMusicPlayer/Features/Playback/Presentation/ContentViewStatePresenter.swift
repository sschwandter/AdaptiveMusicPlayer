import AdaptiveMusicPlayerCore
import Foundation

struct ContentViewStatePresentationInput {
    let sessionState: PlaybackSessionState
    let sampleRateBanner: SampleRateBannerPresentation
}

@MainActor
struct ContentViewStatePresenter {
    func present(
        input: ContentViewStatePresentationInput,
        cachedRows: [PlaylistTrackRow]? = nil
    ) -> ContentViewState {
        let playlistTrackPosition = input.sessionState.activePlaylist?.positionDescription
        let playlistTracks = cachedRows ?? playlistTracks(
            activePlaylist: input.sessionState.activePlaylist,
            displayTitlesByTrackURL: input.sessionState.displayTitlesByTrackURL
        )
        let hasPlaylist = input.sessionState.activePlaylist?.trackCount ?? 0 > 1
        let canPlayPreviousTrack = input.sessionState.activePlaylist?.canMoveToPreviousTrack ?? false
        let canPlayNextTrack = input.sessionState.activePlaylist?.canMoveToNextTrack ?? false
        let isLoading = input.sessionState.isLoading
        let isPlaying = input.sessionState.isPlaying
        let currentTrackTitle = input.sessionState.currentDisplayTitle
        let duration = input.sessionState.duration
        let isSeeking = input.sessionState.isSeeking
        let hasLoadedFile = currentTrackTitle != nil

        let transport = TransportControlsPresentation(
            canPlayPreviousTrack: canPlayPreviousTrack && !isLoading,
            canPlayPause: hasLoadedFile && !isLoading,
            canSkip: hasLoadedFile && !isLoading,
            canPlayNextTrack: canPlayNextTrack && !isLoading,
            canStop: hasLoadedFile && !isLoading,
            canAdjustVolume: !isLoading,
            playPauseSymbolName: isPlaying ? "pause.fill" : "play.fill",
            playPauseHelp: isPlaying ? "Pause (Space)" : "Play (Space)"
        )
        let playlist = PlaylistBrowserPresentation(
            isVisible: hasPlaylist && hasLoadedFile,
            positionDescription: playlistTrackPosition,
            tracks: playlistTracks
        )

        return ContentViewState(
            currentTrackTitle: currentTrackTitle,
            playlistTrackPosition: playlistTrackPosition,
            duration: duration,
            currentTime: input.sessionState.currentTime,
            isSeeking: isSeeking,
            isLoading: isLoading,
            isPlaying: isPlaying,
            hasLoadedFile: hasLoadedFile,
            sliderIsEnabled: hasLoadedFile && !isLoading,
            sliderOpacity: hasLoadedFile ? (isLoading ? 0.7 : 1.0) : 0.45,
            sampleRateBanner: input.sampleRateBanner,
            transport: transport,
            playlist: playlist
        )
    }

    private func playlistTracks(
        activePlaylist: ScopedPlaylist?,
        displayTitlesByTrackURL: [URL: String]
    ) -> [PlaylistTrackRow] {
        guard let activePlaylist else { return [] }

        return activePlaylist.playlist.tracks.enumerated().map { index, url in
            PlaylistTrackRow(
                url: url,
                index: index,
                isCurrent: index == activePlaylist.currentIndex,
                displayTitle: displayTitlesByTrackURL[url] ?? url.lastPathComponent
            )
        }
    }
}
