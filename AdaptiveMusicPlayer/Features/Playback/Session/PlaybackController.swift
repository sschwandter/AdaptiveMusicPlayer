import AdaptiveMusicPlayerCore
import Foundation

/// Central app-level orchestrator for loading, playlist navigation, playback
/// control, sample-rate startup, and autoplay decisions.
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
    private let stateStore: PlaybackStateStore
    private let engine: AudioPlaybackEngine
    private let trackPreparer: TrackPreparing
    private let titleLoader: PlaylistTitleLoader
    private let playbackLifetime: PlaybackLifetime
    private let fetchHardwareInfo: @MainActor () async -> AudioDeviceInfo?
    private let revealInFinder: @MainActor (URL) -> Void
    private let startupFolderStore: StartupFolderStore?

    // Single replaceable async transition slot (load / playback startup)
    private var activeTransitionTask: Task<Void, Never>?
    private var transitionGeneration: UInt64 = 0
    private var activeTransitionAutoplays = false

    // Bookmark lookup is independent of playback until it succeeds.
    private var startupResolutionTask: Task<Void, Never>?
    private var activeStartupFolderURL: URL?

    init(
        stateStore: PlaybackStateStore,
        engine: AudioPlaybackEngine,
        trackPreparer: TrackPreparing = TrackPreparationService(),
        progressTracker: PlaybackProgressTracking,
        fetchHardwareInfo: @escaping @MainActor () async -> AudioDeviceInfo?,
        revealInFinder: @escaping @MainActor (URL) -> Void = { _ in },
        startupFolderStore: StartupFolderStore? = nil
    ) {
        self.stateStore = stateStore
        self.engine = engine
        self.trackPreparer = trackPreparer
        self.titleLoader = PlaylistTitleLoader(stateStore: stateStore, trackPreparer: trackPreparer)
        self.playbackLifetime = PlaybackLifetime(
            progressTracker: progressTracker,
            stateStore: stateStore,
            fetchHardwareInfo: fetchHardwareInfo
        )
        self.fetchHardwareInfo = fetchHardwareInfo
        self.revealInFinder = revealInFinder
        self.startupFolderStore = startupFolderStore
    }

    var isStartingPlayback: Bool {
        stateStore.isStartingPlayback
    }

    func waitForCurrentActivity() async {
        while let task = startupResolutionTask ?? activeTransitionTask {
            await task.value
        }
    }

    func waitForPlaylistTitleLoading() async {
        await titleLoader.waitForCompletion()
    }

    deinit {
        startupResolutionTask?.cancel()
        activeTransitionTask?.cancel()
    }

    func send(_ command: PlaybackCommand) {
        switch command {
        case .loadFile(let url, let importerDismissalDelay):
            loadFile(url: url, importerDismissalDelay: importerDismissalDelay)
        case .loadFolder(let url, let importerDismissalDelay):
            loadFolder(url: url, importerDismissalDelay: importerDismissalDelay)
        case .loadStartupFolder:
            loadStartupFolder()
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
            seek { try engine.seek(to: time) }
        case .skipForward:
            seek { try engine.skipForward(from: skipOrigin) }
        case .skipBackward:
            seek { try engine.skipBackward(from: skipOrigin) }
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

    private func loadStartupFolder() {
        guard let startupFolderStore else { return }

        startupResolutionTask?.cancel()
        let revision = startupFolderStore.configurationRevision
        startupResolutionTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            guard startupFolderStore.configurationRevision == revision else {
                self?.startupResolutionTask = nil
                return
            }
            let result = await startupFolderStore.resolveStartupFolder()
            guard let self, !Task.isCancelled else { return }
            self.startupResolutionTask = nil
            guard startupFolderStore.configurationRevision == revision else { return }
            switch result {
            case .notConfigured:
                return
            case .unavailable(let message):
                self.dispatch(.fileSelectionFailed(message))
            case .resolved(let folderURL, let preferredTrackRelativePath):
                self.startLoadTransition(
                    source: .folder(folderURL, preferredTrackRelativePath: preferredTrackRelativePath),
                    initialPhase: .scanningFolder,
                    importerDismissalDelay: .zero,
                    trigger: .startupFolder
                )
            }
        }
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
            trigger: trigger,
            fallbackStep: next ? 1 : -1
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
        trigger: PlaybackLoadTrigger,
        fallbackStep: Int? = nil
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
        playbackLifetime.stop()
        dispatch(.loadStarted(preservedAudioInfo: engine.currentAudioInfo, phase: initialPhase))

        let start = playbackStartOperation(generation: generation)
        runTransition(generation: generation) { [weak self, trackPreparer, fetchHardwareInfo] in
            if importerDismissalDelay > .zero {
                try await Task.sleep(for: importerDismissalDelay)
                try Task.checkCancellation()
            }

            let playlist = try await trackPreparer.resolvePlaylist(for: source)
            guard self?.isCurrentTransition(generation) == true else { return }
            if source.requiresFolderScan {
                self?.dispatch(.loadPhaseUpdated(.loadingTrack))
            }

            // Only single-folder imports can own startup track memory. A mixed
            // drop can hold one folder grant plus any number of loose files.
            let folderURL: URL?
            switch source {
            case .folder(let url, _): folderURL = url
            case .droppedItems(let urls) where urls.count == 1: folderURL = playlist.folderAccesses.first?.folderURL
            case .playlistTrack: folderURL = self?.activeStartupFolderURL
            case .file, .droppedItems: folderURL = nil
            }

            // Imports try the remembered entry first, then the remaining tracks
            // in playlist order. Advancing keeps its direction and never wraps.
            // Opening one specific track has no fallback.
            let fallbacks: [Int]
            if let fallbackStep {
                let end = fallbackStep > 0 ? playlist.trackCount : -1
                fallbacks = Array(stride(from: playlist.currentIndex + fallbackStep, to: end, by: fallbackStep))
            } else if source.requiresFolderScan {
                fallbacks = (0..<playlist.trackCount).filter { $0 != playlist.currentIndex }
            } else {
                fallbacks = []
            }
            var remaining = fallbacks.makeIterator()
            var candidate = playlist
            let info: AudioInfo
            while true {
                try Task.checkCancellation()
                do {
                    let data = try await trackPreparer.loadAudioData(from: candidate.currentTrackURL)
                    try Task.checkCancellation()
                    let memory = await self?.startupFolderStore?.prepareTrackMemory(
                        for: candidate.currentTrackURL, in: folderURL
                    )
                    try Task.checkCancellation()
                    let hardware = await fetchHardwareInfo()
                    guard let self, self.isCurrentTransition(generation) else { return }
                    info = try self.commitLoad(candidate, source: source, audioData: data, hardwareInfo: hardware)
                    self.activeStartupFolderURL = memory?.folderURL
                    if let memory {
                        self.startupFolderStore?.commitTrackMemory(memory)
                    }
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    try Task.checkCancellation()
                    guard !fallbacks.isEmpty else { throw error }
                    guard let nextIndex = remaining.next(),
                          let next = playlist.movingToTrack(at: nextIndex) else {
                        let direction = fallbackStep.map { $0 > 0 ? "next " : "previous " } ?? ""
                        throw PlaybackError.loadFailed("None of the \(direction)\(fallbacks.count + 1) tracks could be opened.")
                    }
                    candidate = next
                }
            }

            if autoplayOnSuccess {
                self?.dispatch(.playbackStarting)
                try await start(info)
            }
        }
    }

    private var hasActivePlaybackIntent: Bool {
        stateStore.isPlaying
            || stateStore.isStartingPlayback
            || activeTransitionAutoplays
    }

    private func commitLoad(
        _ scopedPlaylist: ScopedPlaylist,
        source: TrackLoadSource,
        audioData: LoadedAudioData,
        hardwareInfo: AudioDeviceInfo?
    ) throws -> AudioInfo {
        let audioInfo = try engine.install(
            audioData: audioData,
            volume: stateStore.sessionState.volume
        )
        let replacingPlaylist = if case .playlistTrack = source { false } else { true }
        dispatch(
            .trackCommitted(
                playlist: scopedPlaylist,
                url: scopedPlaylist.currentTrackURL,
                audioInfo: audioInfo,
                hardwareInfo: hardwareInfo,
                replacingPlaylist: replacingPlaylist
            )
        )
        if replacingPlaylist {
            titleLoader.refresh(for: scopedPlaylist.playlist.tracks)
        }
        return audioInfo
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

        let start = playbackStartOperation(generation: generation)
        runTransition(generation: generation) {
            try await start(audioInfo)
        }
    }

    // Both autoplay and explicit Play can suspend. Capture their dependencies
    // independently so releasing the owner can still cancel the transition.
    private func playbackStartOperation(generation: UInt64) -> @MainActor (AudioInfo) async throws -> Void {
        { [weak self, engine, fetchHardwareInfo] audioInfo in
            try await engine.syncSampleRateIfNeeded(for: audioInfo)
            let hardwareInfo = await fetchHardwareInfo()
            guard self?.isCurrentTransition(generation) == true else { return }
            try self?.commitPlaybackStart(hardwareInfo: hardwareInfo)
        }
    }

    private func commitPlaybackStart(hardwareInfo: AudioDeviceInfo?) throws {
        let isAtEnd = stateStore.isFinished
        try playbackLifetime.start(engine: engine) {
            let playingAudioInfo = try engine.startPlaying(isAtEnd: isAtEnd)
            dispatch(.playbackStarted(audioInfo: playingAudioInfo, hardwareInfo: hardwareInfo, position: engine.currentTime))
        } onEvent: { [weak self] event in
            self?.handleProgressEvent(event)
        }
    }

    private func pause() {
        if stateStore.isStartingPlayback {
            // `AVAudioPlayer` has not started yet (still syncing sample rate or
            // fetching hardware info), so cancel startup instead of calling `engine.pause()`.
            cancelActiveTransition()
            playbackLifetime.stop()
            dispatch(.transitionCancelled)
            return
        }

        do {
            let audioInfo = try engine.pause()
            playbackLifetime.stop()
            dispatch(.playbackPaused(audioInfo, position: engine.currentTime))
        } catch let error as PlaybackError {
            dispatch(.failed(error))
        } catch {
            assertionFailure("Unexpected error from engine.pause(): \(error)")
        }
    }

    private func stop() {
        cancelActiveTransition()
        let stoppedAudioInfo = engine.stop()
        playbackLifetime.stop()
        dispatch(.playbackStopped(preservedAudioInfo: stoppedAudioInfo))
    }

    // At natural completion the player may have rewound, but skip should
    // still start from the displayed end of the track.
    private var skipOrigin: Double {
        stateStore.isFinished ? stateStore.duration : engine.currentTime
    }

    private func seek(using move: () throws -> Double) {
        dispatch(.seekStarted)
        do {
            let newTime = try move()
            // Some formats restart from 0:00 when the player is moved to its
            // end, so finish the track here instead of waiting for a callback.
            let duration = engine.currentAudioInfo?.duration ?? 0
            if duration > 0, newTime >= duration, !stateStore.isLoading {
                finishAfterSeekToEnd()
            } else {
                dispatch(.seekFinished(newTime))
            }
        } catch let error as PlaybackError {
            dispatch(.commandIgnored(error))
        } catch {
            assertionFailure("Unexpected error while seeking: \(error)")
        }
    }

    private func finishAfterSeekToEnd() {
        let shouldAdvance = hasActivePlaybackIntent
        if stateStore.isStartingPlayback {
            // A pending start must not play a track that is already over.
            cancelActiveTransition()
        }
        _ = engine.stop()
        if shouldAdvance {
            handlePlaybackFinished()
        } else {
            dispatch(.playbackFinished(engine.currentAudioInfo))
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
        startupResolutionTask?.cancel()
        startupResolutionTask = nil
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
            defer {
                if let self, self.transitionGeneration == generation {
                    self.activeTransitionTask = nil
                    self.activeTransitionAutoplays = false
                }
            }

            guard self?.isCurrentTransition(generation) == true else { return }

            do {
                try await operation()
            } catch is CancellationError {
                // Stop and replacement invalidate the generation first. A
                // dependency can also cancel while this slot is still current.
                guard let self, self.transitionGeneration == generation else { return }
                self.dispatch(.transitionCancelled)
            } catch let error as PlaybackError {
                guard let self, self.isCurrentTransition(generation) else { return }
                self.dispatch(.failed(error))
            } catch {
                guard let self, self.isCurrentTransition(generation) else { return }
                self.dispatch(.failed(.loadFailed(error.localizedDescription)))
            }
        }
    }

    // MARK: - Playback Events

    private func handleProgressEvent(_ event: ProgressEvent) {
        switch event {
        case .progress:
            // A seek can complete between sampling and delivery of this tick.
            dispatch(.progressChanged(engine.currentTime))
        case .finished:
            handlePlaybackFinished()
        case .failed(let reason):
            handlePlaybackFailed(reason: reason)
        }
    }

    private func handlePlaybackFinished() {
        playbackLifetime.stop()
        if !loadAdjacentTrack(next: true, trigger: .trackFinished) {
            dispatch(.playbackFinished(engine.currentAudioInfo))
        }
    }

    private func handlePlaybackFailed(reason: String?) {
        playbackLifetime.stop()
        let preservedAudioInfo = engine.stop()
        dispatch(.playbackStopped(preservedAudioInfo: preservedAudioInfo))
        dispatch(.failed(.playbackInterrupted(reason)))
    }

    private func dispatch(_ action: PlaybackAction) {
        stateStore.dispatch(action)
    }
}
