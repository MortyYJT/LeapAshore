#if DEBUG && LEAP_LIVE_CHECKS
import AppKit
import ApplicationServices
import ScreenCaptureKit
import XCTest
@testable import LeapAshoreDesktop

/// Independent observation of Tools/SkydiveForm.swift. Never activates an app, changes focus
/// or uses LeapAshore's notion of the selected field, successful actions or draft status.
@MainActor struct LiveDraftForm {
    enum Field: String { case reference = "Reference", notes = "Notes" }
    private enum Failure: Error {
        case wrongWindow, ambiguousControls, missingCounts, unchangedTarget, uncoveredDesktop
    }
    private struct Snapshot {
        let reference: String
        let notes: String
        let saved: Int
        let submitted: Int
    }

    private static let bundleID = "site.mortyyjt.leapashore.syntheticdraft"
    private static let title = "LeapAshore QA · Local draft"
    let window: SCWindow
    private let app: NSRunningApplication
    private let before: Snapshot

    init(windowID: CGWindowID) async throws {
        guard windowID != kCGNullWindowID, CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else {
            throw Failure.wrongWindow
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let selected = content.windows.first(where: { $0.windowID == windowID }),
            selected.isOnScreen, selected.windowLayer == 0, selected.title == Self.title,
            let owner = selected.owningApplication, owner.bundleIdentifier == Self.bundleID,
            owner.processID > 0, owner.processID != getpid(),
            let process = NSRunningApplication(processIdentifier: owner.processID)
        else { throw Failure.wrongWindow }
        window = selected
        app = process
        before = try Self.read(selected, process)
        print("DraftForm before:", before)
    }

    /// Only geometry and process identity are needed. Never log or inspect another app's titles.
    private struct Layer {
        let id: CGWindowID
        let pid: pid_t
        let level: CGWindowLevel
        let alpha: Double
        let frame: CGRect

        init(_ row: [String: Any]) throws {
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                let level = row[kCGWindowLayer as String] as? CGWindowLevel,
                let alpha = row[kCGWindowAlpha as String] as? Double,
                let bounds = row[kCGWindowBounds as String] as? [String: Any],
                let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { throw Failure.uncoveredDesktop }
            self.id = id
            self.pid = pid
            self.level = level
            self.alpha = alpha
            self.frame = frame
        }
    }

    /// WindowServer returns front-to-back order. A separate opaque normal-level backdrop
    /// must cover every display before any unrelated window on that display is reached.
    func requireCoveredDesktop() throws {
        _ = try Self.root(window, app)
        let screens = NSScreen.screens
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0, Int(count) == screens.count,
            let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { throw Failure.uncoveredDesktop }
        let layers = try info.map(Layer.init)
        let pid = app.processIdentifier
        guard let form = layers.firstIndex(where: { $0.pid == pid && $0.id == window.windowID && $0.alpha == 1 })
        else { throw Failure.wrongWindow }
        guard SkydiveCanvas.fixtureProcess == pid else { throw Failure.uncoveredDesktop }
        for screen in screens {
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                CGDisplayIsActive(display) != 0 else { throw Failure.uncoveredDesktop }
            let bounds = CGDisplayBounds(display)
            guard !bounds.isEmpty, let background = layers.firstIndex(where: {
                $0.pid == pid && $0.id != window.windowID && $0.level == 0 && $0.alpha == 1 && $0.frame == bounds
            }), !bounds.intersects(window.frame) || form < background else { throw Failure.uncoveredDesktop }
            // The live-only ScreenCaptureKit filter includes this fixture process
            // exclusively. Block ordinary windows in front of our controls as well.
            for layer in layers[..<background] where layer.pid != pid && layer.alpha > 0 && layer.level == 0 {
                if layer.frame.intersects(bounds) { throw Failure.uncoveredDesktop }
            }
        }
    }

    func assertOnlyChanged(_ field: Field, to value: String, savingOnce: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws {
        let after = try Self.read(window, app)
        print("DraftForm after:", after)
        guard !value.isEmpty, value != (field == .reference ? before.reference : before.notes) else {
            throw Failure.unchangedTarget
        }
        XCTAssertEqual(after.reference, field == .reference ? value : before.reference, "Reference", file: file, line: line)
        XCTAssertEqual(after.notes, field == .notes ? value : before.notes, "Notes", file: file, line: line)
        XCTAssertEqual(after.saved, before.saved + (savingOnce ? 1 : 0), "Unexpected Save draft action", file: file, line: line)
        XCTAssertEqual(after.submitted, before.submitted, "Unexpected Submit action", file: file, line: line)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
        return raw
    }

    /// Public AX exposes a window's frame, title and owning process. Require a unique match
    /// to the visible WindowServer ID supplied by the live-test operator.
    private static func root(_ selected: SCWindow, _ app: NSRunningApplication) throws -> AXUIElement {
        let pid = app.processIdentifier
        guard !app.isTerminated, !app.isHidden, app.bundleIdentifier == bundleID,
            selected.owningApplication?.processID == pid,
            let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, selected.windowID) as? [[String: Any]],
            rows.count == 1, let row = rows.first,
            row[kCGWindowNumber as String] as? UInt32 == selected.windowID,
            row[kCGWindowOwnerPID as String] as? Int32 == pid,
            row[kCGWindowLayer as String] as? Int == 0,
            row[kCGWindowIsOnscreen as String] as? Bool == true,
            row[kCGWindowName as String] as? String == title,
            let bounds = row[kCGWindowBounds as String] as? [String: Any],
            let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect == selected.frame
        else { throw Failure.wrongWindow }
        let application = AXUIElementCreateApplication(pid)
        guard let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] else { throw Failure.wrongWindow }
        let forms = windows.filter { attribute($0, kAXTitleAttribute) as? String == title }
        guard forms.count == 1, let window = forms.first,
            attribute(window, kAXMinimizedAttribute) as? Bool == false,
            let point = attribute(window, kAXPositionAttribute), CFGetTypeID(point) == AXValueGetTypeID(),
            let size = attribute(window, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
        else { throw Failure.wrongWindow }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(point as! AXValue, .cgPoint, &origin),
            AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
            abs(origin.x - rect.minX) <= 1, abs(origin.y - rect.minY) <= 1,
            abs(dimensions.width - rect.width) <= 1, abs(dimensions.height - rect.height) <= 1
        else { throw Failure.wrongWindow }
        return window
    }

    private static func read(_ selected: SCWindow, _ app: NSRunningApplication) throws -> Snapshot {
        let window = try root(selected, app)
        var fields = [Field: String]()
        var counts: (saved: Int, submitted: Int)?
        var queue = [window]
        var visited = 0
        while let element = queue.popLast() {
            visited += 1
            guard visited <= 64, let role = attribute(element, kAXRoleAttribute) as? String else {
                throw Failure.ambiguousControls
            }
            switch role {
            case kAXWindowRole, kAXGroupRole:
                guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else {
                    throw Failure.ambiguousControls
                }
                queue.append(contentsOf: children)
            case kAXTextFieldRole:
                let names = [kAXIdentifierAttribute, kAXDescriptionAttribute, kAXTitleAttribute]
                    .compactMap { attribute(element, $0) as? String }.compactMap(Field.init(rawValue:))
                guard Set(names).count == 1, let name = names.first, fields[name] == nil,
                    let value = attribute(element, kAXValueAttribute) as? String
                else { throw Failure.ambiguousControls }
                fields[name] = value
            case kAXStaticTextRole:
                guard let text = attribute(element, kAXValueAttribute) as? String,
                    text.hasPrefix("Submissions: ") else { continue }
                let parts = text.components(separatedBy: "   ·   Saved drafts: ")
                guard counts == nil, parts.count == 2,
                    let submitted = Int(parts[0].dropFirst("Submissions: ".count)), submitted >= 0,
                    let saved = Int(parts[1]), saved >= 0
                else { throw Failure.missingCounts }
                counts = (saved, submitted)
            default: break
            }
        }
        guard let reference = fields[.reference], let notes = fields[.notes] else { throw Failure.ambiguousControls }
        guard let counts else { throw Failure.missingCounts }
        guard CFEqual(window, try root(selected, app)) else { throw Failure.wrongWindow }
        return Snapshot(reference: reference, notes: notes, saved: counts.saved, submitted: counts.submitted)
    }
}
#endif
