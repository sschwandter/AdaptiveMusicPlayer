import SwiftUI

/// Window-scoped file-importer actions for the focused player scene.
struct WindowFilePickerActions: Equatable {
    let openFilePicker: () -> Void
    let openFolderPicker: () -> Void

    // ContentView rebuilds this value on every view update (10 Hz during
    // playback). Equality returns true because the closures are behaviorally
    // identical for the active window, avoiding unnecessary main-menu rebuilds.
    static func == (lhs: WindowFilePickerActions, rhs: WindowFilePickerActions) -> Bool {
        true
    }
}

private struct WindowFilePickerActionsKey: FocusedValueKey {
    typealias Value = WindowFilePickerActions
}

extension FocusedValues {
    var windowFilePickerActions: WindowFilePickerActions? {
        get { self[WindowFilePickerActionsKey.self] }
        set { self[WindowFilePickerActionsKey.self] = newValue }
    }
}
