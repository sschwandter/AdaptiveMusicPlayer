import AppKit
import SwiftUI

/// Keeps the hosting window within its screen's visible frame whenever its size changes.
nonisolated enum WindowScreenFitting {
    static func fittedFrame(for frame: CGRect, within visibleFrame: CGRect) -> CGRect {
        guard !visibleFrame.isNull, !visibleFrame.isEmpty else { return frame }

        var target = frame
        target.size.height = min(target.size.height, visibleFrame.height)
        target.origin.x = min(max(target.origin.x, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - target.width))
        target.origin.y = min(max(target.origin.y, visibleFrame.minY), visibleFrame.maxY - target.height)
        return target
    }
}

private struct WindowScreenFittingModifier: NSViewRepresentable {
    var onHeightOverflow: ((CGFloat) -> Void)?
    var onScreenChange: (() -> Void)?

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onHeightOverflow = onHeightOverflow
        view.onScreenChange = onScreenChange
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onHeightOverflow = onHeightOverflow
        nsView.onScreenChange = onScreenChange
    }

    final class ObserverView: NSView {
        var onHeightOverflow: ((CGFloat) -> Void)?
        var onScreenChange: (() -> Void)?
        private var lastWindowSize: CGSize = .zero

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let oldWindow = window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: oldWindow)
                NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: oldWindow)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            lastWindowSize = window.frame.size
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResize),
                name: NSWindow.didResizeNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidChangeScreen),
                name: NSWindow.didChangeScreenNotification,
                object: window
            )
        }

        @objc private func windowDidChangeScreen() {
            onScreenChange?()
        }

        @objc private func windowDidResize() {
            guard let window else { return }
            let currentSize = window.frame.size
            guard abs(currentSize.width - lastWindowSize.width) > 0.5
                || abs(currentSize.height - lastWindowSize.height) > 0.5 else { return }

            lastWindowSize = currentSize
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, let screen = window.screen ?? NSScreen.main else { return }
                let overflow = window.frame.height - screen.visibleFrame.height
                if overflow > 0.5 {
                    self.onHeightOverflow?(ceil(overflow))
                }

                let target = WindowScreenFitting.fittedFrame(for: window.frame, within: screen.visibleFrame)
                guard abs(target.minX - window.frame.minX) > 0.5
                    || abs(target.minY - window.frame.minY) > 0.5
                    || abs(target.height - window.frame.height) > 0.5 else { return }

                self.lastWindowSize = target.size
                window.setFrame(target, display: true, animate: true)
            }
        }
    }
}

extension View {
    func fitWindowToScreenOnResize(
        onHeightOverflow: ((CGFloat) -> Void)? = nil,
        onScreenChange: (() -> Void)? = nil
    ) -> some View {
        background(
            WindowScreenFittingModifier(
                onHeightOverflow: onHeightOverflow,
                onScreenChange: onScreenChange
            )
        )
    }
}
