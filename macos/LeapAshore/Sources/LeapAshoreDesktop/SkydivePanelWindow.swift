import AppKit
import SwiftUI

/// Typing can make the panel key without activating LeapAshore over another app.
@MainActor final class SkydivePanelWindow: NSPanel, NSWindowDelegate {
    static let width: CGFloat = 468
    private weak var state: SkydiveState?
    private var wantedHeight: CGFloat = 76
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(m: Workspace) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 76),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "MiniSkydive"
        state = m.skydive
        delegate = self
        isReleasedWhenClosed = false
        isRestorable = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: SkydivePanel(m: m) { [weak self] height in
            self?.fit(height)
        })
        // Keep the top edge stationary as a transcript or a question changes the height.
        host.sizingOptions = []
        contentView = host
    }

    private func fit(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        let next = ceil(max(60, height))
        guard next != wantedHeight else { return }
        wantedHeight = next
        DispatchQueue.main.async { [weak self] in
            guard let self, self.contentView != nil, self.wantedHeight == next, self.frame.height != next else { return }
            var rect = self.frame
            rect.origin.y = rect.maxY - next
            rect.size.height = next
            self.setFrame(rect, display: true)
            self.invalidateShadow()
        }
    }

    static func anchor(_ screen: NSScreen, height: CGFloat) -> NSRect {
        let available = screen.visibleFrame
        let safeTop = min(available.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let left = min(available.maxX - width, max(available.minX, screen.frame.midX - width / 2))
        return NSRect(x: left.rounded(), y: floor(safeTop - 10 - height), width: width, height: height)
    }

    func present(_ m: Workspace) {
        let display = NSApp.mainWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        var placement = display.map { Self.anchor($0, height: wantedHeight) } ?? frame
        #if LEAP_UI_TEST
            if m.testing {
                placement.origin.x -= 12000
                setFrame(placement, display: false)
                orderBack(nil)
                return
            }
        #endif
        setFrame(placement, display: true)
        if NSApp.isActive {
            makeKeyAndOrderFront(nil)
            makeFirstResponder(nil)
        } else {
            orderFrontRegardless()
        }
    }

    func windowWillClose(_ notification: Notification) {
        state?.panelClosed()
        contentView = nil
    }
}
