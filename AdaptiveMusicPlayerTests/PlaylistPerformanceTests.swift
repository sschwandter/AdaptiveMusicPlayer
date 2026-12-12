import Foundation
import Testing
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@MainActor
struct PlaylistPerformanceTests {
    @Test("Rows refresh for new titles and selection changes")
    func rowInvalidation() throws {
        let store = PlaybackStateStore()
        let urls = ["first", "second"].map { URL(fileURLWithPath: "/tmp/\($0).wav") }
        let first = try #require(ScopedPlaylist.folderPlaylist(tracks: urls, folderAccesses: []))
        let second = try #require(first.movingToNextTrack())
        let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
        func rows() -> [PlaylistTrackRow] {
            store.contentViewState(sampleRateBanner: banner).playlist.tracks
        }
        func commit(_ selection: ScopedPlaylist, title: String) {
            let url = selection.currentTrackURL
            let info = AudioInfo(fileName: url.lastPathComponent, displayTitle: title, duration: 1, sampleRate: 44_100)
            store.dispatch(.trackCommitted(playlist: selection, url: url, audioInfo: info, hardwareInfo: nil))
        }
        commit(first, title: "First")
        let snapshot = rows()
        #expect(snapshot.last?.title == "second.wav")
        store.dispatch(.trackDisplayTitleLoaded(url: urls[1], title: "Preview"))
        #expect(rows().last?.title == "Preview")
        #expect(snapshot.last?.title == "second.wav")
        store.dispatch(.trackDisplayTitleLoaded(url: urls[1], title: "Stale"))
        store.dispatch(.trackDisplayTitleLoaded(url: urls[0], title: "Stale"))
        #expect(rows().map(\.title) == ["First", "Preview"])
        commit(second, title: "Second")
        #expect(rows().last?.isCurrent == true)
        #expect(rows().last?.title == "Second")
        #expect(rows().first?.isCurrent == false)
    }

    @Test("Repeated URLs update every matching row")
    func duplicateRows() throws {
        let first = URL(fileURLWithPath: "/tmp/first.wav")
        let repeated = URL(fileURLWithPath: "/tmp/repeated.wav")
        let store = PlaybackStateStore()
        let list = try #require(ScopedPlaylist.folderPlaylist(tracks: [first, repeated, repeated], folderAccesses: []))
        let info = AudioInfo(fileName: "first.wav", displayTitle: "First", duration: 1, sampleRate: 44_100)
        store.dispatch(.trackCommitted(playlist: list, url: first, audioInfo: info, hardwareInfo: nil))
        let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
        let initial = store.contentViewState(sampleRateBanner: banner)
        store.dispatch(.trackDisplayTitleLoaded(url: repeated, title: "New"))
        let updated = store.contentViewState(sampleRateBanner: banner)
        #expect(initial.playlist.tracks.last?.title == "repeated.wav")
        #expect(updated.playlist.tracks.map(\.title) == ["First", "New", "New"])
    }

    @Test("Measure title updates and ten playlist projections")
    func measurePlaylistUpdates() throws {
        for count in [1_000, 2_000, 4_000] {
            let urls = (0..<count).map { URL(fileURLWithPath: "/tmp/music/album/track-\($0).wav") }
            let store = PlaybackStateStore()
            let playlist = try #require(ScopedPlaylist.folderPlaylist(tracks: urls, folderAccesses: []))
            let info = AudioInfo(fileName: "1", displayTitle: "Committed", duration: 10, sampleRate: 44_100)
            store.dispatch(.trackCommitted(playlist: playlist, url: urls[0], audioInfo: info, hardwareInfo: nil))
            let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
            let clock = ContinuousClock()
            let updates = clock.measure {
                for url in urls { store.dispatch(.trackDisplayTitleLoaded(url: url, title: "Test")) }
            }
            var rows = 0
            let projections = clock.measure {
                for _ in 0..<10 { rows += store.contentViewState(sampleRateBanner: banner).playlist.tracks.count }
            }
            Attachment.record("n=\(count) titles=\(updates) 10ticks=\(projections)", named: "metrics-\(count).txt")
            #expect(rows == count * 10)
            #expect(store.currentDisplayTitle == "Committed")
            #expect(store.sessionState.displayTitlesByTrackURL.count == count)

            let before = store.contentViewState(sampleRateBanner: banner).playlist.tracks
            store.dispatch(.progressChanged(0.5))
            let after = store.contentViewState(sampleRateBanner: banner)
            #expect(after.currentTime == 0.5)
            let reused = before.withUnsafeBufferPointer { previous in
                after.playlist.tracks.withUnsafeBufferPointer { $0.baseAddress == previous.baseAddress }
            }
            #expect(reused)
        }
    }
}
