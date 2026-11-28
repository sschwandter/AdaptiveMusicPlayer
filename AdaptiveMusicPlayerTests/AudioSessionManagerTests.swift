import Testing
import AVFoundation
@testable import AdaptiveMusicPlayerCore
@testable import AdaptiveMusicPlayer

@Suite("AudioSessionManager Tests")
@MainActor
struct AudioSessionManagerTests {

    @Test("Metadata title becomes the display title when available")
    func metadataTitleBecomesDisplayTitle() async throws {
        let manager = AudioSessionManager(
            fileLoader: StubAudioFileLoader(fileName: "track.mp3", fileExtension: "mp3"),
            titleReader: StubAudioTitleReader(title: "Tagged Track")
        )

        let audioData = try await manager.loadAudioData(from: URL(fileURLWithPath: "/tmp/track.mp3"))

        #expect(audioData.fileName == "track.mp3")
        #expect(audioData.displayTitle == "Tagged Track")
        #expect(audioData.fileExtension == "mp3")
    }

    @Test("Missing metadata title falls back to file name")
    func missingMetadataTitleFallsBackToFileName() async throws {
        let manager = AudioSessionManager(
            fileLoader: StubAudioFileLoader(fileName: "track.mp3", fileExtension: "mp3"),
            titleReader: StubAudioTitleReader(title: nil)
        )

        let audioData = try await manager.loadAudioData(from: URL(fileURLWithPath: "/tmp/track.mp3"))

        #expect(audioData.displayTitle == "track.mp3")
    }

    @Test("Blank metadata title falls back to file name")
    func blankMetadataTitleFallsBackToFileName() async throws {
        let manager = AudioSessionManager(
            fileLoader: StubAudioFileLoader(fileName: "track.mp3", fileExtension: "mp3"),
            titleReader: StubAudioTitleReader(title: "   ")
        )

        let audioData = try await manager.loadAudioData(from: URL(fileURLWithPath: "/tmp/track.mp3"))

        #expect(audioData.displayTitle == "track.mp3")
    }

    @Test("On-disk audio files probe native sample rate and duration from file headers")
    func onDiskAudioFileProbesSampleRateAndDuration() async throws {
        let folder = try TemporaryFolder.make()
        defer { try? TemporaryFolder.remove(folder) }

        let fileURL = folder.appending(path: "header-probe.wav")
        try TemporaryFolder.writeFile(at: fileURL, contents: WaveData.make(frameCount: 44_100))

        let manager = AudioSessionManager(titleReader: StubAudioTitleReader(title: nil))
        let audioData = try await manager.loadAudioData(from: fileURL)

        #expect(audioData.sampleRate == 44_100)
        #expect(abs(audioData.duration - 1.0) < 0.001)
        #expect(audioData.displayTitle == "header-probe.wav")
    }
}
