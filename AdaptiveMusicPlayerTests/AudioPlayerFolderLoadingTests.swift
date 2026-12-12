import Testing
import Foundation
import Observation
import os
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioPlayer Folder Loading Tests", .serialized)
@MainActor
struct AudioPlayerFolderLoadingTests {

    @Test("Navigation reuses metadata but reopening the same URLs refreshes it",
          arguments: [false, true])
    func refreshOnReopen(drop: Bool) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let files = (1...3).map { folder.appending(path: "\($0).wav") }
        for file in files { try TemporaryFolder.writeWaveFile(at: file) }
        let reader = RevisionTitleReader()
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: StubAudioPlayer.make),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100),
            titleReader: reader
        )
        let open: PlaybackCommand = drop ? .loadDroppedItems(urls: files) : .loadFolder(url: folder, importerDismissalDelay: .zero)
        func apply(_ command: PlaybackCommand) async {
            player.send(command)
            await player.waitForCurrentLoad()
            await player.waitForPlaylistTitleLoading()
        }
        await apply(open)
        #expect(player.contentViewState.playlist.tracks.last?.title == "Before")
        await reader.update()
        await apply(.navigatePlaylist(next: true))
        #expect(player.contentViewState.playlist.tracks.last?.title == "Before")
        #expect(await reader.reads == 2)
        await apply(open)
        #expect(player.contentViewState.playlist.tracks.last?.title == "After")
        #expect(player.contentViewState.currentTrackTitle == "1.wav")
        #expect(await reader.reads == 4)
    }

    @Test("An old title read cannot win after reopening the same folder")
    func staleTitleOnReopen() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        for name in ["1.wav", "2.wav"] { try TemporaryFolder.writeWaveFile(at: folder.appending(path: name)) }
        let reader = RevisionTitleReader(holdFirst: true)
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: StubAudioPlayer.make),
            progressTracker: RecordingPlaybackProgressTracker(),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: StubTrackLoader(sampleRate: 44_100),
            titleReader: reader
        )
        player.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        try await waitUntil { reader.pending.withLock { $0 != nil } }
        await reader.update()
        player.send(.loadFolder(url: folder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        reader.pending.withLock { $0?.resume() }
        await player.waitForPlaylistTitleLoading()
        try await waitUntil { reader.cancelled.withLock { $0 } }
        #expect(player.contentViewState.playlist.tracks.last?.title == "After")
    }

    @Test("Imports start at the first readable track and retain the original playlist",
          arguments: [false, true], [1, 2])
    func damagedLeadingFiles(drop: Bool, damaged: Int) async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let files = (0...damaged).map { folder.appending(path: "\($0).wav") }
        for file in files.dropLast() { try TemporaryFolder.writeFile(at: file) }
        let good = try #require(files.last)
        try TemporaryFolder.writeWaveFile(at: good)
        let players = RecordingPlayerFactory()
        let store = PlaybackStateStore()
        let controller = PlaybackController(
            stateStore: store,
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer),
            progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { nil }
        )
        controller.send(drop ? .loadDroppedItems(urls: files) : .loadFolder(url: folder, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        await controller.waitForPlaylistTitleLoading()
        #expect(store.currentFileName == good.lastPathComponent)
        #expect(store.activePlaylist?.currentIndex == damaged)
        #expect(store.activePlaylist?.trackCount == files.count)
        #expect(store.isPlaying)
        #expect(!store.hasError)
        #expect(players.playCount == 1)
    }

    @Test("An unreadable folder leaves the previous player installed and ready")
    func allCandidatesFail() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }
        let old = folder.appending(path: "old.wav")
        try TemporaryFolder.writeWaveFile(at: old)
        let album = folder.appending(path: "album")
        for name in ["1.wav", "2.wav"] { try TemporaryFolder.writeFile(at: album.appending(path: name)) }
        let store = PlaybackStateStore()
        let players = RecordingPlayerFactory()
        let engine = AudioPlaybackEngine(sampleRateManager: StubSampleRateManager(), makePlayer: players.makePlayer)
        let controller = PlaybackController(
            stateStore: store, engine: engine, progressTracker: RecordingPlaybackProgressTracker(),
            fetchHardwareInfo: { nil }
        )
        controller.send(.loadFile(url: old, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        controller.send(.loadFolder(url: album, importerDismissalDelay: .zero))
        await controller.waitForCurrentActivity()
        #expect(store.errorMessage?.contains("None of the 2 tracks") == true)
        #expect(store.currentTrackURL == old)
        #expect(engine.currentAudioInfo?.fileName == "old.wav")
        #expect(!store.isPlaying)
        #expect(store.currentTime == 0)
        #expect(players.playCount == 1)
    }

    @Test("Loading a folder builds a playable playlist from discovered files and auto-starts")
    func loadFolderBuildsPlaylist() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let fileURL = rootFolder.appending(path: "album/track.wav")
        try TemporaryFolder.writeWaveFile(at: fileURL)

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "track.wav")
        #expect(player.contentViewState.playlistTrackPosition == "1 of 1")
        #expect(player.contentViewState.hasLoadedFile == true)
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.isPlaying == true)
        player.send(.stop)
    }

    @Test("Moving to the next playlist track starts playback automatically")
    func nextTrackAutoplays() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        try TemporaryFolder.writeWaveFile(at: rootFolder.appending(path: "album/01-first.wav"))
        try TemporaryFolder.writeWaveFile(at: rootFolder.appending(path: "album/02-second.wav"))

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        player.send(.stop)
        #expect(player.contentViewState.isPlaying == false)

        player.send(.navigatePlaylist(next: true))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "02-second.wav")
        #expect(player.contentViewState.playlistTrackPosition == "2 of 2")
        #expect(player.contentViewState.isPlaying == true)
        #expect(player.contentViewState.hasLoadedFile == true)
        player.send(.stop)
    }

    @Test("Dropped file and folder combine into one deduplicated sorted playlist that replaces the old one and autoplays")
    func droppedItemsBuildCombinedSortedPlaylistAndAutoplay() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let looseFile = rootFolder.appending(path: "zz-loose.wav")
        try TemporaryFolder.writeWaveFile(at: looseFile)
        let album = rootFolder.appending(path: "album")
        let firstInAlbum = album.appending(path: "01-first.wav")
        try TemporaryFolder.writeWaveFile(at: firstInAlbum)
        try TemporaryFolder.writeWaveFile(at: album.appending(path: "02-second.wav"))
        let notes = rootFolder.appending(path: "notes.txt")
        try Data("not audio".utf8).write(to: notes)

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        // Existing single-track playlist that the drop must replace.
        player.send(.loadFile(url: looseFile, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()
        #expect(player.contentViewState.playlistTrackPosition == "1 of 1")

        // Include `firstInAlbum` alongside `album` to confirm deduplication keeps unique ForEach IDs.
        player.send(.loadDroppedItems(urls: [looseFile, album, firstInAlbum, notes]))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.playlist.tracks.map(\.title)
            == ["01-first.wav", "02-second.wav", "zz-loose.wav"])
        #expect(Set(player.contentViewState.playlist.tracks.map(\.id)).count == 3)
        #expect(player.contentViewState.playlistTrackPosition == "1 of 3")
        #expect(player.contentViewState.currentTrackTitle == "01-first.wav")
        #expect(player.contentViewState.isPlaying == true)
    }

    @Test("Dropping only non-audio files shows an error instead of loading")
    func droppedNonAudioItemsShowError() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let notes = rootFolder.appending(path: "notes.txt")
        try Data("not audio".utf8).write(to: notes)

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager()),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.loadDroppedItems(urls: [notes]))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.currentTrackTitle == nil)
    }

    @Test("Loading an empty folder stops loading and shows an error")
    func loadEmptyFolderShowsErrorWithoutSpinner() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        try FileManager.default.createDirectory(
            at: rootFolder.appending(path: "empty-album"),
            withIntermediateDirectories: true
        )

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(sampleRateManager: StubSampleRateManager()),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.hasLoadedFile == false)
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.currentTrackTitle == nil)
    }

    @Test("Selecting a playlist track updates the current track")
    func selectPlaylistTrackMovesToChosenEntry() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let firstURL = rootFolder.appending(path: "album/01-first.wav")
        let secondURL = rootFolder.appending(path: "album/02-second.wav")
        try TemporaryFolder.writeWaveFile(at: firstURL)
        try TemporaryFolder.writeWaveFile(at: secondURL)

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstURL: LoadedAudioData(
                    data: WaveData.make(),
                    fileName: "01-first.wav",
                    fileExtension: "wav",
                    displayTitle: "Opening Track",
                    sampleRate: 44_100,
                    duration: 1
                ),
                secondURL: LoadedAudioData(
                    data: WaveData.make(),
                    fileName: "02-second.wav",
                    fileExtension: "wav",
                    displayTitle: "Finale",
                    sampleRate: 44_100,
                    duration: 1
                )
            ])
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.playlist.tracks.first?.title == "Opening Track")
        #expect(player.contentViewState.playlist.tracks.last?.title == "02-second.wav")

        player.send(.selectPlaylistTrack(index: 1))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "Finale")
        #expect(player.contentViewState.playlistTrackPosition == "2 of 2")
        #expect(player.contentViewState.playlist.tracks.count == 2)
        #expect(player.contentViewState.playlist.tracks.last?.isCurrent == true)
        #expect(player.contentViewState.playlist.tracks.last?.title == "Finale")
        #expect(player.contentViewState.isPlaying == true)
        player.send(.stop)
    }

    @Test("Cancelling a folder scan does not leave stale loading UI")
    func cancellingFolderScanClearsLoadingState() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let replacementURL = rootFolder.appending(path: "replacement.wav")
        try TemporaryFolder.writeWaveFile(at: replacementURL)

        let delayedTrack = rootFolder.appending(path: "album/delayed.wav")
        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            folderScanner: DelayedFolderScanner(delay: 0.15, tracks: [delayedTrack])
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        player.send(.loadFile(url: replacementURL, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(player.contentViewState.currentTrackTitle == "replacement.wav")
        #expect(player.contentViewState.isLoading == false)
        #expect(player.contentViewState.hasLoadedFile == true)
        #expect(player.contentViewState.isPlaying == true)
        #expect(player.contentViewState.sampleRateBanner.title == "Ready" || player.contentViewState.sampleRateBanner.title == "Matched")
        player.send(.stop)
    }

    @Test("Loading a folder invalidates observation for playlist UI state")
    func loadFolderTriggersObservationUpdates() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        try TemporaryFolder.writeWaveFile(at: rootFolder.appending(path: "album/track.wav"))

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider()
        )

        let didObserveChange = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.contentViewState
            _ = player.contentViewState.playlistTrackPosition
            _ = player.contentViewState.playlist.tracks
        } onChange: {
            didObserveChange.withLock { $0 = true }
        }

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        #expect(didObserveChange.withLock { $0 })
        #expect(player.contentViewState.playlistTrackPosition == "1 of 1")
        #expect(player.contentViewState.playlist.tracks.count == 1)
    }

    @Test("Playlist track titles load asynchronously after folder load and update incrementally as each arrives")
    func playlistTrackTitlesLoadAsynchronouslyAndUpdateIncrementally() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let firstURL = rootFolder.appending(path: "album/01-first.wav")
        let secondURL = rootFolder.appending(path: "album/02-second.wav")
        let thirdURL = rootFolder.appending(path: "album/03-third.wav")
        try TemporaryFolder.writeWaveFile(at: firstURL)
        try TemporaryFolder.writeWaveFile(at: secondURL)
        try TemporaryFolder.writeWaveFile(at: thirdURL)

        let titleReader = ControllablePlaylistTitleReader(titlesByURL: [
            secondURL: "Second Movement",
            thirdURL: "Grand Finale"
        ])

        let player = AudioPlayer(
            engine: AudioPlaybackEngine(
                sampleRateManager: StubSampleRateManager(),
                makePlayer: StubAudioPlayer.make
            ),
            hardwareObserver: StubAudioHardwareObserver(),
            hardwareInfoProvider: StubAudioHardwareInfoProvider(),
            trackLoader: RoutingStubTrackLoader(dataByURL: [
                firstURL: LoadedAudioData(
                    data: WaveData.make(),
                    fileName: "01-first.wav",
                    fileExtension: "wav",
                    displayTitle: "Overture",
                    sampleRate: 44_100,
                    duration: 1
                )
            ]),
            titleReader: titleReader
        )

        player.send(.loadFolder(url: rootFolder, importerDismissalDelay: .zero))
        await player.waitForCurrentLoad()

        // First track is committed and playing immediately while remaining titles are still loading.
        #expect(player.contentViewState.isPlaying == true)
        #expect(player.contentViewState.playlist.tracks.map(\.title)
            == ["Overture", "02-second.wav", "03-third.wav"])

        await titleReader.waitUntilStarted(for: secondURL)
        await titleReader.waitUntilStarted(for: thirdURL)

        let didObserveSecondTitle = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = player.contentViewState.playlist.tracks
        } onChange: {
            didObserveSecondTitle.withLock { $0 = true }
        }

        // Release only track 2: playlist updates immediately while track 3 still shows filename.
        await titleReader.release(secondURL)
        try await waitUntil {
            player.contentViewState.playlist.tracks.map(\.title)
                == ["Overture", "Second Movement", "03-third.wav"]
        }
        #expect(didObserveSecondTitle.withLock { $0 })

        // Release track 3: playlist updates with the final title.
        await titleReader.release(thirdURL)
        await player.waitForPlaylistTitleLoading()

        #expect(player.contentViewState.playlist.tracks.map(\.title)
            == ["Overture", "Second Movement", "Grand Finale"])
        player.send(.stop)
    }
}

private actor RevisionTitleReader: AudioTitleReading {
    private var title = "Before"
    private(set) var reads = 0
    private let holdFirst: Bool
    nonisolated let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, Never>?>(initialState: nil)
    nonisolated let cancelled = OSAllocatedUnfairLock(initialState: false)

    init(holdFirst: Bool = false) { self.holdFirst = holdFirst }

    func update() { title = "After" }

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        reads += 1
        let result = title
        if holdFirst && reads == 1 {
            await withCheckedContinuation { continuation in pending.withLock { $0 = continuation } }
            cancelled.withLock { $0 = Task.isCancelled }
        }
        return result
    }
}

private actor ControllablePlaylistTitleReader: AudioTitleReading {
    private let titlesByURL: [URL: String]
    private var startedURLs: Set<URL> = []
    private var startedWaiters: [URL: [CheckedContinuation<Void, Never>]] = [:]
    private var pendingGates: [URL: CheckedContinuation<Void, Never>] = [:]
    private var releasedURLs: Set<URL> = []

    init(titlesByURL: [URL: String]) {
        self.titlesByURL = Dictionary(
            uniqueKeysWithValues: titlesByURL.map { (canonicalTestFileURL($0.key), $0.value) }
        )
    }

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        let canonical = canonicalTestFileURL(url)
        startedURLs.insert(canonical)
        if let waiters = startedWaiters.removeValue(forKey: canonical) {
            waiters.forEach { $0.resume() }
        }

        if !releasedURLs.contains(canonical) {
            await withCheckedContinuation { continuation in
                pendingGates[canonical] = continuation
            }
        }

        return titlesByURL[canonical] ?? fallbackFileName
    }

    func waitUntilStarted(for url: URL) async {
        let canonical = canonicalTestFileURL(url)
        if startedURLs.contains(canonical) { return }
        await withCheckedContinuation { continuation in
            startedWaiters[canonical, default: []].append(continuation)
        }
    }

    func release(_ url: URL) {
        let canonical = canonicalTestFileURL(url)
        releasedURLs.insert(canonical)
        pendingGates.removeValue(forKey: canonical)?.resume()
    }
}
