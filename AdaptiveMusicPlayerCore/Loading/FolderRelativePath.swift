import Foundation

/// Computes canonical relative paths for files located inside a root folder.
/// Used to match remembered startup tracks across restarts even if symlink
/// prefixes (such as `/var` vs `/private/var`) or folder locations shift.
public enum FolderRelativePath {
    public static func relativePath(of fileURL: URL, inside folderURL: URL) -> String? {
        relativePath(of: canonicalPath(fileURL), inside: canonicalPath(folderURL))
    }

    static func firstIndex(
        of relativePath: String, in tracks: [URL], inside folderURL: URL,
        canonicalize: (URL) -> String = canonicalPath
    ) throws -> Int? {
        try Task.checkCancellation()
        let root = canonicalize(folderURL)
        for (index, track) in tracks.enumerated() {
            try Task.checkCancellation()
            let path = canonicalize(track)
            if Self.relativePath(of: path, inside: root) == relativePath {
                return index
            }
        }
        return nil
    }

    private static func relativePath(of filePath: String, inside folderPath: String) -> String? {
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"

        guard filePath.hasPrefix(prefix) else { return nil }
        let relative = String(filePath.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    public static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
