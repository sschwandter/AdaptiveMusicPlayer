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
        func height(_ count: Int, proposed: CGFloat = 1400) async throws -> CGFloat {
            player.send(.loadDroppedItems(urls: Array(files.prefix(count))))
            await player.waitForCurrentLoad()
            await player.waitForPlaylistTitleLoading()
            try #require(player.contentViewState.playlist.tracks.count == count)
            return host.sizeThatFits(in: CGSize(width: 520, height: proposed)).height
        }

        let short = try await height(2)
        let long = try await height(10)
        // All eight additional rows (56 points plus 8 spacing) fit the proposal.
        #expect(abs(long - short - 8 * 64) < 1)
        let replacement = try await height(2, proposed: long)
        #expect(abs(replacement - short) < 1)
        let restored = try await height(10)
        #expect(abs(restored - long) < 1)
    }

    @Test("Long playlists reach the usable bottom without moving the title bar")
    func growsDownward() {
        let frame = CGRect(x: 200, y: 170, width: 520, height: 630)
        let playlist = PlaylistMeasurement(viewportHeight: 120, contentHeight: 3192, rowHeight: 56)
        let fitted = WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame, playlist: playlist)
        #expect(fitted.maxY == frame.maxY)
        #expect(fitted.minY == visibleFrame.minY)
        #expect(fitted.minX == frame.minX)
        #expect(fitted.width == frame.width)
    }

    @Test("Fractional viewport measurements do not repeatedly grow a content-sized window")
    func fractionalViewport() {
        let frame = CGRect(x: 200, y: 200, width: 520, height: 648)
        let playlist = PlaylistMeasurement(viewportHeight: 119.454, contentHeight: 120, rowHeight: 56)
        let fitted = WindowScreenFitting.fittedFrame(for: frame, within: visibleFrame, playlist: playlist)
        #expect(fitted.height == 649)
        let settled = PlaylistMeasurement(viewportHeight: 120.454, contentHeight: 120, rowHeight: 56)
        #expect(WindowScreenFitting.fittedFrame(for: fitted, within: visibleFrame, playlist: settled) == fitted)
    }

    @Test("Replacement, screen changes and manual sizes remain stable across repeated fits")
    func repeatedPlaylistReplacements() {
        let tall = CGRect(x: 0, y: 91, width: 3008, height: 1571)
        let small = CGRect(x: -1920, y: 612, width: 1920, height: 1050)
        let fixed: CGFloat = 516
        var frame = CGRect(x: 200, y: 966, width: 520, height: 636)
        func fit(_ screen: CGRect, _ content: CGFloat, manual: CGFloat? = nil) -> CGRect {
            WindowScreenFitting.fittedFrame(
                for: frame, within: screen,
                playlist: PlaylistMeasurement(viewportHeight: frame.height - fixed, contentHeight: content, rowHeight: 56),
                manualHeight: manual
            )
        }

        for _ in 0..<5 {
            frame = fit(tall, 3192)
            #expect(frame.height == 1511)
            #expect(fit(tall, 3192) == frame)
            frame = fit(tall, 120)
            #expect(frame.height == 636)
            frame = fit(tall, 504)
            #expect(frame.height == 1020)
            frame = fit(small, 3192)
            #expect(frame.height == 990)
            #expect(small.contains(frame))
        }
        frame = fit(tall, 3192, manual: 1200)
        #expect(frame.height == 1200)
        frame = fit(small, 3192, manual: 1200)
        #expect(frame.height == small.height)
        frame = fit(small, 120, manual: 1200)
        #expect(frame.height == 636)
        frame = fit(tall, 3192, manual: 1200)
        #expect(frame.height == 1200)
    }

    @Test("A low title bar moves up only enough to fit the controls and one row")
    func minimumPlaylistSpace() {
        let frame = CGRect(x: 200, y: 70, width: 520, height: 440)
        let playlist = PlaylistMeasurement(viewportHeight: 56, contentHeight: 3192, rowHeight: 56)
        let low = frame.offsetBy(dx: 0, dy: -100)
        #expect(WindowScreenFitting.fittedFrame(for: low, within: visibleFrame, playlist: playlist) == frame)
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
