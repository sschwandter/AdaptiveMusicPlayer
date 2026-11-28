import AdaptiveMusicPlayerCore
import Foundation

enum PlaybackPresentationState {
    case idle
    case ready(AudioInfo)
    case playing(AudioInfo)
    case paused(AudioInfo)
    case finished(AudioInfo)
    case unavailable

    var audioInfo: AudioInfo? {
        switch self {
        case .ready(let info), .playing(let info), .paused(let info), .finished(let info):
            return info
        case .idle, .unavailable:
            return nil
        }
    }

    var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }
}

enum LoadingPresentationState: Equatable {
    case idle
    case scanningFolder
    case loadingTrack
    case startingPlayback
    case failed

    var isActive: Bool {
        switch self {
        case .scanningFolder, .loadingTrack:
            return true
        case .idle, .startingPlayback, .failed:
            return false
        }
    }
}

struct StatusPresentationState {
    enum Kind {
        case neutral
        case info
        case error
    }

    var kind: Kind = .neutral
    var message: String = ""
}

struct PlaylistPresentationState {
    var activePlaylist: ScopedPlaylist?
}

struct HardwarePresentationState {
    var deviceName: String = ""
    var currentSampleRate: Double = 0
    var supportedSampleRates: [Double] = []
    var supportedSampleRateRanges: [SampleRateRange] = []
}

struct PlaybackSessionState {
    var playback: PlaybackPresentationState = .idle
    var activity: LoadingPresentationState = .idle
    var status: StatusPresentationState = .init()
    var playlist: PlaylistPresentationState = .init()
    var hardware: HardwarePresentationState = .init()
    var currentTime: Double = 0
    var volume: Double = 1.0
    var isSeeking: Bool = false
    var displayTitlesByTrackURL: [URL: String] = [:]

    var duration: Double { playback.audioInfo?.duration ?? 0 }
    var statusMessage: String { status.message }
    var hasError: Bool { status.kind == .error }
    var currentFileName: String? { playback.audioInfo?.fileName }
    var currentDisplayTitle: String? {
        if let currentTrackURL, let title = displayTitlesByTrackURL[currentTrackURL] {
            return title
        }
        return playback.audioInfo?.displayTitle
    }
    var fileSampleRate: Double { playback.audioInfo?.sampleRate ?? 0 }
    var hardwareSampleRate: Double { hardware.currentSampleRate }
    var hardwareDeviceName: String { hardware.deviceName }
    var supportedHardwareSampleRates: [Double] { hardware.supportedSampleRates }
    var supportedHardwareSampleRateRanges: [SampleRateRange] { hardware.supportedSampleRateRanges }
    var isLoading: Bool { activity.isActive }
    var isStartingPlayback: Bool { activity == .startingPlayback }
    var isPlaying: Bool { playback.isPlaying }
    var isFinished: Bool {
        if case .finished = playback { return true }
        return false
    }
    var activePlaylist: ScopedPlaylist? {
        get { playlist.activePlaylist }
        set { playlist.activePlaylist = newValue }
    }
    var currentTrackURL: URL? { playlist.activePlaylist?.currentTrackURL }
    var currentAudioInfo: AudioInfo? { playback.audioInfo }
    var hasLoadedAudio: Bool { playback.audioInfo != nil }

    mutating func recordLoadedTrack(_ audioInfo: AudioInfo, for trackURL: URL) {
        displayTitlesByTrackURL[trackURL] = audioInfo.displayTitle
    }

    /// Drops cached titles for tracks that are no longer part of the active
    /// playlist, keeping the cache bounded to the current session.
    mutating func pruneDisplayTitles(keeping trackURLs: [URL]) {
        guard !displayTitlesByTrackURL.isEmpty else { return }
        let retained = Set(trackURLs)
        displayTitlesByTrackURL = displayTitlesByTrackURL.filter { retained.contains($0.key) }
    }
}
