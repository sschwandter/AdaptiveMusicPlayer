import AdaptiveMusicPlayerCore
import Foundation

enum PlaybackLoadPhase {
    case scanningFolder
    case loadingTrack(ScopedPlaylist)
}

enum PlaybackAction {
    case loadStarted(preservedAudioInfo: AudioInfo?, phase: PlaybackLoadPhase)
    case loadPhaseUpdated(PlaybackLoadPhase)
    case trackCommitted(
        playlist: ScopedPlaylist,
        url: URL,
        audioInfo: AudioInfo,
        hardwareInfo: AudioDeviceInfo?
    )
    case playbackStarting
    case playbackStarted(audioInfo: AudioInfo, hardwareInfo: AudioDeviceInfo?)
    case playbackPaused(AudioInfo)
    case playbackStopped(preservedAudioInfo: AudioInfo?)
    case playbackFinished(AudioInfo?)
    case progressChanged(Double)
    case volumeChanged(Double)
    case seekStarted
    case seekFinished(Double)
    case hardwareInfoChanged(AudioDeviceInfo?)
    case statusPresented(PlayerStatusPresentationOutput)
    case commandIgnored(PlaybackError)
}

struct PlaybackSessionReducer {
    func reduce(
        state: PlaybackSessionState,
        action: PlaybackAction
    ) -> PlaybackSessionState {
        var nextState = state

        switch action {
        case .loadStarted(let preservedAudioInfo, let phase):
            nextState.playback = loadingPlaybackState(
                preservedAudioInfo: preservedAudioInfo,
                currentPlayback: state.playback
            )
            nextState.currentTime = 0
            nextState.isSeeking = false
            applyLoadingPhase(phase, to: &nextState)

        case .loadPhaseUpdated(let phase):
            applyLoadingPhase(phase, to: &nextState)

        case .trackCommitted(let scopedPlaylist, let url, let audioInfo, let hardwareInfo):
            nextState.activePlaylist = scopedPlaylist
            nextState.pruneDisplayTitles(keeping: scopedPlaylist.playlist.tracks)
            nextState.playback = .ready(audioInfo)
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.recordLoadedTrack(audioInfo, for: url)
            applyHardwareInfo(hardwareInfo, to: &nextState)

        case .playbackStarting:
            nextState.activity = .startingPlayback
            // Clear stale errors when playback is started or retried.
            if nextState.status.kind == .error {
                nextState.status = StatusPresentationState()
            }

        case .playbackStarted(let audioInfo, let hardwareInfo):
            nextState.playback = .playing(audioInfo)
            nextState.activity = .idle
            applyHardwareInfo(hardwareInfo, to: &nextState)

        case .playbackPaused(let audioInfo):
            nextState.playback = .paused(audioInfo)
            nextState.activity = .idle
            nextState.status = StatusPresentationState(
                kind: .info,
                message: "Paused"
            )

        case .playbackStopped(let preservedAudioInfo):
            nextState.playback = stoppedPlaybackState(
                preservedAudioInfo: preservedAudioInfo,
                currentPlayback: state.playback
            )
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.activity = .idle
            nextState.status = StatusPresentationState(
                kind: .info,
                message: "Stopped"
            )

        case .playbackFinished(let audioInfo):
            if let audioInfo {
                nextState.playback = .finished(audioInfo)
            }
            nextState.currentTime = nextState.duration
            nextState.isSeeking = false
            nextState.activity = .idle
            nextState.status = StatusPresentationState(
                kind: .info,
                message: "Playback finished"
            )

        case .progressChanged(let currentTime):
            if !state.isSeeking {
                nextState.currentTime = currentTime
            }

        case .volumeChanged(let volume):
            nextState.volume = volume

        case .seekStarted:
            nextState.isSeeking = true

        case .seekFinished(let time):
            nextState.isSeeking = false
            nextState.currentTime = time
            // Leaving `.finished` ensures a subsequent Play resumes from the
            // seeked position instead of rewinding to 0 via `isAtEnd`.
            if case .finished(let audioInfo) = nextState.playback, time < audioInfo.duration {
                nextState.playback = .ready(audioInfo)
            }

        case .hardwareInfoChanged(let deviceInfo):
            applyHardwareInfo(deviceInfo, to: &nextState)

        case .statusPresented(let output):
            nextState.activity = output.loading
            nextState.status = output.status

            if let playbackOverride = output.playbackOverride {
                nextState.playback = playbackOverride
            }

        case .commandIgnored:
            // Seek paths dispatch `.seekStarted` before calling the engine, so
            // an ignored command must release the seek latch or progress
            // updates stay suppressed indefinitely.
            nextState.isSeeking = false
        }

        return nextState
    }

    private func applyHardwareInfo(
        _ deviceInfo: AudioDeviceInfo?,
        to state: inout PlaybackSessionState
    ) {
        if let deviceInfo {
            state.hardware = HardwarePresentationState(
                deviceName: deviceInfo.name,
                currentSampleRate: deviceInfo.currentSampleRate,
                supportedSampleRates: deviceInfo.supportedSampleRates,
                supportedSampleRateRanges: deviceInfo.supportedSampleRateRanges
            )
        } else {
            state.hardware = HardwarePresentationState()
        }
    }

    private func applyLoadingPhase(
        _ phase: PlaybackLoadPhase,
        to state: inout PlaybackSessionState
    ) {
        switch phase {
        case .scanningFolder:
            state.activity = .scanningFolder
            state.status = StatusPresentationState(
                kind: .info,
                message: "Scanning folder..."
            )
        case .loadingTrack(let scopedPlaylist):
            state.activity = .loadingTrack
            state.status = StatusPresentationState(
                kind: .info,
                message: Self.loadingMessage(for: scopedPlaylist)
            )
        }
    }

    private static func loadingMessage(for scopedPlaylist: ScopedPlaylist) -> String {
        scopedPlaylist.trackCount > 1
            ? "Loading track \(scopedPlaylist.positionDescription)..."
            : "Loading file..."
    }

    private func loadingPlaybackState(
        preservedAudioInfo: AudioInfo?,
        currentPlayback: PlaybackPresentationState
    ) -> PlaybackPresentationState {
        if let preservedAudioInfo {
            return .ready(preservedAudioInfo)
        }

        if let currentAudioInfo = currentPlayback.audioInfo {
            return .ready(currentAudioInfo)
        }

        return .idle
    }

    private func stoppedPlaybackState(
        preservedAudioInfo: AudioInfo?,
        currentPlayback: PlaybackPresentationState
    ) -> PlaybackPresentationState {
        if let preservedAudioInfo {
            return .ready(preservedAudioInfo)
        }

        guard let currentAudioInfo = currentPlayback.audioInfo else {
            return .idle
        }

        return .ready(currentAudioInfo)
    }
}
