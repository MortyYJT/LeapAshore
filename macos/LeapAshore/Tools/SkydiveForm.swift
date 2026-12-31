// Standalone manual QA window. Never linked into LeapAshore. No network or persistent data.
import AppKit

@MainActor final class DraftForm: NSObject, NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 440),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
    private let reference = NSTextField()
    private let notes = NSTextField()
    private let status = NSTextField(labelWithString: "Nothing saved")
    private var submits = 0
    private var saved = [(String, String)]()

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "LeapAshore QA · Local draft"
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
