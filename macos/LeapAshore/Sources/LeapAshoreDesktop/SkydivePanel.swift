import AppKit
import SwiftUI

struct SkydivePanel: View {
    let m: Workspace
    let resize: (CGFloat) -> Void
    @FocusState private var editing: Bool
    @State private var showingGoal = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var state: SkydiveState { m.skydive }
    private var voice: SkydiveSpeech { state.speech }
    private var speaking: Bool { voice.active || voice.speaking }
    private var away: Bool { !state.phase.ended && !state.inOriginalThread(m) }
    private var acceptsInput: Bool { !state.phase.ended && !state.recoveryBlocked && !away }
    private var needsAccess: Bool { !state.screenAllowed || !state.accessibilityAllowed }

    var body: some View {
        @Bindable var state = state
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SkydiveMark().padding(.horizontal, 3)
                if acceptsInput {
                    if speaking { listening } else { field }
                    modeSwitch
                    if !speaking && !state.phase.executing { send }
                } else {
                    Text(heading).type(15, .medium).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if speaking { interrupt }
                }
                more
                Button { state.closePanel() } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(SkydiveToolStyle()).help("关闭浮条并停止听写")
                    .accessibilityLabel("关闭浮条").qa("skydive-close")
            }.frame(minHeight: 32)
            footer
            if expanded {
                SkydivePanelDetails(m: m, showingGoal: showingGoal)
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 9)
        .frame(width: SkydivePanelWindow.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.float.opacity(opaque ? 1 : 0.83), in: shape)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(Color.border, lineWidth: 0.8).allowsHitTesting(false))
        .foregroundStyle(Color.ink).tint(Color.ink)
        .preferredColorScheme(m.colorScheme)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resize($0) }
        .sheet(isPresented: $state.showingSettings) { SkydiveSettingsView(m: m) }
        .onChange(of: state.job?.id) { _, _ in showingGoal = false }
        .onChange(of: speaking) { _, active in if active { editing = false } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !m.testing { state.checkPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if !m.testing && needsAccess { state.checkPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            state.panelHidden()
        }
        .onExitCommand {
            if speaking { typeInstead() }
            else if state.phase.executing { state.pause() }
            else { state.closePanel() }
        }
    }

    private var heading: String {
        if away { return "委派已暂停" }
        if state.recoveryBlocked && !state.phase.ended { return "请本人核对上次操作" }
        if state.phase == .finished && state.uncertain { return "已结束，仍需核实" }
        return state.phase.label
    }

    private var hint: String {
        if !state.question.isEmpty { return "回答这个问题…" }
        if state.phase.executing { return "输入更正即可暂停…" }
        if state.job != nil { return "补充说明，或确认继续…" }
        return "想让我做什么？"
    }

    private var field: some View {
        @Bindable var state = state
        let stamp = state.generation
        func sendText() {
            guard state.generation == stamp, state.canSubmit(m), state.editor?.hasMarkedText() != true else { return }
            state.submit(m)
        }
        return TextField(hint, text: $state.draft, axis: .vertical)
            .textFieldStyle(.plain).lineLimit(1...3).type(15).focused($editing)
            .frame(minWidth: 90, maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .onSubmit { sendText() }
            .onKeyPress(keys: [.return], phases: .down) { press in
                guard !press.modifiers.contains(.shift), state.editor?.hasMarkedText() != true else { return .ignored }
                sendText()
                return .handled
            }.qa("skydive-input")
    }

    private func typeInstead() {
        state.startTyping(m)
        if acceptsInput { editing = true }
    }

    private var modeSwitch: some View {
        Button {
            if speaking { typeInstead() }
            else {
                guard state.editor?.hasMarkedText() != true else { return }
                editing = false
                state.toggleMicrophone(m)
            }
        } label: {
            Image(systemName: speaking ? "keyboard" : "mic")
        }.buttonStyle(SkydiveToolStyle(size: 16))
            .keyboardShortcut("d", modifiers: .command)
            .help(speaking ? "切换到键盘输入 (⌘D)" : "切换到语音输入 (⌘D)")
            .accessibilityLabel(speaking ? "切换到键盘输入" : "切换到语音输入")
            .qa("skydive-mic")
    }

    private var send: some View {
        let stamp = state.generation
        let resume = state.job != nil && state.question.isEmpty && state.draft.trim.isEmpty
        let title = state.uncertain ? "仅核实结果" : (resume ? "确认继续" : "发送")
        let enabled = state.canSubmit(m)
        return Button {
            guard state.generation == stamp, state.editor?.hasMarkedText() != true else { return }
            state.submit(m)
        } label: {
            if resume || state.uncertain {
                Text(title).font(.system(size: 12, weight: .medium)).fixedSize().padding(.horizontal, 10)
                    .frame(height: 28)
            } else {
                Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 28)
            }
        }.buttonStyle(.plain)
            .foregroundStyle(enabled ? Color.float : Color.dim)
            .background(enabled ? Color.ink : Color.current, in: Capsule())
            .disabled(!enabled).keyboardShortcut(.return, modifiers: .command)
            .help(title).accessibilityLabel(title).qa("skydive-send")
    }

    @ViewBuilder private var listening: some View {
        Button { typeInstead() } label: {
            HStack(spacing: 8) {
                if voice.speaking {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.sub)
                    Text("正在朗读").type(14)
                } else if voice.stage == .listening {
                    SkydiveWave(voice: voice)
                    Text(voice.preview.isEmpty ? "正在听…" : voice.preview)
                        .type(15).lineLimit(2).truncationMode(.head)
                } else {
                    ProgressView().controlSize(.small)
                    Text(voice.stage == .requesting ? "等待麦克风权限…" : "正在识别…").type(14)
                }
            }.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help("停止语音并改用文字").qa("skydive-listening")
        if voice.speaking { interrupt }
    }

    private var interrupt: some View {
        Button("打断") { state.startTyping(m) }
            .buttonStyle(Tap(.ghost, small: true)).help("立即停止朗读").qa("skydive-interrupt")
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if away {
                Button("回到原对话") {
                    guard let id = state.job?.id, let item = m.advisor.desktop.receipt(id) else { return }
                    m.advisor.desktop.select(m, item: item)
                }.buttonStyle(.plain).type(12, .medium, .attention)
                    .disabled(m.advisor.running || !m.advisor.desktop.deciding.isEmpty)
                    .qa("skydive-return")
            } else if state.phase == .pending {
                Button("重试回传结果") { state.retryReport(m) }
                    .buttonStyle(.plain).type(12, .medium, .attention).qa("skydive-retry-report")
            } else if state.phase == .finished {
                Button("继续说") { state.open(m) }
                    .buttonStyle(.plain).type(12, .medium, .attention).qa("skydive-new")
                Button("键盘输入") {
                    state.clearTask()
                    typeInstead()
                }.buttonStyle(.plain).type(12, .medium, .sub).qa("skydive-new-typing")
                if state.job?.thread != nil { Text("已回传原对话").type(12, .regular, .sub) }
            } else {
                status
            }
            Spacer(minLength: 0)
            if state.busy && !state.phase.ended {
                controls
            } else if state.phase == .ready {
                Text(speaking ? "⌘D  改用文字" : "⌘D  语音输入").type(11, .medium, .dim).fixedSize()
            }
        }.padding(.horizontal, 5).frame(minHeight: 20)
    }

    @ViewBuilder private var status: some View {
        if state.phase.executing || state.phase == .reporting {
            ProgressView().controlSize(.mini)
            let text = state.note.isEmpty ? state.phase.label : state.note
            Text(text).type(12, .regular, .sub).lineLimit(1).help(text)
        } else if needsAccess && !state.recoveryBlocked {
            Button { state.requestPermissions(m) } label: {
                Label("允许\(permissionTitle)", systemImage: "lock")
                    .type(12, .medium, .attention).lineLimit(1)
            }.buttonStyle(.plain).qa("skydive-permission")
            if state.phase == .ready { Text("桌面画面直发 OpenAI").type(11, .regular, .dim).lineLimit(1) }
        } else if state.phase == .ready {
            Label(state.panelObserveOnly ? "仅查看 · 桌面画面直发 OpenAI" : "桌面画面直发 OpenAI", systemImage: "display")
                .type(12, .regular, .sub).lineLimit(1)
        } else {
            Text(state.uncertain ? "待核实 · 不重复填写" : state.phase.label)
                .type(12, .medium, state.uncertain ? .caution : .sub).lineLimit(1)
        }
    }

    private var permissionTitle: String {
        if !state.screenAllowed && !state.accessibilityAllowed { return "屏幕录制和辅助功能" }
        return !state.screenAllowed ? "屏幕录制" : "辅助功能"
    }

    @ViewBuilder private var controls: some View {
        if state.phase.executing {
            Button { state.pause() } label: { Label("暂停", systemImage: "pause.fill") }
                .buttonStyle(SkydiveActionStyle()).qa("skydive-pause")
        }
        if !away && state.phase != .manual {
            Button {
                state.pause("已停止读取桌面。你可以操作电脑，完成后再确认继续。", manual: true)
            } label: { Label("接管", systemImage: "hand.raised") }
                .buttonStyle(SkydiveActionStyle()).help("我来操作").qa("skydive-takeover")
        }
        Button { state.end(m) } label: { Label("结束", systemImage: "stop.fill") }
            .buttonStyle(SkydiveActionStyle(color: .alert)).qa("skydive-stop")
    }

    private var more: some View {
        Menu {
            if state.job != nil {
                Button(showingGoal ? "收起任务说明" : "查看任务说明") { showingGoal.toggle() }
            } else {
                Toggle("仅查看", isOn: Binding(
                    get: { state.panelObserveOnly },
                    set: { value in
                        state.startTyping(m)
                        state.setObserveOnly(value, forCard: false, in: m)
                    }))
                Button("恢复上次中断的任务") {
                    state.startTyping(m)
                    state.recover(m)
                }.disabled(!state.draft.trim.isEmpty || !voice.preview.trim.isEmpty)
            }
            Divider()
            Menu("听写语言") {
                Picker("听写语言", selection: Binding(
                    get: { state.speechLanguage },
                    set: { value in
                        state.startTyping(m)
                        state.speechLanguage = value
                    })) {
                    Text("普通话").tag("zh-CN")
                    Text("英语").tag("en-US")
                }.pickerStyle(.inline)
            }
            Button("视觉服务…") {
                state.pauseForSettings()
                state.showingSettings = true
            }
            Button("检查系统权限") { state.checkPermissions() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 24, height: 28)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更多选项").accessibilityLabel("更多选项").qa("skydive-more")
    }

    private var expanded: Bool {
        showingGoal || !voice.error.isEmpty || (!away && !state.question.isEmpty)
            || (!state.note.isEmpty && !state.phase.executing && !away)
            || state.phase == .pending || state.phase == .manual && !away
    }
}
