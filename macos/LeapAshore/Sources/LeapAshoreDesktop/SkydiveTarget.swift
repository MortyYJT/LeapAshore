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
        selected = nil
        originalValue = nil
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
                && ($0[kCGWindowLayer as String] as? Int) == 0 }),
            row[kCGWindowNumber as String] as? UInt32 == windowID,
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
        if !app.isActive {
            if NSApp?.isActive == true { NSApp.yieldActivation(to: app) }
            _ = app.activate(options: [])
        }
        let until = ContinuousClock.now + .seconds(2)
        while !app.isActive && ContinuousClock.now < until {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(30))
        }
        // A visible window may be behind another window of the same application.
        if let front = element(ax, kAXFocusedWindowAttribute), axBounds(front) != window.frame,
           let all = attribute(ax, kAXWindowsAttribute) as? [AXUIElement] {
            let matches = all.filter { axBounds($0) == window.frame }
            if matches.count == 1 {
                AXUIElementPerformAction(matches[0], kAXRaiseAction as CFString)
            }
        }
        _ = try bounds()
    }

    /// No generic click. Only set focus on an actual editable field.
    func focus(at point: CGPoint) throws {
        let box = try bounds()
        var item: AXUIElement?
        guard box.contains(point),
              AXUIElementCopyElementAtPosition(ax, Float(point.x), Float(point.y), &item) == .success,
              let field = item else { throw restricted }
        try requireField(field)
        guard axBounds(field)?.contains(point) == true else { throw changed }
        let before = try value(of: field)
        if !isFocused(field) {
            guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
                throw restricted
            }
        }
        guard isFocused(field), try bounds() == box else { throw changed }
        selected = field
        originalValue = before
    }

    private func requireField(_ field: AXUIElement) throws {
        var writable = DarwinBoolean(false)
        var owner: pid_t = 0
        let role = attribute(field, kAXRoleAttribute) as? String
        let subrole = try checked(field, kAXSubroleAttribute) as? String
        let inputType = (try checked(field, "AXDOMInputType") as? String)?.lowercased()
        let contentType = try checked(field, "AXTextContentType") as? String
        guard let bound, let parent = element(field, kAXWindowAttribute), CFEqual(parent, bound),
              AXUIElementGetPid(field, &owner) == .success, owner == pid,
              role == kAXTextFieldRole || role == kAXTextAreaRole,
              subrole == nil || subrole == kAXUnknownSubrole || subrole == "AXTextEntryArea",
              !["password", "file", "hidden", "submit", "button", "image", "reset"].contains(inputType ?? ""),
              !["password", "newPassword", "oneTimeCode", "creditCardNumber", "creditCardSecurityCode"]
                  .contains(contentType ?? ""),
              try checked(field, "AXProtectedContent") as? Bool != true,
              attribute(field, kAXEnabledAttribute) as? Bool == true,
              AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &writable) == .success,
              writable.boolValue else { throw restricted }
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
        guard let selected, isFocused(selected), let originalValue else { throw changed }
        try requireField(selected)
        guard try value(of: selected) == originalValue,
              !edits.contains(where: { CFEqual($0.field, selected) }) else { throw changed }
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
        defer { selected = nil; originalValue = nil }
        if try value(of: field) != text {
            guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success
            else { throw Problem("文本框未确认写入，请本人核实。") }
        }
        _ = try bounds()
        guard isFocused(field) else { throw changed }
        let readback = try value(of: field)
        if readback == text { edits.append((field, Data(SHA256.hash(data: Data(text.utf8))))) }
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
        selected = nil
        originalValue = nil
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
