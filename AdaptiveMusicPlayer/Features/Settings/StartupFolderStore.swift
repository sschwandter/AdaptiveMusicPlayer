import AdaptiveMusicPlayerCore
import Foundation
import Observation

struct ResolvedStartupBookmark: Equatable, Sendable {
    let url: URL
    let isStale: Bool
}

nonisolated protocol StartupFolderBookmarkCoding: Sendable {
    func createBookmark(for url: URL) throws -> Data
    func resolveBookmark(_ data: Data) throws -> ResolvedStartupBookmark
}

nonisolated struct SecurityScopedBookmarkCodec: StartupFolderBookmarkCoding {
    func createBookmark(for url: URL) throws -> Data {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        return try url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    func resolveBookmark(_ data: Data) throws -> ResolvedStartupBookmark {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return ResolvedStartupBookmark(url: url, isStale: isStale)
    }
}

enum StartupFolderResolution: Equatable, Sendable {
    case notConfigured
    case resolved(folderURL: URL, preferredTrackRelativePath: String?)
    case unavailable(message: String)
}

/// Persists the user's configured startup folder (via a security-scoped
/// bookmark) and the last active track relative path within that folder.
@MainActor
@Observable
final class StartupFolderStore {
    private enum StorageKeys {
        static let bookmarkData = "startupFolder.bookmarkData"
        static let displayPath = "startupFolder.displayPath"
        static let lastPlayedTrackRelativePath = "startupFolder.lastPlayedTrackRelativePath"
    }

    private let userDefaults: UserDefaults
    private let bookmarkCodec: StartupFolderBookmarkCoding

    @ObservationIgnored private(set) var configurationRevision: UInt64 = 0
    private(set) var folderDisplayPath: String?
    private(set) var lastPlayedTrackRelativePath: String?

    var hasConfiguredFolder: Bool {
        folderDisplayPath != nil
    }

    var folderName: String? {
        folderDisplayPath.map { URL(fileURLWithPath: $0, isDirectory: true).lastPathComponent }
    }

    init(
        userDefaults: UserDefaults = .standard,
        bookmarkCodec: StartupFolderBookmarkCoding = SecurityScopedBookmarkCodec()
    ) {
        self.userDefaults = userDefaults
        self.bookmarkCodec = bookmarkCodec
        self.folderDisplayPath = userDefaults.string(forKey: StorageKeys.displayPath)
        self.lastPlayedTrackRelativePath = userDefaults.string(forKey: StorageKeys.lastPlayedTrackRelativePath)
    }

    func saveStartupFolder(_ url: URL) throws {
        let bookmarkData = try bookmarkCodec.createBookmark(for: url)
        let displayPath = url.standardizedFileURL.path

        configurationRevision &+= 1
        userDefaults.set(bookmarkData, forKey: StorageKeys.bookmarkData)
        userDefaults.set(displayPath, forKey: StorageKeys.displayPath)
        userDefaults.removeObject(forKey: StorageKeys.lastPlayedTrackRelativePath)

        folderDisplayPath = displayPath
        lastPlayedTrackRelativePath = nil
    }

    func clearStartupFolder() {
        configurationRevision &+= 1
        userDefaults.removeObject(forKey: StorageKeys.bookmarkData)
        userDefaults.removeObject(forKey: StorageKeys.displayPath)
        userDefaults.removeObject(forKey: StorageKeys.lastPlayedTrackRelativePath)

        folderDisplayPath = nil
        lastPlayedTrackRelativePath = nil
    }

    func resolveStartupFolder() async -> StartupFolderResolution {
        guard let bookmarkData = userDefaults.data(forKey: StorageKeys.bookmarkData) else {
            return .notConfigured
        }

        let revision = configurationRevision
        do {
            let (resolved, refreshedData) = try await Self.resolve(bookmarkData, using: bookmarkCodec)
            guard !Task.isCancelled, configurationRevision == revision else { return .notConfigured }

            if let refreshedData {
                userDefaults.set(refreshedData, forKey: StorageKeys.bookmarkData)
            }

            let resolvedDisplayPath = resolved.url.standardizedFileURL.path
            if folderDisplayPath != resolvedDisplayPath {
                userDefaults.set(resolvedDisplayPath, forKey: StorageKeys.displayPath)
                folderDisplayPath = resolvedDisplayPath
            }

            return .resolved(
                folderURL: resolved.url,
                preferredTrackRelativePath: lastPlayedTrackRelativePath
            )
        } catch {
            guard !Task.isCancelled, configurationRevision == revision else { return .notConfigured }
            let folderLabel = folderName ?? "configured folder"
            return .unavailable(
                message: "Startup folder \"\(folderLabel)\" could not be opened. Check Settings to update it."
            )
        }
    }

    struct TrackMemory: Sendable {
        fileprivate let revision: UInt64
        let folderURL: URL?
        fileprivate let relativePath: String?
    }

    // Prepare filesystem-dependent identity before the synchronous playback commit.
    func prepareTrackMemory(for track: URL, in folder: URL?) async -> TrackMemory {
        let revision = configurationRevision
        if let folder, let folderDisplayPath,
           let path = await Self.matchTrack(track, in: folder, configuredPath: folderDisplayPath) {
            return TrackMemory(revision: revision, folderURL: folder, relativePath: path)
        }
        return TrackMemory(revision: revision, folderURL: nil, relativePath: nil)
    }

    @concurrent
    private static func matchTrack(_ track: URL, in folder: URL, configuredPath: String) async -> String? {
        let configured = URL(fileURLWithPath: configuredPath)
        guard FolderRelativePath.canonicalPath(configured) == FolderRelativePath.canonicalPath(folder) else {
            return nil
        }
        return FolderRelativePath.relativePath(of: track, inside: folder)
    }

    func commitTrackMemory(_ memory: TrackMemory) {
        guard configurationRevision == memory.revision, lastPlayedTrackRelativePath != memory.relativePath else { return }
        userDefaults.set(memory.relativePath, forKey: StorageKeys.lastPlayedTrackRelativePath)
        lastPlayedTrackRelativePath = memory.relativePath
    }

    @concurrent
    private static func resolve(
        _ data: Data, using codec: StartupFolderBookmarkCoding
    ) async throws -> (ResolvedStartupBookmark, Data?) {
        try Task.checkCancellation()
        let resolved = try codec.resolveBookmark(data)
        try Task.checkCancellation()
        let refreshed = resolved.isStale ? try? codec.createBookmark(for: resolved.url) : nil
        return (resolved, refreshed)
    }
}
