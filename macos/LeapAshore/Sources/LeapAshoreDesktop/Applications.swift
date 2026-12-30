import SwiftUI

struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder let control: Content
    init(_ title: String, @ViewBuilder control: () -> Content) {
        label = title
        self.control = control()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).type(13, .medium, .sub)
            control.accessibilityLabel(label)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension Binding where Value == V {
    func string(_ key: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue[key].s }, set: { wrappedValue[key] = V($0) })
    }
    func boolean(_ key: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue[key].flag }, set: { wrappedValue[key] = V($0) })
    }
}
struct StatusChooser: View {
    let m: Workspace
    @Binding var selection: String
    var all = false
    var body: some View {
        Picker("申请状态", selection: $selection) {
            if all { Text("全部状态").tag("all") }
            ForEach(m.config.statuses.list, id: \.self) { pair in Text(pair[1].s).tag(pair[0].s) }
        }.labelsHidden().frame(width: 140).controlSize(.large)
    }
}
struct ApplicationsScreen: View {
    let m: Workspace
    @State private var status = "all"
    var sorted: [V] {
        m.rows.list.filter { status == "all" || $0.status.s == status }.sorted {
            ($0.deadline.or("9999"), $0.id.s) < ($1.deadline.or("9999"), $1.id.s)
        }
    }
    var body: some View {
        ScrollViewReader { scroll in
            Page {
                Splash(title: "我的申请")
                if !m.signedIn {
                    Gated(m: m)
                } else {
                    HStack(spacing: 10) {
                        Button("添加申请项目") { m.modal = .editor(nil) }.buttonStyle(Tap(.primary)).qa("new-record")
                        Button("管理选校组合") { m.navigate(.portfolio) }.buttonStyle(Tap())
                        Spacer()
                        StatusChooser(m: m, selection: $status, all: true)
                    }
                    if let issue = m.partial["application-records"] { Text(issue).bodyText(14, .alert) }
                    if sorted.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Head(title: "暂无申请项目")
                            Button("浏览学校库 →") { m.navigate(.schools) }.buttonStyle(Tap(.quiet))
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(20).box()
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sorted, id: \.id) { row in
                                Rule()
                                ApplicationCard(m: m, row: row).id(row.id.s)
                            }
                        }.animation(Motion.page, value: status)
                    }
                }
            }.onChange(of: m.picked, initial: true) { _, id in
                if !id.isEmpty { withAnimation(Motion.slide) { scroll.scrollTo(id, anchor: .center) } }
            }.onChange(of: m.changedID) { _, id in if !id.isEmpty { scroll.scrollTo(id, anchor: .center) } }
        }
    }
}
private struct ApplicationCard: View {
    let m: Workspace
    let row: V
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.school.s + (row.round.s.isEmpty ? "" : " · " + row.round.s)).type(
                        13, .regular, .sub)
                    Text(row.name.s).type(17, .semibold).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                StatusChooser(
                    m: m,
                    selection: Binding(
                        get: { row.status.s },
                        set: { next in
                            if next != row.status.s { Task { await m.patchStatus(row, to: next) } }
                        })
                ).disabled(m.blocked)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(m.rules("deadlineLabel", row, V(m.today)).s)
                    HStack(spacing: 6) {
                        Text(
                            row.checkedAt.present
                                ? "已自行核对 · " + String(row.checkedAt.s.prefix(10))
                                : row.deadlineOrigin.s == "collected" ? "学校库采集 · 待核对" : "待自行核对"
                        ).type(12, .regular, .sub)
                        WebLink(label: "查看来源", url: row.sourceUrl.s)
                    }
                }
                Spacer()
                Text(m.rules("materialsSummary", row).s).bodyText(13)
            }
            if !row.materialNotes.s.isEmpty { Text(row.materialNotes.s).bodyText().textSelection(.enabled) }
            HStack(spacing: 16) {
                Button("编辑申请") { m.modal = .editor(row.id.s) }.buttonStyle(Tap(.secondary, small: true)).qa(
                    "edit-" + row.id.s)
                if row.programId.present {
                    Button("项目详情") { m.navigate(.program(row.programId.s)) }.buttonStyle(Tap(.quiet))
                }
                if ["applying", "considering"].contains(row.status.s) {
                    Button("材料清单") {
                        m.picked = row.id.s
                        m.focusedMaterials = true
                        m.navigate(.materials)
                    }.buttonStyle(Tap(.quiet)).qa("materials-" + row.id.s)
                }
                Spacer()
                Button("移除") { m.modal = .removal(row.id.s) }.buttonStyle(Tap(.negative)).disabled(m.blocked)
            }
        }.padding(.horizontal, 10).padding(.vertical, 15)
            .background(m.picked == row.id.s ? Color.hover : Color.clear, in: RoundedRectangle(cornerRadius: 7))
    }
}
struct RemoveApplication: View {
    let m: Workspace
    let id: String
    @State private var record: V = .null
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: "移除申请")
            Text(record.school.s + " · " + record.name.s).bodyText(14, .ink)
            Text(record.programId.present ? "将一并移除选校记录、截止日期、材料清单和备注。" : "将一并移除截止日期、材料清单和备注。")
                .bodyText()
            HStack {
                Spacer()
                Button("取消") { m.modal = nil }.buttonStyle(Tap())
                Button("确认移除") {
                    Task {
                        do {
                            try await m.remove(record)
                            m.modal = nil
                        } catch {
                            m.modal = nil
                            m.report(error)
                        }
                    }
                }.buttonStyle(Tap(.destructive)).disabled(
                    !record.version.present || record.version != m.item(id).version)
            }.disabled(m.blocked)
        }.onAppear { record = m.item(id) }
    }
}
struct ApplicationEditor: View {
    let m: Workspace
    let id: String?
    @State private var original: V = .null
    @State private var form: V = [:]
    @State private var ticks: V = [:]
    @State private var custom: [V] = []
    @State private var customName = ""
    @State private var confirm = false
    @State private var conflict: V = .null
    @State private var error = ""
    @State private var createKey = UUID().uuidString
    func load(_ row: V) {
        original = row
        form = row.present ? row : ["status": "considering"]
        custom = row.customMaterials.list
        ticks = [:]
        customName = ""
        error = ""
        conflict = .null
        confirm = false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            SheetHeader(m: m, title: original.id.present ? "编辑申请项目" : "添加申请项目")
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if original.programId.present {
                        Text(original.school.s + " · " + original.name.s).bodyText(15, .ink)
                    } else {
                        HStack(spacing: 12) {
                            LabeledField("学校名称") {
                                TextField("学校名称", text: $form.string("school")).field().qa("record-school")
                            }
                            LabeledField("项目名称") { TextField("项目名称", text: $form.string("name")).field() }
                        }
                    }
                    HStack(spacing: 12) {
                        LabeledField("申请轮次") { TextField("", text: $form.string("round")).field() }
                        LabeledField("申请状态") { StatusChooser(m: m, selection: $form.string("status")) }.frame(
                            width: 146)
                    }
                    HStack(spacing: 12) {
                        LabeledField("截止日期") { TextField("YYYY-MM-DD", text: $form.string("deadline")).field() }
                            .frame(width: 164)
                        LabeledField("日期来源链接") {
                            TextField("https://…", text: $form.string("sourceUrl")).field()
                        }
                    }
                    Toggle("我已自行核对本轮截止日期与来源", isOn: $confirm).toggleStyle(.checkbox)
                    Rule()
                    checklist
                    LabeledField("材料与准备备注") {
                        TextField("", text: $form.string("materialNotes"), axis: .vertical).lineLimit(
                            3...8
                        ).field(72)
                    }
                }.padding(2).padding(.trailing, 5).disabled(m.saving)
            }
            if !error.isEmpty { Text(error).bodyText(13, .alert) }
            if conflict.present {
                VStack(alignment: .leading, spacing: 6) {
                    Text("其他设备已更新申请").bodyText(13, .caution)
                    Text(
                        [
                            conflict.school.s, conflict.name.s, conflict.round.s, m.status(conflict.status.s),
                            conflict.deadline.s, conflict.materialNotes.s,
                        ].filter { !$0.isEmpty }.joined(separator: " · ")
                    ).bodyText(13).lineLimit(3)
                    Button("载入最新记录，放弃本次修改") { load(conflict) }.buttonStyle(Tap(.quiet))
                }
            }
            HStack {
                if id == nil {
                    Button("从学校库选择") {
                        m.modal = nil
                        m.navigate(.schools)
                    }.buttonStyle(Tap(.quiet))
                }
                Spacer()
                Button("取消") { m.modal = nil }.buttonStyle(Tap())
                Button(conflict.present ? "按本次填写保存" : "保存") { Task { await save() } }.buttonStyle(Tap(.primary))
                    .qa("record-save")
            }.disabled(m.blocked)
        }.onAppear { load(id.map(m.item) ?? .null) }
            .onChange(of: form.deadline) { confirm = false }.onChange(of: form.sourceUrl) { confirm = false }
            .onChange(of: form.round) { confirm = false }
    }
    var checklist: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Head(title: "材料清单")
                Spacer()
                WebLink(label: "官网出处", url: original.materialsPageUrl.s)
            }
            if original.materialsUnread.flag || !original.materialsUnread.s.isEmpty {
                Text("官网清单不完整").bodyText(13, .caution)
            }
            ForEach(original.materials.list, id: \.key) { item in
                HStack(alignment: .top) {
                    Toggle(
                        m.rules("materialName", item).s,
                        isOn: Binding(
                            get: { ticks[item.key.s].present ? ticks[item.key.s].flag : item.ready.flag },
                            set: { ticks[item.key.s] = V($0) })
                    ).toggleStyle(.checkbox)
                    if item.type.s != "other" && item.note.present { Text(item.note.s).bodyText(12) }
                    if item.changed.flag { Pill("要求有变", color: .caution) }
                    Spacer()
                    WebLink(label: "出处", url: item.sourceUrl.s)
                }.help(item.quote.s)
            }
            ForEach(custom.indices, id: \.self) { i in
                HStack {
                    Toggle("备好", isOn: $custom[i].boolean("done")).labelsHidden().toggleStyle(.checkbox)
                    TextField("材料名称", text: $custom[i].string("label")).field()
                    IconButton("minus.circle", "移除") { custom.remove(at: i) }
                }
            }
            if custom.count < 40 {
                HStack {
                    TextField("自定义材料", text: $customName).field().onSubmit { appendItem() }
                    Button("添加一项") { appendItem() }.buttonStyle(Tap()).disabled(
                        customName.trim.isEmpty || customName.count > 200)
                }
            }
        }
    }
    func appendItem() {
        guard !customName.trim.isEmpty, customName.count <= 200, custom.count < 40 else { return }
        let id = "c-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)
        custom.append(["id": V(id), "label": V(customName.trim), "done": false])
        customName = ""
    }
    func payload() throws -> V {
        if id != nil && !original.id.present { throw Problem("已找不到这条记录，请关闭后刷新。") }
        if !original.programId.present && (form.school.s.trim.isEmpty || form.name.s.trim.isEmpty) {
            throw Problem("请填写学校名称和项目名称。")
        }
        if form.school.s.count > 200 || form.name.s.count > 300 || form.round.s.count > 120
            || form.materialNotes.s.count > 10000
        {
            throw Problem("学校名称、项目名、申请轮次或准备备注过长。")
        }
        let date = form.deadline.s.trim
        if !date.isEmpty {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd"
            fmt.isLenient = false
            guard let d = fmt.date(from: date), fmt.string(from: d) == date else {
                throw Problem("请使用 YYYY-MM-DD 填写有效的截止日期。")
            }
        }
        let link = form.sourceUrl.s.trim
        if !link.isEmpty && (link.linkURL == nil || link.count > 2000) {
            throw Problem("请输入完整的 http 或 https 链接。")
        }
        if !customName.trim.isEmpty { appendItem() }
        guard
            customName.trim.isEmpty
                && custom.allSatisfy({ !$0.label.s.trim.isEmpty && $0.label.s.count <= 200 })
        else { throw Problem("请检查自定义材料名称，每项最多 200 字。") }
        var body: V = [
            "round": form.round.s.nullable, "status": form.status, "deadline": date.nullable,
            "sourceUrl": link.nullable, "confirmDeadline": V(confirm), "materialNotes": V(form.materialNotes.s),
        ]
        if !original.programId.present {
            body.school = V(form.school.s.trim)
            body.name = V(form.name.s.trim)
        }
        // Reapply only fields touched in this editor, even if another device won the previous write.
        if original.present {
            let patch = try m.rules.apply("changedFields", [body, original])
            body =
                confirm
                ? patch.with(["round": body.round, "deadline": body.deadline, "sourceUrl": body.sourceUrl])
                : patch
        }
        if !original.present || original.customMaterials.list != custom {
            body.customMaterials = .array(custom)
        }
        let tick = try m.rules.apply("tickChanges", [.array(original.materials.list), ticks])
        return body.with(tick.obj)
    }
    func save() async {
        error = ""
        do {
            let fields = try payload()
            let target = conflict.present ? conflict : original
            let saved = try await m.edit(target, fields: fields, key: createKey)
            if !target.present && m.rules("differsFromForm", saved, fields).flag {
                conflict = saved
                return
            }
            m.modal = nil
            m.toast("申请已保存")
        } catch let e as Problem where e.status == 409 {
            let current = m.item(conflict.id.or(original.id.s))
            if current.present { conflict = current } else { error = e.localizedDescription }
        } catch let e { error = e.localizedDescription }
    }
}

struct StatusConflict: View {
    let m: Workspace
    let id: String
    let next: String
    var body: some View {
        let current = m.item(id)
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: "另一台设备更新了申请状态")
            Text(current.school.s + " · " + current.name.s).type(14, .medium)
            Text("当前 · " + m.status(current.status.s) + "    本次 · " + m.status(next))
                .bodyText()
            HStack {
                Spacer()
                Button("保留最新状态") { m.modal = nil }.buttonStyle(Tap()).qa("status-adopt")
                Button("改为" + m.status(next)) {
                    m.modal = nil
                    Task { await m.patchStatus(current, to: next) }
                }.buttonStyle(Tap(.primary)).disabled(!current.version.present)
            }.disabled(m.blocked)
        }
    }
}
