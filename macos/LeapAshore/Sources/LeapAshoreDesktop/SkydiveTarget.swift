import AppKit
import ApplicationServices
import CryptoKit
import ScreenCaptureKit

struct SkydiveFrame {
    let jpeg: Data
    let width: Int
    let height: Int
    let bounds: CGRect
    let at: ContinuousClock.Instant
    let layout: [UInt8]
    var surfaces = [SkydiveSurface]()
    var priorSurfaces: [SkydiveSurface]?

    /// Reject changed text, scrolling and navigation while a remote decision was in flight.
    /// A blinking insertion point can affect a few samples without changing the field.
    static func matches(_ before: [UInt8], _ after: [UInt8]) -> Bool {
        guard !before.isEmpty, before.count == after.count else { return false }
        var changed = 0
        for (a, b) in zip(before, after) where abs(Int(a) - Int(b)) > 28 {
            changed += 1
            if changed > 10 { return false }
        }
        return true
    }

    static func sample(_ image: CGImage) -> [UInt8]? {
        let width = 192, height = 144
        var pixels = [UInt8](repeating: 0, count: width * height)
        let success = pixels.withUnsafeMutableBytes { data in
            guard let context = CGContext(data: data.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return success ? pixels : nil
    }
}

/// The application under one model-selected desktop point. The user need not activate it first.
@MainActor final class SkydiveTarget {
    let windowID: CGWindowID
    let pid: pid_t
    private let window: SCWindow
    private let app: NSRunningApplication
    private let ax: AXUIElement
    private var bound: AXUIElement?
    private var selected: AXUIElement?
    private var originalValue: String?
    private var originalFrame: CGRect?
    private var originalPoint: CGPoint?
    private var requiresBlank = false
    private var edits: [(field: AXUIElement, value: Data)] = []
    private var boundPage: [String]?
    private let ephemeral = UUID().uuidString
    private var stopped = false
    private let changed = Problem("目标内容或位置有变化，已暂停。")
    private let restricted = Problem("只能自动填写普通可编辑文本框。这一步请由本人操作。")

    init(_ window: SCWindow) throws {
        guard window.windowLayer == 0, window.isOnScreen, let pid = window.owningApplication?.processID,
            pid > 0, pid != getpid(), let process = NSRunningApplication(processIdentifier: pid)
        else { throw Problem("这里暂时无法操作。") }
        self.window = window
        self.windowID = window.windowID
        self.pid = pid
        self.app = process
        self.ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.35)
    }

    func release() {
        stopped = true
        clearSelection()
        edits.removeAll()
        bound = nil
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }
    private func element(_ source: AXUIElement, _ key: String) -> AXUIElement? {
        guard let raw = attribute(source, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
    private func checked(_ source: AXUIElement, _ key: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(source, key as CFString, &value) {
        case .success: return value
        case .attributeUnsupported, .noValue: return nil
        default: throw changed
        }
    }
    private func focusedElement() throws -> AXUIElement? {
        guard let raw = try checked(ax, kAXFocusedUIElementAttribute) else { return nil }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw changed }
        return (raw as! AXUIElement)
    }
    private func axBounds(_ item: AXUIElement) -> CGRect? {
        var position = CGPoint.zero
        var size = CGSize.zero
        guard let p = attribute(item, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(item, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &position),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func canObserve() throws {
        guard !stopped, AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw Problem("请在系统设置中允许鱼跃彼岸使用屏幕录制和辅助功能。")
        }
        guard !app.isTerminated, !app.isHidden, app.isActive else {
            throw Problem("目标应用已经切换。")
        }
        if let focused = try focusedElement(),
           try checked(focused, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
           checked(focused, "AXProtectedContent") as? Bool == true {
            throw Problem("请先由本人完成私密输入并离开该字段。")
        }
    }

    private func bounds() throws -> CGRect {
        try canObserve()
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
                as? [[String: Any]],
            let row = windows.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == pid
                && ($0[kCGWindowLayer as String] as? Int) == 0
                && ($0[kCGWindowNumber as String] as? UInt32) == windowID }),
            row[kCGWindowIsOnscreen as String] as? Bool == true,
            let values = row[kCGWindowBounds as String] as? [String: Any],
            let rect = CGRect(dictionaryRepresentation: values as CFDictionary),
            rect.width >= 80, rect.height >= 60, rect == window.frame,
            let front = element(ax, kAXFocusedWindowAttribute), let frame = axBounds(front),
            abs(frame.minX - rect.minX) <= 1, abs(frame.minY - rect.minY) <= 1,
            abs(frame.width - rect.width) <= 1, abs(frame.height - rect.height) <= 1,
            bound.map({ CFEqual($0, front) }) ?? true
        else { throw changed }
        let title = row[kCGWindowName as String] as? String ?? ""
        if let chosen = window.title, !chosen.isEmpty && title != chosen { throw changed }
        let page = [title, try checked(front, kAXTitleAttribute) as? String ?? "",
                    try checked(front, kAXDocumentAttribute) as? String ?? ""]
        if let boundPage, boundPage != page { throw changed }
        boundPage = page
        bound = front
        return rect
    }

    func activate() async throws {
        try Task.checkCancellation()
        guard !stopped, !app.isTerminated else { throw changed }
        if !app.isActive {
            if NSApp?.isActive == true { NSApp.yieldActivation(to: app) }
            _ = app.activate(options: [])
        }
        let until = ContinuousClock.now + .seconds(2)
        var raised = false
        while ContinuousClock.now < until {
            try Task.checkCancellation()
            guard !stopped, !app.isTerminated else { throw changed }
            if app.isActive, !app.isHidden {
                // An activation notification can arrive before AXFocusedWindow.
                if let front = element(ax, kAXFocusedWindowAttribute), let frame = axBounds(front),
                   abs(frame.minX - window.frame.minX) <= 1, abs(frame.minY - window.frame.minY) <= 1,
                   abs(frame.width - window.frame.width) <= 1, abs(frame.height - window.frame.height) <= 1,
                   bound.map({ CFEqual($0, front) }) ?? true {
                    _ = try bounds()
                    return
                }
                if !raised, let all = attribute(ax, kAXWindowsAttribute) as? [AXUIElement] {
                    let matches = all.filter { candidate in
                        axBounds(candidate) == window.frame && (bound.map { CFEqual(candidate, $0) } ?? true)
                    }
                    if matches.count == 1 {
                        raised = true
                        AXUIElementPerformAction(matches[0], kAXRaiseAction as CFString)
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw changed
    }

    private func clearSelection() {
        selected = nil
        originalValue = nil
        originalFrame = nil
        originalPoint = nil
        requiresBlank = false
    }

    // A browser may hit-test the static text inside its editable control.
    // Never walk through a button, link, or another interactive control.
    private func field(at point: CGPoint) throws -> AXUIElement {
        var item: AXUIElement?
        guard AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &item) == .success
        else { throw restricted }
        for _ in 0..<6 {
            guard let current = item, let role = attribute(current, kAXRoleAttribute) as? String else { break }
            if [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) {
                try requireField(current)
                guard axBounds(current)?.contains(point) == true else { throw changed }
                return current
            }
            guard role == kAXStaticTextRole || role == kAXGroupRole else { break }
            item = element(current, kAXParentAttribute)
        }
        throw restricted
    }

    private func setFocus(_ field: AXUIElement) throws {
        if !isFocused(field) {
            guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            else { throw restricted }
        }
        guard isFocused(field) else { throw changed }
    }

    /// Position the actual cursor, then re-resolve the same text control after hover.
    /// Setting AXFocused cannot press a button or dispatch Return.
    func focus(at point: CGPoint) throws {
        clearSelection()
        let box = try bounds()
        guard box.contains(point) else { throw changed }
        let field = try self.field(at: point)
        let before = try value(of: field)
        try SkydiveBrowser.move(to: point)
        guard CFEqual(field, try self.field(at: point)), try bounds() == box else { throw changed }
        try setFocus(field)
        guard try bounds() == box, let frame = axBounds(field), frame.contains(point),
              try value(of: field).utf8.elementsEqual(before.utf8) else { throw changed }
        selected = field
        originalValue = before
        originalFrame = frame
        originalPoint = point
        requiresBlank = needsBlank(field)
    }

    nonisolated static func plainText(role: String?, subrole: String?, input: String?, content: String?) -> Bool {
        guard let role, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              [nil, kAXUnknownSubrole, "AXTextEntryArea", kAXSearchFieldSubrole].contains(subrole),
              ["", "text", "search", "url", "email", "tel", "number"].contains(input?.lowercased() ?? "")
        else { return false }
        return !["password", "newpassword", "onetimecode", "creditcardnumber", "creditcardsecuritycode"]
            .contains(content?.lowercased() ?? "")
    }

    /// Reading a missing optional AX attribute is normal. Other AX failures cannot
    /// establish that a control is safe or belongs to the requested window.
    static func editable(_ field: AXUIElement, in window: AXUIElement, pid: pid_t) -> Bool {
        var failed = false
        func read(_ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(field, key as CFString, &value) {
            case .success: return value
            case .attributeUnsupported, .noValue: return nil
            default: failed = true; return nil
            }
        }
        var writable = DarwinBoolean(false)
        var owner: pid_t = 0
        guard let parent = read(kAXWindowAttribute), CFEqual(parent, window),
              AXUIElementGetPid(field, &owner) == .success, owner == pid,
              plainText(role: read(kAXRoleAttribute) as? String, subrole: read(kAXSubroleAttribute) as? String,
                        input: read("AXDOMInputType") as? String, content: read("AXTextContentType") as? String),
              read("AXProtectedContent") as? Bool != true,
              read(kAXEnabledAttribute) as? Bool == true, !failed,
              AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &writable) == .success,
              writable.boolValue else { return false }
        return true
    }

    private func requireField(_ field: AXUIElement) throws {
        guard let bound, Self.editable(field, in: bound, pid: pid) else { throw restricted }
    }

    private func needsBlank(_ field: AXUIElement) -> Bool {
        if attribute(field, kAXRoleAttribute) as? String == kAXComboBoxRole || SkydiveBrowser.isNewTabInput(field) {
            return true
        }
        guard SkydiveBrowser.isDefault(app) else { return false }
        var item = element(field, kAXParentAttribute)
        for _ in 0..<32 {
            guard let parent = item, let role = attribute(parent, kAXRoleAttribute) as? String else { break }
            if role == "AXWebArea" { return false }
            if role == kAXWindowRole || role == kAXToolbarRole { break }
            item = element(parent, kAXParentAttribute)
        }
        return true
    }

    nonisolated static func canFill(original: String, current: String, requiresBlank: Bool) -> Bool {
        original.utf8.elementsEqual(current.utf8) && (!requiresBlank || current.isEmpty)
    }

    private func isFocused(_ field: AXUIElement) -> Bool {
        guard let focused = element(ax, kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(field, focused)
    }
    private func value(of field: AXUIElement) throws -> String {
        guard let text = attribute(field, kAXValueAttribute) as? String else { throw restricted }
        return text
    }
    func readFocused() throws -> String {
        try inspectFocused().value
    }
    func inspectFocused() throws -> (id: Data, value: String) {
        _ = try bounds()
        guard let field = try focusedElement() else { throw changed }
        try requireField(field)
        let id = try identity(of: field)
        let value = try value(of: field)
        guard isFocused(field) else { throw changed }
        return (id, value)
    }
    /// When a control has no usable identity, only the same live selection can verify it.
    /// The journal receives a digest, never the page address or control metadata.
    func identity(of field: AXUIElement) throws -> Data {
        let box = try bounds()
        guard let frame = axBounds(field), let boundPage, isFocused(field),
              let role = try checked(field, kAXRoleAttribute) as? String else { throw changed }
        let identifier = try checked(field, kAXIdentifierAttribute) as? String ?? ""
        let description = try checked(field, kAXDescriptionAttribute) as? String ?? ""
        let document = try checked(field, "AXDOMIdentifier") as? String ?? ""
        let session = app.launchDate.map { String($0.timeIntervalSince1970) } ?? ephemeral
        let control = [identifier, description, document]
        let scope = control.allSatisfy(\.isEmpty) ? ephemeral : session
        let rect = frame.offsetBy(dx: -box.minX, dy: -box.minY)
        let parts = [scope, role, NSStringFromRect(rect)] + boundPage + control
        return Data(SHA256.hash(data: try JSONEncoder().encode(parts)))
    }
    var selectionCenter: CGPoint? {
        guard let selected, let rect = axBounds(selected) else { return nil }
        return CGPoint(x: rect.midX, y: rect.midY)
    }
    func prepareFill() throws -> AXUIElement {
        _ = try bounds()
        guard let selected, let originalValue, let originalPoint, let originalFrame,
              axBounds(selected) == originalFrame, CFEqual(try field(at: originalPoint), selected),
              !edits.contains(where: { CFEqual($0.field, selected) }) else { throw changed }
        try requireField(selected)
        let blank = requiresBlank || needsBlank(selected)
        if blank && !originalValue.isEmpty { throw Problem("地址栏或组合输入框已有内容，未覆盖。") }
        guard Self.canFill(original: originalValue, current: try value(of: selected), requiresBlank: blank)
        else { throw changed }
        try setFocus(selected)
        _ = try bounds()
        guard axBounds(selected) == originalFrame, isFocused(selected),
              Self.canFill(original: originalValue, current: try value(of: selected), requiresBlank: blank)
        else { throw changed }
        return selected
    }
    /// A thumbnail check cannot detect a single changed character. Re-read every live
    /// control before reporting completion, even when the model judged the screenshot OK.
    func verifyChanges() throws {
        for edit in edits {
            try requireField(edit.field)
            let value = try value(of: edit.field)
            guard Data(SHA256.hash(data: Data(value.utf8))) == edit.value else {
                throw Problem("刚才填写的内容已有变化，请核实后继续。未覆盖你的修改。")
            }
        }
    }
    func fill(_ text: String, in field: AXUIElement) throws -> String {
        guard CFEqual(try prepareFill(), field) else { throw changed }
        defer { clearSelection() }
        let current = try value(of: field)
        guard let originalValue, Self.canFill(original: originalValue, current: current, requiresBlank: requiresBlank)
        else { throw changed }
        if !current.utf8.elementsEqual(text.utf8) {
            guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success
            else { throw Problem("文本框未确认写入，请本人核实。") }
        }
        _ = try bounds()
        guard isFocused(field) else { throw changed }
        let readback = try value(of: field)
        if readback.utf8.elementsEqual(text.utf8) {
            edits.append((field, Data(SHA256.hash(data: Data(text.utf8)))))
        }
        return readback
    }
    /// Only used after the independent save-only decision. Resolve the exact named
    /// non-default button again immediately before dispatch. No coordinate click or Return.
    func draftButton(at point: CGPoint, label: String) throws -> AXUIElement {
        let box = try bounds()
        let denied = Problem("无法确认这是单独保存草稿的按钮。请本人操作。")
        var item: AXUIElement?
        guard let bound, box.contains(point),
              AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &item) == .success,
              let button = item, axBounds(button)?.contains(point) == true,
              attribute(button, kAXRoleAttribute) as? String == kAXButtonRole,
              attribute(button, kAXEnabledAttribute) as? Bool == true,
              let parent = element(button, kAXWindowAttribute), CFEqual(parent, bound),
              (try checked(button, "AXDOMInputType") as? String)?.lowercased() != "submit" else { throw denied }
        let title = (attribute(button, kAXTitleAttribute) as? String)?.trim ?? ""
        let description = (attribute(button, kAXDescriptionAttribute) as? String)?.trim ?? ""
        guard !label.trim.isEmpty, label.trim == (title.isEmpty ? description : title) else { throw denied }
        for attribute in [kAXDefaultButtonAttribute, kAXCancelButtonAttribute] {
            if let disallowed = element(bound, attribute), CFEqual(disallowed, button) { throw denied }
        }
        return button
    }

    func saveDraft(_ button: AXUIElement, at point: CGPoint, label: String) throws {
        guard CFEqual(try draftButton(at: point, label: label), button),
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw Problem("保存结果仍待核实。")
        }
    }

    func scroll(_ pixels: Int, at point: CGPoint) throws {
        let box = try bounds()
        clearSelection()
        var item: AXUIElement?
        guard box.contains(point), AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &item) == .success else {
            throw changed
        }
        for _ in 0..<12 {
            guard let current = item, let bound, let parent = element(current, kAXWindowAttribute), CFEqual(parent, bound)
            else { break }
            if let bar = element(current, kAXVerticalScrollBarAttribute),
               let barWindow = element(bar, kAXWindowAttribute), CFEqual(barWindow, bound),
               attribute(bar, kAXRoleAttribute) as? String == kAXScrollBarRole,
               let now = attribute(bar, kAXValueAttribute) as? Double, (0...1).contains(now) {
                // Accessibility scroll bars expose a normalized value. Keep each movement
                // bounded even if the application doesn't report the document height.
                let height = axBounds(current)?.height ?? box.height
                let content = (attribute(current, kAXContentsAttribute) as? [AXUIElement])?.first
                let travel = (content.flatMap(axBounds)?.height ?? height) - height
                let distance = Double(pixels) / (travel > 0 ? travel : max(1, height * 6))
                let next = max(0, min(1, now + max(-0.25, min(0.25, distance))))
                guard next != now, try bounds() == box,
                      AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: next)) == .success,
                      let observed = attribute(bar, kAXValueAttribute) as? Double, (observed - now) * distance > 0
                else { break }
                return
            }
            item = element(current, kAXParentAttribute)
        }
        throw Problem("没有找到可安全滚动的区域，请接管滚动后继续。")
    }
}
