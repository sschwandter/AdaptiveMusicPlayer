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

/// Core Audio implementation of sample rate management
public actor CoreAudioSampleRateManager: SampleRateManaging {
    private let hardwareSystem = AudioHardwareSystem.shared

    public init() {}

    public func getCurrentSampleRate() async -> Double? {
        guard let device = try? getDefaultAudioDevice() else {
            return nil
        }
        return try? device.nominalSampleRate
    }

    public func setSampleRate(_ rate: Double) async throws {
        let device = try getDefaultAudioDevice()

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
        try device.setNominalSampleRate(targetRate)
        try await waitForSampleRateToSettle(targetRate, on: device)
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

    // MARK: - Private Methods

    private func getDefaultAudioDevice() throws -> AudioHardwareDevice {
        guard let device = try hardwareSystem.defaultOutputDevice else {
            throw SampleRateManagerError.noDefaultOutputDevice
        }
        return device
    }

    private func waitForSampleRateToSettle(_ targetRate: Double, on device: AudioHardwareDevice) async throws {
        try await SampleRateSettling.waitForSampleRateToSettle(
            targetRate: targetRate
        ) {
            try? device.nominalSampleRate
        }
    }
}
