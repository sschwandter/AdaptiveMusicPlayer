import AdaptiveMusicPlayerCore
import Foundation
import Observation

/// Equatable projection of playback menu command availability.
/// Stored separately from `AudioPlayerSessionState` so 10 Hz progress updates
/// do not invalidate SwiftUI `Commands` / AppKit menu tracking.
struct PlaybackCommandCapabilities: Equatable {
    let canTogglePlayPause: Bool
    let canStopPlayback: Bool
    let canSkipForward: Bool
    let canSkipBackward: Bool
    let canPlayNextTrack: Bool
    let canPlayPreviousTrack: Bool
    let canRevealCurrentTrackInFinder: Bool

    init(sessionState: AudioPlayerSessionState) {
        let isLoading = sessionState.isLoading
        let hasLoadedFile = sessionState.currentDisplayTitle != nil
        let canSkip = hasLoadedFile && !isLoading

        self.canTogglePlayPause = hasLoadedFile && !isLoading
        self.canStopPlayback = hasLoadedFile && !isLoading
        self.canSkipForward = canSkip
        self.canSkipBackward = canSkip
        self.canPlayNextTrack = (sessionState.playlistSession?.canMoveToNextTrack ?? false) && !isLoading
        self.canPlayPreviousTrack = (sessionState.playlistSession?.canMoveToPreviousTrack ?? false) && !isLoading
        self.canRevealCurrentTrackInFinder = sessionState.currentTrackURL != nil && hasLoadedFile
    }
}

@MainActor
@Observable
final class AudioPlayerStateStore {
    private(set) var sessionState = AudioPlayerSessionState()
    private(set) var commandCapabilities = PlaybackCommandCapabilities(
        sessionState: AudioPlayerSessionState()
    )
    private let reducer: AudioPlayerSessionReducer

    init(reducer: AudioPlayerSessionReducer = AudioPlayerSessionReducer()) {
        self.reducer = reducer
    }

    var currentTime: Double { sessionState.currentTime }
    var duration: Double { sessionState.duration }
    var statusMessage: String { sessionState.statusMessage }
    var hasError: Bool { sessionState.hasError }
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
    var playlistSession: PlaylistSession? { sessionState.playlistSession }
    var currentTrackURL: URL? { sessionState.currentTrackURL }
    var currentAudioInfo: AudioInfo? { sessionState.currentAudioInfo }

    func dispatch(_ action: AudioPlayerAction) {
        sessionState = reducer.reduce(
            state: sessionState,
            action: action
        )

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
                hasError: hasError,
                statusMessage: statusMessage,
                isPlaying: isPlaying,
                isAttemptingPlaybackStart: isAttemptingPlaybackStart
            )
        )
    }

    func contentViewState(
        sampleRateBanner: SampleRateBannerPresentation
    ) -> ContentViewState {
        ContentViewStatePresenter().present(
            input: ContentViewStatePresentationInput(
                sessionState: sessionState,
                sampleRateBanner: sampleRateBanner
            )
        )
    }
}
