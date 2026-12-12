import AdaptiveMusicPlayerCore
import Foundation

/// A successful import starts a fresh read even when the URLs are unchanged.
/// Navigation and failed imports leave the current stream running.
@MainActor
final class PlaylistTitleLoader {
    private let stateStore: PlaybackStateStore
    private let trackPreparer: TrackPreparing
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    init(stateStore: PlaybackStateStore, trackPreparer: TrackPreparing) {
        self.stateStore = stateStore
        self.trackPreparer = trackPreparer
    }

    deinit {
        task?.cancel()
    }

    func refresh(for tracks: [URL]) {
        generation &+= 1
        task?.cancel()
        task = nil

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
