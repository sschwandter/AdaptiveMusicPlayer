import Testing
import Foundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

private struct StubBookmarkError: Error {}

private final class StubStartupFolderBookmarkCodec: StartupFolderBookmarkCoding, @unchecked Sendable {
    var shouldFailResolve = false
    var isStaleOnResolve = false
    var resolvedURLOverride: URL?
    private(set) var createCount = 0

    func createBookmark(for url: URL) throws -> Data {
        createCount += 1
        return Data(url.path.utf8)
    }

    func resolveBookmark(_ data: Data) throws -> ResolvedStartupBookmark {
        if shouldFailResolve {
            throw StubBookmarkError()
        }
        let decodedPath = String(decoding: data, as: UTF8.self)
        let url = resolvedURLOverride ?? URL(fileURLWithPath: decodedPath)
        return ResolvedStartupBookmark(url: url, isStale: isStaleOnResolve)
    }
}

@Suite("Startup Folder Tests", .serialized)
@MainActor
struct StartupFolderTests {

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "at.schwandter.AdaptiveMusicPlayer.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private func cleanupDefaults(suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func makePlayer(
        store: StartupFolderStore,
        players: RecordingPlayerFactory = RecordingPlayerFactory()
    ) -> AudioPlayer {
        AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: players.makePlayer
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            startupFolderStore: store
        )
    }

    @Test("FolderRelativePath computes nested relative paths and rejects outside files")
    func relativePathComputation() throws {
        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let nested = root.appending(path: "Album A/02-track.wav")
        try TemporaryFolder.writeWaveFile(at: nested)

        #expect(FolderRelativePath.relativePath(of: nested, inside: root) == "Album A/02-track.wav")
        #expect(FolderRelativePath.relativePath(of: URL(fileURLWithPath: "/tmp/other.wav"), inside: root) == nil)
    }

    @Test("StartupFolderStore saves, resolves, refreshes stale bookmarks, and clears")
    func storeSaveResolveAndClear() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)

        #expect(store.hasConfiguredFolder == false)
        #expect(store.resolveStartupFolder() == .notConfigured)

        try store.saveStartupFolder(root)
        #expect(store.hasConfiguredFolder == true)
        #expect(store.folderName == root.lastPathComponent)
        #expect(codec.createCount == 1)

        codec.isStaleOnResolve = true
        let resolved = store.resolveStartupFolder()
        #expect(resolved == .resolved(folderURL: URL(fileURLWithPath: root.path), preferredTrackRelativePath: nil))
        #expect(codec.createCount == 2)

        store.clearStartupFolder()
        #expect(store.hasConfiguredFolder == false)
        #expect(store.resolveStartupFolder() == .notConfigured)
    }

    @Test("StartupFolderStore ignores active track updates for a different folder")
    func storeIgnoresTrackFromStaleFolder() throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let folderA = try TemporaryFolder.make()
        let folderB = try TemporaryFolder.make()
        defer {
            try? TemporaryFolder.remove(folderA)
            try? TemporaryFolder.remove(folderB)
        }

        let trackInA = folderA.appending(path: "01.wav")
        try TemporaryFolder.writeWaveFile(at: trackInA)

        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: StubStartupFolderBookmarkCodec())
        try store.saveStartupFolder(folderB)

        store.recordActiveStartupTrack(trackInA, in: folderA)
        #expect(store.lastPlayedTrackRelativePath == nil)
    }

    @Test("Startup folder loads paused at track 1 and remembers subsequent track across restarts")
    func startupFolderLoadsPausedAndRemembersLastTrack() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        try TemporaryFolder.writeWaveFile(at: root.appending(path: "01-first.wav"))
        try TemporaryFolder.writeWaveFile(at: root.appending(path: "sub/02-second.wav"))

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(root)

        let firstRunPlayers = RecordingPlayerFactory()
        let firstPlayer = makePlayer(store: store, players: firstRunPlayers)

        firstPlayer.send(.loadStartupFolder)
        await firstPlayer.waitForCurrentLoad()

        #expect(firstPlayer.contentViewState.currentTrackTitle == "01-first.wav")
        #expect(firstPlayer.contentViewState.playlistTrackPosition == "1 of 2")
        #expect(firstPlayer.contentViewState.isPlaying == false)
        #expect(firstRunPlayers.playCount == 0)

        // Select second track while paused; store should remember it.
        firstPlayer.send(.selectPlaylistTrack(index: 1))
        await firstPlayer.waitForCurrentLoad()
        #expect(firstPlayer.contentViewState.currentTrackTitle == "02-second.wav")
        #expect(store.lastPlayedTrackRelativePath == "sub/02-second.wav")

        // Simulate app restart with a fresh store + player backed by the same UserDefaults.
        let restartedStore = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        let secondRunPlayers = RecordingPlayerFactory()
        let secondPlayer = makePlayer(store: restartedStore, players: secondRunPlayers)

        secondPlayer.send(.loadStartupFolder)
        await secondPlayer.waitForCurrentLoad()

        #expect(secondPlayer.contentViewState.currentTrackTitle == "02-second.wav")
        #expect(secondPlayer.contentViewState.playlistTrackPosition == "2 of 2")
        #expect(secondPlayer.contentViewState.currentTime == 0)
        #expect(secondPlayer.contentViewState.isPlaying == false)
        #expect(secondRunPlayers.playCount == 0)
    }

    @Test("Opening an external file clears remembered startup track so next launch starts at track 1")
    func openingExternalFileResetsRememberedTrack() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        let externalFolder = try TemporaryFolder.make()
        defer {
            try? TemporaryFolder.remove(root)
            try? TemporaryFolder.remove(externalFolder)
        }

        try TemporaryFolder.writeWaveFile(at: root.appending(path: "01-first.wav"))
        try TemporaryFolder.writeWaveFile(at: root.appending(path: "02-second.wav"))
        let externalFile = externalFolder.appending(path: "outside.wav")
        try TemporaryFolder.writeWaveFile(at: externalFile)

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(root)

        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()

        player.send(.selectPlaylistTrack(index: 1))
        await player.waitForCurrentLoad()
        #expect(store.lastPlayedTrackRelativePath == "02-second.wav")

        // Load a single file outside the startup folder.
        player.send(.loadFile(url: externalFile, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)

        #expect(store.lastPlayedTrackRelativePath == nil)

        // Next launch should start back at track 1.
        let restartedPlayer = makePlayer(store: StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec))
        restartedPlayer.send(.loadStartupFolder)
        await restartedPlayer.waitForCurrentLoad()

        #expect(restartedPlayer.contentViewState.currentTrackTitle == "01-first.wav")
        #expect(restartedPlayer.contentViewState.playlistTrackPosition == "1 of 2")
        #expect(restartedPlayer.contentViewState.isPlaying == false)
    }

    @Test("Missing or corrupt remembered track falls back to track 1", arguments: [true, false])
    func invalidRememberedTrackFallsBackToFirstTrack(deleted: Bool) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let firstTrack = root.appending(path: "01-first.wav")
        let secondTrack = root.appending(path: "02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(root)
        store.recordActiveStartupTrack(secondTrack, in: root)

        if deleted {
            try FileManager.default.removeItem(at: secondTrack)
        } else {
            try Data().write(to: secondTrack)
        }

        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "01-first.wav")
        #expect(player.contentViewState.playlistTrackPosition == (deleted ? "1 of 1" : "1 of 2"))
        #expect(player.contentViewState.sampleRateBanner.style != .error)
        #expect(player.contentViewState.isPlaying == false)
    }

    @Test("Unavailable startup folder reports an error banner and leaves player empty")
    func unavailableStartupFolderShowsErrorBanner() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(root)

        codec.shouldFailResolve = true

        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.sampleRateBanner.style == .error)
        #expect(player.contentViewState.sampleRateBanner.helpText.contains("Startup folder"))
    }
}
