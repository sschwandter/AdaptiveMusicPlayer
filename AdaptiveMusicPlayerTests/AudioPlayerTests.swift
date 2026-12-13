import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioPlayer Tests", .serialized)
@MainActor
struct AudioPlayerTests {

    @Test("AudioPlayer initializes with default values")
    func initialState() async throws {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        #expect(player.contentViewState.isPlaying == false)
        #expect(player.contentViewState.currentTime == 0)
        #expect(player.contentViewState.duration == 0)
        #expect(player.volume == 1.0)
        #expect(player.contentViewState.currentTrackTitle == nil)
        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.isLoading == false)
    }

    @Test("AudioPlayer initializes cleanly when hardware info is unavailable")
    func initialStateWithoutHardwareSnapshot() async throws {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(deviceInfo: nil)
        )

        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.currentTrackTitle == nil)
    }

    @Test("Volume changes are applied synchronously")
    func volumeControl() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.volume = 0.8
        #expect(player.volume == 0.8)

        player.volume = 0.0
        #expect(player.volume == 0.0)

        player.volume = 1.0
        #expect(player.volume == 1.0)
    }

    @Test("Progress updates are suppressed during seeking")
    func progressSuppressionDuringSeeking() async throws {
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/test.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(player.contentViewState.isPlaying)
        try await waitUntil { progressTracker.streamContinuation != nil }

        // Start seeking
        player.send(.seekStarted)
        #expect(player.contentViewState.isSeeking)

        // Send progress update while seeking
        progressTracker.advance(to: 0.75)
        try await Task.sleep(for: .milliseconds(50))

        // Current time should NOT have updated from the progress event
        #expect(player.contentViewState.currentTime == 0)

        // Finish seeking
        player.send(.seek(to: 0.5))
        #expect(!player.contentViewState.isSeeking)
        #expect(player.contentViewState.currentTime == 0.5)

        // Progress updates should resume
        progressTracker.advance(to: 0.6)
        try await waitUntil { player.contentViewState.currentTime == 0.6 }
        #expect(player.contentViewState.currentTime == 0.6)
    }

    @Test("Time formatting works correctly")
    func timeFormatting() {
        #expect(TimeFormatter.format(0) == "0:00")
        #expect(TimeFormatter.format(30) == "0:30")
        #expect(TimeFormatter.format(60) == "1:00")
        #expect(TimeFormatter.format(90) == "1:30")
        #expect(TimeFormatter.format(3661) == "61:01")
    }

    @Test("Toggle play/pause with no file loaded")
    func toggleWithoutFile() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.togglePlayPause)
        #expect(player.contentViewState.isPlaying == false)
    }

    @Test("Playback progress events update the UI immediately while playing")
    func playbackProgressUpdatesImmediately() async throws {
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/test.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        try await waitUntil(timeout: .milliseconds(500)) {
            player.contentViewState.isPlaying && progressTracker.streamContinuation != nil
        }

        progressTracker.advance(to: 0.25)
        try await waitUntil { player.contentViewState.currentTime == 0.25 }
        #expect(player.contentViewState.currentTime == 0.25)

        progressTracker.advance(to: 0.5)
        try await waitUntil { player.contentViewState.currentTime == 0.5 }
        #expect(player.contentViewState.currentTime == 0.5)
    }

    @Test("Natural playback finish stops progress tracking cleanup work")
    func playbackFinishStopsProgressTracking() async throws {
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/test.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        try await waitUntil(timeout: .milliseconds(500)) {
            player.contentViewState.isPlaying && progressTracker.streamContinuation != nil
        }

        let stopCallCountBeforeFinish = progressTracker.stopCallCount

        progressTracker.streamContinuation?.yield(.finished)
        try await waitUntil(timeout: .milliseconds(250)) {
            progressTracker.stopCallCount > stopCallCountBeforeFinish
        }

        #expect(progressTracker.stopCallCount > stopCallCountBeforeFinish)
        #expect(player.contentViewState.isPlaying == false)
    }

    @Test("Playback commands work without a player window or focused file pickers")
    func windowIndependentPlaybackCommands() async throws {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: StubAudioPlayer.make),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )
        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/audio.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(player.commandCapabilities.canTogglePlayPause)
        player.send(.togglePlayPause)
        #expect(!player.contentViewState.isPlaying)
        player.send(.togglePlayPause)
        await player.waitForCurrentLoad()
        #expect(player.contentViewState.isPlaying)
        #expect(player.commandCapabilities.canStopPlayback)
        player.send(.stop)
        #expect(!player.contentViewState.isPlaying)
    }

    @Test("Stop functionality")
    func stopFunctionality() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.stop)
        #expect(player.contentViewState.isPlaying == false)
        #expect(player.contentViewState.currentTime == 0)
    }

    @Test("Stopping during playback resets the playback position to the start")
    func stopDuringPlaybackResetsPosition() async throws {
        let progressTracker = RecordingPlaybackProgressTracker()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            progressTracker: progressTracker,
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/test.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        try await waitUntil { progressTracker.streamContinuation != nil }
        progressTracker.advance(to: 2.5)
        try await waitUntil { player.contentViewState.currentTime == 2.5 }

        player.send(.stop)

        #expect(player.contentViewState.isPlaying == false)
        #expect(player.contentViewState.currentTime == 0)
        #expect(player.contentViewState.hasLoadedFile == true)
    }

    @Test("Skip operations without file")
    func skipWithoutFile() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.skipForward)
        player.send(.skipBackward)

        #expect(player.contentViewState.currentTime == 0)
        #expect(player.contentViewState.isPlaying == false)
    }

    @Test("Seek bounds checking")
    func seekBounds() {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.seek(to: 10.0))
        #expect(player.contentViewState.currentTime == 0)

        player.send(.seek(to: -5.0))
        #expect(player.contentViewState.currentTime == 0)
    }

    @Test("Error state management")
    func errorStates() async {
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        #expect(player.contentViewState.hasLoadedFile == false)

        let invalidURL = URL(fileURLWithPath: "/nonexistent/file.mp3")
        player.send(.loadFile(url: invalidURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.currentTrackTitle == nil)
    }

    @Test("Failed replacement load keeps previous track playable")
    func failedReplacementLoadKeepsPreviousTrackPlayable() async throws {
        let originalURL = URL(fileURLWithPath: "/tmp/original.wav")
        let brokenURL = URL(fileURLWithPath: "/tmp/broken.wav")
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                originalURL: LoadedAudioData(
                    data: WaveData.make(),
                    fileName: "original.wav",
                    fileExtension: "wav",
                    displayTitle: "Original",
                    sampleRate: 44_100,
                    duration: 1
                )
            ])
        )

        player.send(.loadFile(url: originalURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.loadFile(url: brokenURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "Original")
        #expect(player.contentViewState.hasLoadedFile)

        player.send(.togglePlayPause)
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.isPlaying)
    }

    @Test("Main play/pause button cancels a pending playback start")
    func togglePlayPauseCancelsPendingPlaybackStart() async throws {
        let context = try StartupTestContext(syncDelay: .milliseconds(100))
        await context.loadFirstFile()

        let priorStarts = context.players.playCount
        context.player.send(.togglePlayPause)
        #expect(context.player.commandCapabilities.toggleAction == .cancelStart)
        #expect(context.player.contentViewState.transport.toggleAction == .cancelStart)
        context.player.send(.togglePlayPause)
        try await context.settleStartup(after: .milliseconds(250))

        #expect(context.players.playCount == priorStarts)
        #expect(context.player.commandCapabilities.toggleAction == .play)
        #expect(context.player.contentViewState.isPlaying == false)
        #expect(context.player.contentViewState.hasLoadedFile == true)
    }

    @Test("Stop cancels a pending playback start")
    func stopCancelsPendingPlaybackStart() async throws {
        let context = try StartupTestContext(syncDelay: .milliseconds(200))
        await context.loadFirstFile()

        context.player.send(.togglePlayPause)
        context.player.send(.stop)
        try await context.settleStartup(after: .milliseconds(350))

        #expect(context.player.contentViewState.isPlaying == false)
        #expect(context.player.contentViewState.hasLoadedFile == true)
    }

    @Test("Loading a new file cancels a pending playback start for the previous file and auto-starts the new file")
    func loadingNewFileCancelsPendingPlaybackStart() async throws {
        let context = try StartupTestContext(
            firstURL: URL(fileURLWithPath: "/tmp/first.wav"),
            secondURL: URL(fileURLWithPath: "/tmp/second.wav"),
            firstSampleRate: 44_100,
            secondSampleRate: 48_000,
            syncDelay: .milliseconds(200)
        )
        await context.loadFirstFile()
        let playCountBeforeRestart = context.players.playCount

        context.player.send(.togglePlayPause)
        context.player.send(.loadFile(url: try #require(context.secondURL), importerDismissalDelay: .zero))
        try await context.settleStartup(after: .milliseconds(400))

        #expect(context.player.contentViewState.currentTrackTitle == "second.wav")
        #expect(context.player.contentViewState.isPlaying == true)
        #expect(context.player.contentViewState.hasLoadedFile == true)
        #expect(context.players.playCount == playCountBeforeRestart + 1)
    }

    @Test("Main display uses metadata title when available")
    func displayTitleUsesResolvedMetadataTitle() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(
                sampleRate: 44_100,
                displayTitle: "Tagged Song"
            )
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/tagged-song.mp3"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "Tagged Song")
    }

    @Test("Show in Finder reveals the current single-track file")
    func showCurrentTrackInFinderForSingleTrack() async {
        let finderItemRevealer = RecordingFinderItemRevealer()
        let url = URL(fileURLWithPath: "/tmp/tagged-song.mp3")
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(
                sampleRate: 44_100,
                displayTitle: "Tagged Song"
            ),
            finderItemRevealer: finderItemRevealer
        )

        player.send(.loadFile(url: url, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.revealCurrentTrackInFinder)

        #expect(
            finderItemRevealer.revealedURLs.map(canonicalTestFileURL) ==
            [url].map(canonicalTestFileURL)
        )
    }

    @Test("Show in Finder reveals the current playlist track")
    func showCurrentTrackInFinderForPlaylistTrack() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let firstURL = rootFolder.appending(path: "album/01-first.wav")
        let secondURL = rootFolder.appending(path: "album/02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstURL)
        try TemporaryFolder.writeWaveFile(at: secondURL)

        let finderItemRevealer = RecordingFinderItemRevealer()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstURL: LoadedAudioData(data: WaveData.make(), fileName: "01-first.wav", fileExtension: "wav", displayTitle: "01-first.wav", sampleRate: 44_100, duration: 1),
                secondURL: LoadedAudioData(data: WaveData.make(), fileName: "02-second.wav", fileExtension: "wav", displayTitle: "02-second.wav", sampleRate: 48_000, duration: 1)
            ]),
            finderItemRevealer: finderItemRevealer
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.selectPlaylistTrack(index: 1))
        await player.waitForCurrentLoad()
        player.send(.revealCurrentTrackInFinder)

        #expect(
            finderItemRevealer.revealedURLs.map(canonicalTestFileURL) ==
            [secondURL].map(canonicalTestFileURL)
        )
    }

    @Test("Show in Finder is ignored when nothing is loaded")
    func showCurrentTrackInFinderWithoutLoadedTrack() {
        let finderItemRevealer = RecordingFinderItemRevealer()
        let player = AudioPlayer(
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            finderItemRevealer: finderItemRevealer
        )

        player.send(.revealCurrentTrackInFinder)

        #expect(finderItemRevealer.revealedURLs.isEmpty)
    }

    @Test("Sample-rate banner shows matched state when hardware matches the file")
    func sampleRateBannerMatchedState() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/matched.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.sampleRateBanner.title == "Matched")
        #expect(player.contentViewState.sampleRateBanner.detail == "44.1 kHz")
        #expect(player.contentViewState.sampleRateBanner.style == .matched)
    }

    @Test("Sample-rate banner stays neutral when stopped and a supported mismatch exists")
    func sampleRateBannerNeutralStateBeforeSupportedMismatchPlayback() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(
                deviceInfo: AudioDeviceInfo(
                    name: "Test Device",
                    currentSampleRate: 44_100,
                    supportedSampleRates: [44_100, 96_000]
                )
            ),
            trackLoader: StubTrackLoader(sampleRate: 96_000)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/switching.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)

        #expect(player.contentViewState.sampleRateBanner.title == "Ready")
        #expect(player.contentViewState.sampleRateBanner.detail == "96 kHz")
        #expect(player.contentViewState.sampleRateBanner.style == .idle)
    }

    @Test("Sample-rate banner shows switching state immediately during playback startup when the device can switch")
    func sampleRateBannerSwitchingStateDuringStartup() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(
                    currentSampleRate: 44_100,
                    setRateDelay: .milliseconds(200)
                ),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(
                deviceInfo: AudioDeviceInfo(
                    name: "Test Device",
                    currentSampleRate: 44_100,
                    supportedSampleRates: [44_100, 96_000]
                )
            ),
            trackLoader: StubTrackLoader(sampleRate: 96_000)
        )
        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/startup-switching.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)

        player.send(.togglePlayPause)

        #expect(player.contentViewState.sampleRateBanner.title == "Switching")
        #expect(player.contentViewState.sampleRateBanner.detail == "96 kHz -> 44.1 kHz")
        #expect(player.contentViewState.sampleRateBanner.style == .switching)
    }

    @Test("Sample-rate banner shows unsupported while playing and ready once stopped when device cannot match")
    func sampleRateBannerUnsupportedState() async {
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 96_000)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/unsupported.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.isPlaying)
        #expect(player.contentViewState.sampleRateBanner.title == "Unsupported Rate")
        #expect(player.contentViewState.sampleRateBanner.detail == "96 kHz -> 44.1 kHz")
        #expect(player.contentViewState.sampleRateBanner.style == .unsupported)

        player.send(.stop)

        #expect(player.contentViewState.sampleRateBanner.title == "Ready")
        #expect(player.contentViewState.sampleRateBanner.detail == "96 kHz")
        #expect(player.contentViewState.sampleRateBanner.style == .idle)
    }

    @Test("Selecting a playlist track during startup preserves autoplay intent")
    func selectingPlaylistTrackDuringStartupKeepsPlaybackIntent() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let firstURL = rootFolder.appending(path: "album/01-first.wav")
        let secondURL = rootFolder.appending(path: "album/02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstURL)
        try TemporaryFolder.writeWaveFile(at: secondURL)

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(
                    currentSampleRate: 96_000,
                    setRateDelay: .milliseconds(200)
                ),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstURL: LoadedAudioData(data: WaveData.make(), fileName: "01-first.wav", fileExtension: "wav", displayTitle: "01-first.wav", sampleRate: 44_100, duration: 1),
                secondURL: LoadedAudioData(data: WaveData.make(), fileName: "02-second.wav", fileExtension: "wav", displayTitle: "02-second.wav", sampleRate: 48_000, duration: 1)
            ])
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)

        player.send(.togglePlayPause)
        player.send(.selectPlaylistTrack(index: 1))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "02-second.wav")
        #expect(player.contentViewState.isPlaying == true)
        #expect(player.contentViewState.hasLoadedFile)
    }

    @Test("Playback start failure shows an error without leaving loading active")
    func playbackStartFailureDoesNotLeaveLoadingStateActive() async throws {
        let failingPlayers = RecordingPlayerFactory(playResult: false)
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: failingPlayers.makePlayer
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/failing.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.hasLoadedFile)
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.isPlaying == false)
        let banner = player.contentViewState.sampleRateBanner
        #expect(banner.style == .error)
        #expect(banner.title == "Couldn’t Start Playback")
        #expect(banner.detail == "Check your audio output, then press Play.")
        #expect(banner.helpText.contains("Test Device"))
        #expect(player.contentViewState.currentTrackTitle == "failing.wav")
        #expect(player.contentViewState.duration == 1)

        let installed = try #require(failingPlayers.latestPlayer)
        installed.playResult = true
        player.send(.togglePlayPause)
        await player.waitForCurrentLoad()
        #expect(installed.playCallCount == 2)
        #expect(player.contentViewState.isPlaying)
        #expect(player.contentViewState.sampleRateBanner.style == .matched)
        player.send(.stop)
    }
}
