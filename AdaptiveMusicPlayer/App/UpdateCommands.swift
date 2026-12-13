import Combine
import Sparkle
import SwiftUI

/// Keep Sparkle running for the whole app session, including windowless playback.
@MainActor
final class SoftwareUpdates: ObservableObject {
    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
    )

    @Published private(set) var canCheck = false
    @Published private var checksEnabled = false
    @Published private var downloadsEnabled = false

    init() {
        // Sparkle also changes these preferences through its own permission dialog.
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksEnabled)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$downloadsEnabled)
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    var automaticChecks: Bool {
        get { checksEnabled }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticDownloads: Bool {
        get { downloadsEnabled }
        set { controller.updater.automaticallyDownloadsUpdates = newValue }
    }
}

struct UpdateCommands: Commands {
    @ObservedObject var updates: SoftwareUpdates

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                updates.checkForUpdates()
            }
            .disabled(!updates.canCheck)
            Menu("Automatic Updates") {
                Toggle("Check for Updates", isOn: $updates.automaticChecks)
                Toggle("Download and Install Updates", isOn: $updates.automaticDownloads)
                    .disabled(!updates.automaticChecks)
            }
        }
    }
}
