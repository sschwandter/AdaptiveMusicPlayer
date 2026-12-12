import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackController Lifecycle Tests")
@MainActor
struct PlaybackControllerLifecycleTests {
    @Test("Disposing the owner during load or autoplay cancels the suspended transition",
          arguments: [false, true])
    func disposeWhileSuspended(duringStartup: Bool) async throws {
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer)
        let preparer = TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100))
        var pending: CheckedContinuation<Void, Never>?
        var cancelled: Bool?
        var reads = 0
        var owner: PlaybackController? = PlaybackController(
            stateStore: store, engine: engine, trackPreparer: preparer,
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: {
                reads += 1
                if reads == (duringStartup ? 2 : 1) {
                    await withCheckedContinuation { pending = $0 }
                    cancelled = Task.isCancelled
                }
                return nil
            }
        )
        weak let released = owner
        owner?.send(.loadFile(url: URL(fileURLWithPath: "/tmp/old.wav"), importerDismissalDelay: .zero))
        try await waitUntil { pending != nil }
        #expect(store.isStartingPlayback == duringStartup)
        #expect(engine.hasActivePlayer == duringStartup)
        owner = nil
        #expect(released == nil)

        let replacement = PlaybackController(
            stateStore: store, engine: engine, trackPreparer: preparer,
            progressTracker: RecordingPlaybackProgressTracker(), fetchHardwareInfo: { nil }
        )
        replacement.send(.loadFile(url: URL(fileURLWithPath: "/tmp/new.wav"), importerDismissalDelay: .zero))
        await replacement.waitForCurrentActivity()
        pending?.resume()
        try await waitUntil { cancelled != nil }
        #expect(cancelled == true)
        #expect(store.currentFileName == "new.wav")
        #expect(engine.currentAudioInfo?.fileName == "new.wav")
        #expect(players.playCount == 1)
        #expect(store.isPlaying)
    }

    @Test("controller deallocates while playback is active")
    func controllerDeallocatesDuringActivePlayback() async throws {
        weak var weakController: PlaybackController?
        let tracker = RecordingPlaybackProgressTracker()

        // Scope the controller in a helper so releasing the last strong
        // reference happens mid-playback, like a window closing during a track.
        func runPlaybackAndReleaseController() async {
            let stateStore = PlaybackStateStore()
            let engine = AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            )
            let controller = PlaybackController(
                stateStore: stateStore,
                engine: engine,
                trackPreparer: TrackPreparationService(
                    trackLoader: StubTrackLoader(sampleRate: 44_100)
                ),
                progressTracker: tracker,
                fetchHardwareInfo: { nil }
            )
            weakController = controller

            controller.send(.loadFile(
                url: URL(fileURLWithPath: "/tmp/lifecycle-test.wav"),
                importerDismissalDelay: .zero
            ))
            await controller.waitForCurrentActivity()

            #expect(stateStore.isPlaying)
            #expect(tracker.trackedPlayer != nil)
        }

        await runPlaybackAndReleaseController()

        #expect(weakController == nil)
        #expect(tracker.trackedPlayer == nil)
        #expect(tracker.streamContinuation == nil)
    }

    @Test("Releasing playback during a hardware poll cancels it and discards its late result")
    func releaseDuringHardwareRead() async throws {
        let store = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        var pending: CheckedContinuation<Void, Never>?
        var cancelled = false
        var lifetime: PlaybackLifetime? = PlaybackLifetime(
            progressTracker: RecordingPlaybackProgressTracker(),
            stateStore: store,
            fetchHardwareInfo: {
                await withCheckedContinuation { pending = $0 }
                cancelled = Task.isCancelled
                return AudioDeviceInfo(name: "Stale", currentSampleRate: 44_100, supportedSampleRates: [44_100])
            },
            hardwareRefreshInterval: .milliseconds(1)
        )
        weak let owner = lifetime
        lifetime?.start(engine: engine, startPlaying: {}, onEvent: { _ in })
        try await waitUntil { pending != nil }
        lifetime = nil
        #expect(owner == nil)
        pending?.resume()
        try await waitUntil { cancelled }
        #expect(store.hardwareDeviceName != "Stale")
    }

    @Test("controller deallocates while background playlist title loading is in flight")
    func controllerDeallocatesDuringPlaylistTitleLoading() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }

        let firstTrack = folder.appending(path: "01-first.wav")
        let secondTrack = folder.appending(path: "02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        weak var weakController: PlaybackController?
        let titleReader = BlockingLifecycleTitleReader()

        func runTitleLoadingAndReleaseController() async {
            let stateStore = PlaybackStateStore()
            let engine = AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            )
            let controller = PlaybackController(
                stateStore: stateStore,
                engine: engine,
                trackPreparer: TrackPreparationService(
                    trackLoader: StubTrackLoader(sampleRate: 44_100),
                    titleReader: titleReader
                ),
                progressTracker: RecordingPlaybackProgressTracker(),
                fetchHardwareInfo: { nil }
            )
            weakController = controller

            controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
            await controller.waitForCurrentActivity()
            await titleReader.waitUntilStarted()
        }

        await runTitleLoadingAndReleaseController()

        #expect(weakController == nil)
        await titleReader.waitUntilCancelled()
        #expect(await titleReader.didObserveCancellation())
    }
}

private actor BlockingLifecycleTitleReader: AudioTitleReading {
    private var started = false
    private var observedCancellation = false
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        started = true
        do {
            try await Task.sleep(for: .seconds(5))
        } catch is CancellationError {
            observedCancellation = true
            cancellationWaiters.forEach { $0.resume() }
            cancellationWaiters.removeAll()
        } catch {}
        return fallbackFileName
    }

    func waitUntilStarted() async {
        while !started {
            await Task.yield()
        }
    }

    func waitUntilCancelled() async {
        guard !observedCancellation else { return }
        await withCheckedContinuation { cancellationWaiters.append($0) }
    }

    func didObserveCancellation() -> Bool {
        observedCancellation
    }
}
