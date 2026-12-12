import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackSessionReducer Tests")
@MainActor
struct PlaybackSessionReducerTests {
    private let reducer = PlaybackSessionReducer()

    @Test("load started preserves current audio and playlist, resets seek latch, and sets loading state")
    func loadStartedPreservesAudioAndPlaylistAndSetsLoadingState() throws {
        let existingURL = URL(fileURLWithPath: "/tmp/existing.wav")
        let existingPlaylist = try #require(ScopedPlaylist.singleTrack(existingURL))
        let audioInfo = AudioInfo(
            fileName: "existing.wav",
            displayTitle: "Existing",
            duration: 1,
            sampleRate: 48_000
        )
        let initialState = PlaybackSessionState(
            playback: .playing(audioInfo),
            lastError: .loadFailed("Previous error"),
            playlist: PlaylistPresentationState(activePlaylist: existingPlaylist),
            currentTime: 0.5,
            isSeeking: true
        )

        let nextState = reducer.reduce(
            state: initialState,
            action: .loadStarted(
                preservedAudioInfo: nil,
                phase: .loadingTrack
            )
        )

        guard case .ready(let reducedAudioInfo) = nextState.playback else {
            Issue.record("Expected ready playback after loading starts.")
            return
        }

        #expect(reducedAudioInfo.fileName == "existing.wav")
        #expect(nextState.activePlaylist?.currentTrackURL == existingURL)
        #expect(nextState.activity == .loadingTrack)
        #expect(nextState.lastError == nil)
        #expect(nextState.currentTime == 0)
        #expect(nextState.isSeeking == false)
    }

    @Test("trackCommitted atomically updates playlist, playback, hardware, title cache, and prunes stale titles")
    func trackCommittedAtomicallyUpdatesSessionAndPrunesStaleTitles() throws {
        let keptURL = URL(fileURLWithPath: "/tmp/kept.wav")
        let staleURL = URL(fileURLWithPath: "/tmp/stale.wav")
        let newPlaylist = try #require(ScopedPlaylist.singleTrack(keptURL))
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

        var initialState = PlaybackSessionState(
            activity: .loadingTrack,
            lastError: .loadFailed("Stale"),
            currentTime: 2,
            isSeeking: true
        )
        initialState.displayTitlesByTrackURL = [staleURL: "Stale"]

        let readyState = reducer.reduce(
            state: initialState,
            action: .trackCommitted(
                playlist: newPlaylist,
                url: keptURL,
                audioInfo: audioInfo,
                hardwareInfo: deviceInfo
            )
        )

        #expect(readyState.activePlaylist?.currentTrackURL == keptURL)
        #expect(readyState.activity == .idle)
        #expect(readyState.lastError == nil)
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

    @Test("trackDisplayTitleLoaded populates active playlist tracks without overwriting existing or stale entries")
    func trackDisplayTitleLoadedHandlesActiveExistingAndStaleTracks() throws {
        let firstURL = URL(fileURLWithPath: "/tmp/01-first.wav")
        let secondURL = URL(fileURLWithPath: "/tmp/02-second.wav")
        let staleURL = URL(fileURLWithPath: "/tmp/99-stale.wav")
        let playlist = try #require(
            ScopedPlaylist.folderPlaylist(tracks: [firstURL, secondURL], folderAccesses: [])
        )

        var state = PlaybackSessionState(
            playlist: PlaylistPresentationState(activePlaylist: playlist)
        )
        state.displayTitlesByTrackURL[firstURL] = "Committed Title"

        // Active unresolved track is populated.
        let populated = reducer.reduce(
            state: state,
            action: .trackDisplayTitleLoaded(url: secondURL, title: "Loaded Metadata Title")
        )
        #expect(populated.displayTitlesByTrackURL[secondURL] == "Loaded Metadata Title")

        // Already-populated track is not overwritten.
        let preserved = reducer.reduce(
            state: populated,
            action: .trackDisplayTitleLoaded(url: firstURL, title: "Late Background Title")
        )
        #expect(preserved.displayTitlesByTrackURL[firstURL] == "Committed Title")

        // Stale URL outside active playlist is ignored.
        let ignoredStale = reducer.reduce(
            state: preserved,
            action: .trackDisplayTitleLoaded(url: staleURL, title: "Stale Title")
        )
        #expect(ignoredStale.displayTitlesByTrackURL[staleURL] == nil)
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
            state: PlaybackSessionState(
                playback: .ready(audioInfo),
                lastError: .playbackStartFailed
            ),
            action: .playbackStarting
        )
        let cancelledStartState = reducer.reduce(
            state: startingState,
            action: .playbackStartCancelled
        )
        let playingState = reducer.reduce(
            state: startingState,
            action: .playbackStarted(audioInfo: audioInfo, hardwareInfo: deviceInfo, position: 2)
        )
        let progressState = reducer.reduce(
            state: playingState,
            action: .progressChanged(4)
        )
        let pausedState = reducer.reduce(
            state: progressState,
            action: .playbackPaused(audioInfo, position: 4.5)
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
        #expect(cancelledStartState.activity == .idle)
        #expect(!cancelledStartState.isPlaying)
        #expect(playingState.isPlaying)
        #expect(playingState.currentTime == 2)
        #expect(playingState.activity == .idle)
        #expect(progressState.currentTime == 4)
        #expect(!pausedState.isPlaying)
        #expect(pausedState.currentTime == 4.5)
        guard case .paused(let pausedInfo) = pausedState.playback else {
            Issue.record("Expected paused playback state.")
            return
        }
        #expect(pausedInfo == audioInfo)
        #expect(stoppedState.currentTime == 0)
        guard case .ready(let stoppedInfo) = stoppedState.playback else {
            Issue.record("Expected ready playback state after stop.")
            return
        }
        #expect(stoppedInfo == audioInfo)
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
        let finishedState = PlaybackSessionState(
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

    @Test("failure without loaded audio marks playback unavailable and clears activity")
    func failureWithoutLoadedAudioMarksPlaybackUnavailable() {
        let failedState = reducer.reduce(
            state: PlaybackSessionState(activity: .loadingTrack),
            action: .failed(.playbackStartFailed)
        )

        #expect(failedState.activity == .idle)
        #expect(failedState.lastError == .playbackStartFailed)
        #expect(failedState.hasError)
        #expect(failedState.errorMessage == "Failed to start audio playback")
        guard case .unavailable = failedState.playback else {
            Issue.record("Expected unavailable playback state when failing with no loaded track.")
            return
        }
    }

    @Test("failure with loaded audio preserves playback while recording the error")
    func failureWithLoadedAudioPreservesPlayback() {
        let audioInfo = AudioInfo(
            fileName: "track.wav",
            displayTitle: "Track",
            duration: 10,
            sampleRate: 44_100
        )
        let failedState = reducer.reduce(
            state: PlaybackSessionState(playback: .ready(audioInfo), activity: .loadingTrack),
            action: .failed(.loadFailed("Unreadable"))
        )

        #expect(failedState.activity == .idle)
        #expect(failedState.lastError == .loadFailed("Unreadable"))
        guard case .ready(let preservedInfo) = failedState.playback else {
            Issue.record("Expected existing track to remain ready on failure.")
            return
        }
        #expect(preservedInfo == audioInfo)
    }

    @Test("hardware and ignored-command actions update only their own slices")
    func hardwareAndIgnoredCommandActions() {
        let deviceInfo = AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100, 48_000]
        )

        let hardwareState = reducer.reduce(
            state: PlaybackSessionState(currentTime: 8),
            action: .hardwareInfoChanged(deviceInfo)
        )
        let failedState = reducer.reduce(
            state: hardwareState,
            action: .failed(.noFileLoaded)
        )
        let ignoredState = reducer.reduce(
            state: failedState,
            action: .commandIgnored(.notReady)
        )

        #expect(hardwareState.hardwareDeviceName == "Test Device")
        #expect(failedState.hasError)
        #expect(ignoredState.lastError == failedState.lastError)
    }

    @Test("ignored command releases the seek latch so progress updates resume")
    func commandIgnoredClearsSeeking() {
        let ignoredState = reducer.reduce(
            state: PlaybackSessionState(isSeeking: true),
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
