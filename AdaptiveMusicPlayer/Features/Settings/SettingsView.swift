import AppKit
import SwiftUI

struct SettingsView: View {
    let store: StartupFolderStore
    let player: AudioPlayer

    @State private var selectionErrorMessage: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: store.hasConfiguredFolder ? "folder.fill" : "folder")
                            .font(.title3)
                            .foregroundStyle(store.hasConfiguredFolder ? Color.accentColor : Color.secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.folderName ?? "None")
                                .font(.headline)
                                .foregroundStyle(store.hasConfiguredFolder ? .primary : .secondary)

                            if let displayPath = store.folderDisplayPath {
                                Text(displayPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button(store.hasConfiguredFolder ? "Change…" : "Choose…") {
                            chooseStartupFolder()
                        }

                        Button("Clear") {
                            selectionErrorMessage = nil
                            store.clearStartupFolder()
                        }
                        .disabled(!store.hasConfiguredFolder)

                        Spacer()

                        Button("Load Now") {
                            player.send(.loadStartupFolder)
                        }
                        .disabled(!store.hasConfiguredFolder)
                    }

                    if let selectionErrorMessage {
                        Text(selectionErrorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Startup Folder")
            } footer: {
                Text("Automatically scans this folder (including subfolders) when the app launches, paused at the last active track from this folder.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseStartupFolder() {
        selectionErrorMessage = nil

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose"
        panel.message = "Select the folder to load automatically when Adaptive Music Player launches."

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try store.saveStartupFolder(url)
            selectionErrorMessage = nil
        } catch {
            let nsError = error as NSError
            let debugReason = (nsError.userInfo[NSDebugDescriptionErrorKey] as? String)
                ?? nsError.localizedFailureReason
            if let debugReason, !debugReason.isEmpty {
                selectionErrorMessage = "Could not save startup folder: \(error.localizedDescription) (\(debugReason))"
            } else {
                selectionErrorMessage = "Could not save startup folder: \(error.localizedDescription)"
            }
        }
    }
}
