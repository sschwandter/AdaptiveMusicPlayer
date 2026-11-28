import Foundation

struct SampleRateBannerPresentation: Equatable {
    enum Style: Equatable {
        case idle
        case matched
        case switching
        case resampling
        case unsupported
        case error
    }

    let title: String
    let detail: String?
    let iconName: String
    let helpText: String
    let style: Style
}

struct PlaylistTrackRow: Identifiable, Equatable {
    let url: URL
    let index: Int
    let isCurrent: Bool
    let displayTitle: String

    var id: URL { url }
    var title: String { displayTitle }
    var subtitle: String { url.deletingLastPathComponent().lastPathComponent }
}

struct TransportControlsPresentation {
    let canPlayPreviousTrack: Bool
    let canPlayPause: Bool
    let canSkip: Bool
    let canPlayNextTrack: Bool
    let canStop: Bool
    let canAdjustVolume: Bool
    let playPauseSymbolName: String
    let playPauseHelp: String
}

struct PlaylistBrowserPresentation {
    let isVisible: Bool
    let positionDescription: String?
    let tracks: [PlaylistTrackRow]
}

struct ContentViewState {
    let currentTrackTitle: String?
    let playlistTrackPosition: String?
    let duration: Double
    let currentTime: Double
    let isSeeking: Bool
    let isLoading: Bool
    let isPlaying: Bool
    let hasLoadedFile: Bool
    let sliderIsEnabled: Bool
    let sliderOpacity: Double
    let sampleRateBanner: SampleRateBannerPresentation
    let transport: TransportControlsPresentation
    let playlist: PlaylistBrowserPresentation
}
