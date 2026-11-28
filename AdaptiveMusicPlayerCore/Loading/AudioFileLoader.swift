import Foundation

/// Loaded audio file data
public struct LoadedAudioFile {
    public let data: Data
    public let fileName: String
    public let fileExtension: String

    public init(data: Data, fileName: String, fileExtension: String) {
        self.data = data
        self.fileName = fileName
        self.fileExtension = fileExtension
    }
}

/// Protocol for loading audio files
public protocol AudioFileLoading: Sendable {
    /// Load an audio file from the given URL
    /// - Parameter url: The file URL to load
    /// - Returns: Loaded audio file data
    /// - Throws: Error if file cannot be loaded or accessed
    func load(url: URL) async throws -> LoadedAudioFile
}

/// File loader that handles security-scoped resource access
public final class SecurityScopedFileLoader: AudioFileLoading {

    public init() {}

    public func load(url: URL) async throws -> LoadedAudioFile {
        guard !Task.isCancelled else {
            throw CancellationError()
        }

        // Directly selected files can grant security-scoped access themselves, while
        // playlist entries discovered under an already-open scoped folder may not.
        let didAccessScopedResource = url.startAccessingSecurityScopedResource()
        defer {
            if didAccessScopedResource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // Memory-map when safe to avoid full heap copies for large lossless tracks.
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch let error as CocoaError where !didAccessScopedResource && error.code == .fileReadNoPermission {
            // Only map permission failures without a security scope to `cannotAccessFile`;
            // let other errors (such as missing files) keep their underlying cause.
            throw LoaderError.cannotAccessFile
        } catch {
            throw error
        }

        guard !Task.isCancelled else {
            throw CancellationError()
        }

        return LoadedAudioFile(
            data: data,
            fileName: url.lastPathComponent,
            fileExtension: url.pathExtension
        )
    }

    // MARK: - Error Types

    public enum LoaderError: LocalizedError {
        case cannotAccessFile

        public var errorDescription: String? {
            switch self {
            case .cannotAccessFile:
                return "Cannot access file"
            }
        }
    }
}
