import SwiftUI

struct AddProgram: View {
    let m: Workspace
    let program: V
    var compact = true
    var saved: V? { m.signedIn ? m.rows.list.first { $0.programId == program.slug } : nil }
    var busy: Bool { m.addingSlug == program.slug.s }
    var body: some View {
        Button {
            if let saved { m.openRecord(saved) } else { Task { await m.requestProgram(program) } }
        } label: {
            HStack(spacing: 5) {
                Icon(saved != nil || busy ? "check" : "plus", 13)
                Text(saved == nil && !busy ? compact ? "加入申请" : "加入我的申请" : compact ? "已加入" : "已加入我的申请")
            }
        }.buttonStyle(Tap(saved != nil ? .ghost : compact ? .secondary : .primary, small: compact))
            .disabled(busy || (m.blocked && saved == nil)).qa("add-" + program.slug.s)
    }
}
struct ProgramTable: View {
    let m: Workspace
    let items: [V]
    @Binding var page: Int
    var size = 30
    var showSchool = false
    @State private var small = false
    var visible: [V] { items.slice(page, size: size) }
    var columns: V { m.rules("fieldsOf", .array(visible.map { $0.program.present ? $0.program : $0 })) }
    var body: some View {
        let options = columns
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("项目").frame(maxWidth: .infinity, alignment: .leading)
                if !small { Text("方向").frame(width: 104, alignment: .leading) }
                if !small && options.duration.flag { Text("学制").frame(width: 65, alignment: .trailing) }
                if !small && options.tuition.flag { Text("总学费").frame(width: 93, alignment: .trailing) }
                if options.requirements.flag { Text("录取要求").frame(width: 110, alignment: .trailing) }
                Color.clear.frame(width: 84, height: 1)
            }.type(12, .regular, .dim).padding(.horizontal, 18).frame(height: 38)
            if items.isEmpty {
                Rule()
                Text("暂未找到符合条件的项目。").bodyText().padding(22)
            }
            ForEach(visible.indices, id: \.self) { index in
                let hit = visible[index]
                let p = hit.program.present ? hit.program : hit
                Rule()
                ProgramLine(m: m, p: p, school: showSchool ? hit.school : .null, options: options, small: small)
            }
            if items.count > size {
                Rule()
                Pager(total: items.count, size: size, page: $page)
            }
        }.box().onGeometryChange(for: Bool.self) {
            $0.size.width < 750
        } action: {
            small = $0
        }
    }
}
private struct ProgramLine: View {
    let m: Workspace
    let p: V
    let school: V
    let options: V
    let small: Bool
    var body: some View {
        let f = m.rules("course", p.slug)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    m.navigate(.program(p.slug.s))
                } label: {
                    Text(p.name.or("未知")).type(14, .semibold).multilineTextAlignment(.leading).fixedSize(
                        horizontal: false, vertical: true
                    )
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                }.buttonStyle(Tap(.row)).qa("program-" + p.slug.s)
                if school.slug.present {
                    Button(school.name_zh.or(school.name_en.s)) { m.navigate(.school(school.slug.s)) }
                        .buttonStyle(Tap(.quiet))
                }
                if small {
                    Text(
                        [p.field.or("未分类"), p.duration.s, f.weeks.present ? f.weeks.s + " 周" : "", tuition(f)]
                            .filter { !$0.isEmpty }.joined(separator: " · ")
                    ).bodyText(12)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !small {
                Text(p.field.or("未分类")).type(13, .regular, .sub).frame(width: 104, alignment: .leading)
            }
            if !small && options.duration.flag {
                Text(f.weeks.present ? f.weeks.s + " 周" : p.duration.or("未收录")).type(13).frame(
                    width: 65, alignment: .trailing)
            }
            if !small && options.tuition.flag {
                Text(f.tuition.present ? tuition(f) : "未收录").type(13).frame(width: 93, alignment: .trailing)
            }
            if options.requirements.flag {
                Group {
                    if m.rules("statesARequirement", p).flag {
                        let mark = m.rules("verifiedMark", p.dataStatus)
                        Pill(mark.present ? "已收录 · " + mark.s : "已收录")
                    } else {
                        Text("未收录").type(12, .regular, .dim)
                    }
                }.frame(width: 110, alignment: .trailing)
            }
            AddProgram(m: m, program: p).frame(width: 84, alignment: .trailing)
        }.padding(.horizontal, 18).padding(.vertical, 12).frame(minHeight: 60)
    }
}
private func tuition(_ facts: V) -> String {
    facts.tuition.present ? "A" + facts.tuition.s.replacingOccurrences(of: ".00", with: "") : ""
}

struct FactStrip: View {
    let values: [(String, String)]
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(values.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 7) {
                    Text(values[i].0).type(12, .regular, .sub)
                    Text(values[i].1).type(16, .semibold).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }.padding(.horizontal, 20).padding(.vertical, 19).frame(
                    maxWidth: .infinity, alignment: .leading
                )
                .overlay(alignment: .leading) { if i > 0 { Rectangle().fill(Color.edge).frame(width: 1) } }
            }
        }.box()
    }
}
struct SchoolScreen: View {
    let m: Workspace
    let slug: String
    @State private var projects: V = .null
    @State private var found: [V] = []
    @State private var term = ""
    @State private var field = ""
    @State private var issue = ""
    @State private var page = 1
    @State private var retry = 0
    var school: V {
        m.schools.list.first { $0.slug.s == slug || $0.cricos_codes.list.contains(V(slug)) } ?? .null
    }
    var site: String { school.website.s.hasPrefix("http") ? school.website.s : "https://" + school.website.s }
    var body: some View {
        ScrollViewReader { proxy in
            Page {
                Button("‹  学校库") { m.navigate(.schools) }.buttonStyle(Tap(.quiet))
                HStack(spacing: 16) {
                    SchoolLogo(row: school, size: 50)
                    Splash(title: school.name_zh.or(school.name_en.s), note: school.name_en.s)
                    if !school.website.s.isEmpty { WebLink(label: "学校官网", url: site) }
                }
                FactStrip(values: [
                    ("QS 2027", school.qs_rank.or("未进入前 300")), ("地区", school.region_zh.or(school.country.s)),
                    ("城市", school.city.or("未知")),
                    ("已收录项目", projects.present ? String(projects.list.count) : school.count.or("未知")),
                ]).arrive()
                if !school.alliances.list.isEmpty {
                    Rows {
                        ForEach(school.alliances.list, id: \.name) { a in
                            WebLink(label: a.name.s, url: a.source.s)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Head(title: "授课型硕士项目")
                        Spacer()
                        if projects.present { Text("\(found.count) 个项目").type(13, .regular, .sub) }
                    }.id("courses")
                    HStack {
                        TextField("搜索项目名", text: $term).field().onSubmit { apply() }.frame(maxWidth: 290)
                        MenuField(title: field.isEmpty ? "全部方向" : field) {
                            Button("全部方向") {
                                field = ""
                                apply()
                            }
                            ForEach(m.config.STUDY_AREAS.list, id: \.s) { choice in
                                Button(choice.s) {
                                    field = choice.s
                                    apply()
                                }
                            }
                        }.frame(width: 152)
                        Button("筛选") { apply() }.buttonStyle(Tap())
                        if !field.isEmpty || !term.isEmpty {
                            Button("清空") {
                                term = ""
                                field = ""
                                apply()
                            }.buttonStyle(Tap(.quiet))
                        }
                    }
                    if !issue.isEmpty {
                        Callout(note: issue) { Button("重试") { retry += 1 }.buttonStyle(Tap()) }
                    }
                    if projects.present {
                        ProgramTable(m: m, items: found, page: $page).arrive()
                    } else if issue.isEmpty {
                        LoadingRows(label: "正在读取项目")
                    }
                }.arrive(0.05)
            }.onChange(of: page) { proxy.scrollTo("courses", anchor: .top) }
        }.task(id: slug + "." + String(retry) + school.ids.list.map(\.s).joined()) { await load() }
    }
    func apply() {
        page = 1
        found =
            m.rules(
                "filterSchoolPrograms", projects, ["q": V(String(term.trim.prefix(100))), "field": V(field)]
            ).list
    }
    func load() async {
        issue = ""
        guard school.present else {
            issue = "暂时找不到该学校。"
            return
        }
        let ids = school.ids.list
        guard !ids.isEmpty else {
            projects = []
            apply()
            return
        }
        do {
            if m.testing {
                projects = .array(
                    m.rules("programViews", m.programs).list.filter { ids.contains($0.universityId) })
            } else {
                let data = try await m.api.programList(["provider": ids.map(\.s).joined(separator: ",")])
                try Task.checkCancellation()
                projects = try m.rules.apply("programViews", [data.0])
            }
        } catch {
            if Task.isCancelled { return }
            issue = "未能更新该校项目。以下仅显示可用的本机样例。"
            projects = .array(m.rules("programViews", m.programs).list.filter { ids.contains($0.universityId) })
        }
        apply()
    }
}
struct ProgramScreen: View {
    let m: Workspace
    let id: String
    @State private var wide = true
    @State private var program: V = .null
    @State private var issue = ""
    @State private var retry = 0
    var school: V { m.schools.list.first { $0.ids.list.contains(program.universityId) } ?? .null }
    var facts: V { m.rules("course", V(id)) }
    var values: [(String, String)] {
        let f = facts
        if f.present {
            return [
                ("CRICOS 代码", f.code.s), ("方向", program.field.or("未分类")),
                ("细分", f.narrow.s.components(separatedBy: " - ").last ?? ""),
                ("学制", f.weeks.present ? f.weeks.s + " 周" : ""), ("总学费", tuition(f)),
            ].filter { !$0.1.isEmpty }
        }
        return [
            ("国家和地区", program.country.or("未知")), ("方向", program.field.or("未分类")),
            ("学位", program.degreeLevel.or("未知")), ("学制", program.duration.s),
        ].filter { !$0.1.isEmpty }
    }
    var body: some View {
        Page {
            HStack {
                Button("学校库") { m.navigate(.schools) }.buttonStyle(Tap(.quiet))
                if school.slug.present {
                    Text("/").type(13, .regular, .dim)
                    Button(school.name_zh.or(school.name_en.s)) { m.navigate(.school(school.slug.s)) }
                        .buttonStyle(Tap(.quiet))
                }
            }
            if !issue.isEmpty { Callout(note: issue) { Button("重试") { retry += 1 }.buttonStyle(Tap()) } }
            if program.present {
                HStack(alignment: .bottom, spacing: 18) {
                    Splash(title: program.name.or("未知"), note: program.university.s)
                    AddProgram(m: m, program: program, compact: false)
                }.padding(.top, -20)
                FactStrip(values: values).arrive()
                Group {
                    if wide {
                        HStack(alignment: .top, spacing: 16) {
                            requirements
                            fit.frame(width: 328)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            requirements
                            fit
                        }
                    }
                }.onGeometryChange(for: Bool.self) {
                    $0.size.width >= 872
                } action: {
                    wide = $0
                }.arrive(0.07)
                HStack {
                    Button("向 AI 顾问提问") {
                        m.ask("请帮我分析 " + program.university.s + " 的 " + program.name.s + " 与我的背景是否匹配，需要准备哪些材料？")
                    }.buttonStyle(Tap())
                    Spacer()
                    WebLink(label: "项目官网", url: program.source.url.s)
                }
            } else if issue.isEmpty {
                LoadingRows(label: "正在读取项目")
            }
        }.task(id: retry) { await load() }
    }
    var requirements: some View {
        let p = program
        let missing = m.rules("missingRequirements", p).list
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Head(title: "录取要求")
                if let mark = m.rules("verifiedMark", p.dataStatus).s.nonempty { Pill(mark) }
            }
            if p.minimumMark.present { info("均分门槛（985 / 211）", p.minimumMark.s + " / 100") }
            if p.non211MinimumMark.present { info("均分门槛（其他院校）", p.non211MinimumMark.s + " / 100") }
            if p.requiresCognate.flag { info("相关专业背景", "需要") }
            if !p.prerequisites.list.isEmpty {
                info("先修课", p.prerequisites.list.map(\.s).joined(separator: "、"))
            }
            if p.englishRequirement.present { info("英语", p.englishRequirement.s) }
            if p.academicRequirement.present {
                Rule().padding(.horizontal, -20)
                HStack {
                    Text("学术要求").type(13, .regular, .sub).frame(width: wide ? 206 : 138, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(p.academicRequirement.s).bodyText(14, .ink).textSelection(.enabled)
                        WebLink(label: "英文摘要 · 看原文", url: p.academicSourceUrl.or(p.source.url.s))
                    }
                }
            }
            if !p.deadlines.list.isEmpty {
                Rule().padding(.horizontal, -20)
                HStack(alignment: .top) {
                    Text("申请截止").type(13, .regular, .sub).frame(width: wide ? 206 : 138, alignment: .leading)
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(p.deadlines.list.sorted { $0.date.s < $1.date.s }, id: \.self) { d in
                            HStack {
                                Text(d.date.s).type(14, .medium)
                                if d.date.s < m.today { Pill("已截止") }
                                WebLink(label: "出处", url: d.sourceUrl.s)
                            }
                            if d.label.present { Text(d.label.s).bodyText(13) }
                        }
                    }
                }
            }
            if !missing.isEmpty { info("未收录", missing.map(\.s).joined(separator: "、")) }
            Rule()
            HStack(alignment: .top) {
                Text("官方来源").type(13, .regular, .sub).frame(width: wide ? 206 : 138, alignment: .leading)
                WebLink(label: p.source.title.or("项目官网"), url: p.source.url.s)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20).box()
    }
    @ViewBuilder func info(_ label: String, _ value: String) -> some View {
        Rule().padding(.horizontal, -20)
        HStack {
            Text(label).type(13, .regular, .sub).frame(width: wide ? 206 : 138, alignment: .leading)
            Text(value).bodyText(14, .ink).textSelection(.enabled)
        }
    }
    var fit: some View {
        VStack(alignment: .leading, spacing: 10) {
            Head(title: "背景匹配")
            if !m.signedIn {
                Button("登录") { m.modal = .login }.buttonStyle(Tap())
            } else if !m.rules("hasBasics", m.profile).flag {
                Button("补充信息") { m.navigate(.tiers) }.buttonStyle(Tap(.quiet))
            } else {
                let result = m.rules("tierProgram", m.rules("toApplicant", m.profile), program)
                Text(result.tier.or("未分档")).type(30, .semibold)
                ForEach(result.confirm.list, id: \.kind) { c in
                    HStack {
                        Pill("去官网确认")
                        Text(c.label.s).bodyText(13)
                    }
                }
                Button("查看分档结果") { m.navigate(.tiers) }.buttonStyle(Tap(.quiet))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20).box()
    }
    func load() async {
        issue = ""
        let fallback = m.programs.list.first { $0.slug.s == id }
        if let fallback { program = m.rules("programViews", [fallback])[0] }
        if m.testing { return }
        do {
            let rows = try await m.api.get("programs", ["ids": id, "limit": "1"])
            try Task.checkCancellation()
            guard rows[0].slug.s == id else { throw Problem("找不到这项课程，请回到学校库重新选择。") }
            program = try m.rules.apply("programViews", [rows])[0]
        } catch {
            if !Task.isCancelled { issue = (fallback != nil ? "当前为本机快照。" : "") + error.localizedDescription }
        }
    }
}
extension String { var nonempty: String? { trim.isEmpty ? nil : self } }
