import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

@MainActor final class SkydivePanelWindow: NSPanel, NSWindowDelegate {
    private weak var state: SkydiveState?
    override var canBecomeKey: Bool { true }

    init(m: Workspace) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 436, height: 474),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered, defer: false)
        title = "MiniSkydive"
        state = m.skydive
        delegate = self
        isReleasedWhenClosed = false
        isRestorable = false
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: SkydivePanel(m: m))
        contentMinSize = NSSize(width: 396, height: 360)
        if let screen = NSApp.mainWindow?.screen ?? NSScreen.main {
            let room = screen.visibleFrame
            setFrameTopLeftPoint(NSPoint(x: max(room.minX, room.maxX - frame.width - 20), y: room.maxY - 20))
        }
    }

    func present(_ m: Workspace) {
        #if LEAP_UI_TEST
            if m.testing {
                setFrameOrigin(NSPoint(x: -12000, y: 0))
                orderBack(nil)
                return
            }
        #endif
        makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        state?.panelClosed()
        contentView = nil
    }
}

struct SkydiveWindowSelector: View {
    let m: Workspace
    var inPanel = false
    @State private var picking = false
    @State private var selectionStamp: UUID?
    @State private var selectionThread = ""
    @State private var configuring = false
    @State private var askedScreen = false
    @State private var askedAccess = false
    private var state: SkydiveState { m.skydive }
    private var target: SCWindow? { inPanel ? state.target : state.cardTarget }
    private var observeOnly: Bool { inPanel ? state.panelObserveOnly : state.cardObserveOnly }

    @ViewBuilder private var operationScope: some View {
        if inPanel && state.job != nil {
            Label(observeOnly ? "仅查看 · 本任务已锁定" : "可填写普通文本 · 本任务已锁定", systemImage: "lock")
                .type(12, .medium, .sub)
        } else {
            Picker("操作范围", selection: Binding(
                get: { observeOnly },
                set: { state.setObserveOnly($0, forCard: !inPanel, in: m) }
            )) {
                Text("仅查看").tag(true)
                Text("可填写普通文本").tag(false)
            }.labelsHidden().pickerStyle(.segmented).disabled(state.speech.active)
                .qa(inPanel ? "skydive-scope" : "advisor-skydive-scope")
        }
        if observeOnly {
            Text("只读取当前窗口画面，不定位、滚动或填写。要填写请另开任务。").bodyText(12)
        } else {
            Text("可定位、滚动和填写普通文本框。网站可能自动保存。").bodyText(12)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    state.pauseForSettings()
                    if inPanel { state.showingSettings = true } else { configuring = true }
                } label: {
                    HStack(spacing: 6) {
                        Icon("key.horizontal", 16)
                        Text(state.settings.model?.label ?? "配置视觉服务").type(13, .medium)
                        Icon("chevron.down", 12)
                    }
                }.buttonStyle(Tap(.ghost, small: true)).help("选择订阅或个人 API 密钥")
                    .qa("skydive-settings")
                Spacer(minLength: 0)
                if state.screenAllowed && state.accessibilityAllowed {
                    Label("系统权限已就绪", systemImage: "checkmark.shield").type(12, .regular, .sub)
                }
            }
            if !state.screenAllowed || !state.accessibilityAllowed {
                HStack(spacing: 10) {
                    if !state.screenAllowed {
                        Button(askedScreen ? "屏幕录制设置" : "允许屏幕录制") {
                            if askedScreen {
                                systemSettings("Privacy_ScreenCapture")
                            } else {
                                askedScreen = true
                                _ = CGRequestScreenCaptureAccess()
                            }
                            state.checkPermissions()
                        }.buttonStyle(Tap(.secondary, small: true))
                    }
                    if !state.accessibilityAllowed {
                        Button(askedAccess ? "辅助功能设置" : "允许辅助功能") {
                            if askedAccess {
                                systemSettings("Privacy_Accessibility")
                            } else {
                                askedAccess = true
                                let option = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                                _ = AXIsProcessTrustedWithOptions([option: true] as CFDictionary)
                            }
                            state.checkPermissions()
                        }.buttonStyle(Tap(.secondary, small: true))
                    }
                    Spacer(minLength: 0)
                    IconButton("arrow.clockwise", "重新检查权限") { state.checkPermissions() }
                }
                Text("需要这两项权限来识别所选窗口并排除受保护的输入框。如系统要求，请重启应用。")
                    .bodyText(12)
            }
            if !inPanel && m.route != .advisor {
                Button("在顾问页选择目标窗口") { m.navigate(.advisor) }.buttonStyle(Tap(.secondary, small: true))
            } else if state.screenAllowed {
                Button {
                    selectionStamp = state.generation
                    selectionThread = m.advisor.thread
                    picking = true
                } label: {
                    HStack(spacing: 8) {
                        Icon("macwindow", 17)
                        Text(target.map(windowLabel) ?? "选择目标窗口").type(13, .regular, target == nil ? .sub : .ink)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Icon("chevron.down", 13)
                    }.padding(.horizontal, 10).frame(height: 34).box(7, color: .border)
                }.buttonStyle(Tap(.row))
                    .disabled(state.phase.executing || state.speech.active || (!inPanel && state.busy)
                        || (inPanel && !state.inOriginalThread(m)))
                    .qa("skydive-select-window")
                    .popover(isPresented: $picking) {
                        SkydiveWindowChoices { window in
                            guard picking, let selectionStamp,
                                (inPanel && state.job?.thread == nil) || m.advisor.thread == selectionThread
                            else { return }
                            state.select(window, forCard: !inPanel, in: m, generation: selectionStamp)
                            picking = false
                        }
                    }
            }
            operationScope
            if !inPanel && (state.busy || state.independentInput) {
                Text(state.busy ? "请先完成或结束这台 Mac 上的当前任务。" : "请先处理独立面板里的输入，或关闭面板。")
                    .bodyText(12, .caution)
            }
        }
        .disabled(!inPanel && (state.busy || state.independentInput || !m.advisor.desktop.deciding.isEmpty))
        .sheet(isPresented: $configuring) { SkydiveSettingsView(m: m) }
        .onAppear { state.prepare(m) }
        .onChange(of: state.generation) { _, _ in picking = false }
        .onChange(of: m.sessionID) { _, _ in
            picking = false
            configuring = false
        }
        .onChange(of: m.advisor.thread) { _, _ in
            if !inPanel || state.job?.thread != nil {
                picking = false
                configuring = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.checkPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            state.checkPermissions()
        }
    }

    private func systemSettings(_ section: String) {
        if let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + section) {
            NSWorkspace.shared.open(link)
        }
    }
}

private func windowLabel(_ window: SCWindow) -> String {
    let title = window.title?.trim ?? ""
    let app = window.owningApplication?.applicationName ?? ""
    return app + " · " + (title.isEmpty ? "窗口 \(window.windowID)" : title)
}

/// Only local titles are fetched here. No thumbnails are taken before the user starts a task.
private struct SkydiveWindowChoices: View {
    let choose: (SCWindow) -> Void
    @State private var windows = [SCWindow]()
    @State private var loading = true
    @State private var message = ""
    @State private var revision = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("选择一个窗口").type(14, .semibold)
                Spacer()
                IconButton("arrow.clockwise", "刷新窗口") { revision = UUID() }.disabled(loading)
            }
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
            } else if !message.isEmpty {
                Text(message).bodyText(13)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(windows, id: \.windowID) { window in
                            Button {
                                choose(window)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(windowLabel(window)).type(13).lineLimit(2).truncationMode(.middle)
                                    Text(
                                        "\(Int(window.frame.width)) × \(Int(window.frame.height)) · 窗口 \(window.windowID)"
                                    )
                                    .type(11, .regular, .dim)
                                }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(Tap(.row))
                        }
                    }
                }.frame(height: min(CGFloat(windows.count) * 67, 320))
            }
        }.padding(14).frame(width: 340)
            .task(id: revision) {
                loading = true
                message = ""
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(
                        true, onScreenWindowsOnly: true)
                    guard !Task.isCancelled else { return }
                    windows = content.windows.filter { window in
                        guard let app = window.owningApplication else { return false }
                        return app.processID != ProcessInfo.processInfo.processIdentifier
                            && window.windowLayer == 0
                            && window.isOnScreen && !window.frame.isEmpty
                    }
                    if windows.isEmpty { message = "请先打开要操作的窗口，再刷新列表。" }
                } catch { message = "无法读取窗口列表，请检查屏幕录制权限。" }
                loading = false
            }
    }
}
