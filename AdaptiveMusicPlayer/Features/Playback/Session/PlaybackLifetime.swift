import AdaptiveMusicPlayerCore
import Foundation

/// Owns the progress stream and the fallback hardware poll for one playback
/// session at a time. The controller decides how to handle terminal events.
@MainActor
final class PlaybackLifetime {
    private let progressTracker: PlaybackProgressTracking
    private let stateStore: PlaybackStateStore
    private let fetchHardwareInfo: @MainActor () async -> AudioDeviceInfo?
    private let hardwareRefreshInterval: Duration
    private var progressTrackingTask: Task<Void, Never>?
    private var hardwareRefreshTask: Task<Void, Never>?

    init(
        progressTracker: PlaybackProgressTracking,
        stateStore: PlaybackStateStore,
        fetchHardwareInfo: @escaping @MainActor () async -> AudioDeviceInfo?,
        hardwareRefreshInterval: Duration = .seconds(5)
    ) {
        self.progressTracker = progressTracker
        self.stateStore = stateStore
        self.fetchHardwareInfo = fetchHardwareInfo
        self.hardwareRefreshInterval = hardwareRefreshInterval
    }

    isolated deinit {
        stop()
    }

    func start(
        engine: AudioPlaybackEngine,
        startPlaying: () throws -> Void,
        onEvent: @escaping @MainActor (ProgressEvent) -> Void
    ) rethrows {
        stop()
        // Register before play() so even a synchronous finish is buffered.
        let stream = engine.trackProgress(using: progressTracker, updateInterval: 0.1)
        do {
            try startPlaying()
        } catch {
            stop()
            throw error
        }

        progressTrackingTask = Task { @MainActor in
            for await event in stream {
                // A delivered event can resume after Stop or a replacement.
                guard !Task.isCancelled else { return }
                onEvent(event)
            }
        }

        // Some devices change rate without sending a Core Audio notification.
        // Capture the read independently so suspension cannot keep this owner alive.
        hardwareRefreshTask = Task { @MainActor [hardwareRefreshInterval, fetchHardwareInfo, weak stateStore] in
            while !Task.isCancelled {
                try? await Task.sleep(for: hardwareRefreshInterval)
                guard !Task.isCancelled else { return }
                let deviceInfo = await fetchHardwareInfo()
                guard !Task.isCancelled else { return }
                stateStore?.dispatch(.hardwareInfoChanged(deviceInfo))
            }
        }
    }

    func stop() {
        progressTrackingTask?.cancel()
        progressTrackingTask = nil
        hardwareRefreshTask?.cancel()
        hardwareRefreshTask = nil
        progressTracker.stopTracking()
    }
}
