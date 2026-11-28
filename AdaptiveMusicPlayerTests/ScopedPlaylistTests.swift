import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("ScopedPlaylist Tests")
struct ScopedPlaylistTests {

    @Test("Scoped playlist moves between tracks while preserving playlist metadata")
    func playlistNavigationPreservesPlaylistContext() throws {
        let tracks = [
            URL(fileURLWithPath: "/tmp/a.wav"),
            URL(fileURLWithPath: "/tmp/b.wav")
        ]
        let playlist = try #require(PlaybackPlaylist(tracks: tracks))
        let scopedPlaylist = ScopedPlaylist(playlist: playlist)

        #expect(scopedPlaylist.currentTrackURL == tracks[0])
        #expect(scopedPlaylist.positionDescription == "1 of 2")
        #expect(scopedPlaylist.canMoveToNextTrack)

        let nextPlaylist = try #require(scopedPlaylist.movingToNextTrack())
        #expect(nextPlaylist.currentTrackURL == tracks[1])
        #expect(nextPlaylist.positionDescription == "2 of 2")
        #expect(nextPlaylist.canMoveToPreviousTrack)
    }
}
