import CoreAudio
import Foundation

public enum SampleRateManagerError: LocalizedError, Equatable, Sendable {
    case unsupportedSampleRate(rate: Double)
    case noDefaultOutputDevice
    case settlingTimedOut(targetRate: Double, currentRate: Double?)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSampleRate(let rate):
            return "Sample rate \(Int(round(rate))) Hz not supported by device"
        case .noDefaultOutputDevice:
            return "No default output device available"
        case .settlingTimedOut(let targetRate, let currentRate):
            let currentText = currentRate.map { " (currently \(Int(round($0))) Hz)" } ?? ""
            return "Sample rate did not settle at \(Int(round(targetRate))) Hz\(currentText)"
        }
    }
}

/// Protocol for managing audio device sample rates
public protocol SampleRateManaging: Sendable {
    /// Get the current hardware sample rate
    /// - Returns: The current sample rate in Hz, or nil if unavailable
    func getCurrentSampleRate() async -> Double?

    /// Set the hardware sample rate
    /// - Parameter rate: The desired sample rate in Hz
    /// - Throws: Error if the rate is not supported or cannot be set
    func setSampleRate(_ rate: Double) async throws

    /// Get current output device details in one query
    /// - Returns: Device information, or nil if unavailable
    func getCurrentDeviceInfo() async -> AudioDeviceInfo?
}

/// The synchronous device operations used on the manager actor.
protocol SampleRateOutput: Sendable {
    var id: AudioObjectID { get }
    var name: String { get throws }
    var nominalSampleRate: Double { get throws }
    var availableNominalSampleRates: [AudioValueRange] { get throws }
    func setNominalSampleRate(_ rate: Double) throws
}

extension AudioHardwareDevice: SampleRateOutput {}

/// Core Audio implementation of sample rate management
public actor CoreAudioSampleRateManager: SampleRateManaging {
    private let getDefaultAudioDevice: @Sendable () throws -> any SampleRateOutput
    private let timeout: Duration
    private var settling: Task<Void, Error>?

    public init() {
        timeout = SampleRateSettling.defaultTimeout
        getDefaultAudioDevice = {
            guard let device = try AudioHardwareSystem.shared.defaultOutputDevice else {
                throw SampleRateManagerError.noDefaultOutputDevice
            }
            return device
        }
    }

    init(timeout: Duration, output: @escaping @Sendable () throws -> any SampleRateOutput) {
        self.timeout = timeout
        self.getDefaultAudioDevice = output
    }

    // A replacement may see its own rate before the preceding write takes
    // effect. Wait for that write before taking the engine's fast path.
    private func drainPendingSwitch() async {
        while let settling {
            _ = await settling.result
        }
    }

    public func getCurrentSampleRate() async -> Double? {
        await drainPendingSwitch()
        guard let device = try? getDefaultAudioDevice() else {
            return nil
        }
        return try? device.nominalSampleRate
    }

    public func setSampleRate(_ rate: Double) async throws {
        await drainPendingSwitch()
        try Task.checkCancellation()
        let device = try getDefaultAudioDevice()
        let failure: Error?
        do {
            try await switchRate(rate, on: device)
            failure = nil
        } catch {
            failure = error
        }
        await drainPendingSwitch()
        try Task.checkCancellation()
        // Retry at most once if the default output changed during settling.
        let current = try getDefaultAudioDevice()
        if current.id != device.id {
            try await switchRate(rate, on: current)
        } else if let failure {
            throw failure
        }
    }

    private func switchRate(_ rate: Double, on device: any SampleRateOutput) async throws {
        // Check if sample rate is supported FIRST (honoring tolerance and
        // clamping tiny floating-point drift onto the device's range).
        let supportedRanges = try device.availableNominalSampleRates
        guard let targetRate = SampleRateSupport.resolvedRate(for: rate, in: supportedRanges) else {
            throw SampleRateManagerError.unsupportedSampleRate(rate: rate)
        }

        // Fast path: avoid hardware switch if already at target rate within tolerance
        if let currentRate = try? device.nominalSampleRate,
           SampleRateSupport.matches(currentRate, targetRate) {
            return
        }

        // Core Audio rate switches complete asynchronously on the hardware;
        // wait for the nominal rate to settle before `AVAudioPlayer` prepares
        // and starts so playback does not lock onto the old device rate.
        try Task.checkCancellation()
        try device.setNominalSampleRate(targetRate)
        // The driver has accepted the write. Its bounded settling task belongs
        // to the device manager, independent of the requesting track's lifetime.
        let pending = Task {
            defer { settling = nil }
            try await SampleRateSettling.waitForSampleRateToSettle(
                targetRate: targetRate, timeout: timeout
            ) {
                try? device.nominalSampleRate
            }
        }
        settling = pending
        try await pending.value
        try Task.checkCancellation()
    }

    public func getCurrentDeviceInfo() async -> AudioDeviceInfo? {
        guard let device = try? getDefaultAudioDevice() else {
            return nil
        }
        guard
            let name = try? device.name,
            let currentSampleRate = try? device.nominalSampleRate
        else {
            return nil
        }

        let rawRanges = (try? device.availableNominalSampleRates) ?? []
        let supportedRates = SampleRateSupport.normalizedRates(from: rawRanges)
        let supportedRateRanges = rawRanges
            .filter { $0.mMaximum >= $0.mMinimum }
            .map(SampleRateRange.init)

        return AudioDeviceInfo(
            name: name,
            currentSampleRate: currentSampleRate,
            supportedSampleRates: supportedRates,
            supportedSampleRateRanges: supportedRateRanges
        )
    }
}
