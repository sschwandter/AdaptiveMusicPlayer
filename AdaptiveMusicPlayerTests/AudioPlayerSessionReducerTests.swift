import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioPlayerSessionReducer Tests")
@MainActor
struct AudioPlayerSessionReducerTests {
    private let reducer = AudioPlayerSessionReducer()

    @Test("load started preserves current audio and playlist, resets seek latch, and sets loading state")
    func loadStartedPreservesAudioAndPlaylistAndSetsLoadingState() throws {
        let existingURL = URL(fileURLWithPath: "/tmp/existing.wav")
        let nextURL = URL(fileURLWithPath: "/tmp/next.wav")
        let existingSession = try #require(PlaylistSession.singleTrack(existingURL))
        let nextSession = try #require(PlaylistSession.singleTrack(nextURL))
        let audioInfo = AudioInfo(
            fileName: "existing.wav",
            displayTitle: "Existing",
            duration: 1,
            sampleRate: 48_000
        )
        let initialState = AudioPlayerSessionState(
            playback: .playing(audioInfo),
            playlist: PlaylistPresentationState(session: existingSession),
            currentTime: 0.5,
            isSeeking: true
        )

        let nextState = reducer.reduce(
            state: initialState,
            action: .loadStarted(
                preservedAudioInfo: nil,
                phase: .loadingTrack(nextSession)
            )
        )

        guard case .ready(let reducedAudioInfo) = nextState.playback else {
            Issue.record("Expected ready playback after loading starts.")
            return
        }

        #expect(reducedAudioInfo.fileName == "existing.wav")
        #expect(nextState.playlistSession?.currentTrackURL == existingURL)
        #expect(nextState.activity == .loadingTrack)
        #expect(nextState.status.message == "Loading file...")
        #expect(nextState.currentTime == 0)
        #expect(nextState.isSeeking == false)
    }

    @Test("trackCommitted atomically updates playlist, playback, hardware, title cache, and prunes stale titles")
    func trackCommittedAtomicallyUpdatesSessionAndPrunesStaleTitles() throws {
        let keptURL = URL(fileURLWithPath: "/tmp/kept.wav")
        let staleURL = URL(fileURLWithPath: "/tmp/stale.wav")
        let newSession = try #require(PlaylistSession.singleTrack(keptURL))
        let audioInfo = AudioInfo(
            fileName: "kept.wav",
            displayTitle: "Kept Title",
            duration: 3,
            sampleRate: 44_100
        )
        let deviceInfo = AudioDeviceInfo(
            name: "Studio DAC",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100, 96_000]
        )

        var initialState = AudioPlayerSessionState(currentTime: 2, isSeeking: true)
        initialState.displayTitlesByTrackURL = [staleURL: "Stale"]

        let readyState = reducer.reduce(
            state: initialState,
            action: .trackCommitted(
                playlistSession: newSession,
                url: keptURL,
                audioInfo: audioInfo,
                hardwareInfo: deviceInfo
            )
        )

        #expect(readyState.playlistSession?.currentTrackURL == keptURL)
        #expect(readyState.currentTime == 0)
        #expect(readyState.isSeeking == false)
        #expect(readyState.displayTitlesByTrackURL[keptURL] == "Kept Title")
        #expect(readyState.displayTitlesByTrackURL[staleURL] == nil)
        #expect(readyState.hardwareDeviceName == "Studio DAC")
        guard case .ready(let reducedAudioInfo) = readyState.playback else {
            Issue.record("Expected ready playback state.")
            return
        }
        #expect(reducedAudioInfo.displayTitle == "Kept Title")
    }

    @Test("playback lifecycle actions set expected states")
    func playbackLifecycleActions() {
        let audioInfo = AudioInfo(
            fileName: "track.wav",
            displayTitle: "Track",
            duration: 10,
            sampleRate: 44_100
        )
        let deviceInfo = AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100]
        )

        let startingState = reducer.reduce(
            state: AudioPlayerSessionState(
                playback: .ready(audioInfo),
                status: StatusPresentationState(kind: .error, message: "Old error")
            ),
            action: .playbackStarting
        )
        let playingState = reducer.reduce(
            state: startingState,
            action: .playbackStarted(audioInfo: audioInfo, hardwareInfo: deviceInfo)
        )
        let progressState = reducer.reduce(
            state: playingState,
            action: .progressChanged(4)
        )
        let pausedState = reducer.reduce(
            state: progressState,
            action: .playbackPaused(audioInfo)
        )
        let stoppedState = reducer.reduce(
            state: pausedState,
            action: .playbackStopped(preservedAudioInfo: audioInfo)
        )
        let finishedState = reducer.reduce(
            state: playingState,
            action: .playbackFinished(audioInfo)
        )

        #expect(startingState.activity == .startingPlayback)
        #expect(startingState.isStartingPlayback)
        #expect(!startingState.hasError)
        #expect(playingState.isPlaying)
        #expect(playingState.activity == .idle)
        #expect(progressState.currentTime == 4)
        #expect(!pausedState.isPlaying)
        #expect(pausedState.currentTime == 4)
        #expect(pausedState.statusMessage == "Paused")
        #expect(stoppedState.currentTime == 0)
        #expect(stoppedState.statusMessage == "Stopped")
        #expect(finishedState.currentTime == 10)
        #expect(finishedState.isFinished)
    }

    @Test("seeking backward from finished transitions playback out of finished")
    func seekFromFinishedTransitionsToReady() {
        let audioInfo = AudioInfo(
            fileName: "track.wav",
            displayTitle: "Track",
            duration: 10,
            sampleRate: 44_100
        )
        let finishedState = AudioPlayerSessionState(
            playback: .finished(audioInfo),
            currentTime: 10,
            isSeeking: true
        )

        let seekedState = reducer.reduce(
            state: finishedState,
            action: .seekFinished(4)
        )

        #expect(!seekedState.isFinished)
        #expect(!seekedState.isSeeking)
        #expect(seekedState.currentTime == 4)
        guard case .ready(let info) = seekedState.playback else {
            Issue.record("Expected ready state after seeking away from track end.")
            return
        }
        #expect(info == audioInfo)
    }

    @Test("hardware and ignored-command actions update only their own slices")
    func hardwareAndIgnoredCommandActions() {
        let deviceInfo = AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100, 48_000]
        )

        let hardwareState = reducer.reduce(
            state: AudioPlayerSessionState(currentTime: 8),
            action: .hardwareInfoChanged(deviceInfo)
        )
        let failedState = reducer.reduce(
            state: hardwareState,
            action: .statusPresented(
                PlayerStatusPresenter().presentError(.noFileLoaded, hasCurrentAudio: false)
            )
        )
        let ignoredState = reducer.reduce(
            state: failedState,
            action: .commandIgnored(.notReady)
        )

        #expect(hardwareState.hardwareDeviceName == "Test Device")
        #expect(failedState.hasError)
        #expect(ignoredState.statusMessage == failedState.statusMessage)
    }

    @Test("ignored command releases the seek latch so progress updates resume")
    func commandIgnoredClearsSeeking() {
        let ignoredState = reducer.reduce(
            state: AudioPlayerSessionState(isSeeking: true),
            action: .commandIgnored(.noFileLoaded)
        )
        let progressState = reducer.reduce(
            state: ignoredState,
            action: .progressChanged(3)
        )

        #expect(!ignoredState.isSeeking)
        #expect(progressState.currentTime == 3)
    }
}
