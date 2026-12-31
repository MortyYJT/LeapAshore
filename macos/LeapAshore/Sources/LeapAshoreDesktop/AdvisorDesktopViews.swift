import SwiftUI

struct AdvisorDesktopMenu: View {
    let m: Workspace
    @State private var consent = false
    @State private var checking = false
    private var chat: AdvisorState { m.advisor }
    private var desktop: DesktopHandoffs { chat.desktop }

    var body: some View {
        Menu {
            Button {
                if desktop.subscription { desktop.useSubscription(false, in: m) }
                else { consent = true }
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
        } label: {
            Label(desktop.subscription ? "ChatGPT 订阅" : "模型与委派", systemImage: "macwindow")
                .type(12, .regular, .sub)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("顾问模型与这台 Mac 的委派记录")
        .qa("advisor-desktop-menu")
        .alert("使用本机 ChatGPT 订阅作为顾问模型？", isPresented: $consent) {
            Button("取消", role: .cancel) {}
            Button("确认使用订阅") {
                let session = m.sessionID
                checking = true
                Task {
                    defer { checking = false }
                    do {
                        try await SkydiveCodex.check()
                        guard session == m.sessionID else { return }
                        desktop.useSubscription(true, in: m)
                    } catch { if session == m.sessionID { m.report(error) } }
                }
            }
        } message: {
            Text("顾问会把本轮问题、相关对话和查询到的资料通过这台 Mac 的 Codex CLI 发给 OpenAI，使用你的订阅额度。支持只读查询和提议委派。启动桌面操作和发送窗口画面仍需单独授权。")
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
            HStack(spacing: 9) {
                SkydiveMark()
                Text("MiniSkydive").type(15, .semibold)
                Spacer(minLength: 4)
                Pill(header, color: active ? .caution : .sub)
            }
            Text(card.summary.s).bodyText(14, .ink).textSelection(.enabled)
            if pending {
                SkydiveWindowSelector(m: m)
                Text("只处理所选窗口。网站可能自动保存。提交、签署、付款由你本人完成。").bodyText(12, .sub)
                ViewThatFits(in: .horizontal) {
                    HStack { start; choices }
                    VStack(alignment: .leading) { start; choices }
                }
                .disabled(m.advisor.running || !desktop.deciding.isEmpty || m.blocked)
            } else if let item {
                if active { pendingReceipt(item) }
                if item.status == "result_received" {
                    Text(item.result.s).bodyText(13, .ink).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(15).box(10, color: .border)
    }
    private var start: some View {
        Button("启动 MiniSkydive") {
            m.navigate(.advisor)
            Task { await desktop.decide(m, card: card, start: true) }
        }.buttonStyle(Tap(.primary)).disabled(!m.skydive.readyForDelegation).qa("advisor-start-desktop")
    }
    private var choices: some View {
        HStack(spacing: 8) {
            Button("修改任务") {
                Task { await desktop.decide(m, card: card, start: false, edit: true) }
            }.buttonStyle(Tap(.secondary))
            Button("取消") {
                Task { await desktop.decide(m, card: card, start: false) }
            }.buttonStyle(Tap(.quiet))
        }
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
                m.skydive.openDelegated(m, id: item.delegationId.s, thread: item.conversationId.s,
                                         instruction: item.summary.s, recovering: true)
            }.buttonStyle(Tap(.secondary)).disabled(m.skydive.busy)
        }
    }
}
