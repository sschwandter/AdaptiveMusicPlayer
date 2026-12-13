import AppKit
import SwiftUI

/// The scroll view reports its actual height and the height of all rows.
/// Their difference is the change needed to fit the entire playlist.
nonisolated struct PlaylistMeasurement: Equatable {
    let viewportHeight: CGFloat
    let contentHeight: CGFloat
    let rowHeight: CGFloat
}

struct PlaylistMeasurementKey: PreferenceKey {
    static var defaultValue: PlaylistMeasurement? { nil }

    static func reduce(value: inout PlaylistMeasurement?, nextValue: () -> PlaylistMeasurement?) {
        value = nextValue() ?? value
    }
}

nonisolated enum WindowScreenFitting {
    static func fittedFrame(
        for frame: CGRect,
        within visibleFrame: CGRect,
        playlist: PlaylistMeasurement? = nil,
        manualHeight: CGFloat? = nil
    ) -> CGRect {
        guard !visibleFrame.isNull, !visibleFrame.isEmpty else { return frame }

        var target = frame
        if let playlist, playlist.viewportHeight > 0 {
            // Round outward so a fractional toolbar height never clips the last row.
            let fixedHeight = ceil(max(0, frame.height - playlist.viewportHeight))
            let top = min(frame.maxY, visibleFrame.maxY)
            let preferred = manualHeight ?? (top - visibleFrame.minY)
            let minimum = fixedHeight + playlist.rowHeight
            let maximum = fixedHeight + playlist.contentHeight
            target.size.height = max(minimum, min(preferred, maximum))
            target.origin.y = top - target.height
        }
        target.size.height = min(target.size.height, visibleFrame.height)
        target.origin.x = min(max(target.origin.x, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - target.width))
        target.origin.y = min(max(target.origin.y, visibleFrame.minY), visibleFrame.maxY - target.height)
        return target
    }
}

private struct WindowScreenFittingModifier: NSViewRepresentable {
    let playlist: PlaylistMeasurement?

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.playlist = playlist
    }

    final class ObserverView: NSView {
        var playlist: PlaylistMeasurement? {
            didSet {
                if oldValue != playlist { scheduleFit() }
            }
        }
        private var manualHeight: CGFloat?
        private var scheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            let fitNotifications = [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                                    NSWindow.didChangeOcclusionStateNotification]
            for name in fitNotifications {
                center.removeObserver(self, name: name, object: nil)
            }
            center.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didEndLiveResizeNotification, object: nil)
            center.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
            manualHeight = nil
            guard let window else { return }
            for name in fitNotifications {
                center.addObserver(self, selector: #selector(scheduleFit), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(windowWillClose),
                               name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(endLiveResize),
                               name: NSWindow.didEndLiveResizeNotification, object: window)
            center.addObserver(self, selector: #selector(scheduleFit),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
            scheduleFit()
        }

        // SwiftUI can reuse the same NSWindow when the player is reopened.
        @objc private func windowWillClose() {
            manualHeight = nil
            scheduleFit()
        }

        @objc private func endLiveResize() {
            if playlist != nil { manualHeight = window?.frame.height }
            scheduleFit()
        }

        @objc private func scheduleFit() {
            guard !scheduled else { return }
            scheduled = true
            // Coalesce layout and screen notifications. Never resize from inside SwiftUI layout.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window, !window.inLiveResize,
                      !window.styleMask.contains(.fullScreen),
                      let screen = window.screen ?? NSScreen.main else { return }
                let frame = window.frame
                let target = WindowScreenFitting.fittedFrame(
                    for: frame, within: screen.visibleFrame, playlist: self.playlist, manualHeight: self.manualHeight
                )
                guard abs(target.minX - frame.minX) > 0.5
                    || abs(target.minY - frame.minY) > 0.5
                    || abs(target.height - frame.height) > 0.5 else { return }
                window.setFrame(target, display: true)
            }
        }
    }
}

extension View {
    func fitWindowToScreenOnResize() -> some View {
        backgroundPreferenceValue(PlaylistMeasurementKey.self) { playlist in
            WindowScreenFittingModifier(playlist: playlist)
        }
    }
}
