import AppKit
import SwiftUI

struct SkydivePanel: View {
    let m: Workspace
    @State private var language = "zh-CN"
    @State private var fullGoal = false
    @FocusState private var editing: Bool
    private var state: SkydiveState { m.skydive }
    private var voice: SkydiveSpeech { state.speech }
    private var delegated: Bool { state.job?.thread != nil }

    var body: some View {
        @Bindable var state = state
        VStack(alignment: .leading, spacing: 12) {
            header
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    progress
                    if state.phase == .manual, !state.uncertain, !state.recoveryBlocked,
                       state.inOriginalThread(m), let target = state.target {
                        SkydiveHandoff(m: m).id(target.windowID)
                    }
                    if let job = state.job, !job.instruction.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(job.instruction).type(13, .medium).lineLimit(fullGoal ? nil : 2)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            if fullGoal && !job.context.isEmpty {
                                Text(job.context.joined(separator: "\n\n")).bodyText(13).textSelection(.enabled)
                            }
                            if !job.context.isEmpty || job.instruction.count > 42 || job.instruction.contains("\n")
                            {
                                Button(fullGoal ? "收起任务说明" : "展开任务说明") { fullGoal.toggle() }
                                    .buttonStyle(Tap(.quiet))
                            }
                        }
                    }
                    if !state.phase.ended && !state.recoveryBlocked {
                        SkydiveWindowSelector(m: m, inPanel: true)
                        Text("所选窗口画面和必要任务文字会发送给 OpenAI。登录、手动保存、上传、提交、签署和付款请本人操作。")
                            .bodyText(12)
                    }
                    if state.phase == .finished {
                        Button("新建独立任务") { state.clearTask() }
                            .buttonStyle(Tap(.secondary)).qa("skydive-new")
                    } else if state.phase == .pending {
                        Button("重试回传结果") { state.retryReport(m) }
                            .buttonStyle(Tap(.secondary)).qa("skydive-retry-report")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !state.phase.ended && !state.recoveryBlocked && state.inOriginalThread(m)
            {
                composer
            }
            controls
        }.padding(17).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.float).foregroundStyle(Color.ink).tint(Color.ink)
            .sheet(isPresented: $state.showingSettings) { SkydiveSettingsView(m: m) }
            .preferredColorScheme(m.colorScheme)
            .onAppear { editing = state.phase == .ready }
            .onChange(of: state.phase) { _, phase in
                if state.draft.isEmpty { editing = phase == .ready }
            }
            .onChange(of: state.job?.id) { _, _ in fullGoal = false }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
                state.panelHidden()
            }
            .onExitCommand {
                if voice.active {
                    voice.cancel()
                } else if state.phase.executing {
                    state.pause()
                } else {
                    state.closePanel()
                }
            }
    }

    private var header: some View {
        HStack(spacing: 9) {
            SkydiveMark()
            Text(delegated ? "顾问委派" : "独立任务").type(15, .semibold)
            Spacer(minLength: 4)
            if state.phase == .ready {
                Button("恢复上次中断") { state.recover(m) }.buttonStyle(Tap(.quiet))
                    .disabled(!state.draft.trim.isEmpty || voice.active)
                    .help("仅在此 Mac 上找回中断的独立任务")
            }
            if state.phase.executing || state.phase == .reporting { ProgressView().controlSize(.small) }
            Pill(state.phase.label, color: state.phase == .pending ? .caution : .sub)
        }
    }

    @ViewBuilder private var progress: some View {
        let stamp = state.generation
        if !state.inOriginalThread(m) && !state.phase.ended {
            Text("请回到原委派对话，再确认继续。").bodyText(13, .caution)
        }
        if state.uncertain && !state.phase.ended && !state.recoveryBlocked {
            Text("上一步仍需核实。下一次只读核对现场，不会重复填写。").bodyText(13, .caution)
        }
        if !state.question.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(state.question).bodyText(14, .ink).textSelection(.enabled)
                if !state.advisorReply.isEmpty {
                    Text("原顾问答复 · 仅供参考，不会扩大授权范围").type(12, .medium, .sub)
                    Text(state.advisorReply).bodyText(14, .ink).textSelection(.enabled)
                    if state.inOriginalThread(m) {
                        Button(state.uncertain ? "确认采用并只读核实" : "确认采用答复并继续") {
                            guard state.generation == stamp else { return }
                            state.submit(m, usingReply: true)
                        }.buttonStyle(Tap(.secondary, small: true))
                            .disabled(!state.canSubmit(m, usingReply: true))
                            .qa("skydive-use-reference")
                        Text("也可以在下方直接补充，只发送你写的内容。").bodyText(12)
                    }
                } else if delegated && !state.phase.executing && state.inOriginalThread(m) {
                    Button("仅将这个问题转给原顾问") {
                        guard state.generation == stamp else { return }
                        state.askAdvisor(m)
                    }.buttonStyle(Tap(.secondary, small: true))
                        .disabled(!state.canAskAdvisor(m)).qa("skydive-ask-advisor")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(Color.rail, in: RoundedRectangle(cornerRadius: 8))
        }
        if !state.note.isEmpty {
            Text(state.note).bodyText(13, .ink).textSelection(.enabled).frame(
                maxWidth: .infinity, alignment: .leading)
        }
        if state.phase == .pending {
            Text("原对话尚未收到最终结果。重试只会补发结果，不会再次操作电脑。").bodyText(13, .caution)
        } else if delegated && state.phase == .finished {
            Text("结果已回传原对话。").bodyText(12)
        }
    }

    private var composer: some View {
        @Bindable var state = state
        let stamp = state.generation
        let hint = state.phase.executing ? "输入更正会先暂停当前任务…" :
            (state.job == nil ? "输入任务，或点麦克风听写…" : "补充说明或纠正任务…")
        return VStack(alignment: .leading, spacing: 8) {
            TextField(hint, text: $state.draft, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.plain).type(14).focused($editing)
                .disabled(voice.active)
                .onSubmit {
                    guard state.generation == stamp, state.canSubmit(m), state.editor?.hasMarkedText() != true else { return }
                    state.submit(m)
                }.qa("skydive-input")
            if !voice.preview.isEmpty {
                Text(voice.preview).type(13, .regular, .sub).lineLimit(2)
            }
            if !voice.error.isEmpty { Text(voice.error).bodyText(12, .alert) }
            HStack(spacing: 7) {
                if voice.active {
                    recording
                } else {
                    IconButton("mic", "本机听写") {
                        guard state.generation == stamp else { return }
                        startListening()
                    }.qa("skydive-mic")
                    Menu {
                        Button("普通话") { language = "zh-CN" }
                        Button("英语") { language = "en-US" }
                    } label: {
                        Text(language == "zh-CN" ? "普通话" : "英语").type(12, .regular, .sub)
                    }.menuStyle(.borderlessButton).fixedSize().help("本机听写语言")
                    Spacer(minLength: 4)
                    Button(sendLabel) {
                        guard state.generation == stamp else { return }
                        state.submit(m)
                    }.buttonStyle(Tap(.primary, small: true))
                        .disabled(!state.canSubmit(m)).keyboardShortcut(.return, modifiers: .command)
                        .qa("skydive-send")
                }
            }
        }.padding(11).background(Color.paper, in: RoundedRectangle(cornerRadius: 11))
            .box(11, color: editing ? .ink.opacity(0.32) : .border)
    }

    private var sendLabel: String {
        if state.uncertain { return "仅核实结果" }
        if state.job == nil { return state.panelObserveOnly ? "开始查看" : "开始执行" }
        return state.draft.trim.isEmpty ? "确认继续" : "补充并继续"
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button("我来操作") { state.pause("已停止读取窗口。你可以操作电脑，准备好后再确认继续。", manual: true) }
                .buttonStyle(Tap(.secondary, small: true)).disabled(
                    !state.busy || state.phase.ended || state.phase == .manual
                )
                .qa("skydive-takeover")
            Button("暂停") { state.pause() }.buttonStyle(Tap(.secondary, small: true))
                .disabled(!state.phase.executing).qa("skydive-pause")
            Spacer()
            Button("结束") { state.end(m) }.buttonStyle(Tap(.negative))
                .disabled(!state.busy || state.phase.ended).qa("skydive-stop")
        }
    }

    @ViewBuilder private var recording: some View {
        switch voice.stage {
        case .requesting: Text("等待麦克风和语音识别权限…").type(12, .regular, .sub)
        case .listening:
            Image(systemName: "mic.fill").foregroundStyle(Color.alert)
            TimelineView(.periodic(from: voice.started, by: 1)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(voice.started)))
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
            }
            ProgressView(value: Double(voice.level)).frame(width: 54).accessibilityLabel("录音音量")
        case .finishing: Text("正在完成本机听写…").type(12, .regular, .sub)
        case .review: Text("已停止录音").type(12, .regular, .sub)
        case .idle: EmptyView()
        }
        Spacer(minLength: 0)
        Button("取消") { voice.cancel() }.buttonStyle(Tap(.quiet))
        if voice.stage == .listening || voice.stage == .review {
            Button("完成") { voice.finish() }.buttonStyle(Tap(.secondary, small: true))
                .help("回填文字，请核对后手动发送")
        }
    }

    private func startListening() {
        let session = m.sessionID
        let job = state.job?.id
        let original = state.draft
        let editor = state.editor
        guard editor?.hasMarkedText() != true else { return }
        if state.phase.executing { state.pause("已暂停。请核对听写内容，再确认继续。") }
        let stamp = state.generation
        let caret =
            editor?.string == original
            ? editor?.selectedRange().location ?? original.utf16.count : original.utf16.count
        voice.begin(language: language) { text in
            guard session == m.sessionID, job == state.job?.id, state.generation == stamp,
                !state.phase.ended, state.inOriginalThread(m), state.draft == original else { return }
            state.draft = SkydiveSpeech.inserting(text, into: original, at: caret)
            editing = true
        }
    }
}
