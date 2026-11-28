import AdaptiveMusicPlayerCore
import Foundation
import Observation

/// Observable playback view model used by SwiftUI.
/// Projects authoritative reducer-backed session state and forwards user intent
/// as commands into `PlaybackController`.
@MainActor
@Observable
final class AudioPlayer {
    // MARK: - Presentation State

    private let stateStore = PlaybackStateStore()

    // MARK: - Domain State (exposed to UI)

    var volume: Double {
        get { stateStore.sessionState.volume }
        set { send(.setVolume(newValue)) }
    }

    private var isAttemptingPlaybackStart: Bool {
        stateStore.isStartingPlayback
    }

    var contentViewState: ContentViewState {
        stateStore.contentViewState(
            sampleRateBanner: sampleRatePresentation.banner
        )
    }

    var commandCapabilities: PlaybackCommandCapabilities {
        stateStore.commandCapabilities
    }

    private var sampleRatePresentation: SampleRatePresentationOutput {
        stateStore.sampleRatePresentation(
            isAttemptingPlaybackStart: isAttemptingPlaybackStart
        )
    }

    // MARK: - Dependencies

    private let finderItemRevealer: FinderItemRevealing
    private let hardwareMonitor: AudioHardwareMonitor
    @ObservationIgnored
    private let controller: PlaybackController

    // MARK: - Initialization

    init(
        engine: AudioPlaybackEngine = AudioPlaybackEngine(),
        trackPreparer: TrackPreparing? = nil,
        progressTracker: PlaybackProgressTracking = PlaybackProgressTracker(),
        hardwareObserver: AudioHardwareObserving = CoreAudioHardwareObserver(),
        hardwareInfoProvider: AudioHardwareInfoProviding = CoreAudioHardwareInfoProvider(),
        folderScanner: AudioPlaylistFolderScanning = AudioPlaylistFolderScanner(),
        loadFileOperation: LoadFileOperationProtocol = LoadFileOperation(trackLoader: AudioTrackLoader()),
        finderItemRevealer: FinderItemRevealing = FinderItemRevealer()
    ) {
        self.finderItemRevealer = finderItemRevealer
        let hardwareMonitor = AudioHardwareMonitor(
            stateStore: stateStore,
            hardwareObserver: hardwareObserver,
            hardwareInfoProvider: hardwareInfoProvider
        )
        self.hardwareMonitor = hardwareMonitor

        let resolvedPreparer = trackPreparer ?? TrackPreparationService(
            folderScanner: folderScanner,
            loadFileOperation: loadFileOperation
        )

        self.controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: resolvedPreparer,
            progressTracker: progressTracker,
            fetchHardwareInfo: { [hardwareMonitor] in
                await hardwareMonitor.fetchHardwareInfo()
            }
        )

        hardwareMonitor.startObserving(initialRefresh: true)
    }

    // MARK: - Commands

    func send(_ command: PlaybackCommand) {
        if case .revealCurrentTrackInFinder = command {
            guard let currentTrackURL = stateStore.currentTrackURL else { return }
            finderItemRevealer.revealItem(at: currentTrackURL)
            return
        }

        controller.send(command)
    }

    func waitForCurrentLoad() async {
        await controller.waitForCurrentActivity()
    }
}
