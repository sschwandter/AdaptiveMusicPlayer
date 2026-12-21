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
        let players = RecordingPlayerFactory()
        let (controller, state) = makeController(
            players: players,
            fetchHardwareInfo: { await gate.fetch() }
        )
        controller.send(.loadFile(url: trackURL("first"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.stop)
        let playCountBeforeRestart = players.playCount

        gate.armed = true
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blocked }
        #expect(controller.isStartingPlayback)

        controller.send(.togglePlayPause)
        gate.release()
        try await Task.sleep(for: .milliseconds(50))

        #expect(!state.isPlaying)
        #expect(!controller.isStartingPlayback)
        #expect(state.sessionState.activity == .idle)
        #expect(!state.hasError)
        #expect(players.playCount == playCountBeforeRestart)
        controller.send(.stop)
    }

    @Test("Stale startup completion leaves a replacement load's controls disabled")
    func staleStartupMustNotClearReplacementLoading() async throws {
        let gate = PlaybackHardwareFetchGate()
        let (controller, state) = makeController(fetchHardwareInfo: { await gate.fetch() })
        controller.send(.loadFile(url: trackURL("first"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.stop)

        gate.armed = true
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blocked }

        controller.send(.loadFile(url: trackURL("second"), importerDismissalDelay: .milliseconds(500)))
        #expect(state.isLoading)
        gate.release()
        // Let the cancelled startup unwind while the new load is still waiting.
        try await Task.sleep(for: .milliseconds(50))

        #expect(state.isLoading)
        #expect(state.sessionState.activity == .loadingTrack)
        await controller.waitForCurrentActivity()
    }

    @Test("A cancelled load's late failure cannot change newer playback")
    func staleLoadFailureMustNotDowngradeNewPlayback() async throws {
        let loader = GatedFailureTrackLoader()
        let (controller, state) = makeController(loader: loader)
        controller.send(.loadFile(url: trackURL("broken"), importerDismissalDelay: .zero))
        await loader.waitUntilBlocked()

        controller.send(.loadFile(url: trackURL("good"), importerDismissalDelay: .zero))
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
            loader: RoutingStubTrackLoader(dataByURL: [good: regressionAudioData(good)])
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
            loader: RoutingStubTrackLoader(dataByURL: [tracks[0]: regressionAudioData(tracks[0])]),
            scanner: DelayedFolderScanner(delay: 0, tracks: tracks)
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.selectPlaylistTrack(index: 1))
        await controller.waitForCurrentActivity()

        #expect(state.currentTrackURL == tracks[0])
        #expect(state.activePlaylist?.currentIndex == 0)
        #expect(state.activePlaylist?.canMoveToNextTrack == true)
        #expect(state.currentDisplayTitle == tracks[0].lastPathComponent)
    }

    @Test("Failed first load does not commit a playlist")
    func failedFirstLoadHasNoCurrentTrack() async {
        let (controller, state) = makeController(loader: RoutingStubTrackLoader(dataByURL: [:]))
        controller.send(.loadFile(url: trackURL("bad"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()

        #expect(state.currentTrackURL == nil)
        #expect(state.activePlaylist == nil)
        #expect(state.currentAudioInfo == nil)
        #expect(!state.isLoading)
    }

    @Test("Seeking or skipping backward from finished preserves the new position", arguments: [false, true])
    func seekingBackFromFinishedMustNotRewindOnPlay(skipBackward: Bool) async throws {
        let players = RecordingPlayerFactory()
        let progressTracker = RecordingPlaybackProgressTracker()
        let url = trackURL("good")
        let state = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        let controller = PlaybackController(
            stateStore: state,
            engine: engine,
            trackPreparer: TrackPreparationService(
                trackLoader: RoutingStubTrackLoader(dataByURL: [url: regressionAudioData(url)])
            ),
            progressTracker: progressTracker,
            fetchHardwareInfo: { defaultDeviceInfo }
        )

        controller.send(.loadFile(url: url, importerDismissalDelay: .zero))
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

        let startTime = try #require(players.lastPlayStartTime)
        #expect(abs(startTime - expectedTime) < 0.001)
        #expect(startTime > 0)
        controller.send(.stop)
    }

    @Test("A completed sample-rate attempt displays resampling rather than switching")
    func settledMismatchMustNotClaimSwitching() {
        let output = SampleRatePresenter().build(from: SampleRatePresentationInput(
            fileSampleRate: 96_000,
            hardwareSampleRate: 44_100,
            hardwareDeviceName: "DAC",
            supportedHardwareSampleRates: [44_100, 96_000],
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
                sampleRateManager: StubSampleRateManager(
                    currentSampleRate: 44_100,
                    setRateError: SampleRateManagerError.settlingTimedOut(targetRate: 96_000, currentRate: 44_100)
                ),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(deviceInfo: AudioDeviceInfo(
                name: "DAC",
                currentSampleRate: 44_100,
                supportedSampleRates: [44_100, 96_000]
            )),
            trackLoader: StubTrackLoader(sampleRate: 96_000)
        )
        player.send(.loadFile(url: trackURL("good"), importerDismissalDelay: .zero))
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
            loader: DelayedPlaylistTrackLoader(),
            scanner: DelayedFolderScanner(delay: 0, tracks: tracks)
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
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

    // MARK: - Reaching the end by seeking

    @Test("Seeking or skipping to the end while playing advances, then finishes the last track", arguments: [false, true])
    func reachingEndWhilePlaying(skip: Bool) async throws {
        let players = RecordingPlayerFactory()
        let (controller, state) = try await openPlaylist(count: 2, players: players)
        players.latestPlayer?.currentTime = 15
        controller.send(skip ? .skipForward : .seek(to: 500))
        await controller.waitForCurrentActivity()
        #expect(state.activePlaylist?.currentIndex == 1)
        #expect(state.isPlaying)
        #expect(state.currentTime == 0)

        let last = try #require(players.latestPlayer)
        last.currentTime = 15
        let stops = last.stopCallCount
        controller.send(skip ? .skipForward : .seek(to: 500))
        #expect(state.isFinished)
        #expect(!state.isPlaying)
        #expect(!state.sessionState.isSeeking)
        #expect(state.currentTime == 20)
        // AVAudioPlayer restarts some formats when it is moved to its end.
        #expect(last.stopCallCount == stops + 1)
    }

    @Test("Seeking or skipping to the end while paused finishes without advancing", arguments: [false, true])
    func reachingEndWhilePaused(skip: Bool) async throws {
        let players = RecordingPlayerFactory()
        let (controller, state) = try await openPlaylist(count: 2, players: players)
        controller.send(.togglePlayPause)
        players.latestPlayer?.currentTime = 15
        // Repeating the command at the end must not advance either.
        for _ in 1...2 {
            controller.send(skip ? .skipForward : .seek(to: 500))
            await controller.waitForCurrentActivity()
            #expect(state.activePlaylist?.currentIndex == 0)
            #expect(state.isFinished)
            #expect(state.currentTime == 20)
        }

        controller.send(.togglePlayPause)
        await controller.waitForCurrentActivity()
        #expect(state.isPlaying)
        #expect(state.activePlaylist?.currentIndex == 0)
        #expect(players.lastPlayStartTime == 0)
        #expect(state.currentTime == 0)
        controller.send(.stop)
    }

    @Test("Seeking to the end during startup does not start the finished track")
    func reachingEndDuringStartup() async throws {
        let gate = PlaybackHardwareFetchGate()
        let players = RecordingPlayerFactory()
        let (controller, state) = makeController(players: players, fetchHardwareInfo: { await gate.fetch() })
        controller.send(.loadFile(url: trackURL("only"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.stop)
        let playCount = players.playCount
        gate.armed = true
        controller.send(.togglePlayPause)
        try await waitUntil { gate.blocked }
        let startup = Task.immediate { @MainActor in await controller.waitForCurrentActivity() }

        controller.send(.seek(to: 500))
        gate.release()
        await startup.value

        #expect(state.isFinished)
        #expect(state.sessionState.activity == .idle)
        #expect(players.playCount == playCount)
    }

    @Test("Seeking to the end during a load leaves the load running")
    func reachingEndDuringLoad() async throws {
        let gate = PlaybackHardwareFetchGate()
        let (controller, state) = makeController(fetchHardwareInfo: { await gate.fetch() })
        controller.send(.loadFile(url: trackURL("first"), importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        gate.armed = true
        controller.send(.loadFile(url: trackURL("second"), importerDismissalDelay: .zero))
        try await waitUntil { gate.blocked }

        controller.send(.seek(to: 500))
        #expect(state.isLoading)
        gate.release()
        await controller.waitForCurrentActivity()

        #expect(state.currentFileName == "second.wav")
        #expect(state.isPlaying)
        controller.send(.stop)
    }

    // MARK: - Unreadable playlist entries

    @Test("Advancing skips unreadable tracks in the direction of travel", arguments: [false, true])
    func advancingSkipsUnreadableTracks(naturalFinish: Bool) async throws {
        let tracker = RecordingPlaybackProgressTracker()
        let (controller, state) = try await openPlaylist(count: 4, broken: [2, 3], tracker: tracker)
        if naturalFinish {
            tracker.streamContinuation?.yield(.finished)
            try await waitUntil { state.activePlaylist?.currentIndex == 3 && state.isPlaying }
        } else {
            controller.send(.navigatePlaylist(next: true))
        }
        await controller.waitForCurrentActivity()
        #expect(state.currentFileName == "4.wav")
        #expect(state.activePlaylist?.currentIndex == 3)
        #expect(state.isPlaying)
        #expect(!state.hasError)

        controller.send(.navigatePlaylist(next: false))
        await controller.waitForCurrentActivity()
        #expect(state.activePlaylist?.currentIndex == 0)
        #expect(state.isPlaying)
        controller.send(.stop)
    }

    @Test("Advancing stops with an error instead of turning back", arguments: [false, true])
    func advancingWithoutReadableTracks(next: Bool) async throws {
        let (controller, state) = try await openPlaylist(count: 5, broken: next ? [4, 5] : [1, 2])
        controller.send(.selectPlaylistTrack(index: 2))
        await controller.waitForCurrentActivity()

        controller.send(.navigatePlaylist(next: next))
        await controller.waitForCurrentActivity()
        #expect(state.activePlaylist?.currentIndex == 2)
        #expect(state.currentFileName == "3.wav")
        #expect(!state.isPlaying)
        #expect(state.sessionState.activity == .idle)
        #expect(state.errorMessage?.contains("None of the \(next ? "next" : "previous") 2 tracks") == true)
    }

    @Test("A single unreadable track keeps its own error", arguments: [false, true])
    func singleUnreadableTrack(selected: Bool) async throws {
        // A readable track follows only when the damaged one is selected.
        let (controller, state) = try await openPlaylist(count: selected ? 3 : 2, broken: [2])
        controller.send(selected ? .selectPlaylistTrack(index: 1) : .navigatePlaylist(next: true))
        await controller.waitForCurrentActivity()
        #expect(state.activePlaylist?.currentIndex == 0)
        #expect(!state.isPlaying)
        #expect(state.errorMessage?.contains("Unreadable 2.wav") == true)
    }

    @Test("Stop or another load ends the search for a readable track", arguments: [false, true])
    func interruptedSearch(replace: Bool) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let loader = GatedFailureTrackLoader()
        let (controller, state) = makeController(
            loader: loader,
            scanner: DelayedFolderScanner(delay: 0, tracks: ["1.wav", "broken.wav", "3.wav"].map { folder.appending(path: $0) })
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.navigatePlaylist(next: true))
        await loader.waitUntilBlocked()
        let search = Task.immediate { @MainActor in await controller.waitForCurrentActivity() }

        controller.send(replace ? .loadFile(url: trackURL("other"), importerDismissalDelay: .zero) : .stop)
        await loader.release()
        await search.value

        #expect(state.currentFileName == (replace ? "other.wav" : "1.wav"))
        #expect(state.isPlaying == replace)
        #expect(!state.hasError)
        controller.send(.stop)
    }

    private func openPlaylist(
        count: Int,
        broken: Set<Int> = [],
        players: RecordingPlayerFactory = RecordingPlayerFactory(),
        tracker: RecordingPlaybackProgressTracker = RecordingPlaybackProgressTracker()
    ) async throws -> (PlaybackController, PlaybackStateStore) {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let (controller, state) = makeController(
            loader: PartlyUnreadableTrackLoader(broken: Set(broken.map { "\($0).wav" })),
            players: players,
            scanner: DelayedFolderScanner(delay: 0, tracks: (1...count).map { folder.appending(path: "\($0).wav") }),
            tracker: tracker
        )
        controller.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        try #require(state.isPlaying)
        return (controller, state)
    }

    private func makeController(
        loader: any AudioTrackLoading = StubTrackLoader(sampleRate: 44_100),
        players: RecordingPlayerFactory = RecordingPlayerFactory(),
        scanner: any AudioPlaylistFolderScanning = AudioPlaylistFolderScanner(),
        tracker: RecordingPlaybackProgressTracker = RecordingPlaybackProgressTracker(),
        fetchHardwareInfo: @escaping @MainActor () async -> AudioDeviceInfo? = { defaultDeviceInfo }
    ) -> (PlaybackController, PlaybackStateStore) {
        let state = PlaybackStateStore()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        let controller = PlaybackController(
            stateStore: state,
            engine: engine,
            trackPreparer: TrackPreparationService(
                folderScanner: scanner,
                trackLoader: loader
            ),
            progressTracker: tracker,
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

private actor GatedFailureTrackLoader: AudioTrackLoading {
    private var continuation: CheckedContinuation<Void, Never>?
    private var blockedWaiters: [CheckedContinuation<Void, Never>] = []

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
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

private struct PartlyUnreadableTrackLoader: AudioTrackLoading {
    let broken: Set<String>

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        guard !broken.contains(url.lastPathComponent) else {
            throw PlaybackError.loadFailed("Unreadable \(url.lastPathComponent)")
        }
        return regressionAudioData(url)
    }
}

private struct DelayedPlaylistTrackLoader: AudioTrackLoading {
    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        if url.lastPathComponent == "02-second.wav" {
            try await Task.sleep(for: .seconds(1))
        }
        return regressionAudioData(url)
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
