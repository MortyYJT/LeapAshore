import SwiftUI

/// Questions and manual handoff expand beneath the controls. Long answers scroll here,
/// keeping pause, takeover and stop in the same place.
struct SkydivePanelDetails: View {
    let m: Workspace
    let showingGoal: Bool
    @State private var measured: CGFloat = 48
    private var state: SkydiveState { m.skydive }

    var body: some View {
        Rule().padding(.vertical, 3)
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                if !state.speech.error.isEmpty {
                    Text(state.speech.error).bodyText(12, .caution)
                }
                if state.inOriginalThread(m) && !state.question.isEmpty {
                    clarification
                }
                if !state.note.isEmpty && !state.phase.executing && (state.phase.ended || state.inOriginalThread(m)) {
                    Text(state.note).bodyText(13, .ink).textSelection(.enabled).qa("skydive-note")
                }
                if state.phase == .pending {
                    Text("原对话尚未收到结果。重试只会补发结果。").bodyText(12, .caution)
                }
                if state.phase == .manual && !state.uncertain && !state.recoveryBlocked && state.inOriginalThread(m) {
                    SkydiveHandoff(m: m).id(state.job?.id)
                }
                if showingGoal, let job = state.job {
                    Text(job.observeOnly ? "任务说明 · 仅查看" : "任务说明").type(12, .medium, .sub)
                    Text(job.prompt).bodyText(13, .ink).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6).padding(.bottom, 5)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured = ceil($0) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(265, measured))
    }

    @ViewBuilder private var clarification: some View {
        let stamp = state.generation
        Text(state.question).bodyText(14, .ink).textSelection(.enabled).qa("skydive-question")
        if !state.advisorReply.isEmpty {
            Text("原顾问答复 · 仅供参考，不会扩大授权范围").type(12, .medium, .sub)
            Text(state.advisorReply).bodyText(13, .ink).textSelection(.enabled)
            Button(state.uncertain ? "采用答复并只读核实" : "采用答复并继续") {
                guard state.generation == stamp else { return }
                state.submit(m, usingReply: true)
            }.buttonStyle(Tap(.secondary, small: true))
                .disabled(!state.canSubmit(m, usingReply: true)).qa("skydive-use-reference")
        } else if state.job?.thread != nil && !state.phase.executing {
            Button("只把这个问题发给原顾问") {
                guard state.generation == stamp else { return }
                state.askAdvisor(m)
            }.buttonStyle(Tap(.secondary, small: true))
                .disabled(!state.canAskAdvisor(m)).qa("skydive-ask-advisor")
        }
    }
}

struct SkydiveToolStyle: ButtonStyle {
    var size: CGFloat = 13
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(hover ? Color.ink : Color.sub)
            .frame(width: 28, height: 28)
            .background(configuration.isPressed ? Color.current : (hover ? Color.hover : .clear), in: Circle())
            .contentShape(Circle())
            .onHover { hover = $0 }
    }
}

struct SkydiveActionStyle: ButtonStyle {
    var color: Color = .ink
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(color).fixedSize()
            .padding(.horizontal, 8).frame(height: 24)
            .background(color.opacity(configuration.isPressed ? 0.18 : hover ? 0.12 : 0.065), in: Capsule())
            .contentShape(Capsule())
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
