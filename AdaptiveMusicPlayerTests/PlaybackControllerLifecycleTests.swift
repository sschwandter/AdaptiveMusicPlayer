import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackController Lifecycle Tests")
@MainActor
struct PlaybackControllerLifecycleTests {
    @Test("controller deallocates while playback is active")
    func controllerDeallocatesDuringActivePlayback() async throws {
        weak var weakController: PlaybackController?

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
                progressTracker: RecordingPlaybackProgressTracker(),
                fetchHardwareInfo: { nil }
            )
            weakController = controller

            controller.send(.loadFile(
                url: URL(fileURLWithPath: "/tmp/lifecycle-test.wav"),
                importerDismissalDelay: .zero
            ))
            await controller.waitForCurrentActivity()

            #expect(stateStore.isPlaying)
        }

        await runPlaybackAndReleaseController()

        #expect(weakController == nil)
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
