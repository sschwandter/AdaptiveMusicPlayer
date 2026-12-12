import CoreAudio
import Foundation
import Synchronization
import Testing
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@MainActor
struct HardwareOrderingTests {
    @Test("Poll, transition and observer reads share snapshot ordering",
          arguments: [false, true], [false, true])
    func overlappingReads(observerFirst: Bool, disconnect: Bool) async throws {
        let newer = disconnect ? nil : AudioDeviceInfo(
            name: "New output", currentSampleRate: 96_000, supportedSampleRates: [96_000]
        )
        let provider = DelayedHardwareProvider(newer: newer)
        let store = PlaybackStateStore()
        let monitor = AudioHardwareMonitor(
            stateStore: store, hardwareObserver: StubAudioHardwareObserver(), hardwareInfoProvider: provider
        )
        func poll() async {
            let info = await monitor.fetchHardwareInfo()
            store.dispatch(.hardwareInfoChanged(info))
        }
        let older = Task {
            if observerFirst { await monitor.refreshHardwareInfo() } else { await poll() }
        }
        await provider.waitForFirstRead()
        if observerFirst { await poll() } else { await monitor.refreshHardwareInfo() }
        await provider.resumeFirstRead()
        await older.value
        #expect(store.hardwareDeviceName == (newer?.name ?? ""))
        #expect(store.hardwareSampleRate == (newer?.currentSampleRate ?? 0))
    }

    @Test("A cancelled switch settles before the replacement checks for a rate match")
    func delayedSwitch() async throws {
        let output = SimulatedRateOutput(id: 1, mode: .holdFirst)
        let manager = CoreAudioSampleRateManager(timeout: .seconds(2)) { output }
        let engine = AudioPlaybackEngine(sampleRateManager: manager)
        let first = Task { try await engine.syncSampleRateIfNeeded(for: track(96_000)) }
        try await waitUntil { output.requests == [96_000] }
        first.cancel()
        let replacement = Task { try await engine.syncSampleRateIfNeeded(for: track(44_100)) }
        // Keep the previous rate observable while the second task starts.
        try await Task.sleep(for: .milliseconds(20))
        output.completeFirstWrite()
        await #expect(throws: CancellationError.self) { try await first.value }
        try await replacement.value
        #expect(output.requests == [96_000, 44_100])
        #expect(output.nominalSampleRate == 44_100)
    }

    @Test("A new default output is checked when the original switch settles")
    func outputChange() async throws {
        let first = SimulatedRateOutput(id: 1, mode: .holdFirst)
        let next = SimulatedRateOutput(id: 2, mode: .immediate)
        let selected = Mutex(first)
        let manager = CoreAudioSampleRateManager(timeout: .seconds(2)) { selected.withLock { $0 } }
        let switching = Task { try await manager.setSampleRate(96_000) }
        try await waitUntil { first.requests == [96_000] }
        selected.withLock { $0 = next }
        first.completeFirstWrite()
        try await switching.value
        #expect(next.requests == [96_000])
        #expect(await manager.getCurrentSampleRate() == 96_000)
    }

    @Test("Timeout and refusal leave an accurate fallback and allow another request",
          arguments: [false, true])
    func fallback(refused: Bool) async throws {
        let output = SimulatedRateOutput(id: 1, mode: refused ? .refuseFirst : .holdFirst)
        let manager = CoreAudioSampleRateManager(timeout: .zero) { output }
        let engine = AudioPlaybackEngine(sampleRateManager: manager)
        try await engine.syncSampleRateIfNeeded(for: track(96_000))
        let fallback = await manager.getCurrentDeviceInfo()
        #expect(fallback?.currentSampleRate == 44_100)
        try await engine.syncSampleRateIfNeeded(for: track(48_000))
        #expect(await manager.getCurrentSampleRate() == 48_000)
        #expect(output.requests == [96_000, 48_000])
    }

    private func track(_ rate: Double) -> AudioInfo {
        AudioInfo(fileName: "test.wav", displayTitle: "Test", duration: 1, sampleRate: rate)
    }
}

private actor DelayedHardwareProvider: AudioHardwareInfoProviding {
    private let newer: AudioDeviceInfo?
    private var held: CheckedContinuation<AudioDeviceInfo?, Never>?
    init(newer: AudioDeviceInfo?) { self.newer = newer }

    func getCurrentAudioDeviceInfo() async -> AudioDeviceInfo? {
        if held != nil { return newer }
        return await withCheckedContinuation { held = $0 }
    }

    func waitForFirstRead() async {
        while held == nil { await Task.yield() }
    }

    func resumeFirstRead() {
        held?.resume(returning: AudioDeviceInfo(name: "Old output", currentSampleRate: 44_100,
                                               supportedSampleRates: [44_100]))
        held = nil
    }
}

private final class SimulatedRateOutput: SampleRateOutput {
    enum Mode { case immediate, holdFirst, refuseFirst }
    private struct State {
        var rate = 44_100.0
        var requests: [Double] = []
    }
    private let state = Mutex(State())
    private let mode: Mode
    let id: AudioObjectID
    let name = "Simulated output"
    var availableNominalSampleRates: [AudioValueRange] {
        [AudioValueRange(mMinimum: 44_100, mMaximum: 96_000)]
    }
    var nominalSampleRate: Double { state.withLock { $0.rate } }
    var requests: [Double] { state.withLock { $0.requests } }

    init(id: AudioObjectID, mode: Mode) {
        self.id = id
        self.mode = mode
    }

    func setNominalSampleRate(_ rate: Double) throws {
        try state.withLock { storage in
            storage.requests.append(rate)
            if storage.requests.count == 1 {
                switch mode {
                case .holdFirst: return
                case .refuseFirst: throw SampleRateManagerError.unsupportedSampleRate(rate: rate)
                case .immediate: break
                }
            }
            storage.rate = rate
        }
    }

    func completeFirstWrite() {
        state.withLock { $0.rate = $0.requests[0] }
    }
}
