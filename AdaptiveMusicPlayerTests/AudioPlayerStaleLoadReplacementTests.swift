import Testing
import Foundation
import Observation
import os
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("Session Controller Transition & Ownership Tests", .serialized)
@MainActor
struct AudioPlayerStaleLoadReplacementTests {
    @Test("A load replaced during hardware fetch publishes no stale status and starts no stale playback")
    func replacedLoadDoesNotPublishStaleReadyStatusOrAutoplay() async throws {
        let folderURL = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folderURL) }

        let firstTrack = folderURL.appending(path: "01-first.wav")
        let secondTrack = folderURL.appending(path: "02-second.wav")
        let replacementTrack = URL(fileURLWithPath: "/tmp/replacement.wav")

        let gate = HardwareFetchGate()
        let stateStore = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: SucceedingPlaybackControlOperation(),
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [firstTrack, secondTrack]),
                loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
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
        controller.send(.navigatePlaylist(next: true, autoplay: true))
        try await waitUntil { gate.blockedCallCount == 1 }

        controller.send(.loadFile(url: replacementTrack, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.currentTrackURL == replacementTrack)
        let statusAfterReplacement = stateStore.statusMessage

        // Resume the stale fetch: it must not commit the stale track, publish
        // stale ready status, or start autoplay.
        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(controller.isStartingPlayback == false)
        #expect(stateStore.isPlaying == false)
        #expect(stateStore.statusMessage == statusAfterReplacement)
        #expect(stateStore.currentTrackURL == replacementTrack)
    }

    @Test("A playback start cancelled during hardware fetch does not start playback or overwrite status")
    func playbackStartCancelledDuringHardwareFetchDoesNotPlayOrOverwriteStatus() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/track.wav")
        let gate = HardwareFetchGate()
        let stateStore = AudioPlayerStateStore()
        let playbackControl = RecordingPlaybackControlOperation()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: playbackControl,
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
                    trackURL: Self.loadedData(for: trackURL)
                ])
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { await gate.fetch() }
        )

        controller.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        gate.armNextCall()
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blockedCallCount == 1 }

        // User hits Stop while startup is suspended fetching hardware info.
        controller.send(.stop)
        #expect(stateStore.statusMessage == "Stopped")
        #expect(stateStore.sessionState.activity == .idle)

        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(playbackControl.playCount == 0)
        #expect(stateStore.isPlaying == false)
        #expect(stateStore.statusMessage == "Stopped")
        #expect(stateStore.sessionState.activity == .idle)
    }

    @Test("A stale load throwing a read error cannot clobber an active replacement load")
    func staleLoadErrorDoesNotClobberActiveReplacementLoad() async throws {
        let brokenURL = URL(fileURLWithPath: "/tmp/broken-slow.wav")
        let goodURL = URL(fileURLWithPath: "/tmp/good-slow.wav")

        let loadOperation = GatedErrorThenSuccessLoadFileOperation(
            brokenURL: brokenURL,
            goodURL: goodURL
        )
        let stateStore = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: SucceedingPlaybackControlOperation(),
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(loadFileOperation: loadOperation),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFile(url: brokenURL, importerDismissalDelay: .zero))
        try await waitUntil { loadOperation.didStartBrokenLoad }

        // Replace with a valid load while the broken load is still in flight.
        controller.send(.loadFile(url: goodURL, importerDismissalDelay: .zero))
        try await waitUntil { loadOperation.didStartGoodLoad }

        // Make the stale broken load throw a non-cancellation error while the good load is active.
        loadOperation.failBrokenLoadNow()
        try await Task.sleep(for: .milliseconds(30))

        #expect(stateStore.hasError == false)
        #expect(stateStore.isLoading == true)

        // Complete the replacement load.
        loadOperation.finishGoodLoadNow()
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
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                syncSampleRateOperation: DelayedSyncSampleRateOperation(delay: .milliseconds(200)),
                sampleRateManager: StubSampleRateManager()
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(
                deviceInfo: AudioDeviceInfo(
                    name: "Test Device",
                    currentSampleRate: 44_100,
                    supportedSampleRates: [44_100, 96_000]
                )
            ),
            loadFileOperation: StubLoadFileOperation(sampleRate: 96_000)
        )

        player.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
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

        let loadOperation = ToggleableTrackLoadOperation(
            firstTrack: firstTrack,
            secondTrack: secondTrack
        )
        let stateStore = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: SucceedingPlaybackControlOperation(),
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: DelayedFolderScanner(delay: 0, tracks: [firstTrack, secondTrack]),
                loadFileOperation: loadOperation
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(stateStore.currentTrackURL == firstTrack)
        #expect(stateStore.playlistSession?.currentIndex == 0)

        // Selecting the broken second track fails; committed playlist & current track stay on track 1.
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(stateStore.hasError)
        #expect(stateStore.currentTrackURL == firstTrack)
        #expect(stateStore.playlistSession?.currentIndex == 0)
        #expect(stateStore.playlistSession?.trackCount == 2)
        #expect(stateStore.currentDisplayTitle == "First Track")

        // Retrying track 2 once readable succeeds because committed index never falsely moved to 1.
        loadOperation.allowSecondTrack = true
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(stateStore.hasError == false)
        #expect(stateStore.currentTrackURL == secondTrack)
        #expect(stateStore.playlistSession?.currentIndex == 1)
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
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                sampleRateManager: StubSampleRateManager()
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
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
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                sampleRateManager: StubSampleRateManager()
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
                firstTrack: Self.loadedData(for: firstTrack),
                secondTrack: Self.loadedData(for: secondTrack)
            ])
        )

        player.send(.loadFolder(url: folderURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        player.send(.togglePlayPause)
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

    @Test("Seeking backward from finished state resumes from the seeked position on play")
    func seekingFromFinishedResumesFromSeekedPosition() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/finished-seek.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let playbackControl = RecordingPlaybackControlOperation()
        let stateStore = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: playbackControl,
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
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

        controller.send(.togglePlayPause)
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
        #expect(playbackControl.lastPlayIsAtEnd == false)
    }

    @Test("Playback failure event stops lifetime tasks, exits playing, and surfaces an error")
    func playbackFailureEventExitsPlayingAndSurfacesError() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/interrupt.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let stateStore = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: SucceedingPlaybackControlOperation(),
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: TrackPreparationService(
                loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [
                    trackURL: Self.loadedData(for: trackURL)
                ])
            ),
            progressTracker: progressTracker,
            fetchHardwareInfo: { Self.defaultDeviceInfo }
        )

        controller.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        try await waitUntil { progressTracker.streamContinuation != nil }

        let stopsBeforeFailure = progressTracker.stopCallCount
        progressTracker.streamContinuation?.yield(.failed("Audio hardware disconnected"))
        try await waitUntil { !stateStore.isPlaying && stateStore.hasError }

        #expect(progressTracker.stopCallCount > stopsBeforeFailure)
        #expect(!stateStore.isPlaying)
        #expect(stateStore.hasError)
        #expect(stateStore.statusMessage.contains("Audio hardware disconnected"))
        #expect(stateStore.currentAudioInfo != nil)
    }

    @Test("Command capabilities update on load and stay quiet during 10 Hz progress ticks")
    func commandCapabilitiesDoNotInvalidateOnProgressUpdates() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/single.wav")
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                sampleRateManager: StubSampleRateManager()
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            loadFileOperation: StubLoadFileOperation(sampleRate: 44_100)
        )

        #expect(player.commandCapabilities.canTogglePlayPause == false)
        #expect(player.commandCapabilities.canRevealCurrentTrackInFinder == false)

        player.send(.loadFile(url: trackURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.commandCapabilities.canTogglePlayPause == true)
        #expect(player.commandCapabilities.canRevealCurrentTrackInFinder == true)

        player.send(.togglePlayPause)
        await player.waitForCurrentLoad()
        try await waitUntil { progressTracker.streamContinuation != nil }

        let didInvalidateCapabilities = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.commandCapabilities
        } onChange: {
            didInvalidateCapabilities.withLock { $0 = true }
        }

        progressTracker.streamContinuation?.yield(.progress(0.25))
        try await waitUntil { player.contentViewState.currentTime == 0.25 }

        #expect(didInvalidateCapabilities.withLock { $0 } == false)
        player.send(.stop)
    }

    private static let defaultDeviceInfo = AudioDeviceInfo(
        name: "Test Device",
        currentSampleRate: 44_100,
        supportedSampleRates: [44_100]
    )

    private static func loadedData(for url: URL) -> LoadedAudioData {
        LoadedAudioData(
            data: WaveData.make(),
            fileName: url.lastPathComponent,
            fileExtension: "wav",
            displayTitle: url.lastPathComponent,
            sampleRate: 44_100,
            duration: 1
        )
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

private final class GatedErrorThenSuccessLoadFileOperation: LoadFileOperationProtocol, @unchecked Sendable {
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

    func execute(from url: URL) async throws -> LoadedAudioData {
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

    func failBrokenLoadNow() {
        lock.lock()
        let continuation = brokenContinuation
        brokenContinuation = nil
        lock.unlock()
        continuation?.resume(throwing: PlaybackError.loadFailed("Corrupt file"))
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

private final class ToggleableTrackLoadOperation: LoadFileOperationProtocol, @unchecked Sendable {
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

    func execute(from url: URL) async throws -> LoadedAudioData {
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
