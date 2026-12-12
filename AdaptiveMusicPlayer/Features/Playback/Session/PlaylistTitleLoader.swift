import AdaptiveMusicPlayerCore
import Foundation

/// A title read survives navigation and failed loads. Only a different
/// committed track list replaces the current stream.
@MainActor
final class PlaylistTitleLoader {
    private let stateStore: PlaybackStateStore
    private let trackPreparer: TrackPreparing
    private var tracks: [URL] = []
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    init(stateStore: PlaybackStateStore, trackPreparer: TrackPreparing) {
        self.stateStore = stateStore
        self.trackPreparer = trackPreparer
    }

    deinit {
        task?.cancel()
    }

    func loadIfNeeded(for tracks: [URL]) {
        guard tracks != self.tracks else { return }
        generation &+= 1
        task?.cancel()
        task = nil
        self.tracks = tracks

        let cachedTitles = stateStore.sessionState.displayTitlesByTrackURL
        let unresolved = tracks.filter { cachedTitles[$0] == nil }
        guard !unresolved.isEmpty else { return }

        let current = generation
        let titles = trackPreparer.loadDisplayTitles(for: unresolved)
        task = Task { @MainActor [weak self] in
            defer {
                if self?.generation == current {
                    self?.task = nil
                }
            }

            for await title in titles {
                guard let self, self.generation == current, !Task.isCancelled else { return }
                guard self.stateStore.sessionState.displayTitlesByTrackURL[title.url] == nil else { continue }
                self.stateStore.dispatch(.trackDisplayTitleLoaded(url: title.url, title: title.title))
            }
        }
    }

    func waitForCompletion() async {
        while let task {
            await task.value
        }
    }
}
