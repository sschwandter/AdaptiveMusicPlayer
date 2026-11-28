import AdaptiveMusicPlayerCore
import Foundation

enum AudioPlayerLoadPhase {
    case scanningFolder
    case loadingTrack(PlaylistSession)
}

enum AudioPlayerAction {
    case loadStarted(preservedAudioInfo: AudioInfo?, phase: AudioPlayerLoadPhase)
    case loadPhaseUpdated(AudioPlayerLoadPhase)
    case trackCommitted(
        playlistSession: PlaylistSession,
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

struct AudioPlayerSessionReducer {
    func reduce(
        state: AudioPlayerSessionState,
        action: AudioPlayerAction
    ) -> AudioPlayerSessionState {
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

        case .trackCommitted(let playlistSession, let url, let audioInfo, let hardwareInfo):
            nextState.playlistSession = playlistSession
            nextState.pruneDisplayTitles(keeping: playlistSession.playlist.tracks)
            nextState.playback = .ready(audioInfo)
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.recordLoadedTrack(audioInfo, for: url)
            applyHardwareInfo(hardwareInfo, to: &nextState)

        case .playbackStarting:
            nextState.activity = .startingPlayback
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
        to state: inout AudioPlayerSessionState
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
        _ phase: AudioPlayerLoadPhase,
        to state: inout AudioPlayerSessionState
    ) {
        switch phase {
        case .scanningFolder:
            state.activity = .scanningFolder
            state.status = StatusPresentationState(
                kind: .info,
                message: "Scanning folder..."
            )
        case .loadingTrack(let playlistSession):
            state.activity = .loadingTrack
            state.status = StatusPresentationState(
                kind: .info,
                message: Self.loadingMessage(for: playlistSession)
            )
        }
    }

    private static func loadingMessage(for playlistSession: PlaylistSession) -> String {
        playlistSession.trackCount > 1
            ? "Loading track \(playlistSession.positionDescription)..."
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
