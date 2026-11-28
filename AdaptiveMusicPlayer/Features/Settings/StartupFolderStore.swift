import AdaptiveMusicPlayerCore
import Foundation
import Observation

struct ResolvedStartupBookmark: Equatable, Sendable {
    let url: URL
    let isStale: Bool
}

protocol StartupFolderBookmarkCoding: Sendable {
    func createBookmark(for url: URL) throws -> Data
    func resolveBookmark(_ data: Data) throws -> ResolvedStartupBookmark
}

struct SecurityScopedBookmarkCodec: StartupFolderBookmarkCoding {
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
            options: [.withSecurityScope],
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

    private(set) var folderDisplayPath: String?
    private(set) var lastPlayedTrackRelativePath: String?

    var hasConfiguredFolder: Bool {
        folderDisplayPath != nil
    }

    var folderName: String? {
        folderDisplayPath.map { URL(fileURLWithPath: $0).lastPathComponent }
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

        userDefaults.set(bookmarkData, forKey: StorageKeys.bookmarkData)
        userDefaults.set(displayPath, forKey: StorageKeys.displayPath)
        userDefaults.removeObject(forKey: StorageKeys.lastPlayedTrackRelativePath)

        folderDisplayPath = displayPath
        lastPlayedTrackRelativePath = nil
    }

    func clearStartupFolder() {
        userDefaults.removeObject(forKey: StorageKeys.bookmarkData)
        userDefaults.removeObject(forKey: StorageKeys.displayPath)
        userDefaults.removeObject(forKey: StorageKeys.lastPlayedTrackRelativePath)

        folderDisplayPath = nil
        lastPlayedTrackRelativePath = nil
    }

    func resolveStartupFolder() -> StartupFolderResolution {
        guard let bookmarkData = userDefaults.data(forKey: StorageKeys.bookmarkData) else {
            return .notConfigured
        }

        do {
            let resolved = try bookmarkCodec.resolveBookmark(bookmarkData)

            if resolved.isStale {
                refreshBookmarkIfPossible(for: resolved.url)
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
            let folderLabel = folderName ?? "configured folder"
            return .unavailable(
                message: "Startup folder \"\(folderLabel)\" could not be opened. Check Settings to update it."
            )
        }
    }

    func recordActiveStartupTrack(_ trackURL: URL, in startupFolderURL: URL) {
        guard let configuredPath = folderDisplayPath else { return }

        let configuredCanonical = FolderRelativePath.canonicalPath(URL(fileURLWithPath: configuredPath))
        let folderCanonical = FolderRelativePath.canonicalPath(startupFolderURL)
        guard configuredCanonical == folderCanonical else { return }

        guard let relativePath = FolderRelativePath.relativePath(of: trackURL, inside: startupFolderURL) else {
            return
        }

        if lastPlayedTrackRelativePath != relativePath {
            userDefaults.set(relativePath, forKey: StorageKeys.lastPlayedTrackRelativePath)
            lastPlayedTrackRelativePath = relativePath
        }
    }

    func clearLastPlayedTrack() {
        guard lastPlayedTrackRelativePath != nil else { return }
        userDefaults.removeObject(forKey: StorageKeys.lastPlayedTrackRelativePath)
        lastPlayedTrackRelativePath = nil
    }

    private func refreshBookmarkIfPossible(for url: URL) {
        guard let refreshedData = try? bookmarkCodec.createBookmark(for: url) else { return }
        userDefaults.set(refreshedData, forKey: StorageKeys.bookmarkData)
    }
}
