import Testing
import Foundation
import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackProgressTracker Tests")
@MainActor
struct PlaybackProgressTrackerTests {

    /// Collects terminal events from a progress stream on the main actor so tests
    /// can observe `.finished` / `.failed` without racing on a local var.
    @MainActor
    private final class ProgressEventCollector {
        private(set) var didFinish = false
        private(set) var didFail = false
        private(set) var failureReason: String?

        func consume(_ stream: AsyncStream<ProgressEvent>) -> Task<Void, Never> {
            Task { @MainActor in
                for await event in stream {
                    switch event {
                    case .progress:
                        break
                    case .finished:
                        didFinish = true
                    case .failed(let reason):
                        didFail = true
                        failureReason = reason
                    }
                }
            }
        }
    }

    private func makeProgressStream(
        tracker: PlaybackProgressTracker,
        player: AVAudioPlayer,
        updateInterval: TimeInterval = 1
    ) -> AsyncStream<ProgressEvent> {
        AsyncStream<ProgressEvent> { continuation in
            Task { @MainActor in
                await tracker.trackProgressStream(
                    player: player,
                    updateInterval: updateInterval,
                    continuation: continuation
                )
            }
        }
    }

    @Test("Retired callbacks cannot finish a new stream on the same player",
          arguments: [true, false])
    func samePlayerRestart(finish: Bool) async throws {
        let player = try StubAudioPlayer()
        let tracker = PlaybackProgressTracker()
        func register() -> (AsyncStream<ProgressEvent>, Task<Void, Never>) {
            let (stream, continuation) = AsyncStream<ProgressEvent>.makeStream()
            let producer = Task.immediate { @MainActor in
                await tracker.trackProgressStream(player: player, updateInterval: 1, continuation: continuation)
            }
            return (stream, producer)
        }
        let (_, firstTask) = register()
        defer { firstTask.cancel() }
        let retired = try #require(player.delegate)
        func sendOldEvent() {
            if finish {
                retired.audioPlayerDidFinishPlaying?(player, successfully: true)
            } else {
                retired.audioPlayerDecodeErrorDidOccur?(player, error: nil)
            }
        }

        sendOldEvent()
        tracker.stopTracking()
        let (stream, nextTask) = register()
        defer { nextTask.cancel() }
        let current = try #require(player.delegate)
        let collector = ProgressEventCollector()
        let consumer = collector.consume(stream)
        defer { consumer.cancel() }
        // Also simulate an old delegate invoked only after replacement.
        sendOldEvent()
        await Task { @MainActor in }.value
        #expect(player.delegate === current)
        current.audioPlayerDecodeErrorDidOccur?(player, error: NSError(
            domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Current failure"]
        ))
        try await waitUntil { collector.didFail || collector.didFinish }
        #expect(collector.didFail)
        #expect(!collector.didFinish)
        #expect(collector.failureReason == "Current failure")
        #expect(player.delegate == nil)
    }

    @Test("Ignoring finish and decode-error callbacks from a previously tracked player")
    func ignoresStaleFinishCallbacks() async throws {
        let tracker = PlaybackProgressTracker()
        let stalePlayer = try StubAudioPlayer()
        let activePlayer = try StubAudioPlayer()
        let collector = ProgressEventCollector()

        let consumer = collector.consume(
            makeProgressStream(tracker: tracker, player: activePlayer)
        )
        try await Task.sleep(for: .milliseconds(20))

        // Callbacks from a player that is no longer the tracked one must be ignored.
        tracker.audioPlayerDidFinishPlaying(stalePlayer, successfully: true)
        tracker.audioPlayerDidFinishPlaying(stalePlayer, successfully: false)
        tracker.audioPlayerDecodeErrorDidOccur(stalePlayer, error: NSError(domain: "Test", code: 1))
        try await Task.sleep(for: .milliseconds(20))
        #expect(collector.didFinish == false)
        #expect(collector.didFail == false)

        // The currently tracked player's finish ends the stream.
        tracker.audioPlayerDidFinishPlaying(activePlayer, successfully: true)
        try await waitUntil { collector.didFinish }
        #expect(collector.didFinish)
        #expect(collector.didFail == false)

        consumer.cancel()
    }

    @Test("Unsuccessful finish emits failed instead of finished")
    func unsuccessfulFinishEmitsFailed() async throws {
        let tracker = PlaybackProgressTracker()
        let player = try StubAudioPlayer()
        let collector = ProgressEventCollector()

        let consumer = collector.consume(
            makeProgressStream(tracker: tracker, player: player)
        )
        try await Task.sleep(for: .milliseconds(20))

        tracker.audioPlayerDidFinishPlaying(player, successfully: false)
        try await waitUntil { collector.didFail }

        #expect(collector.didFail)
        #expect(collector.didFinish == false)
        #expect(collector.failureReason == nil)

        consumer.cancel()
    }

    @Test("Decode error callback emits failed with error description")
    func decodeErrorEmitsFailedWithReason() async throws {
        let tracker = PlaybackProgressTracker()
        let player = try StubAudioPlayer()
        let collector = ProgressEventCollector()

        let consumer = collector.consume(
            makeProgressStream(tracker: tracker, player: player)
        )
        try await Task.sleep(for: .milliseconds(20))

        let decodeError = NSError(
            domain: "TestDecode",
            code: 42,
            userInfo: [NSLocalizedDescriptionKey: "Corrupted audio frame"]
        )
        tracker.audioPlayerDecodeErrorDidOccur(player, error: decodeError)
        try await waitUntil { collector.didFail }

        #expect(collector.didFail)
        #expect(collector.didFinish == false)
        #expect(collector.failureReason == "Corrupted audio frame")

        consumer.cancel()
    }

    @Test("A stale session's cancelled cleanup does not clear a session that already replaced it")
    func cancelledSessionDoesNotClearNewerSession() async throws {
        let tracker = PlaybackProgressTracker()
        let stalePlayer = try StubAudioPlayer()
        let newPlayer = try StubAudioPlayer()

        let (staleStream, staleContinuation) = AsyncStream<ProgressEvent>.makeStream()
        let staleTask = Task { @MainActor in
            await tracker.trackProgressStream(
                player: stalePlayer,
                updateInterval: 0.02,
                continuation: staleContinuation
            )
        }
        let staleDrain = Task { @MainActor in
            for await _ in staleStream {}
        }

        try await Task.sleep(for: .milliseconds(20))
        staleTask.cancel()

        let (newStream, newContinuation) = AsyncStream<ProgressEvent>.makeStream()
        let collector = ProgressEventCollector()
        let newConsumer = collector.consume(newStream)
        let newTask = Task { @MainActor in
            await tracker.trackProgressStream(
                player: newPlayer,
                updateInterval: 1,
                continuation: newContinuation
            )
        }

        try await Task.sleep(for: .milliseconds(150))

        tracker.audioPlayerDidFinishPlaying(newPlayer, successfully: true)
        try await waitUntil { collector.didFinish }
        #expect(collector.didFinish)

        newConsumer.cancel()
        newTask.cancel()
        staleDrain.cancel()
    }

    @Test("Async progress stream emits finished when the delegate reports completion")
    func asyncProgressStreamFinishesFromDelegateCallback() async throws {
        let tracker = PlaybackProgressTracker()
        let player = try StubAudioPlayer()

        let stream = makeProgressStream(tracker: tracker, player: player)

        let firstEvent = Task { () -> ProgressEvent? in
            var iterator = stream.makeAsyncIterator()
            return await iterator.next()
        }

        try await Task.sleep(for: .milliseconds(20))
        tracker.audioPlayerDidFinishPlaying(player, successfully: true)

        let event = await firstEvent.value
        guard case .finished? = event else {
            Issue.record("Expected the async progress stream to emit `.finished`.")
            return
        }
    }
}
