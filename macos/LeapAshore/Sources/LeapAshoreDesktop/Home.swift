import SwiftUI

struct SchoolLabel: View {
    let row: V
    var detail = true
    var body: some View {
        HStack(spacing: 10) {
            Bullet(row: row)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.record.school.s).type(14, .semibold).lineLimit(1)
                if detail || row.shared.flag {
                    Text(row.program.or(row.record.name.s)).type(13, .regular, .sub).lineLimit(1)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).help(row.record.school.s + " · " + row.record.name.s)
    }
}

struct Countdown: View {
    let row: V
    var sidebar = false
    var body: some View {
        Group {
            if row.sent.flag || !row.days.present {
                Text(sidebar ? row.sent.flag ? "已提交" : "待确认" : "—").type(12, .regular, .dim)
            } else if row.days.n < 0 {
                Text("已过").type(12, .regular, .dim)
            } else {
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        if row.days.n == 0 {
                            Text("今天").fontWeight(.semibold)
                        } else {
                            Text(row.days.s).font(.custom("DIN Alternate", size: sidebar ? 14 : 19))
                                .monospacedDigit().contentTransition(.numericText(value: row.days.f))
                            Text("天").font(.system(size: 12)).foregroundStyle(
                                row.soon.flag ? Color.alert : Color.dim)
                        }
                    }.foregroundStyle(row.soon.flag ? Color.alert : Color.ink)
                    if !sidebar && !row.record.checkedAt.present { Text("待核对").type(12, .regular, .dim) }
                }
            }
        }.fixedSize()
    }
}

struct DeadlineTable: View {
    let m: Workspace
    var rows: [V] { m.stats.rows.list }
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var shown = false
    private let height: CGFloat = 64
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let compact = w < 748
            let name: CGFloat = compact ? max(132, w * 0.31) : 228
            let status: CGFloat = compact ? 0 : 96
            let due: CGFloat = compact ? 52 : 72
            let gap: CGFloat = compact ? 10 : 16
            let left = name + gap + 14
            let span = max(50, w - left - status - due - (compact ? 1 : 2) * gap - 50)
            let length = CGFloat(rows.count) * height
            ZStack(alignment: .topLeading) {
                HStack(spacing: gap) {
                    Text("申请").frame(width: name, alignment: .leading)
                    Spacer(minLength: 0)
                    Text("还剩").frame(width: due, alignment: .trailing)
                    if !compact { Text("状态与材料").frame(width: status, alignment: .leading) }
                }.type(12, .regular, .dim).frame(height: 32)
                Rectangle().fill(Color.alert.opacity(0.065)).frame(
                    width: max(0, m.stats.soonPosition.f * span), height: length
                ).offset(x: left, y: 32)
                ForEach(m.stats.ticks.list, id: \.date.s) { tick in
                    let x = left + tick.position.f * span
                    Rectangle().fill(Color.edge).frame(width: 1, height: length + 8).offset(x: x, y: 24)
                    if !tick.label.s.isEmpty && (span > 360 || Int((tick.position.f * 10).rounded()) % 2 == 0)
                        && tick.position.f * span > 63
                    {
                        Text(tick.label.s).type(12, .regular, .dim).frame(height: 32).offset(x: x + 5)
                    }
                }
                Text("今天 " + String(m.today.suffix(5)).replacingOccurrences(of: "-", with: "/"))
                    .type(12, .semibold).frame(height: 32).background(Color.paper).offset(x: left - 6)
                ForEach(Array(rows.enumerated()), id: \.element.record.id.s) { index, row in
                    let y = 32 + CGFloat(index) * height
                    let muted = !m.picked.isEmpty && m.picked != row.record.id.s
                    Rule().offset(y: y)
                    Button {
                        m.showRecord(row.record)
                    } label: {
                        HStack(spacing: gap) {
                            SchoolLabel(row: row).frame(width: name)
                            strip(row, span: span).frame(maxWidth: .infinity, alignment: .leading)
                            Countdown(row: row).frame(width: due, alignment: .trailing)
                            if !compact { progress(row).frame(width: status, alignment: .leading) }
                        }.frame(height: height)
                    }.buttonStyle(Tap(.row)).offset(y: y).opacity(muted ? 0.32 : 1)
                        .animation(reduced ? nil : Motion.slide, value: muted).qa("home-row-" + String(index))
                }
                Rule().offset(y: 32 + length)
                Capsule().fill(Color.ink).frame(width: 12, height: max(0, length - 20)).offset(
                    x: left - 6, y: 42
                ).allowsHitTesting(false)
                Text("两周内").type(12, .regular, .alert).offset(x: left, y: 36 + length)
            }
        }.frame(height: 54 + height * CGFloat(rows.count))
            .onAppear { withAnimation(reduced ? nil : Motion.ink.delay(0.06)) { shown = true } }
    }
    private func strip(_ row: V, span: CGFloat) -> some View {
        let missing = !row.days.present && !row.sent.flag
        let off = !row.position.present && !missing
        let color: Color = row.sent.flag ? .track("retired") : .track(row.line.s)
        let extent = span * (missing ? 0.42 : row.position.f)
        let end = extent * (shown || reduced ? 1 : 0)
        return ZStack(alignment: .leading) {
            if off {
                Text(row.date.s + (row.sent.flag ? "" : " 已过")).type(12, .regular, .dim).offset(x: 26)
            } else {
                Path { p in
                    p.move(to: CGPoint(x: 14, y: 24))
                    p.addLine(to: CGPoint(x: 14 + extent, y: 24))
                }.trim(from: 0, to: shown || reduced ? 1 : 0).stroke(
                    color, style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: missing ? [0.1, 11.6] : []))
                if !row.beyond.flag {
                    Circle().fill(row.record.materialsReady.flag || row.sent.flag ? color : Color.paper)
                        .overlay(
                            Circle().strokeBorder(
                                color,
                                style: StrokeStyle(lineWidth: missing ? 1.8 : 3.2, dash: missing ? [5, 4] : []))
                        )
                        .frame(width: 16, height: 16).offset(x: 6 + end)
                }
                Text(missing ? "待确认" : row.date.s)
                    .font(missing ? .system(size: 12) : .custom("DIN Alternate", size: 13))
                    .foregroundStyle(Color.sub).fixedSize().offset(x: 27 + end)
            }
        }.frame(height: 48).animation(reduced ? nil : Motion.ink, value: row.position)
    }
    @ViewBuilder private func progress(_ row: V) -> some View {
        if row.sent.flag {
            HStack(spacing: 4) {
                Icon("check", 12)
                Text("已提交")
            }.type(12, .regular, .dim)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Pill(m.status(row.record.status.s), demo: row.record.status.s == "considering")
                HStack(spacing: 5) {
                    Circle().fill(row.record.materialsReady.flag ? Color.track(row.line.s) : .clear)
                        .frame(width: 8, height: 8).overlay(
                            Circle().strokeBorder(Color.track(row.line.s), lineWidth: 2))
                    Text(row.materials.or("材料待核对")).type(12, .regular, .dim).lineLimit(1)
                }
            }
        }
    }
}

struct OverviewScreen: View {
    let m: Workspace

    private func nextStatus(_ action: V) -> String {
        let row = action.row
        if action.kind.s == "confirm" { return "截止日期待确认" }
        if action.kind.s == "passed" { return "已截止 · " + row.record.deadline.s }
        let time = row.days.n == 0 ? "今天截止" : "剩余 " + row.days.s + " 天"
        return time + " · " + m.rules("overviewMaterials", row.record).s
    }
    var body: some View {
        Page {
            HStack(spacing: 12) {
                Splash(title: "总览", sample: !m.signedIn && !m.rows.list.isEmpty)
                if m.signedIn {
                    Button("添加申请") { m.modal = .editor(nil) }.buttonStyle(Tap(.primary))
                } else {
                    GuestLogin(m: m)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Head(title: "截止日期")
                    Spacer()
                    Button("浏览学校库") { m.navigate(.schools) }.buttonStyle(Tap(.quiet)).qa("browse")
                }
                if !m.stats.rows.list.isEmpty {
                    DeadlineTable(m: m)
                } else {
                    Text(m.stats.total.n == 0 ? "暂无申请" : "暂无截止日期").bodyText(13)
                }
            }.arrive(0.025)
            if !m.stats.next.list.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Head(title: "接下来").padding(.bottom, 12)
                    ForEach(Array(m.stats.next.list.enumerated()), id: \.element.row.record.id.s) { i, a in
                        let record = a.row.record
                        Rule()
                        HStack(spacing: 16) {
                            SchoolLabel(row: a.row, detail: false).frame(maxWidth: 228)
                            Text(nextStatus(a)).bodyText().frame(maxWidth: .infinity, alignment: .leading)
                            Button(
                                ["confirm": "让顾问去查", "submit": "标记为已提交", "passed": "更新日期"][a.kind.s] ?? "更新材料"
                            ) {
                                if a.kind.s == "confirm" {
                                    m.ask(m.rules("deadlineQuestion", record).s)
                                } else if a.kind.s == "materials" {
                                    m.picked = record.id.s
                                    m.focusedMaterials = m.signedIn
                                    m.navigate(.materials)
                                } else {
                                    m.gate {
                                        if a.kind.s == "submit" {
                                            Task { await m.patchStatus(record, to: "submitted") }
                                        } else {
                                            m.modal = .editor(record.id.s)
                                        }
                                    }
                                }
                            }.buttonStyle(
                                Tap(m.signedIn && a.kind.s != "submit" && i == 0 ? .primary : .secondary)
                            ).disabled(m.blocked).qa("next-" + String(i))
                        }.frame(minHeight: 51)
                    }
                    Rule()
                }.padding(.top, 5).arrive(0.068)
            }
            if m.signedIn, !m.stats.rows.list.isEmpty,
                let phase = m.schedule.drawing.stretches.list.first(where: { $0.phase.current.flag })
            {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Head(title: phase.phase.title.s)
                        Pill("当前")
                        Spacer()
                        Button("申请路线图") { m.navigate(.roadmap) }.buttonStyle(Tap(.quiet))
                    }
                    ForEach(phase.jobs.list.filter { !$0.done.flag }.prefix(3), id: \.materialId.s) { job in
                        Rule()
                        Button {
                            Task { await m.toggleJob(job) }
                        } label: {
                            HStack(spacing: 10) {
                                Icon("unsynced")
                                Text(job.label.s)
                                Spacer()
                                Text(job.state.s).type(12, .regular, .dim)
                            }
                        }.buttonStyle(Tap(.row)).disabled(m.saving)
                    }
                }
            }
        }
    }
}
