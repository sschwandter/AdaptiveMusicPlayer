import AppKit
import SwiftUI
import Testing
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

/// Opt-in macOS diagnostic. See docs/reviews/playlist-rendering.md for instructions.
@MainActor
struct PlaylistRenderingProbe {
    @MainActor
    private final class Measurements {
        var updates = 0
        var rendered = 0
        var projections = 0
        var projectionTime = 0.0
        var longestProjection = 0.0
        var layouts = 0
        var layoutTime = 0.0
        var longestLayout = 0.0
        var enabled = false

        func project(_ store: PlaybackStateStore) -> PlaylistBrowserPresentation {
            let banner = store.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
            let start = CACurrentMediaTime()
            let playlist = store.contentViewState(sampleRateBanner: banner).playlist
            let elapsed = CACurrentMediaTime() - start
            if enabled && rendered != updates {
                rendered = updates
                projections += 1
                projectionTime += elapsed
                longestProjection = max(longestProjection, elapsed)
            }
            return playlist
        }
    }

    private struct Browser: View {
        let store: PlaybackStateStore
        let meter: Measurements
        var body: some View {
            PlaylistBrowserView(playlist: meter.project(store), isPlaying: false, onCommand: { _ in })
                .frame(width: 520, height: 400)
        }
    }

    private final class Host: NSHostingView<Browser> {
        override func layout() {
            let meter = rootView.meter
            let start = CACurrentMediaTime()
            let before = meter.projectionTime
            super.layout()
            if meter.enabled {
                let elapsed = CACurrentMediaTime() - start - (meter.projectionTime - before)
                meter.layouts += 1
                meter.layoutTime += elapsed
                meter.longestLayout = max(meter.longestLayout, elapsed)
            }
        }
    }

    private func makeStore(_ urls: [URL]) throws -> PlaybackStateStore {
        let store = PlaybackStateStore()
        let playlist = try #require(ScopedPlaylist.folderPlaylist(tracks: urls, folderAccesses: []))
        let info = AudioInfo(fileName: "1.wav", displayTitle: "First", duration: 10, sampleRate: 44_100)
        store.dispatch(.trackCommitted(playlist: playlist, url: urls[0], audioInfo: info, hardwareInfo: nil))
        return store
    }

    @Test func measure() async throws {
        for count in [500, 1_000, 2_000] {
            let folder = try TemporaryFolder.make()
            defer { try? TemporaryFolder.remove(folder) }
            let urls = (0..<count).map { folder.appending(path: "track-\($0).wav") }
            let data = WaveData.make()
            for url in urls { try data.write(to: url) }

            // Measure actual AVAsset reads independently of presentation.
            let start = CACurrentMediaTime()
            var titles: [ResolvedTrackTitle] = []
            for await title in TrackPreparationService().loadDisplayTitles(for: Array(urls.dropFirst())) {
                titles.append(title)
            }
            let readTime = CACurrentMediaTime() - start
            try #require(titles.count == count - 1)

            let forced = try makeStore(urls)
            let banner = forced.sampleRatePresentation(isAttemptingPlaybackStart: false).banner
            let forcedStart = CACurrentMediaTime()
            for title in titles {
                forced.dispatch(.trackDisplayTitleLoaded(url: title.url, title: "Title " + title.title))
                _ = forced.contentViewState(sampleRateBanner: banner)
            }
            let forcedTime = CACurrentMediaTime() - forcedStart

            let store = try makeStore(urls)
            let meter = Measurements()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Playlist rendering test"
            window.contentView = Host(rootView: Browser(store: store, meter: meter))
            window.center()
            window.orderFrontRegardless()
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(300))
            try #require(window.isVisible)
            meter.enabled = true
            var dispatchTime = 0.0
            let visibleStart = CACurrentMediaTime()
            for (index, title) in titles.enumerated() {
                let tick = CACurrentMediaTime()
                meter.updates += 1
                store.dispatch(.trackDisplayTitleLoaded(url: title.url, title: "Title " + title.title))
                dispatchTime += CACurrentMediaTime() - tick
                // Simulate batches arriving independently of the display refresh.
                if index % 8 == 7 { try await Task.sleep(for: .milliseconds(4)) }
            }
            try await waitUntil { meter.rendered == count - 1 }
            let visibleTime = CACurrentMediaTime() - visibleStart
            try await Task.sleep(for: .milliseconds(100))
            meter.enabled = false
            #expect(meter.projections > 0)
            #expect(meter.layouts > 0)
            #expect(store.sessionState.displayTitlesByTrackURL.count == count)
            let times = [readTime, forcedTime, visibleTime, dispatchTime, meter.projectionTime,
                         meter.longestProjection, meter.layoutTime, meter.longestLayout]
            let ms = times.map { String(format: "%.2f", $0 * 1000) }.joined(separator: " ")
            Attachment.record("n=\(count) projections=\(meter.projections) layouts=\(meter.layouts) " +
                "ms(read forced visible dispatch projection maxProjection layout maxLayout) \(ms)\n",
                named: "metrics-\(count).txt")
        }
    }
}
