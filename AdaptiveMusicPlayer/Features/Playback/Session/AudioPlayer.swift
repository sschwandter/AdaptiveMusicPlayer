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
        trackLoader: AudioTrackLoading = AudioTrackLoader(),
        titleReader: AudioTitleReading = AVAssetAudioTitleReader(),
        finderItemRevealer: FinderItemRevealing = FinderItemRevealer(),
        startupFolderStore: StartupFolderStore? = nil
    ) {
        let hardwareMonitor = AudioHardwareMonitor(
            stateStore: stateStore,
            hardwareObserver: hardwareObserver,
            hardwareInfoProvider: hardwareInfoProvider
        )
        self.hardwareMonitor = hardwareMonitor

        let resolvedPreparer = trackPreparer ?? TrackPreparationService(
            folderScanner: folderScanner,
            trackLoader: trackLoader,
            titleReader: titleReader
        )

        self.controller = PlaybackController(
            stateStore: stateStore,
            engine: engine,
            trackPreparer: resolvedPreparer,
            progressTracker: progressTracker,
            fetchHardwareInfo: { [hardwareMonitor] in
                await hardwareMonitor.fetchHardwareInfo()
            },
            revealInFinder: { url in
                finderItemRevealer.revealItem(at: url)
            },
            startupFolderStore: startupFolderStore
        )

        hardwareMonitor.startObserving(initialRefresh: true)
    }

    // MARK: - Commands

    func send(_ command: PlaybackCommand) {
        controller.send(command)
    }

    func waitForCurrentLoad() async {
        await controller.waitForCurrentActivity()
    }

    func waitForPlaylistTitleLoading() async {
        await controller.waitForPlaylistTitleLoading()
    }
}
