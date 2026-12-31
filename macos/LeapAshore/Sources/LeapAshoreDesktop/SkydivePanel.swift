import AppKit
import SwiftUI

struct SkydivePanel: View {
    let m: Workspace
    let resize: (CGFloat) -> Void
    @FocusState private var editing: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var state: SkydiveState { m.skydive }
    private var voice: SkydiveSpeech { state.speech }

    var body: some View {
        @Bindable var state = state
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let text = state.panelText(m)
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                if !text.isEmpty {
                    Text(text).type(14).lineLimit(2).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(text).qa("skydive-feedback")
                }
                if state.canEditInput(m) { field }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if voice.stage == .listening {
                SkydiveWave(voice: voice)
            }
            if state.phase.executing || state.phase == .reporting {
                ProgressView().controlSize(.small).padding(.horizontal, 5).accessibilityLabel("处理中")
            }
            microphone
            Button { state.closePanel() } label: {
                Image(systemName: "xmark")
            }.buttonStyle(SkydiveToolStyle()).help("关闭 (⌘W)")
                .keyboardShortcut("w", modifiers: .command)
                .accessibilityLabel("关闭").qa("skydive-close")
        }
        .padding(.leading, 17).padding(.trailing, 10).padding(.vertical, 10)
        .frame(width: SkydivePanelWindow.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.float.opacity(opaque ? 1 : 0.85), in: shape)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(Color.border, lineWidth: 0.8).allowsHitTesting(false))
        .foregroundStyle(Color.ink).tint(Color.ink)
        .preferredColorScheme(m.colorScheme)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resize($0) }
        .sheet(isPresented: $state.showingSettings) { SkydiveSettingsView(m: m) }
        .popover(item: $state.panelDetail, arrowEdge: .bottom) { item in
            SkydivePanelDetails(m: m, item: item)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !m.testing { state.checkPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if !m.testing && (!state.screenAllowed || !state.accessibilityAllowed) { state.checkPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            state.panelHidden()
        }
        .onChange(of: state.phase.executing) { _, running in if running { editing = false } }
        .onChange(of: state.settings.model) { _, _ in state.modelChanged(m) }
        .onExitCommand {
            if voice.active { state.startTyping(m) }
            else if state.phase.executing { state.pause() }
            else { state.closePanel() }
        }
    }

    private var hint: String {
        if voice.active { return "正在听…" }
        if !state.question.isEmpty { return "输入回答…" }
        if state.phase == .paused || state.phase == .manual { return "回车继续，或输入补充…" }
        return "输入消息…"
    }

    private var field: some View {
        let session = m.sessionID
        let stamp = state.generation
        let input = Binding(get: { state.inputText }, set: { value in
            guard session == m.sessionID else { return }
            state.editInput(value, in: m)
        })
        func sendText() {
            guard session == m.sessionID, stamp == state.generation,
                state.editor?.hasMarkedText() != true else { return }
            if voice.active {
                state.startTyping(m)
                guard !state.draft.trim.isEmpty else { return }
            }
            state.submit(m)
        }
        return TextField(hint, text: input, axis: .vertical)
            .textFieldStyle(.plain).lineLimit(1...3).type(15).focused($editing)
            .frame(minWidth: 90, maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .simultaneousGesture(TapGesture().onEnded {
                if voice.active || state.phase.executing { state.startTyping(m) }
            })
            .onSubmit { sendText() }
            .onKeyPress(keys: [.return], phases: .down) { key in
                guard !key.modifiers.contains(.shift), state.editor?.hasMarkedText() != true else { return .ignored }
                sendText()
                return .handled
            }.qa("skydive-input")
    }

    private var microphone: some View {
        let title = voice.active ? "停止语音" : "开始语音"
        return Button {
            guard state.editor?.hasMarkedText() != true else { return }
            let wasListening = voice.active
            state.toggleMicrophone(m)
            editing = wasListening
        } label: {
            Image(systemName: voice.active ? "mic.fill" : "mic")
        }.buttonStyle(SkydiveToolStyle(size: 16, active: voice.active))
            .disabled(!state.canEditInput(m))
            .keyboardShortcut("d", modifiers: .command)
            .help(title + " (⌘D)").accessibilityLabel(title).qa("skydive-mic")
    }
}
