import Testing
import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("PlaybackControlOperation Tests")
@MainActor
struct PlaybackControlOperationTests {

    @Test("Playing a finished track rewinds before restarting")
    func playFinishedTrackRewindsToStart() throws {
        let useCase = PlaybackControlOperation()
        let player = try StubAudioPlayer()

        player.currentTime = 0.75
        try useCase.play(player: player, isAtEnd: true)

        #expect(player.playCallCount == 1)
        #expect(player.currentTime == 0)
    }

    @Test("Play throws when AVAudioPlayer fails to start")
    func playFailureThrowsPlaybackStartFailed() throws {
        let useCase = PlaybackControlOperation()
        let player = try StubAudioPlayer(playResult: false)

        #expect(throws: PlaybackError.playbackStartFailed) {
            try useCase.play(player: player, isAtEnd: false)
        }
        #expect(player.playCallCount == 1)
    }
}
