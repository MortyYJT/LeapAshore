import SwiftUI

struct AdvisorScreen: View {
    let m: Workspace
    var dock = false
    var chat: AdvisorState { m.advisor }
    @FocusState private var writing: Bool
    @State private var follow = true
    @State private var height: CGFloat = 0
    @State private var prompts = false
    @State private var more = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var empty: Bool { chat.turns.isEmpty }
    var project: V { !dock && m.signedIn ? m.item(m.picked) : .null }

    var body: some View {
        GeometryReader { proxy in
            let beside = proxy.size.width >= 835
            HStack(spacing: 6) {
                if !project.present || beside {
                    conversation
                        .clipShape(RoundedRectangle(cornerRadius: dock ? 0 : 11))
                        .box(dock ? 0 : 11, color: dock ? .clear : .edge)
                }
                if project.present {
                    ProjectInspector(m: m, record: project)
                        .id(project.id)
                        .frame(width: beside ? min(420, proxy.size.width * 0.39) : nil)
                        .background(Color.paper)
                        .clipShape(RoundedRectangle(cornerRadius: 11)).box(11, color: .edge)
                        .transition(reduce ? .identity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.vertical, dock ? 0 : 7).padding(.trailing, dock ? 0 : 7)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background(dock ? Color.paper : Color.rail)
            .animation(reduce ? nil : Motion.slide, value: project.present)
            .onChange(of: m.focusAdvisor) {
                if !beside && !dock { m.picked = "" }
                writing = true
            }
        }
        .onExitCommand {
            if prompts { prompts = false }
            else if project.present { m.picked = "" }
            else if chat.running { chat.stop(m) }
            else if dock { m.setDock(false) }
        }
        .onChange(of: chat.composer) { old, new in if old.isEmpty && !new.isEmpty { writing = true } }
        .onAppear { writing = !chat.composer.isEmpty }
        .task(id: m.sessionID) {
            if m.signedIn && !m.testing { try? await chat.desktop.refresh(m) }
        }
    }

    var conversation: some View {
        VStack(spacing: 0) {
            header
            if let card = chat.desktop.missingCard(chat) {
                AdvisorDesktopCard(m: m, card: card, last: true)
                    .padding(.horizontal, 16).padding(.top, 10)
            }
            if empty {
                GeometryReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            Spacer(minLength: 6)
                            if !dock { Color.clear.frame(height: min(90, proxy.size.height * 0.11)) }
                            VStack(spacing: -10) {
                                composer.zIndex(1)
                                if !dock && !prompts { AgentActions(m: m) }
                                else { suggestions }
                            }
                            .frame(maxWidth: 650)
                            .background(alignment: .center) {
                                if !dock {
                                    Mark(size: min(440, proxy.size.width * 0.68), weight: 0.38)
                                        .opacity(0.043).offset(y: -136)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, dock ? 15 : 27)
                            .padding(.vertical, 10)
                            .arrive(0.03)
                            Spacer(minLength: 6)
                        }
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                }
            } else {
                if !dock && m.signedIn && m.partial["application-records"] == nil,
                    let task = m.stats.actions.list.first, task.soon.flag
                {
                    Button {
                        m.picked = task.id.s
                    } label: {
                        HStack(spacing: 9) {
                            Icon(task.icon.s, 14)
                            Text(task.title.s).type(13, .medium).lineLimit(1)
                            Text(task.detail.s).type(12, .regular, .dim).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(task.time.s).type(12, .medium, .alert).fixedSize()
                            Icon("chevron", 12)
                        }.padding(.horizontal, 14).frame(height: 36)
                    }.buttonStyle(Tap(.row)).padding(.horizontal, 5).qa("chat-task")
                    Rule()
                }
                messages.frame(maxWidth: 816)
                if prompts { suggestions.padding(.horizontal, 16).frame(maxWidth: 790) }
                composer.padding(.horizontal, dock ? 12 : 28).padding(.vertical, 14).frame(maxWidth: 816)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper)
    }

    var messages: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(chat.turns, id: \.id) { turn in
                        ChatTurn(m: m, turn: turn, last: turn.id == chat.turns.last?.id).transition(
                            Motion.arrival)
                    }
                    Color.clear.frame(height: 1).id("latest")
                        .onGeometryChange(for: CGFloat.self) {
                            $0.frame(in: .named("messages")).maxY
                        } action: { y in
                            follow = y <= height + 100
                        }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, dock ? 20 : 28).padding(.horizontal, dock ? 16 : 28)
            }.coordinateSpace(name: "messages")
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    height = $0
                }
                .onAppear { reader.scrollTo("latest", anchor: .bottom) }
                .onChange(of: chat.turns.count) {
                    follow = true
                    reader.scrollTo("latest", anchor: .bottom)
                }
                .onChange(of: chat.updating) { if follow { reader.scrollTo("latest", anchor: .bottom) } }
                .overlay(alignment: .bottom) {
                    if !follow && !chat.turns.isEmpty {
                        Button {
                            withAnimation(Motion.slide) { reader.scrollTo("latest", anchor: .bottom) }
                            follow = true
                        } label: {
                            Icon("arrow.down")
                        }
                        .buttonStyle(Tap(.secondary, small: true)).background(Color.paper, in: Circle())
                        .padding(6)
                    }
                }
        }
    }

    var header: some View {
        HStack(spacing: 4) {
            Text("AI 顾问").type(14, .medium)
            IconButton("info", "顾问的能力和权限") { more.toggle() }
                .popover(isPresented: $more) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("顾问的能力和权限").type(14, .semibold)
                        Text("可以查看你的申请进度，按已收录的官方页面查要求。").bodyText(13)
                        Text(chat.desktop.subscription
                             ? "本机通过 ChatGPT 订阅向 OpenAI 发送相关对话和资料，可查询、解答或提议委派。你点击启动后，MiniSkydive 才会查看桌面并操作。"
                             : "修改申请、勾选材料和调整选校组合前，会先请你确认。告诉顾问的成绩和学校会直接记入申请背景。").bodyText(13)
                        if m.signedIn {
                            Button("复查申请材料") {
                                more = false
                                m.modal = .review
                            }.buttonStyle(Tap(.quiet)).disabled(chat.running || m.blocked)
                            if m.hasModelKey {
                                Button("管理个人密钥") {
                                    more = false
                                    m.modal = .settings("model")
                                }.buttonStyle(Tap(.quiet))
                            }
                        }
                    }.padding(18).frame(width: 302)
                }
            Spacer(minLength: 0)
            if m.signedIn && !m.account.id.s.isEmpty { AdvisorDesktopMenu(m: m) }
            if !dock && m.signedIn && !m.stats.rows.list.isEmpty {
                Menu {
                    ForEach(m.stats.rows.list, id: \.record.id) { row in
                        Button(row.record.school.s + " · " + row.program.s) { m.picked = row.record.id.s }
                    }
                } label: {
                    Text("申请项目").type(12, .regular, .sub)
                }.menuStyle(.borderlessButton).fixedSize()
            }
            if !empty || chat.desktop.waiting(chat.thread) {
                Button {
                    chat.startFresh(m)
                    writing = true
                    prompts = false
                } label: {
                    HStack(spacing: 4) {
                        Icon("plus", 13)
                        Text("新对话")
                    }
                }.buttonStyle(Tap(.ghost)).disabled(chat.running || !chat.desktop.deciding.isEmpty).qa("chat-new")
            }
            if dock {
                IconButton("expand", "在整页打开") { m.navigate(.advisor) }.qa("chat-expand")
                IconButton("close", "收起（⌘J）") { m.setDock(false) }.qa("chat-close")
            } else {
                IconButton("dock", "和总览并排") {
                    m.navigate(.overview)
                    m.setDock(true)
                }.qa("chat-redock")
            }
        }.padding(.leading, 18).padding(.trailing, 10).frame(height: 45)
            .overlay(alignment: .bottom) { Rule() }
    }

    var suggestions: some View {
        let starters = m.rules("starterQuestions", m.signedIn ? m.stats : .null).list
        return VStack(spacing: 0) {
            ForEach(starters.indices, id: \.self) { i in
                Button {
                    prompts = false
                    m.ask(starters[i].s)
                    writing = true
                } label: {
                    HStack {
                        Text(starters[i].s).type(13).multilineTextAlignment(.leading).lineLimit(2)
                        Spacer()
                        Icon("arrow", 14).foregroundStyle(Color.sub)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7).frame(minHeight: 38)
                }.buttonStyle(Tap(.row)).qa("question-\(i)")
            }
        }.padding(5).padding(.top, empty ? 10 : 0)
            .background(Color(0xfafafb, 0x101012), in: RoundedRectangle(cornerRadius: 13))
            .box(13, color: .edge)
    }

    var composer: some View {
        let draft = Binding(get: { chat.composer }, set: { chat.composer = $0 })
        let idle = !chat.running && (chat.composer.trim.isEmpty || chat.composer.trim.count > 2000)
        return VStack(alignment: .leading, spacing: 6) {
            TextField(empty ? "问问选校、截止日期或申请材料…" : "继续提问…", text: draft, axis: .vertical)
                .lineLimit(1...6).textFieldStyle(.plain).type(dock ? 14 : 15)
                .padding(.horizontal, 5).frame(minHeight: empty ? 36 : 28, alignment: .topLeading)
                .focused($writing).onSubmit { send() }.qa("chat-input")
                .background(ComposerCaret(focused: writing, request: m.focusAdvisor, draft: chat.composer))
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    send()
                    return .handled
                }
            HStack(spacing: 7) {
                if !dock || !empty {
                    Button {
                        withAnimation(reduce ? nil : Motion.fast) { prompts.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Icon(prompts ? "close" : "plus", 15)
                            Text("常用提问")
                        }
                    }.buttonStyle(Tap(.ghost)).qa("chat-prompts")
                }
                Spacer(minLength: 0)
                if chat.composer.count >= 1800 {
                    Text("\(chat.composer.count)/2000").type(12, .regular, chat.composer.count > 2000 ? .alert : .sub)
                }
                if !m.signedIn { Button("登录后提问") { m.modal = .login }.buttonStyle(Tap(.quiet)) }
                Button {
                    if chat.running { chat.stop(m) } else { send() }
                } label: {
                    Icon(chat.running ? "stop" : "send", 16)
                        .foregroundStyle(idle ? Color.sub : Color.paper).frame(width: 30, height: 30)
                        .background(idle ? Color.hover : Color.ink, in: Circle())
                }.buttonStyle(.plain).disabled(idle)
                    .accessibilityLabel(chat.running ? "停止" : "发送").qa("chat-send")
            }
        }.padding(.horizontal, 11).padding(.top, 13).padding(.bottom, 9)
            .background(Color(0xffffff, 0x1b1b1e), in: RoundedRectangle(cornerRadius: 13))
            .box(13, color: writing ? .ink.opacity(0.34) : .border)
            .shadow(color: .black.opacity(0.04), radius: 12, y: 4)
            .animation(reduce ? nil : Motion.fast, value: writing)
    }
    func send() {
        guard !chat.composer.trim.isEmpty, !chat.running else { return }
        prompts = false
        chat.send(m)
    }
}

/// AppKit selects the whole field when the inspector gives focus back to an existing draft.
/// Only adjust that initial selection or an explicit insertion, never a selection made while typing.
private struct ComposerCaret: NSViewRepresentable {
    var focused: Bool
    var request: Int
    var draft: String

    final class Anchor: NSView {
        var focused = false
        var request: Int?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        let inserted = view.request != nil && view.request != request
        defer {
            view.focused = focused
            view.request = request
        }
        guard focused && !draft.isEmpty && (inserted || !view.focused) else { return }
        DispatchQueue.main.async { [weak view] in
            guard let view, view.focused, view.request == request,
                let editor = view.window?.firstResponder as? NSTextView,
                !editor.hasMarkedText(), editor.string == draft
            else { return }
            let end = draft.utf16.count
            if inserted || editor.selectedRange().length == end {
                editor.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }
}

private struct ChatTurn: View {
    let m: Workspace
    let turn: V
    let last: Bool
    var sources: [V] { turn.blocks.list.flatMap { $0.citations.list } }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Spacer(minLength: 22)
                Text(turn.question.s).bodyText(14, .ink).textSelection(.enabled).padding(.vertical, 10).padding(
                    .horizontal, 14
                )
                .background(Color.rail, in: RoundedRectangle(cornerRadius: 14))
            }
            if turn.ownKey.present { Pill(turn.ownKey.s + " · 个人密钥") }
            if turn.subscription.present { Pill(turn.subscription.s) }
            ForEach(turn.blocks.list.indices, id: \.self) { i in
                let b = turn.blocks[i]
                switch b.type.s {
                case "step": RunStep(m: m, step: b)
                case "citations":
                    if b.gate.s == "refuse" { Text("官方依据不足").bodyText(13, .caution) }
                    ForEach(b.citations.list, id: \.self) { source in CitationCard(m: m, source: source) }
                case "confirm":
                    if b.kind == "desktop" { AdvisorDesktopCard(m: m, card: b, last: last) }
                    else { ConfirmChange(m: m, card: b, last: last) }
                case "text": AnswerBody(m: m, content: b["text"].s, refs: sources)
                case "error":
                    Text(b.message.or("本轮未完成。")).bodyText(14, .alert)
                    if b.code == "not_configured" {
                        Button("查找学校和项目") { m.navigate(.schools) }.buttonStyle(Tap(.quiet))
                            .qa("advisor-browse")
                    } else if b.code.s.contains("key") {
                        Button("检查模型密钥") { m.modal = .settings("model") }.buttonStyle(Tap())
                    }
                default: EmptyView()
                }
            }
            if turn.state.s == "running" {
                HStack {
                    ProgressView().controlSize(.mini)
                    Text("正在处理…").type(12, .regular, .dim)
                }
            }
            if !turn.note.s.isEmpty { Text(turn.note.s).bodyText(13, .sub) }
            if turn.state.s != "running" && turn.state.s != "waiting" {
                HStack {
                    let body = m.rules("answerText", turn).s
                    if !body.isEmpty {
                        Button("复制回答") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(body, forType: .string)
                            m.toast("已复制回答")
                        }.buttonStyle(Tap(.quiet))
                    }
                    if last && !m.advisor.running {
                        Button(turn.review.flag ? "重新选择材料" : "重试") {
                            if turn.review.flag {
                                m.modal = .review
                            } else {
                                m.advisor.send(m, message: turn.question.s)
                            }
                        }.buttonStyle(Tap(.quiet))
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RunStep: View {
    let m: Workspace
    let step: V
    @State private var expanded = false
    var status: String {
        [
            "running": "进行中", "done": "完成", "empty": "没有结果", "failed": "失败", "waiting": "等待确认",
            "declined": "已取消", "stopped": "已停止",
        ][step.status.s] ?? step.status.s
    }
    var body: some View {
        let hasDetails = !step.args.list.isEmpty || !step.items.list.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(Motion.slide) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    if step.status.s == "running" {
                        ProgressView().controlSize(.mini)
                    } else {
                        Icon(step.write.flag ? "pencil" : "circle", 13)
                    }
                    Text(m.rules("stepTitle", step).or(step.name.s)).type(13, .medium)
                    Spacer()
                    Text(status).type(12, .regular, .dim)
                    if step.ms.present { Text(m.rules("formatDuration", step.ms).s).type(12, .regular, .dim) }
                    if hasDetails { Icon("chevron.down", 12).rotationEffect(.degrees(expanded ? 180 : 0)) }
                }.padding(.vertical, 6)
            }.buttonStyle(Tap(.row)).disabled(!hasDetails)
            if !step.result.s.isEmpty { Text(step.result.s).bodyText(13) }
            if expanded {
                ForEach(step.args.list, id: \.self) { arg in Text(arg.label.s + "  " + arg.value.s).bodyText(13)
                }
                ForEach(step.items.list, id: \.self) { line in Text(line.s).bodyText(13) }
            }
        }
    }
}

private struct ConfirmChange: View {
    let m: Workspace
    let card: V
    let last: Bool
    var heading: String {
        [
            "pending": "等待你确认", "approved": "已确认", "unwritten": "未写入", "declined": "已取消", "void": "已失效",
            "gone": "确认已过期或已处理",
        ][card.state.s] ?? "确认变更"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Head(title: heading)
            let target = [card.target.school.s, card.target.program.s].filter { !$0.isEmpty }
            if !target.isEmpty { Text(target.joined(separator: " · ")).bodyText(14, .ink) }
            if !card.changes.list.isEmpty {
                ForEach(card.changes.list, id: \.self) { change in
                    HStack(alignment: .firstTextBaseline) {
                        Text(change.label.s).type(13, .medium)
                        if change.before.present {
                            Text(change.before.s).strikethrough().bodyText(13)
                            Icon("arrow", 14)
                        }
                        Text(change.after.s).bodyText(13, .ink)
                    }
                }
            } else {
                Text(card.summary.s).bodyText()
            }
            if card.state.s == "pending" && last {
                HStack {
                    Button("确认写入") { m.advisor.send(m, answer: (card, true)) }.buttonStyle(Tap(.primary)).qa(
                        "approve-change")
                    Button("取消") { m.advisor.send(m, answer: (card, false)) }.buttonStyle(Tap()).qa(
                        "decline-change")
                }.disabled(m.advisor.running || m.blocked || !card.id.present)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).box(9, color: .border)
    }
}
