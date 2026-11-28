import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("Playback Policy Tests", .serialized)
@MainActor
struct PlaybackPolicyTests {

    @Test("External loads, playlist navigation, and track finish always autoplay")
    func unconditionalTriggersAutoplay() {
        for trigger: PlaybackLoadTrigger in [.openFile, .openFolder, .dropItems, .navigatePlaylist, .trackFinished] {
            #expect(PlaybackPolicy.shouldAutoplay(for: trigger, hasActivePlaybackIntent: false) == true)
            #expect(PlaybackPolicy.shouldAutoplay(for: trigger, hasActivePlaybackIntent: true) == true)
        }
    }

    @Test("Selecting a playlist row preserves active playback intent")
    func playlistSelectionPreservesIntent() {
        #expect(PlaybackPolicy.shouldAutoplay(for: .selectPlaylistTrack, hasActivePlaybackIntent: false) == false)
        #expect(PlaybackPolicy.shouldAutoplay(for: .selectPlaylistTrack, hasActivePlaybackIntent: true) == true)
    }

    @Test("Opening a single file auto-starts playback")
    func openFileAutoStarts() async {
        let playbackControl = RecordingPlaybackControlOperation()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                playbackControlOperation: playbackControl,
                sampleRateManager: StubSampleRateManager()
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            loadFileOperation: StubLoadFileOperation(sampleRate: 44_100)
        )

        player.send(.loadFile(url: URL(fileURLWithPath: "/tmp/auto-start.wav"), importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "auto-start.wav")
        #expect(player.contentViewState.isPlaying == true)
        #expect(playbackControl.playCount == 1)
        player.send(.stop)
    }
}
