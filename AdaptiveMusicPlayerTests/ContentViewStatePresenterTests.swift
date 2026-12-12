import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@MainActor
@Suite("ContentViewStatePresenter Tests")
struct ContentViewStatePresenterTests {
    private let presenter = ContentViewStatePresenter()

    @Test("Window controls follow the menu policy throughout a session")
    func commandParity() throws {
        let store = PlaybackStateStore()
        func checkParity() {
            let menu = store.commandCapabilities
            let window = store.contentViewState(sampleRateBanner: idleBanner)
            #expect(window.transport.canPlayPause == menu.canTogglePlayPause)
            #expect(window.transport.toggleAction == menu.toggleAction)
            #expect(window.transport.canStop == menu.canStopPlayback)
            #expect(window.transport.canSkip == menu.canSeek)
            #expect(window.sliderIsEnabled == menu.canSeek)
            #expect(window.transport.canAdjustVolume == menu.canAdjustVolume)
            #expect(window.transport.canPlayPreviousTrack == menu.canPlayPreviousTrack)
            #expect(window.transport.canPlayNextTrack == menu.canPlayNextTrack)
        }
        checkParity()
        store.dispatch(.loadStarted(preservedAudioInfo: nil, phase: .scanningFolder))
        checkParity()
        let tracks = (0..<3).map { URL(fileURLWithPath: "/tmp/\($0).wav") }
        let playlist = try #require(ScopedPlaylist.folderPlaylist(tracks: tracks, folderAccesses: []))
        let info = AudioInfo(fileName: "test.wav", displayTitle: "Test", duration: 10, sampleRate: 44_100)
        for index in tracks.indices {
            let selection = try #require(playlist.movingToTrack(at: index))
            store.dispatch(.trackCommitted(playlist: selection, url: tracks[index], audioInfo: info, hardwareInfo: nil))
            #expect(store.commandCapabilities.canPlayPreviousTrack == (index > 0))
            #expect(store.commandCapabilities.canPlayNextTrack == (index < 2))
            checkParity()
            for action in [PlaybackAction.playbackStarting,
                           .playbackStarted(audioInfo: info, hardwareInfo: nil, position: 0),
                           .playbackPaused(info, position: 0), .playbackFinished(info),
                           .loadStarted(preservedAudioInfo: info, phase: .loadingTrack)] {
                store.dispatch(action)
                checkParity()
            }
        }
    }

    @Test("Unloaded state disables transport and hides playlist")
    func unloadedState() {
        let output = presenter.present(
            input: ContentViewStatePresentationInput(
                sessionState: PlaybackSessionState(),
                sampleRateBanner: idleBanner
            )
        )

        #expect(output.playlist.tracks.isEmpty)
        #expect(output.currentTrackTitle == nil)
        #expect(output.sliderIsEnabled == false)
        #expect(output.sliderOpacity == 0.45)
        #expect(output.transport.canPlayPause == false)
        #expect(output.playlist.isVisible == false)
    }

    @Test("Single loaded track enables transport and keeps playlist hidden")
    func singleTrackState() {
        let audioInfo = AudioInfo(fileName: "track.wav", displayTitle: "Track", duration: 120, sampleRate: 44_100)
        let output = presenter.present(
            input: ContentViewStatePresentationInput(
                sessionState: PlaybackSessionState(
                    playback: .ready(audioInfo),
                    activity: .idle,
                    playlist: PlaylistPresentationState(
                        activePlaylist: ScopedPlaylist.singleTrack(URL(fileURLWithPath: "/tmp/track.wav"))
                    ),
                    hardware: .init(),
                    currentTime: 12,
                    displayTitlesByTrackURL: [:]
                ),
                sampleRateBanner: idleBanner
            )
        )

        #expect(output.currentTrackTitle == "Track")
        #expect(output.duration == 120)
        #expect(output.currentTime == 12)
        #expect(output.sliderIsEnabled == true)
        #expect(output.transport.canPlayPause == true)
        #expect(output.playlist.isVisible == false)
    }

    @Test("Playlist state maps rows and navigation flags")
    func playlistState() {
        let firstURL = URL(fileURLWithPath: "/tmp/album/01-first.wav")
        let secondURL = URL(fileURLWithPath: "/tmp/album/02-second.wav")
        let activePlaylist = ScopedPlaylist(
            playlist: PlaybackPlaylist(tracks: [firstURL, secondURL], currentIndex: 1)!
        )
        let audioInfo = AudioInfo(fileName: "02-second.wav", displayTitle: "Finale", duration: 180, sampleRate: 48_000)
        let output = presenter.present(
            input: ContentViewStatePresentationInput(
                sessionState: PlaybackSessionState(
                    playback: .ready(audioInfo),
                    activity: .idle,
                    playlist: PlaylistPresentationState(activePlaylist: activePlaylist),
                    hardware: .init(),
                    currentTime: 30,
                    displayTitlesByTrackURL: [secondURL: "Finale"]
                ),
                sampleRateBanner: idleBanner
            )
        )

        #expect(output.playlistTrackPosition == "2 of 2")
        #expect(output.playlist.positionDescription == "2 of 2")
        #expect(output.playlist.tracks.count == 2)
        #expect(output.playlist.tracks.first?.title == "01-first.wav")
        #expect(output.playlist.tracks.last?.title == "Finale")
        #expect(output.playlist.tracks.last?.isCurrent == true)
        #expect(output.playlist.isVisible == true)
        #expect(output.transport.canPlayPreviousTrack == true)
        #expect(output.transport.canPlayNextTrack == false)
    }

    @Test("Loading keeps Stop available and dims the slider")
    func loadingState() {
        let audioInfo = AudioInfo(fileName: "track.wav", displayTitle: "Track", duration: 120, sampleRate: 44_100)
        let output = presenter.present(
            input: ContentViewStatePresentationInput(
                sessionState: PlaybackSessionState(
                    playback: .ready(audioInfo),
                    activity: .loadingTrack,
                    playlist: PlaylistPresentationState(
                        activePlaylist: ScopedPlaylist.singleTrack(URL(fileURLWithPath: "/tmp/track.wav"))
                    ),
                    hardware: .init(),
                    currentTime: 0,
                    displayTitlesByTrackURL: [:]
                ),
                sampleRateBanner: idleBanner
            )
        )

        #expect(output.isLoading == true)
        #expect(output.transport.canStop)
        #expect(output.sliderIsEnabled == false)
        #expect(output.sliderOpacity == 0.7)
        #expect(output.transport.canPlayPause == false)
        #expect(output.transport.canAdjustVolume == false)
    }

    @Test("Playing state switches play pause symbol")
    func playingState() {
        let audioInfo = AudioInfo(fileName: "track.wav", displayTitle: "Track", duration: 120, sampleRate: 44_100)
        let output = presenter.present(
            input: ContentViewStatePresentationInput(
                sessionState: PlaybackSessionState(
                    playback: .playing(audioInfo),
                    activity: .idle,
                    playlist: PlaylistPresentationState(
                        activePlaylist: ScopedPlaylist.singleTrack(URL(fileURLWithPath: "/tmp/track.wav"))
                    ),
                    hardware: .init(),
                    currentTime: 40,
                    displayTitlesByTrackURL: [:]
                ),
                sampleRateBanner: idleBanner
            )
        )

        #expect(output.isPlaying == true)
        #expect(output.transport.toggleAction.symbolName == "pause.fill")
        #expect(output.transport.playPauseHelp == "Pause (Space)")
    }

    @Test("The toggle action describes what Space and the button will do")
    func togglePresentation() {
        let info = AudioInfo(fileName: "test.wav", displayTitle: "Test", duration: 1, sampleRate: 44_100)
        func check(_ playback: PlaybackPresentationState, _ activity: LoadingPresentationState,
                   _ symbol: String, _ label: String) {
            let state = PlaybackSessionState(playback: playback, activity: activity)
            let controls = presenter.present(input: .init(sessionState: state, sampleRateBanner: idleBanner)).transport
            #expect(controls.canPlayPause)
            #expect(controls.toggleAction.symbolName == symbol)
            #expect(controls.toggleAction.title == label)
            #expect(controls.playPauseHelp == "\(label) (Space)")
        }
        check(.ready(info), .idle, "play.fill", "Play")
        check(.ready(info), .startingPlayback, "xmark", "Cancel Playback Start")
        check(.playing(info), .idle, "pause.fill", "Pause")
        check(.paused(info), .idle, "play.fill", "Play")
        check(.paused(info), .startingPlayback, "xmark", "Cancel Playback Start")
    }

    private var idleBanner: SampleRateBannerPresentation {
        SampleRateBannerPresentation(
            title: "No File Loaded",
            detail: nil,
            iconName: "waveform",
            helpText: "",
            style: .idle
        )
    }
}
