import Testing
import Foundation
import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("Playback Regression Tests")
@MainActor
struct PlaybackRegressionTests {
    @Test("Pause cancels startup while startup is fetching hardware info")
    func pauseWhileStartupHardwareFetchIsPending() async throws {
        let gate = PlaybackHardwareFetchGate()
        let operation = RecordingRegressionPlaybackOperation()
        let (controller, state) = makeController(
            operation: operation,
            fetchHardwareInfo: { await gate.fetch() }
        )
        controller.send(.loadFile(url: trackURL("first"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        gate.armed = true
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blocked }
        #expect(controller.isStartingPlayback)

        controller.send(.togglePlayPause)
        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(!state.isPlaying)
        #expect(!controller.isStartingPlayback)
        #expect(operation.playCount == 0)
        #expect(state.statusMessage == "Paused")
        controller.send(.stop)
    }

    @Test("Stale startup completion leaves a replacement load's controls disabled")
    func staleStartupMustNotClearReplacementLoading() async throws {
        let gate = PlaybackHardwareFetchGate()
        let (controller, state) = makeController(fetchHardwareInfo: { await gate.fetch() })
        controller.send(.loadFile(url: trackURL("first"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        gate.armed = true
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blocked }

        controller.send(.loadFile(url: trackURL("second"), importerDismissalDelay: .milliseconds(500)))
        #expect(state.isLoading)
        gate.release()
        // Let the cancelled startup unwind while the new load is still waiting.
        try await Task.sleep(for: .milliseconds(50))

        #expect(state.isLoading)
        #expect(state.statusMessage == "Loading file...")
        await controller.waitForCurrentActivity()
    }

    @Test("A cancelled load's late failure cannot change newer playback")
    func staleLoadFailureMustNotDowngradeNewPlayback() async throws {
        let loader = GatedFailureLoadOperation()
        let (controller, state) = makeController(loader: loader)
        controller.send(.loadFile(url: trackURL("broken"), importerDismissalDelay: .zero))
        await loader.waitUntilBlocked()

        controller.send(.loadFile(url: trackURL("good"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        #expect(state.isPlaying)

        await loader.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(state.isPlaying)
        #expect(state.currentFileName == "good.wav")
        controller.send(.stop)
    }

    @Test("Failed file replacement preserves the URL of the loaded audio")
    func failedReplacementMustKeepCurrentURLConsistent() async {
        let good = trackURL("good")
        let (controller, state) = makeController(
            loader: RoutingStubLoadFileOperation(dataByURL: [good: regressionAudioData(good)])
        )
        controller.send(.loadFile(url: good, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.loadFile(url: trackURL("bad"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        #expect(state.currentFileName == good.lastPathComponent)
        #expect(state.currentTrackURL == good)
    }

    @Test("Failed playlist selection preserves the active index and metadata")
    func failedPlaylistSelectionPreservesLoadedSession() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let tracks = ["01-first.wav", "02-broken.wav"].map { folder.appending(path: $0) }
        let (controller, state) = makeController(
            loader: RoutingStubLoadFileOperation(dataByURL: [tracks[0]: regressionAudioData(tracks[0])]),
            scanner: DelayedFolderScanner(delay: 0, tracks: tracks)
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(state.currentTrackURL == tracks[0])
        #expect(state.playlistSession?.currentIndex == 0)
        #expect(state.playlistSession?.canMoveToNextTrack == true)
        #expect(state.currentDisplayTitle == tracks[0].lastPathComponent)
    }

    @Test("Failed first load does not commit a playlist")
    func failedFirstLoadHasNoCurrentTrack() async {
        let (controller, state) = makeController(loader: RoutingStubLoadFileOperation(dataByURL: [:]))
        controller.send(.loadFile(url: trackURL("bad"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        #expect(state.currentTrackURL == nil)
        #expect(state.playlistSession == nil)
        #expect(state.currentAudioInfo == nil)
        #expect(!state.isLoading)
    }

    @Test("Seeking or skipping backward from finished preserves the new position", arguments: [false, true])
    func seekingBackFromFinishedMustNotRewindOnPlay(skipBackward: Bool) async throws {
        let operation = RecordingRegressionPlaybackOperation()
        let progressTracker = RecordingPlaybackProgressTracker()
        let url = trackURL("good")
        let state = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: operation,
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: state,
            engine: engine,
            trackPreparer: TrackPreparationService(
                loadFileOperation: RoutingStubLoadFileOperation(dataByURL: [url: regressionAudioData(url)])
            ),
            progressTracker: progressTracker,
            fetchHardwareInfo: { defaultDeviceInfo }
        )

        controller.send(.loadFile(url: url, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        try await waitUntil { progressTracker.streamContinuation != nil }

        progressTracker.streamContinuation?.yield(.finished)
        try await waitUntil { state.isFinished }

        if skipBackward {
            controller.send(.skipBackward)
        } else {
            controller.send(.seek(to: 5))
        }
        let expectedTime = state.currentTime

        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()

        #expect(!operation.lastWasAtEnd)
        #expect(abs(operation.lastStartTime - expectedTime) < 0.001)
        #expect(operation.lastStartTime > 0)
        controller.send(.stop)
    }

    @Test("A completed sample-rate attempt displays resampling rather than switching")
    func settledMismatchMustNotClaimSwitching() {
        let output = SampleRatePresenter().build(from: SampleRatePresentationInput(
            fileSampleRate: 96_000,
            hardwareSampleRate: 44_100,
            hardwareDeviceName: "DAC",
            supportedHardwareSampleRates: [44_100, 96_000],
            hasError: false,
            statusMessage: "",
            isPlaying: true,
            isAttemptingPlaybackStart: false
        ))

        #expect(output.banner.title == "Resampling")
        #expect(output.banner.style == .resampling)
        #expect(output.banner.helpText.contains("Playback is being resampled."))
    }

    @Test("The player leaves the switching banner after hardware refuses a rate")
    func refusedSampleRateShowsResamplingAfterStartup() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                syncSampleRateOperation: RefusingSampleRateOperation(),
                sampleRateManager: StubSampleRateManager()
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(deviceInfo: AudioDeviceInfo(
                name: "DAC",
                currentSampleRate: 44_100,
                supportedSampleRates: [44_100, 96_000]
            )),
            loadFileOperation: StubLoadFileOperation(sampleRate: 96_000)
        )
        player.send(.loadFile(url: trackURL("good"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.togglePlayPause)
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.isPlaying)
        #expect(player.contentViewState.sampleRateBanner.title == "Resampling")
        #expect(player.contentViewState.sampleRateBanner.style == .resampling)
        player.send(.stop)
    }

    @Test("Replacing a pending playlist selection preserves autoplay", arguments: [0, 2])
    func rapidPlaylistSelectionMustPreserveAutoplay(finalIndex: Int) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let tracks = ["01-first.wav", "02-second.wav", "03-third.wav"].map { folder.appending(path: $0) }
        let (controller, state) = makeController(
            loader: DelayedPlaylistLoadOperation(),
            scanner: DelayedFolderScanner(delay: 0, tracks: tracks)
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        #expect(state.isPlaying)

        controller.send(.selectPlaylistTrack(index: 1))
        #expect(state.isLoading)
        #expect(state.currentTrackURL == tracks[0])

        controller.send(.selectPlaylistTrack(index: finalIndex))
        await controller.waitForCurrentActivity()

        #expect(state.currentTrackURL == tracks[finalIndex])
        #expect(state.isPlaying)
        controller.send(.stop)
    }

    private func makeController(
        loader: any LoadFileOperationProtocol = StubLoadFileOperation(sampleRate: 44_100),
        operation: any PlaybackControlOperationProtocol = RecordingRegressionPlaybackOperation(),
        scanner: any AudioPlaylistFolderScanning = AudioPlaylistFolderScanner(),
        fetchHardwareInfo: @escaping @MainActor () async -> AudioDeviceInfo? = { defaultDeviceInfo }
    ) -> (AudioPlayerSessionController, AudioPlayerStateStore) {
        let state = AudioPlayerStateStore()
        let engine = AudioPlaybackEngine(
            playbackControlOperation: operation,
            sampleRateManager: StubSampleRateManager()
        )
        let controller = AudioPlayerSessionController(
            stateStore: state,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: scanner,
                loadFileOperation: loader
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: fetchHardwareInfo
        )
        return (controller, state)
    }

    private func trackURL(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name).wav")
    }
}

private let defaultDeviceInfo = AudioDeviceInfo(
    name: "Test Device",
    currentSampleRate: 44_100,
    supportedSampleRates: [44_100]
)

@MainActor
private final class PlaybackHardwareFetchGate {
    var armed = false
    private(set) var blocked = false
    private var continuation: CheckedContinuation<AudioDeviceInfo?, Never>?

    func fetch() async -> AudioDeviceInfo? {
        guard armed else { return defaultDeviceInfo }
        armed = false
        blocked = true
        return await withCheckedContinuation { continuation = $0 }
    }

    func release() {
        continuation?.resume(returning: defaultDeviceInfo)
        continuation = nil
    }
}

/// Playback operations are synchronous and invoked by the main-actor engine.
private final class RecordingRegressionPlaybackOperation: PlaybackControlOperationProtocol, @unchecked Sendable {
    private(set) var playCount = 0
    private(set) var pauseCount = 0
    private(set) var lastWasAtEnd = false
    private(set) var lastStartTime = 0.0

    func play(player: AVAudioPlayer, isAtEnd: Bool) throws {
        playCount += 1
        lastWasAtEnd = isAtEnd
        if isAtEnd { player.currentTime = 0 }
        lastStartTime = player.currentTime
    }

    func pause(player: AVAudioPlayer) {
        pauseCount += 1
    }

    func stop(player: AVAudioPlayer) {
        player.currentTime = 0
    }
}

private actor GatedFailureLoadOperation: LoadFileOperationProtocol {
    private var continuation: CheckedContinuation<Void, Never>?
    private var blockedWaiters: [CheckedContinuation<Void, Never>] = []

    func execute(from url: URL) async throws -> LoadedAudioData {
        if url.lastPathComponent == "broken.wav" {
            await withCheckedContinuation {
                continuation = $0
                blockedWaiters.forEach { $0.resume() }
                blockedWaiters.removeAll()
            }
            // Simulate I/O that completes with an error despite cancellation.
            throw PlaybackError.loadFailed("I/O failed after replacement")
        }
        return regressionAudioData(url)
    }

    func waitUntilBlocked() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { blockedWaiters.append($0) }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private struct DelayedPlaylistLoadOperation: LoadFileOperationProtocol {
    func execute(from url: URL) async throws -> LoadedAudioData {
        if url.lastPathComponent == "02-second.wav" {
            try await Task.sleep(for: .seconds(1))
        }
        return regressionAudioData(url)
    }
}

private struct RefusingSampleRateOperation: SyncSampleRateOperationProtocol {
    func execute(audioInfo: AudioInfo, sampleRateManager: SampleRateManaging) async throws {
        throw SampleRateManagerError.settlingTimedOut(targetRate: audioInfo.sampleRate, currentRate: 44_100)
    }
}

private func regressionAudioData(_ url: URL) -> LoadedAudioData {
    LoadedAudioData(
        data: WaveData.make(frameCount: 44_100 * 20),
        fileName: url.lastPathComponent,
        fileExtension: "wav",
        displayTitle: url.lastPathComponent,
        sampleRate: 44_100,
        duration: 20
    )
}
