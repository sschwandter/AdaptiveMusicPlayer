import AdaptiveMusicPlayerCore
import Foundation

@MainActor
final class AudioHardwareMonitor {
    private let stateStore: PlaybackStateStore
    private let hardwareObserver: AudioHardwareObserving
    private let hardwareInfoProvider: AudioHardwareInfoProviding
    // Monotonic counter for latest-wins ordering so a slower Core Audio query
    // finishing late cannot overwrite a newer device snapshot.
    private var refreshGeneration: UInt64 = 0
    private var acceptedGeneration: UInt64 = 0
    private var latestInfo: AudioDeviceInfo?

    init(
        stateStore: PlaybackStateStore,
        hardwareObserver: AudioHardwareObserving,
        hardwareInfoProvider: AudioHardwareInfoProviding
    ) {
        self.stateStore = stateStore
        self.hardwareObserver = hardwareObserver
        self.hardwareInfoProvider = hardwareInfoProvider
    }

    /// Begin observing hardware changes.
    ///
    /// When `initialRefresh` is `true`, the monitor performs one refresh
    /// immediately after subscribing so the UI does not have to remember to
    /// call `refreshHardwareInfo()` itself. This keeps the "start observing
    /// and seed initial state" responsibility in one place.
    func startObserving(initialRefresh: Bool = true) {
        hardwareObserver.startObserving { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshHardwareInfo()
            }
        }

        guard initialRefresh else { return }
        Task { @MainActor [weak self] in
            await self?.refreshHardwareInfo()
        }
    }

    func stopObserving() {
        hardwareObserver.stopObserving()
    }

    /// Polls, notifications and transition commits all share the same ordering.
    /// A slow caller still needs a result for its commit, so return the most
    /// recent completed snapshot, including nil after a device disconnect.
    func fetchHardwareInfo() async -> AudioDeviceInfo? {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        let deviceInfo = await hardwareInfoProvider.getCurrentAudioDeviceInfo()
        if generation > acceptedGeneration, !Task.isCancelled {
            acceptedGeneration = generation
            latestInfo = deviceInfo
        }
        return latestInfo
    }

    func refreshHardwareInfo() async {
        let deviceInfo = await fetchHardwareInfo()
        guard !Task.isCancelled else { return }
        stateStore.dispatch(.hardwareInfoChanged(deviceInfo))
    }
}
