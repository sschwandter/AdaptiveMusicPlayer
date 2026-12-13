import Foundation

public struct ScopedPlaylist: Sendable {
    public let playlist: PlaybackPlaylist
    /// Held for the playlist's lifetime so tracks discovered under scoped
    /// folders stay readable; a drop can span multiple folders.
    public let folderAccesses: [ScopedFolderAccess]

    public init(playlist: PlaybackPlaylist, folderAccesses: [ScopedFolderAccess] = []) {
        self.playlist = playlist
        self.folderAccesses = folderAccesses
    }

    public static func singleTrack(_ url: URL) -> ScopedPlaylist? {
        guard let playlist = PlaybackPlaylist(tracks: [url]) else {
            return nil
        }

        return ScopedPlaylist(playlist: playlist)
    }

    public static func folderPlaylist(
        tracks: [URL],
        folderAccesses: [ScopedFolderAccess],
        currentIndex: Int = 0
    ) -> ScopedPlaylist? {
        guard let playlist = PlaybackPlaylist(tracks: tracks, currentIndex: currentIndex) else {
            return nil
        }

        return ScopedPlaylist(playlist: playlist, folderAccesses: folderAccesses)
    }

    public var currentTrackURL: URL {
        playlist.currentTrackURL
    }

    public var positionDescription: String {
        playlist.positionDescription
    }

    public var trackCount: Int {
        playlist.trackCount
    }

    public var canMoveToPreviousTrack: Bool {
        playlist.canMoveToPreviousTrack
    }

    public var canMoveToNextTrack: Bool {
        playlist.canMoveToNextTrack
    }

    public var currentIndex: Int {
        playlist.currentIndex
    }

    public func movingToTrack(at index: Int) -> ScopedPlaylist? {
        guard let playlist = playlist.playlistByMovingToTrack(at: index) else {
            return nil
        }

        return ScopedPlaylist(playlist: playlist, folderAccesses: folderAccesses)
    }

    public func movingToNextTrack() -> ScopedPlaylist? {
        guard let playlist = playlist.playlistByMovingToNextTrack() else {
            return nil
        }

        return ScopedPlaylist(playlist: playlist, folderAccesses: folderAccesses)
    }

    public func movingToPreviousTrack() -> ScopedPlaylist? {
        guard let playlist = playlist.playlistByMovingToPreviousTrack() else {
            return nil
        }

        return ScopedPlaylist(playlist: playlist, folderAccesses: folderAccesses)
    }
}
