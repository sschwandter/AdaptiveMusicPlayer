import Testing
import Synchronization
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioPlaylistFolderScanner Tests")
struct AudioPlaylistFolderScannerTests {

    @Test("Cancellation stops classification at the next candidate")
    func cancelClassification() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let urls = (0..<1_000).map { folder.appending(path: "\($0).wav") }
        let classifier = CancellingClassifier()
        let scanner = AudioPlaylistFolderScanner(
            directoryEnumerator: StubDirectoryTreeEnumerator(urls: urls),
            audioFileClassifier: classifier
        )
        let scan = Task.detached { try await scanner.scan(folderURL: folder) }
        await #expect(throws: CancellationError.self) { try await scan.value }
        #expect(classifier.calls.withLock { $0 } == 1)
    }

    @Test("Cancellation stops resolving paths during drop deduplication")
    func cancelDeduplication() async throws {
        let urls = (0..<1_000).map { URL(fileURLWithPath: "/tmp/\($0).wav") }
        let worker = Task.detached {
            var calls = 0
            do {
                _ = try TrackPreparationService.deduplicate(urls) { url in
                    calls += 1
                    if calls == 3 { withUnsafeCurrentTask { $0?.cancel() } }
                    return url
                }
                Issue.record("Expected cancellation during path resolution")
            } catch is CancellationError {}
            return calls
        }
        #expect(try await worker.value == 3)
    }

    @Test("Recursively scans folders, keeps playable files, and sorts by full path")
    func scansRecursivelyAndSortsByPath() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        try TemporaryFolder.createSubfolder(named: "z-last", in: rootFolder)
        try TemporaryFolder.createSubfolder(named: "a-first/deeper", in: rootFolder)

        let topLevelPlayable = rootFolder.appending(path: "middle.wav")
        let nestedPlayable = rootFolder.appending(path: "a-first/song.mp3")
        let deepPlayable = rootFolder.appending(path: "a-first/deeper/intro.aiff")
        let ignoredText = rootFolder.appending(path: "notes.txt")
        let hiddenPlayable = rootFolder.appending(path: ".hidden.mp3")

        try TemporaryFolder.writeFile(at: topLevelPlayable)
        try TemporaryFolder.writeFile(at: nestedPlayable)
        try TemporaryFolder.writeFile(at: deepPlayable)
        try TemporaryFolder.writeFile(at: ignoredText)
        try TemporaryFolder.writeFile(at: hiddenPlayable)

        let scanner = AudioPlaylistFolderScanner()

        let result = try await scanner.scan(folderURL: rootFolder)

        #expect(
            result.map(canonicalTestFileURL) ==
            [deepPlayable, nestedPlayable, topLevelPlayable].map(canonicalTestFileURL)
        )
    }

    @Test("Rejects file URLs instead of folders")
    func rejectsNonDirectoryURLs() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let fileURL = rootFolder.appending(path: "track.wav")
        try TemporaryFolder.writeFile(at: fileURL)

        let scanner = AudioPlaylistFolderScanner()

        await #expect(throws: AudioPlaylistFolderScannerError.notADirectory(fileURL)) {
            try await scanner.scan(folderURL: fileURL)
        }
    }

    @Test("Separates recursion from filtering so selection logic stays unit testable")
    func supportsInjectedEnumerationAndFiltering() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let expectedAudio = rootFolder.appending(path: "disc-1/keep-me.wav")
        let alsoPlayable = rootFolder.appending(path: "disc-2/another-song.mp3")
        let ignoredText = rootFolder.appending(path: "disc-1/readme.txt")
        let enumerator = StubDirectoryTreeEnumerator(urls: [ignoredText, alsoPlayable, expectedAudio])
        let classifier = StubPlayableAudioFileClassifier(playableURLs: [alsoPlayable, expectedAudio])
        let scanner = AudioPlaylistFolderScanner(
            directoryEnumerator: enumerator,
            audioFileClassifier: classifier
        )

        let result = try await scanner.scan(folderURL: rootFolder)

        #expect(
            result.map(canonicalTestFileURL) ==
            [expectedAudio, alsoPlayable].map(canonicalTestFileURL)
        )
    }
}

private nonisolated final class CancellingClassifier: PlayableAudioFileClassifying {
    let calls = Mutex(0)

    func isPlayableFile(at url: URL) -> Bool {
        if calls.withLock({ $0 += 1; return $0 == 1 }) {
            withUnsafeCurrentTask { $0?.cancel() }
        }
        return false
    }
}
