import AppKit
import MiniSkydiveKit
import SwiftUI

/// Typing can make the panel key without activating LeapAshore over another app.
@MainActor final class SkydivePanelWindow: NSPanel, NSWindowDelegate {
    static let width: CGFloat = 468
    private weak var workspace: Workspace?
    private var wantedHeight: CGFloat = 50
    private var escapeMonitors = [Any]()
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(m: Workspace) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 50),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "MiniSkydive"
        workspace = m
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
        let next = ceil(max(50, height))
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
        orderFrontRegardless()
    }

    static func isPauseKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.keyCode == 53, let cg = event.cgEvent else { return false }
        return cg.getIntegerValueField(.eventSourceUserData) != MiniSkydiveConstants.syntheticEventTag
    }

    func executing(_ running: Bool) {
        for monitor in escapeMonitors { NSEvent.removeMonitor(monitor) }
        escapeMonitors.removeAll()
        guard running, let m = workspace, !m.testing else { return }
        // A nonactivating panel can own the keyboard even with another app in front.
        // Relinquish that focus without activating a particular app or window.
        makeFirstResponder(nil)
        if isKeyWindow {
            orderOut(nil)
            orderFrontRegardless()
        }
        let pause: (NSEvent) -> Bool = { [weak self] event in
            guard Self.isPauseKey(event), let state = self?.workspace?.skydive,
                  state.phase.executing else { return false }
            state.pause()
            return true
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { pause($0) ? nil : $0 }) {
            escapeMonitors.append(local)
        }
        if m.skydive.accessibilityAllowed,
           let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ = pause($0) }) {
            escapeMonitors.append(global)
        }
    }

    // NSTextView normally consumes secondary clicks for its editing menu. Route
    // them here as well so the whole bar offers the same task controls.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.cgEvent?.getIntegerValueField(.eventSourceUserData) == MiniSkydiveConstants.syntheticEventTag {
            return
        }
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
            let m = workspace, let contentView, attachedSheet == nil
        {
            if m.skydive.speech.active && !m.skydive.phase.executing { m.skydive.startTyping(m) }
            NSMenu.popUpContextMenu(actions(m), with: event, for: contentView)
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let m = workspace, event.type == .keyDown, event.modifierFlags.contains(.command),
            !event.isARepeat, attachedSheet == nil, actions(m).performKeyEquivalent(with: event)
        { return true }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func invoke(_ item: NSMenuItem) {
        (item.representedObject as? () -> Void)?()
    }

    private func actions(_ m: Workspace) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let state = m.skydive
        let session = m.sessionID
        let job = state.job?.id
        let stamp = state.generation
        func add(_ title: String, _ key: String = "", shift: Bool = false, checked: Bool = false,
                 enabled: Bool = true, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(invoke(_:)), keyEquivalent: key)
            item.target = self
            item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
            item.isEnabled = enabled
            item.state = checked ? .on : .off
            let run: () -> Void = {
                guard session == m.sessionID, job == state.job?.id else { return }
                action()
            }
            item.representedObject = run
            menu.addItem(item)
        }
        if state.busy && !state.phase.ended {
            if !state.inOriginalThread(m) {
                add("回到原对话", "r", shift: true) {
                    if let job, let item = m.advisor.desktop.receipt(job) { m.advisor.desktop.select(m, item: item) }
                }
            } else {
                if state.phase.executing {
                    add("暂停", ".") { state.pause() }
                } else if state.canSubmit(m) {
                    add(state.uncertain ? "只读核实" : "确认继续", "\r") {
                        guard state.generation == stamp else { return }
                        state.submit(m)
                    }
                }
                if state.phase != .manual {
                    add("接管", "t", shift: true) { state.pause(manual: true) }
                } else if !state.recoveryBlocked && !state.uncertain {
                    add("指定材料与操作核对") { state.panelDetail = .handoff }
                }
                if state.canAskAdvisor(m) {
                    add("只把当前问题发给原顾问", "a", shift: true) {
                        guard state.generation == stamp else { return }
                        state.askAdvisor(m)
                    }
                }
                if state.canSubmit(m, usingReply: true) {
                    add("采用顾问答复并继续") {
                        guard state.generation == stamp else { return }
                        state.submit(m, usingReply: true)
                    }
                }
            }
            add("结束任务", "x", shift: true) { state.end(m) }
        } else if state.phase == .pending {
            add("仅补发结果") { state.retryReport(m) }
        }
        if state.job != nil {
            add("查看任务详情") { state.panelDetail = .task }
        }
        if !state.busy {
            add("仅查看", checked: state.panelObserveOnly) {
                if state.phase == .finished { state.clearTask() }
                state.setObserveOnly(!state.panelObserveOnly, forCard: false, in: m)
            }
            add("恢复上次中断的任务", enabled: state.draft.trim.isEmpty) { state.recover(m) }
        }
        menu.addItem(.separator())
        if !state.screenAllowed || !state.accessibilityAllowed {
            add(!state.screenAllowed ? "允许屏幕录制" : "允许辅助功能") { state.requestPermissions(m) }
        }
        add("普通话", checked: state.speechLanguage == "zh-CN") { state.speechLanguage = "zh-CN" }
        add("英语", checked: state.speechLanguage == "en-US") { state.speechLanguage = "en-US" }
        add("视觉服务…", ",") {
            state.pauseForSettings()
            state.showingSettings = true
        }
        return menu
    }

    func windowWillClose(_ notification: Notification) {
        executing(false)
        workspace?.skydive.panelClosed()
        contentView = nil
    }
}
