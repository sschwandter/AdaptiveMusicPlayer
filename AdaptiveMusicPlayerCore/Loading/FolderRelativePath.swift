import Foundation

/// Computes canonical relative paths for files located inside a root folder.
/// Used to match remembered startup tracks across restarts even if symlink
/// prefixes (such as `/var` vs `/private/var`) or folder locations shift.
public enum FolderRelativePath {
    public static func relativePath(of fileURL: URL, inside folderURL: URL) -> String? {
        let folderPath = canonicalPath(folderURL)
        let filePath = canonicalPath(fileURL)
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"

        guard filePath.hasPrefix(prefix) else { return nil }
        let relative = String(filePath.dropFirst(prefix.count))
        return relative.isEmpty ? nil : relative
    }

    public static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
