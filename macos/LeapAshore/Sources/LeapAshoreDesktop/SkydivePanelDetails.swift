import SwiftUI

enum SkydivePanelDetail: String, Identifiable {
    case task, handoff
    var id: String { rawValue }
}

/// Only shown on an explicit request from the panel's context menu.
struct SkydivePanelDetails: View {
    let m: Workspace
    let item: SkydivePanelDetail
    private var state: SkydiveState { m.skydive }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if item == .handoff && state.phase == .manual && !state.uncertain
                    && !state.recoveryBlocked && state.inOriginalThread(m) {
                    SkydiveHandoff(m: m).id(state.job?.id)
                } else if let job = state.job {
                    Text(job.observeOnly ? "仅查看" : "任务详情").type(14, .medium)
                    ForEach([job.prompt, state.question, state.advisorReply, state.note].indices, id: \.self) { index in
                        let value = [job.prompt, state.question, state.advisorReply, state.note][index]
                        if !value.isEmpty { Text(value).bodyText(13, .ink).textSelection(.enabled) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }.frame(width: 396, height: 250)
    }
}

struct SkydiveToolStyle: ButtonStyle {
    var size: CGFloat = 13
    var active = false
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(active ? Color.attention : (hover ? Color.ink : Color.sub))
            .frame(width: 30, height: 30)
            .background(active ? Color.attention.opacity(0.12) : (hover ? Color.hover : .clear), in: Circle())
            .contentShape(Circle()).opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .onHover { hover = $0 }
    }
}

/// Each bar is a recent sample of microphone level. Silence stays flat.
struct SkydiveWave: View {
    let voice: SkydiveSpeech
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var samples = Array(repeating: CGFloat.zero, count: 12)
    var body: some View {
        HStack(spacing: 2) {
            ForEach(samples.indices, id: \.self) { index in
                Capsule().fill(Color.attention)
                    .frame(width: 2.5, height: 3 + 18 * sqrt(samples[index]))
            }
        }.frame(height: 24)
            .accessibilityLabel("麦克风正在听")
            .onChange(of: voice.level, initial: true) { _, value in
                withAnimation(reduceMotion ? nil : .linear(duration: 0.05)) {
                    samples = samples.dropFirst() + [CGFloat(max(0, min(value, 1)))]
                }
            }
    }
}
