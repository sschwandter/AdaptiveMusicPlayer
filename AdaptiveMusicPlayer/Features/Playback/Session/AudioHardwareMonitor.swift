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

    /// Pure read used by session transitions so fresh hardware info can be
    /// fetched off the critical commit path and applied atomically.
    func fetchHardwareInfo() async -> AudioDeviceInfo? {
        await hardwareInfoProvider.getCurrentAudioDeviceInfo()
    }

    func refreshHardwareInfo() async {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        let deviceInfo = await hardwareInfoProvider.getCurrentAudioDeviceInfo()
        guard generation == refreshGeneration else { return }
        stateStore.dispatch(.hardwareInfoChanged(deviceInfo))
    }
}
