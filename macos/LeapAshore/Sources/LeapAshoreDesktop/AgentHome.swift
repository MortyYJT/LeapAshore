import SwiftUI

/// Home actions use the same ordered tasks as the web client. Demo rows never become personal tasks.
struct AgentActions: View {
    let m: Workspace
    var tasks: [V] { m.signedIn ? m.stats.actions.list : [] }
    var body: some View {
        VStack(spacing: 0) {
            if m.signedIn && m.partial["application-records"] != nil {
                action("retry", "重新读取申请", "上次同步失败") { Task { await m.refresh() } }
                schools
                records
            } else if tasks.isEmpty {
                if m.signedIn && !m.rows.list.isEmpty { records }
                schools
                action("plus", "添加申请", "记录已选项目和截止日期") { m.startApplication() }.qa("start-add")
                if !m.signedIn {
                    action("overview", "查看申请示例", "看看如何跟踪进度和截止日期") {
                        m.navigate(.overview)
                    }.qa("start-sample")
                } else if m.rows.list.isEmpty {
                    action("profile", "查看申请背景", "补充成绩、语言和目标地区") { m.navigate(.profile) }
                }
            } else {
                ForEach(Array(tasks.enumerated()), id: \.element.id) { i, task in
                    action(task.icon.s, task.title.s, task.detail.s, time: task.time.s, soon: task.soon.flag) {
                        m.picked = task.id.s
                    }.qa("agent-task-\(i)")
                }
                if tasks.count == 1 {
                    action("materials", "整理材料", "核对官网要求和自己的清单") {
                        m.focusedMaterials = false
                        m.navigate(.materials)
                    }
                }
                let unknown = m.stats.unknown.list.count
                action("overview", "查看时间表", unknown > 0 ? "\(unknown) 个项目待确认截止日期" : "查看全部申请和下一步任务") {
                    m.navigate(.overview)
                }
            }
        }.padding(5).padding(.top, 10)
            .background(Color(0xfafafb, 0x101012), in: RoundedRectangle(cornerRadius: 13))
            .box(13, color: .edge)
    }
    private var schools: some View {
        action("schools", "查找学校和项目", "按专业、地区或排名筛选") { m.navigate(.schools) }.qa("start-schools")
    }
    private var records: some View {
        action("applications", "查看我的申请", "更新录取和提交状态") { m.navigate(.applications) }
    }
    private func action(
        _ icon: String, _ title: String, _ detail: String, time: String = "", soon: Bool = false,
        perform: @escaping () -> Void
    ) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Icon(icon).foregroundStyle(Color.sub)
                Text(title).type(14, .medium).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                Text("—  " + detail).type(13, .regular, .dim).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if !time.isEmpty {
                    Text(time).type(12, soon ? .medium : .regular, soon ? .alert : .sub).fixedSize()
                }
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        }.buttonStyle(Tap(.row)).help(title + " · " + detail)
    }
}

/// A single project's live, version-checked checklist, also reachable directly from the timeline.
struct ProjectInspector: View {
    let m: Workspace
    let record: V
    var inMaterials = false
    var active: Bool { ["applying", "considering"].contains(record.status.s) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Icon("applications")
                Text("申请详情").type(14, .medium)
                Spacer()
                Button("全部材料") {
                    m.focusedMaterials = false
                    m.navigate(.materials)
                }.buttonStyle(Tap(.ghost))
                if !inMaterials {
                    IconButton("close", "关闭申请详情") { m.picked = "" }.qa("dismiss-project")
                }
            }.padding(.horizontal, 14).frame(height: 45)
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    Text(record.school.s).type(18, .semibold).textSelection(.enabled)
                    Text(m.rules("programOf", record).s).bodyText(14, .sub).textSelection(.enabled)
                    value("申请状态", m.status(record.status.s)).padding(.top, 10)
                    value("截止日期", record.deadline.present
                        ? record.deadline.s + (record.checkedAt.present ? "" : " · 待复核") : "待确认")
                    HStack(spacing: 14) {
                        Button("编辑申请") { m.showRecord(record) }.buttonStyle(Tap(.quiet)).qa("inspector-edit")
                        WebLink(label: "日期来源", url: record.sourceUrl.s)
                        if active {
                            Button("问顾问") {
                                m.ask(m.rules("projectQuestion", record).s)
                            }.buttonStyle(Tap(.quiet)).qa("inspector-ask")
                        }
                    }
                    if active { checklist }
                }.frame(maxWidth: inMaterials ? 690 : .infinity, alignment: .leading)
                    .padding(21).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func value(_ label: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).type(13, .regular, .dim).frame(width: 70, alignment: .leading)
            Text(detail).type(13).textSelection(.enabled)
        }
    }

    @ViewBuilder private var checklist: some View {
        HStack {
            Text(record.materials.list.isEmpty ? "我的材料清单" : "材料清单").type(14, .medium)
            Spacer()
            let progress = m.rules("progressLabel", record).s
            Text(m.saving ? "保存中…" : progress.isEmpty ? "尚未添加" : "已勾选 " + progress).type(12, .regular, .dim)
        }.padding(.top, 14)
        Rule()
        if record.programId.present && record.materials.list.isEmpty {
            Text(record.materialsExtracted.flag ? "项目页没列材料，请到官网核对。" : "尚未提取材料要求，请到官网核对。")
                .bodyText(13, .dim)
            WebLink(label: "项目官网", url: record.materialsPageUrl.s)
        }
        if !record.materialsUnread.s.isEmpty {
            Text("部分页面未读取，清单可能不全。").bodyText(13, .caution)
            WebLink(label: "核对官网", url: record.materialsPageUrl.s)
        }
        ForEach(record.materials.list, id: \.key) { item in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Toggle(m.rules("materialName", item).s, isOn: Binding(
                        get: { item.ready.flag },
                        set: { ready in Task { await m.toggleChecks(record, items: [item], ready: ready) } }
                    )).toggleStyle(.checkbox).disabled(m.blocked).qa("project-material-" + item.key.s)
                    Spacer(minLength: 6)
                    WebLink(label: "出处", url: item.sourceUrl.s).help(item.quote.s)
                }
                if item.type.s != "other" && !item.note.s.isEmpty { Text(item.note.s).bodyText(12, .sub) }
                if item.changed.flag && !item.ready.flag { Text("官网要求已变更，待复核").bodyText(12, .caution) }
            }
            Rule()
        }
        OwnList(m: m, record: record)
    }
}
