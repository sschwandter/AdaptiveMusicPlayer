import SwiftUI
import Testing
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("WindowScreenFitting Tests")
struct WindowScreenFittingTests {
    private let visibleFrame = CGRect(x: 0, y: 70, width: 1440, height: 830)

    @MainActor
    @Test("Replacing a long playlist releases the extra window height")
    func shortPlaylistAfterLongPlaylist() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let files = (1...10).map { folder.appending(path: "\($0).wav") }
        for file in files { try TemporaryFolder.writeWaveFile(at: file) }
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: StubAudioPlayer.make),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100)
        )
        defer { player.send(.stop) }
        let host = NSHostingController(rootView: ContentView(player: player))
        func height(_ count: Int, proposed: CGFloat = 0) async throws -> CGFloat {
            player.send(.loadDroppedItems(urls: Array(files.prefix(count))))
            await player.waitForCurrentLoad()
            await player.waitForPlaylistTitleLoading()
            try #require(player.contentViewState.playlist.tracks.count == count)
            return host.sizeThatFits(in: CGSize(width: 520, height: proposed)).height
        }

        let short = try await height(2)
        let long = try await height(10)
        try #require(long > short)
        let replacement = try await height(2, proposed: long)
        #expect(abs(replacement - short) < 1)
        let restored = try await height(10, proposed: replacement)
        #expect(abs(restored - long) < 1)
    }

    @MainActor
    @Test("The scroll view requests only five rows when sizing a long playlist")
    func playlistFittingSize() {
        func height(for count: Int) -> CGFloat {
            let tracks = (0..<count).map { index in
                PlaylistTrackRow(url: URL(fileURLWithPath: "/tmp/\(index).wav"),
                                 index: index, isCurrent: index == 0, displayTitle: "Track")
            }
            let view = PlaylistBrowserView(
                playlist: .init(isVisible: true, positionDescription: "1", tracks: tracks),
                isPlaying: false, onCommand: { _ in }
            )
            return NSHostingView(rootView: view.frame(width: 520)).fittingSize.height
        }

        let five = height(for: 5)
        #expect(abs(height(for: 10) - five) < 0.5)
        #expect(abs(five - height(for: 2) - 192) < 0.5)
    }

    @MainActor
    @Test("Playlist height depends on the current viewport budget, independent of prior reductions")
    func repeatedPlaylistReplacements() {
        var viewport: CGFloat = 312
        let fixed: CGFloat = 600
        for _ in 0..<10 {
            for (count, screen, expected) in [(12, 780, 180), (2, 780, 120), (10, 1571, 312),
                                              (2, 1571, 120), (12, 720, 120), (12, 650, 56)] {
                let space = WindowScreenFitting.playlistSpace(
                    windowHeight: fixed + viewport, viewportHeight: viewport, visibleHeight: CGFloat(screen)
                )
                viewport = PlaylistBrowserView.minimumHeight(trackCount: count, available: space)
                #expect(viewport == CGFloat(expected))
                let measuredAgain = WindowScreenFitting.playlistSpace(
                    windowHeight: fixed + viewport, viewportHeight: viewport, visibleHeight: CGFloat(screen)
                )
                #expect(measuredAgain == space)
                if screen >= 656 { #expect(fixed + viewport <= CGFloat(screen)) }
            }
        }
    }

    @Test("Leaves window unchanged when already inside visible frame")
    func unchangedWhenInsideVisibleFrame() {
        let frame = CGRect(x: 200, y: 150, width: 520, height: 600)
        #expect(WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame) == frame)
    }

    @Test("Shifts window up when bottom extends below visible frame")
    func shiftsUpWhenBottomOverflows() {
        let frame = CGRect(x: 300, y: -120, width: 520, height: 700)
        #expect(
            WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame)
                == CGRect(x: 300, y: 70, width: 520, height: 700)
        )
    }

    @Test("Caps height and aligns inside visible frame when taller than screen")
    func capsHeightWhenTallerThanVisibleFrame() {
        let frame = CGRect(x: 300, y: -50, width: 520, height: 950)
        #expect(
            WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame)
                == CGRect(x: 300, y: 70, width: 520, height: 830)
        )
    }

    @Test("Clamps horizontal overflow on left and right edges")
    func clampsHorizontally() {
        let rightOverflow = CGRect(x: 1100, y: 200, width: 520, height: 400)
        #expect(
            WindowScreenFitting.fittedFrame(for: rightOverflow, within: visibleFrame)
                == CGRect(x: 920, y: 200, width: 520, height: 400)
        )

        let leftOverflow = CGRect(x: -100, y: 200, width: 520, height: 400)
        #expect(
            WindowScreenFitting.fittedFrame(for: leftOverflow, within: visibleFrame)
                == CGRect(x: 0, y: 200, width: 520, height: 400)
        )
    }
}
