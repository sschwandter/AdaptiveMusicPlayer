import Foundation

// MARK: - Domain Data

/// Audio file information with business rules
public struct AudioInfo: Equatable, Sendable {
    public let fileName: String
    public let displayTitle: String
    public let duration: Double
    public let sampleRate: Double

    public init(
        fileName: String,
        displayTitle: String,
        duration: Double,
        sampleRate: Double
    ) {
        self.fileName = fileName
        self.displayTitle = displayTitle
        self.duration = duration
        self.sampleRate = sampleRate
    }

    // MARK: - Business Rules

    /// Clamp seek time to valid range [0, duration]
    public func clampSeekTime(_ time: Double) -> Double {
        max(0, min(time, duration))
    }

    /// Calculate valid skip forward time
    public func skipForward(from currentTime: Double, by interval: Double) -> Double {
        clampSeekTime(currentTime + interval)
    }

    /// Calculate valid skip backward time
    public func skipBackward(from currentTime: Double, by interval: Double) -> Double {
        clampSeekTime(currentTime - interval)
    }
}

/// Sendable audio payload and metadata produced by off-main-actor loading.
/// Crosses the concurrency boundary to `@MainActor`, where `AudioPlaybackEngine`
/// constructs `AVAudioPlayer`.
public struct LoadedAudioData: Sendable {
    public let data: Data
    public let fileName: String
    public let fileExtension: String
    public let displayTitle: String
    public let sampleRate: Double
    public let duration: Double

    public init(
        data: Data,
        fileName: String,
        fileExtension: String,
        displayTitle: String,
        sampleRate: Double,
        duration: Double
    ) {
        self.data = data
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.displayTitle = displayTitle
        self.sampleRate = sampleRate
        self.duration = duration
    }
}

// MARK: - Domain Errors

/// Errors that can occur in the playback domain
public enum PlaybackError: LocalizedError, Equatable, Sendable {
    case notReady
    case noFileLoaded
    case alreadyPlaying
    case notPlaying
    case playbackStartFailed
    case playbackInterrupted(String?)
    case loadingCancelled
    case loadFailed(String)
    case sampleRateSyncFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notReady:
            return "Audio player is not ready"
        case .noFileLoaded:
            return "No audio file loaded"
        case .alreadyPlaying:
            return "Audio is already playing"
        case .notPlaying:
            return "Audio is not playing"
        case .playbackStartFailed:
            return "Failed to start audio playback"
        case .playbackInterrupted(let message):
            if let message, !message.isEmpty {
                return "Playback interrupted: \(message)"
            }
            return "Audio playback stopped unexpectedly"
        case .loadingCancelled:
            return "Loading cancelled"
        case .loadFailed(let message):
            return "Error loading file: \(message)"
        case .sampleRateSyncFailed(let message):
            return "Failed to set sample rate: \(message)"
        }
    }
}
