import Testing
import AVFoundation
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

final class StubAudioPlayer: AVAudioPlayer {
    var onPlay: ((StubAudioPlayer) -> Void)?
    private(set) var hadDelegateAtPlay = false
    var playResult: Bool
    var playCallCount = 0
    var pauseCallCount = 0
    var stopCallCount = 0
    private(set) var lastPlayStartTime: TimeInterval?
    private var storedCurrentTime: TimeInterval = 0

    init(
        data: Data = WaveData.make(),
        fileTypeHint: String = "wav",
        playResult: Bool = true
    ) throws {
        self.playResult = playResult
        try super.init(data: data, fileTypeHint: fileTypeHint)
    }

    override var currentTime: TimeInterval {
        get { storedCurrentTime }
        set { storedCurrentTime = newValue }
    }

    override func prepareToPlay() -> Bool {
        true
    }

    override func play() -> Bool {
        playCallCount += 1
        lastPlayStartTime = storedCurrentTime
        hadDelegateAtPlay = delegate != nil
        onPlay?(self)
        return playResult
    }

    override func pause() {
        pauseCallCount += 1
    }

    override func stop() {
        stopCallCount += 1
    }

    @MainActor
    static func make(data: Data, fileTypeHint: String) throws -> AVAudioPlayer {
        try StubAudioPlayer(data: data, fileTypeHint: fileTypeHint)
    }
}

@MainActor
final class RecordingPlayerFactory {
    var playResult: Bool
    private(set) var createdPlayers: [StubAudioPlayer] = []

    init(playResult: Bool = true) {
        self.playResult = playResult
    }

    var playCount: Int {
        createdPlayers.reduce(0) { $0 + $1.playCallCount }
    }

    var lastPlayStartTime: TimeInterval? {
        createdPlayers.reversed().compactMap(\.lastPlayStartTime).first
    }

    var latestPlayer: StubAudioPlayer? {
        createdPlayers.last
    }

    func makePlayer(data: Data, fileTypeHint: String) throws -> AVAudioPlayer {
        let player = try StubAudioPlayer(
            data: data,
            fileTypeHint: fileTypeHint,
            playResult: playResult
        )
        createdPlayers.append(player)
        return player
    }
}

@MainActor
final class StubAudioHardwareObserver: AudioHardwareObserving {
    func startObserving(onChange: @escaping @Sendable () -> Void) {}
    func stopObserving() {}
}

struct StubAudioHardwareInfoProvider: AudioHardwareInfoProviding {
    let deviceInfo: AudioDeviceInfo?

    init(deviceInfo: AudioDeviceInfo? = AudioDeviceInfo(
        name: "Test Device",
        currentSampleRate: 44_100,
        supportedSampleRates: [44_100]
    )) {
        self.deviceInfo = deviceInfo
    }

    func getCurrentAudioDeviceInfo() async -> AudioDeviceInfo? {
        deviceInfo
    }
}

actor StubSampleRateManager: SampleRateManaging {
    private let currentSampleRate: Double?
    private let setRateDelay: Duration?
    private let setRateError: (any Error)?

    init(
        currentSampleRate: Double? = 44_100,
        setRateDelay: Duration? = nil,
        setRateError: (any Error)? = nil
    ) {
        self.currentSampleRate = currentSampleRate
        self.setRateDelay = setRateDelay
        self.setRateError = setRateError
    }

    func getCurrentSampleRate() async -> Double? {
        currentSampleRate
    }

    func setSampleRate(_ rate: Double) async throws {
        if let setRateDelay {
            try await Task.sleep(for: setRateDelay)
            try Task.checkCancellation()
        }
        if let setRateError {
            throw setRateError
        }
    }

    func getCurrentDeviceInfo() async -> AudioDeviceInfo? {
        guard let currentSampleRate else { return nil }
        return AudioDeviceInfo(
            name: "Test Device",
            currentSampleRate: currentSampleRate,
            supportedSampleRates: [currentSampleRate]
        )
    }
}

actor RecordingSampleRateManager: SampleRateManaging {
    let currentSampleRate: Double
    private var requestedSampleRates: [Double] = []

    init(currentSampleRate: Double) {
        self.currentSampleRate = currentSampleRate
    }

    func getCurrentSampleRate() async -> Double? { currentSampleRate }
    func setSampleRate(_ rate: Double) async throws {
        requestedSampleRates.append(rate)
    }
    func getCurrentDeviceInfo() async -> AudioDeviceInfo? {
        AudioDeviceInfo(name: "Test Device", currentSampleRate: currentSampleRate, supportedSampleRates: [44_100, 96_000])
    }

    func recordedSampleRates() -> [Double] {
        requestedSampleRates
    }
}

final class RecordingFinderItemRevealer: FinderItemRevealing, @unchecked Sendable {
    private(set) var revealedURLs: [URL] = []

    func revealItem(at url: URL) {
        revealedURLs.append(url)
    }
}

@MainActor
final class RecordingPlaybackProgressTracker: PlaybackProgressTracking {
    private(set) var trackedPlayer: AVAudioPlayer?
    private(set) var updateInterval: TimeInterval?
    private(set) var stopCallCount = 0
    private(set) var streamContinuation: AsyncStream<ProgressEvent>.Continuation?

    func advance(to time: TimeInterval) {
        trackedPlayer?.currentTime = time
        streamContinuation?.yield(.progress(time))
    }

    func stopTracking() {
        stopCallCount += 1
        streamContinuation?.finish()
        streamContinuation = nil
        trackedPlayer = nil
    }

    func trackProgressStream(
        player: AVAudioPlayer?,
        updateInterval: TimeInterval,
        continuation: AsyncStream<ProgressEvent>.Continuation
    ) async {
        trackedPlayer = player
        self.updateInterval = updateInterval
        streamContinuation = continuation

        // Keep the stream alive until cancelled
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }

        continuation.finish()
    }
}

struct StubTrackLoader: AudioTrackLoading {
    let sampleRate: Double
    let displayTitle: String?

    init(sampleRate: Double, displayTitle: String? = nil) {
        self.sampleRate = sampleRate
        self.displayTitle = displayTitle
    }

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        LoadedAudioData(
            data: WaveData.make(),
            fileName: url.lastPathComponent,
            fileExtension: url.pathExtension.isEmpty ? "wav" : url.pathExtension,
            displayTitle: displayTitle ?? url.lastPathComponent,
            sampleRate: sampleRate,
            duration: 1
        )
    }
}

struct RoutingStubTrackLoader: AudioTrackLoading {
    let dataByURL: [URL: LoadedAudioData]

    init(dataByURL: [URL: LoadedAudioData]) {
        self.dataByURL = Dictionary(
            uniqueKeysWithValues: dataByURL.map { (canonicalTestFileURL($0.key), $0.value) }
        )
    }

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        guard let data = dataByURL[canonicalTestFileURL(url)] else {
            throw PlaybackError.loadFailed("Missing stub data for \(url.path)")
        }
        return data
    }
}

struct DelayedFolderScanner: AudioPlaylistFolderScanning {
    let delay: TimeInterval
    let tracks: [URL]

    func scan(folderURL: URL) async throws -> [URL] {
        try await Task.sleep(for: .seconds(delay))
        try Task.checkCancellation()
        return tracks
    }
}

struct StubAudioFileLoader: AudioFileLoading {
    let data: Data
    let fileName: String
    let fileExtension: String

    init(data: Data = WaveData.make(), fileName: String, fileExtension: String = "wav") {
        self.data = data
        self.fileName = fileName
        self.fileExtension = fileExtension
    }

    func load(url: URL) async throws -> LoadedAudioFile {
        LoadedAudioFile(data: data, fileName: fileName, fileExtension: fileExtension)
    }
}

struct StubAudioTitleReader: AudioTitleReading {
    let title: String?

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        guard let title else { return fallbackFileName }
        return title
    }
}
