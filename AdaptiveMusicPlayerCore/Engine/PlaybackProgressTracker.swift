import Foundation
import AVFoundation
import Combine

/// Protocol for tracking audio playback progress
@MainActor
public protocol PlaybackProgressTracking {
    /// Stop tracking playback progress
    func stopTracking()

    /// Track progress as an AsyncStream for modern Swift concurrency.
    /// - Parameters:
    ///   - player: The AVAudioPlayer to track
    ///   - updateInterval: How often to check progress (in seconds)
    ///   - continuation: The AsyncStream continuation to yield events to
    func trackProgressStream(
        player: AVAudioPlayer?,
        updateInterval: TimeInterval,
        continuation: AsyncStream<ProgressEvent>.Continuation
    ) async
}

/// Tracks audio playback progress using timer-based polling and delegate callbacks
/// for normal finish, unsuccessful termination, and decode errors.
public final class PlaybackProgressTracker: NSObject, PlaybackProgressTracking, AVAudioPlayerDelegate {

    // MARK: - Properties

    private var onPlaybackFinished: (() -> Void)?
    private var onPlaybackFailed: ((String?) -> Void)?
    private weak var trackedPlayer: AVAudioPlayer?

    /// Bumped by every `stopTracking()` call. A `trackProgressStream`
    /// invocation whose cancellation is only noticed after a newer session
    /// has already started (the polling loop only checks `Task.isCancelled`
    /// once per timer tick) uses this to recognize its trailing cleanup is
    /// stale, so it doesn't clear state that now belongs to the new session.
    private var generation = 0

    // MARK: - Public Methods

    public func stopTracking() {
        generation += 1
        onPlaybackFinished = nil
        onPlaybackFailed = nil
        trackedPlayer?.delegate = nil
        trackedPlayer = nil
    }

    public func trackProgressStream(
        player: AVAudioPlayer?,
        updateInterval: TimeInterval,
        continuation: AsyncStream<ProgressEvent>.Continuation
    ) async {
        guard let player else {
            continuation.finish()
            return
        }

        stopTracking()
        let myGeneration = generation

        // Weak reference to avoid retention cycles
        weak let weakPlayer = player
        trackedPlayer = player
        player.delegate = self

        // Use Timer.publish as an AsyncSequence for modern Swift concurrency
        let timerSequence = Timer.publish(every: updateInterval, on: .main, in: .common)
            .autoconnect()
            .values

        // Track if we've already terminated to avoid duplicate terminal events
        var hasTerminated = false

        onPlaybackFinished = {
            guard !hasTerminated else { return }
            hasTerminated = true
            continuation.yield(.finished)
            continuation.finish()
        }

        onPlaybackFailed = { reason in
            guard !hasTerminated else { return }
            hasTerminated = true
            continuation.yield(.failed(reason))
            continuation.finish()
        }

        // Process timer updates
        for await _ in timerSequence {
            guard !Task.isCancelled, !hasTerminated else { break }

            guard let currentPlayer = weakPlayer else {
                break
            }

            // Update current time from player
            let currentTime = currentPlayer.currentTime
            continuation.yield(.progress(currentTime))
        }

        if !hasTerminated {
            continuation.finish()
        }

        // A newer session may have already taken over the tracker's shared
        // state by the time this cancelled loop wakes up; only tear it down
        // if no one has replaced this invocation in the meantime.
        if generation == myGeneration {
            stopTracking()
        }
    }

    // MARK: - AVAudioPlayerDelegate

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedPlayerID = ObjectIdentifier(player)

        // Delegate is called on an arbitrary thread; hop to main actor and verify
        // against the still-live `trackedPlayer` so a recycled address cannot match.
        Task { @MainActor in
            guard let trackedPlayer, ObjectIdentifier(trackedPlayer) == finishedPlayerID else { return }
            if flag {
                onPlaybackFinished?()
            } else {
                onPlaybackFailed?(nil)
            }
        }
    }

    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let failedPlayerID = ObjectIdentifier(player)
        let message = error?.localizedDescription

        Task { @MainActor in
            guard let trackedPlayer, ObjectIdentifier(trackedPlayer) == failedPlayerID else { return }
            onPlaybackFailed?(message)
        }
    }
}
