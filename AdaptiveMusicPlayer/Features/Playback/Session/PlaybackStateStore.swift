import AdaptiveMusicPlayerCore
import Foundation
import Observation

enum PlaybackToggleAction {
    case play, pause, cancelStart
}

/// Shared policy for playback menus, keyboard shortcuts and window controls.
/// Stored separately from `PlaybackSessionState` so 10 Hz progress updates
/// do not invalidate SwiftUI `Commands` / AppKit menu tracking.
struct PlaybackCommandCapabilities: Equatable {
    let canTogglePlayPause: Bool
    let toggleAction: PlaybackToggleAction
    let canStopPlayback: Bool
    let canSeek: Bool
    let canAdjustVolume: Bool
    let canPlayNextTrack: Bool
    let canPlayPreviousTrack: Bool
    let canRevealCurrentTrackInFinder: Bool

    init(sessionState: PlaybackSessionState) {
        let isLoading = sessionState.isLoading
        let hasLoadedFile = sessionState.hasLoadedAudio

        self.canTogglePlayPause = hasLoadedFile && !isLoading
        self.toggleAction = sessionState.isStartingPlayback ? .cancelStart : (sessionState.isPlaying ? .pause : .play)
        self.canStopPlayback = hasLoadedFile || isLoading
        self.canSeek = hasLoadedFile && !isLoading
        self.canAdjustVolume = !isLoading
        self.canPlayNextTrack = (sessionState.activePlaylist?.canMoveToNextTrack ?? false) && !isLoading
        self.canPlayPreviousTrack = (sessionState.activePlaylist?.canMoveToPreviousTrack ?? false) && !isLoading
        self.canRevealCurrentTrackInFinder = sessionState.currentTrackURL != nil && hasLoadedFile
    }
}

/// `@Observable` owner of authoritative playback session state and derived
/// menu command capabilities.
///
/// Kept separate from `AudioPlayer` so `PlaybackController` and
/// `AudioHardwareMonitor` can dispatch state updates without retaining the
/// view model, and so `commandCapabilities` is tracked independently of
/// high-frequency `sessionState` progress updates.
@MainActor
@Observable
final class PlaybackStateStore {
    private(set) var sessionState = PlaybackSessionState()
    private(set) var commandCapabilities = PlaybackCommandCapabilities(
        sessionState: PlaybackSessionState()
    )
    private let reducer: PlaybackSessionReducer
    @ObservationIgnored private var cachedRows: [PlaylistTrackRow]?

    init(reducer: PlaybackSessionReducer = PlaybackSessionReducer()) {
        self.reducer = reducer
    }

    var currentTime: Double { sessionState.currentTime }
    var duration: Double { sessionState.duration }
    var lastError: PlaybackError? { sessionState.lastError }
    var hasError: Bool { sessionState.hasError }
    var errorMessage: String? { sessionState.errorMessage }
    var currentFileName: String? { sessionState.currentFileName }
    var currentDisplayTitle: String? { sessionState.currentDisplayTitle }
    var fileSampleRate: Double { sessionState.fileSampleRate }
    var hardwareSampleRate: Double { sessionState.hardwareSampleRate }
    var hardwareDeviceName: String { sessionState.hardwareDeviceName }
    var supportedHardwareSampleRates: [Double] { sessionState.supportedHardwareSampleRates }
    var supportedHardwareSampleRateRanges: [SampleRateRange] { sessionState.supportedHardwareSampleRateRanges }
    var isLoading: Bool { sessionState.isLoading }
    var isStartingPlayback: Bool { sessionState.isStartingPlayback }
    var isPlaying: Bool { sessionState.isPlaying }
    var isFinished: Bool { sessionState.isFinished }
    var activePlaylist: ScopedPlaylist? { sessionState.activePlaylist }
    var currentTrackURL: URL? { sessionState.currentTrackURL }
    var currentAudioInfo: AudioInfo? { sessionState.currentAudioInfo }

    func dispatch(_ action: PlaybackAction) {
        if case .trackCommitted = action { cachedRows = nil }
        reducer.apply(action, to: &sessionState)

        // Use the accepted title so stale metadata cannot replace a committed
        // title. Array copy-on-write preserves rows already handed to SwiftUI.
        if case .trackDisplayTitleLoaded(let url, _) = action, cachedRows != nil,
           let title = sessionState.displayTitlesByTrackURL[url] {
            if let index = activePlaylist?.playlist.uniqueTrackIndex(for: url) {
                if cachedRows?[index].displayTitle != title {
                    cachedRows?[index].displayTitle = title
                }
            } else {
                // A URL may appear in multiple rows in a custom playlist.
                cachedRows = nil
            }
        }

        let nextCapabilities = PlaybackCommandCapabilities(sessionState: sessionState)
        if nextCapabilities != commandCapabilities {
            commandCapabilities = nextCapabilities
        }
    }

    func sampleRatePresentation(
        isAttemptingPlaybackStart: Bool
    ) -> SampleRatePresentationOutput {
        SampleRatePresenter().build(
            from: SampleRatePresentationInput(
                fileSampleRate: fileSampleRate,
                hardwareSampleRate: hardwareSampleRate,
                hardwareDeviceName: hardwareDeviceName,
                supportedHardwareSampleRates: supportedHardwareSampleRates,
                supportedHardwareSampleRateRanges: supportedHardwareSampleRateRanges,
                errorMessage: errorMessage,
                isPlaying: isPlaying,
                isAttemptingPlaybackStart: isAttemptingPlaybackStart
            )
        )
    }

    func contentViewState(
        sampleRateBanner: SampleRateBannerPresentation
    ) -> ContentViewState {
        let viewState = ContentViewStatePresenter().present(
            input: ContentViewStatePresentationInput(
                sessionState: sessionState,
                sampleRateBanner: sampleRateBanner
            ),
            cachedRows: cachedRows
        )
        cachedRows = viewState.playlist.tracks
        return viewState
    }
}
