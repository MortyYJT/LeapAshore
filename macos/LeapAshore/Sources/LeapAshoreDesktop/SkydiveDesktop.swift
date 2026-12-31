import AppKit
import ApplicationServices
import ScreenCaptureKit

/// Local, short-lived ownership at capture time. The model never sees window IDs.
struct SkydiveSurface: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let rect: CGRect
    let titleHash: Int

    static func visible() -> [Self] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let id = row[kCGWindowNumber as String] as? UInt32,
                  let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return Self(id: id, pid: pid, rect: rect, titleHash: (row[kCGWindowName as String] as? String ?? "").hashValue)
        }
    }
}

extension SkydiveFrame {
    func surface(at point: CGPoint) -> SkydiveSurface? {
        guard let chosen = surfaces.first(where: { $0.rect.contains(point) }) else { return nil }
        if let priorSurfaces, priorSurfaces.first(where: { $0.rect.contains(point) }) != chosen { return nil }
        return chosen
    }

    /// A moving clock, another app or an insertion point must not make the rest of the
    /// desktop unusable. Before a write, compare the neighbourhood the model pointed at.
    func matchesDesktop(_ other: SkydiveFrame, around point: CGPoint?) -> Bool {
        guard width == other.width, height == other.height, bounds == other.bounds,
              layout.count == 192 * 144, layout.count == other.layout.count else { return false }
        guard let point else {
            let changes = zip(layout, other.layout).lazy.filter { abs(Int($0) - Int($1)) > 28 }
            return Array(changes.prefix(420)).count < 420
        }
        guard bounds.contains(point), surface(at: point) == other.surface(at: point) else { return false }
        let x = Int(192 * (point.x - bounds.minX) / bounds.width)
        let y = Int(144 * (point.y - bounds.minY) / bounds.height)
        var before = [UInt8](), after = [UInt8]()
        for row in max(y - 5, 0)...min(y + 5, 143) {
            let range = (row * 192 + max(0, x - 11))..<(row * 192 + min(192, x + 12))
            before.append(contentsOf: layout[range])
            after.append(contentsOf: other.layout[range])
        }
        return SkydiveFrame.matches(before, after)
    }
}

/// Screens are observed as a single desktop. A window is bound only when an action
/// needs it. Text operations keep the same control from focus through readback.
@MainActor final class SkydiveDesktop {
    #if DEBUG && LEAP_LIVE_CHECKS
        static var checkTestScene: (() throws -> Void)?
    #endif
    private var stopped = false
    private var keyboard: SkydiveKeyboardTarget?
    private var targets = [CGWindowID: SkydiveTarget]()
    private(set) var selection: SkydiveTarget?
    private var changed: Problem { Problem("桌面内容有变化，已暂停。") }

    func release() {
        stopped = true
        keyboard = nil
        for target in targets.values { target.release() }
        targets.removeAll()
        selection = nil
    }

    private func check() throws {
        try Task.checkCancellation()
        guard !stopped, AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw Problem("需要屏幕录制和辅助功能权限。")
        }
    }

    func capture() async throws -> SkydiveFrame {
        try check()
        #if DEBUG && LEAP_LIVE_CHECKS
            try Self.checkTestScene?()
        #endif
        let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let before = SkydiveSurface.visible()
        var frame = try await SkydiveCanvas.capture()
        frame.surfaces = SkydiveSurface.visible()
        let target = SkydiveNative.keyboardTarget(surfaces: frame.surfaces)
        keyboard = target?.owner == owner ? target : nil
        if before != frame.surfaces { frame.priorSurfaces = before }
        #if DEBUG && LEAP_LIVE_CHECKS
            try Self.checkTestScene?()
        #endif
        try check()
        return frame
    }

    func validate(_ frame: SkydiveFrame) throws {
        try check()
        guard frame.at.duration(to: .now) < .seconds(100) else { throw changed }
    }

    func verifyCurrentView(_ frame: SkydiveFrame, around point: CGPoint? = nil) async throws {
        try validate(frame)
        let current = try await capture()
        guard frame.matchesDesktop(current, around: point) else { throw changed }
    }

    func plan(_ line: String, effect: SkydiveEffect, in frame: SkydiveFrame) async throws -> SkydiveNative.Action {
        try validate(frame)
        let action = try SkydiveNative.plan(line, in: frame.bounds)
        if case let .wire(_, _, _, points) = action {
            if points.isEmpty {
                guard let keyboard, let now = SkydiveNative.keyboardTarget(surfaces: SkydiveSurface.visible()),
                      keyboard.matches(now) else { throw Problem("输入目标已切换。") }
            } else if effect != .pointer {
                let current = try await capture()
                guard points.allSatisfy({ frame.matchesDesktop(current, around: $0) }) else { throw changed }
            }
        }
        return action
    }

    private func resolve(at point: CGPoint?, in frame: SkydiveFrame? = nil, windowID: CGWindowID? = nil, pid: pid_t? = nil) async throws -> SkydiveTarget {
        try check()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try check()
        let surfaces = SkydiveSurface.visible()
        let visible: SkydiveSurface
        if let point {
            guard let original = frame?.surface(at: point),
                  surfaces.first(where: { $0.rect.contains(point) }) == original else { throw changed }
            visible = original
        } else {
            guard let original = surfaces.first(where: { $0.id == windowID && $0.pid == pid }) else { throw changed }
            visible = original
        }
        let number = visible.id
        guard let window = content.windows.first(where: { $0.windowID == number }),
              let app = window.owningApplication, app.processID == visible.pid,
              window.isOnScreen, window.frame == visible.rect else { throw changed }
        guard app.processID != getpid() else { throw Problem("请把要操作的内容显示在桌面上。") }
        let target: SkydiveTarget
        if let known = targets[number], known.pid == app.processID {
            target = known
        } else {
            target = try SkydiveTarget(window)
            targets[number] = target
        }
        try await target.activate()
        try check()
        if let point, SkydiveSurface.visible().first(where: { $0.rect.contains(point) }) != visible { throw changed }
        return target
    }

    func recover(windowID: CGWindowID?, pid: pid_t?) async throws -> SkydiveTarget {
        guard let windowID, let pid else { throw changed }
        return try await resolve(at: nil, windowID: windowID, pid: pid)
    }

    func focus(_ point: CGPoint, in frame: SkydiveFrame) async throws {
        let target = try await resolve(at: point, in: frame)
        try target.focus(at: point)
        selection = target
    }

    func forgetSelection() { selection = nil }

    func draftTarget(at point: CGPoint, in frame: SkydiveFrame) async throws -> SkydiveTarget {
        selection = nil
        return try await resolve(at: point, in: frame)
    }

    func scroll(_ pixels: Int, at point: CGPoint, in frame: SkydiveFrame) async throws {
        selection = nil
        let target = try await resolve(at: point, in: frame)
        try target.scroll(pixels, at: point)
    }

    func verifyChanges() throws {
        try check()
        for target in targets.values { try target.verifyChanges() }
    }
}
