import SwiftUI

extension Workspace {
    var backgroundReady: Bool { profile.version.present && rules("hasBasics", profile).flag }
}
struct ProfileScreen: View {
    let m: Workspace
    func title(_ options: V, _ key: V) -> String {
        options.list.first { $0.value == key }?.label.or(key.s) ?? key.s
    }
    var details: [(String, String)] {
        let p = m.profile
        let level = p.schoolOrigin.s == "国内" ? p.domesticTier.or("层次未知") : "海外"
        let school = p.schoolName.s.isEmpty ? "未填" : p.schoolName.s + " · " + level
        let mark =
            p.gpaScore.present ? p.gpaScore.s + "（" + title(m.config.GPA_SCALE_OPTIONS, p.gpaScale) + "）" : "未填"
        return [
            ("学历", p.educationLevel.or("未填")),
            ("院校所在地", p.schoolOrigin.s == "国内" ? "中国大陆" : p.schoolOrigin.s == "海外" ? "海外或港澳台" : "未填"),
            ("本科院校", school), ("专业", p.major.or("未填")), ("加权均分", mark), ("英语", p.englishScore.or("未填")),
            ("申请学位", p.targetDegree.or("未填")), ("方向", p.targetField.or("未填")),
            ("入学", p.intake.s.isEmpty ? "未填" : intakeLabel(p.intake.s) + "（" + p.intake.s + "）"),
            ("每年预算", title(m.config.BUDGET_OPTIONS, p.annualBudgetCny).nonempty ?? "未知"),
        ]
    }
    var body: some View {
        Page {
            Splash(title: "我的")
            if !m.signedIn {
                Gated(m: m)
            } else {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Head(title: "申请背景")
                        Spacer()
                        Button("修改背景") { m.modal = .profile }.buttonStyle(Tap(.secondary, small: true)).qa(
                            "edit-profile"
                        ).disabled(!m.profile.version.present)
                    }
                    if let problem = m.partial["profile"] { Text(problem).bodyText(13, .alert) }
                    Rule()
                    let list = details
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 250), spacing: 26, alignment: .leading)],
                        alignment: .leading, spacing: 18
                    ) {
                        ForEach(list, id: \.0) { entry in
                            HStack(alignment: .top, spacing: 14) {
                                Text(entry.0).type(13, .regular, .sub).frame(width: 78, alignment: .leading)
                                Text(entry.1).bodyText(14, .ink).textSelection(.enabled)
                            }
                        }
                    }
                }.padding(20).box().arrive()
                DocumentLibrary(m: m).padding(20).box().arrive(0.05)
                AccountSettings(m: m).padding(20).box().arrive(0.09)
            }
        }
    }
}
struct ProfileEditor: View {
    let m: Workspace
    @State private var form: V = [:]
    @State private var english: V = [:]
    @State private var source: V = .null
    @State private var hits: [V] = []
    @State private var mark = ""
    @State private var error = ""
    @State private var conflict = false
    @State private var basics = false
    @State private var searching = false
    @State private var englishTouched = false
    var domestic: Bool { form.schoolOrigin.s == "国内" }
    var matched: V { domestic ? hits.first { $0.name.s == form.schoolName.s.trim } ?? .null : .null }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(m: m, title: basics ? "补充申请背景" : "修改申请背景")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !basics {
                        Head(title: "你的本科")
                        select("学历", "educationLevel", m.config.EDUCATION_OPTIONS)
                    }
                    schoolFields
                    if !basics { LabeledField("本科专业") { TextField("专业", text: $form.string("major")).field() } }
                    HStack(alignment: .top, spacing: 12) {
                        LabeledField("加权均分") { TextField("", text: $mark).field() }
                        select("分制", "gpaScale", m.config.GPA_SCALE_OPTIONS)
                    }
                    Rule()
                    if !basics { Head(title: "申请目标") }
                    HStack(alignment: .top, spacing: 12) {
                        if !basics { select("申请学位", "targetDegree", m.config.DEGREE_OPTIONS) }
                        select("申请方向", "targetField", m.config.STUDY_AREAS)
                    }
                    if !basics {
                        HStack(alignment: .top, spacing: 12) {
                            select("入学时间", "intake", m.config.INTAKE_OPTIONS)
                            select("每年预算", "annualBudgetCny", m.config.BUDGET_OPTIONS)
                        }
                    }
                    Rule()
                    language
                }.padding(2).padding(.trailing, 7)
            }
            if !error.isEmpty { Text(error).bodyText(13, .alert) }
            if conflict {
                Text(
                    "最新背景 · "
                        + [
                            m.profile.schoolName.s, m.profile.gpaScore.s, m.profile.targetField.s,
                            m.profile.englishScore.s,
                        ].filter { !$0.isEmpty }.joined(separator: " · ")
                ).bodyText(13, .caution)
                Button("载入最新背景，放弃本次修改") { load() }.buttonStyle(Tap(.quiet))
            }
            HStack {
                Spacer()
                Button("取消") { m.modal = nil }.buttonStyle(Tap())
                Button(conflict ? "按本次修改保存" : basics ? "保存并分档" : "保存") { Task { await save() } }.buttonStyle(
                    Tap(.primary)
                ).qa("profile-save")
            }
        }.disabled(m.saving).onAppear {
            basics = m.route == .tiers && !m.backgroundReady
            load()
        }
    }
    var schoolFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledField("学校在哪里") {
                HStack {
                    ForEach([("国内", "中国大陆"), ("海外", "海外或港澳台")], id: \.0) { o in
                        Button(o.1) {
                            form.schoolOrigin = V(o.0)
                            lookup()
                        }.buttonStyle(Tap(.secondary, selected: form.schoolOrigin.s == o.0))
                    }
                }
            }
            LabeledField("本科院校") {
                TextField(
                    "",
                    text: Binding(
                        get: { form.schoolName.s },
                        set: { text in
                            form.schoolName = V(text)
                            searching = true
                            lookup()
                        })
                ).field()
            }
            if searching && domestic && !hits.isEmpty {
                VStack(spacing: 2) {
                    ForEach(hits, id: \.code) { hit in
                        Button {
                            form.schoolName = hit.name
                            searching = false
                            lookup()
                        } label: {
                            HStack {
                                Text(hit.name.s)
                                Spacer()
                                ForEach(hit.tags.list, id: \.self) { tag in Pill(tag.tag.or(tag.s)) }
                                Text(hit.province.s).type(12, .regular, .dim)
                            }.padding(8)
                        }.buttonStyle(Tap(.row))
                    }
                }.padding(3).box()
            }
            if domestic && !form.schoolName.s.trim.isEmpty {
                Text(matched.present ? "教育部名单 · " + matched.tier.or("层次未知") : "院校层次未知")
                    .bodyText(12, .sub)
            }
        }
    }
    var language: some View {
        HStack(alignment: .top, spacing: 12) {
            LabeledField("英语考试") {
                Picker(
                    "英语考试",
                    selection: Binding(
                        get: { english.test.s },
                        set: { s in
                            english.test = V(s)
                            englishTouched = true
                        })
                ) {
                    Text("请选择").tag("")
                    ForEach(m.config.tests.list, id: \.value) { option in
                        Text(option.label.s).tag(option.value.s)
                    }
                }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
            }
            LabeledField("总分") {
                TextField("英语成绩", text: $english.string("score")).field()
                    .disabled(english.test.s.isEmpty || english.test.s == "NONE")
                    .onChange(of: english.score) {
                        if english.score != m.rules("parseEnglishScore", source.englishScore).score {
                            englishTouched = true
                        }
                    }
            }
        }
    }
    func select(_ label: String, _ field: String, _ choices: V) -> some View {
        let rows = choices.list.map { opt -> V in opt.value.present ? opt : ["value": opt, "label": opt] }
        let selected = form[field]
        return LabeledField(label) {
            Picker(
                label,
                selection: Binding(
                    get: { selected.s },
                    set: { v in
                        form[field] = rows.first { $0.value.s == v }?.value ?? (field == "intake" ? "" : .null)
                    })
            ) {
                Text("请选择").tag("")
                if !selected.s.isEmpty && !rows.contains(where: { $0.value == selected }) {
                    Text(selected.s).tag(selected.s)
                }
                ForEach(rows, id: \.value) { o in Text(o.label.or(o.value.s)).tag(o.value.s) }
            }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
        }
    }
    func lookup() {
        hits =
            domestic && !form.schoolName.s.trim.isEmpty ? m.rules("institutionHits", form.schoolName).list : []
    }
    func load() {
        source = m.profile
        form = m.config.empty.with(source.obj)
        mark = form.gpaScore.s
        english = m.rules("parseEnglishScore", form.englishScore)
        searching = false
        englishTouched = false
        error = ""
        conflict = false
        lookup()
    }
    func changes() throws -> V {
        var next = form
        next.schoolName = V(form.schoolName.s.trim)
        next.major = V(form.major.s.trim)
        next.domesticTier = domestic ? matched.tier : .null
        next.overseasBand = .null
        guard mark.trim.isEmpty == !form.gpaScale.present else { throw Problem("均分和分制要一起填。") }
        if !mark.trim.isEmpty {
            guard let g = Double(mark.trim), g.isFinite, g >= 0, g <= form.gpaScale.f else {
                throw Problem("请按所选分制填写有效的加权均分。")
            }
            next.gpaScore = .number(g)
        } else {
            next.gpaScore = .null
        }
        if !english.test.s.isEmpty && english.test.s != "NONE" && english.score.s.trim.isEmpty {
            throw Problem("选了考试就请填总分，还没考请选择“还没考”。")
        }
        if englishTouched || !english.test.s.isEmpty || source.englishScore.s.isEmpty {
            next.englishScore = try m.rules.apply("englishScoreOf", [english.test, english.score])
        }
        if basics {
            let missing = m.rules("missingBasics", next).list
            if !missing.isEmpty { throw Problem("请填写" + missing.map(\.label.s).joined(separator: "、") + "。") }
        }
        let keys =
            basics
            ? [
                "schoolOrigin", "schoolName", "domesticTier", "overseasBand", "gpaScore", "gpaScale",
                "targetField", "englishScore",
            ] : Array(m.config.empty.obj.keys)
        return .object(
            Dictionary(uniqueKeysWithValues: keys.filter { next[$0] != source[$0] }.map { ($0, next[$0]) }))
    }
    func save() async {
        error = ""
        do {
            let body = try changes()
            if !body.obj.isEmpty {
                try await m.saveProfile(body, version: conflict ? m.profile.version : source.version)
            }
            m.modal = nil
            m.toast("申请背景已保存")
        } catch let e as Problem where e.status == 409 { conflict = true } catch let e {
            error = e.localizedDescription
        }
    }
}
