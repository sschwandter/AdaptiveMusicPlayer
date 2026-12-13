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
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false

    init() {
        // Sparkle also changes these preferences through its own permission dialog.
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticDownloads)
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticDownloads(_ enabled: Bool) {
        controller.updater.automaticallyDownloadsUpdates = enabled
    }
}

struct UpdateCommands: Commands {
    @ObservedObject var updates: SoftwareUpdates

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…", action: updates.checkForUpdates)
                .disabled(!updates.canCheck)
            Menu("Automatic Updates") {
                Toggle("Check for Updates", isOn: Binding(
                    get: { updates.automaticChecks }, set: updates.setAutomaticChecks
                ))
                Toggle("Download and Install Updates", isOn: Binding(
                    get: { updates.automaticDownloads }, set: updates.setAutomaticDownloads
                ))
                .disabled(!updates.automaticChecks)
            }
        }
    }
}
