import Foundation
@preconcurrency import AVFoundation

/// Events emitted during playback progress tracking
public enum ProgressEvent: Sendable, Equatable {
    case progress(Double)   // Current playback time
    case finished           // Playback reached end normally
    case failed(String?)    // Playback stopped unsuccessfully or hit a decode error
}

/// Passive, synchronous-commit playback runtime around `AVAudioPlayer`.
///
/// Design invariants:
/// - All player mutations (`install`, `startPlaying`, `pause`, `stop`, `seek`,
///   `setVolume`) are synchronous on `@MainActor`, so async loads or startups
///   cannot interleave inside the engine or start audio on a replaced player.
/// - `AudioPlayerSessionState` is the sole authoritative playback state; the
///   engine does not maintain a parallel state machine or emit state echoes.
/// - `syncSampleRateIfNeeded(for:)` is `nonisolated` and touches only
///   immutable `Sendable` dependencies, making it compile-time impossible for
///   sample-rate switching to mutate `player`.
@MainActor
public final class AudioPlaybackEngine {
    // MARK: - Runtime State

    private var player: AVAudioPlayer?
    private var installedAudioInfo: AudioInfo?

    /// Returns whether the engine has an active `AVAudioPlayer` installed.
    public var hasActivePlayer: Bool { player != nil }

    /// Metadata for the currently installed `AVAudioPlayer`, if any.
    public var currentAudioInfo: AudioInfo? { installedAudioInfo }

    // MARK: - Dependencies

    private let playbackControlOperation: PlaybackControlOperationProtocol
    private let seekingOperation: SeekingOperationProtocol
    private let syncSampleRateOperation: SyncSampleRateOperationProtocol
    private let sampleRateManager: SampleRateManaging

    // MARK: - Initialization

    public init(
        playbackControlOperation: PlaybackControlOperationProtocol = PlaybackControlOperation(),
        seekingOperation: SeekingOperationProtocol = SeekingOperation(),
        syncSampleRateOperation: SyncSampleRateOperationProtocol = SyncSampleRateOperation(),
        sampleRateManager: SampleRateManaging = CoreAudioSampleRateManager()
    ) {
        self.playbackControlOperation = playbackControlOperation
        self.seekingOperation = seekingOperation
        self.syncSampleRateOperation = syncSampleRateOperation
        self.sampleRateManager = sampleRateManager
    }

    // MARK: - Synchronous Track Installation

    /// Install prepared audio data as the active `AVAudioPlayer` synchronously
    /// on `@MainActor`.
    ///
    /// Does not call `prepareToPlay()`: playback startup may first switch the
    /// hardware sample rate, and preparing before that switch can leave the
    /// underlying AudioQueue tied to a stale device configuration.
    ///
    /// If `AVAudioPlayer` initialization throws, any previously installed
    /// player and `currentAudioInfo` remain untouched.
    public func install(audioData: LoadedAudioData, volume: Double) throws -> AudioInfo {
        let newPlayer = try AVAudioPlayer(
            data: audioData.data,
            fileTypeHint: audioData.fileExtension
        )

        let clampedVolume = max(0, min(volume, 1))
        newPlayer.volume = Float(clampedVolume)

        if let existingPlayer = player {
            playbackControlOperation.stop(player: existingPlayer)
        }

        let audioInfo = AudioInfo(
            fileName: audioData.fileName,
            displayTitle: audioData.displayTitle,
            duration: audioData.duration,
            sampleRate: audioData.sampleRate
        )

        player = newPlayer
        installedAudioInfo = audioInfo
        return audioInfo
    }

    // MARK: - Stateless Sample-Rate Sync

    /// Synchronize the output hardware sample rate to match `audioInfo` when
    /// needed. Does not access or mutate `player`; propagates cooperative
    /// cancellation while tolerating hardware refusals so playback can still
    /// start resampled.
    public nonisolated func syncSampleRateIfNeeded(for audioInfo: AudioInfo) async throws {
        try Task.checkCancellation()

        let targetSampleRate = audioInfo.sampleRate
        guard targetSampleRate > 0 else { return }

        let currentSampleRate = await getCurrentHardwareSampleRate()
        try Task.checkCancellation()

        if currentSampleRate <= 0 ||
            !SampleRateSupport.matches(currentSampleRate, targetSampleRate)
        {
            do {
                try await syncSampleRateOperation.execute(
                    audioInfo: audioInfo,
                    sampleRateManager: sampleRateManager
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Playback should still start even if the device refuses the requested rate.
            }
        }

        try Task.checkCancellation()
    }

    // MARK: - Synchronous Playback Control

    /// Start or resume playback on the currently installed player.
    public func startPlaying(isAtEnd: Bool) throws -> AudioInfo {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        try playbackControlOperation.play(player: player, isAtEnd: isAtEnd)
        return audioInfo
    }

    /// Pause playback on the currently installed player.
    public func pause() throws -> AudioInfo {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        playbackControlOperation.pause(player: player)
        return audioInfo
    }

    /// Stop playback and reset to the beginning of the currently installed player.
    @discardableResult
    public func stop() -> AudioInfo? {
        guard let player, let audioInfo = installedAudioInfo else { return nil }

        playbackControlOperation.stop(player: player)
        return audioInfo
    }

    // MARK: - Seeking

    public func seek(to time: Double) throws -> Double {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        return try seekingOperation.seek(to: time, player: player, audioInfo: audioInfo)
    }

    public func skipForward(from currentTime: Double) throws -> Double {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        return try seekingOperation.skipForward(from: currentTime, player: player, audioInfo: audioInfo)
    }

    public func skipBackward(from currentTime: Double) throws -> Double {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        return try seekingOperation.skipBackward(from: currentTime, player: player, audioInfo: audioInfo)
    }

    // MARK: - Volume Control

    /// Set playback volume clamped to `0.0...1.0` and return the applied value.
    @discardableResult
    public func setVolume(_ volume: Double) -> Double {
        let clampedVolume = max(0, min(volume, 1))
        player?.volume = Float(clampedVolume)
        return clampedVolume
    }

    // MARK: - Hardware Info

    public nonisolated func getCurrentHardwareSampleRate() async -> Double {
        await sampleRateManager.getCurrentSampleRate() ?? 0
    }

    // MARK: - Progress Tracking

    /// Returns raw progress events for the currently installed player.
    public func trackProgress(
        using tracker: PlaybackProgressTracking,
        updateInterval: TimeInterval
    ) -> AsyncStream<ProgressEvent> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                await tracker.trackProgressStream(
                    player: self.player,
                    updateInterval: updateInterval,
                    continuation: continuation
                )
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
