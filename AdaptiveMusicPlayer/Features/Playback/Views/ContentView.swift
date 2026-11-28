import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum LayoutMetrics {
        static let width: CGFloat = 520
        static let verticalPadding: CGFloat = 24
    }

    private enum ImportTarget {
        case file
        case folder
    }

    @Bindable private var player: AudioPlayer
    @State private var activeImportTarget: ImportTarget?
    @State private var showingImporter = false
    @State private var isDropTargeted = false
    @State private var playlistHeightReduction: CGFloat = 0

    init(player: AudioPlayer) {
        self.player = player
    }

    var body: some View {
        // Compute the presentation projection once per body evaluation instead
        // of rebuilding it dozens of times on every 10 Hz playback tick.
        let viewState = player.contentViewState

        ZStack {
            PlaybackBackgroundView()
            contentStack(viewState)
        }
        .frame(width: LayoutMetrics.width)
        .fitWindowToScreenOnResize(
            onHeightOverflow: { playlistHeightReduction += $0 },
            onScreenChange: { playlistHeightReduction = 0 }
        )
        .onChange(of: viewState.playlist.isVisible) { _, isVisible in
            if !isVisible { playlistHeightReduction = 0 }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let fileURLs = urls.filter(\.isFileURL)
            guard !fileURLs.isEmpty else { return false }
            player.send(.loadDroppedItems(urls: fileURLs))
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .focusedSceneValue(\.windowFilePickerActions, windowFilePickerActions)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: allowedImportContentTypes,
            allowsMultipleSelection: false
        ) { result in
            let importTarget = activeImportTarget
            showingImporter = false
            activeImportTarget = nil

            switch result {
            case .success(let urls):
                if let url = urls.first {
                    handleImportedURL(url, target: importTarget)
                }
            case .failure(let error):
                player.send(.reportFileSelectionError(error.localizedDescription))
            }
        }
    }

    private func contentStack(_ viewState: ContentViewState) -> some View {
        VStack(spacing: 18) {
            PlayerHeaderCardView(
                viewState: viewState,
                onOpenFile: { presentImporter(for: .file) },
                onOpenFolder: { presentImporter(for: .folder) },
                onCommand: player.send
            )

            TransportControlsView(
                transport: viewState.transport,
                volume: $player.volume,
                onCommand: player.send
            )

            if viewState.playlist.isVisible {
                PlaylistBrowserView(
                    playlist: viewState.playlist,
                    isPlaying: viewState.isPlaying,
                    heightReduction: playlistHeightReduction,
                    onCommand: player.send
                )
            }
        }
        .padding(LayoutMetrics.verticalPadding)
    }

    private var windowFilePickerActions: WindowFilePickerActions {
        WindowFilePickerActions(
            openFilePicker: { presentImporter(for: .file) },
            openFolderPicker: { presentImporter(for: .folder) }
        )
    }

    private var allowedImportContentTypes: [UTType] {
        switch activeImportTarget {
        case .folder:
            return [.folder]
        case .file, .none:
            return [
                .audio,
                .mp3,
                .wav,
                .aiff
            ]
        }
    }

    private func presentImporter(for target: ImportTarget) {
        guard !showingImporter else { return }
        activeImportTarget = target
        showingImporter = true
    }

    private func handleImportedURL(_ url: URL, target: ImportTarget?) {
        // Give the SwiftUI fileImporter sheet a moment to finish dismissing before
        // starting security-scoped file/folder access (drag-and-drop and tests pass `.zero`).
        switch target {
        case .folder:
            player.send(.loadFolder(url: url, importerDismissalDelay: .milliseconds(50)))
        case .file, .none:
            player.send(.loadFile(url: url, importerDismissalDelay: .milliseconds(50)))
        }
    }
}

#Preview {
    ContentView(player: AudioPlayer())
}
