import Foundation
import UniformTypeIdentifiers

public protocol AudioPlaylistFolderScanning: Sendable {
    func scan(folderURL: URL) async throws -> [URL]
}

public protocol DirectoryTreeEnumerating: Sendable {
    func recursivelyEnumerateFiles(in folderURL: URL) async throws -> [URL]
}

public protocol PlayableAudioFileClassifying: Sendable {
    func isPlayableFile(at url: URL) -> Bool
}

public struct FileManagerDirectoryTreeEnumerator: DirectoryTreeEnumerating {
    public init() {}

    public func recursivelyEnumerateFiles(in folderURL: URL) async throws -> [URL] {
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentTypeKey]
        let options: FileManager.DirectoryEnumerationOptions = [
            .skipsHiddenFiles,
            .skipsPackageDescendants
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: options,
            errorHandler: { _, _ in true }
        ) else {
            throw AudioPlaylistFolderScannerError.cannotEnumerateFolder(folderURL)
        }

        var urls: [URL] = []
        while let fileURL = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            urls.append(fileURL)
        }
        return urls
    }
}

public struct UTTypeAudioFileClassifier: PlayableAudioFileClassifying {
    public init() {}

    public func isPlayableFile(at url: URL) -> Bool {
        guard let resourceValues = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey]),
              resourceValues.isRegularFile == true else {
            return false
        }

        if let contentType = resourceValues.contentType {
            return contentType.conforms(to: .audio)
        }

        guard let contentType = UTType(filenameExtension: url.pathExtension) else {
            return false
        }

        return contentType.conforms(to: .audio)
    }
}

public struct AudioPlaylistFolderScanner: AudioPlaylistFolderScanning {
    private let directoryEnumerator: DirectoryTreeEnumerating
    private let audioFileClassifier: PlayableAudioFileClassifying

    public init(
        directoryEnumerator: DirectoryTreeEnumerating = FileManagerDirectoryTreeEnumerator(),
        audioFileClassifier: PlayableAudioFileClassifying = UTTypeAudioFileClassifier()
    ) {
        self.directoryEnumerator = directoryEnumerator
        self.audioFileClassifier = audioFileClassifier
    }

    public func scan(folderURL: URL) async throws -> [URL] {
        let resourceValues = try folderURL.resourceValues(forKeys: [.isDirectoryKey])
        guard resourceValues.isDirectory == true else {
            throw AudioPlaylistFolderScannerError.notADirectory(folderURL)
        }

        let files = try await directoryEnumerator.recursivelyEnumerateFiles(in: folderURL)
        let tracks = try files.filter { url in
            try Task.checkCancellation()
            return audioFileClassifier.isPlayableFile(at: url)
        }
        return try Self.sortedTracks(tracks)
    }

    static func sortedTracks(_ tracks: [URL]) throws -> [URL] {
        try Task.checkCancellation()
        return try tracks.sorted { lhs, rhs in
            try Task.checkCancellation()
            return sortByFullPath(lhs: lhs, rhs: rhs)
        }
    }

    /// Public because drop loading sorts its merged file+folder track list
    /// with the same ordering folder playlists use.
    public static func sortByFullPath(lhs: URL, rhs: URL) -> Bool {
        lhs.standardizedFileURL.path.localizedStandardCompare(rhs.standardizedFileURL.path) == .orderedAscending
    }
}

public enum AudioPlaylistFolderScannerError: LocalizedError, Equatable {
    case notADirectory(URL)
    case cannotEnumerateFolder(URL)

    public var errorDescription: String? {
        switch self {
        case .notADirectory(let url):
            return "\(url.lastPathComponent) is not a folder."
        case .cannotEnumerateFolder(let url):
            return "Could not scan folder \(url.lastPathComponent)."
        }
    }
}
