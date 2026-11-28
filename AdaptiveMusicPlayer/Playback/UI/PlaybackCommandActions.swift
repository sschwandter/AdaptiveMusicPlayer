import SwiftUI

/// Window-scoped file-importer actions for the focused player scene.
struct PlaybackCommandActions: Equatable {
    let openFilePicker: () -> Void
    let openFolderPicker: () -> Void

    // ContentView rebuilds this value on every view update (10 Hz during
    // playback). Equality returns true because the closures are behaviorally
    // identical for the active window, avoiding unnecessary main-menu rebuilds.
    static func == (lhs: PlaybackCommandActions, rhs: PlaybackCommandActions) -> Bool {
        true
    }
}

private struct PlaybackCommandActionsKey: FocusedValueKey {
    typealias Value = PlaybackCommandActions
}

extension FocusedValues {
    var playbackCommandActions: PlaybackCommandActions? {
        get { self[PlaybackCommandActionsKey.self] }
        set { self[PlaybackCommandActionsKey.self] = newValue }
    }
}
