import SwiftUI

struct MaterialsScreen: View {
    let m: Workspace
    var board: V { m.materials }
    var lines: [V] { board.lines.list + board.unread.list + board.silent.list + board.manual.list }
    var same: [V] { board.shared.list.filter { $0.uniform.flag } }
    var mixed: [V] { board.shared.list.filter { !$0.uniform.flag } }
    var body: some View {
        Page {
            HStack(spacing: 12) {
                Splash(title: "材料", sample: !m.signedIn)
                if board.total.n > 0 { Text("已备好 \(board.done.n)/\(board.total.n)").type(13, .regular, .sub) }
                if !m.signedIn { GuestLogin(m: m) }
            }
            if lines.isEmpty {
                Button("添加申请项目") { m.navigate(.applications) }.buttonStyle(Tap(.primary))
            } else {
                if board.geometry.paths.list.count + board.geometry.dotted.list.count > 0 {
                    mapSection
                }
                if !board.shared.list.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        let done = board.shared.list.filter {
                            $0.requirements.list.allSatisfy { $0.ready.flag }
                        }.count
                        HStack {
                            Head(title: "通用材料")
                            Spacer()
                            Text("已备好 \(done)/\(board.shared.list.count)").type(12, .regular, .sub)
                        }
                        ForEach(same, id: \.type) { column in
                            SimpleRequirement(m: m, col: column)
                        }
                        if !mixed.isEmpty {
                            details(mixed)
                        }
                    }.padding(.top, 9).arrive(0.1)
                }
                if !board.differing.list.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Head(
                            title: board.shared.list.count > 0 || board.lines.list.count > 1
                                ? "项目专属材料" : "官网要求")
                        details(board.differing.list)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Head(title: "自定义清单")
                    ForEach(lines, id: \.record.id) { line in
                        VStack(alignment: .leading, spacing: 8) {
                            Rule()
                            HStack(spacing: 10) {
                                Bullet(row: line)
                                Button(line.record.school.s) { m.showRecord(line.record) }.buttonStyle(
                                    Tap(.quiet))
                                Text(line.record.name.s).type(13, .regular, .sub).lineLimit(1)
                                Spacer()
                                WebLink(
                                    label: "官网", url: line.record.materialsPageUrl.or(line.record.sourceUrl.s))
                            }
                            if line.record.materialsUnread.flag || !line.record.materialsUnread.s.isEmpty {
                                Text("官网清单不完整").bodyText(13, .caution)
                            }
                            OwnList(m: m, record: line.record)
                        }.opacity(m.picked.isEmpty || line.record.id.s == m.picked ? 1 : 0.55)
                    }
                }
            }
            if m.signedIn { DocumentLibrary(m: m) }
        }
    }
    var mapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Head(title: "材料要求")
                Spacer()
                legend(.sub, "已备好")
                legend(.paper, "未备好")
                legend(.marker, "额外要求")
            }
            MaterialsGraph(m: m)
        }
    }
    func legend(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).overlay(Circle().strokeBorder(Color.sub, lineWidth: 2.4)).frame(
                width: 13, height: 13)
            Text(name).type(12, .regular, .sub)
        }
    }
    func details(_ list: [V]) -> some View {
        VStack(spacing: 0) {
            Rule()
            HStack(spacing: 12) {
                Text("材料").frame(width: 92, alignment: .leading)
                Text("要求")
                Spacer()
                Text("已备好")
            }.type(12, .regular, .sub).frame(height: 32)
            ForEach(list, id: \.type) { c in
                Rule()
                MaterialRequirement(m: m, col: c).padding(.vertical, 14)
            }
        }
    }
}
private struct SimpleRequirement: View {
    let m: Workspace
    let col: V
    var body: some View {
        let requirements = col.requirements.list
        let done = requirements.filter { $0.ready.flag }.count
        HStack(spacing: 10) {
            Button {
                m.gate {
                    Task {
                        let goal = done != requirements.count
                        for req in requirements where req.ready.flag != goal {
                            await m.toggleChecks(req.line.record, items: req.entries.list, ready: goal)
                            if m.errorMessage != nil { break }
                        }
                    }
                }
            } label: {
                Icon(
                    done == requirements.count ? "checkmark.square.fill" : done > 0 ? "minus.square" : "square")
                Text(
                    col.name.s + "  "
                        + m.rules("countLabel", col.type, requirements.first?.entries[0].count ?? .null).s
                ).type(14, .medium)
                Text("\(done)/\(requirements.count) 个项目已备好").type(13, .regular, .sub)
            }.buttonStyle(Tap(.ghost)).disabled(m.blocked)
            Sources(requests: requirements)
        }
    }
}
private struct MaterialRequirement: View {
    let m: Workspace
    let col: V
    var requests: [V] { col.requirements.list }
    var common: [V] { requests.filter { !$0.differs.flag } }
    var grouped: Bool { col.common.present && common.count > 1 }
    var separate: [V] { grouped ? requests.filter { $0.differs.flag } : requests }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(m.rules("typeLabel", col.type).s).type(14, .semibold).frame(width: 92, alignment: .leading)
                .padding(.top, 1)
            details.frame(maxWidth: .infinity, alignment: .leading)
            Rows(gap: 6) {
                ForEach(requests, id: \.line.record.id) { req in
                    readinessButton(req)
                }
            }.frame(width: CGFloat(min(4, requests.count) * 52 - 6), alignment: .trailing)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if grouped {
                Rows(gap: 5) { ForEach(common, id: \.line.record.id) { r in Bullet(row: r.line) } }
                Text(col.common.s.isEmpty ? "份数未注明" : "要 " + col.common.s).bodyText(14, .ink)
                Sources(requests: common)
            }
            ForEach(separate, id: \.line.record.id) { req in
                requirement(req)
            }
            if !col.absent.list.isEmpty {
                let schools = col.absent.list.map(\.record.school.s).joined(separator: "、")
                Text(schools + " · 未列出").bodyText(12, .dim)
            }
        }
    }

    private func requirement(_ req: V) -> some View {
        let needsReview = req.entries.list.contains { $0.changed.flag && !$0.ready.flag }
        return VStack(alignment: .leading, spacing: 6) {
            Bullet(row: req.line).help(req.line.record.school.s)
            description(req).bodyText(14, .ink).textSelection(.enabled)
            if needsReview {
                Text("官网要求变更 · 待核对").bodyText(12, .caution)
            }
            Sources(requests: [req])
        }.opacity(dim(req.line))
    }

    private func readinessButton(_ req: V) -> some View {
        let record = req.line.record
        let ready = req.ready.flag
        let status = ready ? "已备好" : "未备好"
        let label = record.school.s + "的" + col.name.s
        let hint = record.school.s + " · " + col.name.s + status
        return Button {
            Task { await m.toggleChecks(record, items: req.entries.list, ready: !ready) }
        } label: {
            Bullet(row: req.line, hollow: !ready)
        }
        .buttonStyle(.plain).disabled(m.blocked).opacity(dim(req.line))
        .help(hint).accessibilityLabel(label).accessibilityValue(status)
    }

    func dim(_ line: V) -> Double { m.picked.isEmpty || m.picked == line.record.id.s ? 1 : 0.38 }
    func description(_ req: V) -> Text {
        var a = AttributedString()
        for entry in req.entries.list {
            if !a.characters.isEmpty { a.append(AttributedString("；")) }
            let other = entry.type.s == "other"
            var label = AttributedString(
                other
                    ? m.rules("materialName", entry).s
                    : m.rules("countLabel", entry.type, entry.count).or(entry.note.s.isEmpty ? "要交" : "另有说明"))
            if req.differs.flag {
                label.backgroundColor = Color.marker
                label.foregroundColor = Color.markText
                label.font = Font.system(size: 14, weight: .semibold)
            }
            a.append(label)
            if !other && !entry.note.s.isEmpty { a.append(AttributedString("，" + entry.note.s)) }
        }
        return Text(a)
    }
}
private struct Sources: View {
    let requests: [V]
    @State private var show = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(Motion.slide) { show.toggle() }
            } label: {
                Text(show ? "收起出处" : "出处").underline().type(12, .regular, .dim)
            }
            .buttonStyle(.plain).qa(
                "material-quote-" + (requests.first?.line.code.s ?? "") + "-"
                    + (requests.first?.entries[0].type.s ?? ""))
            if show {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(requests, id: \.line.record.id) { req in
                        ForEach(req.entries.list, id: \.key) { entry in
                            Text(entry.quote.or(entry.note.s)).bodyText(13).textSelection(.enabled)
                            WebLink(label: req.line.record.school.s + "官网", url: entry.sourceUrl.s)
                        }
                    }
                }.padding(12).background(Color.rail, in: RoundedRectangle(cornerRadius: 6)).transition(
                    Motion.arrival
                ).qa("material-open")
            }
        }
    }
}
struct OwnList: View {
    let m: Workspace
    let record: V
    @State private var adding = false
    @State private var text = ""
    @State private var editing: V = .null
    var items: [V] { record.customMaterials.list }
    func save(_ list: [V]) {
        Task {
            do {
                try await m.edit(record, fields: ["customMaterials": .array(list)])
                adding = false
                text = ""
                editing = .null
            } catch { m.report(error) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items, id: \.id) { item in
                HStack {
                    Toggle(
                        item.label.s,
                        isOn: Binding(
                            get: { item.done.flag },
                            set: { value in
                                save(items.map { $0.id == item.id ? item.with(["done": V(value)]) : $0 })
                            })
                    ).toggleStyle(.checkbox)
                    Spacer()
                    IconButton("pencil", "编辑") {
                        editing = item.id
                        text = item.label.s
                        adding = true
                    }
                    IconButton("minus.circle", "移除") { save(items.filter { $0.id != item.id }) }
                }
            }
            if adding {
                HStack {
                    TextField("材料名称", text: $text).field().onSubmit { add() }
                    Button("保存") { add() }.buttonStyle(Tap(.primary, small: true)).disabled(
                        text.trim.isEmpty || text.trim.count > 200)
                    Button("取消") {
                        adding = false
                        text = ""
                        editing = .null
                    }.buttonStyle(Tap(.ghost))
                }
            } else if items.count < 40 {
                Button("＋ 添加一项") { m.gate { adding = true } }.buttonStyle(Tap(.quiet))
            }
        }.disabled(m.blocked)
    }
    func add() {
        guard !text.trim.isEmpty, text.trim.count <= 200 else { return }
        if editing.present {
            save(items.map { $0.id == editing ? $0.with(["label": V(text.trim)]) : $0 })
        } else {
            save(
                items + [
                    [
                        "id": V(
                            "c-"
                                + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(
                                    12)), "label": V(text.trim), "done": false,
                    ]
                ])
        }
    }
}
