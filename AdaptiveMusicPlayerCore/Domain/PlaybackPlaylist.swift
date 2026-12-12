import Foundation

public struct PlaybackPlaylist: Equatable, Sendable {
    public let tracks: [URL]
    private let indexByURL: [URL: Int]
    public private(set) var currentIndex: Int

    public init?(tracks: [URL], currentIndex: Int = 0) {
        guard !tracks.isEmpty, tracks.indices.contains(currentIndex) else {
            return nil
        }

        self.tracks = tracks
        self.indexByURL = Dictionary(zip(tracks, tracks.indices), uniquingKeysWith: { first, _ in first })
        self.currentIndex = currentIndex
    }

    public func contains(_ url: URL) -> Bool {
        indexByURL[url] != nil
    }

    /// Only single-row updates are safe when each URL appears exactly once.
    public func uniqueTrackIndex(for url: URL) -> Int? {
        guard indexByURL.count == tracks.count else { return nil }
        return indexByURL[url]
    }

    public var currentTrackURL: URL {
        tracks[currentIndex]
    }

    public var currentTrackNumber: Int {
        currentIndex + 1
    }

    public var trackCount: Int {
        tracks.count
    }

    public var canMoveToPreviousTrack: Bool {
        currentIndex > 0
    }

    public var canMoveToNextTrack: Bool {
        currentIndex < tracks.index(before: tracks.endIndex)
    }

    public var positionDescription: String {
        "\(currentTrackNumber) of \(trackCount)"
    }

    public func playlistByMovingToTrack(at index: Int) -> PlaybackPlaylist? {
        guard tracks.indices.contains(index) else { return nil }
        var moved = self
        moved.currentIndex = index
        return moved
    }

    public func playlistByMovingToNextTrack() -> PlaybackPlaylist? {
        playlistByMovingToTrack(at: currentIndex + 1)
    }

    public func playlistByMovingToPreviousTrack() -> PlaybackPlaylist? {
        playlistByMovingToTrack(at: currentIndex - 1)
    }
}
