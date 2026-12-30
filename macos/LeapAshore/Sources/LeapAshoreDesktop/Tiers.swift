import SwiftUI

struct TiersScreen: View {
    let m: Workspace
    @State private var raw: V = .null
    @State private var unknown: [V] = []
    @State private var missing = 0
    @State private var grouped: V = .null
    @State private var country = ""
    @State private var countries: [String] = []
    @State private var expanded = Set<String>()
    @State private var error = ""
    @State private var retry = 0
    var p: V { m.profile }
    let levels = [("保底", "保"), ("稳妥", "稳"), ("冲刺", "冲"), ("不满足", "")]
    var body: some View {
        Page {
            HStack(alignment: .bottom, spacing: 10) {
                Splash(title: "分档结果")
                Button("修改背景") { m.navigate(.profile) }.buttonStyle(Tap())
                Button(m.signedIn ? "去选校 \(m.choices.list.count)" : "去选校") { m.navigate(.portfolio) }
                    .buttonStyle(Tap(.primary)).qa("to-portfolio")
            }
            if !m.signedIn {
                Gated(m: m)
            } else if let problem = m.partial["profile"] {
                Text(problem).bodyText(14, .alert)
            } else if !m.backgroundReady {
                VStack(alignment: .leading, spacing: 12) {
                    Head(title: "待补充")
                    Text(
                        m.rules("missingBasics", m.config.empty.with(m.profile.obj)).list.map(\.label.s).joined(
                            separator: "、")
                    ).bodyText()
                    Button("补充信息") { m.modal = .profile }.buttonStyle(Tap(.primary)).disabled(
                        !m.profile.version.present)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).box()
            } else {
                FactStrip(values: [
                    ("本科院校", p.schoolName.s), ("专业", p.major.or("未填")),
                    ("均分", p.gpaScore.s + " / " + p.gpaScale.s), ("英语", p.englishScore.s),
                    ("方向", p.targetField.s),
                ])
                if !m.rules("toApplicant", p).average.present {
                    Text("均分未纳入比较").bodyText(13)
                }
                if !error.isEmpty {
                    Callout(note: error) { Button("重试") { retry += 1 }.buttonStyle(Tap()) }
                } else if !grouped.present {
                    LoadingRows(label: "正在读取项目和要求")
                } else {
                    if countries.count > 1 {
                        HStack {
                            Text("国家和地区").type(13, .regular, .sub)
                            Picker("国家和地区", selection: $country) {
                                Text("全部（\(raw.list.count) 个项目）").tag("")
                                ForEach(countries, id: \.self) { c in Text(c).tag(c) }
                            }.labelsHidden().frame(width: 186).onChange(of: country) { compare() }
                        }
                    }
                    ForEach(levels, id: \.0) { level in
                        let rows = grouped.tiers[level.0].list
                        section(level.0, rows, level.1)
                    }
                    if !grouped.notCollected.list.isEmpty {
                        section("待官网核对", grouped.notCollected.list, "")
                    }
                    section("要求未收录", unknown, "", total: missing)
                }
            }
        }.task(id: p.version.s + "-" + String(retry) + "-" + String(m.signedIn)) {
            if m.signedIn && m.backgroundReady { await load() }
        }
    }
    func section(_ title: String, _ rows: [V], _ tier: String, total: Int? = nil) -> some View {
        let list = Array(rows.prefix(expanded.contains(title) ? rows.count : 10))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Head(title: title)
                Pill(String(total ?? rows.count))
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                if rows.isEmpty { Text("暂无项目").bodyText(13).padding(16) }
                ForEach(list.indices, id: \.self) { index in
                    let r = list[index]
                    if index > 0 { Rule() }
                    TierLine(m: m, result: r, program: r.program.present ? r.program : r, tier: tier).padding(
                        16)
                }
                if list.count < rows.count {
                    Rule()
                    Button("展开全部 \(rows.count) 个项目") {
                        withAnimation(Motion.slide) { _ = expanded.insert(title) }
                    }.buttonStyle(Tap(.quiet)).padding(10)
                }
            }.box()
        }.arrive()
    }
    func load() async {
        error = ""
        grouped = .null
        country = ""
        guard let field = p.targetField.s.nonempty else { return }
        do {
            if m.testing {
                raw = m.programs
                unknown = []
                missing = 0
            } else {
                async let stated = m.api.programList(["field": field, "has_requirements": "true"])
                async let unstated = m.api.page(
                    "programs", ["field": field, "has_requirements": "false", "limit": "6"])
                let (known, rest) = try await (stated, unstated)
                try Task.checkCancellation()
                guard p.targetField.s == field else { return }
                raw = known.0
                unknown = try m.rules.apply("programViews", [rest.0]).list
                missing = rest.1
            }
            countries = Array(Set(raw.list.compactMap { $0.country.s.nonempty })).sorted {
                $0.localizedCompare($1) == .orderedAscending
            }
            compare()
        } catch let e { if !Task.isCancelled { error = e.localizedDescription } }
    }
    func compare() {
        expanded = []
        do {
            let visible = country.isEmpty ? raw : V.array(raw.list.filter { $0.country.s == country })
            grouped = try m.rules.apply("evaluatePrograms", [p, visible])
        } catch let e { error = e.localizedDescription }
    }
}
private struct TierLine: View {
    let m: Workspace
    let result: V, program: V
    let tier: String
    var selected: V? { m.choices.list.first { $0.programSlug == program.slug } }
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    m.navigate(.program(program.slug.s))
                } label: {
                    Text(program.name.or("未知")).type(14, .semibold).multilineTextAlignment(.leading).fixedSize(
                        horizontal: false, vertical: true)
                }.buttonStyle(Tap(.row))
                Text(program.university.s).bodyText(13)
                WebLink(label: "官网", url: program.source.url.s)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(result.checks.list, id: \.kind) { check in
                    let mark = check.kind.s == "academic" ? "均分门槛" : "雅思"
                    let gap = check.shortfall.f
                    Text(
                        "\(mark) \(check.required.s) · 你 \(check.actual.s) · "
                            + (abs(gap) < 0.05
                                ? "±0" : String(format: gap.rounded() == gap ? "%+.0f" : "%+.1f", -gap))
                    ).bodyText(13, gap > 0 ? .alert : .ink)
                }
                if !result.confirm.list.isEmpty {
                    Text("去官网确认 " + result.confirm.list.map(\.label.s).joined(separator: "、")).bodyText(13)
                } else if result.checks.list.isEmpty {
                    Text(program.duration.s).bodyText(13)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let selected {
                    Button(selected.tier.s + (selected.needsReview.flag ? " · 未分档" : " · 已选")) {
                        m.changeChoices(m.rules("removeFromDraft", m.choices, program.slug))
                    }.buttonStyle(Tap(.secondary, small: true)).help("从组合草稿移除")
                } else if !tier.isEmpty {
                    Button("加入组合") { m.choose(program, band: tier, manual: false) }.buttonStyle(
                        Tap(.primary, small: true))
                } else {
                    Menu("自己定档") {
                        ForEach(["冲", "稳", "保"], id: \.self) { tag in
                            Button(tag) { m.choose(program, band: tag, manual: true) }
                        }
                    }
                }
            }.frame(width: 115, alignment: .trailing).disabled(m.blocked || m.partial["applications"] != nil)
        }
    }
}
