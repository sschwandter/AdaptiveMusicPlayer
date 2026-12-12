// Run via tools/probe_audio_reads.py. Every destructive case uses a private
// copy in a new directory, never the source file passed by the caller.
import AVFoundation
import Darwin
import Foundation

func peakMiB() -> Double {
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    return Double(usage.ru_maxrss) / 1_048_576
}

func backing(_ data: Data, file: URL) -> String {
    data.withUnsafeBytes { bytes in
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let count = proc_regionfilename(getpid(), UInt64(UInt(bitPattern: bytes.baseAddress)), &path, UInt32(path.count))
        guard count > 0 else { return "no-path" }
        let region = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
        return region.path == file.resolvingSymlinksInPath().path ? "source" : "other"
    }
}

let source = URL(fileURLWithPath: CommandLine.arguments[1])
let strategy = CommandLine.arguments[2]
let operation = CommandLine.arguments[3]
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: folder) }
let file = folder.appendingPathComponent(source.lastPathComponent)
try FileManager.default.copyItem(at: source, to: file)

let options: Data.ReadingOptions = strategy == "mappedIfSafe" ? .mappedIfSafe : []
let start = ProcessInfo.processInfo.systemUptime
let data = try Data(contentsOf: file, options: options)
let read = ProcessInfo.processInfo.systemUptime
let player = try AVAudioPlayer(data: data, fileTypeHint: file.pathExtension)
player.volume = 0
guard player.prepareToPlay(), player.play() else { fatalError("Audio output unavailable") }
let started = ProcessInfo.processInfo.systemUptime
let rss = peakMiB()
defer { player.stop() }
print(strategy, operation, data.count, backing(data, file: file), terminator: " ")
if operation == "baseline" {
    guard let retained = player.data else { fatalError("No player data") }
    let shared = data.withUnsafeBytes { original in
        retained.withUnsafeBytes { $0.baseAddress == original.baseAddress }
    }
    print(backing(retained, file: file), shared, terminator: " ")
} else {
    print("- -", terminator: " ")
}
print(String(format: "%.2f %.2f %.2f", (read - start) * 1000, (started - start) * 1000, rss),
      terminator: " ")
fflush(stdout)

if operation != "baseline" {
    let offset = operation == "metadata" ? data.count - 2 : data.count * 3 / 4
    // Sample the pristine source so the player.data getter cannot trigger
    // a copy before the mutation.
    let reference = try FileHandle(forReadingFrom: source)
    try reference.seek(toOffset: UInt64(offset))
    guard let before = try reference.read(upToCount: 1)?.first else { fatalError("Missing byte") }
    try reference.close()
    switch operation {
    case "replace":
        try Data([0]).write(to: file, options: .atomic)
    case "truncate":
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 1024)
        try handle.close()
    case "metadata", "rewrite":
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: Data([before ^ 1]))
        try handle.close()
    default:
        fatalError("Unknown operation")
    }
    // Seek near the end so playback reads beyond a truncated file.
    player.currentTime = player.duration - 1
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
    let bytes = player.data
    let unchanged = bytes?.indices.contains(offset) == true && bytes?[offset] == before
    print(unchanged ? "unchanged" : "changed", player.isPlaying ? "playing" : "stopped",
          String(format: "%.2f", player.currentTime))
} else {
    print("ok")
}
