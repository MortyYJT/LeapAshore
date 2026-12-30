import SwiftUI

extension Workspace {
    var savedPortfolio: V { rules("toPortfolioItems", saved) }
    var choices: V { draft.present ? draft : savedPortfolio }
    var dirty: Bool { draft.present && rules("draftChanged", draft, savedPortfolio).flag }
    func changeChoices(_ next: V) {
        guard next.isList else { return }
        if !draftBase.present { draftBase = rules("baseOf", savedPortfolio) }
        draft = next
        if !dirty { discardChoices() }
    }
    func discardChoices() {
        draft = .null
        draftBase = .null
    }
    func choose(_ program: V, band: String, manual: Bool) {
        let add: V = [
            "programSlug": program.slug, "program": ["university": program.university, "nameEn": program.name],
            "tier": V(band), "needsReview": V(manual), "status": "considering",
        ]
        changeChoices(rules("addToDraft", choices, add))
    }
    func saveChoices() async throws {
        try authorizeWrite()
        guard dirty, draftBase.isList, partial["applications"] == nil else { throw Problem("请先刷新已保存的选校组合。") }
        let stamp = sessionID
        let payload = try rules.apply("toApplicationRows", [draft])
        saving = true
        defer { saving = false }
        do {
            let reply = try await api.send("applications", "PUT", ["rows": payload, "base": draftBase])
            try verifySession(stamp)
            guard reply.created.n + reply.updated.n + reply.kept.n == payload.list.count else {
                throw Problem("收到的组合数量和提交不一致。请刷新后核对。")
            }
            await loadPrivate()
            try verifySession(stamp)
            guard partial["applications"] == nil else { throw Problem("提交已送达，尚未读回组合。请先刷新核对。") }
            guard !dirty else { throw Problem("服务器组合与草稿仍有差异，请核对。", 409) }
            discardChoices()
            toast("选校组合已保存")
        } catch let p as Problem where p.status == 409 {
            try verifySession(stamp)
            await syncSaved(stamp)
            try verifySession(stamp)
            guard partial["applications"] == nil else { throw Problem("没能读回最新组合，请先刷新。") }
            if !dirty {
                discardChoices()
                toast("组合已同步")
                return
            }
            draftBase = rules("baseOf", savedPortfolio)
            throw p
        }
    }
}

struct PortfolioScreen: View {
    let m: Workspace
    @State private var programs: [String: V] = [:]
    @State private var note = ""
    @State private var conflict = false
    @State private var compact = false
    var items: [V] {
        let rank = ["冲": 1, "稳": 2, "保": 3]
        return m.choices.list.sorted { rank[$0.tier.s, default: 4] < rank[$1.tier.s, default: 4] }
    }
    var body: some View {
        VStack(spacing: 0) {
            Page {
                if !m.signedIn {
                    Splash(title: "选校组合")
                    Gated(m: m)
                } else {
                    let rows = items
                    HStack {
                        Splash(title: "选校组合")
                        Button("从分档结果添加") { m.navigate(.tiers) }.buttonStyle(Tap()).qa("to-tiers")
                    }
                    if let reason = m.partial["applications"] { Text(reason).bodyText(14, .alert) }
                    Rows {
                        ForEach(m.config.statuses.list, id: \.self) { s in
                            let count = rows.filter { $0.status == s[0] }.count
                            if count > 0 { Pill(s[1].s + "  \(count)") }
                        }
                    }
                    VStack(spacing: 0) {
                        if rows.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Head(title: "还没有选校项目")
                                Button("从分档结果添加 →") { m.navigate(.tiers) }.buttonStyle(Tap(.quiet))
                            }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            if !compact {
                                HStack(spacing: 12) {
                                    Text("项目").frame(maxWidth: .infinity, alignment: .leading)
                                    Text("档位").frame(width: 120, alignment: .leading)
                                    Text("官方截止").frame(width: 125, alignment: .leading)
                                    Text("申请状态").frame(width: 140, alignment: .leading)
                                    Text("首选").frame(width: 46)
                                    Spacer().frame(width: 38)
                                }.type(12, .regular, .dim).padding(.horizontal, 16).frame(height: 38)
                            }
                            ForEach(rows, id: \.programSlug) { row in
                                Rule()
                                PortfolioLine(
                                    m: m, item: row, program: programs[row.programSlug.s] ?? .null,
                                    compact: compact
                                )
                                .padding(16).transition(Motion.arrival)
                            }
                        }
                    }.box().disabled(m.blocked).animation(Motion.slide, value: rows.map(\.programSlug))
                        .onGeometryChange(for: Bool.self) {
                            $0.size.width < 815
                        } action: {
                            compact = $0
                        }
                }
            }
            if m.signedIn && (m.dirty || !note.isEmpty) {
                footer.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }.animation(Motion.slide, value: m.dirty)
            .task(id: items.map(\.programSlug)) { await load() }
    }
    var footer: some View {
        let differences = m.rules("draftDifferences", m.choices, m.savedPortfolio)
        return VStack(alignment: .leading, spacing: 9) {
            Rule()
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(note.isEmpty ? "未保存" : note).bodyText(13, note.isEmpty ? .ink : .alert)
                    if m.dirty {
                        Text(
                            "新增 \(differences.onlyMine.list.count) · 修改 \(differences.changed.list.count) · 移除 \(differences.onlyTheirs.list.count)"
                        ).bodyText(12)
                    }
                    if conflict {
                        Text(
                            "服务器上有 "
                                + m.savedPortfolio.list.map {
                                    $0.program.nameEn.or($0.programSlug.s) + "（" + m.status($0.status.s) + "）"
                                }.joined(separator: "、")
                        ).bodyText(12)
                    }
                }
                Spacer()
                Button("放弃修改") {
                    m.discardChoices()
                    note = ""
                    conflict = false
                }.buttonStyle(Tap(.quiet))
                Button(conflict ? "按草稿覆盖保存" : "确认保存") {
                    Task {
                        do {
                            try await m.saveChoices()
                            note = ""
                            conflict = false
                        } catch {
                            note = error.localizedDescription
                            conflict = (error as? Problem)?.status == 409
                        }
                    }
                }.buttonStyle(Tap(.primary)).disabled(!m.dirty || m.partial["applications"] != nil).qa(
                    "portfolio-save")
            }.padding(.horizontal, 28).padding(.bottom, 13).disabled(m.blocked)
        }.background(Color.float)
    }
    func load() async {
        let missing = items.map(\.programSlug.s).filter { programs[$0] == nil }
        guard m.signedIn, !missing.isEmpty else { return }
        for start in stride(from: 0, to: missing.count, by: 50) {
            let group = Array(missing.dropFirst(start).prefix(50))
            do {
                let raw =
                    m.testing
                    ? m.programs
                    : try await m.api.get("programs", ["ids": group.joined(separator: ","), "limit": "100"])
                try Task.checkCancellation()
                for p in m.rules("programViews", raw).list where group.contains(p.slug.s) {
                    programs[p.slug.s] = p
                }
            } catch { return }
        }
    }
}
private struct PortfolioLine: View {
    let m: Workspace
    let item: V, program: V
    let compact: Bool
    var name: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                m.navigate(.program(item.programSlug.s))
            } label: {
                Text(item.program.nameEn.or(program.name.or(item.programSlug.s))).type(14, .semibold)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.buttonStyle(Tap(.row))
            Text(item.program.university.or(program.university.s)).bodyText(13)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var controls: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Pill(m.config.TIER_OF_BAND[item.tier.s].or(item.tier.s), color: .ink)
                if item.needsReview.flag { Pill("未经系统分档", demo: true) }
            }.frame(width: 120, alignment: .leading)
            let deadline = m.rules(
                "deadlineOf",
                item.with([
                    "deadlines": item.collectedDeadlines.present ? item.collectedDeadlines : program.deadlines
                ]), V(m.today))
            VStack(alignment: .leading, spacing: 4) {
                Text(deadline.date.or("待确认")).type(13, .medium, deadline.state.s == "closed" ? .dim : .ink)
                WebLink(
                    label: deadline.state.s == "closed" ? "已截止 · 出处" : deadline.date.present ? "来源" : "去官网查",
                    url: deadline.url.or(program.source.url.s))
            }.frame(width: 125, alignment: .leading).help(deadline.label.s)
            StatusChooser(
                m: m,
                selection: Binding(
                    get: { item.status.s },
                    set: { next in
                        m.changeChoices(m.rules("setStatus", m.choices, item.programSlug, V(next)))
                    }))
            Button {
                m.changeChoices(
                    m.rules("setPrimary", m.choices, item.isPrimary.flag ? .null : item.programSlug))
            } label: {
                Icon(item.isPrimary.flag ? "star.fill" : "star", 18).frame(width: 36, height: 28)
            }
            .buttonStyle(Tap(.row)).frame(width: 46).help("切换首选").qa("primary-" + item.programSlug.s)
            Button("移除") { m.changeChoices(m.rules("removeFromDraft", m.choices, item.programSlug)) }
                .buttonStyle(Tap(.negative)).frame(width: 38)
        }
    }
    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: 12) {
                name
                controls
            }
        } else {
            HStack(spacing: 12) {
                name
                controls
            }
        }
    }
}
