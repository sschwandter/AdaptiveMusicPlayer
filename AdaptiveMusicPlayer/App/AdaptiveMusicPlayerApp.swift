import AdaptiveMusicPlayerCore
import SwiftUI

/// With a single `Window` scene, SwiftUI's default is to terminate the app
/// when that window closes, which would end playback. Keep the process alive
/// so the music continues; the user quits explicitly via Cmd+Q.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct AdaptiveMusicPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // Owned by the app, not the window, so playback continues when the last
    // window closes and a reopened window rebinds to the live session state.
    @State private var startupFolderStore: StartupFolderStore
    @State private var player: AudioPlayer

    private let updates: SoftwareUpdates? = {
        #if DEBUG
        // Avoid update prompts and replacing a development build during tests.
        guard ProcessInfo.processInfo.arguments.contains("-EnableSparkle") else { return nil }
        #endif
        return SoftwareUpdates()
    }()

    init() {
        let store = StartupFolderStore()
        let player = AudioPlayer(startupFolderStore: store)
        _startupFolderStore = State(initialValue: store)
        _player = State(initialValue: player)

        if !ProcessInfo.processInfo.arguments.contains("-skipStartupFolder") {
            player.send(.loadStartupFolder)
        }
    }

    var body: some Scene {
        Window("Adaptive Music Player", id: "player") {
            ContentView(player: player)
        }
        .restorationBehavior(.disabled)
        .windowResizability(.contentSize)
        .defaultWindowPlacement { content, context in WindowPlacement(size: content.sizeThatFits(.unspecified)) }
        .windowStyle(.automatic)
        .commands {
            if let updates {
                UpdateCommands(updates: updates)
            }
            PlaybackCommands(player: player)
        }

        Settings {
            SettingsView(store: startupFolderStore, player: player)
        }
    }
}
