import Foundation
import AVFoundation

/// Protocol for controlling AVAudioPlayer playback
public protocol PlaybackControlOperationProtocol: Sendable {
    /// Start or resume playback
    /// - Parameters:
    ///   - player: The audio player instance
    ///   - isAtEnd: Whether playback is at the end (finished state)
    /// - Throws: PlaybackError if playback cannot be started
    func play(player: AVAudioPlayer, isAtEnd: Bool) throws

    /// Pause playback
    /// - Parameter player: The audio player instance
    func pause(player: AVAudioPlayer)

    /// Stop playback and reset to beginning
    /// - Parameter player: The audio player instance
    func stop(player: AVAudioPlayer)
}

/// Stateless AVAudioPlayer playback control operations.
/// Always invoked on `@MainActor` via `AudioPlaybackEngine`.
public final class PlaybackControlOperation: PlaybackControlOperationProtocol {

    public init() {}

    public func play(player: AVAudioPlayer, isAtEnd: Bool) throws {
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
    }

    public func pause(player: AVAudioPlayer) {
        player.pause()
    }

    public func stop(player: AVAudioPlayer) {
        player.stop()
        player.currentTime = 0
    }
}
