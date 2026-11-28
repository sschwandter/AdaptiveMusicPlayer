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
                playbackControlOperation: SucceedingPlaybackControlOperation(),
                sampleRateManager: StubSampleRateManager()
            )
            let controller = PlaybackController(
                stateStore: stateStore,
                engine: engine,
                trackPreparer: TrackPreparationService(
                    loadFileOperation: StubLoadFileOperation(sampleRate: 44_100)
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
}
