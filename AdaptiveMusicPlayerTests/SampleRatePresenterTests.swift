import Testing
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@MainActor
@Suite("SampleRatePresenter Tests")
struct SampleRatePresenterTests {
    private let presenter = SampleRatePresenter()

    @Test("No file loaded produces idle banner and default status detail")
    func noFileLoaded() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 0,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100],
                isPlaying: false,
                isAttemptingPlaybackStart: false
            )
        )

        #expect(output.banner.title == "No File Loaded")
        #expect(output.banner.style == .idle)
        #expect(output.statusDetail == "Load a file to compare its sample rate with the active output device.")
    }

    @Test("Matched hardware produces matched banner")
    func matchedState() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 44_100,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100],
                isPlaying: false,
                isAttemptingPlaybackStart: false
            )
        )

        #expect(output.hasMismatch == false)
        #expect(output.banner.title == "Matched")
        #expect(output.banner.detail == "44.1 kHz")
        #expect(output.banner.style == .matched)
    }

    @Test("Matched help stays accurate before, during and after startup")
    func matchedHelp() {
        for (playing, starting) in [(false, false), (false, true), (true, true), (true, false)] {
            let output = presenter.build(from: SampleRatePresentationInput(
                fileSampleRate: 44_100,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test DAC",
                supportedHardwareSampleRates: [],
                isPlaying: playing,
                isAttemptingPlaybackStart: starting
            ))
            #expect(output.banner.helpText == "The sample rate on Test DAC matches the file's native rate.")
            #expect(output.statusDetail == output.banner.helpText)
        }
    }

    @Test("Close mismatches remain distinct in the banner and help")
    func closeMismatch() {
        for rates: [Double] in [[], [48_000], [48_010]] {
            let output = presenter.build(from: SampleRatePresentationInput(
                fileSampleRate: 48_000,
                hardwareSampleRate: 48_010,
                hardwareDeviceName: "Test DAC",
                supportedHardwareSampleRates: rates,
                isPlaying: true,
                isAttemptingPlaybackStart: false
            ))
            #expect(output.banner.detail == "48000 Hz -> 48010 Hz")
            #expect(output.banner.helpText.contains("48000 Hz"))
            #expect(output.banner.helpText.contains("48010 Hz"))
        }
    }

    @Test("Supported mismatch stays neutral before playback starts")
    func supportedMismatchBeforePlayback() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 96_000,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100, 96_000],
                isPlaying: false,
                isAttemptingPlaybackStart: false
            )
        )

        #expect(output.hasMismatch)
        #expect(output.banner.title == "Ready")
        #expect(output.banner.detail == "96 kHz")
        #expect(output.banner.style == .idle)
    }

    @Test("Supported mismatch during startup shows switching banner")
    func supportedMismatchDuringStartup() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 96_000,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100, 96_000],
                isPlaying: false,
                isAttemptingPlaybackStart: true
            )
        )

        #expect(output.banner.title == "Switching")
        #expect(output.banner.detail == "96 kHz -> 44.1 kHz")
        #expect(output.banner.style == .switching)
    }

    @Test("Missing capabilities preserve measured rates without claiming device support")
    func unknownSupport() {
        func present(playing: Bool, starting: Bool, rate: Double = 48_000) -> SampleRatePresentationOutput {
            presenter.build(from: SampleRatePresentationInput(
                fileSampleRate: 96_000,
                hardwareSampleRate: rate,
                hardwareDeviceName: "Test DAC",
                supportedHardwareSampleRates: [],
                isPlaying: playing,
                isAttemptingPlaybackStart: starting
            ))
        }

        let starting = present(playing: false, starting: true)
        let playing = present(playing: true, starting: false)
        let paused = present(playing: false, starting: false)
        let matched = present(playing: true, starting: false, rate: 96_000)

        for output in [starting, playing] {
            #expect(output.banner.detail == "96 kHz -> 48 kHz")
            #expect(output.banner.helpText == output.statusDetail)
            #expect(output.statusDetail.contains("Supported rates are unavailable"))
            #expect(!output.statusDetail.contains("supports"))
        }
        #expect(starting.banner.title == "Rate Mismatch")
        #expect(playing.banner.title == "Resampling")
        #expect(playing.banner.style == .resampling)
        #expect(paused.banner.title == "Ready")
        #expect(paused.banner.style == .idle)
        #expect(matched.banner.style == .matched)
        #expect(!matched.hasMismatch)
    }

    @Test("Unsupported mismatch lists supported rates in status detail")
    func unsupportedMismatch() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 96_000,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100, 48_000],
                isPlaying: true,
                isAttemptingPlaybackStart: false
            )
        )

        #expect(output.banner.title == "Unsupported Rate")
        #expect(output.banner.style == .unsupported)
        #expect(output.statusDetail.contains("Supported rates: 44.1 kHz, 48 kHz."))
    }

    @Test("A failed replacement shows the load reason even with a track and output present")
    func loadError() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 96_000,
                hardwareSampleRate: 44_100,
                hardwareDeviceName: "Test Device",
                supportedHardwareSampleRates: [44_100, 96_000],
                error: .loadFailed("The file is unreadable."),
                isPlaying: false,
                isAttemptingPlaybackStart: false
            )
        )

        #expect(output.banner.title == "Couldn’t Load Audio")
        #expect(output.banner.style == .error)
        #expect(output.banner.detail == "The file is unreadable.")
        #expect(output.banner.helpText == output.statusDetail)
        #expect(output.statusDetail.contains("unreadable"))
    }

    @Test("Error guidance works without device information or a load reason")
    func errorFallbacks() {
        func present(_ error: PlaybackError) -> SampleRateBannerPresentation {
            presenter.build(from: SampleRatePresentationInput(
                fileSampleRate: 44_100,
                hardwareSampleRate: 0,
                hardwareDeviceName: "",
                supportedHardwareSampleRates: [],
                error: error,
                isPlaying: false,
                isAttemptingPlaybackStart: false
            )).banner
        }

        let startup = present(.playbackStartFailed)
        #expect(startup.title == "Couldn’t Start Playback")
        #expect(startup.helpText.contains("Check your audio output"))
        let load = present(.loadFailed("  "))
        #expect(load.detail == "Check the file or folder and try again.")
        let interrupted = present(.playbackInterrupted("Audio device disconnected"))
        #expect(interrupted.title == "Playback Interrupted")
        #expect(interrupted.helpText.contains("Audio device disconnected"))
    }

    @Test("Continuous hardware sample-rate ranges support non-standard and hi-res rates")
    func continuousRangeRecognizesRatesBeyondCommonList() {
        let output = presenter.build(
            from: SampleRatePresentationInput(
                fileSampleRate: 32_000,
                hardwareSampleRate: 48_000,
                hardwareDeviceName: "Virtual DAC",
                supportedHardwareSampleRates: [44_100, 48_000, 96_000, 192_000, 384_000],
                supportedHardwareSampleRateRanges: [SampleRateRange(minimum: 8_000, maximum: 384_000)],
                isPlaying: false,
                isAttemptingPlaybackStart: true
            )
        )

        #expect(output.banner.title == "Switching")
        #expect(output.banner.style == .switching)
        #expect(output.banner.detail == "32 kHz -> 48 kHz")
    }
}
