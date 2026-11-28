import CoreAudio
import Foundation

public struct SampleRateRange: Sendable, Equatable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }

    public init(_ range: AudioValueRange) {
        self.minimum = range.mMinimum
        self.maximum = range.mMaximum
    }

    public func contains(_ rate: Double, tolerance: Double = SampleRateSupport.tolerance) -> Bool {
        guard maximum >= minimum else { return false }
        return rate >= minimum - tolerance && rate <= maximum + tolerance
    }

    public func clamped(_ rate: Double) -> Double {
        min(max(rate, minimum), maximum)
    }
}

public struct AudioDeviceInfo: Sendable, Equatable {
    public let name: String
    public let currentSampleRate: Double
    public let supportedSampleRates: [Double]
    public let supportedSampleRateRanges: [SampleRateRange]

    public init(
        name: String,
        currentSampleRate: Double,
        supportedSampleRates: [Double],
        supportedSampleRateRanges: [SampleRateRange]? = nil
    ) {
        self.name = name
        self.currentSampleRate = currentSampleRate
        self.supportedSampleRates = supportedSampleRates
        self.supportedSampleRateRanges = supportedSampleRateRanges
            ?? supportedSampleRates.map { SampleRateRange(minimum: $0, maximum: $0) }
    }
}

public enum SampleRateSupport {
    /// Tolerance in Hz within which two sample rates count as equal. Shared by
    /// range support checks, the engine's skip-the-switch decision, the settle
    /// loop, and the UI's mismatch verdict so every layer tells one story.
    public static let tolerance: Double = 1.0

    public static func matches(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) <= tolerance
    }

    public static func isSupported(_ rate: Double, by ranges: [AudioValueRange]) -> Bool {
        resolvedRate(for: rate, in: ranges) != nil
    }

    public static func isSupported(_ rate: Double, by ranges: [SampleRateRange]) -> Bool {
        ranges.contains { $0.contains(rate, tolerance: tolerance) }
    }

    /// Returns the exact rate to request from Core Audio if `rate` falls within
    /// `tolerance` of any supported range, clamping minor floating-point drift
    /// onto the range boundary.
    public static func resolvedRate(for rate: Double, in ranges: [AudioValueRange]) -> Double? {
        for rawRange in ranges {
            let range = SampleRateRange(rawRange)
            if range.contains(rate, tolerance: tolerance) {
                return range.clamped(rate)
            }
        }
        return nil
    }

    public static func expandRates(from range: AudioValueRange) -> [Double] {
        guard range.mMaximum >= range.mMinimum else { return [] }
        guard range.mMinimum != range.mMaximum else { return [range.mMinimum] }

        let commonRates = [
            44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000
        ].map(Double.init)
        let inRangeCommonRates = commonRates.filter {
            $0 >= range.mMinimum && $0 <= range.mMaximum
        }

        if !inRangeCommonRates.isEmpty {
            return inRangeCommonRates
        }

        return [range.mMinimum, range.mMaximum]
    }

    /// Expand device-reported ranges into a deduplicated, sorted rate list for display.
    public static func normalizedRates(from ranges: [AudioValueRange]) -> [Double] {
        Array(Set(ranges.flatMap(expandRates(from:)))).sorted()
    }
}

public enum SampleRateSettling {
    public static let defaultTimeout: Duration = .milliseconds(750)
    public static let defaultPollInterval: Duration = .milliseconds(50)

    /// Awaits sample rate settling.
    /// Immediately checks if already settled before sleeping.
    public static func waitForSampleRateToSettle(
        targetRate: Double,
        timeout: Duration = defaultTimeout,
        pollInterval: Duration = defaultPollInterval,
        queryCurrentRate: () async -> Double?
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)

        while true {
            try Task.checkCancellation()

            if let currentRate = await queryCurrentRate(),
               SampleRateSupport.matches(currentRate, targetRate) {
                return
            }

            guard clock.now < deadline else {
                let latestRate = await queryCurrentRate()
                throw SampleRateManagerError.settlingTimedOut(targetRate: targetRate, currentRate: latestRate)
            }

            try await Task.sleep(for: pollInterval)
        }
    }
}
