import Testing
import os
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

private struct HeldBookmarkCodec: StartupFolderBookmarkCoding {
    let entered = OSAllocatedUnfairLock(initialState: false)
    let release = DispatchSemaphore(value: 0)

    func createBookmark(for url: URL) throws -> Data { Data(url.path.utf8) }

    func resolveBookmark(_ data: Data) throws -> ResolvedStartupBookmark {
        guard !Thread.isMainThread else { throw StubBookmarkError() }
        entered.withLock { $0 = true }
        guard release.wait(timeout: .now() + 5) == .success else { throw StubBookmarkError() }
        return ResolvedStartupBookmark(url: URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), isStale: true)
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
    func storeSaveResolveAndClear() async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)

        #expect(store.hasConfiguredFolder == false)
        #expect(await store.resolveStartupFolder() == .notConfigured)

        try store.saveStartupFolder(root)
        #expect(store.hasConfiguredFolder == true)
        #expect(store.folderName == root.lastPathComponent)
        #expect(codec.createCount == 1)

        codec.isStaleOnResolve = true
        let resolved = await store.resolveStartupFolder()
        #expect(resolved == .resolved(folderURL: URL(fileURLWithPath: root.path), preferredTrackRelativePath: nil))
        #expect(codec.createCount == 2)

        store.clearStartupFolder()
        #expect(store.hasConfiguredFolder == false)
        #expect(await store.resolveStartupFolder() == .notConfigured)
    }

    @Test("StartupFolderStore ignores active track updates for a different folder")
    func storeIgnoresTrackFromStaleFolder() async throws {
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
        try store.saveStartupFolder(folderA)
        let memory = await store.prepareTrackMemory(for: trackInA, in: folderA)
        try store.saveStartupFolder(folderB)
        store.commitTrackMemory(memory)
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

    @Test("Opening or dropping the configured folder keeps tracking selections", arguments: [false, true])
    func reopenConfiguredFolder(drop: Bool) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }
        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }
        let folder = root.appending(path: "Music")
        try TemporaryFolder.writeWaveFile(at: folder.appending(path: "01.wav"))
        try TemporaryFolder.writeWaveFile(at: folder.appending(path: "02.wav"))
        let alias = root.appending(path: "Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let codec = StubStartupFolderBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(alias)
        let player = makePlayer(store: store)
        player.send(drop ? .loadDroppedItems(urls: [folder]) : .loadFolder(url: folder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(store.lastPlayedTrackRelativePath == "01.wav")
        player.send(.selectPlaylistTrack(index: 1))
        await player.waitForCurrentLoad()
        #expect(store.lastPlayedTrackRelativePath == "02.wav")
        player.send(.stop)
        let restarted = makePlayer(store: StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec))
        restarted.send(.loadStartupFolder)
        await restarted.waitForCurrentLoad()
        #expect(restarted.contentViewState.currentTrackTitle == "02.wav")
        #expect(!restarted.contentViewState.isPlaying)
    }

    @Test("Unrelated folders and mixed drops detach track memory", arguments: [false, true])
    func unrelatedFolderOrMixedDrop(mixed: Bool) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }
        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }
        let folder = root.appending(path: "Music")
        let other = root.appending(path: "Other")
        let external = other.appending(path: "outside.wav")
        try TemporaryFolder.writeWaveFile(at: folder.appending(path: "01.wav"))
        try TemporaryFolder.writeWaveFile(at: external)
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: StubStartupFolderBookmarkCodec())
        try store.saveStartupFolder(folder)
        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()
        #expect(store.lastPlayedTrackRelativePath == "01.wav")
        player.send(mixed ? .loadDroppedItems(urls: [folder, external]) : .loadFolder(url: other, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(store.lastPlayedTrackRelativePath == nil)
        if mixed {
            player.send(.selectPlaylistTrack(index: 1))
            await player.waitForCurrentLoad()
            #expect(store.lastPlayedTrackRelativePath == nil)
        }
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

    @Test("Missing or corrupt remembered track falls back to track 1", arguments: [true, false], [2, 3])
    func invalidRememberedTrackFallsBackToFirstTrack(deleted: Bool, position: Int) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }

        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }

        let firstTrack = root.appending(path: "01-first.wav")
        let secondTrack = root.appending(path: "02-second.wav")
        let thirdTrack = root.appending(path: "03-third.wav")
        for track in [firstTrack, secondTrack, thirdTrack] {
            try TemporaryFolder.writeWaveFile(at: track)
        }
        let remembered = position == 2 ? secondTrack : thirdTrack
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: StubStartupFolderBookmarkCodec())
        try store.saveStartupFolder(root)
        store.commitTrackMemory(await store.prepareTrackMemory(for: remembered, in: root))

        if deleted {
            try FileManager.default.removeItem(at: remembered)
        } else {
            try Data().write(to: remembered)
        }

        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "01-first.wav")
        #expect(player.contentViewState.playlistTrackPosition == (deleted ? "1 of 2" : "1 of 3"))
        #expect(player.contentViewState.sampleRateBanner.style != .error)
        #expect(player.contentViewState.isPlaying == false)
    }

    @Test("A corrupt remembered track skips earlier broken tracks and reports an exhausted playlist",
          arguments: [false, true])
    func multipleCorruptTracks(allCorrupt: Bool) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }
        let root = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(root) }
        let second = root.appending(path: "02.wav")
        let third = root.appending(path: "03.wav")
        try TemporaryFolder.writeFile(at: root.appending(path: "01.wav"))
        try TemporaryFolder.writeFile(at: second)
        if allCorrupt {
            try TemporaryFolder.writeFile(at: third)
        } else {
            try TemporaryFolder.writeWaveFile(at: third)
        }
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: StubStartupFolderBookmarkCodec())
        try store.saveStartupFolder(root)
        store.commitTrackMemory(await store.prepareTrackMemory(for: second, in: root))
        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        await player.waitForCurrentLoad()
        #expect(!player.contentViewState.isPlaying)
        if allCorrupt {
            #expect(player.contentViewState.sampleRateBanner.helpText.contains("None of the 3 tracks"))
            #expect(store.lastPlayedTrackRelativePath == "02.wav")
        } else {
            #expect(player.contentViewState.currentTrackTitle == "03.wav")
            #expect(store.lastPlayedTrackRelativePath == "03.wav")
        }
    }

    enum Replacement: CaseIterable { case stop, file, clear, change }

    @Test("Late bookmark results cannot overwrite a newer request or setting", arguments: Replacement.allCases)
    func supersededBookmark(_ replacement: Replacement) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }
        let root = try TemporaryFolder.make()
        let other = try TemporaryFolder.make()
        defer {
            try? TemporaryFolder.remove(root)
            try? TemporaryFolder.remove(other)
        }
        let external = other.appending(path: "external.wav")
        try TemporaryFolder.writeWaveFile(at: root.appending(path: "startup.wav"))
        try TemporaryFolder.writeWaveFile(at: external)
        let codec = HeldBookmarkCodec()
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        try store.saveStartupFolder(root)
        let player = makePlayer(store: store)
        player.send(.loadStartupFolder)
        try await waitUntil { codec.entered.withLock { $0 } }
        let completion = Task.immediate { @MainActor in await player.waitForCurrentLoad() }
        switch replacement {
        case .stop: player.send(.stop)
        case .file: player.send(.loadFile(url: external, importerDismissalDelay: .zero))
        case .clear: store.clearStartupFolder()
        case .change: try store.saveStartupFolder(other)
        }
        codec.release.signal()
        await completion.value
        #expect(player.contentViewState.hasLoadedFile == (replacement == .file))
        if replacement == .file { #expect(player.contentViewState.currentTrackTitle == "external.wav") }
        let expected = replacement == .clear ? nil : (replacement == .change ? other : root)
        #expect(store.folderDisplayPath == expected?.standardizedFileURL.path)
        let reopened = StartupFolderStore(userDefaults: defaults, bookmarkCodec: StubStartupFolderBookmarkCodec())
        if let expected {
            #expect(await reopened.resolveStartupFolder() == .resolved(
                folderURL: URL(fileURLWithPath: expected.path), preferredTrackRelativePath: nil
            ))
        } else {
            #expect(await reopened.resolveStartupFolder() == .notConfigured)
        }
    }

    @Test("Unavailable Load Now preserves existing activity and cancellation controls",
          arguments: [LoadingPresentationState.scanningFolder, .loadingTrack, .startingPlayback])
    func unavailableDuringActivity(_ activity: LoadingPresentationState) async throws {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { cleanupDefaults(suiteName: suiteName) }
        let codec = StubStartupFolderBookmarkCodec()
        codec.shouldFailResolve = true
        let store = StartupFolderStore(userDefaults: defaults, bookmarkCodec: codec)
        let folder = URL(fileURLWithPath: "/tmp/music")
        try store.saveStartupFolder(folder)
        let state = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        var pending: CheckedContinuation<AudioDeviceInfo?, Never>?
        let controller = PlaybackController(
            stateStore: state,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            trackPreparer: TrackPreparationService(trackLoader: StubTrackLoader(sampleRate: 44_100)),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: {
                guard state.isStartingPlayback else { return nil }
                return await withCheckedContinuation { pending = $0 }
            },
            startupFolderStore: store
        )
        let track = folder.appending(path: "track.wav")
        switch activity {
        case .scanningFolder:
            controller.send(.loadFolder(url: folder, importerDismissalDelay: .seconds(10)))
        case .loadingTrack:
            controller.send(.loadFile(url: track, importerDismissalDelay: .seconds(10)))
        case .startingPlayback:
            controller.send(.loadFile(url: track, importerDismissalDelay: .zero))
            try await waitUntil { pending != nil }
        case .idle: return
        }
        controller.send(.loadStartupFolder)
        try await waitUntil { state.hasError }
        #expect(state.sessionState.activity == activity)
        #expect(state.commandCapabilities.canStopPlayback)
        if activity == .startingPlayback {
            #expect(state.commandCapabilities.toggleAction == .cancelStart)
            controller.send(.togglePlayPause)
        } else {
            controller.send(.stop)
        }
        pending?.resume(returning: nil)
        await controller.waitForCurrentActivity()
        #expect(state.sessionState.activity == .idle)
        #expect(!state.isPlaying)
        #expect(players.playCount == 0)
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
