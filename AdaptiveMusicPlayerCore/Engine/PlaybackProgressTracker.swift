import Foundation
import AVFoundation
import Combine

/// Protocol for tracking audio playback progress
@MainActor
public protocol PlaybackProgressTracking {
    /// Stop tracking playback progress
    func stopTracking()

    /// Track progress as an AsyncStream for modern Swift concurrency.
    /// Install delegate callbacks before the first suspension so immediate
    /// playback events can be buffered before the consumer starts.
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

    private var activeStream: AsyncStream<ProgressEvent>.Continuation?
    private weak var trackedPlayer: AVAudioPlayer?
    private var registration: StreamDelegate?

    /// Bumped by every `stopTracking()` call. A `trackProgressStream`
    /// invocation whose cancellation is only noticed after a newer session
    /// has already started (the polling loop only checks `Task.isCancelled`
    /// once per timer tick) uses this to recognize its trailing cleanup is
    /// stale, so it doesn't clear state that now belongs to the new session.
    private var generation = 0

    // MARK: - Public Methods

    public func stopTracking() {
        generation += 1
        if trackedPlayer?.delegate === registration {
            trackedPlayer?.delegate = nil
        }
        registration = nil
        trackedPlayer = nil
        // Also cancel the producer via onTermination if play() was rejected
        // before any consumer started iterating the stream.
        activeStream?.finish()
        activeStream = nil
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

        // Capture weakly so the polling loop exits if the player is replaced and deallocated.
        weak let weakPlayer = player
        activeStream = continuation
        trackedPlayer = player
        // A resumed player has the same identity. Capture the generation at
        // registration, before either the callback or the main-actor hop.
        let delegate = StreamDelegate { [weak self] playerID, event in
            Task { @MainActor in
                guard let self, self.generation == myGeneration,
                      let current = self.trackedPlayer, ObjectIdentifier(current) == playerID else { return }
                self.activeStream?.yield(event)
                self.stopTracking()
            }
        }
        registration = delegate
        player.delegate = delegate

        let timerSequence = Timer.publish(every: updateInterval, on: .main, in: .common)
            .autoconnect()
            .values

        for await _ in timerSequence {
            guard !Task.isCancelled, generation == myGeneration else { break }

            guard let currentPlayer = weakPlayer else {
                break
            }

            let currentTime = currentPlayer.currentTime
            continuation.yield(.progress(currentTime))
        }

        // A newer session may have already taken over the tracker's shared
        // state by the time this cancelled loop wakes up; only tear it down
        // if no one has replaced this invocation in the meantime.
        if generation == myGeneration {
            stopTracking()
        }
    }

    // Keep the public delegate entry points for callers forwarding events.
    // AVAudioPlayer itself receives a different delegate for each stream.

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        registration?.audioPlayerDidFinishPlaying(player, successfully: flag)
    }

    public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        registration?.audioPlayerDecodeErrorDidOccur(player, error: error)
    }
}

private final class StreamDelegate: NSObject, AVAudioPlayerDelegate {
    private let send: @Sendable (ObjectIdentifier, ProgressEvent) -> Void

    init(send: @escaping @Sendable (ObjectIdentifier, ProgressEvent) -> Void) {
        self.send = send
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        send(ObjectIdentifier(player), flag ? .finished : .failed(nil))
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        send(ObjectIdentifier(player), .failed(error?.localizedDescription))
    }
}
