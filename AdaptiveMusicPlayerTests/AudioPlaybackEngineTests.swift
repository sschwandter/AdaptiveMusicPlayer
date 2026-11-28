import Testing
import Foundation
@preconcurrency import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioPlaybackEngine Tests")
@MainActor
struct AudioPlaybackEngineTests {

    @Test("Sample-rate sync requests the file rate when hardware differs")
    func syncRequestsFileSampleRateWhenMismatched() async throws {
        let sampleRateManager = RecordingSampleRateManager(currentSampleRate: 44_100)
        let engine = AudioPlaybackEngine(
            sampleRateManager: sampleRateManager,
            makePlayer: StubAudioPlayer.make
        )
        let audioInfo = try engine.install(
            audioData: Self.makeAudioData(sampleRate: 96_000),
            volume: 1.0
        )

        try await engine.syncSampleRateIfNeeded(for: audioInfo)
        let playingAudioInfo = try engine.startPlaying(isAtEnd: false)

        #expect(await sampleRateManager.recordedSampleRates() == [96_000])
        #expect(playingAudioInfo == audioInfo)
        #expect(engine.hasActivePlayer)
    }

    @Test("Sample-rate sync skips switching when hardware already matches")
    func syncSkipsSampleRateSwitchWhenAlreadyMatched() async throws {
        let sampleRateManager = RecordingSampleRateManager(currentSampleRate: 96_000)
        let engine = AudioPlaybackEngine(
            sampleRateManager: sampleRateManager,
            makePlayer: StubAudioPlayer.make
        )
        let audioInfo = try engine.install(
            audioData: Self.makeAudioData(sampleRate: 96_000),
            volume: 1.0
        )

        try await engine.syncSampleRateIfNeeded(for: audioInfo)
        let playingAudioInfo = try engine.startPlaying(isAtEnd: false)

        #expect(await sampleRateManager.recordedSampleRates().isEmpty)
        #expect(playingAudioInfo == audioInfo)
        #expect(engine.hasActivePlayer)
    }

    @Test("Sample-rate sync propagates cooperative cancellation instead of swallowing it")
    func syncPropagatesCancellation() async throws {
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(
                currentSampleRate: 44_100,
                setRateDelay: .seconds(5)
            ),
            makePlayer: StubAudioPlayer.make
        )
        let audioInfo = AudioInfo(
            fileName: "hi-res.wav",
            displayTitle: "Hi-Res",
            duration: 1,
            sampleRate: 96_000
        )

        let syncTask = Task {
            try await engine.syncSampleRateIfNeeded(for: audioInfo)
        }
        try await Task.sleep(for: .milliseconds(20))
        syncTask.cancel()

        await #expect(throws: CancellationError.self) {
            try await syncTask.value
        }
    }

    @Test("Sample-rate sync tolerates hardware refusal so playback can still start")
    func syncToleratesHardwareRefusal() async throws {
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(
                currentSampleRate: 44_100,
                setRateError: SampleRateManagerError.unsupportedSampleRate(rate: 96_000)
            ),
            makePlayer: StubAudioPlayer.make
        )
        let audioInfo = AudioInfo(
            fileName: "hi-res.wav",
            displayTitle: "Hi-Res",
            duration: 1,
            sampleRate: 96_000
        )

        try await engine.syncSampleRateIfNeeded(for: audioInfo)
    }

    @Test("Playing a finished track rewinds to the start before restarting")
    func playFinishedTrackRewindsToStart() throws {
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        _ = try engine.install(audioData: Self.makeAudioData(sampleRate: 44_100), volume: 1.0)
        _ = try engine.seek(to: 0.75)

        _ = try engine.startPlaying(isAtEnd: true)

        #expect(players.playCount == 1)
        #expect(players.lastPlayStartTime == 0)
        #expect(players.latestPlayer?.currentTime == 0)
    }

    @Test("Start playing throws playbackStartFailed when AVAudioPlayer fails to start")
    func playFailureThrowsPlaybackStartFailed() throws {
        let players = RecordingPlayerFactory(playResult: false)
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        _ = try engine.install(audioData: Self.makeAudioData(sampleRate: 44_100), volume: 1.0)

        #expect(throws: PlaybackError.playbackStartFailed) {
            _ = try engine.startPlaying(isAtEnd: false)
        }
        #expect(players.playCount == 1)
    }

    @Test("Seek clamps bounds, skip moves by 10 seconds, and stop resets position")
    func seekSkipAndStopUpdatePlayerPosition() throws {
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: players.makePlayer
        )
        _ = try engine.install(
            audioData: Self.makeAudioData(sampleRate: 44_100, duration: 25),
            volume: 1.0
        )

        #expect(try engine.seek(to: 12) == 12)
        #expect(players.latestPlayer?.currentTime == 12)
        #expect(try engine.seek(to: -5) == 0)
        #expect(try engine.seek(to: 99) == 25)
        #expect(try engine.skipBackward(from: 14) == 4)
        #expect(try engine.skipForward(from: 18) == 25)

        _ = engine.stop()
        #expect(players.latestPlayer?.currentTime == 0)
        #expect(players.latestPlayer?.stopCallCount == 1)
    }

    @Test("Failed install preserves the previously installed player")
    func failedInstallPreservesExistingPlayer() throws {
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        let originalInfo = try engine.install(
            audioData: Self.makeAudioData(fileName: "original.wav", sampleRate: 44_100),
            volume: 0.75
        )

        let corruptData = LoadedAudioData(
            data: Data("not-valid-audio".utf8),
            fileName: "broken.wav",
            fileExtension: "wav",
            displayTitle: "Broken",
            sampleRate: 48_000,
            duration: 1
        )

        #expect(throws: (any Error).self) {
            _ = try engine.install(audioData: corruptData, volume: 0.75)
        }

        #expect(engine.hasActivePlayer)
        #expect(engine.currentAudioInfo == originalInfo)
        #expect(try engine.startPlaying(isAtEnd: false) == originalInfo)
    }

    @Test("Volume setter clamps values synchronously")
    func setVolumeClampsSynchronously() {
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )

        #expect(engine.setVolume(0.6) == 0.6)
        #expect(engine.setVolume(-0.5) == 0.0)
        #expect(engine.setVolume(1.5) == 1.0)
    }

    @Test("Progress tracking returns AsyncStream with correct configuration")
    func progressTrackingReturnsAsyncStream() async throws {
        let tracker = RecordingPlaybackProgressTracker()
        let engine = AudioPlaybackEngine(
            sampleRateManager: StubSampleRateManager(),
            makePlayer: StubAudioPlayer.make
        )
        _ = try engine.install(audioData: Self.makeAudioData(sampleRate: 44_100), volume: 1.0)

        let stream = engine.trackProgress(
            using: tracker,
            updateInterval: 0.25
        )

        let task = Task {
            for await _ in stream {}
        }

        try await waitUntil { tracker.updateInterval == 0.25 }
        #expect(tracker.updateInterval == 0.25)

        task.cancel()
    }

    private static func makeAudioData(
        fileName: String = "test.wav",
        sampleRate: Double,
        duration: Double = 1
    ) -> LoadedAudioData {
        LoadedAudioData(
            data: WaveData.make(),
            fileName: fileName,
            fileExtension: "wav",
            displayTitle: fileName,
            sampleRate: sampleRate,
            duration: duration
        )
    }
}
