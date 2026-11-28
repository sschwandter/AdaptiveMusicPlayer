import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("SecurityScopedFileLoader Tests")
struct SecurityScopedFileLoaderTests {

    @Test("Loads regular file URLs even when no direct scoped access is granted")
    func loadsUnscopedReadableFile() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let fileURL = rootFolder.appending(path: "track.wav")
        let contents = Data("audio".utf8)
        try TemporaryFolder.writeFile(at: fileURL, contents: contents)

        let loader = SecurityScopedFileLoader()
        let loadedFile = try await loader.load(url: fileURL)

        #expect(loadedFile.data == contents)
        #expect(loadedFile.fileName == "track.wav")
        #expect(loadedFile.fileExtension == "wav")
    }

    @Test("Missing file preserves the underlying CocoaError instead of masking it as permission denied")
    func missingFilePreservesUnderlyingError() async {
        let missingURL = FileManager.default.temporaryDirectory
            .appending(path: "nonexistent-\(UUID().uuidString).wav")
        let loader = SecurityScopedFileLoader()

        do {
            _ = try await loader.load(url: missingURL)
            Issue.record("Expected loading a missing file to throw.")
        } catch let error as CocoaError {
            #expect(error.code == .fileReadNoSuchFile)
        } catch {
            Issue.record("Expected CocoaError.fileReadNoSuchFile, got \(error)")
        }
    }
}
