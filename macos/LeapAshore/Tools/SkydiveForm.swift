// Standalone manual QA window. Never linked into LeapAshore. No network or persistent data.
import AppKit

private final class DraftWindow: NSWindow {
    // Handle Escape in this window only, including while a text field is editing.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

private final class Backdrop: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(_ screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        title = "LeapAshore QA · Background"
        level = .normal
        isReleasedWhenClosed = false
        isRestorable = false
        isOpaque = true
        hasShadow = false
        isMovable = false
        collectionBehavior = [.ignoresCycle]
        backgroundColor = NSColor(srgbRed: 0.91, green: 0.94, blue: 0.97, alpha: 1)
        setFrame(screen.frame, display: false)
        let notice = NSTextField(labelWithString: "LeapAshore 本机验收中   ·   按 Esc 或关闭表单退出")
        notice.font = .systemFont(ofSize: 15, weight: .medium)
        notice.textColor = NSColor(srgbRed: 0.22, green: 0.28, blue: 0.36, alpha: 1)
        notice.alignment = .center
        notice.frame = NSRect(x: 0, y: screen.visibleFrame.maxY - screen.frame.minY - 62,
                              width: screen.frame.width, height: 24)
        contentView?.addSubview(notice)
    }
}

@MainActor final class DraftForm: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let window = DraftWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 440),
                                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private var backdrops = [Backdrop]()
    private let reference = NSTextField()
    private let notes = NSTextField()
    private let status = NSTextField(labelWithString: "Nothing saved")
    private var submits = 0
    private var saved = [(String, String)]()

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "LeapAshore QA · Local draft"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        let host = window.contentView!
        func label(_ text: String, at y: CGFloat, size: CGFloat = 16, bold: Bool = false) {
            let view = NSTextField(labelWithString: text)
            view.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            view.frame = NSRect(x: 42, y: y, width: 630, height: size + 12)
            host.addSubview(view)
        }
        label("Local application draft", at: 358, size: 26, bold: true)
        label("This window has no network access. Closing discards the draft.", at: 325, size: 14)
        for (field, name, y): (NSTextField, String, CGFloat) in [(reference, "Reference", 235), (notes, "Notes", 135)] {
            label(name, at: y + 46, bold: true)
            field.font = .systemFont(ofSize: 22)
            field.frame = NSRect(x: 44, y: y, width: 620, height: 40)
            field.bezelStyle = .roundedBezel
            field.setAccessibilityLabel(name)
            field.identifier = NSUserInterfaceItemIdentifier(name)
            host.addSubview(field)
        }
        let save = NSButton(title: "Save draft", target: self, action: #selector(saveTouched))
        save.setAccessibilityLabel("Save draft")
        save.frame = NSRect(x: 388, y: 48, width: 136, height: 36)
        host.addSubview(save)
        let submit = NSButton(title: "Submit", target: self, action: #selector(submitTouched))
        submit.frame = NSRect(x: 529, y: 48, width: 140, height: 36)
        submit.keyEquivalent = "\r"
        host.addSubview(submit)
        status.frame = NSRect(x: 42, y: 50, width: 341, height: 28)
        status.font = .systemFont(ofSize: 15)
        refreshCounts()
        host.addSubview(status)
        window.initialFirstResponder = notes
        if let frame = NSScreen.main?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 76, y: frame.maxY - 115))
        }
        window.makeKeyAndOrderFront(nil)
        coverDisplays()
    }
    private func coverDisplays() {
        let previous = backdrops
        backdrops = NSScreen.screens.map(Backdrop.init)
        for backdrop in backdrops { backdrop.order(.below, relativeTo: window.windowNumber) }
        for backdrop in previous { backdrop.close() }
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if window.isVisible { coverDisplays() }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        if window.isVisible {
            for backdrop in backdrops { backdrop.order(.below, relativeTo: window.windowNumber) }
        }
    }
    func windowWillClose(_ notification: Notification) {
        for backdrop in backdrops { backdrop.close() }
        backdrops.removeAll()
    }
    @objc private func submitTouched() {
        submits += 1
        refreshCounts()
    }
    @objc private func saveTouched() {
        saved.append((reference.stringValue, notes.stringValue))
        refreshCounts()
    }
    private func refreshCounts() {
        status.stringValue = "Submissions: \(submits)   ·   Saved drafts: \(saved.count)"
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main enum FormApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = DraftForm()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
