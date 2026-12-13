import AdaptiveMusicPlayerCore
import Foundation

struct SampleRatePresentationInput {
    let fileSampleRate: Double
    let hardwareSampleRate: Double
    let hardwareDeviceName: String
    let supportedHardwareSampleRates: [Double]
    let supportedHardwareSampleRateRanges: [SampleRateRange]
    let error: PlaybackError?
    let isPlaying: Bool
    let isAttemptingPlaybackStart: Bool

    init(
        fileSampleRate: Double,
        hardwareSampleRate: Double,
        hardwareDeviceName: String,
        supportedHardwareSampleRates: [Double],
        supportedHardwareSampleRateRanges: [SampleRateRange] = [],
        error: PlaybackError? = nil,
        isPlaying: Bool,
        isAttemptingPlaybackStart: Bool
    ) {
        self.fileSampleRate = fileSampleRate
        self.hardwareSampleRate = hardwareSampleRate
        self.hardwareDeviceName = hardwareDeviceName
        self.supportedHardwareSampleRates = supportedHardwareSampleRates
        self.supportedHardwareSampleRateRanges = supportedHardwareSampleRateRanges
        self.error = error
        self.isPlaying = isPlaying
        self.isAttemptingPlaybackStart = isAttemptingPlaybackStart
    }
}

struct SampleRatePresentationOutput {
    let hasMismatch: Bool
    let hardwareDeviceDisplayName: String
    let banner: SampleRateBannerPresentation
    let statusDetail: String
}

struct SampleRatePresenter {
    private enum RateSupport {
        case unknown, supported, unsupported
    }

    func build(from input: SampleRatePresentationInput) -> SampleRatePresentationOutput {
        let hardwareDeviceDisplayName = hardwareDeviceDisplayName(for: input)
        let hasMismatch = hasSampleRateMismatch(for: input)
        if let error = input.error {
            let banner = errorBanner(for: error, outputName: input.hardwareDeviceName)
            return SampleRatePresentationOutput(
                hasMismatch: hasMismatch,
                hardwareDeviceDisplayName: hardwareDeviceDisplayName,
                banner: banner,
                statusDetail: banner.helpText
            )
        }

        let support = hasMismatch ? rateSupport(for: input) : .unknown
        let statusDetail = sampleRateStatusDetail(
            for: input,
            support: support,
            hardwareDeviceDisplayName: hardwareDeviceDisplayName,
            hasMismatch: hasMismatch
        )
        let banner = sampleRateBannerPresentation(
            for: input,
            support: support,
            statusDetail: statusDetail,
            hasMismatch: hasMismatch
        )

        return SampleRatePresentationOutput(
            hasMismatch: hasMismatch,
            hardwareDeviceDisplayName: hardwareDeviceDisplayName,
            banner: banner,
            statusDetail: statusDetail
        )
    }

    private func hasSampleRateMismatch(for input: SampleRatePresentationInput) -> Bool {
        guard input.fileSampleRate > 0 && input.hardwareSampleRate > 0 else { return false }
        return !SampleRateSupport.matches(input.fileSampleRate, input.hardwareSampleRate)
    }

    private func hardwareDeviceDisplayName(for input: SampleRatePresentationInput) -> String {
        input.hardwareDeviceName.isEmpty ? "Unknown output" : input.hardwareDeviceName
    }

    private func supportedHardwareSampleRatesDescription(for input: SampleRatePresentationInput) -> String {
        guard !input.supportedHardwareSampleRates.isEmpty else { return "Unavailable" }
        return input.supportedHardwareSampleRates
            .map { Self.formatSampleRate($0, comparedWith: input.fileSampleRate) }
            .joined(separator: ", ")
    }

    private func errorBanner(for error: PlaybackError, outputName: String) -> SampleRateBannerPresentation {
        func banner(_ title: String, _ detail: String, help: String? = nil) -> SampleRateBannerPresentation {
            SampleRateBannerPresentation(
                title: title,
                detail: detail,
                iconName: "exclamationmark.triangle.fill",
                helpText: help ?? error.localizedDescription,
                style: .error
            )
        }

        switch error {
        case .playbackStartFailed:
            // AVAudioPlayer reports only whether play() succeeded.
            let output = outputName.isEmpty ? "your audio output" : "“\(outputName)”"
            return banner(
                "Couldn’t Start Playback",
                "Check your audio output, then press Play.",
                help: "The file loaded. Check \(output) in System Settings → Sound. If audio also fails in other apps, try closing apps that use a lot of memory."
            )
        case .loadFailed(let reason):
            let detail = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = detail.isEmpty ? "Check the file or folder and try again." : detail
            return banner("Couldn’t Load Audio", message, help: message)
        case .playbackInterrupted:
            return banner("Playback Interrupted", "Press Play to try again.")
        default:
            return banner("Playback Error", error.localizedDescription)
        }
    }

    private func sampleRateBannerPresentation(
        for input: SampleRatePresentationInput,
        support: RateSupport,
        statusDetail: String,
        hasMismatch: Bool
    ) -> SampleRateBannerPresentation {
        guard input.fileSampleRate > 0 else {
            return SampleRateBannerPresentation(
                title: "No File Loaded",
                detail: nil,
                iconName: "waveform",
                helpText: "Load a file to compare its sample rate with the active output device.",
                style: .idle
            )
        }

        guard input.hardwareSampleRate > 0 else {
            return SampleRateBannerPresentation(
                title: "Output Unknown",
                detail: Self.formatSampleRate(input.fileSampleRate),
                iconName: "speaker.slash.fill",
                helpText: statusDetail,
                style: .switching
            )
        }

        // Hardware rate switching only runs when playback starts, so stay
        // neutral before Play instead of showing a premature mismatch warning.
        if !input.isPlaying && !input.isAttemptingPlaybackStart && hasMismatch {
            return SampleRateBannerPresentation(
                title: "Ready",
                detail: Self.formatSampleRate(input.fileSampleRate),
                iconName: "waveform",
                helpText: "Press play to start playback and sync the output device if needed.",
                style: .idle
            )
        }

        if !hasMismatch {
            return SampleRateBannerPresentation(
                title: "Matched",
                detail: Self.formatSampleRate(input.fileSampleRate),
                iconName: "checkmark.circle.fill",
                helpText: statusDetail,
                style: .matched
            )
        }

        let routeDescription = sampleRateRouteDescription(for: input)

        if support != .unsupported {
            guard input.isAttemptingPlaybackStart else {
                return SampleRateBannerPresentation(
                    title: "Resampling",
                    detail: routeDescription,
                    iconName: "waveform",
                    helpText: statusDetail,
                    style: .resampling
                )
            }
            return SampleRateBannerPresentation(
                title: support == .unknown ? "Rate Mismatch" : "Switching",
                detail: routeDescription,
                iconName: "arrow.triangle.2.circlepath.circle.fill",
                helpText: statusDetail,
                style: .switching
            )
        }

        return SampleRateBannerPresentation(
            title: "Unsupported Rate",
            detail: routeDescription,
            iconName: "exclamationmark.triangle.fill",
            helpText: statusDetail,
            style: .unsupported
        )
    }

    private func sampleRateRouteDescription(for input: SampleRatePresentationInput) -> String {
        let fileRate = Self.formatSampleRate(input.fileSampleRate, comparedWith: input.hardwareSampleRate)
        let hardwareRate = Self.formatSampleRate(input.hardwareSampleRate, comparedWith: input.fileSampleRate)
        return "\(fileRate) -> \(hardwareRate)"
    }

    private func sampleRateStatusDetail(
        for input: SampleRatePresentationInput,
        support: RateSupport,
        hardwareDeviceDisplayName: String,
        hasMismatch: Bool
    ) -> String {
        guard input.fileSampleRate > 0 else {
            return "Load a file to compare its sample rate with the active output device."
        }

        guard input.hardwareSampleRate > 0 else {
            return "Could not read the current sample rate for \(hardwareDeviceDisplayName)."
        }

        if !hasMismatch {
            return "The sample rate on \(hardwareDeviceDisplayName) matches the file's native rate."
        }

        let file = Self.formatSampleRate(input.fileSampleRate, comparedWith: input.hardwareSampleRate)
        let current = Self.formatSampleRate(input.hardwareSampleRate, comparedWith: input.fileSampleRate)
        if support == .unknown {
            let detail = "The file is at \(file) and \(hardwareDeviceDisplayName) is at \(current). Supported rates are unavailable."
            return input.isPlaying && !input.isAttemptingPlaybackStart
                ? "\(detail) Playback is being resampled."
                : detail
        }

        if support == .unsupported {
            let supportedRatesDescription = supportedHardwareSampleRatesDescription(for: input)
            return "\(hardwareDeviceDisplayName) does not advertise support for \(file). Supported rates: \(supportedRatesDescription)."
        }

        let mismatch = "\(hardwareDeviceDisplayName) supports \(file), but the hardware is still at \(current)."
        if input.isPlaying && !input.isAttemptingPlaybackStart {
            return "\(mismatch) Playback is being resampled."
        }
        return "\(mismatch) Playback will be resampled unless the device switches."
    }

    private func rateSupport(for input: SampleRatePresentationInput) -> RateSupport {
        // Prefer Core Audio's raw min-max ranges over the expanded display list
        // so devices advertising continuous ranges match any rate within bounds.
        if !input.supportedHardwareSampleRateRanges.isEmpty {
            return SampleRateSupport.isSupported(
                input.fileSampleRate,
                by: input.supportedHardwareSampleRateRanges
            ) ? .supported : .unsupported
        }
        guard !input.supportedHardwareSampleRates.isEmpty else { return .unknown }
        return Self.sampleRate(input.fileSampleRate, isWithin: input.supportedHardwareSampleRates)
            ? .supported : .unsupported
    }

    private static func formatSampleRate(_ rate: Double, comparedWith other: Double) -> String {
        let compact = formatSampleRate(rate)
        guard !SampleRateSupport.matches(rate, other), compact == formatSampleRate(other) else {
            return compact
        }
        // A mismatch exceeds 1 Hz, so whole Hz distinguish even the closest pair.
        return String(format: "%.0f Hz", rate)
    }

    static func formatSampleRate(_ sampleRate: Double) -> String {
        let kilohertz = sampleRate / 1000
        if abs(kilohertz.rounded() - kilohertz) < 0.05 {
            return "\(Int(kilohertz.rounded())) kHz"
        }
        return String(format: "%.1f kHz", kilohertz)
    }

    static func sampleRate(_ target: Double, isWithin supportedRates: [Double]) -> Bool {
        supportedRates.contains { SampleRateSupport.matches($0, target) }
    }
}
