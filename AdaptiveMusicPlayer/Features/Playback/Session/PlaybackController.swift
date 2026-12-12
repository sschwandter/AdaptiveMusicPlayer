import AdaptiveMusicPlayerCore
import Foundation

/// Central app-level orchestrator for loading, playlist navigation, playback
/// control, sample-rate startup, and playback lifetime tasks.
///
/// Design invariants:
/// - At most one async transition (load, playback start, or load+autoplay) is
///   active at a time, guarded by a single monotonic `transitionGeneration`.
/// - Entering activity states (`.scanningFolder`, `.loadingTrack`,
///   `.startingPlayback`) are dispatched synchronously before spawning any
///   `Task`, so the UI updates immediately and a task cancelled before it
///   starts exits without re-entering that state.
/// - Async preparation and sample-rate sync never replace `engine`'s player or
///   committed `activePlaylist`; commits happen synchronously on `@MainActor`
///   with zero `await`s after one `isCurrentTransition` check.
@MainActor
final class PlaybackController {
    private enum Constants {
        static let progressUpdateInterval: TimeInterval = 0.1
        static let hardwareRefreshInterval: Duration = .seconds(5)
    }

    private let stateStore: PlaybackStateStore
    private let engine: AudioPlaybackEngine
    private let trackPreparer: TrackPreparing
    private let progressTracker: PlaybackProgressTracking
    private let fetchHardwareInfo: @MainActor () async -> AudioDeviceInfo?
    private let revealInFinder: @MainActor (URL) -> Void

    // Single replaceable async transition slot (load / playback startup)
    private var activeTransitionTask: Task<Void, Never>?
    private var transitionGeneration: UInt64 = 0
    private var activeTransitionAutoplays = false

    // Long-lived tasks owned strictly by the active `.playing` state
    private var progressTrackingTask: Task<Void, Never>?
    private var hardwareRefreshTask: Task<Void, Never>?

    // Background playlist title loading scoped to the committed playlist
    private var playlistTitleLoadingTask: Task<Void, Never>?
    private var playlistTitleLoadingGeneration: UInt64 = 0
    private var playlistTitleLoadingTracks: [URL] = []

    init(
        stateStore: PlaybackStateStore,
        engine: AudioPlaybackEngine,
        trackPreparer: TrackPreparing = TrackPreparationService(),
        progressTracker: PlaybackProgressTracking,
        fetchHardwareInfo: @escaping @MainActor () async -> AudioDeviceInfo?,
        revealInFinder: @escaping @MainActor (URL) -> Void = { _ in }
    ) {
        self.stateStore = stateStore
        self.engine = engine
        self.trackPreparer = trackPreparer
        self.progressTracker = progressTracker
        self.fetchHardwareInfo = fetchHardwareInfo
        self.revealInFinder = revealInFinder
    }

    var isStartingPlayback: Bool {
        stateStore.isStartingPlayback
    }

    func waitForCurrentActivity() async {
        while let task = activeTransitionTask {
            await task.value
        }
    }

    func waitForPlaylistTitleLoading() async {
        while let task = playlistTitleLoadingTask {
            await task.value
        }
    }

    deinit {
        activeTransitionTask?.cancel()
        playlistTitleLoadingTask?.cancel()
        progressTrackingTask?.cancel()
        hardwareRefreshTask?.cancel()
    }

    func send(_ command: PlaybackCommand) {
        switch command {
        case .loadFile(let url, let importerDismissalDelay):
            loadFile(url: url, importerDismissalDelay: importerDismissalDelay)
        case .loadFolder(let url, let importerDismissalDelay):
            loadFolder(url: url, importerDismissalDelay: importerDismissalDelay)
        case .loadDroppedItems(let urls):
            loadDroppedItems(urls: urls)
        case .reportFileSelectionError(let message):
            dispatch(.fileSelectionFailed(message))
        case .togglePlayPause:
            togglePlayPause()
        case .stop:
            stop()
        case .seekStarted:
            dispatch(.seekStarted)
        case .seek(let time):
            seek(to: time)
        case .skipForward:
            skipForward()
        case .skipBackward:
            skipBackward()
        case .navigatePlaylist(let next):
            _ = loadAdjacentTrack(next: next, trigger: .navigatePlaylist)
        case .selectPlaylistTrack(let index):
            selectPlaylistTrack(at: index)
        case .revealCurrentTrackInFinder:
            guard let currentTrackURL = stateStore.currentTrackURL else { return }
            revealInFinder(currentTrackURL)
        case .setVolume(let volume):
            let clampedVolume = engine.setVolume(volume)
            dispatch(.volumeChanged(clampedVolume))
        }
    }

    // MARK: - Loading

    private func loadFile(url: URL, importerDismissalDelay: Duration) {
        startLoadTransition(
            source: .file(url),
            initialPhase: .loadingTrack,
            importerDismissalDelay: importerDismissalDelay,
            trigger: .openFile
        )
    }

    private func loadFolder(url: URL, importerDismissalDelay: Duration) {
        startLoadTransition(
            source: .folder(url),
            initialPhase: .scanningFolder,
            importerDismissalDelay: importerDismissalDelay,
            trigger: .openFolder
        )
    }

    private func loadDroppedItems(urls: [URL]) {
        startLoadTransition(
            source: .droppedItems(urls),
            initialPhase: .scanningFolder,
            importerDismissalDelay: .zero,
            trigger: .dropItems
        )
    }

    @discardableResult
    private func loadAdjacentTrack(next: Bool, trigger: PlaybackLoadTrigger) -> Bool {
        guard let activePlaylist = stateStore.activePlaylist else { return false }

        let nextPlaylist = next
            ? activePlaylist.movingToNextTrack()
            : activePlaylist.movingToPreviousTrack()

        guard let nextPlaylist else { return false }

        startLoadTransition(
            source: .playlistTrack(nextPlaylist),
            initialPhase: .loadingTrack,
            importerDismissalDelay: .zero,
            trigger: trigger
        )
        return true
    }

    private func selectPlaylistTrack(at index: Int) {
        guard let activePlaylist = stateStore.activePlaylist,
              (activePlaylist.currentIndex != index || stateStore.isLoading),
              let nextPlaylist = activePlaylist.movingToTrack(at: index) else { return }

        startLoadTransition(
            source: .playlistTrack(nextPlaylist),
            initialPhase: .loadingTrack,
            importerDismissalDelay: .zero,
            trigger: .selectPlaylistTrack
        )
    }

    private func startLoadTransition(
        source: TrackLoadSource,
        initialPhase: PlaybackLoadPhase,
        importerDismissalDelay: Duration,
        trigger: PlaybackLoadTrigger
    ) {
        let autoplayOnSuccess = PlaybackPolicy.shouldAutoplay(
            for: trigger,
            hasActivePlaybackIntent: hasActivePlaybackIntent
        )
        let generation = beginTransition(autoplays: autoplayOnSuccess)
        // Stop outgoing audio immediately, while keeping the installed player
        // and `activePlaylist` intact until commit so cancellation or failure
        // leaves the previous track ready at 0:00 without rollback logic.
        _ = engine.stop()
        stopPlaybackLifetimeTasks()
        dispatch(.loadStarted(preservedAudioInfo: engine.currentAudioInfo, phase: initialPhase))

        runTransition(generation: generation) { [weak self] in
            guard let self else { return }
            try await self.performLoad(
                source: source,
                importerDismissalDelay: importerDismissalDelay,
                autoplayOnSuccess: autoplayOnSuccess,
                generation: generation
            )
        }
    }

    private var hasActivePlaybackIntent: Bool {
        stateStore.isPlaying
            || stateStore.isStartingPlayback
            || activeTransitionAutoplays
    }

    private func performLoad(
        source: TrackLoadSource,
        importerDismissalDelay: Duration,
        autoplayOnSuccess: Bool,
        generation: UInt64
    ) async throws {
        if importerDismissalDelay > .zero {
            try await Task.sleep(for: importerDismissalDelay)
            guard isCurrentTransition(generation) else { return }
        }

        let scopedPlaylist = try await trackPreparer.resolvePlaylist(for: source)
        guard isCurrentTransition(generation) else { return }

        if source.requiresFolderScan {
            dispatch(.loadPhaseUpdated(.loadingTrack))
        }

        let audioData = try await trackPreparer.loadAudioData(from: scopedPlaylist.currentTrackURL)
        let hardwareInfo = await fetchHardwareInfo()
        guard isCurrentTransition(generation) else { return }

        // Atomic synchronous commit on @MainActor (zero awaits):
        let audioInfo = try engine.install(
            audioData: audioData,
            volume: stateStore.sessionState.volume
        )
        dispatch(
            .trackCommitted(
                playlist: scopedPlaylist,
                url: scopedPlaylist.currentTrackURL,
                audioInfo: audioInfo,
                hardwareInfo: hardwareInfo
            )
        )
        startPlaylistTitleLoadingIfNeeded(for: scopedPlaylist)

        if autoplayOnSuccess {
            dispatch(.playbackStarting)
            try await performPlaybackStart(for: audioInfo, generation: generation)
        }
    }

    // MARK: - Playback Control

    private func togglePlayPause() {
        switch stateStore.commandCapabilities.toggleAction {
        case .play: startPlayback()
        case .pause, .cancelStart: pause()
        }
    }

    private func startPlayback() {
        // Play does not preempt an in-flight load or duplicate an active startup.
        guard !stateStore.isLoading, !stateStore.isStartingPlayback else { return }
        guard let audioInfo = stateStore.currentAudioInfo, engine.hasActivePlayer else {
            dispatch(.failed(.noFileLoaded))
            return
        }

        let generation = beginTransition(autoplays: false)
        dispatch(.playbackStarting)

        runTransition(generation: generation) { [weak self] in
            guard let self else { return }
            try await self.performPlaybackStart(for: audioInfo, generation: generation)
        }
    }

    private func performPlaybackStart(for audioInfo: AudioInfo, generation: UInt64) async throws {
        try await engine.syncSampleRateIfNeeded(for: audioInfo)
        let hardwareInfo = await fetchHardwareInfo()
        guard isCurrentTransition(generation) else { return }

        // Atomic synchronous commit on @MainActor (zero awaits):
        let isAtEnd = stateStore.isFinished
        stopPlaybackLifetimeTasks()
        let progressStream = engine.trackProgress(
            using: progressTracker,
            updateInterval: Constants.progressUpdateInterval
        )
        do {
            let playingAudioInfo = try engine.startPlaying(isAtEnd: isAtEnd)
            dispatch(.playbackStarted(audioInfo: playingAudioInfo, hardwareInfo: hardwareInfo))
            startPlaybackLifetimeTasks(progressStream: progressStream)
        } catch {
            progressTracker.stopTracking()
            throw error
        }
    }

    private func pause() {
        if stateStore.isStartingPlayback {
            // `AVAudioPlayer` has not started yet (still syncing sample rate or
            // fetching hardware info), so cancel startup instead of calling `engine.pause()`.
            cancelActiveTransition()
            stopPlaybackLifetimeTasks()
            dispatch(.playbackStartCancelled)
            return
        }

        do {
            let audioInfo = try engine.pause()
            stopPlaybackLifetimeTasks()
            dispatch(.playbackPaused(audioInfo))
        } catch let error as PlaybackError {
            dispatch(.failed(error))
        } catch {
            assertionFailure("Unexpected error from engine.pause(): \(error)")
        }
    }

    private func stop() {
        cancelActiveTransition()
        let stoppedAudioInfo = engine.stop()
        stopPlaybackLifetimeTasks()
        dispatch(.playbackStopped(preservedAudioInfo: stoppedAudioInfo))
    }

    private func seek(to time: Double) {
        dispatch(.seekStarted)
        do {
            let newTime = try engine.seek(to: time)
            dispatch(.seekFinished(newTime))
        } catch let error as PlaybackError {
            dispatch(.commandIgnored(error))
        } catch {
            assertionFailure("Unexpected error from engine.seek(to:): \(error)")
        }
    }

    private func skipForward() {
        dispatch(.seekStarted)
        do {
            let newTime = try engine.skipForward(from: stateStore.currentTime)
            dispatch(.seekFinished(newTime))
        } catch let error as PlaybackError {
            dispatch(.commandIgnored(error))
        } catch {
            assertionFailure("Unexpected error from engine.skipForward(from:): \(error)")
        }
    }

    private func skipBackward() {
        dispatch(.seekStarted)
        do {
            let newTime = try engine.skipBackward(from: stateStore.currentTime)
            dispatch(.seekFinished(newTime))
        } catch let error as PlaybackError {
            dispatch(.commandIgnored(error))
        } catch {
            assertionFailure("Unexpected error from engine.skipBackward(from:): \(error)")
        }
    }

    // MARK: - Single Transition Slot

    private func beginTransition(autoplays: Bool) -> UInt64 {
        cancelActiveTransition()
        transitionGeneration &+= 1
        activeTransitionAutoplays = autoplays
        return transitionGeneration
    }

    private func cancelActiveTransition() {
        activeTransitionAutoplays = false
        guard activeTransitionTask != nil else { return }
        transitionGeneration &+= 1
        activeTransitionTask?.cancel()
        activeTransitionTask = nil
    }

    private func isCurrentTransition(_ generation: UInt64) -> Bool {
        generation == transitionGeneration && !Task.isCancelled
    }

    private func runTransition(
        generation: UInt64,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        activeTransitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.transitionGeneration == generation {
                    self.activeTransitionTask = nil
                    self.activeTransitionAutoplays = false
                }
            }

            guard self.isCurrentTransition(generation) else { return }

            do {
                try await operation()
            } catch is CancellationError {
                // Cancellation means a newer transition or explicit cancel
                // already updated session state synchronously.
            } catch let error as PlaybackError {
                guard self.isCurrentTransition(generation) else { return }
                self.dispatch(.failed(error))
            } catch {
                guard self.isCurrentTransition(generation) else { return }
                self.dispatch(.failed(.loadFailed(error.localizedDescription)))
            }
        }
    }

    // MARK: - Playback Lifetime Tasks

    /// Begin the long-lived tasks that should run only while playback is
    /// actively running. The matching `stopPlaybackLifetimeTasks()` must be
    /// called on every exit from the playing state so background work cannot
    /// leak.
    private func startPlaybackLifetimeTasks(progressStream: AsyncStream<ProgressEvent>) {
        // Safety-net poll alongside `AudioHardwareMonitor`: some DACs and
        // drivers change sample rate or output state without firing a Core Audio
        // property callback, so refresh periodically while audio is playing.
        hardwareRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Constants.hardwareRefreshInterval)
                guard !Task.isCancelled, let self else { return }
                let deviceInfo = await self.fetchHardwareInfo()
                guard !Task.isCancelled else { return }
                self.dispatch(.hardwareInfoChanged(deviceInfo))
            }
        }

        // Capture the stream by value and re-acquire `self` weakly per event so
        // the task never retains the controller past its owner's lifetime.
        progressTrackingTask = Task { @MainActor [weak self] in
            for await event in progressStream {
                // A delivered event can resume after Stop or a replacement
                // cancelled this session's consumer on the main actor.
                guard !Task.isCancelled, let self else { return }

                switch event {
                case .progress(let time):
                    self.dispatch(.progressChanged(time))

                case .finished:
                    self.handlePlaybackFinished()

                case .failed(let reason):
                    self.handlePlaybackFailed(reason: reason)
                }
            }
        }
    }

    private func stopPlaybackLifetimeTasks() {
        progressTrackingTask?.cancel()
        progressTrackingTask = nil
        hardwareRefreshTask?.cancel()
        hardwareRefreshTask = nil
        progressTracker.stopTracking()
    }

    // MARK: - Playlist Title Loading

    private func startPlaylistTitleLoadingIfNeeded(for scopedPlaylist: ScopedPlaylist) {
        let tracks = scopedPlaylist.playlist.tracks
        guard tracks != playlistTitleLoadingTracks else { return }

        cancelPlaylistTitleLoading()
        playlistTitleLoadingTracks = tracks

        let cachedTitles = stateStore.sessionState.displayTitlesByTrackURL
        let unresolvedTracks = tracks.filter { cachedTitles[$0] == nil }
        guard !unresolvedTracks.isEmpty else { return }

        let generation = playlistTitleLoadingGeneration
        let titleStream = trackPreparer.loadDisplayTitles(for: unresolvedTracks)

        playlistTitleLoadingTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.playlistTitleLoadingGeneration == generation {
                    self.playlistTitleLoadingTask = nil
                }
            }

            for await resolvedTitle in titleStream {
                guard let self,
                      self.playlistTitleLoadingGeneration == generation,
                      !Task.isCancelled else {
                    return
                }

                guard self.stateStore.sessionState.displayTitlesByTrackURL[resolvedTitle.url] == nil else {
                    continue
                }

                self.dispatch(
                    .trackDisplayTitleLoaded(
                        url: resolvedTitle.url,
                        title: resolvedTitle.title
                    )
                )
            }
        }
    }

    private func cancelPlaylistTitleLoading() {
        playlistTitleLoadingGeneration &+= 1
        playlistTitleLoadingTask?.cancel()
        playlistTitleLoadingTask = nil
        playlistTitleLoadingTracks = []
    }

    private func handlePlaybackFinished() {
        stopPlaybackLifetimeTasks()
        if !loadAdjacentTrack(next: true, trigger: .trackFinished) {
            dispatch(.playbackFinished(engine.currentAudioInfo))
        }
    }

    private func handlePlaybackFailed(reason: String?) {
        stopPlaybackLifetimeTasks()
        let preservedAudioInfo = engine.stop()
        dispatch(.playbackStopped(preservedAudioInfo: preservedAudioInfo))
        dispatch(.failed(.playbackInterrupted(reason)))
    }

    private func dispatch(_ action: PlaybackAction) {
        stateStore.dispatch(action)
    }
}
