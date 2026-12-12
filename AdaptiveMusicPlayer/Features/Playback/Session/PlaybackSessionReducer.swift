import AdaptiveMusicPlayerCore
import Foundation

enum PlaybackLoadPhase: Equatable {
    case scanningFolder
    case loadingTrack
}

enum PlaybackAction {
    case loadStarted(preservedAudioInfo: AudioInfo?, phase: PlaybackLoadPhase)
    case loadPhaseUpdated(PlaybackLoadPhase)
    case trackCommitted(
        playlist: ScopedPlaylist,
        url: URL,
        audioInfo: AudioInfo,
        hardwareInfo: AudioDeviceInfo?,
        replacingPlaylist: Bool = true
    )
    case trackDisplayTitleLoaded(url: URL, title: String)
    case playbackStarting
    case transitionCancelled
    case playbackStarted(audioInfo: AudioInfo, hardwareInfo: AudioDeviceInfo?, position: Double)
    case playbackPaused(AudioInfo, position: Double)
    case playbackStopped(preservedAudioInfo: AudioInfo?)
    case playbackFinished(AudioInfo?)
    case progressChanged(Double)
    case volumeChanged(Double)
    case seekStarted
    case seekFinished(Double)
    case hardwareInfoChanged(AudioDeviceInfo?)
    case fileSelectionFailed(String)
    case failed(PlaybackError)
    case commandIgnored(PlaybackError)
}

struct PlaybackSessionReducer {
    func reduce(
        state: PlaybackSessionState,
        action: PlaybackAction
    ) -> PlaybackSessionState {
        var nextState = state
        apply(action, to: &nextState)
        return nextState
    }

    // Let the store mutate uniquely owned collections without retaining a
    // second copy of the title dictionary during each insertion.
    func apply(_ action: PlaybackAction, to nextState: inout PlaybackSessionState) {
        switch action {
        case .loadStarted(let preservedAudioInfo, let phase):
            nextState.playback = preservedPlaybackState(
                preservedAudioInfo: preservedAudioInfo,
                currentPlayback: nextState.playback
            )
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.lastError = nil
            applyLoadingPhase(phase, to: &nextState)

        case .loadPhaseUpdated(let phase):
            applyLoadingPhase(phase, to: &nextState)

        case .trackCommitted(let scopedPlaylist, let url, let audioInfo, let hardwareInfo, let replacingPlaylist):
            nextState.activePlaylist = scopedPlaylist
            if replacingPlaylist {
                nextState.displayTitlesByTrackURL.removeAll()
            }
            nextState.playback = .ready(audioInfo)
            nextState.activity = .idle
            nextState.lastError = nil
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.recordLoadedTrack(audioInfo, for: url)
            applyHardwareInfo(hardwareInfo, to: &nextState)

        case .trackDisplayTitleLoaded(let url, let title):
            if nextState.activePlaylist?.playlist.contains(url) == true,
               nextState.displayTitlesByTrackURL[url] == nil {
                nextState.displayTitlesByTrackURL[url] = title
            }

        case .playbackStarting:
            nextState.activity = .startingPlayback
            // Clear stale errors when playback is started or retried.
            nextState.lastError = nil

        case .transitionCancelled:
            nextState.activity = .idle

        case .playbackStarted(let audioInfo, let hardwareInfo, let position):
            nextState.playback = .playing(audioInfo)
            nextState.currentTime = position
            nextState.activity = .idle
            nextState.lastError = nil
            applyHardwareInfo(hardwareInfo, to: &nextState)

        case .playbackPaused(let audioInfo, let position):
            nextState.playback = .paused(audioInfo)
            nextState.currentTime = position
            nextState.activity = .idle
            nextState.lastError = nil

        case .playbackStopped(let preservedAudioInfo):
            nextState.playback = preservedPlaybackState(
                preservedAudioInfo: preservedAudioInfo,
                currentPlayback: nextState.playback
            )
            nextState.currentTime = 0
            nextState.isSeeking = false
            nextState.activity = .idle
            nextState.lastError = nil

        case .playbackFinished(let audioInfo):
            if let audioInfo {
                nextState.playback = .finished(audioInfo)
            }
            nextState.currentTime = nextState.duration
            nextState.isSeeking = false
            nextState.activity = .idle
            nextState.lastError = nil

        case .progressChanged(let currentTime):
            if !nextState.isSeeking {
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

        case .fileSelectionFailed(let message):
            // A picker can fail independently of an active scan, load or
            // startup. Only the transition itself can end its activity.
            nextState.lastError = .loadFailed(message)

        case .failed(let error):
            nextState.activity = .idle
            nextState.lastError = error
            if !nextState.hasLoadedAudio {
                nextState.playback = .unavailable
            }

        case .commandIgnored:
            // Seek paths dispatch `.seekStarted` before calling the engine, so
            // an ignored command must release the seek latch or progress
            // updates stay suppressed indefinitely.
            nextState.isSeeking = false
        }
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
        case .loadingTrack:
            state.activity = .loadingTrack
        }
    }

    private func preservedPlaybackState(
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
}
