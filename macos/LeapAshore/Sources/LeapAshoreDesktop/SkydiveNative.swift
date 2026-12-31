import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MiniSkydiveKit

/// Kept locally for the lifetime of the current prediction. Some drawing
/// surfaces publish no AX element, but still have an owning app and window.
struct SkydiveKeyboardTarget {
    let owner: pid_t
    let window: SkydiveSurface?
    let focus: AXUIElement?

    func matches(_ current: Self) -> Bool {
        guard current.owner == owner, current.window == window else { return false }
        switch (focus, current.focus) {
        case (nil, nil): return true
        case let (.some(first), .some(second)): return CFEqual(first, second)
        default: return false
        }
    }
}

/// Convert a single desktop-relative action to the upstream single-display wire format.
@MainActor enum SkydiveNative {
    typealias Screen = (id: CGDirectDisplayID, frame: CGRect)
    enum Action: Equatable {
        case app(String)
        case web(URL)
        case wire(CGDirectDisplayID, CGSize, [String], [CGPoint])
    }

    nonisolated static func plan(_ line: String, in bounds: CGRect, screens: [Screen]) throws -> Action {
        let invalid = Problem("无法确认这一步的操作或屏幕位置。")
        let parts = line.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, !line.contains(where: \.isNewline), let first = screens.first,
              !bounds.isEmpty, screens.reduce(CGRect.null, { $0.union($1.frame) }) == bounds else { throw invalid }
        let verb = parts[0].lowercased(), payload = String(parts[1])
        if ["open_app", "open_url", "type"].contains(verb) {
            guard let text = try? JSONDecoder().decode(String.self, from: Data(payload.utf8)),
                  !text.isEmpty, !text.utf8.contains(0) else { throw invalid }
            if verb == "open_app" {
                guard text.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                      text.rangeOfCharacter(from: .controlCharacters.union(CharacterSet(charactersIn: "/\\:"))) == nil,
                      text != ".", text != ".." else { throw invalid }
                return .app(text)
            }
            if verb == "open_url" {
                guard !text.contains("\\"), text.rangeOfCharacter(from: .controlCharacters) == nil,
                      let components = URLComponents(string: text),
                      ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
                      let host = components.host, !host.isEmpty, !host.contains("@"),
                      components.user == nil, components.password == nil,
                      let url = components.url else { throw invalid }
                return .web(url)
            }
            // Kit emits 16 UTF-16 units per event pair. Keep surrogate pairs intact
            // and give cancellation and focus checks a chance between pairs.
            var chunks = [String](), chunk = ""
            func encode(_ value: String) throws -> String {
                "type " + String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            }
            for scalar in text.unicodeScalars {
                if chunk.utf16.count + scalar.utf16.count > 16 {
                    chunks.append(try encode(chunk))
                    chunk = ""
                }
                chunk.unicodeScalars.append(scalar)
            }
            if !chunk.isEmpty { chunks.append(try encode(chunk)) }
            return .wire(first.id, first.frame.size, chunks, [])
        }

        let tokens = payload.split(separator: " ")
        switch verb {
        case "press":
            let modifiers = ["cmd", "command", "meta", "super", "ctrl", "control", "alt", "opt", "option", "shift"]
            guard case let .press(keys)? = QuartzActionExecutor.parse(line: line),
                  keys.count == payload.split(separator: "+", omittingEmptySubsequences: false).count,
                  let key = keys.last, !modifiers.contains(key),
                  keys.dropLast().allSatisfy(modifiers.contains) else { throw invalid }
            return .wire(first.id, first.frame.size, [line], [])
        case "move", "double": guard tokens.count == 2 else { throw invalid }
        case "click": guard (2...3).contains(tokens.count) else { throw invalid }
        case "drag": guard tokens.count == 4 else { throw invalid }
        case "scroll":
            // Upstream converts Double to Int32 and negates it. Reject overflow before parsing.
            guard tokens.count == 4, tokens.suffix(2).allSatisfy({ token in
                guard let n = Double(token), let delta = Int32(exactly: n) else { return false }
                return delta != .min
            }) else { throw invalid }
        default: throw invalid
        }

        var screen: Screen?
        var points = [CGPoint]()
        func local(_ x: Double, _ y: Double) throws -> String {
            guard (0...1000).contains(x), (0...1000).contains(y) else { throw invalid }
            var point = QuartzActionExecutor.mapToDisplayPoint(
                x: x, y: y, frameSize: CGSize(width: 1000, height: 1000), displayBounds: bounds)
            point.x = min(point.x, bounds.maxX - 1)
            point.y = min(point.y, bounds.maxY - 1)
            guard let hit = screens.first(where: { $0.frame.contains(point) }) else { throw invalid }
            if let screen, hit.id != screen.id { throw Problem("跨屏拖动请由本人完成。") }
            screen = hit
            points.append(point)
            return "\(point.x - hit.frame.minX) \(point.y - hit.frame.minY)"
        }
        let mapped: String
        switch QuartzActionExecutor.parse(line: line) {
        case let .move(x, y): mapped = "move " + (try local(x, y))
        case let .click(x, y, button, clicks):
            guard ["left", "right", "middle"].contains(button) else { throw invalid }
            let position = try local(x, y)
            mapped = clicks == 2 ? "double " + position : "click " + position + " " + button
        case let .scroll(x, y, dx, dy): mapped = "scroll \(try local(x, y)) \(dx) \(dy)"
        case let .drag(x, y, endX, endY): mapped = "drag \(try local(x, y)) \(try local(endX, endY))"
        default: throw invalid
        }
        guard let screen else { throw invalid }
        return .wire(screen.id, screen.frame.size, [mapped], points)
    }

    private static func application(_ name: String) throws -> URL {
        let workspace = NSWorkspace.shared
        if name == "default_browser" {
            guard let lookup = URL(string: "https://example.invalid/"),
                  let browser = workspace.urlForApplication(toOpen: lookup)
            else { throw Problem("没有找到系统默认浏览器。") }
            return browser
        }
        if let url = workspace.urlForApplication(withBundleIdentifier: name) { return url }
        let title = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
        if let running = workspace.runningApplications.first(where: {
            $0.localizedName?.caseInsensitiveCompare(title) == .orderedSame
        }), let url = running.bundleURL { return url }
        let files = FileManager.default
        let roots = files.urls(for: .applicationDirectory, in: [.systemDomainMask, .localDomainMask, .userDomainMask])
        for root in roots + roots.map({ $0.appendingPathComponent("Utilities") }) {
            let apps = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            for url in apps ?? [] where url.pathExtension.lowercased() == "app" {
                if url.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(title) == .orderedSame ||
                    files.displayName(atPath: url.path).caseInsensitiveCompare(title) == .orderedSame { return url }
            }
        }
        throw Problem("未找到指定的已安装应用。")
    }

    private static var restricted: Problem { Problem("涉及受保护的输入或系统授权，请本人接管。") }

    private static func read(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ item: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = read(item, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func check(_ item: AXUIElement) throws {
        var pid: pid_t = 0
        if AXUIElementGetPid(item, &pid) == .success,
           let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased(),
           ["com.apple.securityagent", "com.apple.security.authorizationhost", "com.apple.localauthentication.uiagent",
            "com.apple.coreautha", "com.apple.loginwindow"].contains(id) { throw restricted }
        let subrole = read(item, kAXSubroleAttribute) as? String
        if subrole == kAXSecureTextFieldSubrole || subrole == kAXSystemDialogSubrole ||
            read(item, "AXProtectedContent") as? Bool == true ||
            (read(item, "AXDOMInputType") as? String)?.lowercased() == "password" { throw restricted }
        if let window = element(item, kAXWindowAttribute),
           read(window, kAXSubroleAttribute) as? String == kAXSystemDialogSubrole { throw restricted }
    }

    @discardableResult
    private static func checkInput(keyboard: Bool) throws -> AXUIElement? {
        try Task.checkCancellation()
        if CGEventSource.keyState(.hidSystemState, key: CGKeyCode(kVK_Escape)) { throw CancellationError() }
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { throw restricted }
        if keyboard && NSApp?.keyWindow is SkydivePanelWindow { throw Problem("请先离开浮条输入框。") }
        let system = AXUIElementCreateSystemWide()
        let focused = element(system, kAXFocusedUIElementAttribute)
        if let focused { try check(focused) }
        if let app = element(system, kAXFocusedApplicationAttribute) {
            try check(app)
            if let window = element(app, kAXFocusedWindowAttribute) { try check(window) }
        }
        return focused
    }

    /// Prefer a direct action when advertised. Once sent, an uncertain response
    /// must not trigger a second click through Quartz.
    private static func directClick(_ item: AXUIElement) throws -> Bool {
        let role = read(item, kAXRoleAttribute) as? String
        let result: AXError
        if role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole {
            var writable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(item, kAXFocusedAttribute as CFString, &writable) == .success,
                  writable.boolValue else { return false }
            result = AXUIElementSetAttributeValue(item, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        } else {
            var actions: CFArray?
            guard AXUIElementCopyActionNames(item, &actions) == .success,
                  (actions as? [String])?.contains(kAXPressAction) == true else { return false }
            result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        }
        guard result == .success else { throw Problem("操作已发出，结果尚未核实。") }
        return true
    }

    private static func atCursor(_ point: CGPoint) -> Bool {
        guard let location = CGEvent(source: nil)?.location else { return false }
        return abs(location.x - point.x) <= 1 && abs(location.y - point.y) <= 1
    }

    /// The panel is absent from the desktop image. Let only the overlapping
    /// pointer action pass through, then restore the panel even on cancellation.
    private static func overlappingPanels(_ points: [CGPoint]) -> [SkydivePanelWindow] {
        guard !points.isEmpty else { return [] }
        let top = CGDisplayBounds(CGMainDisplayID()).maxY
        return (NSApp?.windows ?? []).compactMap { window in
            guard let panel = window as? SkydivePanelWindow, panel.isVisible, !panel.ignoresMouseEvents,
                  points.contains(where: { panel.frame.contains(CGPoint(x: $0.x, y: top - $0.y)) })
            else { return nil }
            return panel
        }
    }

    static func keyboardTarget(surfaces: [SkydiveSurface]) -> SkydiveKeyboardTarget? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        return SkydiveKeyboardTarget(owner: pid, window: surfaces.first { $0.pid == pid },
                                     focus: element(app, kAXFocusedUIElementAttribute))
    }

    static func plan(_ line: String, in bounds: CGRect) throws -> Action {
        try Task.checkCancellation()
        let screens: [Screen] = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            return (id, CGDisplayBounds(id))
        }
        return try plan(line, in: bounds, screens: screens)
    }

    static func perform(_ planned: Action) async throws {
        try Task.checkCancellation()
        switch planned {
        case .app(let name):
            let url = try application(name)
            try checkInput(keyboard: false)
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        case .web(let url):
            try checkInput(keyboard: false)
            _ = try await NSWorkspace.shared.open(url, configuration: .init())
        case .wire(let display, let size, let lines, let points):
            let executor = QuartzActionExecutor()
            let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
            var original: AXUIElement?
            for (index, wire) in lines.enumerated() {
                let focused = try checkInput(keyboard: points.isEmpty)
                if index == 0 { original = focused }
                if points.isEmpty {
                    let changed = Problem("输入目标已切换，已暂停。")
                    guard owner == NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw changed }
                    if let original {
                        guard let focused, CFEqual(original, focused) else { throw changed }
                    }
                }
                let action = QuartzActionExecutor.parse(line: wire)
                let move: CGPoint?
                if case .move? = action { move = points.first } else { move = nil }
                if let move, atCursor(move) { return }
                let panels = move == nil ? overlappingPanels(points) : []
                for panel in panels { panel.ignoresMouseEvents = true }
                defer { for panel in panels { panel.ignoresMouseEvents = false } }
                for point in points {
                    var item: AXUIElement?
                    if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y),
                                                        &item) == .success, let item {
                        try check(item)
                        if let parent = element(item, kAXParentAttribute) { try check(parent) }
                        try Task.checkCancellation()
                        // AX hit-testing can still name a mouse-transparent panel.
                        var pid: pid_t = 0
                        let overlay = !panels.isEmpty && (AXUIElementGetPid(item, &pid) != .success || pid == getpid())
                        // A background AX focus change alone would send the next key to another app.
                        let sameApp = AXUIElementGetPid(item, &pid) == .success && pid == owner
                        if sameApp, !overlay, case .click(_, _, "left", 1)? = action, try directClick(item) { return }
                    }
                }
                try Task.checkCancellation()
                let command = IncomingCommand(cmdId: UUID().uuidString, line: wire, frameSeq: 0,
                                              mode: "live", displayId: Int(display))
                let outcome = await executor.execute(command: command, frameSize: size, displayId: display)
                try Task.checkCancellation()
                guard outcome.ok else { throw Problem("系统未确认桌面操作，请核对后继续。") }
                if let move {
                    let until = ContinuousClock.now + .milliseconds(250)
                    while !atCursor(move) {
                        guard ContinuousClock.now < until else { throw Problem("未确认指针位置，请核对桌面。") }
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
            }
        }
    }
}
