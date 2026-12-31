import SwiftUI

struct AdvisorDesktopMenu: View {
    let m: Workspace
    @State private var checking = false
    @State private var deletion: String?
    private var chat: AdvisorState { m.advisor }
    private var desktop: DesktopHandoffs { chat.desktop }

    var body: some View {
        Menu {
            Button {
                if desktop.subscription { desktop.useSubscription(false, in: m) }
                else {
                    let session = m.sessionID
                    checking = true
                    Task {
                        defer { checking = false }
                        do {
                            try await SkydiveCodex.check()
                            if session == m.sessionID { desktop.useSubscription(true, in: m) }
                        } catch { if session == m.sessionID { m.report(error) } }
                    }
                }
            } label: {
                Label(desktop.subscription ? "停用顾问的 ChatGPT 订阅" : "使用 ChatGPT 订阅",
                      systemImage: desktop.subscription ? "checkmark" : "person.crop.circle")
            }.disabled(chat.running || m.skydive.busy || checking)
            Button("管理顾问个人密钥") { m.modal = .settings("model") }
            Divider()
            if !desktop.returnThread.isEmpty && chat.thread != desktop.returnThread {
                Button("返回上一段对话") { desktop.returnToConversation(m) }
                    .disabled(chat.running || !desktop.deciding.isEmpty)
            }
            Button("刷新本机委派记录") {
                Task {
                    do { try await desktop.refresh(m) } catch { m.report(error) }
                }
            }
            if desktop.items.isEmpty {
                Text("暂无本机委派")
            } else {
                ForEach(desktop.items, id: \.delegationId) { item in
                    Button {
                        desktop.select(m, item: item)
                    } label: {
                        let label = m.rules("desktopStatus", item.status, item.outcome).s
                        Text(label + " · " + String(item.summary.s.prefix(32)))
                    }.disabled(chat.running || !desktop.deciding.isEmpty)
                }
            }
            if desktop.hasCard(chat.thread) {
                Divider()
                Button(desktop.waiting(chat.thread) ? "等待原机回报后可删除" : "删除当前对话…", role: .destructive) {
                    deletion = chat.thread
                }.disabled(!desktop.canDelete(m, thread: chat.thread))
            }
        } label: {
            Label(desktop.subscription ? "ChatGPT 订阅" : "模型与委派", systemImage: "macwindow")
                .type(12, .regular, .sub)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("顾问模型与这台 Mac 的委派记录")
        .qa("advisor-desktop-menu")
        .alert("删除当前顾问对话？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { id in
            Button("取消", role: .cancel) {}
            Button("删除对话", role: .destructive) {
                let session = m.sessionID
                Task {
                    guard session == m.sessionID else { return }
                    do { try await desktop.deleteConversation(m, thread: id) }
                    catch { if session == m.sessionID { m.report(error) } }
                }
            }
        } message: { _ in
            Text("这将删除原对话、草稿和委派记录，材料库原件会保留。此操作无法撤销。")
        }
    }
}

struct AdvisorDesktopCard: View {
    let m: Workspace
    let card: V
    let last: Bool
    private var desktop: DesktopHandoffs { m.advisor.desktop }
    private var item: V? { desktop.receipt(card.id.s) }
    private var active: Bool { item?.status == "awaiting_result" }
    private var pending: Bool {
        last && card.state == "pending" && (item == nil || item?.status == "proposed")
    }
    private var header: String {
        if let item { return m.rules("desktopStatus", item.status, item.outcome).s }
        if card.state == "declined" { return "已取消委派" }
        return pending ? "等待本人启动" : "已失效"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if !pending {
                HStack(spacing: 9) {
                    SkydiveMark()
                    Text("MiniSkydive").type(15, .semibold)
                    Spacer(minLength: 4)
                    Pill(header, color: active ? .caution : .sub)
                }
            }
            Text(card.summary.s).bodyText(14, .ink).textSelection(.enabled)
            if pending {
                HStack(spacing: 8) {
                    start
                    Text("桌面画面直发 OpenAI").type(11, .regular, .dim).lineLimit(1)
                    Menu {
                        Button("修改任务") {
                            Task { await desktop.decide(m, card: card, start: false, edit: true) }
                        }
                        Button("取消委派", role: .destructive) {
                            Task { await desktop.decide(m, card: card, start: false) }
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 24, height: 24)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("更多委派操作").help("修改或取消任务")
                }.disabled(m.advisor.running || !desktop.deciding.isEmpty || m.blocked)
            } else if let item {
                if active { pendingReceipt(item) }
                if item.status == "result_received" {
                    Text(item.result.s).bodyText(13, .ink).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).box(10, color: .border)
    }
    private var start: some View {
        Button(desktop.deciding == card.id.s ? "正在处理…" : "启动 MiniSkydive") {
            m.navigate(.advisor)
            Task { await desktop.decide(m, card: card, start: true) }
        }.buttonStyle(Tap(.primary)).disabled(!m.skydive.readyForDelegation)
            .help(m.skydive.readyForDelegation ? "用这台 Mac 启动任务" : "请先处理当前任务或独立输入")
            .qa("advisor-start-desktop")
    }
    @ViewBuilder private func pendingReceipt(_ item: V) -> some View {
        if m.skydive.job?.id == item.delegationId.s && m.skydive.busy {
            Button("查看本机任务") { m.skydive.open(m) }.buttonStyle(Tap(.secondary))
        } else if let pending = desktop.outbox.first(where: { $0.delegationId == item.delegationId }) {
            Text(pending.result.s).bodyText(13)
            Button("仅补发结果") {
                Task {
                    do {
                        try await desktop.report(m, id: item.delegationId.s, thread: item.conversationId.s,
                                                 outcome: pending.outcome.s, summary: pending.result.s)
                        if pending.outcome != "unverified" {
                            try SkydiveJournal().remove(id: item.delegationId.s, owner: m.account.id.s)
                        }
                    } catch { m.report(error) }
                }
            }.buttonStyle(Tap(.secondary))
        } else {
            Button("回到本机核实") {
                guard m.advisor.thread == item.conversationId.s else { return }
                m.navigate(.advisor)
                m.skydive.openDelegated(m, id: item.delegationId.s, thread: item.conversationId.s,
                                         instruction: item.summary.s, recovering: true)
            }.buttonStyle(Tap(.secondary)).disabled(m.skydive.busy)
        }
    }
}
