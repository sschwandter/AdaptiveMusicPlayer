import Foundation

/// Input describing what the user asked to load.
public enum TrackLoadSource: Sendable {
    case file(URL)
    case folder(URL)
    case droppedItems([URL])
    case playlistTrack(PlaylistSession)

    public var requiresFolderScan: Bool {
        switch self {
        case .folder, .droppedItems:
            return true
        case .file, .playlistTrack:
            return false
        }
    }
}

/// Pure, off-main-actor preparation service for playlist resolution and audio data loading.
/// Never touches active playback or committed session state; cancellation and failure leave
/// the currently loaded track and playlist completely untouched.
public protocol TrackPreparing: Sendable {
    func resolvePlaylist(for source: TrackLoadSource) async throws -> PlaylistSession
    func loadAudioData(from url: URL) async throws -> LoadedAudioData
}

public struct TrackPreparationService: TrackPreparing {
    private let folderScanner: AudioPlaylistFolderScanning
    private let audioFileClassifier: PlayableAudioFileClassifying
    private let loadFileOperation: LoadFileOperationProtocol

    public init(
        folderScanner: AudioPlaylistFolderScanning = AudioPlaylistFolderScanner(),
        audioFileClassifier: PlayableAudioFileClassifying = UTTypeAudioFileClassifier(),
        loadFileOperation: LoadFileOperationProtocol = LoadFileOperation(sessionManager: AudioSessionManager())
    ) {
        self.folderScanner = folderScanner
        self.audioFileClassifier = audioFileClassifier
        self.loadFileOperation = loadFileOperation
    }

    public func resolvePlaylist(for source: TrackLoadSource) async throws -> PlaylistSession {
        switch source {
        case .file(let url):
            guard let playlistSession = PlaylistSession.singleTrack(url) else {
                throw PlaybackError.loadFailed("Invalid audio file URL.")
            }
            return playlistSession

        case .playlistTrack(let playlistSession):
            return playlistSession

        case .folder(let url):
            return try await runOffMainActor {
                try await resolveFolderPlaylist(at: url)
            }

        case .droppedItems(let urls):
            return try await runOffMainActor {
                try await resolveDroppedPlaylist(from: urls)
            }
        }
    }

    public func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        try await runOffMainActor {
            try Task.checkCancellation()

            do {
                let audioData = try await loadFileOperation.execute(from: url)
                try Task.checkCancellation()
                return audioData
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as PlaybackError {
                // Propagate cooperative cancellation as plain `CancellationError`
                // rather than surfacing a cancelled load as a user-facing error.
                if Task.isCancelled || error == .loadingCancelled {
                    throw CancellationError()
                }
                throw error
            } catch {
                if Task.isCancelled {
                    throw CancellationError()
                }
                throw PlaybackError.loadFailed(error.localizedDescription)
            }
        }
    }

    private func resolveFolderPlaylist(at url: URL) async throws -> PlaylistSession {
        try Task.checkCancellation()

        guard let folderAccess = ScopedFolderAccess(folderURL: url) else {
            throw PlaybackError.loadFailed("Cannot access folder")
        }

        let tracks = try await folderScanner.scan(folderURL: url)
        try Task.checkCancellation()

        guard let playlistSession = PlaylistSession.folderPlaylist(
            tracks: tracks,
            folderAccesses: [folderAccess]
        ) else {
            throw PlaybackError.loadFailed("No playable audio files were found in the selected folder.")
        }

        return playlistSession
    }

    private func resolveDroppedPlaylist(from urls: [URL]) async throws -> PlaylistSession {
        let fileURLs = urls.filter(\.isFileURL)
        var folderAccesses: [ScopedFolderAccess] = []
        var seenFolders: Set<URL> = []
        var looseFiles: [URL] = []

        // `ScopedFolderAccess`'s failable init rejects anything that is not a
        // readable directory, partitioning dropped folders from loose files off
        // the main actor.
        for url in fileURLs {
            try Task.checkCancellation()
            let canonical = Self.canonicalURL(url)
            if seenFolders.contains(canonical) {
                continue
            }

            if let folderAccess = ScopedFolderAccess(folderURL: url) {
                seenFolders.insert(canonical)
                folderAccesses.append(folderAccess)
            } else {
                looseFiles.append(url)
            }
        }

        var rawTracks: [URL] = []
        for folderAccess in folderAccesses {
            try Task.checkCancellation()
            rawTracks += try await folderScanner.scan(folderURL: folderAccess.folderURL)
        }

        for url in looseFiles {
            try Task.checkCancellation()
            if isPlayableWithTransientScope(url) {
                rawTracks.append(url)
            }
        }

        let tracks = Self.deduplicate(rawTracks)
            .sorted(by: AudioPlaylistFolderScanner.sortByFullPath)

        try Task.checkCancellation()

        guard let playlistSession = PlaylistSession.folderPlaylist(
            tracks: tracks,
            folderAccesses: folderAccesses
        ) else {
            throw PlaybackError.loadFailed("No playable audio files were found in the dropped items.")
        }

        return playlistSession
    }

    /// The classifier reads resource values from disk, which needs the
    /// dropped file's own security scope in the sandboxed app (a no-op for
    /// URLs that are readable without one).
    private func isPlayableWithTransientScope(_ url: URL) -> Bool {
        let didAccessScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        return audioFileClassifier.isPlayableFile(at: url)
    }

    private func runOffMainActor<T: Sendable>(
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let task = Task.detached(priority: .userInitiated) {
            try await work()
        }

        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func canonicalURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    private static func deduplicate(_ urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        var unique: [URL] = []
        unique.reserveCapacity(urls.count)

        for url in urls {
            if seen.insert(canonicalURL(url)).inserted {
                unique.append(url)
            }
        }

        return unique
    }
}
