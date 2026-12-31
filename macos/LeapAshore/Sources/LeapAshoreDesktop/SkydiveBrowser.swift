import AppKit
import ApplicationServices

@MainActor enum SkydiveBrowser {
    // Only an AX reference, never the address, page title, or text entered by the user.
    private static var newTabInput: AXUIElement?

    // This URL is only a Launch Services lookup key. No URL is sent to the browser.
    private static var browser: URL? {
        guard let https = URL(string: "https://example.invalid/") else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: https)
    }

    static func isFrontmost() -> Bool {
        guard let active = NSWorkspace.shared.frontmostApplication else { return false }
        return isDefault(active)
    }

    static func isDefault(_ application: NSRunningApplication) -> Bool {
        guard let expected = browser, let actual = application.bundleURL else { return false }
        return expected.resolvingSymlinksInPath().path == actual.resolvingSymlinksInPath().path
    }

    static func isNewTabInput(_ field: AXUIElement) -> Bool {
        newTabInput.map { CFEqual($0, field) } ?? false
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ item: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(item, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // In AXMenuItemCmdModifiers, zero means Command only. No keyboard events are sent.
    nonisolated static func isNewTab(character: String?, modifiers: Int?) -> Bool {
        modifiers == 0 && (character == "t" || character == "T")
    }

    private static func newTabItem(_ app: AXUIElement, until deadline: ContinuousClock.Instant) async throws -> AXUIElement? {
        guard let bar = element(app, kAXMenuBarAttribute),
              let headings = attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        var match: AXUIElement?
        for heading in headings {
            await Task.yield()
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { return nil }
            guard let menus = attribute(heading, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for menu in menus where attribute(menu, kAXRoleAttribute) as? String == kAXMenuRole {
                guard let items = attribute(menu, kAXChildrenAttribute) as? [AXUIElement] else { continue }
                for item in items {
                    guard ContinuousClock.now < deadline else { return nil }
                    guard let key = attribute(item, kAXMenuItemCmdCharAttribute) as? String,
                          key == "T" || key == "t",
                          isNewTab(character: key, modifiers: attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int),
                          attribute(item, kAXRoleAttribute) as? String == kAXMenuItemRole,
                          attribute(item, kAXEnabledAttribute) as? Bool == true else { continue }
                    guard match == nil else { return nil }
                    match = item
                }
            }
        }
        return match
    }

    private static func blankInput(_ app: AXUIElement, pid: pid_t) -> AXUIElement? {
        guard let window = element(app, kAXFocusedWindowAttribute),
              let field = element(app, kAXFocusedUIElementAttribute),
              SkydiveTarget.editable(field, in: window, pid: pid),
              attribute(field, kAXValueAttribute) as? String == "" else { return nil }
        return field
    }

    static func hasBlankInput() -> Bool {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.isActive, isDefault(app), app.processIdentifier > 0 else { return false }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.35)
        guard let input = blankInput(ax, pid: app.processIdentifier), nativeAddress(input) else { return false }
        return app.isActive && isFrontmost()
    }

    // A restored page can autofocus its own empty form. Only a browser-chrome
    // toolbar field is eligible for reuse on the first launch.
    private static func nativeAddress(_ input: AXUIElement) -> Bool {
        var current = element(input, kAXParentAttribute)
        var toolbar = false
        for _ in 0..<20 {
            guard let item = current, let role = attribute(item, kAXRoleAttribute) as? String else { break }
            if role == "AXWebArea" { return false }
            if role == kAXToolbarRole { toolbar = true }
            if role == kAXWindowRole { return toolbar }
            current = element(item, kAXParentAttribute)
        }
        return false
    }

    static func open() async throws {
        try Task.checkCancellation()
        guard AXIsProcessTrusted(), let url = browser else { throw Problem("请检查默认浏览器和辅助功能权限。") }
        let path = url.resolvingSymlinksInPath().path
        let wasRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        let pid = app.processIdentifier
        guard pid > 0, pid != getpid() else { throw Problem("无法确认默认浏览器。") }
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.35)
        let deadline = ContinuousClock.now + .seconds(8)
        var action: AXUIElement?
        var activated = false
        while !app.isTerminated && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if app.isActive {
                activated = true
                if let item = try await newTabItem(ax, until: deadline) {
                    action = item
                    break
                }
            } else if activated {
                throw Problem("浏览器已切换，未继续打开标签页。")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        var owner: pid_t = 0
        guard let action, app.isActive, isFrontmost(),
              AXUIElementGetPid(action, &owner) == .success, owner == pid else {
            throw Problem("无法确认默认浏览器的新标签页操作，请本人检查。")
        }
        let prior = blankInput(ax, pid: pid)
        try Task.checkCancellation()
        let unknown = Problem("未能核实浏览器新标签页和空白输入框，请检查当前页面。")
        let reuse = !wasRunning && (prior.map { nativeAddress($0) } ?? false)
        if !reuse {
            guard app.isActive, isFrontmost(),
                  isNewTab(character: attribute(action, kAXMenuItemCmdCharAttribute) as? String,
                           modifiers: attribute(action, kAXMenuItemCmdModifiersAttribute) as? Int),
                  attribute(action, kAXEnabledAttribute) as? Bool == true,
                  AXUIElementPerformAction(action, kAXPressAction as CFString) == .success else { throw unknown }
        }

        // Chromium can reuse the same address control across tabs. Wait for stable
        // empty focus through its initial handoff to and from the page's web view.
        let until = ContinuousClock.now + .seconds(5)
        var previous: AXUIElement?
        var stableSince = ContinuousClock.now
        while app.isActive && !app.isTerminated && ContinuousClock.now < until {
            try Task.checkCancellation()
            let focused = blankInput(ax, pid: pid)
            if let focused, let previous, CFEqual(focused, previous) {
                let reused = prior.map { CFEqual($0, focused) } ?? false
                if stableSince.duration(to: .now) >= .milliseconds(reused ? 350 : 150), isFrontmost(),
                   nativeAddress(focused), !reuse || reused {
                    newTabInput = focused
                    return
                }
            } else {
                stableSince = .now
            }
            previous = focused
            try await Task.sleep(for: .milliseconds(60))
        }
        throw unknown
    }

    nonisolated static func contains(_ point: CGPoint, on displays: [CGRect]) -> Bool {
        point.x.isFinite && point.y.isFinite && displays.contains { $0.contains(point) }
    }

    nonisolated static func reached(_ point: CGPoint, observed: CGPoint) -> Bool {
        abs(point.x - observed.x) <= 1 && abs(point.y - observed.y) <= 1
    }

    static func move(to point: CGPoint) throws {
        try Task.checkCancellation()
        let displays = NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map(CGDisplayBounds)
        }
        guard AXIsProcessTrusted(), contains(point, on: displays) else { throw Problem("目标不在可用屏幕内。") }
        if let current = CGEvent(source: nil)?.location, reached(point, observed: current) { return }
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.combinedSessionState, button: .right),
              !CGEventSource.buttonState(.combinedSessionState, button: .center),
              CGWarpMouseCursorPosition(point) == .success,
              let observed = CGEvent(source: nil)?.location, reached(point, observed: observed)
        else { throw Problem("无法确认鼠标位置，请检查桌面后继续。") }
    }
}
