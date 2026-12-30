import SwiftUI

func intakeLabel(_ intake: String) -> String {
    let words = intake.split(separator: " ")
    guard words.count == 2, Int(words[0]) != nil, ["S1", "S2"].contains(words[1]) else { return intake }
    return String(words[0]) + " 年 " + (words[1] == "S1" ? "2" : "7") + " 月入学"
}

struct Station: View {
    var filled: Bool
    var color: Color = .ink
    var diameter: CGFloat = 12
    var body: some View {
        Circle().fill(filled ? color : Color.paper).frame(width: diameter, height: diameter)
            .overlay(Circle().strokeBorder(color, lineWidth: max(1.4, diameter * 0.22)))
    }
}

struct RoadmapScreen: View {
    let m: Workspace
    var body: some View {
        Page {
            HStack(spacing: 18) {
                Splash(title: "申请路线图", sample: !m.signedIn)
                if m.signedIn { intake } else { GuestLogin(m: m) }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Head(title: "建议进度")
                    Spacer()
                    Station(filled: true)
                    Text("已完成")
                    Station(filled: false)
                    Text("未完成")
                }.type(12, .regular, .dim)
                Journey(m: m)
            }.arrive(0.03)
            if m.currentPeriod.present {
                Steps(m: m, section: m.currentPeriod).id(m.currentPeriod.phase.id.s).arrive()
            }
            dates
        }.task(id: m.signedIn && !m.blocked && m.schedule.sync.present && m.partial["taskSync"] == nil) {
            if m.signedIn && !m.blocked && m.schedule.sync.present && m.partial["taskSync"] == nil {
                Task { await m.prepareTasks() }
            }
        }
    }
    private var intake: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("入学时间").type(12, .regular, .dim)
            Picker(
                "入学时间",
                selection: Binding(
                    get: { m.profile.intake.s },
                    set: { value in
                        guard !value.isEmpty, value != m.profile.intake.s else { return }
                        Task {
                            do {
                                try await m.saveProfile(["intake": V(value)], version: m.profile.version)
                                m.selectedPhase = ""
                                await m.prepareTasks()
                                m.toast("已按入学时间更新路线图")
                            } catch { m.report(error) }
                        }
                    })
            ) {
                if m.profile.intake.s.isEmpty { Text("选择入学时间").tag("") }
                if m.profile.intake.s != "" && !m.config.INTAKE_OPTIONS.list.contains(m.profile.intake) {
                    Text(intakeLabel(m.profile.intake.s)).tag(m.profile.intake.s)
                }
                ForEach(m.config.INTAKE_OPTIONS.list, id: \.s) { v in Text(intakeLabel(v.s)).tag(v.s) }
            }.labelsHidden().frame(width: 178).disabled(m.blocked)
        }
    }
    private var dates: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Head(title: "项目截止日期")
                Spacer()
                if m.signedIn { Button("管理申请") { m.navigate(.applications) }.buttonStyle(Tap(.quiet)) }
            }.padding(.bottom, 12)
            ForEach(m.stats.rows.list, id: \.record.id.s) { row in
                Rule()
                HStack(spacing: 18) {
                    Button {
                        m.showRecord(row.record)
                    } label: {
                        SchoolLabel(row: row).padding(.vertical, 11)
                    }.buttonStyle(Tap(.row))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.date.or("待确认")).type(14, .semibold)
                        if row.record.deadline.present {
                            HStack(spacing: 4) {
                                Text(
                                    (row.record.deadlineOrigin.s == "collected" ? "学校库采集" : "自己填的") + " · "
                                        + (row.record.checkedAt.present ? "已核对" : "待核对"))
                                if !row.record.sourceUrl.s.isEmpty {
                                    WebLink(label: "来源", url: row.record.sourceUrl.s)
                                }
                            }.type(12, .regular, .dim)
                        }
                    }.frame(width: 225, alignment: .leading)
                    Countdown(row: row, sidebar: true).frame(width: 70, alignment: .trailing)
                }.opacity(!m.picked.isEmpty && m.picked != row.record.id.s ? 0.35 : 1)
            }
            if m.stats.rows.list.isEmpty { Text("暂无截止日期").bodyText() }
        }
    }
}
struct Steps: View {
    let m: Workspace
    let section: V
    var phase: V { section.phase }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Head(title: phase.title.s)
                if phase.current.flag { Pill("当前") }
                if phase.tight.flag { Pill("时间很紧", color: .caution) }
                Spacer()
                if !phase.current.flag && m.schedule.current.present {
                    Button("回到当前") { m.selectedPhase = "" }.buttonStyle(Tap(.quiet))
                }
                Text(phase.done.s + "/" + phase.total.s + " 项").type(13, .semibold, .sub)
            }
            if section.jobs.list.isEmpty { Text("暂无任务").bodyText() }
            ForEach(section.jobs.list, id: \.materialId.s) { job in
                Rule()
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        Task { await m.toggleJob(job) }
                    } label: {
                        ZStack {
                            Station(filled: job.done.flag, diameter: 21)
                            if job.done.flag { Icon("check", 15).foregroundStyle(Color.paper) }
                        }
                    }.buttonStyle(.plain).disabled(m.blocked).accessibilityLabel(job.label.s).qa(
                        "job-" + job.materialId.s)
                    VStack(alignment: .leading, spacing: 5) {
                        Button(job.label.s) { Task { await m.toggleJob(job) } }.buttonStyle(.plain)
                            .type(14, .medium, job.done.flag ? .dim : .ink).strikethrough(job.done.flag)
                            .disabled(m.blocked)
                        if job.source.url.present {
                            WebLink(label: "依据 · " + job.source.title.s, url: job.source.url.s)
                        }
                        if m.signedIn {
                            ForEach(
                                m.files.list.filter { $0.taskId.present && $0.taskId == job.row.id }, id: \.id.s
                            ) { file in
                                Button("已上传 · " + file.title.s) { m.modal = .document(file.id.s) }.buttonStyle(
                                    Tap(.quiet))
                            }
                        }
                    }
                    Spacer()
                    if m.signedIn && job.producesFile.flag {
                        Button("上传文件") { m.modal = .file(task: job.row.id.s, version: nil) }
                            .buttonStyle(Tap(.secondary, small: true)).disabled(
                                !job.row.id.present || m.blocked)
                    }
                }.padding(.vertical, 2)
            }
        }
    }
}
