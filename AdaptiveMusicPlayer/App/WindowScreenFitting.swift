import AppKit
import SwiftUI

/// Keeps the hosting window within its screen's visible frame whenever its size changes.
nonisolated enum WindowScreenFitting {
    static func playlistSpace(windowHeight: CGFloat, viewportHeight: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        let fixedHeight = max(0, windowHeight - viewportHeight)
        return max(0, floor(visibleHeight - fixedHeight))
    }

    static func fittedFrame(for frame: CGRect, within visibleFrame: CGRect) -> CGRect {
        guard !visibleFrame.isNull, !visibleFrame.isEmpty else { return frame }

        var target = frame
        target.size.height = min(target.size.height, visibleFrame.height)
        target.origin.x = min(max(target.origin.x, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - target.width))
        target.origin.y = min(max(target.origin.y, visibleFrame.minY), visibleFrame.maxY - target.height)
        return target
    }
}

/// Measure the actual scroll viewport after AppKit has finished layout. The
/// remaining window height includes the title bar, header and transport.
struct PlaylistHeightReader: NSViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {
        view.onChange = onChange
    }

    final class Reader: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var scheduled = false
        private var lastSpace: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didResizeNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
            center.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
                center.addObserver(self, selector: #selector(scheduleMeasurement), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(scheduleMeasurement),
                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
            scheduleMeasurement()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleMeasurement()
        }

        @objc private func scheduleMeasurement() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window, self.bounds.height > 0,
                      let screen = window.screen ?? NSScreen.main else { return }
                let space = WindowScreenFitting.playlistSpace(
                    windowHeight: window.frame.height,
                    viewportHeight: self.bounds.height,
                    visibleHeight: screen.visibleFrame.height
                )
                guard space != self.lastSpace else { return }
                self.lastSpace = space
                self.onChange?(space)
            }
        }
    }
}

private struct WindowScreenFittingModifier: NSViewRepresentable {
    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ nsView: ObserverView, context: Context) {}

    final class ObserverView: NSView {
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
            lastWindowSize = .zero
            windowDidResize()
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
            lastWindowSize = .zero
            windowDidResize()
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
    func fitWindowToScreenOnResize() -> some View {
        background(WindowScreenFittingModifier())
    }
}
