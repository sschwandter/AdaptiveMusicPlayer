import Testing
import AVFoundation
import Foundation
import Observation
import os
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackController Transition & Ownership Tests", .serialized)
@MainActor
struct PlaybackControllerTransitionTests {
    @Test("Stop during import fallback prevents another install or autoplay")
    func stopDuringFallback() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let tracks = (1...3).map { folder.appending(path: "\($0).wav") }
        let gate = HardwareFetchGate()
        let store = PlaybackStateStore()
        var installs = 0
        let engine = AudioPlaybackEngine(sampleRateManager: StubSampleRateManager()) { _, _ in
            installs += 1
            gate.armNextCall()
            throw PlaybackError.loadFailed("Invalid player data")
        }
        let controller = PlaybackController(
            stateStore: store, engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: tracks),
                trackLoader: StubTrackLoader(sampleRate: 44_100)
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        try await waitUntil { gate.blockedCallCount == 1 }
        let completion = Task.immediate { @MainActor in await controller.waitForCurrentActivity() }
        controller.send(.stop)
        gate.release()
        await completion.value
        #expect(installs == 1)
        #expect(!engine.hasActivePlayer)
        #expect(!store.isPlaying)
        #expect(!store.hasError)
        #expect(store.sessionState.activity == .idle)
    }

    @Test("Stop cancels the first scan or a replacement and rejects late results",
          arguments: [false, true], [false, true])
    func stopWhileLoading(replacing: Bool, scanning: Bool) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let original = folder.appending(path: "old.wav")
        let incoming = folder.appending(path: "new.wav")
        let scan = HeldFolderScan()
        let players = RecordingPlayerFactory()
        let gate = HardwareFetchGate()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(
                folderScanner: scan,
                trackLoader: StubTrackLoader(sampleRate: 44_100)
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )
        func checkStop(_ enabled: Bool) {
            let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
            #expect(store.commandCapabilities.canStopPlayback == enabled)
            #expect(store.contentViewState(sampleRateBanner: banner).transport.canStop == enabled)
        }
        checkStop(false)
        if replacing {
            controller.send(.loadFile(url: original, importerDismissalDelay: .zero))
            await controller.waitForCurrentActivity()
            controller.send(.seek(to: 0.5))
            checkStop(true)
        }
        if scanning {
            controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
            try await waitUntil { scan.pending.withLock { $0 != nil } }
            #expect(store.sessionState.activity == .scanningFolder)
        } else {
            gate.armNextCall()
            controller.send(.loadFile(url: incoming, importerDismissalDelay: .zero))
            try await waitUntil { gate.blockedCallCount == 1 }
            #expect(store.sessionState.activity == .loadingTrack)
        }
        checkStop(true)
        #expect(!store.commandCapabilities.canTogglePlayPause)
        // Capture the active task before Stop clears the controller's slot.
        let completion = Task.immediate { @MainActor in await controller.waitForCurrentActivity() }
        controller.send(.stop)
        checkStop(replacing)
        scan.pending.withLock { $0?.resume(returning: [incoming]) }
        gate.release()
        await completion.value
        #expect(store.sessionState.activity == .idle)
        #expect(!store.isPlaying)
        #expect(!store.hasError)
        #expect(store.currentTime == 0)
        #expect(store.currentTrackURL == (replacing ? original : nil))
        #expect(store.commandCapabilities.canTogglePlayPause == replacing)
        #expect(players.playCount == (replacing ? 1 : 0))
    }

    @Test("A replacement plays while a cancelled folder scan is still blocked")
    func replaceBlockedScan() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let scan = HeldFolderScan()
        let players = RecordingPlayerFactory()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(
                folderScanner: scan, trackLoader: StubTrackLoader(sampleRate: 44_100)
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        try await waitUntil { scan.pending.withLock { $0 != nil } }
        let original = Task.immediate { @MainActor in await controller.waitForCurrentActivity() }
        let replacement = folder.appending(path: "new.wav")
        controller.send(.loadFile(url: replacement, importerDismissalDelay: .zero))
        try await waitUntil { store.isPlaying && store.currentTrackURL == replacement }
        scan.pending.withLock { $0?.resume(returning: [folder.appending(path: "stale.wav")]) }
        await original.value
        #expect(store.currentTrackURL == replacement)
        #expect(store.isPlaying)
        #expect(players.playCount == 1)
    }

    @Test("Picker errors preserve the scan and loading activity until completion or Stop",
          arguments: [false, true])
    func pickerErrorDuringLoad(stop: Bool) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let track = folder.appending(path: "track.wav")
        let gate = HardwareFetchGate()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: StubAudioPlayer.make),
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [track]),
                trackLoader: StubTrackLoader(sampleRate: 44_100)
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )
        gate.armNextCall()
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        controller.send(.reportFileSelectionError("Picker failed"))
        #expect(store.sessionState.activity == .scanningFolder)
        #expect(store.lastError == .loadFailed("Picker failed"))

        try await waitUntil { gate.blockedCallCount == 1 }
        #expect(store.sessionState.activity == .loadingTrack)
        #expect(store.lastError == .loadFailed("Picker failed"))
        if stop { controller.send(.stop) }
        gate.release()
        await controller.waitForCurrentActivity()
        #expect(!store.isLoading)
        #expect(!store.hasError)
        #expect(store.isPlaying == !stop)
        #expect(store.currentTrackURL == (stop ? nil : track))
    }

    @Test("A picker error preserves the pending startup and its cancellation action")
    func pickerErrorDuringStartup() async throws {
        let gate = HardwareFetchGate()
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100)),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )
        controller.send(.loadFile(url: URL(fileURLWithPath: "/tmp/first.wav"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.stop)
        gate.armNextCall()
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blockedCallCount == 1 }
        controller.send(.reportFileSelectionError("Picker failed"))
        #expect(store.isStartingPlayback)
        #expect(store.lastError == .loadFailed("Picker failed"))
        controller.send(.togglePlayPause)
        gate.release()
        await controller.waitForCurrentActivity()
        #expect(!store.isStartingPlayback)
        #expect(!store.isPlaying)
        #expect(players.playCount == 1)
    }

    @Test("An idle picker error is visible without starting a transition")
    func idlePickerError() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )
        player.send(.reportFileSelectionError("Permission denied"))
        #expect(player.contentViewState.sampleRateBanner.style == .error)
        #expect(player.contentViewState.sampleRateBanner.title == "Couldn’t Load Audio")
        #expect(player.contentViewState.sampleRateBanner.detail == "Permission denied")
        #expect(player.contentViewState.sampleRateBanner.helpText.contains("Permission denied"))
        #expect(!player.contentViewState.isLoading)
        #expect(!player.commandCapabilities.canTogglePlayPause)
    }

    @Test("A load replaced during hardware fetch publishes no stale status and starts no stale playback")
    func replacedLoadDoesNotPublishStaleReadyStatusOrAutoplay() async throws {
        let folderURL = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folderURL) }

        let firstTrack = folderURL.appending(path: "01-first.wav")
        let secondTrack = folderURL.appending(path: "02-second.wav")
        let replacementTrack = URL(fileURLWithPath: "/tmp/replacement.wav")

        let gate = HardwareFetchGate()
        let stateStore = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [firstTrack, secondTrack]),
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    firstTrack: Self.loadedData(for: firstTrack),
                    secondTrack: Self.loadedData(for: secondTrack),
                    replacementTrack: Self.loadedData(for: replacementTrack)
                ])
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )

        controller.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.currentTrackURL == firstTrack)

        // Suspend the next track's preparation inside the hardware fetch —
        // the exact window where a replacing load can slip in.
        gate.armNextCall()
        controller.send(.navigatePlaylist(next: true))
        try await waitUntil { gate.blockedCallCount == 1 }

        controller.send(.loadFile(url: replacementTrack, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.currentTrackURL == replacementTrack)
        let audioInfoAfterReplacement = stateStore.currentAudioInfo
        let playCountAfterReplacement = players.playCount

        // Resume the stale fetch: it must not commit the stale track, overwrite
        // state, or start stale autoplay.
        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(controller.isStartingPlayback == false)
        #expect(stateStore.isPlaying == true)
        #expect(stateStore.hasError == false)
        #expect(players.playCount == playCountAfterReplacement)
        #expect(stateStore.currentAudioInfo == audioInfoAfterReplacement)
        #expect(stateStore.currentTrackURL == replacementTrack)
    }

    @Test("A playback start cancelled during hardware fetch does not start playback or overwrite state")
    func playbackStartCancelledDuringHardwareFetchDoesNotPlayOrOverwriteStatus() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/track.wav")
        let gate = HardwareFetchGate()
        let stateStore = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    trackURL: Self.loadedData(for: trackURL)
                ])
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )

        controller.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.stop)
        let playCountBeforeRestart = players.playCount

        gate.armNextCall()
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blockedCallCount == 1 }

        // User hits Stop while startup is suspended fetching hardware info.
        controller.send(.stop)
        #expect(stateStore.isPlaying == false)
        #expect(stateStore.sessionState.activity == .idle)
        #expect(stateStore.hasError == false)

        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(players.playCount == playCountBeforeRestart)
        #expect(stateStore.isPlaying == false)
        #expect(stateStore.sessionState.activity == .idle)
        #expect(stateStore.hasError == false)
    }

    @Test("An independent loader cancellation restores idle activity and keeps any committed track",
          arguments: [false, true])
    func independentLoadCancellation(replacing: Bool) async throws {
        let old = URL(fileURLWithPath: "/tmp/old.wav")
        let incoming = URL(fileURLWithPath: "/tmp/incoming.wav")
        let loader = GatedErrorThenSuccessTrackLoader(brokenURL: incoming, goodURL: old)
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: loader),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        if replacing {
            controller.send(.loadFile(url: old, importerDismissalDelay: .zero))
            try await waitUntil { loader.didStartGoodLoad }
            loader.finishGoodLoadNow()
            await controller.waitForCurrentActivity()
        }
        controller.send(.loadFile(url: incoming, importerDismissalDelay: .zero))
        try await waitUntil { loader.didStartBrokenLoad }
        loader.failBrokenLoadNow(error: CancellationError())
        await controller.waitForCurrentActivity()

        #expect(store.sessionState.activity == .idle)
        #expect(store.currentTrackURL == (replacing ? old : nil))
        #expect(store.commandCapabilities.canTogglePlayPause == replacing)
        #expect(!store.isPlaying)
        #expect(!store.hasError)
        #expect(players.playCount == (replacing ? 1 : 0))
    }

    @Test("Independent rate synchronization cancellation keeps the new track available for retry")
    func independentStartupCancellation() async {
        let url = URL(fileURLWithPath: "/tmp/startup.wav")
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let manager = StubSampleRateManager(currentSampleRate: 48_000, setRateError: CancellationError())
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: manager, makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100)),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFile(url: url, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(store.sessionState.activity == .idle)
        #expect(store.currentTrackURL == url)
        #expect(store.commandCapabilities.canTogglePlayPause)
        #expect(store.commandCapabilities.toggleAction == .play)
        #expect(!store.isPlaying)
        #expect(!store.hasError)
        #expect(players.playCount == 0)
    }

    @Test("A stale read error or cancellation cannot clear an active replacement load",
          arguments: [false, true])
    func staleLoadErrorDoesNotClobberActiveReplacementLoad(cancelled: Bool) async throws {
        let brokenURL = URL(fileURLWithPath: "/tmp/broken-slow.wav")
        let goodURL = URL(fileURLWithPath: "/tmp/good-slow.wav")

        let trackLoader = GatedErrorThenSuccessTrackLoader(
            brokenURL: brokenURL,
            goodURL: goodURL
        )
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(trackLoader: trackLoader),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFile(url: brokenURL, importerDismissalDelay: .zero))
        try await waitUntil { trackLoader.didStartBrokenLoad }

        // Replace with a valid load while the broken load is still in flight.
        controller.send(.loadFile(url: goodURL, importerDismissalDelay: .zero))
        try await waitUntil { trackLoader.didStartGoodLoad }

        if cancelled {
            trackLoader.failBrokenLoadNow(error: CancellationError())
        } else {
            trackLoader.failBrokenLoadNow()
        }
        try await Task.sleep(for: .milliseconds(30))

        #expect(stateStore.hasError == false)
        #expect(stateStore.isLoading == true)

        // Complete the replacement load.
        trackLoader.finishGoodLoadNow()
        await controller.waitForCurrentActivity()

        #expect(stateStore.hasError == false)
        #expect(stateStore.isLoading == false)
        #expect(stateStore.currentTrackURL == goodURL)
        #expect(stateStore.currentDisplayTitle == "good-slow.wav")
    }

    @Test("Immediately cancelling playback start clears startingPlayback activity and notifies observation")
    func immediateStartupCancellationLeavesActivityIdleAndNotifiesObservation() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/hi-res.wav")
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(
                    currentSampleRate: 44_100,
                    setRateDelay: .milliseconds(200)
                ),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(
                deviceInfo: AudioDeviceInfo(
                    name: "Test Device",
                    currentSampleRate: 44_100,
                    supportedSampleRates: [44_100, 96_000]
                )
            ),
            trackLoader: StubTrackLoader(sampleRate: 96_000)
        )

        player.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)
        #expect(player.contentViewState.sampleRateBanner.title == "Ready")

        let observedStart = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.contentViewState.sampleRateBanner
        } onChange: {
            observedStart.withLock { $0 = true }
        }

        // Synchronous entry into `.startingPlayback` triggers observation immediately.
        player.send(.togglePlayPause)
        #expect(observedStart.withLock { $0 })
        #expect(player.contentViewState.sampleRateBanner.title == "Switching")

        let observedCancel = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.contentViewState.sampleRateBanner
        } onChange: {
            observedCancel.withLock { $0 = true }
        }

        // Immediate second toggle cancels before the task runs and must not re-enter `.startingPlayback`.
        player.send(.togglePlayPause)
        #expect(observedCancel.withLock { $0 })
        #expect(player.contentViewState.sampleRateBanner.title == "Ready")

        try await Task.sleep(for: .milliseconds(250))

        #expect(player.contentViewState.isPlaying == false)
        #expect(player.contentViewState.sampleRateBanner.title == "Ready")
    }

    @Test("Failed track switch preserves committed playlist, selection, Finder URL, and allows retry")
    func failedPlaylistTrackSwitchPreservesCommittedPlaylistAndAllowsRetry() async throws {
        let folderURL = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folderURL) }

        let firstTrack = folderURL.appending(path: "01-first.wav")
        let secondTrack = folderURL.appending(path: "02-broken.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        let trackLoader = ToggleableTrackLoader(
            firstTrack: firstTrack,
            secondTrack: secondTrack
        )
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [firstTrack, secondTrack]),
                trackLoader: trackLoader
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.currentTrackURL == firstTrack)
        #expect(stateStore.activePlaylist?.currentIndex == 0)

        // Selecting the broken second track fails; committed playlist & current track stay on track 1.
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(stateStore.hasError)
        #expect(stateStore.currentTrackURL == firstTrack)
        #expect(stateStore.activePlaylist?.currentIndex == 0)
        #expect(stateStore.activePlaylist?.trackCount == 2)
        #expect(stateStore.currentDisplayTitle == "First Track")

        // Retrying track 2 once readable succeeds because committed index never falsely moved to 1.
        trackLoader.allowSecondTrack = true
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(stateStore.hasError == false)
        #expect(stateStore.currentTrackURL == secondTrack)
        #expect(stateStore.activePlaylist?.currentIndex == 1)
        #expect(stateStore.currentDisplayTitle == "Second Track")
    }

    @Test("Failed single-file load preserves an existing multi-track folder playlist")
    func failedSingleFileLoadPreservesFolderPlaylist() async throws {
        let folderURL = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folderURL) }

        let firstTrack = folderURL.appending(path: "01-first.wav")
        let secondTrack = folderURL.appending(path: "02-second.wav")
        let brokenTrack = URL(fileURLWithPath: "/tmp/broken-single.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        let finderRevealer = RecordingFinderItemRevealer()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstTrack: Self.loadedData(for: firstTrack),
                secondTrack: Self.loadedData(for: secondTrack)
            ]),
            finderItemRevealer: finderRevealer
        )

        player.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(player.contentViewState.playlistTrackPosition == "1 of 2")

        player.send(.loadFile(url: brokenTrack, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.playlistTrackPosition == "1 of 2")
        #expect(player.contentViewState.playlist.tracks.count == 2)
        #expect(player.contentViewState.currentTrackTitle == "01-first.wav")

        player.send(.revealCurrentTrackInFinder)
        #expect(
            finderRevealer.revealedURLs.map(canonicalTestFileURL) ==
            [firstTrack].map(canonicalTestFileURL)
        )
    }

    @Test("Queued playback events cannot override Stop or replacement",
          arguments: [ProgressEvent.finished, .failed("stale"), .progress(0.8)], [false, true])
    func queuedEventsAfterCancellation(event: ProgressEvent, replace: Bool) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let first = folder.appending(path: "1.wav")
        let second = folder.appending(path: "2.wav")
        let replacement = folder.appending(path: "replacement.wav")
        let tracker = RecordingPlaybackProgressTracker()
        let gate = HardwareFetchGate()
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [first, second]),
                trackLoader: StubTrackLoader(sampleRate: 44_100)
            ),
            progressTracker: tracker,
            fetchHardwareInfo: { await gate.fetch() }
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        try await waitUntil { tracker.streamContinuation != nil }
        let stream = try #require(tracker.streamContinuation)
        tracker.advance(to: 0.5)
        try await waitUntil { store.currentTime == 0.5 }

        // Deliver to the waiting consumer, then cancel before it can resume.
        stream.yield(event)
        stream.finish()
        if replace {
            gate.armNextCall()
            controller.send(.loadFile(url: replacement, importerDismissalDelay: .zero))
            try await waitUntil { gate.blockedCallCount == 1 }
        } else {
            controller.send(.stop)
            await Task { @MainActor in }.value
        }
        #expect(store.currentTime == 0)
        #expect(!store.hasError)
        #expect(store.isLoading == replace)
        if replace { gate.release() }
        await controller.waitForCurrentActivity()
        #expect(store.currentTrackURL == (replace ? replacement : first))
        #expect(store.isPlaying == replace)
        #expect(players.playCount == (replace ? 2 : 1))
    }

    @Test("The delegate receives completion or decode failure inside play()",
          arguments: [true, false])
    func terminalEventDuringPlay(success: Bool) async throws {
        let store = PlaybackStateStore()
        let player = try StubAudioPlayer()
        player.onPlay = { playing in
            if success {
                playing.delegate?.audioPlayerDidFinishPlaying?(playing, successfully: true)
            } else {
                let error = NSError(domain: "Decode", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: "Bad frame"])
                playing.delegate?.audioPlayerDecodeErrorDidOccur?(playing, error: error)
            }
        }
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: { _, _ in player }),
            trackPreparer: TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100)),
            progressTracker: PlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFile(url: URL(fileURLWithPath: "/tmp/short.wav"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        try #require(player.hadDelegateAtPlay)
        try await waitUntil { !store.isPlaying }
        #expect(store.isFinished == success)
        #expect(store.lastError == (success ? nil : .playbackInterrupted("Bad frame")))
        #expect(player.playCallCount == 1)
        #expect(player.delegate == nil)
    }

    @Test("Failed start, retry, pause, resume and replacement balance delegate ownership")
    func delegateLifetimeAcrossStarts() async throws {
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory(playResult: false)
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100)),
            progressTracker: PlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFile(url: URL(fileURLWithPath: "/tmp/first.wav"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        let first = try #require(players.latestPlayer)
        #expect(first.hadDelegateAtPlay)
        #expect(first.delegate == nil)
        #expect(store.lastError == .playbackStartFailed)

        first.playResult = true
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        #expect(first.hadDelegateAtPlay)
        controller.send(.togglePlayPause)
        #expect(first.delegate == nil)
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        #expect(first.hadDelegateAtPlay)
        #expect(first.playCallCount == 3)

        players.playResult = true
        controller.send(.loadFile(url: URL(fileURLWithPath: "/tmp/second.wav"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        let second = try #require(players.latestPlayer)
        #expect(first !== second)
        #expect(first.delegate == nil)
        #expect(second.hadDelegateAtPlay)
        #expect(second.delegate != nil)
        controller.send(.stop)
        #expect(second.delegate == nil)
    }

    @Test("Natural finish in a multi-track playlist automatically loads and plays the next track")
    func naturalFinishAdvancesToNextPlaylistTrack() async throws {
        let folderURL = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folderURL) }

        let firstTrack = folderURL.appending(path: "01-first.wav")
        let secondTrack = folderURL.appending(path: "02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstTrack: Self.loadedData(for: firstTrack),
                secondTrack: Self.loadedData(for: secondTrack)
            ])
        )

        player.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        try await waitUntil { progressTracker.streamContinuation != nil }

        progressTracker.streamContinuation?.yield(.finished)
        try await waitUntil {
            player.contentViewState.currentTrackTitle == "02-second.wav" &&
            player.contentViewState.isPlaying
        }

        #expect(player.contentViewState.playlistTrackPosition == "2 of 2")
        #expect(player.contentViewState.isPlaying)
    }

    @Test("Queued samples cannot undo a seek in either direction", arguments: [true, false])
    func queuedProgressAcrossSeek(forward: Bool) async throws {
        let url = URL(fileURLWithPath: "/tmp/seek.wav")
        let tracker = RecordingPlaybackProgressTracker()
        let players = RecordingPlayerFactory()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: RoutingStubTrackLoader(
                dataByURL: [url: Self.loadedData(for: url, duration: 180)]
            )),
            progressTracker: tracker,
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFile(url: url, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        let player = try #require(players.latestPlayer)
        let stream = try #require(tracker.streamContinuation)
        let target = forward ? 80.0 : 20.0
        player.currentTime = 50
        stream.yield(.progress(50))
        controller.send(.seek(to: target))
        #expect(store.currentTime == target)

        // Advance the player slightly before the queued tick can be consumed.
        player.currentTime = target + 0.25
        try await waitUntil { store.currentTime != target }
        let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
        #expect(store.contentViewState(sampleRateBanner: banner).currentTime == target + 0.25)
        player.currentTime = target + 0.5
        controller.send(.skipForward)
        #expect(player.currentTime == target + 10.5)
        player.currentTime = target + 11
        controller.send(.togglePlayPause)
        #expect(store.currentTime == target + 11)
        #expect(!store.isPlaying)
    }

    @Test("Immediate transport after replay uses the rewound playhead")
    func replayBeforeFirstProgressTick() async throws {
        let url = URL(fileURLWithPath: "/tmp/replay.wav")
        let tracker = RecordingPlaybackProgressTracker()
        let players = RecordingPlayerFactory()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: RoutingStubTrackLoader(
                dataByURL: [url: Self.loadedData(for: url, duration: 180)]
            )),
            progressTracker: tracker,
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )
        controller.send(.loadFile(url: url, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        let player = try #require(players.latestPlayer)

        for action in [PlaybackCommand.skipBackward, .skipForward, .togglePlayPause] {
            player.currentTime = 180
            tracker.streamContinuation?.yield(.finished)
            try await waitUntil { store.isFinished }
            controller.send(.togglePlayPause)
            await controller.waitForCurrentActivity()
            #expect(store.currentTime == 0)
            controller.send(action)
            let expected: Double = if case .skipForward = action { 10 } else { 0 }
            #expect(store.currentTime == expected)
            #expect(player.currentTime == expected)
        }
        #expect(!store.isPlaying)
    }

    @Test("Seeking backward from finished state resumes from the seeked position on play")
    func seekingFromFinishedResumesFromSeekedPosition() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/finished-seek.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let players = RecordingPlayerFactory()
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    trackURL: LoadedAudioData(
                        data: WaveData.make(),
                        fileName: "finished-seek.wav",
                        fileExtension: "wav",
                        displayTitle: "Finished Seek",
                        sampleRate: 44_100,
                        duration: 10
                    )
                ])
            ),
            progressTracker: progressTracker,
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        try await waitUntil { progressTracker.streamContinuation != nil }

        progressTracker.streamContinuation?.yield(.finished)
        try await waitUntil { stateStore.isFinished }

        // User seeks backward while finished, then presses Play.
        controller.send(.seek(to: 4))
        #expect(stateStore.currentTime == 4)
        #expect(!stateStore.isFinished)

        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()

        #expect(stateStore.isPlaying)
        #expect(players.lastPlayStartTime == 4)
        #expect(stateStore.currentTime == 4)
    }

    @Test("Playback failure event stops lifetime tasks, exits playing, and surfaces an error")
    func playbackFailureEventExitsPlayingAndSurfacesError() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/interrupt.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    trackURL: Self.loadedData(for: trackURL)
                ])
            ),
            progressTracker: progressTracker,
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        try await waitUntil { progressTracker.streamContinuation != nil }

        let stopsBeforeFailure = progressTracker.stopCallCount
        progressTracker.streamContinuation?.yield(.failed("Audio hardware disconnected"))
        try await waitUntil { !stateStore.isPlaying && stateStore.hasError }

        #expect(progressTracker.stopCallCount > stopsBeforeFailure)
        #expect(!stateStore.isPlaying)
        #expect(stateStore.hasError)
        #expect(stateStore.errorMessage?.contains("Audio hardware disconnected") == true)
        #expect(stateStore.currentAudioInfo != nil)
    }

    @Test("Command capabilities update on load and stay quiet during 10 Hz progress ticks")
    func commandCapabilitiesDoNotInvalidateOnProgressUpdates() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/single.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        #expect(player.commandCapabilities.canTogglePlayPause == false)
        #expect(player.commandCapabilities.canRevealCurrentTrackInFinder == false)

        player.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.commandCapabilities.canTogglePlayPause == true)
        #expect(player.commandCapabilities.canRevealCurrentTrackInFinder == true)
        #expect(player.contentViewState.isPlaying == true)
        try await waitUntil { progressTracker.streamContinuation != nil }

        let didInvalidateCapabilities = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.commandCapabilities
        } onChange: {
            didInvalidateCapabilities.withLock { $0 = true }
        }

        progressTracker.advance(to: 0.25)
        try await waitUntil { player.contentViewState.currentTime == 0.25 }

        #expect(didInvalidateCapabilities.withLock { $0 } == false)
        player.send(.stop)
    }

    @Test("Replacing a playlist cancels previous playlist title loading and suppresses stale titles")
    func replacingPlaylistCancelsPreviousTitleLoadingAndSuppressesStaleTitles() async throws {
        let folderA = try TemporaryFolder.make()
        let folderB = try TemporaryFolder.make()
        defer {
            try? TemporaryFolder.remove(folderA)
            try? TemporaryFolder.remove(folderB)
        }

        let trackA1 = folderA.appending(path: "01-a.wav")
        let trackA2 = folderA.appending(path: "02-a.wav")
        let trackB1 = folderB.appending(path: "01-b.wav")
        let trackB2 = folderB.appending(path: "02-b.wav")
        try TemporaryFolder.writeWaveFile(at: trackA1)
        try TemporaryFolder.writeWaveFile(at: trackA2)
        try TemporaryFolder.writeWaveFile(at: trackB1)
        try TemporaryFolder.writeWaveFile(at: trackB2)

        let titleReader = GatedTransitionTitleReader(titlesByURL: [
            trackA2: "Stale A2 Title",
            trackB2: "Fresh B2 Title"
        ])
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    trackA1: Self.loadedData(for: trackA1),
                    trackA2: Self.loadedData(for: trackA2),
                    trackB1: Self.loadedData(for: trackB1),
                    trackB2: Self.loadedData(for: trackB2)
                ]),
                titleReader: titleReader
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFolder(url: folderA, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        await titleReader.waitUntilStarted(for: trackA2)

        // Replace with folder B while folder A's title loading is still in flight.
        controller.send(.loadFolder(url: folderB, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        await titleReader.waitUntilStarted(for: trackB2)

        // Release both: stale A2 must not enter the cache; fresh B2 must populate.
        await titleReader.release(trackA2)
        await titleReader.release(trackB2)
        await controller.waitForPlaylistTitleLoading()

        #expect(stateStore.sessionState.displayTitlesByTrackURL[trackA2] == nil)
        #expect(
            stateStore.sessionState.displayTitlesByTrackURL.first(where: {
                canonicalTestFileURL($0.key) == canonicalTestFileURL(trackB2)
            })?.value == "Fresh B2 Title"
        )
    }

    @Test("Failed replacement load preserves active playlist and allows its title loading to complete")
    func failedReplacementLoadPreservesInFlightPlaylistTitleLoading() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }

        let firstTrack = folder.appending(path: "01-first.wav")
        let secondTrack = folder.appending(path: "02-second.wav")
        let brokenTrack = URL(fileURLWithPath: "/tmp/broken-replacement.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        let titleReader = GatedTransitionTitleReader(titlesByURL: [
            secondTrack: "Preserved Second Title"
        ])
        let stateStore = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [
                    firstTrack: Self.loadedData(for: firstTrack),
                    secondTrack: Self.loadedData(for: secondTrack)
                ]),
                titleReader: titleReader
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        await titleReader.waitUntilStarted(for: secondTrack)

        // Attempt to load a broken single file; fails and keeps the folder playlist active.
        controller.send(.loadFile(url: brokenTrack, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.hasError)

        // Release secondTrack's title read: it should still populate the preserved playlist.
        await titleReader.release(secondTrack)
        await controller.waitForPlaylistTitleLoading()

        #expect(
            stateStore.sessionState.displayTitlesByTrackURL.first(where: {
                canonicalTestFileURL($0.key) == canonicalTestFileURL(secondTrack)
            })?.value == "Preserved Second Title"
        )
    }

    private static let defaultDeviceInfo = AudioDeviceInfo(
        name: "Test Device",
        currentSampleRate: 44_100,
        supportedSampleRates: [44_100]
    )

    private static func loadedData(for url: URL, duration: Double = 1) -> LoadedAudioData {
        LoadedAudioData(
            data: WaveData.make(),
            fileName: url.lastPathComponent,
            fileExtension: "wav",
            displayTitle: url.lastPathComponent,
            sampleRate: 44_100,
            duration: duration
        )
    }
}

/// Model a filesystem scan that returns results even after cancellation.
private nonisolated final class HeldFolderScan: AudioPlaylistFolderScanning {
    let pending = OSAllocatedUnfairLock<CheckedContinuation<[URL], Never>?>(initialState: nil)

    func scan(folderURL: URL) async throws -> [URL] {
        await withCheckedContinuation { continuation in
            pending.withLock { $0 = continuation }
        }
    }
}

/// Lets a test suspend one `fetchHardwareInfo` call at a controlled point
/// and resume it later, simulating a slow hardware query.
@MainActor
private final class HardwareFetchGate {
    private var pending: [CheckedContinuation<AudioDeviceInfo?, Never>] = []
    private var armed = false
    private(set) var blockedCallCount = 0

    func armNextCall() {
        armed = true
    }

    func fetch() async -> AudioDeviceInfo? {
        let info = AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100]
        )
        guard armed else { return info }
        armed = false
        blockedCallCount += 1
        return await withCheckedContinuation { pending.append($0) }
    }

    func release() {
        let info = AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: 44_100,
            supportedSampleRates: [44_100]
        )
        pending.forEach { $0.resume(returning: info) }
        pending.removeAll()
    }
}

private final class GatedErrorThenSuccessTrackLoader: AudioTrackLoading, @unchecked Sendable {
    private let brokenURL: URL
    private let goodURL: URL
    private let lock = NSLock()
    private var brokenContinuation: CheckedContinuation<LoadedAudioData, Error>?
    private var goodContinuation: CheckedContinuation<LoadedAudioData, Error>?
    private var startedBroken = false
    private var startedGood = false

    init(brokenURL: URL, goodURL: URL) {
        self.brokenURL = canonicalTestFileURL(brokenURL)
        self.goodURL = canonicalTestFileURL(goodURL)
    }

    var didStartBrokenLoad: Bool {
        lock.lock()
        defer { lock.unlock() }
        return startedBroken
    }

    var didStartGoodLoad: Bool {
        lock.lock()
        defer { lock.unlock() }
        return startedGood
    }

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        let canonical = canonicalTestFileURL(url)
        if canonical == brokenURL {
            return try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                startedBroken = true
                brokenContinuation = continuation
                lock.unlock()
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            startedGood = true
            goodContinuation = continuation
            lock.unlock()
        }
    }

    func failBrokenLoadNow(error: any Error = PlaybackError.loadFailed("Corrupt file")) {
        lock.lock()
        let continuation = brokenContinuation
        brokenContinuation = nil
        lock.unlock()
        continuation?.resume(throwing: error)
    }

    func finishGoodLoadNow() {
        lock.lock()
        let continuation = goodContinuation
        goodContinuation = nil
        lock.unlock()
        continuation?.resume(returning: LoadedAudioData(
            data: WaveData.make(),
            fileName: goodURL.lastPathComponent,
            fileExtension: "wav",
            displayTitle: goodURL.lastPathComponent,
            sampleRate: 44_100,
            duration: 1
        ))
    }
}

private final class ToggleableTrackLoader: AudioTrackLoading, @unchecked Sendable {
    private let firstTrack: URL
    private let secondTrack: URL
    private let lock = NSLock()
    private var _allowSecondTrack = false

    init(firstTrack: URL, secondTrack: URL) {
        self.firstTrack = canonicalTestFileURL(firstTrack)
        self.secondTrack = canonicalTestFileURL(secondTrack)
    }

    var allowSecondTrack: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _allowSecondTrack
        }
        set {
            lock.lock()
            _allowSecondTrack = newValue
            lock.unlock()
        }
    }

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        let canonical = canonicalTestFileURL(url)
        if canonical == firstTrack {
            return LoadedAudioData(
                data: WaveData.make(),
                fileName: url.lastPathComponent,
                fileExtension: "wav",
                displayTitle: "First Track",
                sampleRate: 44_100,
                duration: 1
            )
        }

        if canonical == secondTrack && allowSecondTrack {
            return LoadedAudioData(
                data: WaveData.make(),
                fileName: url.lastPathComponent,
                fileExtension: "wav",
                displayTitle: "Second Track",
                sampleRate: 44_100,
                duration: 1
            )
        }

        throw PlaybackError.loadFailed("Unreadable track")
    }
}

private actor GatedTransitionTitleReader: AudioTitleReading {
    private let titlesByURL: [URL: String]
    private var startedURLs: Set<URL> = []
    private var startedWaiters: [URL: [CheckedContinuation<Void, Never>]] = [:]
    private var pendingGates: [URL: CheckedContinuation<Void, Never>] = [:]
    private var releasedURLs: Set<URL> = []

    init(titlesByURL: [URL: String]) {
        self.titlesByURL = Dictionary(
            uniqueKeysWithValues: titlesByURL.map { (canonicalTestFileURL($0.key), $0.value) }
        )
    }

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        let canonical = canonicalTestFileURL(url)
        startedURLs.insert(canonical)
        if let waiters = startedWaiters.removeValue(forKey: canonical) {
            waiters.forEach { $0.resume() }
        }

        if !releasedURLs.contains(canonical) {
            await withCheckedContinuation { continuation in
                pendingGates[canonical] = continuation
            }
        }

        return titlesByURL[canonical] ?? fallbackFileName
    }

    func waitUntilStarted(for url: URL) async {
        let canonical = canonicalTestFileURL(url)
        if startedURLs.contains(canonical) { return }
        await withCheckedContinuation { continuation in
            startedWaiters[canonical, default: []].append(continuation)
        }
    }

    func release(_ url: URL) {
        let canonical = canonicalTestFileURL(url)
        releasedURLs.insert(canonical)
        pendingGates.removeValue(forKey: canonical)?.resume()
    }
}
