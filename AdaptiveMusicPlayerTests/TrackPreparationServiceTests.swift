import Testing
import Foundation
@preconcurrency import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("TrackPreparationService Tests")
@MainActor
struct TrackPreparationServiceTests {

    @Test("Remembered track lookup resolves the root once and stops at cancellation")
    func cancelRememberedTrackLookup() async throws {
        let root = URL(fileURLWithPath: "/tmp/Music", isDirectory: true)
        let tracks = (0..<1_000).map { root.appending(path: "\($0).wav") }
        let worker = Task.detached {
            var visited: [URL] = []
            do {
                _ = try FolderRelativePath.firstIndex(of: "999.wav", in: tracks, inside: root) { url in
                    visited.append(url)
                    if url == tracks[2] { withUnsafeCurrentTask { $0?.cancel() } }
                    return url.path
                }
                Issue.record("Expected cancellation during remembered track lookup")
            } catch is CancellationError {}
            return visited
        }
        #expect(try await worker.value == [root, tracks[0], tracks[1], tracks[2]])
    }

    @Test("Folder scanning runs off the main thread")
    func folderScanRunsOffMainThread() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let trackURL = rootFolder.appending(path: "album/track.wav")
        try TemporaryFolder.writeWaveFile(at: trackURL)

        let scanner = ThreadRecordingFolderScanner(tracks: [trackURL])
        let service = TrackPreparationService(folderScanner: scanner)

        let session = try await service.resolvePlaylist(for: .folder(rootFolder))

        #expect(scanner.wasCalled)
        #expect(scanner.wasCalledOnMainThread == false)
        #expect(session.trackCount == 1)
    }

    @Test("Audio data loading runs off the main thread")
    func loadAudioDataRunsOffMainThread() async throws {
        let recorder = LoadExecutionThreadRecorder()
        let service = TrackPreparationService(
            trackLoader: ThreadRecordingTrackLoader(recorder: recorder)
        )

        _ = try await service.loadAudioData(from: URL(fileURLWithPath: "/tmp/track.wav"))

        #expect(await recorder.didRunOnMainThread == false)
    }

    @Test("Dropped loose file classification runs off the main thread")
    func droppedLooseFileClassificationRunsOffMainThread() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let trackURL = rootFolder.appending(path: "loose.wav")
        try TemporaryFolder.writeWaveFile(at: trackURL)

        let classifier = ThreadRecordingAudioFileClassifier()
        let service = TrackPreparationService(audioFileClassifier: classifier)

        let session = try await service.resolvePlaylist(for: .droppedItems([trackURL]))

        #expect(classifier.wasCalled)
        #expect(classifier.wasCalledOnMainThread == false)
        #expect(session.trackCount == 1)
    }

    @Test("Cancelling a folder preparation cancels the in-flight folder scan")
    func cancellingFolderPreparationCancelsInFlightScan() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let scanner = CancellableFolderScanner(tracks: [rootFolder.appending(path: "album/track.wav")])
        let service = TrackPreparationService(folderScanner: scanner)

        let task = Task {
            try await service.resolvePlaylist(for: .folder(rootFolder))
        }

        await scanner.waitUntilStarted()
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(await scanner.didObserveCancellation())
    }

    @Test("Cancellation during loadAudioData surfaces as CancellationError, not PlaybackError")
    func loadCancellationSurfacesAsCancellationError() async throws {
        let trackLoader = GatedTrackLoader()
        let service = TrackPreparationService(trackLoader: trackLoader)

        let loadTask = Task {
            try await service.loadAudioData(from: URL(fileURLWithPath: "/tmp/cancelled.wav"))
        }
        await trackLoader.waitUntilBlocked()
        loadTask.cancel()
        await trackLoader.release()

        await #expect(throws: CancellationError.self) {
            try await loadTask.value
        }
    }

    @Test("Dropped items deduplicate overlapping folders, subfolders, and loose files")
    func droppedItemsDeduplicateOverlappingTracks() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let albumFolder = rootFolder.appending(path: "album")
        let discFolder = albumFolder.appending(path: "disc-1")
        let firstTrack = discFolder.appending(path: "01-first.wav")
        let secondTrack = discFolder.appending(path: "02-second.wav")
        let looseTrack = rootFolder.appending(path: "zz-loose.wav")

        try TemporaryFolder.writeWaveFile(at: firstTrack)
        try TemporaryFolder.writeWaveFile(at: secondTrack)
        try TemporaryFolder.writeWaveFile(at: looseTrack)

        let service = TrackPreparationService()

        // Drop parent folder, subfolder, duplicate folder, and files already inside the folder.
        let session = try await service.resolvePlaylist(
            for: .droppedItems([albumFolder, discFolder, albumFolder, firstTrack, looseTrack, looseTrack])
        )

        #expect(
            session.playlist.tracks.map(canonicalTestFileURL) ==
            [firstTrack, secondTrack, looseTrack].map(canonicalTestFileURL)
        )
        #expect(session.trackCount == 3)
    }

    @Test("Dropped non-file URLs are ignored")
    func droppedNonFileURLsAreIgnored() async throws {
        let rootFolder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(rootFolder) }

        let trackURL = rootFolder.appending(path: "track.wav")
        try TemporaryFolder.writeWaveFile(at: trackURL)
        let webURL = try #require(URL(string: "https://example.com/song.mp3"))

        let service = TrackPreparationService()

        // Mixed web + file URL keeps only the file URL.
        let session = try await service.resolvePlaylist(for: .droppedItems([webURL, trackURL]))
        #expect(session.playlist.tracks.map(canonicalTestFileURL) == [trackURL].map(canonicalTestFileURL))

        // Only web URLs yields a load failure.
        await #expect(throws: PlaybackError.self) {
            try await service.resolvePlaylist(for: .droppedItems([webURL]))
        }
    }

    @Test("Playlist title loading runs off main thread, normalizes blank titles, and streams incrementally")
    func loadDisplayTitlesStreamsOffMainThreadAndNormalizes() async throws {
        let fastURL = URL(fileURLWithPath: "/tmp/01-fast.wav")
        let slowURL = URL(fileURLWithPath: "/tmp/02-slow.wav")
        let blankURL = URL(fileURLWithPath: "/tmp/03-blank.wav")

        let titleReader = GatedAudioTitleReader(titlesByURL: [
            fastURL: "  Fast Track  ",
            slowURL: "Slow Track",
            blankURL: "   "
        ])
        let service = TrackPreparationService(titleReader: titleReader)

        var received: [ResolvedTrackTitle] = []
        let stream = service.loadDisplayTitles(for: [slowURL, fastURL, blankURL])
        var iterator = stream.makeAsyncIterator()

        // Release fast and blank while slow stays blocked; both must arrive immediately.
        await titleReader.waitUntilStarted(for: fastURL)
        await titleReader.waitUntilStarted(for: blankURL)
        await titleReader.waitUntilStarted(for: slowURL)

        await titleReader.release(fastURL)
        await titleReader.release(blankURL)

        let firstTwo = [await iterator.next(), await iterator.next()].compactMap { $0 }
        received.append(contentsOf: firstTwo)

        #expect(Set(firstTwo) == Set([
            ResolvedTrackTitle(url: fastURL, title: "Fast Track"),
            ResolvedTrackTitle(url: blankURL, title: "03-blank.wav")
        ]))

        // Now release slow track.
        await titleReader.release(slowURL)
        if let third = await iterator.next() {
            received.append(third)
        }
        #expect(await iterator.next() == nil)
        #expect(received.count == 3)
        #expect(received.last == ResolvedTrackTitle(url: slowURL, title: "Slow Track"))
        #expect(await titleReader.didRunAnyReadOnMainThread() == false)
    }

    @Test("Cancelling playlist title stream cancels underlying title reads")
    func cancellingLoadDisplayTitlesCancelsWorker() async throws {
        let trackURL = URL(fileURLWithPath: "/tmp/01-blocked.wav")
        let titleReader = CancellableAudioTitleReader()
        let service = TrackPreparationService(titleReader: titleReader)

        let consumer = Task {
            var count = 0
            for await _ in service.loadDisplayTitles(for: [trackURL]) {
                count += 1
            }
            return count
        }

        await titleReader.waitUntilStarted()
        consumer.cancel()

        let yieldedCount = await consumer.value
        #expect(yieldedCount == 0)
        await titleReader.waitUntilCancelled()
        #expect(await titleReader.didObserveCancellation())
    }
}

private final class ThreadRecordingFolderScanner: AudioPlaylistFolderScanning, @unchecked Sendable {
    private let tracks: [URL]
    private let lock = NSLock()
    private(set) var wasCalled = false
    private(set) var wasCalledOnMainThread = false

    init(tracks: [URL]) {
        self.tracks = tracks
    }

    func scan(folderURL: URL) async throws -> [URL] {
        recordCallingThread()
        return tracks
    }

    private func recordCallingThread() {
        lock.lock()
        wasCalled = true
        wasCalledOnMainThread = Thread.isMainThread
        lock.unlock()
    }
}

private final class ThreadRecordingAudioFileClassifier: PlayableAudioFileClassifying, @unchecked Sendable {
    private let inner = UTTypeAudioFileClassifier()
    private let lock = NSLock()
    private(set) var wasCalled = false
    private(set) var wasCalledOnMainThread = false

    func isPlayableFile(at url: URL) -> Bool {
        lock.lock()
        wasCalled = true
        wasCalledOnMainThread = Thread.isMainThread
        lock.unlock()
        return inner.isPlayableFile(at: url)
    }
}

private actor CancellableFolderScanner: AudioPlaylistFolderScanning {
    private let tracks: [URL]
    private var started = false
    private var observedCancellation = false

    init(tracks: [URL]) {
        self.tracks = tracks
    }

    func scan(folderURL: URL) async throws -> [URL] {
        started = true

        do {
            try await Task.sleep(for: .seconds(5))
            return tracks
        } catch is CancellationError {
            observedCancellation = true
            throw CancellationError()
        }
    }

    func waitUntilStarted() async {
        while !started {
            await Task.yield()
        }
    }

    func didObserveCancellation() -> Bool {
        observedCancellation
    }
}

private actor LoadExecutionThreadRecorder {
    private var recordedValue: Bool?

    var didRunOnMainThread: Bool? {
        recordedValue
    }

    func record(_ didRunOnMainThread: Bool) {
        recordedValue = didRunOnMainThread
    }
}

private struct ThreadRecordingTrackLoader: AudioTrackLoading {
    let recorder: LoadExecutionThreadRecorder

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        await recorder.record(currentThreadIsMain())
        let probePlayer = try AVAudioPlayer(data: WaveData.make(), fileTypeHint: "wav")
        return LoadedAudioData(
            data: WaveData.make(),
            fileName: url.lastPathComponent,
            fileExtension: "wav",
            displayTitle: url.lastPathComponent,
            sampleRate: probePlayer.format.sampleRate,
            duration: probePlayer.duration
        )
    }

    private func currentThreadIsMain() -> Bool {
        Thread.isMainThread
    }
}

private actor GatedTrackLoader: AudioTrackLoading {
    private var continuation: CheckedContinuation<Void, Never>?
    private var blockedWaiters: [CheckedContinuation<Void, Never>] = []

    func loadAudioData(from url: URL) async throws -> LoadedAudioData {
        await withCheckedContinuation {
            continuation = $0
            blockedWaiters.forEach { $0.resume() }
            blockedWaiters.removeAll()
        }
        // Metadata readers may return a fallback title even when cancelled.
        return LoadedAudioData(
            data: Data(),
            fileName: url.lastPathComponent,
            fileExtension: "wav",
            displayTitle: url.lastPathComponent,
            sampleRate: 44_100,
            duration: 1
        )
    }

    func waitUntilBlocked() async {
        guard continuation == nil else { return }
        await withCheckedContinuation { blockedWaiters.append($0) }
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

private actor GatedAudioTitleReader: AudioTitleReading {
    private let titlesByURL: [URL: String]
    private var startedURLs: Set<URL> = []
    private var startedWaiters: [URL: [CheckedContinuation<Void, Never>]] = [:]
    private var pendingGates: [URL: CheckedContinuation<Void, Never>] = [:]
    private var releasedURLs: Set<URL> = []
    private var sawMainThread = false

    init(titlesByURL: [URL: String]) {
        self.titlesByURL = titlesByURL
    }

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        if Self.currentThreadIsMain() {
            sawMainThread = true
        }
        startedURLs.insert(url)
        if let waiters = startedWaiters.removeValue(forKey: url) {
            waiters.forEach { $0.resume() }
        }

        if !releasedURLs.contains(url) {
            await withCheckedContinuation { continuation in
                pendingGates[url] = continuation
            }
        }

        return titlesByURL[url] ?? fallbackFileName
    }

    func waitUntilStarted(for url: URL) async {
        if startedURLs.contains(url) { return }
        await withCheckedContinuation { continuation in
            startedWaiters[url, default: []].append(continuation)
        }
    }

    func release(_ url: URL) {
        releasedURLs.insert(url)
        pendingGates.removeValue(forKey: url)?.resume()
    }

    func didRunAnyReadOnMainThread() -> Bool {
        sawMainThread
    }

    private nonisolated static func currentThreadIsMain() -> Bool {
        Thread.isMainThread
    }
}

private actor CancellableAudioTitleReader: AudioTitleReading {
    private var started = false
    private var observedCancellation = false
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []

    func readDisplayTitle(from url: URL, fallbackFileName: String) async -> String {
        started = true
        do {
            try await Task.sleep(for: .seconds(5))
        } catch is CancellationError {
            observedCancellation = true
            cancellationWaiters.forEach { $0.resume() }
            cancellationWaiters.removeAll()
        } catch {}
        return fallbackFileName
    }

    func waitUntilStarted() async {
        while !started {
            await Task.yield()
        }
    }

    func waitUntilCancelled() async {
        guard !observedCancellation else { return }
        await withCheckedContinuation { cancellationWaiters.append($0) }
    }

    func didObserveCancellation() -> Bool {
        observedCancellation
    }
}
