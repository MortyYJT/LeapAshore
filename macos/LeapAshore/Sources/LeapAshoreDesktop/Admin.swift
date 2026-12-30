import SwiftUI

struct AdminScreen: View {
    let m: Workspace
    @State private var status: V = .null
    @State private var pages: V = .null
    @State private var queue: V = .null
    @State private var query = ""
    @State private var filter = "unverified"
    @State private var gapStatus = "open"
    @State private var page = 1
    @State private var issue = ""
    @State private var loading = false
    @State private var revision = 0
    var body: some View {
        Page {
            if !m.admin {
                Splash(title: "人工核验", note: "无权限")
            } else {
                Splash(title: "人工核验")
                if !issue.isEmpty { Callout(note: issue) { Button("重试") { revision += 1 }.buttonStyle(Tap()) } }
                if loading { ProgressView().controlSize(.small) }
                if status.present { RunningStatus(m: m, info: status) }
                verification
                gaps
            }
        }.task(id: "\(filter).\(page).\(revision).\(m.adminRefresh).\(gapStatus).\(m.admin)") {
            if m.admin { await load() }
        }
    }
    var verification: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Head(title: "待核验页面")
                Spacer()
                Picker("状态", selection: $filter) {
                    Text("待核验").tag("unverified")
                    Text("已核验").tag("verified")
                    Text("全部").tag("all")
                }.labelsHidden().frame(width: 110).onChange(of: filter) { page = 1 }
                TextField("搜索学校或项目", text: $query).field().frame(width: 220).onSubmit {
                    page = 1
                    revision += 1
                }
                Button("搜索") {
                    page = 1
                    revision += 1
                }.buttonStyle(Tap())
            }
            if pages.present {
                Text("共 \(pages.total.n) 个页面").bodyText(13)
                LazyVStack(spacing: 0) {
                    ForEach(pages.items.list, id: \.sourceId) { row in
                        Rule()
                        Button {
                            m.navigate(.source(row.sourceId.s))
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(row.title.s).type(14, .semibold)
                                    Text(
                                        row.school.or("学校未知") + " · "
                                            + row.programs.list.map { $0.nameEn.or($0.name.s) }.joined(
                                                separator: "、")
                                    ).bodyText(13)
                                    Text(
                                        "选校组合 \(row.inPortfolios.n) 次 · "
                                            + row.fetchedAt.or("暂无采集时间").prefix(10)
                                    ).type(12, .regular, .dim)
                                }
                                Spacer()
                                Pill(row.snapshotReady.flag ? "可核对" : "缺少快照")
                                Pill(row.status.s)
                            }.multilineTextAlignment(.leading).padding(14)
                        }.buttonStyle(Tap(.row))
                    }
                    Pager(total: pages.total.n, size: 50, page: $page)
                }.box()
            }
        }
    }
    var gaps: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Head(title: "知识缺口")
                Pill(String(queue.gaps.list.count))
                Spacer()
                Picker("缺口", selection: $gapStatus) {
                    Text("待审").tag("open")
                    Text("补采中").tag("recollect_queued")
                    Text("已忽略").tag("dismissed")
                    Text("全部").tag("all")
                }.labelsHidden().frame(width: 120)
            }
            if queue.present && queue.gaps.list.isEmpty { Text("没有待审的知识缺口。").bodyText() }
            ForEach(queue.gaps.list, id: \.id) { g in
                Rule()
                Button {
                    m.modal = .adminGap(g.id.s)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                g.schools.list.map { $0.name.or($0.id.s) }.joined(separator: "、").nonempty
                                    ?? "没认出学校"
                            ).type(14, .semibold)
                            Text(
                                (g.subjectWords.list + g.fields.list + g.topics.list).map(\.s).joined(
                                    separator: "、")
                            ).bodyText(13)
                            Text(
                                m.config.gaps[g.reason.s].or(g.reason.s)
                                    + " · 被问 \(g.reports.n) 次 · \(g.askers.or("未知")) 人 · \(g.lastSeenAt.s.prefix(10))"
                            ).type(12, .regular, .dim)
                        }
                        Spacer()
                        Icon("chevron.right")
                    }.padding(10)
                }.buttonStyle(Tap(.row))
            }
        }
    }
    func load() async {
        let stamp = m.sessionID
        loading = true
        issue = ""
        do {
            var q = ["status": filter, "offset": String((page - 1) * 50)]
            if !query.trim.isEmpty { q["q"] = query.trim }
            async let summary = m.api.get("admin/status")
            async let missing = m.api.get("admin/knowledge-gaps", ["status": gapStatus])
            let next = try await m.api.get("admin/verification", q)
            let (stats, list) = try await (summary, missing)
            try m.verifySession(stamp)
            try Task.checkCancellation()
            pages = next
            queue = list
            status = stats
        } catch {
            if Task.isCancelled { return }
            issue = error.localizedDescription
            if (error as? Problem)?.status == 403 { m.admin = false }
        }
        loading = false
    }
}
private struct RunningStatus: View {
    let m: Workspace
    let info: V
    func counts(_ fields: V) -> String {
        fields.obj.keys.sorted().map { $0 + " " + fields[$0].s }.joined(separator: " · ").nonempty ?? "无"
    }
    private var statistics: [(String, String)] {
        let advisor = info.advisor
        let accounts = "\(info.accounts.total.s)（7 天新增 \(info.accounts.new7d.s)）"
        let turns = "\(advisor.turns24h.s) / \(advisor.turns7d.s)"
        return [
            ("账号", accounts), ("7 天内来过的客户端", info.clientsSeen7d.s), ("24 小时 / 7 天顾问轮次", turns),
        ]
    }

    private var outcomes: String {
        let rows = m.rules("outcomeRows", info.advisor.byOutcome7d).list
        return rows.map { $0.label.s + " " + $0["count"].s }.joined(separator: " · ")
    }

    private var latency: String {
        let ms = info.advisor.latencyMs
        let median = m.rules("seconds", ms.p50).s
        let p95 = m.rules("seconds", ms.p95).s
        return "耗时 p50 / p95  \(median) / \(p95)"
    }

    private var toolUsage: String {
        let advisor = info.advisor
        let sum = advisor.costByDay.list.reduce(0.0) { $0 + $1.costCny.f }
        let cost = String(format: "%.2f", sum)
        let rate = m.rules("toolFailureRate", advisor).s
        return "工具调用失败  \(advisor.toolFailures7d.n) / \(advisor.toolCalls7d.n)  \(rate)    费用 ¥\(cost)"
    }

    private func alertText(_ alert: V) -> String {
        let suffix = alert.mailed.flag ? " · 已发送邮件" : ""
        return "\(alert.at.s) · \(alert.kind.s) · \(alert.summary.s)\(suffix)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Head(title: "运行状况")
            FactStrip(values: statistics)
            Text("7 天结果  " + outcomes).bodyText(13)
            Text("7 天错误  " + counts(info.advisor.errors7d)).bodyText(13)
            Text(latency).bodyText(13)
            Text(toolUsage).bodyText(13)
            Text("提醒  " + counts(info.reminders)).bodyText(13)
            Text("采集  " + counts(info.collection)).bodyText(13)
            ForEach(info.alerts.list, id: \.self) { alert in
                Text(alertText(alert)).bodyText(13, .caution)
            }
        }
    }
}
struct GapPanel: View {
    let m: Workspace
    let id: String
    @State private var gap: V = .null
    @State private var note = ""
    @State private var issue = ""
    @State private var decision = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: "知识缺口")
            if !issue.isEmpty { Text(issue).bodyText(13, .alert) }
            if gap.present {
                Text(gap.schools.list.map { $0.name.or($0.id.s) }.joined(separator: "、")).type(15, .semibold)
                Text(m.config.gaps[gap.reason.s].or(gap.reason.s)).bodyText(13)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if gap.questions.list.isEmpty { Text("提问原文未保存或已过 90 天。").bodyText() }
                        ForEach(gap.questions.list, id: \.self) { q in
                            Text(q.question.s).bodyText(14, .ink).textSelection(.enabled)
                            Text(q.at.s).type(12, .regular, .dim)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 280)
                if gap.reviewNote.present { Text(gap.reviewNote.s).bodyText(13) }
                TextField("处理备注（可选）", text: $note, axis: .vertical).lineLimit(2...5).field(52)
                HStack {
                    if decision.isEmpty {
                        Button("补采") { decision = "recollect" }.buttonStyle(Tap(.primary))
                        Button("忽略") { decision = "dismiss" }.buttonStyle(Tap())
                    } else {
                        Button(decision == "recollect" ? "确认安排补采" : "确认忽略") { Task { await decide() } }
                            .buttonStyle(Tap(.primary))
                        Button("取消") { decision = "" }.buttonStyle(Tap())
                    }
                }.disabled(m.blocked)
            } else if issue.isEmpty {
                ProgressView().controlSize(.small)
            }
        }.task {
            guard m.admin else { return }
            do { gap = try await m.api.get("admin/knowledge-gaps/" + id) } catch {
                issue = error.localizedDescription
            }
        }
    }
    func decide() async {
        guard m.admin, gap.id.s == id, !decision.isEmpty, !m.blocked else { return }
        let stamp = m.sessionID
        m.saving = true
        defer { m.saving = false }
        do {
            try await m.api.send(
                "admin/knowledge-gaps/" + id + "/review", "POST",
                ["decision": V(decision), "note": note.nullable])
            try m.verifySession(stamp)
            m.adminRefresh += 1
            m.modal = nil
            m.toast("处理结果已保存")
        } catch { issue = error.localizedDescription }
    }
}
