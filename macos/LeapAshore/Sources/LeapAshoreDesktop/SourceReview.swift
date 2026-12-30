import SwiftUI

struct SourceReview: View {
    let m: Workspace
    let id: String
    @State private var detail: V = .null
    @State private var read = false
    @State private var confirmRevoke = false
    @State private var issue = ""
    @State private var retry = 0
    var url: String { "admin/verification/" + id }
    var quotes: [V] { detail.programs.list.flatMap { $0.fields.list.flatMap { $0.quotes.list } } }
    var body: some View {
        Page {
            Button("← 人工核验") { m.navigate(.admin) }.buttonStyle(Tap(.quiet))
            if !issue.isEmpty { Callout(note: issue) { Button("重新读取") { retry += 1 }.buttonStyle(Tap()) } }
            if m.admin && detail.present {
                Splash(
                    title: detail.source.title.s,
                    note: "采集版本 \(detail.version.versionNo.n) · " + detail.version.fetchedAt.s)
                WebLink(label: "查看原始网页", url: detail.source.url.s)
                ForEach(detail.programs.list, id: \.id) { program in
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Head(title: program.nameEn.or(program.name.s))
                            Spacer()
                            Pill(program.dataStatus.s)
                        }
                        Text(program.school.s).bodyText(13)
                        ForEach(program.fields.list, id: \.key) { field in
                            Rule()
                            Text(field.label.s).type(14, .medium)
                            Text(field.values.list.map(\.s).joined(separator: "、")).bodyText(14, .ink)
                            ForEach(field.quotes.list, id: \.self) { quote in
                                Text(quote["text"].s).bodyText(13)
                                WebLink(label: "原文链接", url: quote.sourceUrl.s)
                            }
                        }
                    }.textSelection(.enabled).padding(20).box()
                }
                Head(title: "快照正文")
                ForEach(detail.pages.list, id: \.url) { page in
                    SnapshotPage(
                        m: m, page: page,
                        quotes: quotes.filter {
                            page.own.flag ? !$0.sourceUrl.present : $0.sourceUrl == page.url
                        })
                }
                actions
                if !detail.history.list.isEmpty {
                    Head(title: "核验记录")
                    ForEach(detail.history.list, id: \.self) { h in
                        Text(
                            [
                                h.action.s == "verify" ? "确认核验" : "撤销核验", h.at.s, h.by.or("未知"),
                                String(h.contentSha256.s.prefix(14)),
                            ].joined(separator: " · ")
                        ).bodyText(13)
                    }
                }
            } else if issue.isEmpty && m.admin {
                ProgressView().controlSize(.small)
            }
        }.task(id: retry) {
            guard m.admin else { return }
            do {
                let stamp = m.sessionID
                let fresh = try await m.api.get(url)
                try m.verifySession(stamp)
                guard fresh.source.id.s == id else { throw Problem("页面身份不一致，请重新读取。") }
                detail = fresh
                read = false
                issue = ""
                confirmRevoke = false
            } catch { issue = error.localizedDescription }
        }
    }
    var actions: some View {
        let gate = m.rules("confirmGate", detail)
        return VStack(alignment: .leading, spacing: 12) {
            Head(title: "确认")
            if detail.source.verifiedAt.present {
                Text("已核验").bodyText()
                if confirmRevoke {
                    HStack {
                        Button("确认撤销核验") { Task { await act(true) } }.buttonStyle(Tap(.destructive))
                        Button("取消") { confirmRevoke = false }.buttonStyle(Tap())
                    }
                } else {
                    Button("撤销核验") { confirmRevoke = true }.buttonStyle(Tap())
                }
            } else {
                Toggle("我已逐条对照上面的值、引文和快照，它们和官网这一版一致", isOn: $read).toggleStyle(.checkbox).disabled(
                    !gate.enabled.flag)
                if gate.reason.present { Text(gate.reason.s).bodyText(13, .caution) }
                Button("确认核验") { Task { await act(false) } }.buttonStyle(Tap(.primary)).disabled(
                    !read || !gate.enabled.flag)
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading).box().disabled(m.blocked)
    }
    func act(_ revoke: Bool) async {
        guard m.admin, !m.blocked, detail.source.id.s == id,
            revoke ? confirmRevoke : read && m.rules("confirmGate", detail).enabled.flag
        else { return }
        let stamp = m.sessionID
        m.saving = true
        defer {
            m.saving = false
            read = false
            confirmRevoke = false
        }
        do {
            let body: V? =
                revoke ? nil : ["contentSha256": detail.version.contentSha256, "digest": detail.digest]
            let fresh = try await m.api.send(url + (revoke ? "/revoke" : "/verify"), "POST", body)
            try m.verifySession(stamp)
            guard fresh.source.id.s == id else { throw Problem("请刷新并核对服务器上的状态。") }
            issue = ""
            detail = fresh
            m.adminRefresh += 1
            m.toast(revoke ? "已撤销核验" : "已确认核验")
        } catch {
            issue = error.localizedDescription
            m.report(error)
        }
    }
}
private struct SnapshotPage: View {
    let m: Workspace
    let page: V
    let quotes: [V]
    var body: some View {
        let match = m.rules("highlightQuotes", V(page["text"].s), .array(quotes.map { $0["text"] }))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                WebLink(label: page.title.or(page.url.s), url: page.url.s)
                Spacer()
                if page.own.flag { Pill("当前页面") }
                if page.matchesVersion.present && !page.matchesVersion.flag { Pill("版本不一致", color: .caution) }
            }
            if !match.missing.list.isEmpty {
                Text("未定位的引文\n" + match.missing.list.map(\.s).joined(separator: "\n")).bodyText(13, .caution)
            }
            if !page["text"].s.isEmpty {
                ScrollView {
                    Text(highlight(match.segments.list)).bodyText(14, .ink).textSelection(.enabled).frame(
                        maxWidth: .infinity, alignment: .leading)
                }.frame(height: 300)
            } else {
                Text("没有可用的快照正文。").bodyText()
            }
        }.padding(18).box()
    }
    func highlight(_ parts: [V]) -> AttributedString {
        var text = AttributedString()
        for part in parts {
            var piece = AttributedString(part["text"].s)
            if part.mark.flag {
                piece.backgroundColor = Color.marker
                piece.foregroundColor = Color.markText
            }
            text.append(piece)
        }
        return text
    }
}
