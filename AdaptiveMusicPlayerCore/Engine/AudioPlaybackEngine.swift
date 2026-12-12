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
///   `skipForward`, `skipBackward`, `setVolume`) are synchronous on `@MainActor`,
///   so async loads or startups cannot interleave inside the engine or start
///   audio on a replaced player.
/// - `PlaybackSessionState` is the sole authoritative playback state; the
///   engine does not maintain a parallel state machine or emit state echoes.
/// - `syncSampleRateIfNeeded(for:)` is `nonisolated` and touches only
///   immutable `Sendable` dependencies, making it compile-time impossible for
///   sample-rate switching to mutate `player`.
@MainActor
public final class AudioPlaybackEngine {
    private enum Constants {
        static let skipInterval: TimeInterval = 10.0
    }

    // MARK: - Runtime State

    private var player: AVAudioPlayer?
    private var installedAudioInfo: AudioInfo?

    /// Returns whether the engine has an active `AVAudioPlayer` installed.
    public var hasActivePlayer: Bool { player != nil }

    /// Metadata for the currently installed `AVAudioPlayer`, if any.
    public var currentAudioInfo: AudioInfo? { installedAudioInfo }

    /// Live position for synchronous transport commits between progress ticks.
    public var currentTime: TimeInterval { player?.currentTime ?? 0 }

    // MARK: - Dependencies

    private let sampleRateManager: SampleRateManaging
    private let makePlayer: @MainActor (Data, String) throws -> AVAudioPlayer

    // MARK: - Initialization

    public init(
        sampleRateManager: SampleRateManaging = CoreAudioSampleRateManager(),
        makePlayer: @escaping @MainActor (Data, String) throws -> AVAudioPlayer = { data, fileTypeHint in
            try AVAudioPlayer(data: data, fileTypeHint: fileTypeHint)
        }
    ) {
        self.sampleRateManager = sampleRateManager
        self.makePlayer = makePlayer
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
        let newPlayer = try makePlayer(audioData.data, audioData.fileExtension)

        let clampedVolume = max(0, min(volume, 1))
        newPlayer.volume = Float(clampedVolume)

        if let existingPlayer = player {
            existingPlayer.stop()
            existingPlayer.currentTime = 0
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

    // MARK: - Sample-Rate Sync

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
                try await sampleRateManager.setSampleRate(targetSampleRate)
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

        if isAtEnd {
            player.currentTime = 0
        }

        // Prepare against the current output-device configuration, but do not
        // treat a failed prepare as terminal. On headless/CI macOS runners,
        // `prepareToPlay()` can report failure even though the playback start
        // path remains testable via `play()`.
        player.prepareToPlay()
        guard player.play() else {
            throw PlaybackError.playbackStartFailed
        }

        return audioInfo
    }

    /// Pause playback on the currently installed player.
    public func pause() throws -> AudioInfo {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        player.pause()
        return audioInfo
    }

    /// Stop playback and reset to the beginning of the currently installed player.
    @discardableResult
    public func stop() -> AudioInfo? {
        guard let player, let audioInfo = installedAudioInfo else { return nil }

        player.stop()
        player.currentTime = 0
        return audioInfo
    }

    // MARK: - Seeking

    public func seek(to time: Double) throws -> Double {
        guard let player, let audioInfo = installedAudioInfo else {
            throw PlaybackError.noFileLoaded
        }

        let clampedTime = audioInfo.clampSeekTime(time)
        player.currentTime = clampedTime
        return clampedTime
    }

    public func skipForward(from currentTime: Double) throws -> Double {
        guard let audioInfo = installedAudioInfo, player != nil else {
            throw PlaybackError.noFileLoaded
        }

        let newTime = audioInfo.skipForward(from: currentTime, by: Constants.skipInterval)
        return try seek(to: newTime)
    }

    public func skipBackward(from currentTime: Double) throws -> Double {
        guard let audioInfo = installedAudioInfo, player != nil else {
            throw PlaybackError.noFileLoaded
        }

        let newTime = audioInfo.skipBackward(from: currentTime, by: Constants.skipInterval)
        return try seek(to: newTime)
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
            // Run registration on this actor through its first suspension.
            // A regular Task would leave play() without a delegate.
            let task = Task.immediate { @MainActor in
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
