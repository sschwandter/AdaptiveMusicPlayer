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
        private var isFitting = false
        private var pendingFitWorkItem: DispatchWorkItem?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            pendingFitWorkItem?.cancel()
            pendingFitWorkItem = nil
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
            DispatchQueue.main.async { [weak self] in
                self?.onScreenChange?()
            }
        }

        @objc private func windowDidResize() {
            guard !isFitting, let window else { return }
            let currentSize = window.frame.size
            guard abs(currentSize.width - lastWindowSize.width) > 0.5
                || abs(currentSize.height - lastWindowSize.height) > 0.5 else { return }

            lastWindowSize = currentSize
            pendingFitWorkItem?.cancel()

            let workItem = DispatchWorkItem { [weak self, weak window] in
                guard let self, !self.isFitting, let window,
                      let screen = window.screen ?? NSScreen.main else { return }
                self.pendingFitWorkItem = nil

                let overflow = window.frame.height - screen.visibleFrame.height
                if overflow > 0.5 {
                    self.onHeightOverflow?(ceil(overflow))
                }

                let target = WindowScreenFitting.fittedFrame(for: window.frame, within: screen.visibleFrame)
                guard abs(target.minX - window.frame.minX) > 0.5
                    || abs(target.minY - window.frame.minY) > 0.5
                    || abs(target.height - window.frame.height) > 0.5 else { return }

                // Use non-blocking `NSAnimationContext` instead of `setFrame(_:display:animate: true)`:
                // `animate: true` pumps a nested modal run loop synchronously, which lets
                // intermediate resize notifications and SwiftUI updates re-enter AppKit layout.
                self.isFitting = true
                self.lastWindowSize = target.size
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.2
                    window.animator().setFrame(target, display: true)
                }, completionHandler: { [weak self, weak window] in
                    Task { @MainActor in
                        guard let self else { return }
                        if let window {
                            self.lastWindowSize = window.frame.size
                        }
                        self.isFitting = false
                    }
                })
            }

            pendingFitWorkItem = workItem
            DispatchQueue.main.async(execute: workItem)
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
