import Foundation

/// Input describing what the user asked to load.
public enum TrackLoadSource: Sendable {
    case file(URL)
    case folder(URL, preferredTrackRelativePath: String? = nil)
    case droppedItems([URL])
    case playlistTrack(ScopedPlaylist)

    public var requiresFolderScan: Bool {
        switch self {
        case .folder, .droppedItems:
            return true
        case .file, .playlistTrack:
            return false
        }
    }
}

/// A track display title resolved asynchronously for a playlist entry.
public struct ResolvedTrackTitle: Equatable, Hashable, Sendable {
    public let url: URL
    public let title: String

    public init(url: URL, title: String) {
        self.url = url
        self.title = title
    }
}

/// Pure, off-main-actor preparation service for playlist resolution and audio data loading.
/// Never touches active playback or committed session state; cancellation and failure leave
/// the currently loaded track and playlist completely untouched.
public protocol TrackPreparing: Sendable {
    func resolvePlaylist(for source: TrackLoadSource) async throws -> ScopedPlaylist
    func loadAudioData(from url: URL) async throws -> LoadedAudioData
    func loadDisplayTitles(for urls: [URL]) -> AsyncStream<ResolvedTrackTitle>
}

public struct TrackPreparationService: TrackPreparing {
    private static let maxConcurrentTitleReads = 4

    private let folderScanner: AudioPlaylistFolderScanning
    private let audioFileClassifier: PlayableAudioFileClassifying
    private let trackLoader: AudioTrackLoading
    private let titleReader: AudioTitleReading

    public init(
        folderScanner: AudioPlaylistFolderScanning = AudioPlaylistFolderScanner(),
        audioFileClassifier: PlayableAudioFileClassifying = UTTypeAudioFileClassifier(),
        trackLoader: AudioTrackLoading = AudioTrackLoader(),
        titleReader: AudioTitleReading = AVAssetAudioTitleReader()
    ) {
        self.folderScanner = folderScanner
        self.audioFileClassifier = audioFileClassifier
        self.trackLoader = trackLoader
        self.titleReader = titleReader
    }

    public func resolvePlaylist(for source: TrackLoadSource) async throws -> ScopedPlaylist {
        switch source {
        case .file(let url):
            guard let scopedPlaylist = ScopedPlaylist.singleTrack(url) else {
                throw PlaybackError.loadFailed("Invalid audio file URL.")
            }
            return scopedPlaylist

        case .playlistTrack(let scopedPlaylist):
            return scopedPlaylist

        case .folder(let url, let preferredTrackRelativePath):
            return try await runOffMainActor {
                try await resolveFolderPlaylist(
                    at: url,
                    preferredTrackRelativePath: preferredTrackRelativePath
                )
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
                let audioData = try await trackLoader.loadAudioData(from: url)
                try Task.checkCancellation()
                return audioData
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as PlaybackError {
                // Propagate cooperative cancellation as plain `CancellationError`
                // rather than surfacing a cancelled load as a user-facing error.
                if Task.isCancelled {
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

    public func loadDisplayTitles(for urls: [URL]) -> AsyncStream<ResolvedTrackTitle> {
        let titleReader = self.titleReader
        let maxConcurrentReads = Self.maxConcurrentTitleReads

        return AsyncStream { continuation in
            guard !urls.isEmpty else {
                continuation.finish()
                return
            }

            let workerTask = Task.detached(priority: .utility) {
                await withTaskGroup(of: ResolvedTrackTitle?.self) { group in
                    var nextIndex = 0
                    let initialBatchCount = min(maxConcurrentReads, urls.count)

                    while nextIndex < initialBatchCount {
                        let url = urls[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            await Self.readNormalizedTitle(from: url, using: titleReader)
                        }
                    }

                    for await resolvedTitle in group {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }

                        if let resolvedTitle {
                            continuation.yield(resolvedTitle)
                        }

                        if nextIndex < urls.count {
                            let url = urls[nextIndex]
                            nextIndex += 1
                            group.addTask {
                                await Self.readNormalizedTitle(from: url, using: titleReader)
                            }
                        }
                    }
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                workerTask.cancel()
            }
        }
    }

    private static func readNormalizedTitle(
        from url: URL,
        using titleReader: AudioTitleReading
    ) async -> ResolvedTrackTitle? {
        guard !Task.isCancelled else { return nil }

        // Open a balanced security scope per file so loose dropped files stay
        // readable alongside folder-scoped tracks.
        let didAccessScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let fallbackFileName = url.lastPathComponent
        let rawTitle = await titleReader.readDisplayTitle(
            from: url,
            fallbackFileName: fallbackFileName
        )
        guard !Task.isCancelled else { return nil }

        let normalizedTitle = AudioTrackLoader.normalizedDisplayTitle(
            rawTitle,
            fallback: fallbackFileName
        )
        return ResolvedTrackTitle(url: url, title: normalizedTitle)
    }

    private func resolveFolderPlaylist(
        at url: URL,
        preferredTrackRelativePath: String? = nil
    ) async throws -> ScopedPlaylist {
        try Task.checkCancellation()

        guard let folderAccess = ScopedFolderAccess(folderURL: url) else {
            throw PlaybackError.loadFailed("Cannot access folder")
        }

        let tracks = try await folderScanner.scan(folderURL: folderAccess.directoryURL)
        try Task.checkCancellation()

        let startIndex = preferredTrackRelativePath.flatMap { targetRelativePath in
            tracks.firstIndex { trackURL in
                FolderRelativePath.relativePath(of: trackURL, inside: url) == targetRelativePath
            }
        } ?? 0

        guard let scopedPlaylist = ScopedPlaylist.folderPlaylist(
            tracks: tracks,
            folderAccesses: [folderAccess],
            currentIndex: startIndex
        ) else {
            throw PlaybackError.loadFailed("No playable audio files were found in the selected folder.")
        }

        return scopedPlaylist
    }

    private func resolveDroppedPlaylist(from urls: [URL]) async throws -> ScopedPlaylist {
        var folderAccesses: [ScopedFolderAccess] = []
        var seenFolders: Set<URL> = []
        var looseFiles: [URL] = []

        // `ScopedFolderAccess`'s failable init rejects anything that is not a
        // readable directory, partitioning dropped folders from loose files off
        // the main actor.
        for url in urls {
            try Task.checkCancellation()
            guard url.isFileURL else { continue }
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
            rawTracks += try await folderScanner.scan(folderURL: folderAccess.directoryURL)
        }

        for url in looseFiles {
            try Task.checkCancellation()
            if isPlayableWithTransientScope(url) {
                rawTracks.append(url)
            }
        }

        let unique = try Self.deduplicate(rawTracks, canonicalize: Self.canonicalURL)
        let tracks = try AudioPlaylistFolderScanner.sortedTracks(unique)

        try Task.checkCancellation()

        guard let scopedPlaylist = ScopedPlaylist.folderPlaylist(
            tracks: tracks,
            folderAccesses: folderAccesses
        ) else {
            throw PlaybackError.loadFailed("No playable audio files were found in the dropped items.")
        }

        return scopedPlaylist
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

    static func deduplicate(_ urls: [URL], canonicalize: (URL) -> URL) throws -> [URL] {
        try Task.checkCancellation()
        var seen: Set<URL> = []
        var unique: [URL] = []
        unique.reserveCapacity(urls.count)

        for url in urls {
            try Task.checkCancellation()
            if seen.insert(canonicalize(url)).inserted {
                unique.append(url)
            }
        }

        return unique
    }
}
