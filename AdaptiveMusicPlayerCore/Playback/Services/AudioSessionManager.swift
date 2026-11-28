import Foundation
@preconcurrency import AVFoundation

/// Sendable metadata produced by async file loading.
/// Crosses the concurrency boundary from the background load task to @MainActor.
/// AVAudioPlayer is created separately on @MainActor from this data.
public struct LoadedAudioData: Sendable {
    public let data: Data
    public let fileName: String
    public let fileExtension: String
    public let displayTitle: String
    public let sampleRate: Double
    public let duration: Double

    public init(
        data: Data,
        fileName: String,
        fileExtension: String,
        displayTitle: String,
        sampleRate: Double,
        duration: Double
    ) {
        self.data = data
        self.fileName = fileName
        self.fileExtension = fileExtension
        self.displayTitle = displayTitle
        self.sampleRate = sampleRate
        self.duration = duration
    }
}

public protocol AudioTitleReading: Sendable {
    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String
}

public struct AVAssetAudioTitleReader: AudioTitleReading {
    public init() {}

    public func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        let asset = AVURLAsset(url: url)
        do {
            let metadata = try await asset.load(.commonMetadata)
            return try await titleFromCommonMetadata(metadata) ?? fallbackFileName
        } catch {
            return fallbackFileName
        }
    }

    private func titleFromCommonMetadata(_ metadataItems: [AVMetadataItem]) async throws -> String? {
        if let item = AVMetadataItem.metadataItems(
            from: metadataItems,
            filteredByIdentifier: .commonIdentifierTitle
        ).first {
            return try await item.load(.stringValue)
        }

        if let item = metadataItems.first(where: { $0.commonKey?.rawValue == "title" }) {
            return try await item.load(.stringValue)
        }

        return nil
    }
}

/// Protocol for loading audio file data and metadata.
/// Returns Sendable data only — AVAudioPlayer creation happens on @MainActor.
public protocol AudioSessionManaging: Sendable {
    /// Load audio file data and extract metadata from the given URL.
    /// - Parameter url: The file URL to load
    /// - Returns: Sendable audio data ready for player creation on @MainActor
    /// - Throws: Error if the file cannot be loaded or read
    func loadAudioData(from url: URL) async throws -> LoadedAudioData
}

/// Manages audio session creation by coordinating file loading, player creation, and metadata extraction
public final class AudioSessionManager: AudioSessionManaging {

    // MARK: - Properties

    private let fileLoader: AudioFileLoading
    private let titleReader: AudioTitleReading

    // MARK: - Initialization

    public init(
        fileLoader: AudioFileLoading = SecurityScopedFileLoader(),
        titleReader: AudioTitleReading = AVAssetAudioTitleReader()
    ) {
        self.fileLoader = fileLoader
        self.titleReader = titleReader
    }

    // MARK: - Public Methods

    public func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        // The app is sandboxed: the security scope must span the whole load,
        // not just the data read inside the file loader — the title reader
        // below reads the file from disk too, and a scope released after the
        // data read would make it silently fall back to the filename for
        // directly picked files (folder-playlist tracks are covered by the
        // folder scope held elsewhere). The loader's own start/stop nests
        // inside this one; nested balanced calls are fine.
        let didAccessScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // 1. Load audio file data
        let loadedFile = try await fileLoader.load(url: url)
        guard !Task.isCancelled else { throw CancellationError() }

        // 2. Read native sample rate and duration from file headers via AVAudioFile
        //    to avoid decoding the full track twice with a throwaway AVAudioPlayer.
        //    Fall back to probing `loadedFile.data` when the URL isn't backed by an
        //    on-disk file (e.g., injected in-memory loaders in tests).
        let (sampleRate, duration) = try Self.probeAudioFormat(
            url: url,
            data: loadedFile.data,
            fileExtension: loadedFile.fileExtension
        )

        // 3. Extract title metadata
        let rawDisplayTitle = await titleReader.readDisplayTitle(
            from: url,
            fallbackFileName: loadedFile.fileName
        )
        guard !Task.isCancelled else { throw CancellationError() }
        let displayTitle = Self.normalizedDisplayTitle(rawDisplayTitle, fallback: loadedFile.fileName)

        // 4. Return Sendable data only — player creation happens on @MainActor
        return LoadedAudioData(
            data: loadedFile.data,
            fileName: loadedFile.fileName,
            fileExtension: loadedFile.fileExtension,
            displayTitle: displayTitle,
            sampleRate: sampleRate,
            duration: duration
        )
    }

    private static func probeAudioFormat(
        url: URL,
        data: Data,
        fileExtension: String
    ) throws -> (sampleRate: Double, duration: Double) {
        if let audioFile = try? AVAudioFile(forReading: url) {
            let sampleRate = audioFile.fileFormat.sampleRate
            if sampleRate > 0 && audioFile.length >= 0 {
                let duration = Double(audioFile.length) / sampleRate
                return (sampleRate, duration)
            }
        }

        let probePlayer = try AVAudioPlayer(data: data, fileTypeHint: fileExtension)
        return (probePlayer.format.sampleRate, probePlayer.duration)
    }

    private static func normalizedDisplayTitle(_ title: String?, fallback: String) -> String {
        guard let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedTitle.isEmpty else {
            return fallback
        }
        return trimmedTitle
    }
}
